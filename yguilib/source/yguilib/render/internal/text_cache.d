/**
 * Glyph runs over the shared `GlyphAtlas`: one `TextRun` per (font id,
 * raster size, outline, string), kept in an LRU `TextRunCache` with
 * per-frame eviction protection (see the class doc).
 */
module yguilib.render.internal.text_cache;

package(yguilib.render):

import glad2.gles2;
import yguilib.internal.allochelpers : ReusableArray;
import yguilib.clibs.sdl3_ttf;
import yguilib.render.font : Font, invalidFontId;
import yguilib.render.internal.glyph_atlas : GlyphAtlas, GlyphLookup,
  GlyphSlot;

/**
 * One laid out glyph of a run: its pixel rect `dx, dy, dw, dh` relative
 * to the run origin, and the atlas rect it samples,
 * `(slot.x + srcX, slot.y + srcY, srcW, srcH)`. `slot.w == 0` means the
 * glyph draws nothing (blank or unresolved).
 */
struct RunGlyph {
  int dx;
  int dy;
  short dw;
  short dh;
  uint glyph;
  /// Font that has the glyph: 0 the font of the run, `i + 1` its fallback `i`.
  ubyte fontSlot;
  GlyphSlot slot;
  short srcX;
  short srcY;
  short srcW;
  short srcH;
}

/// Laid out text: pixel size and glyph quads, valid for `atlasGen`.
struct TextRun {
  /// Text area in pixels (includes the outline ring).
  int width;
  int height;
  /// Slice into `TextRunCache`'s pooled glyph buffer, valid until the next
  /// `runFor` call.
  RunGlyph[] glyphs;
  /// Atlas generation the slots belong to.
  ulong atlasGen;
}

private:

/// `TextRun.atlasGen` of a run whose slots are incomplete.
enum ulong unresolvedGen = ulong.max;

struct LayoutResult {
  bool ok;
  int count;
  int width;
  int height;
}

struct TextCacheKey {
  ulong fontId;
  float ptSize;
  int outlinePx;
  string text;
}

struct TextCacheEntry {
  TextRun run;
  /// Start offset of `run.glyphs` in `TextRunCache.fGlyphPool`.
  size_t glyphOffset;
  /// `TextRunCache.fTick` of the last hit or of the insert.
  ulong lastUse;
}

struct EvictCandidate {
  ulong lastUse;
  TextCacheKey key;
}

struct CompactEntry {
  size_t offset;
  TextCacheEntry* entry;
}

package(yguilib.render):

/**
 * LRU cache of text runs keyed by font id, size, outline and text, over
 * one `GlyphAtlas` that holds the glyph images.
 *
 * Every hit and insert stamps the entry with an increasing tick, so a
 * hit does not allocate. `beginFrame()` marks the start of a frame
 * (called by `Renderer.clearFrame` outside render targets).
 *
 * A run returned by `runFor` is valid until the next `runFor` call (which
 * may grow or clear the atlas); draw it right away.
 *
 * Eviction policy: when an insert finds `length >= maxEntries`, the
 * oldest `max(1, maxEntries / 4)` entries not used since the last
 * `beginFrame()` are removed. Entries used in the current frame are
 * kept, so a frame drawing more than `maxEntries` strings lets the cache
 * grow instead of thrashing; at the hard cap of `2 * maxEntries` the
 * oldest entries are evicted anyway, even those used in this frame.
 */
final class TextRunCache {
  enum size_t maxCacheEntries = 2048;

  /// Atlas sizes: see `GlyphAtlas`; the texture is created on first use.
  this(size_t maxEntries, int atlasInitial, int atlasMax) {
    assert(maxEntries > 0, "maxEntries must be positive");
    this.maxEntries = maxEntries;
    fAtlas = new GlyphAtlas(atlasInitial, atlasMax);
  }

  // No destructor: the atlas texture is freed only by an explicit
  // `clear()` on the main thread with the GL context current.

  @property size_t length() const {
    return cache.length;
  }

  /// The atlas texture (0 until the first glyph is rasterized).
  GLuint getAtlasTexture() const {
    return fAtlas.getTexture();
  }

  /// Atlas width and height in pixels.
  int getAtlasSize() const {
    return fAtlas.getSize();
  }

  /**
   * Registers a callback invoked before the atlas texture is deleted or
   * grown. `cb` may be `null` to clear the callback.
   */
  void onBeforeAtlasReset(void delegate() cb) {
    fAtlas.onBeforeReset(cb);
  }

