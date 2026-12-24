# Step 7: replace `ButtonSystem` with reusable behaviors

## Context

Step 7 of `documentation/composite-widget.md` leaves open whether `Button`
keeps its own system, because of its press animation and auto-repeat.

**Answer: `ButtonSystem` is not necessary.** It does four jobs, and none of
them is specific to buttons:

| Job in `ButtonSystem`             | Where it goes                         |
|-----------------------------------|---------------------------------------|
| Detecting presses (mouse, keys)   | already in `InputSystem` and          |
|                                   | `KeyActivationSystem`; drop the copy  |
| Colours by state, fade, sink      | new `StateLook` + `StateLookSystem`   |
| Press/release trigger, repeat     | new `PressAction` +                   |
|                                   | `PressActionSystem`                   |
| Command firing, enabled/checked   | same `PressAction`                    |

The animation does deserve a system: it needs a timer, a set of active widgets
and cleanup on hide/release, shared by all widgets. It just must not know about
buttons. It pulls `PressState`, `isEffectivelyEnabled` and `checked`.

A button stays **one widget**, made by `ButtonBuilder` from generic components.
It gets no `WidgetView` + controller pair, unlike the checkbox: it has no
children to keep in sync, and a pair would have to be registered by every
control that contains buttons (tabs, scrollbars, dialogs, combobox).

```
InputSystem ---------+-- PressState ----> StateLookSystem --> colours, sink
KeyActivationSystem -+-- began/ended --> PressActionSystem --> event/command
```

## Phases

| File                   | Status  |
|------------------------|---------|
| `button-system-01.md` | done    |
| `button-system-02.md` | pending |
| `button-system-03.md` | pending |
| `button-system-04.md` | pending |

## Not included

- Hover colours, and moving guidemo's `AnimatedHoverButtonSystem` onto
  `StateLook`. This is the natural next user once `StateLook` has a hover state.
- The shared frame clock (`gui-arc-review.md`, section 6). Afterwards only
  `WidgetAnimDriver` would need changing for these animations.

## Execution

Per the `planning` skill, first copy this into `plans/button-system.md` with
one file per phase. Each phase leaves the build green and can be the last one.
Ask before committing; never push.

## Verification

- After each phase, with a timeout and `SDL_VIDEODRIVER=offscreen`:
  `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
- Move the `ButtonSystem` tests in `controls/button.d` to the new systems, and
  add tests through a full `UiSystemImpl` (real `InputSystem` and keys).
- New tests: a press animation never sets `layoutDirty`; the timer stops when
  idle; `StateLook` works on a widget that is not a button.
- By hand in guidemo (simple button, tabs, scrollbars, dialogs) and yvidtrim:
  fade and sink, held scrollbar arrows, Enter/Space, the loop and mute toggles,
  disabled buttons.
