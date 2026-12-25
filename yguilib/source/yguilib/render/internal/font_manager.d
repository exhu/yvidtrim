/**
 * Font face registry and `Font` cache.
 *
 * Two caches: fonts at the renderer's total scaling (rescaled in place by
 * `scaling(float)`), and fonts at an explicit raster scale used by Canvas
 * text (`fontAtScale`, quantized to 1/8 steps). Destroyed fonts are
 * reported through `onFontDestroyed` so the text run cache can drop their
 * glyph runs.
 */
module yguilib.render.internal.font_manager;

import std.math.traits : isFinite;
import std.typecons : Nullable;
import yguilib.internal.assets : defaultTtfFontData;
import yguilib.render.font : defaultFontPtSize, FallbackFinder, Font,
  FontFile, invalidFontId;

private:

enum FontSourceType {
  memory,
  file,
}

struct FontSource {
  FontSourceType type;
  const(void)[] memoryData;
  string filePath;
}

struct FontKey {
  string faceName;
  int sizeMilli;
}

struct ScaledFontKey {
  string faceName;
  int sizeMilli;
  int scaleEighths;
}

struct CachedFont {
  Font font;
  ulong lastUse;
}

package(yguilib.render):

/**
 * Manages font typefaces and caches `Font` instances per point size.
 *
 * `FontManager` maintains font face sources (such as embedded TTF font data
 * or registered custom fonts) and lazily instantiates `Font` objects on demand.
 * Cached instances are shared across callers requesting the same font face
 * and point size, avoiding duplicate FreeType handles and rasterizer thrashing.
 *
 * For memory/embedded fonts, underlying raw font data buffers are referenced
 * directly and shared across all sizes without duplication.
 */
final class FontManager {
  // No destructor: fonts hold SDL_ttf handles and are freed only by an
  // explicit `destroy()` on the main thread (see `texture.d`).

  /**
   * Destroys all cached `Font` instances and clears registered font sources.
   * The `onFontDestroyed` callback runs for every destroyed font.
   */
  void destroy() {
    foreach (entry; cache) {
      destroyFont(entry.font);
    }
    cache.clear();
    destroyScaledFonts();
    registry.clear();
  }

  /**
   * Sets the callback run with the id of every cached font right before
   * the manager destroys it (scaled-cache flush, re-registration of its
   * face, `destroy()`). `Renderer` uses it to drop the font's runs
   * from its text run cache. Pass null to detach.
   */
  void onFontDestroyed(void delegate(ulong fontId) callback) {
    fOnFontDestroyed = callback;
  }

  /**
   * Sets where characters missing in a font come from, for all fonts of this
   * manager; null (the default) for nowhere. Answers are remembered, so each
   * character is looked up once. Set it before any text is drawn (see
   * `Font.setFallbackFinder`).
   */
  void setFallbackFinder(FallbackFinder finder) {
    fFallbackFinder = finder;
    fFallbackFiles = null;
    foreach (entry; cache) {
      attachFinder(entry.font);
    }
    foreach (entry; scaledCache) {
      attachFinder(entry.font);
    }
  }

  /**
   * Registers a custom font face from in-memory TTF binary data.
   *
   * Fonts already cached for `fontName` are destroyed, so later lookups
   * use the new data.
   *
   * Params:
   *   fontName = Unique name identifying the font face.
   *   fontData = In-memory TTF data buffer (must remain valid).
   */
  void registerFontFromMemory(string fontName, const(void)[] fontData) {
    assert(fontName.length > 0, "fontName must not be empty");
    assert(fontName != "default", "fontName must not be \"default\"");
    assert(fontData.length > 0, "fontData must not be empty");
    dropFace(fontName);
    registry[fontName] = FontSource(
      FontSourceType.memory,
      fontData,
      null
    );
  }

  /**
   * Registers a custom font face from a font file path on disk.
   *
   * Fonts already cached for `fontName` are destroyed, so later lookups
   * use the new file.
   *
   * Params:
   *   fontName = Unique name identifying the font face.
   *   filePath = Path to the TTF font file.
   */
  void registerFontFromFile(string fontName, string filePath) {
    assert(fontName.length > 0, "fontName must not be empty");
    assert(fontName != "default", "fontName must not be \"default\"");
    assert(filePath.length > 0, "filePath must not be empty");
    dropFace(fontName);
    registry[fontName] = FontSource(
      FontSourceType.file,
      null,
      filePath
    );
  }