  version (unittest) {
    /// Number of cached runs of the font `fontId`.
    size_t countForFont(ulong fontId) const {
      size_t n = 0;
      foreach (key, ref entry; cache) {
        n += key.fontId == fontId ? 1 : 0;
      }
      return n;
    }

    /// The atlas (tests).
    GlyphAtlas getAtlas() {
      return fAtlas;
    }

    size_t getGlyphPoolCapacity() const {
      return fGlyphPool.length;
    }

    size_t getGlyphPoolUsed() const {
      return fPoolUsed;
    }

    size_t getLiveGlyphCount() const {
      return fLiveGlyphs;
    }

    size_t getCompactionCount() const {
      return fCompactionCount;
    }
  }

  /**
   * Removes every run of the font `fontId` and its atlas keys. Called
   * before that font is destroyed, since its id is never reused.
   */
  void removeFont(ulong fontId) {
    fEvictScratch.clear();
    foreach (key, ref entry; cache) {
      if (key.fontId == fontId) {
        fEvictScratch.push(EvictCandidate(entry.lastUse, key));
      }
    }
    foreach (ref cand; fEvictScratch[]) {
      removeKey(cand.key);
    }
    fEvictScratch.clear();
    fAtlas.removeFont(fontId);
  }

  /**
   * Marks the start of a frame: entries used from now on are protected
   * from eviction until the next `beginFrame()` (see the class doc).
   */
  void beginFrame() {
    fFrameStartTick = fTick + 1;
    fNoStaleEntries = false;
  }

  bool contains(const Font font, string text, int outlinePx) const {
    if (font is null || font.getHandle() is null ||
        font.getId() == invalidFontId || text.length == 0) {
      return false;
    }
    const TextCacheKey key = TextCacheKey(
      font.getId(), font.getScaledSize(), outlinePx, text
    );
    return (key in cache) !is null;
  }

  /// Removes every run and frees the atlas texture.
  void clear() {
    cache.clear();
    fEvictScratch.clear();
    fCompactScratch.clear();
    fQuads = null;
    fGlyphPool = null;
    fPoolUsed = 0;
    fLiveGlyphs = 0;
    fLoggedThrash = false;
    fNoStaleEntries = false;
    fAtlas.destroy();
  }

  /**
   * Cached run of `text` with outline `outlinePx` (0 for the glyph fill,
   * else the outline ring `outlinePx` larger per side), laid out on a
   * miss; its glyph slots are re-resolved when the atlas generation
   * changed. Returns null for a null/destroyed font, empty text or a
   * layout failure. The shared font's outline is reset to 0 afterwards.
   */
  const(TextRun)* runFor(Font font, string text, int outlinePx) {
    if (font is null || font.getHandle() is null ||
        font.getId() == invalidFontId || text.length == 0 || outlinePx < 0) {
      return null;
    }

    const TextCacheKey key = TextCacheKey(
      font.getId(), font.getScaledSize(), outlinePx, text
    );
    auto p = key in cache;
    if (p !is null) {
      p.lastUse = ++fTick;
      if (p.run.glyphs.length > 0 && p.run.atlasGen != fAtlas.getGeneration()) {
        if (!applyOutline(font, outlinePx)) {
          return null;
        }
        scope(exit) resetOutline(font, outlinePx);
        resolveSlots(font, outlinePx, p.run);
      }
      return &p.run;
    }

    font.ensureCoverage(text);
    if (!applyOutline(font, outlinePx)) {
      return null;
    }
    scope(exit) resetOutline(font, outlinePx);
    const LayoutResult laid = layoutQuads(font, text);
    if (!laid.ok) {
      return null;
    }
    return insertRun(font, key, outlinePx, laid);
  }

private:
  const(TextRun)* insertRun(
    Font font,
    in TextCacheKey key,
    int outlinePx,
    in LayoutResult laid
  ) {
    if (cache.length >= maxEntries) {
      evictOldest();
    }
    const size_t n = cast(size_t)laid.count;
    size_t offset = 0;
    RunGlyph[] glyphs = null;
    if (n > 0) {
      offset = allocGlyphSpan(n);
      glyphs = fGlyphPool[offset .. offset + n];
    }
    TextRun run = TextRun(
      laid.width,
      laid.height,
      glyphs,
      n > 0 ? unresolvedGen : fAtlas.getGeneration()
    );
    if (n > 0) {
      fillRunGlyphs(font, run.glyphs, outlinePx);
      resolveSlots(font, outlinePx, run);
    }
    fLiveGlyphs += n;
    cache[key] = TextCacheEntry(run, offset, ++fTick);
    return &(key in cache).run;
  }

