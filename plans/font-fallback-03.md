# Phase 3: system font lookup with fontconfig

Overview: [font-fallback.md](font-fallback.md) (read "Facts measured").
Needs phase 2. Use the `wrap-c-lib` skill. Result: a finder that asks the
system. It is not turned on yet.

## C wrapper (`yguilib/yguilib-clibs/yguilib_fontconfig.[ch]`)

```c
/* Finds a scalable, non-color font that has code_point.
 * Returns 1 if found, 0 if there is none, -1 on error (also when built
 * without fontconfig). path receives a null-terminated UTF-8 path; if cap is
 * too small the result is -1. */
int yguilib_fontconfig_find_font(
  uint32_t code_point, char *path, size_t cap, int *face_index);

/* Frees the configuration; a later find loads it again. */
void yguilib_fontconfig_quit(void);
```

- Load with `FcInitLoadConfigAndFonts` on the first call and keep the
  `FcConfig*`. Do not call `FcFini`: other libraries in the process may use
  fontconfig.
- Pattern: family `sans-serif`, a charset with the code point, `FC_COLOR`
  false, `FC_SCALABLE` true; then `FcConfigSubstitute`, `FcDefaultSubstitute`
  (adds the user's language, which picks the CJK variant) and `FcFontMatch`.
- Check the result (fact 9): its charset has the code point, it is not a color
  font and it is scalable. Otherwise return 0.
- `FC_INDEX` holds a named instance in its upper 16 bits. Return only the
  lower 16, which is the face.

## Build

- `yguilib/yguilib-clibs/meson.build`: `dependency('fontconfig', required :
  false)`. If found, compile with `-DYGUILIB_HAVE_FONTCONFIG`; the library is
  always built, as a stub without it.
- `tools/build_clibs.d`: add `libyguilib_fontconfig.a`, and the `fontconfig`
  flags only if pkg-config has it (see the optional `egl` call). A missing
  package must not fail the build. An existing `_clibs` needs `--reconfigure`.
- README "Dependencies": fontconfig is optional and what is lost without it.

## D

- Binding: `yguilib/source/yguilib/clibs/fontconfig.d`.
- `yguilib/source/yguilib/render/internal/system_fonts.d`:
  `Nullable!FontFile systemFontFromCodePoint(dchar codePoint)`, which logs an
  error only once.
- Nothing has to call `yguilib_fontconfig_quit`: the D code never shuts SDL_ttf
  down either. It exists for the C test, so leak checkers stay quiet.

## Tests

They must pass on a machine without fontconfig or CJK fonts:

- C and D: a result of 1 gives a path that exists. U+10FFFF is never found.
  A `cap` of 1 gives -1 or 0. NULL arguments give -1.
- `A` is found when any font is installed; accept 0 and -1 too, but print them.
- Build and test the stub once with fontconfig disabled in a separate Meson
  directory under the scratch folder.

## Done when

`run_verify.d --checks --reconfigure` passes, with the stub as well.
