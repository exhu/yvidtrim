# debugdraw-screenshot phase 01

Overview: plans/debugdraw-screenshot.md. Read AGENTS.md and codestyle.md first.

## Phase 01: KeyShortcut and ScreenshotController
- **`KeyShortcut` struct**, added to `yguilib/source/yguilib/events/keyboard.d`
  (shared by both utils, so it is not duplicated):
  - Fields: `Keycode key; Scancode scancode; ushort mods;`
  - `bool matches(in AppEvent ev) const`:
    - The event must be `keyDown` and not `repeat`.
    - The key matches on keycode or scancode, the same way as
      `isKeyMatch` in `controls/scrollable_textbox.d:1256`.
    - Modifiers must match exactly after masking to ctrl/shift/alt/gui, and
      each side counts as either side (`Keymod.alt` etc.). Num, caps, scroll
      and mode are ignored.
  - Add unittests.
- **New module `yguilib/source/yguilib/utils/screenshot.d`** (`yguilib.utils.screenshot`):
  - `struct ScreenshotControllerBuilder`:
    - Created with `static make(UiSystem)`.
    - `ref withShortcut(KeyShortcut) return` can be called more than once. If
      it is never called, the shortcut is plain F12.
    - `ref withDirectory(string) return` sets the save directory. The default
      is `"."`.
    - `ref withPrefix(string) return` sets the file name prefix. The default is
      `"screenshot"`.
    - `ScreenshotController build()`.
  - `final class ScreenshotController : DefaultController`:
    - On a matching key it builds the path and calls
      `uiSystem.requestScreenshot(path)`, then returns `nothing` and consumes
      the event.
    - The path is `buildPath(dir, "<prefix>-YYYYMMDD-HHMMSS.png")`.
    - If that file already exists, add a suffix `-2`, `-3`, and so on.
    - Create the directory with `mkdirRecurse` if it is missing. On failure,
      log the error and do not throw.
  - Move `pngPathFromPrefixTime` out of `source/guidemo/common.d:237` into this
    module as a public helper, and keep guidemo's canvas page using it.
- Add the module to `yguilib_src` in `yguilib/meson.build`. The tests then run
  under `yguilib_test` automatically.
- **Tests**:
  - Use a recording `UiSystem` wrapper around `makeHeadlessUiSystem()`, as in
    the `RecordingUiSystem` pattern from `source/guidemo/controller.d:255`.
  - Check that F12 records one path, that a wrong modifier is ignored, and
    that custom directory and prefix are used.
  - Check that the collision suffix works, using a temporary directory.

## Constraints to respect
- Follow `codestyle.md`:
  - No default params and no overloads.
  - Use `@disable this()` with a ctor that takes the builder by `ref`.
  - Add a null-asserting `invariant`.
  - Max 80 columns.
  - Order sections public, then protected, then private.
- Do not add `package.d` for `utils` and do not use `public import`.
- The utils modules must not import `yguilib.app` or `yguilib.window`. They
  only reach the window through `UiSystem.mainWindow`.
- In GL tests, add the `scope(exit)` that ends render targets.

## Verification
- After each phase, run
  `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`. It must
  pass the static checks and the build, and all meson tests with a timeout.
- Smoke test guidemo: `run_verify.d --run guidemo` with
  `SDL_LOGGING=app=trace`.
  - Alt+F12 should cycle off, all, all+hidden, page, page+hidden.
  - The footer label should update.
  - The page overlay should follow page switches (Tab).
  - F12 should write `screenshot-*.png` to the current directory.
  - Plain F12 must not toggle debug draw.
- Smoke test yvidtrim: `run_verify.d --run yvidtrim -- <video>`. Check that
  Alt+F12 shows the overlays and that F12 saves a PNG.