  static bool applyOutline(Font font, int outlinePx) {
    return outlinePx == 0
      || font.setOutline(outlinePx);
  }

  static void resetOutline(Font font, int outlinePx) {
    if (outlinePx > 0) {
      font.setOutline(0);
    }
  }

  /**
   * Lays out `text` into the reused `fQuads` buffer, growing it if needed.
   * Returns `LayoutResult(false, 0, 0, 0)` on failure.
   */
  LayoutResult layoutQuads(Font font, string text) {
    if (fQuads.length == 0) {
      fQuads.length = 64;
    }
    int w = 0;
    int h = 0;
    int n = yguilib_sdl3_ttf_layout_text(
      font.getHandle(), text.ptr, text.length, fQuads.ptr,
      cast(int)fQuads.length, &w, &h
    );
    if (n > cast(int)fQuads.length) {
      fQuads.length = n;
      n = yguilib_sdl3_ttf_layout_text(
        font.getHandle(), text.ptr, text.length, fQuads.ptr,
        cast(int)fQuads.length, &w, &h
      );
    }
    if (n < 0 || n > cast(int)fQuads.length) {
      return LayoutResult(false, 0, 0, 0);
    }
    return LayoutResult(true, n, w, h);
  }

  /**
   * Fills `glyphs` from `fQuads`. SDL_ttf lays outlined glyphs out
   * `outlinePx` right and below the top-left of the rendered surface,
   * so `dx`/`dy` are shifted back by `outlinePx`.
   */
  void fillRunGlyphs(
    const Font font,
    RunGlyph[] glyphs,
    int outlinePx
  ) const {
    foreach (i, ref g; glyphs) {
      const q = fQuads[i];
      g.dx = q.dstX - outlinePx;
      g.dy = q.dstY - outlinePx;
      g.dw = cast(short)q.dstW;
      g.dh = cast(short)q.dstH;
      g.glyph = q.glyphIndex;
      g.fontSlot = fontSlotFromHandle(font, q.font);
      g.slot = GlyphSlot.init;
      g.srcX = cast(short)q.srcX;
      g.srcY = cast(short)q.srcY;
      g.srcW = cast(short)q.srcW;
      g.srcH = cast(short)q.srcH;
    }
  }

  /// `RunGlyph.fontSlot` of the font with `handle`.
  static ubyte fontSlotFromHandle(
    const Font font,
    const(yguilib_sdl3_ttf_Font)* handle
  ) {
    if (handle is font.getHandle()) {
      return 0;
    }
    foreach (i, f; font.getFallbacks()) {
      if (handle is f.getHandle()) {
        return cast(ubyte)(i + 1);
      }
    }
    assert(false, "glyph of an unknown font");
  }

  size_t getInitialPoolCap() const {
    import std.algorithm.comparison : max, min;

    return max(size_t(64), min(size_t(4096), maxEntries * 16));
  }

  size_t allocGlyphSpan(size_t count) {
    assert(count > 0);
    if (fLiveGlyphs == 0) {
      fPoolUsed = 0;
    }
    if (fPoolUsed + count > fGlyphPool.length) {
      const size_t needed = fLiveGlyphs + count;
      if (fPoolUsed > fLiveGlyphs && needed * 4 <= fGlyphPool.length * 3) {
        compactGlyphPool();
      } else {
        growGlyphPool(needed);
      }
    }
    const size_t offset = fPoolUsed;
    fPoolUsed += count;
    return offset;
  }

  void compactGlyphPool() {
    import std.algorithm.sorting : sort;

    fCompactScratch.clear();
    foreach (ref entry; cache) {
      fCompactScratch.push(CompactEntry(entry.glyphOffset, &entry));
    }
    CompactEntry[] entries = fCompactScratch[];
    sort!((a, b) => a.offset < b.offset)(entries);

    size_t dst = 0;
    foreach (ref item; entries) {
      TextCacheEntry* e = item.entry;
      const size_t src = e.glyphOffset;
      const size_t len = e.run.glyphs.length;
      if (dst != src) {
        foreach (i; 0 .. len) {
          fGlyphPool[dst + i] = fGlyphPool[src + i];
        }
        e.glyphOffset = dst;
        e.run.glyphs = fGlyphPool[dst .. dst + len];
      }
      dst += len;
    }
    assert(dst == fLiveGlyphs);
    fPoolUsed = dst;
    fCompactScratch.clear();
    version (unittest) {
      fCompactionCount++;
    }
  }

