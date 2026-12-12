# Phase 03: Persistent Captured Viewport Mode

## Goal
Implement persistent viewport capture mode so a widget (3D viewport, game
view) can persistently capture relative mouse motion and keyboard/command
input beyond press-only `CursorCapture.lock`, with `Esc` and `F6` leaving
capture and restoring focus navigation.

## Guidelines
- Read `codestyle.md` and `.agents/skills/gui-widget/SKILL.md` before editing.
- Built-in widget components live in `yguilib/source/yguilib/widgets/` as
  fields on `WidgetComponents`, and built-in systems live in
  `yguilib/source/yguilib/widgets/internal/`.
- Keep lines <= 80 columns, no overloaded functions, no default parameter
  values, `getXxx`/`setXxx` accessors.

## Tasks

### 1. `ViewportCapture` component & `WidgetBuilder` support
- `yguilib/source/yguilib/widgets/input_comp.d`:
  - Add `final class ViewportCapture : WidgetComponent`:
    - `string contextName;` (empty means `capturedInputContext` = `"captured"`)
    - `bool captureOnClick;` (when true, a left click on the widget requests
      entering captured mode)
    - `EventId captureEntered;` (view event sent to widget when capture starts;
      null = none)
    - `EventId captureLeft;` (view event sent to widget when capture ends;
      null = none)
- `yguilib/source/yguilib/widgets/widget.d`:
  - Add `ViewportCapture viewportCapture;` to `WidgetComponents` (alongside
    `Focus`, `MouseEvent`, etc.).
- `yguilib/source/yguilib/widgets/builder.d`:
  - Add fluent builder method(s), e.g.
    `ref WidgetBuilder viewportCapture(string contextName, bool captureOnClick)`
    and `ref WidgetBuilder onViewportCapture(EventId entered, EventId left)`
    (ensuring `handleInput = true` when `captureOnClick` is set).

### 2. `UiSystem` persistent capture API
- `yguilib/source/yguilib/uisystem.d` & `uisystem_impl.d`:
  - Add to `UiSystem` (and `WidgetSystemHost` if systems need `getCapturedWidget`
    / `enterCapturedMode` / `leaveCapturedMode`):
    - `void enterCapturedMode(Widget target);`
    - `void leaveCapturedMode();`
    - `Widget getCapturedWidget();`
  - Implement in `UiSystemImpl`:
    - `enterCapturedMode(Widget target)`:
      - Asserts `target !is null`, `!target.getReleased()`,
        `target.components.viewportCapture !is null`.
      - If `!target.inputEnabled || !isEffectivelyVisible(target)` or
        `hasInputContext(dialogInputContext)`, no-op (log trace).
      - If already capturing `target`, no-op; if capturing another widget, call
        `leaveCapturedMode()` first.
      - Remember `fPreCaptureFocus = focusSystem.getFocusedWidget()` and call
        `focusSystem.clearFocus()`.
      - Store `fCapturedWidget = target`, resolve `fCapturedContext =
        vp.contextName.length > 0 ? vp.contextName : capturedInputContext`.
      - `pushInputContext(fCapturedContext, true)`.
      - Inform `inputSystem.setPersistentCapture(target)` (engages
        `SDL_CaptureMouse(1)` + `SDL_SetWindowRelativeMouseMode(1)`).
      - If `!vp.captureEntered.isNull`, post view event via `passViewEvent`.
    - `leaveCapturedMode()`:
      - No-op if `fCapturedWidget is null`.
      - Save `Widget prev = fCapturedWidget`, `string ctx = fCapturedContext`,
        `Widget prevFocus = fPreCaptureFocus`.
      - Clear `fCapturedWidget = null`, `fCapturedContext = null`,
        `fPreCaptureFocus = null`.
      - `inputSystem.clearPersistentCapture()` (disables relative mode &
        capture, warps cursor back).
      - `popInputContext(ctx)` (which also releases held bindings in `ctx`).
      - Restore focus: if `prev` is still alive/visible/focusable, focus `prev`
        (else `prevFocus` if still alive/visible/focusable), with focus
        visible so keyboard navigation resumes immediately.
      - If `!prev.getReleased()` and `prev.components.viewportCapture !is null`
        and `!prev.components.viewportCapture.captureLeft.isNull`, post view
        event via `passViewEvent`.
    - Update `getInputMode()`:
      - `dialogInputContext` -> `InputMode.modalDialog`
      - `fCapturedWidget !is null` -> `InputMode.capturedViewport`
      - `getFocusedWidget() !is null` -> `InputMode.widgetFocus`
      - else -> `InputMode.normal`
    - Auto-leave triggers:
      - `onWidgetReleased(w)`: if `w is fCapturedWidget`, leave captured mode
        cleanly.
      - `AppEvent.Kind.windowFocusLost`: if `fCapturedWidget !is null`, call
        `leaveCapturedMode()`.
      - `showDialog`: if `ui.getCapturedWidget() !is null`, call
        `ui.leaveCapturedMode()` before showing the dialog.
      - `postLayout` in `InputSystem`: if captured widget became hidden or
        disabled, trigger `leaveCapturedMode()`.

