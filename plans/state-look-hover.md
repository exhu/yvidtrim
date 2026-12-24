# Hover in `StateLook`, replacing `AnimatedHoverButtonSystem`

Goal: guidemo's hover buttons become plain `ButtonBuilder` buttons, and
`source/guidemo/hover_button_system.d` (1,224 lines) is deleted.

| Phase                    | Result                                 | Status  |
|--------------------------|----------------------------------------|---------|
| `state-look-hover-01.md` | `HoverState`, hover in `StateLook`     | pending |
| `state-look-hover-02.md` | guidemo moved over, old system deleted | pending |
| `state-look-hover-03.md` | documentation                          | pending |

## What moves where

| `AnimatedHoverButtonSystem` does      | Replacement                       |
|---------------------------------------|-----------------------------------|
| Hit test, hover tracking              | `InputSystem` sets `HoverState`   |
| Press tracking, action event          | `PressAction` (exists)            |
| Hover and press fade                  | `StateLook` (hover is new)        |
| Pulse when the pointer rushes through | `HoverState` + `StateLookSystem`  |
| Builder, config, tooltip              | `ButtonBuilder` + `hoverColors()` |
| Gradient wave (4 demo buttons)        | small guidemo `ShimmerSystem`     |

## Decisions

1. **Hover is pulled, like a press.** A `HoverState` component is written by
   `InputSystem` only; `StateLook` uses the nearest one at or above its widget.
2. **Hover is opt-in.** Only a widget with a `HoverState` reacts, so buttons in
   yvidtrim, tabs, scrollbars and dialogs look the same as before.
3. **The gradient wave stays out of yguilib.** It is a demo effect. As a custom
   component and system in guidemo it still shows how applications extend the
   library, now together with a built-in component.
4. **One writer of colours.** `ShimmerSystem` changes the hover colour of the
   `StateLook`, never `Background` itself, so the two cannot fight.
5. **Checked widgets do not show hover.** One hover colour would hide the
   checked state. Add a second colour when some control needs it.

## Visible changes in guidemo

- The caption sinks on a press; press fades take 0.06 s / 0.15 s, not 0.095 s.
- The buttons take focus (Tab, Enter/Space, focus ring).
- Pressing, leaving the window, returning and releasing is a click.

## Not included

- `source/guidemo/hover_button.d` (`HoverButtonController`, page 3): it
  demonstrates the same effect with a controller and view events.
- Hover colours in yvidtrim: a design choice, possible after phase 1.
- The shared frame clock (`gui-arc-review.md`, section 6).

## Verification

After each phase, with a timeout and `SDL_VIDEODRIVER=offscreen`:
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`

By hand in guidemo, pages 3, 4, scrollbars, tabs and virtual list: fade in and
out, quick sweeps over a row of buttons, press and drag off, wave buttons, and
hover ending when the pointer leaves the window.