  void growGlyphPool(size_t minNeeded) {
    const size_t targetCap = minNeeded + minNeeded / 3 + 1;
    size_t newCap =
      fGlyphPool.length == 0 ? getInitialPoolCap() : fGlyphPool.length * 2;
    while (newCap < targetCap) {
      newCap *= 2;
    }
    auto next = new RunGlyph[newCap];
    size_t dst = 0;
    foreach (ref entry; cache) {
      const size_t len = entry.run.glyphs.length;
      if (len > 0) {
        next[dst .. dst + len] = entry.run.glyphs[];
      }
      entry.glyphOffset = dst;
      entry.run.glyphs = next[dst .. dst + len];
      dst += len;
    }
    assert(dst == fLiveGlyphs);
    fGlyphPool = next;
    fPoolUsed = dst;
  }

  /**
   * Resolves the atlas slot of every glyph of `run` (the font outline is
   * already set). Retries while the atlas grows; after one clear at
   * `fMaxSize` without growing, a second clear flags thrash and empties
   * stale slots so the next use retries.
   */
  void resolveSlots(Font font, int outlinePx, ref TextRun run) {
    bool retriedAtMax = false;
    while (true) {
      const ulong gen = fAtlas.getGeneration();
      const int sizeBefore = fAtlas.getSize();
      size_t changedAt = run.glyphs.length;
      foreach (i, ref g; run.glyphs) {
        Font glyphFont =
          g.fontSlot == 0 ? font : font.getFallbacks()[g.fontSlot - 1];
        const GlyphLookup l = fAtlas.slotFor(glyphFont, outlinePx, g.glyph);
        if (fAtlas.getGeneration() != gen) {
          changedAt = i;
          break;
        }
        g.slot = l.ok ? l.slot : GlyphSlot.init;
      }
      if (changedAt == run.glyphs.length) {
        run.atlasGen = gen;
        return;
      }
      if (fAtlas.getSize() > sizeBefore) {
        retriedAtMax = false;
        continue;
      }
      if (!retriedAtMax) {
        retriedAtMax = true;
        continue;
      }
      foreach (i, ref g; run.glyphs) {
        g.slot = GlyphSlot.init;
      }
      run.atlasGen = unresolvedGen;
      if (!fLoggedThrash) {
        import std.logger : warningf;

        fLoggedThrash = true;
        warningf("TextRunCache: atlas full, text run not resolved");
      }
      return;
    }
  }

  /// Hard cap on `length`, reached only within one frame.
  size_t getHardCap() const {
    return 2 * maxEntries;
  }

  /**
   * Removes the oldest `max(1, maxEntries / 4)` entries not used in the
   * current frame. With none and `length` at `getHardCap()`, it removes
   * the oldest entries regardless; otherwise the cache grows.
   */
  void evictOldest() {
    import std.algorithm.comparison : max, min;
    import std.algorithm.sorting : sort;

    // At the cap every entry is a candidate; stale entries still sort
    // first, since their ticks are below `fFrameStartTick`.
    const bool atCap = cache.length >= getHardCap();
    if (!atCap && fNoStaleEntries) {
      return;
    }
    fEvictScratch.clear();
    foreach (key, ref entry; cache) {
      if (atCap || entry.lastUse < fFrameStartTick) {
        fEvictScratch.push(EvictCandidate(entry.lastUse, key));
      }
    }
    if (!atCap && fEvictScratch.length == 0) {
      fNoStaleEntries = true;
      return;
    }
    EvictCandidate[] cands = fEvictScratch[];
    sort!((a, b) => a.lastUse < b.lastUse)(cands);
    const size_t evictCount = min(max(1, maxEntries / 4), cands.length);
    foreach (ref cand; cands[0 .. evictCount]) {
      removeKey(cand.key);
    }
    fEvictScratch.clear();
  }

  void removeKey(const TextCacheKey key) {
    auto p = key in cache;
    if (p !is null) {
      assert(fLiveGlyphs >= p.run.glyphs.length);
      fLiveGlyphs -= p.run.glyphs.length;
      cache.remove(key);
      if (fLiveGlyphs == 0) {
        fPoolUsed = 0;
      }
    }
  }

