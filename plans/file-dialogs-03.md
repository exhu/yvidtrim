# Phase 3: the dialog

Needs phases 1 and 2. Follow `yguilib/source/yguilib/controls/message_box.d`:
card with `ViewComponent` and `ViewArguments`, a `WidgetView` holding an entry
per card, and a `WidgetViewControllerBase` that handles the internal events.

## Tasks
1. **`controls/file_dialog.d`**: `FileDialogBuilder` (`namePrefix`, `mode`,
   `title`, `acceptText`, `filters`, `typeIcons`, `places`,
   `newFolderButton`, `preview`, `event`, `build(ui, parent)`),
   `FileTypeIcon`, `FilePreview`, `FileDialogEvents` with
   `ViewEventDef!FileDialogResult result` (accepted, path, filter index),
   `registerFileDialog` and `showFileDialog(ui, card, directory, fileName)`. An
   empty or missing directory falls back to Home. App places come after the
   default ones.
2. **`controls/internal/file_dialog_view.d`**: the widget tree and the
   `VirtListProvider` of the rows (one template, recycled; map row widget to
   index and drop it in `onWidgetRecycled`). Selection changes the row
   background to `ColorRole.selectionBg`; hover is lighter.
3. **`controls/internal/file_icons.d`**: folder, file and video file
   `VectorIcon`s; make them reachable for apps through `file_dialog.d` without
   a `public import`.
4. **`FileDialogStyle`** in `style.d`, with theme roles only.
5. Register in `controls/register.d` (field, doc and test) and
   `controls/internal/control_events.d`.
6. New folder dialog and "Replace?" message box: nested dialogs on the same
   layer. They hide the file dialog, so they name the file or directory they
   are about. Put the focus back on a sensible control afterwards.

## Pitfalls
- `KeyActivationSystem` presses the `DefaultButton` on Enter in the capture
  pass (priority 2). `KeyEvents` with `capturesFocused` run at 1, so the list
  takes its own Enter there.
- A text field commits on Enter and on focus loss, then Enter also presses the
  default button on key release. Ignore an accept while the path field has the
  focus. In the name field Enter must accept with the committed text. Clicking
  a button or using its access key must move the focus off the path field.
- The path field also commits when the focus leaves it: navigate only if its
  text changed, and do not lose the click that moved the focus.
- Raw key and text events do not reach controllers while a dialog is open: use
  `KeyEvents` on the list (`typed` for type to find) and on the card
  (`Ctrl+H`).
- The `typed` payload is a `Keycode` holding the code point typed, with Shift
  applied: compare names ignoring case. Space counts as typed.
- Build the list with `VirtListBuilder.crossScrollbar(false)`. A double click
  sends `click` twice, with `clicks` 1 and then 2.
- Drop reader results with an old request number, or that arrive after the
  dialog closed or was released.
- The model is written only by the controller, never in `update()` of a view.
- `VirtListModel.requestScrollToIndex` aligns the row at the top: request it
  only if the row is outside the visible range, and so that moving down shows
  it at the bottom.
- When the rows change, record a remove and an insert, so that rows are bound
  again even if their number is the same.
- A second accept may be queued behind the one that closed the dialog.

## Notes from phases 1 and 2
- The `typed` payload is a `Keycode` holding the code point typed in the real
  layout, with Shift applied: compare names ignoring case. Space counts.
- Build the list with `VirtListBuilder.crossScrollbar(false)`. A double click
  sends `click` twice, with `clicks` 1 and then 2.
- Do not use Phobos path or UTF-8 helpers on real names (they damage invalid
  UTF-8): use `normalizedPath` and `labelFromName` of `internal/dir_reader.d`.
- `pathFromTyped` needs an absolute directory, but the model has none before
  the first `showListing`: pass `homeDirectory()` until then.
- The path field shows `labelFromName(directory)`. If its text is unchanged on
  Enter, use the real directory of the model.
- A failed read keeps the old directory and entries in the model. If the first
  read of a dialog fails, fall back to Home, so that the list is usable.
- `errorFromNewName` also checks the names of new folders.
- Check that Up works when the shown directory was deleted meanwhile.

## Tests
Headless through `runQueuedEvents`: the result of each mode; single and double
click; Enter in the list, path and name fields; Backspace; type to find;
`Ctrl+H`; sorting; filter change; suffix added; replace Yes and No; new folder
and its errors; Esc and Close; late result dropped; show again; preview calls;
`verifyAllNamed`; `fixedColorWidgets` is empty. Also run
`rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit`.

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
