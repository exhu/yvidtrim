# Phase 2: message boxes and guidemo

Overview: [access-keys.md](access-keys.md).

Phase 1 is done: `AccessKey` (`yguilib.widgets.input_comp`),
`AccessKeySystem`, `ButtonBuilder.accessKey`, `CheckboxBuilder.accessKey`.
Read those before starting.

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

## Work

- `controls/message_box.d`: button keys from the existing `letterFromResult`,
  so Alt+letter equals the plain letter. OK and Cancel keep none (Enter/Esc),
  as Cancel would clash with Continue.
- `source/guidemo/pages/dialogs_page.d`, `dialogs_controller.d`,
  `model.d`: add to dialog A a labelled text field, a checkbox and two buttons
  sharing a letter, with access keys on all; log their events and extend the
  hint text.

## Rules for this phase

- Read `AGENTS.md` and `codestyle.md` first; 80 columns.
- Do not commit, push or start further agents. Leave the work in the tree.
- Verify with `rdmd .agents/skills/build-and-test/scripts/run_verify.d
  --checks` under a timeout of at most 600 s. Never write test output to
  files. Prefix any direct test or app run with `SDL_VIDEODRIVER=offscreen`:
  GL windows have crashed the live desktop.
- Report changed files, test results, and any deviation from this file.