  size_t maxEntries = maxCacheEntries;
  TextCacheEntry[TextCacheKey] cache;
  GlyphAtlas fAtlas;
  RunGlyph[] fGlyphPool;
  size_t fPoolUsed;
  size_t fLiveGlyphs;
  /// Incremented on every hit and insert (see `TextCacheEntry.lastUse`).
  ulong fTick = 0;
  /// First tick of the current frame (set by `beginFrame()`).
  ulong fFrameStartTick = 0;
  /// Reused eviction / removal buffer, so evicting rarely allocates.
  ReusableArray!EvictCandidate fEvictScratch;
  /// Reused compaction sort buffer.
  ReusableArray!CompactEntry fCompactScratch;
  /// Reused layout output buffer.
  yguilib_sdl3_ttf_GlyphQuad[] fQuads;
  bool fLoggedThrash;
  bool fNoStaleEntries;
  version (unittest) {
    size_t fCompactionCount;
  }
}

unittest {
  import std.conv : to;
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.internal.gl_test_util : GlTestWindow;

  auto w = GlTestWindow("test_text_cache");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();

  Font fontA = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 12.0f, 1.0f
  );
  scope(exit) fontA.destroy();

  auto tc = new TextRunCache(8, 512, 2048);
  scope(exit) tc.clear();

  // Insert 8 distinct entries (capacity reached)
  tc.beginFrame();
  foreach (i; 0 .. 8) {
    const tex = tc.runFor(fontA, "item" ~ i.to!string, 0);
    assert(tex !is null);
  }
  assert(tc.length == 8);

  // Cache hit on "item0" in a new frame makes it the most recently used
  tc.beginFrame();
  const tex0 = tc.runFor(fontA, "item0", 0);
  assert(tex0 !is null);
  assert(tc.length == 8);

  // Adding 9th item triggers eviction of oldest 25% (8 / 4 = 2 items).
  // "item1" and "item2" were the oldest and should be evicted.
  // "item0" was touched and must still be present.
  const tex8 = tc.runFor(fontA, "item8", 0);
  assert(tex8 !is null);
  assert(tc.length == 7);
  assert(!tc.contains(fontA, "item1", 0));
  assert(!tc.contains(fontA, "item2", 0));
  assert(tc.contains(fontA, "item0", 0));
  assert(tc.contains(fontA, "item8", 0));

  // Destroying fontA and allocating fontB produces distinct font IDs
  Font fontB = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 12.0f, 1.0f
  );
  scope(exit) fontB.destroy();
  assert(fontB.getId() != fontA.getId());
  assert(!tc.contains(fontB, "item0", 0));
}

// Frame protection, hard cap and allocation-free hits (review 1.1, 2.5).
unittest {
  import core.memory : GC;
  import std.conv : to;
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.internal.gl_test_util : GlTestWindow;

  auto w = GlTestWindow("test_text_cache_frames");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();

  Font font = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 12.0f, 1.0f
  );
  scope(exit) font.destroy();

  auto tc = new TextRunCache(8, 512, 2048);
  scope(exit) tc.clear();

  string[] keys;
  foreach (i; 0 .. 40) {
    keys ~= "k" ~ i.to!string;
  }

  // Entries used in the current frame are not evicted: the cache grows.
  tc.beginFrame();
  foreach (i; 0 .. 9) {
    assert(tc.runFor(font, keys[i], 0) !is null);
  }
  assert(tc.length == 9);
  foreach (i; 0 .. 9) {
    assert(tc.contains(font, keys[i], 0));
  }

  // Next frame: only untouched (stale) entries are evicted.
  tc.beginFrame();
  assert(tc.runFor(font, keys[0], 0) !is null);
  assert(tc.runFor(font, keys[1], 0) !is null);
  assert(tc.runFor(font, keys[9], 0) !is null);
  assert(tc.length == 8); // 9 - 2 evicted + 1
  assert(tc.contains(font, keys[0], 0));
  assert(tc.contains(font, keys[1], 0));
  assert(tc.contains(font, keys[9], 0));
  assert(!tc.contains(font, keys[2], 0));
  assert(!tc.contains(font, keys[3], 0));
  foreach (i; 4 .. 9) {
    assert(tc.contains(font, keys[i], 0));
  }

  // Hard cap: one frame with more than 2 * maxEntries strings.
  tc.beginFrame();
  foreach (i; 10 .. 40) {
    assert(tc.runFor(font, keys[i], 0) !is null);
    assert(tc.length <= 16);
  }
  assert(tc.length >= 8);
  assert(tc.contains(font, keys[39], 0));

  // Hits on a cached key do not allocate.
  const string hot = keys[39];
  foreach (_; 0 .. 10) {
    assert(tc.runFor(font, hot, 0) !is null);
  }
  GC.collect();
  const before = GC.stats();
  foreach (_; 0 .. 1000) {
    assert(tc.runFor(font, hot, 0) !is null);
  }
  const after = GC.stats();
  assert(after.allocatedInCurrentThread == before.allocatedInCurrentThread);
  assert(
    after.usedSize + after.freeSize <= before.usedSize + before.freeSize
  );
}