  /**
   * Checks whether a font face is registered or is the built-in default font.
   *
   * An empty string or `"default"` always resolves to the built-in font face.
   *
   * Params:
   *   fontName = Name of the font face to check.
   * Returns: true if the font face exists or is default, false otherwise.
   */
  bool hasFont(string fontName) const {
    if (fontName.length == 0 || fontName == "default") {
      return true;
    }
    return (fontName in registry) !is null;
  }

  /**
   * Retrieves a cached `Font` instance for a given size and font face,
   * lazily instantiating it on first request.
   *
   * When `fontName` is empty or `"default"`, the built-in embedded font
   * (`defaultTtfFontData`) is used. If this is the first time the font is
   * requested at this size, it is created lazily and stored in the cache.
   * An unregistered `fontName` also uses the default face and shares its
   * cache entries, so registering that name later takes effect.
   *
   * Non-positive, infinite, or NaN `ptSize` values automatically fall back
   * to `defaultFontPtSize`; sizes above `maxFontPtSize` are clamped.
   *
   * Params:
   *   ptSize = Logical point size in user space.
   *   fontName = Registered font name, or null/empty for default font.
   *   totalScale = Raster scaling multiplier (display * units scaling).
   * Returns: The cached `Font` instance.
   */
  Font fontWithSize(
    float ptSize,
    string fontName,
    float totalScale
  ) {
    const float size = sanitizeSize(ptSize);
    const ResolvedFace face = resolveSource(fontName);
    const FontKey key = FontKey(face.name, sizeMilliOf(size));
    auto p = key in cache;
    if (p !is null && p.font !is null) {
      p.lastUse = ++fTick;
      return p.font;
    }
    if (cache.length >= maxUnscaledFonts) {
      evictOldestFromCache(cache, maxUnscaledFonts / 4);
    }

    Font font = openFont(face.source, size, totalScale);
    attachFinder(font);
    cache[key] = CachedFont(font, ++fTick);
    return font;
  }

  /**
   * Like `fontWithSize`, but rasterized at `rasterScale` (quantized to 1/8
   * steps and clamped to a sane range) independent of the display scaling.
   * Instances are cached separately and are not touched by `scaling`.
   * Used by Canvas text so glyphs match the effective drawing scale.
   *
   * Params:
   *   ptSize = Logical point size in user space.
   *   fontName = Registered font name, or null/empty for default font.
   *   rasterScale = Desired raster scale (non-finite or <= 0 gives 1).
   * Returns: The cached `Font` instance.
   */
  Font fontAtScale(float ptSize, string fontName, float rasterScale) {
    const float size = sanitizeSize(ptSize);
    const ResolvedFace face = resolveSource(fontName);
    const int eighths = quantizeScaleEighths(rasterScale, size);
    const ScaledFontKey key =
      ScaledFontKey(face.name, sizeMilliOf(size), eighths);
    auto p = key in scaledCache;
    if (p !is null && p.font !is null) {
      p.lastUse = ++fTick;
      return p.font;
    }
    if (scaledCache.length >= maxScaledFonts) {
      evictOldestFromCache(scaledCache, maxScaledFonts / 4);
    }

    Font font = openFont(face.source, size, eighths / 8.0f);
    attachFinder(font);
    scaledCache[key] = CachedFont(font, ++fTick);
    return font;
  }

  /**
   * Updates the rasterization scale on all currently cached font instances.
   *
   * Called when display DPI or units zoom changes so that fonts render at
   * native resolution while preserving their logical point sizes.
   *
   * Params:
   *   totalScale = New raster scaling multiplier.
   */
  void setScaling(float totalScale) {
    foreach (entry; cache) {
      if (entry.font !is null) {
        entry.font.setScale(totalScale);
      }
    }
  }

  version (unittest) {
    /// Number of cached fonts (both caches) for the resolved face `name`.
    size_t countForFace(string name) const {
      size_t n = 0;
      foreach (key, entry; cache) {
        n += key.faceName == name ? 1 : 0;
      }
      foreach (key, entry; scaledCache) {
        n += key.faceName == name ? 1 : 0;
      }
      return n;
    }

    /// Number of fonts in the scaled cache.
    size_t getScaledCount() const {
      return scaledCache.length;
    }
  }

private:
  enum size_t maxUnscaledFonts = 256;
  enum size_t maxScaledFonts = 64;
  enum float maxFontPtSize = 4096.0f;

