# File and directory selection dialogs in yguilib

`TODO.md` lines 1-3 and "file selection dialog": open, save and select
directory dialogs in `yguilib`, with a guidemo page. The yvidtrim items (open
dialog, output directory setting, video preview) stay in `TODO.md`.

## Phases

| Phase | File                 | Content                          | Status  |
|-------|----------------------|----------------------------------|---------|
| 1     | `file-dialogs-01.md` | clicks, typed keys, list option  | done    |
| 2     | `file-dialogs-02.md` | model, directory reader, places  | pending |
| 3     | `file-dialogs-03.md` | the dialog: view, controller     | pending |
| 4     | `file-dialogs-04.md` | guidemo page, docs               | pending |

## Behaviour
```
+--------------------------------------------------------------+
| Open video                                               [X] |
| [Up] [/home/me/Videos_________________________] [New folder] |
| Home      | Name ^            | Size   | Modified  | preview |
| Videos    | [d] raw           |        | 12-20     | (only   |
| Downloads | [v] clip.mkv      | 1.2 GB | 12-24     |  if the |
| /         | [f] notes.txt     | 3 KB   | 12-01     |  app    |
| (app's)   |                   |        |           |  adds)  |
| Name: [clip.mkv________]  [Video containers (*.mov;*.mkv) v] |
| [ ] Show hidden                          [Cancel] [Open]     |
+--------------------------------------------------------------+
```
- **Modes**: `openFile`, `saveFile`, `selectDirectory`. The Name field is only
  in save mode. Directory mode lists files dimmed and not selectable, and has
  no filter.
- **Result**: one event with accepted/cancelled, the absolute path and the
  filter index. Directory mode returns the selected directory, or the shown one
  if none is selected.
- **Mouse**: click selects, double click enters a directory or accepts a file.
- **Keys, list focused**: arrows, PgUp/PgDn, Home/End; Enter enters a directory
  or accepts a file; Backspace goes up; letters jump to a name (the typed prefix
  resets after 1 s). `Ctrl+H` toggles hidden files, Esc cancels, controls have
  `Alt` letters.
- **Path field**: Enter goes there and never accepts the dialog. A bad path
  shows an error line and keeps the current directory.
- **Save**: adds the first suffix of the filter if the name matches none of its
  patterns. An existing file asks "Replace <name>?" with a message box; No
  returns to the dialog. Names with `/`, `.` and `..` are refused.
- **New folder** (optional): a small nested dialog asks for the name, then the
  new directory is created and selected. Errors are shown in that dialog.
- **Sorting**: a header click sorts by it, a second click reverses. Directories
  always come first.
- Reading shows "Reading...", failures show the reason, an empty directory
  shows "No matching files".

## Design
Public API in `yguilib/source/yguilib/controls/file_dialog.d`, following
`message_box.d` (view + controller pair, `registerFileDialog`, one result event
sent from the card after it closes, `namePrefix` per dialog):

- `FileDialogBuilder`: `mode`, `title`, `acceptText`, `filters`, `typeIcons`,
  `places`, `newFolderButton`, `preview`, `event`, `build(ui, parent)`.
- `showFileDialog(ui, card, directory, fileName)` starts reading and calls
  `showDialog`; a dialog can be shown again.
- `FileFilter(name, patterns)`, matched with `globMatch` ignoring case. The
  caption is made from it: `Video containers (*.mov;*.webm;*.mkv)`.
- `FileTypeIcon(suffixes, VectorIcon)`, with built-in `folderIcon`, `fileIcon`
  and `videoFileIcon`; the first match wins, else file or folder.
- `interface FilePreview { build(ui, parent); show(path); clear(); }`. The
  dialog gives it a pane and calls it when the selection changes. Slow loading
  is up to the app, so a video preview fits in later.

Internal parts:
- `controls/internal/file_dialog_model.d`: `FileDialogModel : VersionedModel`
  (directory, entries, shown rows, selection, sort, filter, hidden, status) with
  pure functions for filtering, sorting, prefix search and size/date text. Only
  the controller writes it.
- `controls/internal/file_dialog_view.d`: widget tree and `VirtListProvider` of
  the rows. A selected row changes only its background (`selectionBg`).
- `controls/internal/file_icons.d`, next to the existing message box icons.
- `internal/dir_reader.d`: one daemon thread per read; it sends a
  `Kind.user` event with the read's number and the entries or an error text via
  `sendAppEvent`. The controller drops results with an old number. Threads are
  never joined, so a dead mount cannot block closing. Limit: the D GC
  must stop all threads, so one stuck in an uninterruptible disk wait can
  still pause the app.
- `internal/user_dirs.d`: Home and XDG folders from `user-dirs.dirs` (existing
  ones only); Home and `/` when that file is missing.
- `FileDialogStyle` in `yguilib/style.d`.

Enter needs care: `KeyActivationSystem` presses the default button before
bubbling key events. The list therefore uses `KeyEvents.capturesFocused` for
Enter, and the controller ignores an accept while the path field has the focus.

