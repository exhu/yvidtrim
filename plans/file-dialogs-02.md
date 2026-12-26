# Phase 2: model, directory reader, places

No widgets in this phase. All under `yguilib/source/yguilib/`.

## Tasks
1. **`controls/internal/file_dialog_model.d`** (`package(yguilib)`):
   - `FileDialogModel : VersionedModel`: directory, entries, shown rows
     (indices into entries), selected row (or none), sort column and direction,
     filter index, show hidden, status (ready, reading, error text).
   - Pure, tested functions: filter by hidden, patterns and mode; sort by name,
     size or time, directories first, names ignoring case with a stable tie
     break; find the first row whose name starts with a prefix, ignoring case;
     size text (`3 KB`, `1.2 GB`); date text; save name checks (empty, `/`,
     `.`, `..`, NUL); add the first suffix of a filter when no pattern matches
     (none for `*`); absolute path from typed text (`~`, relative to the shown
     directory, `..`).
   - The selection follows its entry by name when sorting or filtering changes,
     and is cleared if the entry is no longer shown.
2. **Public types** in a new `controls/file_dialog.d`: `FileDialogMode`,
   `FileFilter` (name, patterns; caption such as
   `Video containers (*.mov;*.webm;*.mkv)`), `FilePlace` (name, path). Phase 3
   adds the rest of the module.
3. **`internal/dir_reader.d`**: reads a directory on a new daemon thread and
   sends `AppEvent.Kind.user` through `UiSystem.sendAppEvent` with a request
   number and the result: entries (name, isDir, size, modification time) or an
   error text. Payloads are at most 40 bytes, so send a class reference to data
   that is not changed afterwards. Never join the thread. No exception or error
   may escape it: a result is always sent. An entry that cannot be read (broken
   symlink, no permission) is listed without size and time; a symlink to a
   directory counts as a directory. Names that are not valid UTF-8 must not
   break the list or its text rendering: show a sanitized name, keep the real
   one for paths.
4. **`internal/user_dirs.d`**: default places: Home, the XDG folders from
   `$XDG_CONFIG_HOME/user-dirs.dirs` (default `~/.config`), and `/`. Only
   existing directories, no duplicates (an XDG folder set to `$HOME/` is
   skipped). The parser takes text, so tests need no real home.

## Tests
Use a unique temporary directory, removed in `scope(exit)`: unreadable
directory (skip when running as root), missing directory, a file given as
directory, broken symlink, symlink to a directory, invalid UTF-8 name, empty
directory. Wait for the event with a time limit, never forever.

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