unittest {
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.internal.gl_test_util : GlTestWindow;

  auto w = GlTestWindow("test_text_cache_outline");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();

  Font font = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 24.0f, 1.0f
  );
  scope(exit) font.destroy();

  auto tc = new TextRunCache(8, 512, 2048);
  scope(exit) tc.clear();

  const fill = tc.runFor(font, "Hi", 0);
  const ring = tc.runFor(font, "Hi", 3);
  assert(fill !is null && ring !is null);
  assert(fill !is ring);
  assert(tc.length == 2);
  assert(tc.contains(font, "Hi", 0) && tc.contains(font, "Hi", 3));
  assert(!tc.contains(font, "Hi", 2));
  assert(ring.width == fill.width + 6);
  assert(ring.height == fill.height + 6);
  // the shared font is back to its normal outline
  assert(yguilib_sdl3_ttf_get_font_outline(font.getHandle()) == 0);
  assert(tc.runFor(font, "Hi", 0) is fill);
  assert(tc.runFor(font, "Hi", -1) is null);
  assert(tc.runFor(font, "", 0) is null);
  assert(tc.runFor(null, "Hi", 0) is null);
}

// Runs resolve to atlas slots, are re-resolved after an atlas clear and
// removeFont drops runs and atlas keys.
unittest {
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.internal.gl_test_util : GlTestWindow;

  auto w = GlTestWindow("test_text_cache_atlas");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();

  Font font = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 16.0f, 1.0f
  );
  scope(exit) font.destroy();

  auto tc = new TextRunCache(8, 512, 2048);
  scope(exit) tc.clear();
  assert(tc.getAtlasTexture() == 0);

  const run = tc.runFor(font, "Ag g", 0);
  assert(run !is null && run.glyphs.length == 3);
  assert(tc.getAtlasTexture() != 0 && tc.getAtlasSize() == 512);
  assert(run.atlasGen == tc.getAtlas().getGeneration());
  assert(run.glyphs[0].slot.w > 0 && run.glyphs[1].slot.w > 0);
  // the repeated glyph shares one slot
  assert(run.glyphs[1].slot == run.glyphs[2].slot);
  assert(tc.getAtlas().length == 2);

  tc.getAtlas().clear();
  assert(run.atlasGen != tc.getAtlas().getGeneration());
  const again = tc.runFor(font, "Ag g", 0);
  assert(again is run);
  assert(again.atlasGen == tc.getAtlas().getGeneration());
  assert(again.glyphs[0].slot.w > 0);
  assert(yguilib_sdl3_ttf_get_font_outline(font.getHandle()) == 0);

  tc.removeFont(font.getId());
  assert(tc.length == 0 && tc.getAtlas().length == 0);
}

// Pool compaction preserves surviving RunGlyph data and keeps steady-state
// pool capacity constant under eviction churn.
unittest {
  import std.format : format;
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.internal.gl_test_util : GlTestWindow;

  auto w = GlTestWindow("test_text_cache_pool_churn");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();

  Font font = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 12.0f, 1.0f
  );
  scope(exit) font.destroy();

  auto tc = new TextRunCache(8, 512, 2048);
  scope(exit) tc.clear();

  RunGlyph[][string] snap;
  tc.beginFrame();
  foreach (i; 0 .. 8) {
    const string key = format("item%04d", i);
    const r = tc.runFor(font, key, 0);
    assert(r !is null);
    snap[key] = r.glyphs.dup;
  }
  const size_t steadyCap = tc.getGlyphPoolCapacity();
  assert(steadyCap == 128);
  assert(tc.getLiveGlyphCount() == 64);

  foreach (step; 0 .. 240) {
    tc.beginFrame();
    const size_t beforeCompactions = tc.getCompactionCount();
    const string nextKey = format("item%04d", 8 + step);
    const inserted = tc.runFor(font, nextKey, 0);
    assert(inserted !is null);
    snap[nextKey] = inserted.glyphs.dup;
    assert(tc.getGlyphPoolCapacity() == steadyCap);
    if (tc.getCompactionCount() > beforeCompactions) {
      size_t verified = 0;
      foreach (k, expected; snap) {
        if (tc.contains(font, k, 0)) {
          const r = tc.runFor(font, k, 0);
          assert(r !is null && r.glyphs == expected);
          verified++;
        }
      }
      assert(verified >= 6);
    }
  }
  assert(tc.getCompactionCount() >= 20);
  assert(tc.getGlyphPoolCapacity() == steadyCap);
}

