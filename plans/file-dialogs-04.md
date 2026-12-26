# Phase 4: guidemo page and docs

Needs phase 3.

## Tasks
1. **Page 18 "File Dialogs"**: `DemoPage.fileDialogs` and `FileDialogsPageModel`
   in `source/guidemo/model.d`, `pages/filedialog_page.d`,
   `pages/filedialog_controller.d`, wiring in `demo_ui.d`. Model it on
   `pages/messagebox_page.d` and `messagebox_controller.d`.
   - Buttons: open file (filters All and Video containers), save file, select
     directory. Checkboxes: new folder button, preview pane. A log of the last
     result and a hint text on the keys.
   - Save only logs the path: the page writes no files. Folders are created only
     by the dialog's own button.
   - The demo `FilePreview` shows name, size and date, and the first lines of a
     text file (a small, bounded read; binary files show no text).
   - Leaving the page closes its dialogs. Ignore results of other owners.
   - Check that the header tab bar still works with 18 pages.
2. **Docs**: `ARCHITECTURE.md` (modules, reader thread; under 300 lines),
   `README.md` guidemo section, `CHANGELOG.md` Unreleased, header comment of
   `source/guidemo/guidemoapp.d`, page list there, and the `gui-widget` skill
   only if a rule changed.
3. **`TODO.md`**: remove lines 1-3 (the file and directory dialogs item) and
   `-- file selection dialog`. Keep every yvidtrim item, including the video
   preview one.

## Tests
Page controller test like the one in `messagebox_controller.d`, and the theme
test in `demo_ui.d` still passes. Run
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
