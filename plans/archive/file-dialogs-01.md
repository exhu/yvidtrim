# Phase 1: generic groundwork in yguilib

Three small generic additions that the file dialogs need. No file dialog code.

## Tasks
1. **Click count**: add `ubyte clicks` (1 single, 2 double; 0 if not from a
   button) to `MouseEvent.AppEventViewValue` and `PackParams`
   (`yguilib/source/yguilib/widgets/input_comp.d`). Append it last in
   `PackParams`: many callers build it positionally. The payload must stay
   within 40 bytes. Fill it from `event.getMouse().clicks` in
   `widgets/internal/input_system.d` for `mouseDown`, `mouseUp` and
   `click`.
2. **Typed keys**: add `EventId typed` to `KeyEvents` (`input_comp.d`),
   handled in `widgets/internal/key_events_system.d`: sent with the
   `Keycode` as payload for a printable key (a Unicode character, not a
   control, function, arrow or modifier key) without Ctrl, Alt or Gui, when
   `bindings` has no match, and before `anyKey`. Repeats are sent too.
   Non-Latin layouts must work: SDL keycodes of printable keys are code points.
   Null = off. It obeys `capturesFocused` and `worksUnfocused` as bindings do.
3. **List without the cross scrollbar**: `VirtListBuilder.crossScrollbar(bool)`
   (`controls/virtlist.d`, default on). Off: the bottom row with the bar and the
   corner box is not built and takes no space, `crossScrollbar()` returns null,
   and `bindModel` on such a list still works (`findVirtListParts` now
   expects two children). Support `column` and `row` directions, or assert
   where one is not supported.

## Tests
Unit tests beside the code: double click through `InputSystem`; typed Latin,
Cyrillic and excluded keys, precedence of bindings, focused and capture
variants; the list built, laid out and scrolled without a cross scrollbar.

## Rules
- Read `AGENTS.md`, `codestyle.md` and `plans/file-dialogs.md` (behaviour and
  design) first, and the `gui-widget` skill for widget or controller work.
- Do not commit, push or stash. Do not edit `plans/`; do not start other
  phases.
- Verify with a timeout, never teeing test output to a file, and offscreen (GL
  tests can crash the live desktop):
  `SDL_VIDEODRIVER=offscreen timeout 900 rdmd
  .agents/skills/build-and-test/scripts/run_verify.d --checks`
- Report: files changed, public API added, deviations from this file and why,
  the actual verification result, anything left undone.
