# Phase 1. `HoverState` and hover in `StateLook`

Paths are relative to `yguilib/source/yguilib/`. Only additions: nothing changes
for a widget without a `HoverState`.

## `HoverState` (`widgets/input_comp.d`, field in `WidgetComponents`)

- `isHovered`: the pointer is over the widget or a control inside it. Written
  only by `InputSystem`.
- `package(yguilib) bool wasEntered`: set on every enter, cleared by
  `StateLookSystem`. It keeps an enter + leave that happen within one loop step,
  which `AGENTS.md` requires ("latch sub-frame pulses").
- Add it to the JSON dump next to `pressState`.

## `InputSystem`

- In `updateHoverState`, mark the nearest `HoverState` at or above the topmost
  `handleInput` widget under the pointer. That covers motion, `refreshHover`
  after a layout, and leaving the window.
- It must not depend on `MouseEvent`: `collectHovered` skips widgets without
  one, and buttons have none.
- A disabled target marks nothing. An input widget on top hides what is below.
- Request an update when the mark moves, like `PressMark`.
- Drop the mark in `clearInputState` and when the widget is released.
- Every motion event is handled in order; none are merged.

## `StateLook` and `ButtonStyle`

- `ButtonStyle`: `hovered` (`WidgetColors`), `hoverInSec` and `hoverOutSec`
  (0.28 s, as in guidemo today). Only `bg` and `border` are used; the text
  colour is not animated, as with `pressed`.
- Colour = rest, faded to `hovered` by hover progress, then faded to `pressed`
  by press progress. Compute it in one function used by `step`,
  `showRestColors` and `reset`.
- Public: `getHoverProgress()` and `applyHoverBg(w, color)`, the counterpart of
  `applyRestColors`, for effects that change the hover colour while it shows.
- `isChecked`: hover target is 0 (decision 5).

## `StateLookSystem`

- `syncLook` also compares `HoverState`; a fade starts when it changed or
  `wasEntered` is set.
- Pulse: after `wasEntered`, fade in to at least 0.75 before fading out, even
  if the pointer has already left. A large `dt` must not leave it stuck at 1.
- Clear `wasEntered` after the whole pass, because several looks can share one
  `HoverState`.
- Disabled or hidden: reset at once, as for a press.

## `ButtonBuilder.hoverColors(bg, border)`

Sets `style.hovered` and attaches a `HoverState`. Without the call there is no
hover.

## Tests

- `InputSystem`: enter, leave, window leave, covered by another input widget,
  disabled, widget without `MouseEvent`, moved away by a layout, released.
- `StateLook`: fade in and out without `layoutDirty`; hover + press; checked;
  disabled and hidden while hovered; timer stops when idle.
- Sweep over three buttons in one loop step: each reaches 0.75 and returns to
  0. Port it, and the large-`dt` test, from `hover_button_system.d`.
- Through a full `UiSystemImpl`: hover on a clean tree starts the fade.