  /// Registered face name to look up, and its source.
  static struct ResolvedFace {
    string name;
    FontSource source;
  }

  static float sanitizeSize(float ptSize) {
    if (!isFinite(ptSize) || ptSize <= 0.0f) {
      return defaultFontPtSize;
    }
    return ptSize > maxFontPtSize ? maxFontPtSize : ptSize;
  }

  static int sizeMilliOf(float size) {
    return cast(int)(size * 1000.0f + 0.5f);
  }

  /**
   * Raster scale in 1/8 steps, clamped to [1/8, 16] and so that the pixel
   * size `ptSize * scale` stays at most 1024.
   */
  static int quantizeScaleEighths(float scale, float ptSize)
    nothrow @safe @nogc pure {
    import std.algorithm.comparison : max, min;
    import std.math : round;

    const float s = min(
      (isFinite(scale) && scale > 0.0f) ? scale : 1.0f,
      16.0f,
      1024.0f / ptSize
    );
    return max(1, cast(int)round(s * 8.0f));
  }

  /**
   * Maps `fontName` to its registered source. Empty, `"default"` and
   * unregistered names resolve to the built-in face with name `""`.
   */
  ResolvedFace resolveSource(string fontName) const {
    if (fontName.length > 0 && fontName != "default") {
      if (auto reg = fontName in registry) {
        return ResolvedFace(fontName, *reg);
      }
    }
    return ResolvedFace(
      "",
      FontSource(
        FontSourceType.memory,
        cast(const(void)[])defaultTtfFontData,
        null
      )
    );
  }

  /// Opens `source` at the sanitized `ptSize` and raster `scale`.
  static Font openFont(in FontSource source, float ptSize, float scale) {
    const float size = sanitizeSize(ptSize);
    if (source.type == FontSourceType.memory) {
      return Font.fromMemory(source.memoryData, size, scale);
    }
    return Font.fromFile(source.filePath, size, scale);
  }

  void attachFinder(Font font) {
    font.setFallbackFinder(
      fFallbackFinder is null ? null : &fallbackFromChar
    );
  }

  /// `fFallbackFinder` with remembered answers.
  Nullable!FontFile fallbackFromChar(dchar codePoint) {
    if (auto known = codePoint in fFallbackFiles) {
      return *known;
    }
    auto file = fFallbackFinder(codePoint);
    fFallbackFiles[codePoint] = file;
    return file;
  }

  /// Notifies `fOnFontDestroyed` with the ids of the font and its fallbacks,
  /// then destroys them.
  void destroyFont(Font font) {
    if (font is null) {
      return;
    }
    if (fOnFontDestroyed !is null && font.getId() != invalidFontId) {
      fOnFontDestroyed(font.getId());
      foreach (f; font.getFallbacks()) {
        fOnFontDestroyed(f.getId());
      }
    }
    font.destroy();
  }

  void destroyScaledFonts() {
    foreach (entry; scaledCache) {
      destroyFont(entry.font);
    }
    scaledCache.clear();
  }

  void evictOldestFromCache(K)(ref CachedFont[K] map, size_t count) {
    import std.algorithm.comparison : min;
    import std.algorithm.sorting : sort;

    static struct Candidate {
      ulong lastUse;
      K key;
    }
    Candidate[] cands;
    cands.reserve(map.length);
    foreach (key, entry; map) {
      cands ~= Candidate(entry.lastUse, key);
    }
    sort!((a, b) => a.lastUse < b.lastUse)(cands);
    const size_t n = min(count, cands.length);
    foreach (ref c; cands[0 .. n]) {
      destroyFont(map[c.key].font);
      map.remove(c.key);
    }
  }

  /// Destroys and removes every cached font of the face `faceName`.
  void dropFace(string faceName) {
    FontKey[] keys;
    foreach (key, entry; cache) {
      if (key.faceName == faceName) {
        keys ~= key;
      }
    }
    foreach (key; keys) {
      destroyFont(cache[key].font);
      cache.remove(key);
    }
    ScaledFontKey[] scaledKeys;
    foreach (key, entry; scaledCache) {
      if (key.faceName == faceName) {
        scaledKeys ~= key;
      }
    }
    foreach (key; scaledKeys) {
      destroyFont(scaledCache[key].font);
      scaledCache.remove(key);
    }
  }

