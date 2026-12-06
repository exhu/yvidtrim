# Phase 01: Mouse Wheel & Click-Activation via `InputSystem`

Move `ScrollableTextBox` raw `mouseWheel` and `mouseButtonDown` handling out of
`ScrollableTextBoxWidgetViewController` into `InputSystem` view events so
`dialogLayer` (`handleInput = true`) blocks hits behind open dialogs.

## Changes

1. **Add `mouseWheel` event support to `MouseEvent` & `InputSystem`:**
   - In `yguilib/source/yguilib/widget/input_components.d`, add `EventId
     mouseWheel;` to `MouseEvent`.
   - In `yguilib/source/yguilib/widget/internal/input_system.d`, handle
     `AppEvent.Kind.mouseWheel` in `handleEventAndUpdateView`:
     - Walk `VisibleWidgets` in reverse from `(ev.wheel.mouseX,
       ev.wheel.mouseY)` to find the topmost `handleInput` widget (stopping at
       `dialogLayer` or any occluding `handleInput` widget).
     - Bubble up `w.parent` from that hit widget until a `w.inputEnabled`
       widget with `w.components.mouseEvent !is null &&
       !w.components.mouseEvent.mouseWheel.isNull` is found (or stop at
       `null`), and emit `passViewEvent` with `MouseEvent.AppEventViewValue`
       carrying `relX = ev.wheel.x`, `relY = ev.wheel.y`, and local/window pos.
2. **Route `ScrollableTextBox` wheel & click-activation via `view` events:**
   - In `yguilib/source/yguilib/controls/scrollable_textbox.d`:
     - Register internal `mouseDown` and `mouseWheel` `EventId`s in
       `ScrollableTextBoxEvents` and wire them on the textbox root's
       `MouseEvent` component in `ScrollableTextBoxBuilder`.
     - Handle those `view` events in `ScrollableTextBoxWidgetViewController`
       and remove the raw `AppEvent.Kind.mouseButtonDown` and
       `AppEvent.Kind.mouseWheel` branches from `handleEvent`.
3. **Tests:**
   - Add unit tests in `input_system.d` for `mouseWheel` hit-testing, parent
     bubbling, and occlusion by a `handleInput` overlay (`dialogLayer`).
   - Add/update unit tests in `scrollable_textbox.d` verifying wheel scrolling
     and click-activation work inside a dialog and are blocked behind it.

## Verification

- Run `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` and
  confirm all static checks, build, and tests pass.
