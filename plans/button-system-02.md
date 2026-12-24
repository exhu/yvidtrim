# Phase 2. `PressAction`: trigger, repeat, command

- `widgets/input_comp.d`: `PressAction` component with `event` or `command` +
  registry + tracker, `trigger`, `repeat`. Rename `ButtonTrigger` to
  `PressTrigger` and `ButtonRepeat` to `PressRepeat`.
- `widgets/internal/press_action_system.d`: `PressActionSystem`
  - `pressBegan(w, source)`: with the `press` trigger, fire and start repeat.
  - `pressEnded(w, source, activated)`: stop repeat; with the `release`
    trigger, fire if `activated`.
  - Repeat ticks are skipped while `PressState.isPressed()` is false (dragged
    off) and stop on disable, hide, widget release or a newer press.
  - `preLayout`, before `StateLookSystem`: copy the command's enabled state to
    `inputEnabled` and its checked state to `StateLook.isChecked`.
- `InputSystem` and `KeyActivationSystem` call these two functions directly
  (wired in `internal/uisystem_impl.d`), so a quick press and release in one
  loop step is never lost. Both accept a widget with `PressAction` even without
  `MouseEvent.click` / `KeyboardEvent.activate`.
- Delete `ButtonSystem`, `ButtonComponent`, `components.button`, `PressTracker`
  and `button_comp.d`. Update users: `controls/{button,tabcontrol,scrollbars,
  dialog,combobox,tabbed_panel}.d`, `style.d`, and tests in
  `source/yvidtrim/{view.d,uitree/mainview.d,uitree/overlays.d}`.
- The `ButtonBuilder` API stays the same, except for the two renamed types.

Behavior to keep, with tests: primary button only; drag off and back; Space
only after keyboard focus; key repeat does not refire; press trigger fires once
on press; a disabled button still blocks the pointer.

Intended changes:
- After the pointer leaves the window, repeat stops. Returning with the button
  still held and releasing over the button now counts as a click, as it already
  does for `MouseEvent.click`; today it is cancelled.
- A mouse press and a key press are tracked separately. Repeat follows the
  newer one.
