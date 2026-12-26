# Alt access keys for controls and dialogs

| Phase | File | Status |
|---|---|---|
| 1. yguilib core | [access-keys-01.md](access-keys-01.md) | done |
| 2. Message boxes, guidemo | [access-keys-02.md](access-keys-02.md) | not started |
| 3. yvidtrim, docs | [access-keys-03.md](access-keys-03.md) | not started |

## Context

TODO.md item 1 asks for keyboard shortcuts on dialog controls that show while
Alt is held: buttons and checkboxes trigger, text fields get the focus.
yguilib has only Tab/F6, Enter/Space, `KeyEvents` and command bindings today,
so a control in a dialog cannot be reached directly by a letter.

Decisions made with the user:

- **Marking**: a separate property (`accessKey('y')`), stored in a new
  `AccessKey` component. Captions stay plain.
- **Look**: underline in the colour of the label, in all themes.
- **Duplicates** in one scope: each press focuses the next match, without
  activating it.
- **Scope**: yguilib, message boxes, guidemo dialogs page, yvidtrim dialogs.

## Behaviour

- Exactly Alt (left or right; no Ctrl/Shift/Gui/AltGr `mode`) plus an ASCII
  letter or digit. Matched by keycode, as the message box letters are.
- Only controls in the current focus scope (`scopeRootFromRoot`: the shown
  dialog, else the window root) that are visible and enabled. So each Options
  tab has its own set of letters.
- One match, `activate`: focus it, then press it like Enter does: pressed look
  while held, fires on release (or on press for `PressTrigger.press`). Focusing
  first makes an edited text field commit before "OK" runs, as a click does.
- One match, `focus` (labels of text fields and comboboxes): focus the target.
  A combobox is not opened; Space, or Enter if the dialog has no default
  button, opens it as now.
- Wins over command bindings and controllers. Off while a popup menu is open or
  a viewport is captured.
- Underlined letter: the first one that starts a word, else the first
  occurrence, ignoring case ("**C**opy", "Export button **d**umps"). A key
  that is not in the caption, or is cut off by the ellipsis, still works but
  has no hint.
- `windowFocusLost` (Alt+Tab) ends the reveal.

## Verification

- After each phase:
  `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`, with a
  timeout. Tests run offscreen, not on the live desktop.
- Manual check by the user, on the live desktop: in guidemo's dialogs and
  message box pages and yvidtrim's Options dialog, hold Alt (underlines show),
  press letters, Alt+Tab away and back (no stuck underlines), and repeat with a
  non-Latin keyboard layout, where SDL should still report Latin letters.
- No commits without asking; never push.
