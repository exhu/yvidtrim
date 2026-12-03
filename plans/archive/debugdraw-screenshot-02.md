# debugdraw-screenshot phase 02

Overview: plans/debugdraw-screenshot.md. Read AGENTS.md and codestyle.md first.

## Phase 02: DebugDrawController
- **New module `yguilib/source/yguilib/utils/debugdraw.d`** (`yguilib.utils.debugdraw`).
- **`struct DebugDrawControllerBuilder`**:
  - Created with `static make(UiSystem)`.
  - `withShortcut(KeyShortcut)` can be called more than once. The default is
    Alt+F12.
  - `withTarget(string name, Widget delegate() resolver)` can be called more
    than once. The resolver may return null, meaning "nothing to draw now".
    It must be resolved again on every `update()`, so guidemo's "active page"
    can follow page switches.
  - If no target is added, the default target is
    `"all" -> ui.mainWindow.rootWidget`, and it is null-safe.
  - `withChangeCallback(void delegate(DebugDrawState))` is optional and can be
    null.
  - `build()`.
- **`struct DebugDrawState`**:
  - Fields: `bool active; size_t targetIndex; bool drawHidden;`
  - `string label() const`, which returns e.g. `"off"`, `"all"`,
    `"all+hidden"` or `"pages"`.
- **`final class DebugDrawController : DefaultController`**:
  - The shortcut cycles through `off -> t0 -> t0+hidden -> t1 -> t1+hidden ->
    off`. With the targets [all, active page] this matches guidemo's current
    5 modes exactly.
  - It places a single `DebugDrawComponent` (`enabled`, `recursive`, with
    `drawHidden` set) on the resolved widget. It removes the component from
    the widget it applied it to before, then calls
    `update(WidgetUpdateScope.visuals)`.
  - It tracks the applied widget. In `update()` it resolves the current target
    again, and if it changed, it moves the component.
  - `onWidgetReleased` drops the reference to the applied widget if that
    widget is released.
  - It returns `update` and consumes the event when the shortcut matches, and
    calls the change callback.
  - It exposes `DebugDrawState state() const`.
  - If the build is not a debug build, it logs the same release-build warning
    as `guidemo/controller.d:165`.
- Add the module to `yguilib/meson.build`.
- **Tests** (headless UI, `WidgetFixture`-style or a plain widget tree):
  - Check the full cycle and that the component moves between two targets.
  - Check that it follows the resolver to a different widget, and that a null
    resolver clears the component.
  - Check that a released widget is handled.
  - Check that the callback fires and that the state labels are correct.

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

## Notes from phase 01
- `KeyShortcut` is in `yguilib.events.keyboard`; reuse it.
- For non-matching events return `HandleResult(nothing, consume=false)`; do
  NOT call `super.handleEvent` (DefaultController returns `quit` on
  windowClose, which would short-circuit other controllers). See
  `yguilib/source/yguilib/utils/screenshot.d` for the pattern and its
  `version(unittest)` recording UiSystem approach.