### 3. `InputSystem` persistent relative capture & `captureOnClick`
- `yguilib/source/yguilib/widgets/internal/input_system.d`:
  - Add persistent capture state (`Widget fPersistentCapture`,
    `PointF fPersistentOrigin`, `uint fPersistentWindowId`).
  - `setPersistentCapture(Widget w)` / `clearPersistentCapture()`.
  - `syncCursorCapture()` considers `fPersistentCapture !is null` as wanting
    `CursorCapture.lock` (even when no mouse button is pressed).
  - When `fPersistentCapture !is null`:
    - `handleMouseMotion`: skip hover/hit-test; if `fPersistentCapture` has
      `MouseEvent` with `!mouseMove.isNull`, post `mouseMove` with `relX`,
      `relY` directly to `fPersistentCapture`!
    - `handleMouseButton` / `handleMouseWheel`: route directly to
      `fPersistentCapture` (if it has matching `MouseEvent` ids) without
      hit-testing other widgets.
  - When NOT in persistent capture and a left-button press hits a widget with
    `ViewportCapture.captureOnClick == true`, call
    `host.enterCapturedMode(hitWidget)`.

### 4. `FocusSystem` interaction (`Esc` / `F6` leave capture)
- `yguilib/source/yguilib/widgets/internal/focus_system.d`:
  - In `handleCaptureEvent`:
    - When `host !is null && host.getCapturedWidget() !is null`:
      - Plain `Esc` (`Keycode.escape`, no mods, non-repeat `keyDown`):
        call `host.leaveCapturedMode()` and consume the event!
      - `F6` or `Shift+F6` (non-repeat `keyDown`):
        call `host.leaveCapturedMode()`, then run the `F6`/`Shift+F6` focus
        group jump so focus lands cleanly on the next/previous group, and
        consume the event!
      - `Tab` / `Shift+Tab`: do NOT consume (return `SystemEventResult(false,
        false)`), so `CommandKeySystem` can handle `Tab` in `"captured"`.

### 5. Unit Tests
- Add comprehensive `unittest`s in `uisystem_impl.d`, `input_system.d`, and
  `focus_system.d`:
  - Enter/leave capture lifecycle, `InputMode.capturedViewport`, view events.
  - Relative `mouseMotion` routed to captured widget with `relX`/`relY`, no
    hover leaks to sibling widgets.
  - `Esc` leaves capture and restores focus; `F6` leaves capture and moves to
    next focus group; `Tab` passes through to `"captured"` bindings.
  - Auto-leave on `windowFocusLost`, widget release, widget hide/disable, and
    `showDialog`.

## Verification
Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
All static checks, C tests, and D builds/unittests must pass.
