# Phase 3: yvidtrim and docs

Overview: [access-keys.md](access-keys.md).

Phases 1 and 2 are done: `AccessKey` (`yguilib.widgets.input_comp`),
`AccessKeySystem`, `ButtonBuilder.accessKey`, `CheckboxBuilder.accessKey`;
message boxes and the guidemo dialogs page use them. See
`source/guidemo/pages/dialogs_page.d` for a labelled field.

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

Keys in `source/yvidtrim/uitree/overlays.d`:

| Place | Keys |
|---|---|
| Jump | Cancel C, OK O |
| Options / Basic | Keep audio K, Reencode R, Export button dumps D |
| Options / Crop | Crop C, Select S, fields X Y W H, Pad P |
| Options / Scale | Scale S, fields W H, Keep aspect K, Pad P |
| Options / Flip/Rotate | horizontally H, vertically V, Rotate R |
| Options / Encode | ffmpeg defaults (combobox) F, Copy audio C |
| Options / Appearance | Theme T, Controls C, Adjust A |
| UI scale | Cancel C, Confirm O |
| Export | Cancel / Close C |

`buildNumberField`, `AppearanceComboSpec` and `UiScaleButtonSpec` get a key
parameter. Tab buttons and the main window get none. Add a test that no two
controls of one page or dialog share a key.

Docs: `ARCHITECTURE.md` (capture list, focus paragraph; stays under 300 lines),
`README.md` (keys), `CHANGELOG.md` (Unreleased), the `gui-widget` skill (how to
add an access key). Remove the item from `TODO.md`.

## Rules for this phase

- Read `AGENTS.md` and `codestyle.md` first; 80 columns.
- Do not commit, push or start further agents. Leave the work in the tree.
- Verify with `rdmd .agents/skills/build-and-test/scripts/run_verify.d
  --checks` under a timeout of at most 600 s. Never write test output to
  files. Prefix any direct test or app run with `SDL_VIDEODRIVER=offscreen`:
  GL windows have crashed the live desktop.
- Report changed files, test results, and any deviation from this file.
