# Phase 3: TextEdit mouse selection and selection events

Overview: `plans/textedit.md`. Read `AGENTS.md`, `codestyle.md`, and the
`gui-widget` skill first. Phases 1 and 2 created:
- `yguilib/source/yguilib/controls/internal/text_edit_state.d`
  (`TextEditState`, `CaretOffsets`)
- `yguilib/source/yguilib/controls/text_edit.d` (`TextEditModel`,
  `TextEditComponent`, `TextEditBuilder`, `TextEditSystem`)

Read both before changing anything. Use the skill scripts, not raw shell grep
or find.

## Goal
Add mouse selection to `TextEditSystem` and send selection events.

## Details
- Handle the raw `AppEvent` mouse events (`mouseButtonDown`, `mouseMotion`,
  `mouseButtonUp`; `ev.mouse` has `x`, `y`, `button`, `clicks`). Hit-test
  against `ctx.visibleWidgets` (`VisibleWidget{widget, absRect, hasClip,
  clipRect}`, `containsPoint`), the same way `ButtonSystem` in
  `controls/button.d` does.
  - `FocusSystem` (priority -100) already focuses a clicked focusable widget
    without consuming the event. Make sure the session starts before the
    caret is placed (call the focus-gain path directly if needed).
- **Left press inside the edit:**
  - set the cursor at `offsets.indexFromX(localX - padding + scrollX)`
  - Shift+press extends the selection from the current anchor
  - `clicks == 2` selects the word (`selectWordAt`); `clicks >= 3` selects
    all
  - start a drag (remember the widget and the word mode)
- **Motion while dragging** (left button held): `moveTo(index, true)`.
  - Handle every `mouseMotion` event in FIFO order; never coalesce.
  - When the pointer is past the left or right content edge, scroll so the
    caret stays visible.
  - A drag that started with a double-click may extend by words; optional,
    keep it simple.
- **Release** ends the drag.
- Consume the mouse events you handle on a text edit. Do not break
  `InputSystem`'s view events for other widgets.
- **Selection events:** after any change of cursor or selection, from the
  mouse or from keys (go back to the Phase 2 key handling), send
  `selectionEvent` with `value = [cursor, selStart, selEnd, 0]` via
  `ViewAppEventBuilder` and `passViewEvent`.
  - Send at most one per handled input event, and only when something
    changed.
- Consider `cursorCapture` / `SDL_CaptureMouse` so that a drag outside the
  window keeps working. Use the existing mechanism only if it is cheap;
  otherwise document it as a limitation.

## Tests
Headless, with the fake measurer:
- a click places the caret
- Shift+click extends
- a drag selects a range
- a double-click selects a word; a triple-click selects all
- a selection event is sent once per change
- a click outside the edit does nothing to it

## Verify
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
- `rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit`

Both must pass. Report the files changed and the results.
