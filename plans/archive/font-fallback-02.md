# Phase 2: fallbacks in `Font`, text runs and the atlas

Overview: [font-fallback.md](font-fallback.md) (read "Facts measured").
Needs phase 1. Result: with a finder set, missing characters are measured and
drawn from other fonts. The only finder so far is in tests.

All paths are under `yguilib/source/yguilib/render/`.

## Types (`font.d`)

```d
/// A font file and the face within it (`.ttc` collections have several).
struct FontFile {
  string path;
  int faceIndex;
}

/// Finds a font that has `codePoint`; null result when there is none.
/// Called on the main thread.
alias FallbackFinder = Nullable!FontFile delegate(dchar codePoint);
```

`Font.fromFile` takes only a path today: add `Font.fromFontFile(FontFile,
ptSize, scale)` and let `fromFile` call it with face 0.

## `Font`

- `setFallbackFinder(FallbackFinder)`, null for none. Set by `FontManager`.
- `ensureCoverage(string text)`, `package(yguilib)`:
  1. No finder, or text all ASCII: return.
  2. Decode with replacement characters, as file names can be malformed.
  3. Skip code points already checked (a per-font set) and those never drawn
     alone: controls, U+200B-200F, U+2028-202E, U+2060-206F, U+FE00-FE0F,
     U+FEFF, private use, U+E0000-E0FFF.
  4. If `has_glyph` is false, ask the finder. If that file is already a
     fallback, do nothing. Otherwise open it at the same size and scale, check
     that it is scalable and has the glyph, then add it.
  5. A file that fails to open is logged once and not tried again.
- Call it before every SDL_ttf measure or layout: `Font.measureText` and
  `TextRunCache.runFor` (only on a cache miss). `measureText` is `const` today
  and must lose it; fix the callers. This order avoids fact 1.
- `setScale`: fallbacks first, then the font (fact 2). If a fallback fails, log
  it and continue.
- A `setOutline(int px)` that does the same for outlines, used by
  `TextRunCache.applyOutline` and `resetOutline`.
- `destroy()` closes the font first, then its fallbacks, and clears the list.
- `getFallbacks()` for the cache and the font manager.

Fallbacks are owned by one `Font` and are not shared: SDL_ttf needs the same
size on both. They have no fallbacks of their own.

## `FontManager`

- `setFallbackFinder(FallbackFinder)`: stored, given to every font opened later
  and to the cached ones. Lookups are cached here per code point, including
  failures, so that each font size does not ask the system again.
- `destroyFont` reports the ids of the fallbacks to `fOnFontDestroyed` too, or
  their atlas slots would stay.
- Fonts given to `Renderer.setDefaultFont` belong to the caller and get no
  finder. Say so in the doc comment.

`Renderer` forwards `setFallbackFinder`.

## `TextRunCache` and `GlyphAtlas`

- `RunGlyph` gets `ubyte fontSlot`: 0 is the font, `i + 1` its fallback `i`.
  `fillRunGlyphs` finds it by comparing `quad.font` with the handles. Limit a
  font to 255 fallbacks.
- `resolveSlots` calls `slotFor` with that font. `GlyphKey` already has the
  font id, so the atlas needs no change.
- Runs need no invalidation when a fallback is added: any run made earlier had
  all of its characters checked first.

## Tests

Use the test font from phase 1 through a finder that counts its calls:

- `日` is wider than 0 and draws pixels; the finder is asked once per code
  point, even with two sizes and repeated draws.
- A finder that returns null: same size and quads as without a finder, and it
  is not asked again.
- Measure `ab` first, then `a日b`: the second has a glyph with `fontSlot` 1.
- `setScale(2)` doubles the `日` quad (allow 1 px); an outline enlarges it.
- Destroying the font reports both ids and empties the atlas of both.
- Malformed UTF-8 and a missing file do not throw.
- Canvas `fillText` and `strokeText` with `日` draw pixels.

Run `--bench textbench` before and after: ASCII text must not get slower.

## Done when

`run_verify.d --checks` passes and the benchmark is within noise.
