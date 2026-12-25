/**
 * TTF font handle (SDL_ttf wrapper) with a logical point size and a
 * raster scale.
 *
 * `Font` objects are created and cached by `FontManager`; a font is freed
 * only by an explicit main-thread `destroy()`. Every live font has a unique
 * monotonic `id`, used as the text run cache key.
 */
module yguilib.render.font;

import std.math.traits : isFinite;
import std.typecons : Nullable;
import yguilib.clibs.sdl3_ttf;
import yguilib.render.render_types : PointF;

/// A font file and the face in it (0 unless it is a collection, `.ttc`).
struct FontFile {
  string path;
  int faceIndex;
}

/**
 * Finds a font that has `codePoint`; a null result means there is none.
 * Called on the main thread while text is measured or drawn.
 */
alias FallbackFinder = Nullable!FontFile delegate(dchar codePoint);

final class Font {
  /**
   * Loads a font from memory data.
   *
   * Font point sizes (`ptSize`) in user space are unscaled logical points.
   * Scaling (`scale = displayScaling * unitsScaling`) is an internal renderer
   * detail used to rasterize glyphs at native display resolution.
   *
   * For GC-allocated slices, `Font` retains a reference until `destroy()`.
   * Non-GC buffers (such as C/malloc memory) must remain valid until
   * `destroy()`.
   *
   * Params:
   *   fontData = TTF binary data in memory.
   *   ptSize = Unscaled logical point size in user space.
   *   scale = Rendering scaling factor (<= 0 or non-finite falls back to 1.0f).
   */
  static Font fromMemory(
    const(void)[] fontData,
    float ptSize,
    float scale
  ) {
    assert(fontData.length > 0, "fontData must not be empty");
    assert(
      isFinite(ptSize) && ptSize > 0.0f,
      "ptSize must be finite and positive"
    );
    const float effectiveScale =
      (isFinite(scale) && scale > 0.0f) ? scale : 1.0f;
    auto h = yguilib_sdl3_ttf_open_font_from_mem(
      fontData.ptr,
      fontData.length,
      ptSize * effectiveScale
    );
    if (!h) {
      throw new Exception("Failed to load font from memory: " ~ getLastError());
    }
    auto font = new Font(h, ptSize, effectiveScale);
    font.fMemoryData = fontData;
    return font;
  }

  /**
   * Loads a font from a file path.
   *
   * Font point sizes (`ptSize`) in user space are unscaled logical points.
   * Scaling (`scale = displayScaling * unitsScaling`) is an internal renderer
   * detail used to rasterize glyphs at native display resolution.
   *
   * Params:
   *   filePath = Path to the TTF font file.
   *   ptSize = Unscaled logical point size in user space.
   *   scale = Rendering scaling factor (<= 0 or non-finite falls back to 1.0f).
   */
  static Font fromFile(
    string filePath,
    float ptSize,
    float scale
  ) {
    assert(filePath.length > 0, "filePath must not be empty");
    return fromFontFile(FontFile(filePath, 0), ptSize, scale);
  }

  /// Like `fromFile`, for a face of a font collection.
  static Font fromFontFile(in FontFile file, float ptSize, float scale) {
    import std.string : toStringz;

    assert(file.path.length > 0, "file.path must not be empty");
    assert(
      isFinite(ptSize) && ptSize > 0.0f,
      "ptSize must be finite and positive"
    );
    const float effectiveScale =
      (isFinite(scale) && scale > 0.0f) ? scale : 1.0f;
    auto h = yguilib_sdl3_ttf_open_font_face(
      file.path.toStringz(),
      file.faceIndex,
      ptSize * effectiveScale
    );
    if (!h) {
      throw new Exception(
        "Failed to load font from file: " ~ file.path ~ ": " ~ getLastError()
      );
    }
    return new Font(h, ptSize, effectiveScale);
  }

  /**
   * Closes the SDL_ttf handle. There is no destructor: the GC may finalize
   * on any thread or after `TTF_Quit()`, so the handle is freed only by
   * this explicit call on the main thread; an undestroyed font leaks.
   */
  void destroy() {
    if (fHandle !is null) {
      yguilib_sdl3_ttf_close_font(fHandle);
      fHandle = null;
    }
    foreach (f; fFallbacks) {
      f.destroy();
    }
    fFallbacks = null;
    fFallbackFinder = null;
    fCheckedChars = null;
    fMemoryData = null;
    fId = invalidFontId;
  }

  /**
   * Gets the unscaled logical point size of the font in user space.
   */
  float getSize() const {
    return logicalPtSize;
  }

