# Font fallback from system fonts

Draw characters that the current font lacks (CJK, Arabic, Devanagari, ...)
with fonts installed on the system. Main case: file names in yvidtrim.
Source: `documentation/gui-arc-review.md` 8.4 and step 6 of section 9.

## Status

| Phase | Content | Status |
|-------|---------|--------|
| [1](font-fallback-01.md) | SDL_ttf wrapper | done |
| [2](font-fallback-02.md) | fonts, runs, atlas | done |
| [3](font-fallback-03.md) | system font lookup | done |
| [4](font-fallback-04.md) | turn on, check, docs | done |

Run each phase in a fresh subagent given only its phase file. After each one:
`run_verify.d --checks`, update this table and commit to main (the user agreed
to one commit per completed phase). Never push.

## Design

```
text -> Font.ensureCoverage(text)          ASCII: returns at once
          | code point not seen before and not in the font or its fallbacks
          v
        FallbackFinder (set by FontManager)  Nullable!FontFile
          |  system: fontconfig      tests: fixed test font
          v
        open the file at the same size, add it as an SDL_ttf fallback
          v
measure / layout -> quads, each naming the font that has the glyph
          v
atlas slot keyed by the id of that font
```

- **On demand.** A system can have hundreds of fonts, so a fallback is opened
  only when a text needs it. A failed lookup is remembered.
- **The finder is injected.** Without one nothing changes, so unit tests do not
  depend on the fonts of the machine. `Window` installs the system finder.
- **fontconfig is optional at build time** and gets its own wrapper library.
  Without it (Windows, macOS) the finder finds nothing, as today.

## Facts measured with SDL_ttf 3.2.2

Primary font GoogleSansCode, fallback NotoSansCJK, 16 pt.

1. **Order matters.** A character laid out before the fallback was added stays
   a missing-glyph box afterwards. `TTF_FontHasGlyph` does not cause this.
   Setting the outline to 1 and back to 0 clears it. So: ensure coverage before
   the first measure or layout of a text.
2. **Size and outline are not passed on** to fallbacks. Set them on the
   fallbacks first, then on the font, with no layout in between. The other way
   round leaves stale glyphs if a layout happens between the two calls.
3. **Baselines are not aligned.** Each glyph is placed by the ascent of its own
   font: CJK (ascent 19) sits 3 px too low next to ours (ascent 16). The
   wrapper must add `ascent(font) - ascent(glyph font)` to `dst_y`.
4. The text height stays that of the primary font (21 px; the CJK font is 24).
5. `yguilib_sdl3_ttf_layout_text` now drops quads of other fonts.
6. `TTF_FontHasGlyph` also looks in the fallbacks.
7. Closing a fallback before its parent did not crash; the parent then draws
   missing-glyph boxes again.
8. **Color emoji fonts do not scale**: NotoColorEmoji gives 136x128 images at
   16 pt and makes the line 128 px high. They must be rejected.
9. fontconfig: 6 ms to initialize, about 0.5 ms per lookup, 1 ms to open the
   CJK font. It always returns some font, even for code points that none has,
   and `color=false` is only a preference: check both in the result.

10. The text gets a few pixels higher with some fallbacks (Arabic, Hindi), so
    nothing was cut off in a clip rect of the measured size.
11. SDL_ttf without HarfBuzz (`TTF_GetHarfBuzzVersion` gives 0.0.0) does not
    join Arabic letters or place combining marks. The one in `~/.local` here is
    built that way.
12. First text with new scripts: 2 to 6 ms, then about 0.1 ms to measure.

## Out of scope

- Color emoji. Emoji use a monochrome font if one is installed (DejaVu Sans
  has many). Color needs scaled images and a shader flag that skips the tint.
- Right-to-left caret movement, system fonts on Windows and macOS, choosing
  the UI font from system fonts.

## Test font

`yguilib/assets/yguilib/fonts/TestCjkSubset.otf` (4 KB, made in phase 1) has
only 日本語, which GoogleSansCode lacks. See `fonts/README.txt` there.

## TODO.md

No item is completed. "Extended font management (proper name, styles)" stays;
`FontFile` from phase 2 is a possible base for it.
