# Phase 5. Scroll keys through `KeyEvents`

File: `yguilib/source/yguilib/controls/scrollable_textbox.d`. Needs phase 4.

## Change

- The builder puts `KeyEvents` on the root of the box, with `capturesFocused`
  and `worksUnfocused`:

| Keys             | Event                  |
|------------------|------------------------|
| `j`, Down        | line down              |
| `k`, Up          | line up                |
| Page Down, Up    | page down, page up     |
| Ctrl+Home, End   | to the top, to the end |

- Add the events to `ScrollableTextBoxEvents`; the controller handles them with
  `scrollByLines`, `scrollByPages`, `scrollToTop`, `scrollToBottom` and then
  `emitScrolledEvent` if the offset changed.
- All bindings repeat.
- `isActive` = `keyboardScrollEnabled`.
- `isPreferred`: `activateWidget` sets it on the box last pressed and clears it
  on the one before. `unregisterViewWidget` must forget a released box.
- Delete `ScrollableTextBoxKeySystem` with its file,
  `scrollableTextBoxKeySystem`, `handleFocusedScrollKey`,
  `handleUnfocusedScrollKey`, `dispatchScrollKey` and its two helpers,
  `findKeyboardTarget`, `focusedTextBox`, and `focus` of the view if nothing
  else reads it.

## Behaviour to keep

- A focused box takes `j`/`k` before the shortcuts of the application; an
  unfocused one only gets what no controller consumed.
- The key is consumed even if the box is already at its end.
- `KeyChord.matches` compares modifiers exactly, so Shift+Down and Alt+j stay
  free, as now. Num lock and caps lock are ignored by both.
- A dialog on top takes the keys away from a box below it.

## Tests

- Port the key tests of this file. `registerStandardControls` and
  `source/yvidtrim/controller.d` also use `scrollableTextBoxKeySystem`.
- Loop: a held `j` scrolls once per repeat, and offsets add up when several
  repeats arrive in one step.
- By hand: every scrollable text box of yvidtrim and guidemo (search `source/`
  for `yguilib.controls.scrollable_textbox`), focused and not.
