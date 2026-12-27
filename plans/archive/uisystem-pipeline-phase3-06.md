# Phase 06: `guidemo` Pages 10-18 Migration & `guidemo` Cleanup

## Goal

Migrate the remaining 9 `guidemo` pages (including `InputModesPage` onto
`InputStateModel`), then remove all legacy `ModelTracker` helpers and
`requestUpdate()` calls from `source/guidemo/`.

## Pages Covered (Pages 10-18)

10. `canvas_page.d` & `canvas_controller.d`
11. `gamepad_page.d` & `gamepad_controller.d`
12. `video_page.d` & `video_controller.d`
13. `textedit_page.d` & `textedit_controller.d`
14. `popupmenu_page.d` & `popupmenu_controller.d`
15. `dialogs_page.d` & `dialogs_controller.d`
16. `input_modes_page.d` & `input_modes_controller.d` (using `InputStateModel`)
17. `messagebox_page.d` & `messagebox_controller.d`
18. `filedialog_page.d` & `filedialog_controller.d`

Plus cleanup in:
- `source/guidemo/common.d`
- `source/guidemo/demo_ui.d`

## Implementation Details

### 1. Simple Pages (10, 11, 14, 15, 17, 18)

Follow the exact same pattern established in Phase 05:
- Views take `ModelReader!M` (read-only), subscribe
  `ui.getModelStore().watchWidgetView(reader.getSlotId(), root, &update)`,
  and check `reader.changed()` inside `update()`.
- Controllers take `PageModelParams!(P, ModelHandle!M)` (renamed to
  `PageControllerParams` once old params are removed in step 5), subscribe
  `watchController` on `DemoModel` and page model slots, implement
  `onModelsChanged()` calling `syncPageStatusHandle(...)` plus any
  page-inactive cleanup (e.g., pausing animation timer on `CanvasPageController`
  when `DemoModel.activePage != DemoPage.canvas`), and drop `update()`,
  `updateView()`, and `requestUpdate()`.
- Check `CanvasPage` (`canvas_page.d`): its internal `SwitcherModel` is
  already registered via `registerForWidget`; if `CanvasPage.update()` edits
  that switcher model, move that switcher sync into `CanvasPageController`'s
  `onModelsChanged()` (so Phase 3 `CanvasPage.update()` NEVER commits a
  registered model, respecting `ModelStore.fInPresentViews` debug check!).
- Check `DialogsPage` (`dialogs_page.d`): its internal `TextEditModel`
  (`titleModel`) must not be committed inside Phase 3 `DialogsPage.update()`
  — keep model commits in `DialogsPageController` (`handleEvent` /
  `onModelsChanged`)!

### 2. Multi-Model Pages (12: `VideoPage`, 13: `TextEditPage`)

- **`VideoPage` (`video_page.d`, `video_controller.d`)**:
  - Replace `VideoPageTrackers` with `VideoPageModels.make(store)` holding
    `ModelHandle!VideoPageModel` and `ModelHandle!ScrollbarModel` (for the
    video scrub bar).
  - Pass `.modelHandle(...)` to `ScrollbarBuilder`.
  - Subscribe `VideoPage.update()` via `watchWidgetView` on `VideoPageModel`
    (and `ScrollbarModel` if read by page labels).
  - `VideoPageController`: watch `DemoModel`, `VideoPageModel`, and
    `ScrollbarModel` in `ModelStore`; move `update()` logic (including pausing
    playback when page becomes inactive) to `onModelsChanged()`; drop
    `update()`, `updateView()`, `requestUpdate()`, `Effects.withUpdate()`,
    `Effects.withView()`.
- **`TextEditPage` (`textedit_page.d`, `textedit_controller.d`)**:
  - Replace `TextEditPageTrackers` with `TextEditPageModels.make(store)`
    holding `ModelHandle!TextEditPageModel` and `ModelHandle!TextEditModel`
    fields (registered in `store`).
  - Pass `.modelHandle(...)` to `TextInputBuilder`.
  - Subscribe `TextEditPage.update()` via `watchWidgetView` on page model and
    text edit models.
  - `TextEditPageController`: watch `DemoModel` and page/text models in
    `ModelStore`, move `update()` to `onModelsChanged()`, drop `update()`,
    `updateView()`, `requestUpdate()`.

### 3. Page 16 (`InputModesPage`) on `InputStateModel`

- `InputModesPage` (`input_modes_page.d`):
  - Holds `ModelReader!InputModesPageModel fReader`,
    `ModelReader!InputStateModel fInputReader` (from `ui.getInputState()`),
    and `ModelReader!CommandBindingsModel fBindingsReader` (from
    `ui.getCommands().getBindingsModel()`).
  - Subscribes `store.watchWidgetView(..., root, &update)` on all three slots:
    `fReader.getSlotId()`, `fInputReader.getSlotId()`, and
    `fBindingsReader.getSlotId()`.
  - `update()` reads `fInputReader.get().getInputMode()` and
    `fInputReader.get().getInputContexts()` (re-rendering the HUD whenever any
    of the three readers reports `changed()`!).
- `InputModesPageController` (`input_modes_controller.d`):
  - Watches `DemoModel`, `InputModesPageModel`, `ui.getInputState()`, and
    `ui.getCommands().getBindingsModel()` via
    `store.watchController(..., this)`.
  - Removes manual polling fields `lastInputMode` and `lastContextChain`!
  - In `onModelsChanged()`:
    - If `!isPageActive(fDemo.get(), DemoPage.inputModes)`, call
      `cleanupActiveModes()`.
    - Call `syncPageStatusHandle(fDemo, DemoPage.inputModes,
      fPage.formatStatus())`.
  - In `onTimer`: `stepArenaSimulation(dtSec)` commits `InputModesPageModel`
    via `ModelHandle` (automatically scheduling `page.update()`) and returns
    `Effects()`.
  - Remove `override Effects update()`, `override void updateView()`, and
    `requestUpdate()`.

### 4. Cleanup `source/guidemo/common.d` & `source/guidemo/demo_ui.d`

- Delete the old `ModelTracker`-based `PageControllerParams`, `syncPageStatus`,
  `registerSimplePage`, and `registerTrackedPage` (rename `PageModelParams` ->
  `PageControllerParams` and `syncPageStatusHandle` -> `syncPageStatus` for
  clean final names).
- Remove temporary `demoTracker` creation in `demo_ui.d`.
- Verify zero remaining matches in `source/guidemo/`:
  ```bash
  rdmd .agents/skills/search-code/scripts/search_code.d --expect-none \
    -e '\b(ModelTracker|requestUpdate|syncModels|updateView)\b' source/guidemo/
  ```

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