// Overlapping in-place pool compaction (dst < src < dst + len) preserves
// all RunGlyph fields of the shifted long run.
unittest {
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.internal.gl_test_util : GlTestWindow;

  auto w = GlTestWindow("test_text_cache_pool_overlap");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();

  Font font = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 12.0f, 1.0f
  );
  scope(exit) font.destroy();

  auto tc = new TextRunCache(2, 512, 2048);
  scope(exit) tc.clear();

  const string shortStr = "AB";
  const string longStr = "CDEFGHIJKLMNOPQRSTUVWXYZ";

  tc.beginFrame();
  assert(tc.runFor(font, shortStr, 0) !is null);
  const longRun = tc.runFor(font, longStr, 0);
  assert(longRun !is null && longRun.glyphs.length == 24);
  const RunGlyph[] expected = longRun.glyphs.dup;
  assert(tc.getGlyphPoolCapacity() == 64);
  assert(tc.getGlyphPoolUsed() == 26);
  assert(tc.getLiveGlyphCount() == 26);

  const string[4] fillers = [
    "aaaaaaaaaa", "bbbbbbbbbb", "cccccccccc", "dddddddddd"
  ];
  foreach (f; fillers) {
    tc.beginFrame();
    assert(tc.runFor(font, longStr, 0) !is null);
    assert(tc.runFor(font, f, 0) !is null);
  }

  assert(!tc.contains(font, shortStr, 0));
  assert(tc.getCompactionCount() == 1);
  assert(tc.getGlyphPoolCapacity() == 64);
  assert(tc.getGlyphPoolUsed() == tc.getLiveGlyphCount());
  const after = tc.runFor(font, longStr, 0);
  assert(after !is null && after.glyphs.length == expected.length);
  foreach (i, ref g; after.glyphs) {
    assert(g == expected[i]);
  }
}

// removeFont decrements liveGlyphCount and resets glyphPoolUsed when empty.
unittest {
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.internal.gl_test_util : GlTestWindow;

  auto w = GlTestWindow("test_text_cache_pool_remove_font");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();

  Font fontA = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 12.0f, 1.0f
  );
  scope(exit) fontA.destroy();

  Font fontB = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 14.0f, 1.0f
  );
  scope(exit) fontB.destroy();

  auto tc = new TextRunCache(8, 512, 2048);
  scope(exit) tc.clear();

  assert(tc.runFor(fontA, "Hello", 0) !is null);
  assert(tc.runFor(fontB, "World!", 0) !is null);
  assert(tc.getLiveGlyphCount() == 11);
  assert(tc.getGlyphPoolUsed() == 11);

  tc.removeFont(fontA.getId());
  assert(tc.getLiveGlyphCount() == 6);
  assert(tc.getGlyphPoolUsed() == 11);

  tc.removeFont(fontB.getId());
  assert(tc.getLiveGlyphCount() == 0);
  assert(tc.getGlyphPoolUsed() == 0);
}

// clear resets pool capacity, used count, and live glyph count to 0.
unittest {
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.internal.gl_test_util : GlTestWindow;

  auto w = GlTestWindow("test_text_cache_pool_clear");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();

  Font font = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 12.0f, 1.0f
  );
  scope(exit) font.destroy();

  auto tc = new TextRunCache(8, 512, 2048);
  scope(exit) tc.clear();

  assert(tc.runFor(font, "ClearPool", 0) !is null);
  assert(tc.getGlyphPoolCapacity() > 0);
  assert(tc.getGlyphPoolUsed() > 0);
  assert(tc.getLiveGlyphCount() > 0);

  tc.clear();
  assert(tc.getGlyphPoolCapacity() == 0);
  assert(tc.getGlyphPoolUsed() == 0);
  assert(tc.getLiveGlyphCount() == 0);
}

