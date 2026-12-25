# Phase 1: SDL_ttf wrapper

Overview: [font-fallback.md](font-fallback.md) (read "Facts measured").
Use the `wrap-c-lib` skill. Result: C code can add a fallback font and lay out
mixed text with correct baselines. The D side behaves as before.

## Test font

- `yguilib/assets/yguilib/fonts/TestCjkSubset.ttf`: subset of Noto Sans CJK JP
  Regular with only `U+65E5 U+672C U+8A9E` (日本語). A `.ttc` needs
  `--font-number=0`. Ask the user first, see the overview.
- Note its origin in `fonts/README.txt`; it is OFL, like `OFL.txt` there.
- Import it in D only inside `version (unittest)`, so binaries do not grow.

## Wrapper changes (`yguilib/yguilib-clibs/yguilib_sdl3_ttf.[ch]`)

```c
/* face_index: face within a collection (.ttc); 0 for plain fonts. */
yguilib_sdl3_ttf_Font *yguilib_sdl3_ttf_open_font_face(
  const char *file, int face_index, float pt_size);

/* 0 on success, -1 on error. Order of adding is order of use. */
int yguilib_sdl3_ttf_add_fallback(
  yguilib_sdl3_ttf_Font *font, yguilib_sdl3_ttf_Font *fallback);

/* 1 if the font or one of its fallbacks has the code point, else 0. */
int yguilib_sdl3_ttf_has_glyph(
  const yguilib_sdl3_ttf_Font *font, uint32_t code_point);

/* 1 if the font has scalable outlines, else 0. */
int yguilib_sdl3_ttf_is_scalable(const yguilib_sdl3_ttf_Font *font);
```

- `open_font_face` uses `TTF_OpenFontWithProperties` with
  `TTF_PROP_FONT_CREATE_FILENAME_STRING`, `..._SIZE_FLOAT` and
  `..._FACE_NUMBER`. Destroy the properties afterwards.
- `GlyphQuad` gets `const yguilib_sdl3_ttf_Font *font`: the font that owns
  `glyph_index`. Put it first to avoid padding inside the struct.
- `layout_text`: remove the `glyph_font != font` filter, fill `font`, and add
  `TTF_GetFontAscent(font) - TTF_GetFontAscent(glyph_font)` to `dst_y` (0 for
  the font itself). Skip quads whose `glyph_font` is NULL.
- Document NULL handling for every new pointer.

## D binding (`yguilib/source/yguilib/clibs/sdl3_ttf.d`)

Mirror the functions and the struct, and update its `static assert`s for size
and offsets. Nothing calls the new functions yet. Without fallbacks every quad
belongs to the font itself, so the text cache needs no change.

## Tests (`yguilib_sdl3_ttf_test.c`)

- Without the fallback: `has_glyph(font, 0x65E5)` is 0. After: 1.
- Lay out `a日b`: three quads; the fonts are primary, fallback, primary.
- Baseline: open the test font alone and lay out `日`. Its `dst_y` minus its
  ascent equals the mixed `dst_y` minus the primary's ascent.
- `open_font_face`: index 0 works; a bad index, NULL and size 0 return NULL.
- NULL arguments return the documented values.

## Done when

`run_verify.d --checks` passes and existing pixel tests are unchanged.
