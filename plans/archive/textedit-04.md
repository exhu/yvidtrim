# Phase 4: guidemo Text Edit page, DemoController routing, docs

Overview: `plans/textedit.md`. Read `AGENTS.md`, `codestyle.md`,
`ARCHITECTURE.md`, and the `gui-widget` skill first.
`yguilib/source/yguilib/controls/text_edit.d` provides:
- `TextEditModel`
- `TextEditPayload` (sent in `ev.view.data` of the edited event)
- `TextEditBuilder`
- `UiSystem.textInputActive()`

The selection event carries `value = [cursor, selStart, selEnd, 0]`. Read the
module first. Use the skill scripts, not raw shell grep or find.

## Page wiring pattern (verified)
- `source/guidemo/model.d`:
  - `enum DemoPage` (its order is the tab and key order)
  - `immutable DemoPageMeta[...] demoPages` with `(tabTitle, statusTitle)`
  - per-page `final class XPageModel : VersionedModel`
- Page view: `button_page.d`. The class is `final class XPage` with
  `@disable this()`.
  - Constructor `this(UiSystem ui, Widget parent, ref ModelTracker!M t)`.
  - The root is 1280x720 and named.
  - Also: `update()` (`if (!tracker.update()) return;`), `formatStatus()`,
    `rootWidget()`, `visible(bool)`, and an invariant.
  - Module-level enums hold the event names.
- Controller: `button_controller.d`.
  - `alias XPageControllerParams = PageControllerParams!(XPage, Tracker)`.
  - `final class ... : DefaultController`.
  - `update()` and `updateView()` work with `syncPageStatus` and
    `syncPageShellView` (`source/guidemo/common.d`).
  - `handleEvent` dispatches by `ev.view.eventName` and returns
    `super.handleEvent(ev)` for anything it does not handle.
- Multiple trackers: `registerTrackedPage!(P, C, T)` in
  `source/guidemo/guidemoapp.d:301`. The `T` trackers struct needs a static
  `T.from(ref T)`; see the existing `<Page>Trackers` structs, for example in
  the virtlist or scrollbars pages.
- `registerDemoPages` (`guidemoapp.d` ~219-272) appends roots in `DemoPage`
  order. Update the key-binding header comment at the top of
  `guidemoapp.d`.
- `source/guidemo/controller.d`:
  - quit on Q and Esc (~119-125)
  - `handleGlobalKeyDown` (~154-196: digits, Ctrl+Tab)
  - The page-key test assumes `pageCount() >= 10`.
- `makeSectionCard(ui, parent, rect, title, name)` is in `common.d`.

## Deliverables
0. **yguilib fix first** (`controls/text_edit.d`, model sync during a
   session):
   - **Bug:** when a controller stores `cursor`/`selStart`/`selEnd` from a
     `textSelection` event into the model, the new model version makes the
     system reset the draft from the model in the middle of a session. That
     throws away the typed text, because the model text is still the old
     one.
   - **Fix:** while a session is running, replace the draft only when the
     model *text* changed since the session started (or since the last
     sync); keep a copy of the model text seen at the last sync. A change
     that only touches cursor or selection is ignored during the session.
     Outside a session, keep showing the model's text and selection.
   - Add a headless test: type into a running session, have the controller
     commit only the selection to the model, run the update phase, and check
     that the draft is intact.
   - Update any existing test that relied on the old behaviour.
1. Add `DemoPage.textEdit` at the end, with meta `("Text Edit", "Text
   Edit")`. Add `TextEditPageModel : VersionedModel`: `string lastEvent`,
   `uint accepted`, `uint rejected`.
2. `source/guidemo/pages/textedit_page.d`, with section cards holding three
   `TextEditBuilder` edits, each with its own `TextEditModel` tracker, a
   descriptive caption, and a value label:
   - `anyEdit`: any text
   - `timecodeEdit`: only digits, `:` and `.` are accepted (for example
     `00:01:23.500`)
   - `fileNameEdit`: the characters `/\:*?"<>|` are stripped
   - Each edit uses `.viewEvents` renaming (for example `textEdited` becomes
     `anyEdited`, `textSelection` becomes `anySelection`), or distinct
     builder event names, so the controller can tell them apart.
   - Value labels show each model's `text` and `cursor`/`sel`.
   - A log label shows `lastEvent` and the accepted/rejected counts.
   - Include a short hint text explaining validation.
3. `source/guidemo/pages/textedit_controller.d` handles the edited events by
   reading the `TextEditPayload` from `ev.view.data`:
   - any: commit the text and selection to the model
   - timecode: if the text has a character outside `[0-9:.]`, reject it.
     Do not touch the edit model, so the field reverts. Log it and increment
     `rejected`.
   - file name: strip the forbidden characters, clamp the cursor and
     selection, commit, and log whether anything was stripped
   - selection events: store `cursor`/`selStart`/`selEnd` in the matching
     model
   - Return update results the way `button_controller.d` does. Sync the
     status line.
4. `source/guidemo/controller.d`: while `ui.textInputActive()` is true, skip
   Q and Esc quit and the digit page keys. Keep Ctrl+Tab and Ctrl+Shift+Tab
   working. Add a unittest using a focused text edit, or the simplest
   equivalent.
5. Register the page in `guidemoapp.d` (`registerTextEditPage`).
6. Add the new files to the top-level `meson.build` `guidemo_lib_src`
   (alphabetical: before `textlabel_controller.d`).
7. Add a headless unittest in `textedit_controller.d` covering accept,
   reject (the model is unchanged), file-name sanitising, the selection
   event, and the status sync. Fix any existing tests that count pages.
8. `ARCHITECTURE.md`:
   - add `text_edit.d` to the `controls/` list and
     `internal/text_edit_state.d` to the `internal/` list
   - mention the textedit page in the guidemo pages note
   - add a short **Text edit** paragraph: focus starts an SDL text input
     session and the draft; Enter or focus loss sends `textEdited` (payload)
     and the controller validates and commits the model; Esc reverts;
     `UiSystem.textInputActive()` lets controllers skip shortcuts
   - keep it under 250 lines
9. Remove the first item (the single-line text edit) from `TODO.md`. Leave
   the other items as they are.

## Verify
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
- `rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit`

Both must pass. If possible, smoke-run guidemo briefly with
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --run guidemo` and
a timeout; it is a GUI, so only check that it starts without errors. Report
the files changed and the results.