  FontSource[string] registry;
  CachedFont[FontKey] cache;
  CachedFont[ScaledFontKey] scaledCache;
  ulong fTick;
  void delegate(ulong fontId) fOnFontDestroyed;
  FallbackFinder fFallbackFinder;
  Nullable!FontFile[dchar] fFallbackFiles;
}

unittest {
  import yguilib.clibs.sdl3;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto fm = new FontManager();
  scope(exit) fm.destroy();

  // Verify default font lookup
  Font f11 = fm.fontWithSize(11.0f, null, 1.0f);
  assert(f11 !is null);
  assert(f11.getSize() == 11.0f);

  // Requesting the exact same font size reuses the cached instance
  Font f11Again = fm.fontWithSize(11.0f, null, 1.0f);
  assert(f11 is f11Again);

  // Requesting a different size returns a distinct Font instance
  Font f24 = fm.fontWithSize(24.0f, null, 1.0f);
  assert(f24 !is null);
  assert(f24.getSize() == 24.0f);
  assert(f24 !is f11);

  // Fallbacks for invalid sizes
  foreach (const float bad; [0.0f, -5.0f, float.nan, float.infinity]) {
    assert(fm.fontWithSize(bad, null, 1.0f).getSize() == defaultFontPtSize);
  }

  // Scaling update
  fm.setScaling(2.0f);
  assert(f11.getScaledSize() == 22.0f);
  assert(f24.getScaledSize() == 48.0f);

  // Scaled fonts: quantized, cached separately, untouched by setScaling()
  Font s15 = fm.fontAtScale(10.0f, null, 1.51f);
  assert(s15.getScaledSize() == 15.0f);
  assert(fm.fontAtScale(10.0f, null, 1.49f) is s15);
  assert(fm.fontAtScale(10.0f, null, 2.0f) !is s15);
  fm.setScaling(3.0f);
  assert(s15.getScaledSize() == 15.0f);
  assert(FontManager.quantizeScaleEighths(float.nan, 10.0f) == 8);
  assert(FontManager.quantizeScaleEighths(0.0f, 10.0f) == 8);
  assert(FontManager.quantizeScaleEighths(100.0f, 10.0f) == 128);
  assert(FontManager.quantizeScaleEighths(1e-6f, 10.0f) == 1);
  // 1024 px cap: 512 * 2 = 1024 (16 eighths); 2048 * 0.5 = 1024 (4 eighths).
  assert(FontManager.quantizeScaleEighths(10.0f, 512.0f) == 16);
  assert(FontManager.quantizeScaleEighths(10.0f, 2048.0f) == 4);
  assert(fm.fontWithSize(1e10f, null, 1.0f).getSize() == 4096.0f);

  // hasFont checks default, registered, and unregistered names.
  assert(fm.hasFont(""));
  assert(fm.hasFont("default"));
  assert(!fm.hasFont("MissingFace"));
  fm.registerFontFromMemory(
    "CustomFace", cast(const(void)[])defaultTtfFontData
  );
  assert(fm.hasFont("CustomFace"));
}

// scaledCache partial eviction preserves recent fonts and fires callbacks.
unittest {
  import yguilib.clibs.sdl3;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto fm = new FontManager();
  scope(exit) fm.destroy();
  ulong[] destroyed;
  fm.onFontDestroyed((ulong id) { destroyed ~= id; });

  Font first = fm.fontAtScale(8.0f, null, 1.0f);
  foreach (i; 1 .. 64) {
    assert(fm.fontAtScale(8.0f + i * 0.5f, null, 1.0f) !is null);
  }
  assert(fm.getScaledCount() == 64);
  assert(destroyed.length == 0);

  // Adding a 65th scaled font evicts an oldest subset (16), not all 64.
  Font newest = fm.fontAtScale(50.0f, null, 1.0f);
  assert(newest !is null);
  assert(destroyed.length == 16);
  assert(fm.getScaledCount() == 64 - 16 + 1);
  assert(first.getId() == invalidFontId);
  assert(newest.getId() != invalidFontId);
}