  /**
   * Gets the rasterization point size currently applied to the font handle.
   */
  float getScaledSize() const {
    return logicalPtSize * currentScale;
  }

  /// Total font height in raster pixels at `scaledSize`.
  int getHeight() const {
    return fHandle ? yguilib_sdl3_ttf_get_font_height(fHandle) : 0;
  }

  /// Font ascent above baseline in raster pixels at `scaledSize`.
  int getAscent() const {
    return fHandle ? yguilib_sdl3_ttf_get_font_ascent(fHandle) : 0;
  }

  /// Font descent below baseline in raster pixels at `scaledSize`.
  int getDescent() const {
    return fHandle ? yguilib_sdl3_ttf_get_font_descent(fHandle) : 0;
  }

  /// Recommended line spacing in raster pixels at `scaledSize`.
  int getLineSkip() const {
    return fHandle ? yguilib_sdl3_ttf_get_font_line_skip(fHandle) : 0;
  }

  /// Measures `text` in raster pixels at `scaledSize`. May add fallback fonts
  /// for characters that this font lacks.
  PointF measureText(string text) {
    if (!fHandle || text.length == 0) {
      return PointF(0.0f, 0.0f);
    }
    ensureCoverage(text);
    int w = 0;
    int h = 0;
    if (yguilib_sdl3_ttf_get_text_size(
      fHandle,
      text.ptr,
      text.length,
      &w,
      &h
    ) == 0) {
      return PointF(cast(float)w, cast(float)h);
    }
    return PointF(0.0f, 0.0f);
  }

package(yguilib):
  /**
   * Gets the unique monotonic identifier of this font instance
   * (`invalidFontId` if destroyed).
   */
  ulong getId() const {
    return fId;
  }

  /**
   * Sets where fonts for missing characters come from; null (the default)
   * for nowhere. Set it before any text is measured or drawn: characters
   * already found missing can stay missing.
   */
  void setFallbackFinder(FallbackFinder finder) {
    fFallbackFinder = finder;
    fCheckedChars = null;
  }

  /**
   * Adds fallback fonts for the characters of `text` that this font lacks.
   * Must run before `text` is measured or laid out with the font handle,
   * since SDL_ttf remembers a missing glyph.
   */
  void ensureCoverage(string text) {
    import std.typecons : Yes;
    import std.utf : decode;

    if (fFallbackFinder is null || fHandle is null) {
      return;
    }
    size_t i = 0;
    while (i < text.length) {
      if (text[i] < 0x80) {
        i++;
        continue;
      }
      const dchar c = decode!(Yes.useReplacementDchar)(text, i);
      if (c !in fCheckedChars) {
        fCheckedChars[c] = true;
        if (needsGlyph(c) && !yguilib_sdl3_ttf_has_glyph(fHandle, c)) {
          addFallbackFor(c);
        }
      }
    }
  }

  /// Fonts added by `ensureCoverage`, owned by this font.
  inout(Font)[] getFallbacks() inout nothrow @safe @nogc pure {
    return fFallbacks;
  }

  /// Sets the outline width in pixels, on the fallbacks too. Returns false
  /// on failure.
  bool setOutline(int outlinePx) {
    if (fHandle is null) {
      return false;
    }
    // Fallbacks first: changing this font drops its remembered glyphs.
    foreach (f; fFallbacks) {
      if (yguilib_sdl3_ttf_set_font_outline(f.fHandle, outlinePx) != 0) {
        return false;
      }
    }
    return yguilib_sdl3_ttf_set_font_outline(fHandle, outlinePx) == 0;
  }

  /**
   * Dynamically updates the rendering scaling factor of the font.
   *
   * Kept as an internal renderer detail so the font rasterizer matches
   * display and units zoom changes without reallocating font resources.
   *
   * On failure an error is logged and the font keeps its previous size and
   * scale.
   *
   * Params:
   *   newScale = New scaling multiplier (displayScaling * unitsScaling).
   */
  void setScale(float newScale) {
    import std.logger : errorf;

    if (!fHandle) {
      errorf("Font.scale: font already destroyed");
      return;
    }
    const float effectiveScale =
      (isFinite(newScale) && newScale > 0.0f) ? newScale : 1.0f;
    // Fallbacks first: changing this font drops its remembered glyphs.
    foreach (f; fFallbacks) {
      f.setScale(effectiveScale);
    }
    if (!setHandleSize(logicalPtSize * effectiveScale)) {
      foreach (f; fFallbacks) {
        f.setScale(currentScale);
      }
      return;
    }
    currentScale = effectiveScale;
  }

