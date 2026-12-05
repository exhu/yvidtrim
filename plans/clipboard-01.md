# Phase 1: clipboard wrapper, binding, UiSystem API, tests

Overview: `plans/clipboard.md`. Read `AGENTS.md` and `codestyle.md` first.
Use the `wrap-c-lib` skill for the C wrapper and D binding changes.

## Steps
1. **C wrapper** `yguilib/yguilib-clibs/yguilib_sdl3.{h,c}`, next to
   `yguilib_sdl3_start_text_input`:
   - `int yguilib_sdl3_set_clipboard_text(const char *text)`: -1 if
     `!g_sdl_initialized` or `!text`; else
     `SDL_SetClipboardText(text) ? 0 : -1`.
   - `char *yguilib_sdl3_get_clipboard_text(void)`: NULL if not
     initialized or `!SDL_HasClipboardText()`; else
     `SDL_GetClipboardText()`; if that is empty, free it and return NULL.
     Caller frees the result with `yguilib_sdl3_free`.
   - `void yguilib_sdl3_free(void *p)`: `SDL_free(p)`.
   - Header doc comments in the existing style.
   - `yguilib_sdl3_test.c`: NULL text returns -1; after init, set
     "h\xc3\xa9llo", read it back, compare, free. Skip gracefully if the
     environment has no video/clipboard backend (follow how the existing
     tests handle that).
2. **D binding** `yguilib/source/yguilib/clibs/sdl3.d`: the three externs,
   next to `yguilib_sdl3_start_text_input`.
3. **Window** `yguilib/source/yguilib/window.d`, next to `startTextInput`:
   - `bool setClipboardText(string text)`: `toStringz` + wrapper call.
   - `string clipboardText()`: wrapper call; null on NULL; else
     `fromStringz(p).idup` with the C string freed in `scope(exit)`.
4. **UiSystem API** `yguilib/source/yguilib/uisystem.d`: new
   `interface ClipboardControl`, extended by `UiSystem`, with doc comments
   (main-thread only):
   - `void setClipboardText(string text)`: puts UTF-8 text on the system
     clipboard; empty text clears it.
   - `string clipboardText()`: clipboard text, or null when empty/not text.
5. **Impl** `yguilib/source/yguilib/internal/uisystem_impl.d`: with a main
   window forward to `fMainWindow`; headless (null window) use an
   in-process `string fHeadlessClipboard` (empty stored as null).
   `warningf` when the SDL set fails.
6. **Tests**: unittest in `uisystem_impl.d` using `makeHeadlessUiSystem()`
   (or `new UiSystemImpl(null)`): null initially; "abc" after
   `setClipboardText("abc")`; null after `setClipboardText("")`.
7. **Docs**: one line about the clipboard API in the UiSystem part of
   `ARCHITECTURE.md` (keep < 250 lines). Remove item 1 from `TODO.md`.

## Verification
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
  must pass (static checks, build, all Meson tests).
- Do not commit.
