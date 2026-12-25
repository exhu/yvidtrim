# Tutorial overlay 02: any key for KeyEvents

Overview: [tutorial-overlay.md](tutorial-overlay.md).

## Phase 2: "any key" for KeyEvents (yguilib)
An open dialog blocks raw keys from controllers, and `KeyEvents` only takes
listed chords, so "any key" needs a small generic addition:
- `KeyEvents.anyKey` (`EventId`, null = off) in `input_comp.d`: sent for a key
  down that no binding matches. Repeats are consumed without an event; keys that
  are only modifiers (Shift, Ctrl, Alt, Gui, locks) are ignored.
- Handled in `KeyEventsSystem.matchFromWidget`. With `capturesFocused` it runs
  before command bindings, so Space closes the overlay and does not play.
- `FocusSystem` consumes Tab and F6 earlier; it must leave them alone while the
  focused widget has an active capturing `anyKey`.
- Tests: plain key, Esc, Tab, repeat, lone modifier, no command fired.

## Rules for this phase
- Read `AGENTS.md` and `codestyle.md`, and use the `gui-widget` skill, before
  writing code. Keep existing comments.
- Verify with a timeout, on the offscreen video driver (GL tests have crashed
  the live desktop); do not write test output to files:
  `SDL_VIDEODRIVER=offscreen timeout 900 rdmd \
  .agents/skills/build-and-test/scripts/run_verify.d --checks`
- Do not commit or push. Report what was done, any deviation from this file,
  and the real result of the checks.