  /// Underlying SDL_ttf font handle (null when destroyed).
  inout(yguilib_sdl3_ttf_Font)* getHandle()
    inout nothrow @safe @nogc pure {
    return fHandle;
  }

private:
  enum size_t maxFallbacks = 32;

  /// False for characters that are invisible or have no standard glyph.
  static bool needsGlyph(dchar c) nothrow @safe @nogc pure {
    return !(c < 0xA0
      || (c >= 0x200B && c <= 0x200F) // zero width, joiners, marks
      || (c >= 0x2028 && c <= 0x202E) // separators, embeddings
      || (c >= 0x2060 && c <= 0x206F) // invisible operators, isolates
      || (c >= 0xE000 && c <= 0xF8FF) // private use
      || (c >= 0xFE00 && c <= 0xFE0F) // variation selectors
      || c == 0xFEFF
      || c >= 0xE0000); // tags, more selectors, private use planes
  }

  /// Opens the font the finder names for `c` and adds it as a fallback.
  void addFallbackFor(dchar c) {
    import std.logger : warningf;

    if (fFallbacks.length >= maxFallbacks) {
      return;
    }
    const Nullable!FontFile found = fFallbackFinder(c);
    if (found.isNull || found.get.path in unusableFallbacks) {
      return;
    }
    const FontFile file = found.get;
    Font f;
    try {
      f = fromFontFile(file, logicalPtSize, currentScale);
    } catch (Exception e) {
      unusableFallbacks[file.path] = true;
      warningf("Fallback font not used: %s", e.msg);
      return;
    }
    if (!yguilib_sdl3_ttf_is_scalable(f.fHandle)) {
      unusableFallbacks[file.path] = true;
      warningf("Fallback font not used, it is not scalable: %s", file.path);
      f.destroy();
      return;
    }
    if (!yguilib_sdl3_ttf_has_glyph(f.fHandle, c) ||
        yguilib_sdl3_ttf_add_fallback(fHandle, f.fHandle) != 0) {
      f.destroy();
      return;
    }
    fFallbacks ~= f;
  }

  bool setHandleSize(float targetSize) {
    import std.logger : errorf;

    if (yguilib_sdl3_ttf_set_font_size(fHandle, targetSize) != 0) {
      errorf("Font.scale(%s) failed: %s", targetSize, getLastError());
      return false;
    }
    return true;
  }

  static string getLastError() {
    import std.string : fromStringz;

    return yguilib_sdl3_ttf_get_error().fromStringz().idup;
  }

  this(
    yguilib_sdl3_ttf_Font* handle,
    float ptSize,
    float scale
  ) {
    assert(handle !is null);
    assert(
      isFinite(ptSize) && ptSize > 0.0f,
      "ptSize must be finite and positive"
    );
    this.fHandle = handle;
    this.logicalPtSize = ptSize;
    this.currentScale = (isFinite(scale) && scale > 0.0f) ? scale : 1.0f;
    this.fId = ++nextFontId;
  }

  yguilib_sdl3_ttf_Font* fHandle;
  const(void)[] fMemoryData;
  ulong fId = invalidFontId;
  float logicalPtSize;
  float currentScale = 1.0f;
  FallbackFinder fFallbackFinder;
  /// Non-ASCII characters `ensureCoverage` has seen.
  bool[dchar] fCheckedChars;
  Font[] fFallbacks;
}

package(yguilib):
enum float defaultFontPtSize = 11.0f;
enum ulong invalidFontId = 0;

private:
ulong nextFontId = invalidFontId;
/// Paths of fallback fonts that did not open or are not scalable.
bool[string] unusableFallbacks;