// Registration invalidates cached fonts of that face (review 2.2).
unittest {
  import std.algorithm.searching : canFind;
  import yguilib.clibs.sdl3;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto fm = new FontManager();
  scope(exit) fm.destroy();
  ulong[] destroyed;
  fm.onFontDestroyed((ulong id) { destroyed ~= id; });

  // An unregistered name falls back to the default face, cached under "".
  Font before = fm.fontWithSize(12.0f, "Foo", 1.0f);
  assert(before is fm.fontWithSize(12.0f, null, 1.0f));
  Font scaledBefore = fm.fontAtScale(12.0f, "Foo", 2.0f);
  assert(scaledBefore is fm.fontAtScale(12.0f, null, 2.0f));
  assert(fm.countForFace("Foo") == 0);
  const ulong beforeId = before.getId();

  // After registration "Foo" opens the new source (a missing file throws).
  fm.registerFontFromFile("Foo", "/nonexistent/yguilib-test-foo.ttf");
  assert(destroyed.length == 0);
  bool threw = false;
  try {
    fm.fontWithSize(12.0f, "Foo", 1.0f);
  } catch (Exception e) {
    threw = true;
  }
  assert(threw);
  assert(fm.countForFace("Foo") == 0);

  const(void)[] dataA = (cast(const(ubyte)[])defaultTtfFontData).dup;
  fm.registerFontFromMemory("Foo", dataA);
  Font fooA = fm.fontWithSize(12.0f, "Foo", 1.0f);
  assert(fooA !is before && fooA.getId() != beforeId);
  assert(fm.fontWithSize(12.0f, "Foo", 1.0f) is fooA);
  Font fooAScaled = fm.fontAtScale(12.0f, "Foo", 2.0f);
  assert(fooAScaled !is scaledBefore);
  assert(fm.countForFace("Foo") == 2);
  const ulong idA = fooA.getId();
  const ulong idAScaled = fooAScaled.getId();

  // Re-registering destroys the cached fonts and reports their ids.
  const(void)[] dataB = (cast(const(ubyte)[])defaultTtfFontData).dup;
  fm.registerFontFromMemory("Foo", dataB);
  assert(fooA.getId() == invalidFontId && fooAScaled.getId() == invalidFontId);
  assert(destroyed.length == 2);
  assert(destroyed.canFind(idA) && destroyed.canFind(idAScaled));
  assert(fm.countForFace("Foo") == 0);
  Font fooB = fm.fontWithSize(12.0f, "Foo", 1.0f);
  assert(fooB.getId() != idA && fooB.getId() != beforeId);
  // The default face is untouched.
  assert(before.getId() == beforeId);
  assert(fm.fontWithSize(12.0f, null, 1.0f) is before);

  // destroy() reports every remaining font.
  const ulong idB = fooB.getId();
  const ulong idScaledBefore = scaledBefore.getId();
  destroyed = null;
  fm.destroy();
  assert(destroyed.length == 3);
  assert(destroyed.canFind(beforeId) && destroyed.canFind(idB));
  assert(destroyed.canFind(idScaledBefore));
}

// Fallback answers are shared by all sizes; ids of fallbacks are reported.
unittest {
  import std.algorithm.searching : canFind;
  import yguilib.clibs.sdl3;
  import yguilib.render.internal.gl_test_util : TestFallbackFonts;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();
  auto fonts = new TestFallbackFonts();
  scope(exit) fonts.destroy();
  auto fm = new FontManager();
  scope(exit) fm.destroy();
  ulong[] destroyed;
  fm.onFontDestroyed((ulong id) { destroyed ~= id; });

  Font early = fm.fontWithSize(10.0f, null, 1.0f);
  fm.setFallbackFinder(&fonts.find);
  Font late = fm.fontWithSize(20.0f, null, 1.0f);
  Font scaled = fm.fontAtScale(20.0f, null, 2.0f);
  foreach (f; [early, late, scaled]) {
    f.ensureCoverage("\u65E5\uD55C");
    assert(f.getFallbacks().length == 1);
    assert(f.getFallbacks()[0].getScaledSize() == f.getScaledSize());
  }
  assert(fonts.getLookups() == 2);

  const ulong[] ids = [
    early.getId(), early.getFallbacks()[0].getId(),
    scaled.getId(), scaled.getFallbacks()[0].getId(),
  ];
  fm.destroy();
  assert(destroyed.length == 6);
  foreach (id; ids) {
    assert(destroyed.canFind(id));
  }
}