// Mid-run atlas growth, thrash at fMaxSize, onBeforeAtlasReset, >64 quads,
// growGlyphPool, UTF-8, and zero-glyph whitespace runs.
unittest {
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.internal.gl_test_util : GlTestWindow;

  auto w = GlTestWindow("test_text_cache_edge_cases");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();

  Font font = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 28.0f, 1.0f
  );
  scope(exit) font.destroy();

  // Mid-run growth across multiple doublings (64 -> 128 -> 256) + callback.
  auto growTc = new TextRunCache(8, 64, 512);
  scope(exit) growTc.clear();
  int resetCount = 0;
  growTc.onBeforeAtlasReset(() { resetCount++; });

  const growRun = growTc.runFor(
    font, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz", 0
  );
  assert(growRun !is null && growRun.glyphs.length == 52);
  assert(growRun.atlasGen != unresolvedGen);
  assert(growTc.getAtlasSize() >= 256);
  assert(resetCount >= 2);
  foreach (ref g; growRun.glyphs) {
    assert(g.slot.w > 0);
  }

  // Thrash when a single run cannot fit in atlasMax.
  auto thrashTc = new TextRunCache(8, 32, 32);
  scope(exit) thrashTc.clear();
  const thrashRun = thrashTc.runFor(font, "ABCDEFGHIJKLMNOP", 0);
  assert(thrashRun !is null);
  assert(thrashRun.atlasGen == unresolvedGen);
  foreach (ref g; thrashRun.glyphs) {
    assert(g.slot.w == 0);
  }
  thrashTc.clear();

  // fQuads > 64, growGlyphPool (> initialPoolCap == 64), UTF-8, whitespace.
  Font smallFont = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 12.0f, 1.0f
  );
  scope(exit) smallFont.destroy();
  auto poolTc = new TextRunCache(2, 512, 2048);
  scope(exit) poolTc.clear();

  string longText;
  foreach (i; 0 .. 80) {
    longText ~= cast(char)('A' + (i % 26));
  }
  const longRun = poolTc.runFor(smallFont, longText, 0);
  assert(longRun !is null && longRun.glyphs.length == 80);
  assert(poolTc.getGlyphPoolCapacity() > 64);

  const utf8Run = poolTc.runFor(smallFont, "Héllo café — αβγ", 0);
  assert(utf8Run !is null && utf8Run.glyphs.length > 0);
  assert(poolTc.contains(smallFont, "Héllo café — αβγ", 0));

  const wsRun = poolTc.runFor(smallFont, "   ", 0);
  assert(wsRun !is null);
  assert(poolTc.contains(smallFont, "   ", 0));
}

// Glyphs of fallback fonts: slots, outline, scale and removal.
unittest {
  import yguilib.internal.assets : defaultTtfFontData;
  import yguilib.render.internal.gl_test_util : GlTestWindow,
    TestFallbackFonts;

  auto w = GlTestWindow("test_text_cache_fallback");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();
  auto fonts = new TestFallbackFonts();
  scope(exit) fonts.destroy();
  Font font = Font.fromMemory(
    cast(const(void)[])defaultTtfFontData, 16.0f, 1.0f
  );
  scope(exit) font.destroy();
  font.setFallbackFinder(&fonts.find);
  auto tc = new TextRunCache(8, 512, 2048);
  scope(exit) tc.clear();

  assert(tc.runFor(font, "ab", 0).glyphs.length == 2);
  const RunGlyph[] fill = tc.runFor(font, "a\u65E5b", 0).glyphs.dup;
  assert(fill.length == 3);
  assert(fill[0].fontSlot == 0 && fill[1].fontSlot == 1);
  assert(fill[2].fontSlot == 0 && fill[1].slot.w > 0);
  assert(tc.getAtlas().length == 3);

  const RunGlyph ring = tc.runFor(font, "a\u65E5b", 2).glyphs[1];
  assert(ring.fontSlot == 1 && ring.dw > fill[1].dw && ring.slot.w > 0);
  Font fallback = font.getFallbacks()[0];
  assert(yguilib_sdl3_ttf_get_font_outline(font.getHandle()) == 0);
  assert(yguilib_sdl3_ttf_get_font_outline(fallback.getHandle()) == 0);
  // The outline is off again for the next text.
  assert(tc.runFor(font, "\u65E5", 0).glyphs[0].dw == fill[1].dw);

  font.setScale(2.0f);
  const RunGlyph big = tc.runFor(font, "a\u65E5b", 0).glyphs[1];
  assert(big.dw >= 2 * fill[1].dw - 2 && big.dw <= 2 * fill[1].dw + 2);

  tc.removeFont(font.getId());
  tc.removeFont(fallback.getId());
  assert(tc.length == 0 && tc.getAtlas().length == 0);
}