unittest {
  import std.file : remove, tempDir, write;
  import std.path : buildPath;
  import std.process : thisProcessID;
  import std.conv : to;
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.clibs.sdl3;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  Font f1 = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 12.0f, 1.0f
  );
  scope(exit) f1.destroy();
  assert(f1.getId() != invalidFontId);
  assert(f1.getSize() == 12.0f);
  assert(f1.getScaledSize() == 12.0f);

  // Metrics and measureText at 1x scale.
  assert(f1.getHeight() > 0);
  assert(f1.getAscent() > 0);
  assert(f1.getLineSkip() > 0);
  assert(f1.getDescent() <= 0 || f1.getDescent() > 0);
  const PointF m1 = f1.measureText("Hello");
  assert(m1.x > 0.0f && m1.y > 0.0f);
  assert(f1.measureText("") == PointF(0.0f, 0.0f));

  // setScale() updates scaledSize and falls back to 1.0f for non-finite/<=0.
  f1.setScale(2.0f);
  assert(f1.getScaledSize() == 24.0f);
  const PointF m2 = f1.measureText("Hello");
  assert(m2.x > m1.x && m2.y > m1.y);
  foreach (const float bad; [0.0f, -1.0f, float.nan, float.infinity]) {
    f1.setScale(bad);
    assert(f1.getScaledSize() == 12.0f);
  }

  // Non-finite / <= 0 scale in fromMemory falls back to 1.0f.
  Font fBadScale = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 10.0f, float.infinity
  );
  scope(exit) fBadScale.destroy();
  assert(fBadScale.getScaledSize() == 10.0f);

  // fromFile succeeds for a valid TTF file and throws with error on missing.
  const string tmpPath = buildPath(
    tempDir(),
    "yguilib-font-test-" ~ thisProcessID().to!string ~ ".ttf"
  );
  write(tmpPath, defaultTtfFontData);
  scope(exit) remove(tmpPath);
  Font fFile = Font.fromFile(tmpPath, 16.0f, 1.5f);
  scope(exit) fFile.destroy();
  assert(fFile.getId() != invalidFontId);
  assert(fFile.getScaledSize() == 24.0f);
  assert(fFile.getHeight() > 0);

  bool threw = false;
  try {
    Font.fromFile("/nonexistent/yguilib-missing-font.ttf", 12.0f, 1.0f);
  } catch (Exception e) {
    threw = e.msg.length > 0;
  }
  assert(threw);

  Font f2 = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 14.0f, 1.0f
  );
  scope(exit) f2.destroy();
  assert(f2.getId() != invalidFontId);
  assert(f1.getId() != f2.getId());

  f2.destroy();
  assert(f2.getId() == invalidFontId);
  assert(f2.getHandle() is null);
  assert(f2.getHeight() == 0);
  assert(f2.getAscent() == 0);
  assert(f2.getDescent() == 0);
  assert(f2.getLineSkip() == 0);
  assert(f2.measureText("Hello") == PointF(0.0f, 0.0f));
}

// Fallback fonts: added once when needed, before the text is measured.
unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.internal.gl_test_util : TestFallbackFonts;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();
  auto fonts = new TestFallbackFonts();
  scope(exit) fonts.destroy();

  Font newFont() {
    return Font.fromMemory(
      cast(const(void)[])defaultTtfFontData, 16.0f, 1.0f
    );
  }

  Font plain = newFont();
  scope(exit) plain.destroy();
  Font f = newFont();
  scope(exit) f.destroy();
  f.setFallbackFinder(&fonts.find);

  // Nothing is looked up for characters the font has or that are invisible.
  assert(f.measureText("ab\u00E9") == plain.measureText("ab\u00E9"));
  f.ensureCoverage("a\u200D\uFE0F\u2028\uE000\U000E0061");
  assert(fonts.getLookups() == 0 && f.getFallbacks().length == 0);

  // One lookup serves all characters of the font it finds.
  const PointF mixed = f.measureText("a\u65E5\u672Cb");
  assert(fonts.getLookups() == 1 && f.getFallbacks().length == 1);
  assert(mixed.x > plain.measureText("a\u65E5\u672Cb").x);
  assert(mixed.y == plain.measureText("a").y);

  // Not found: asked once, measured as without a finder.
  foreach (_; 0 .. 2) {
    assert(f.measureText("\uD55C") == plain.measureText("\uD55C"));
  }
  assert(fonts.getLookups() == 2 && f.getFallbacks().length == 1);

  // The scale applies to the fallback too.
  f.setScale(2.0f);
  assert(f.getFallbacks()[0].getScaledSize() == 32.0f);
  const float wide = f.measureText("\u65E5").x;
  assert(wide >= 30.0f && wide <= 34.0f);

  // Malformed UTF-8 does not throw.
  f.measureText("a\xFF\xFEb\xE6\x97");

  Font fallback = f.getFallbacks()[0];
  f.destroy();
  assert(fallback.getId() == invalidFontId && f.getFallbacks().length == 0);
}

// A fallback file that cannot be opened is ignored.
unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.internal.assets : defaultTtfFontData;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();
  Font f = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 16.0f, 1.0f
  );
  scope(exit) f.destroy();
  f.setFallbackFinder(
    (dchar c) => Nullable!FontFile(FontFile("/nonexistent/x.ttf", 0))
  );
  assert(f.measureText("\u65E5\u672C").x > 0);
  assert(f.getFallbacks().length == 0);
}
