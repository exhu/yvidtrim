# debugdraw-screenshot phase 03

Overview: plans/debugdraw-screenshot.md. Read AGENTS.md and codestyle.md first.

## Phase 03: migrate guidemo, wire yvidtrim, docs
- **guidemo**:
  - Remove `DebugDrawMode` from `model.d` and add
    `string debugDrawLabel = "off"`.
  - Remove the F1 and F12 handling from `DemoController`, along with
    `toggleDebugDraw` and `screenshotPathFromTime` and their tests. Move the
    relevant test coverage into the Phase 01 and 02 tests.
  - Remove `DemoView.updateDebugDraw` and its test (`view.d:101-138`,
    `290-321`).
  - Remove `syncPageDebugDraw` from `common.d`. Keep `syncPageShellView` for
    visibility only, and update its tests.
  - In `guidemoapp.d`, push a `ScreenshotController` (defaults) and a
    `DebugDrawController` with the targets `"all" -> demoView root` and
    `"page" -> active page root`. The page root is looked up from the
    registered pages using `tracker.model.activePage`.
  - The change callback edits `DemoModel.debugDrawLabel` and commits.
  - Push both controllers last, so they see keys before page controllers do.
  - Change `formatGlobalHints` to take the label and show `[Alt+F12] Debug
    draw: %s | [F12] Screenshot`, and update its test in
    `demo_model_helpers.d:81`.
- **yvidtrim**: in `source/yvidtrim/app.d`, after `MainController` is pushed
  (around line 98), push both controllers with their default builders.
  `MainController` does not consume Ctrl/Alt/Gui combos it does not handle
  (`controller.d:311`), so there is no conflict.
- **ARCHITECTURE.md**:
  - Add the `yguilib.utils` modules.
  - Update line 23, which describes guidemo's F1/F12.
  - Update lines 173-176 if needed.
  - Keep the file under 250 lines.
- **TODO.md**: remove item 1.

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

## Notes from phases 01-02
- APIs: `yguilib.events.keyboard.KeyShortcut`;
  `yguilib.utils.screenshot` (`ScreenshotControllerBuilder.make(ui)
  .withShortcut/.withDirectory/.withPrefix.build()`, `pngPathFromPrefixTime`);
  `yguilib.utils.debugdraw` (`DebugDrawControllerBuilder.make(ui)
  .withShortcut/.withTarget(name, resolver)/.withChangeCallback(cb).build()`,
  `DebugDrawState` with `label()`).
- `DebugDrawController.update()` re-resolves targets; it only runs when a
  model update is requested (e.g. guidemo page switch returns `update`), so
  verify the page overlay follows Tab/number page switches.
- Both new controllers pass on non-matching events without calling
  `super.handleEvent`.
- guidemo already imports `pngPathFromPrefixTime` from yguilib; remove
  guidemo's `screenshotPathFromTime` wrapper with the F12 handling.
