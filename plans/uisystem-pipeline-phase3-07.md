# Phase 07: `yvidtrim` Migration (`ModelHandle`, `ModelStore`, `WindowMetrics`)

## Goal

Migrate the entire `yvidtrim` application (`app.d`, `controller.d`, `view.d`,
`uitree/*`, `commands.d`) to `ModelHandle!T` (writers), `ModelReader!T`
(read-only views), `ModelStore` watches, `WindowMetricsModel`, and
`UiSystem.requestQuit()`, removing `MainView.syncModels()`, dual trackers,
`override Effects update()`, `override void updateView()`, `requestUpdate()`,
and `forwardWindowRedrawEvent()`.

## Files to Modify

- `source/yvidtrim/app.d`
- `source/yvidtrim/controller.d`
- `source/yvidtrim/view.d`
- `source/yvidtrim/commands.d`
- `source/yvidtrim/uitree/mainview.d`
- `source/yvidtrim/uitree/timeline.d`
- `source/yvidtrim/uitree/overlays.d`
- `source/yvidtrim/uitree/tutorial.d`

## Implementation Details

### 1. `source/yvidtrim/app.d`

- Register `initialModel` (`MainModel`), timeline `ScrollbarModel`, and
  `initOpts` (`OptionsModel`) in `app.getUi().getModelStore()` via
  `registerShared(...)` -> `mainHandle`, `sbHandle`, `optionsHandle`.
- Update `storeUiScale(int percent)` closure to mutate via
  `mainHandle.mutate((m) { m.uiScalePercent = percent; })`.
- Pass `mainHandle.reader()` + `sbHandle` to `MainViewParams`, and
  `mainHandle` + `sbHandle` + `optionsHandle` to `MainControllerParams`.
- Remove manual `view.update();` before `app.run()` if `MainView` syncs
  initial state in its ctor + `EventLoop.flushInitialModels()` handles any
  pre-loop commits.

### 2. `source/yvidtrim/uitree/*` (`mainview`, `timeline`, `overlays`)

- `mainview.d`:
  - `makeMainViewWidgets(...)` accepts `ModelHandle!ScrollbarModel sbHandle`
    instead of `ref ModelTracker!ScrollbarModel`, passing
    `.modelHandle(sbHandle)` to `ScrollbarBuilder`.
  - Register zoom horizontal/vertical `ScrollbarModel`s and video viewport
    `SwitcherModel` in `ui.getModelStore()` via `registerForWidget(...)`,
    storing `ModelHandle!ScrollbarModel` / `ModelHandle!SwitcherModel` on
    `MainViewWidgets`.
- `overlays.d`:
  - Replace all `ModelTracker!T` fields on `OverlayWidgets` (combobox models,
    scrollable text boxes, text edits, options `TabbedPanel`, checkboxes) with
    `ModelHandle!T` (registering every child model in `ui.getModelStore()` via
    `registerForWidget(card, ...)`).
  - Pass `.modelHandle(...)` to `ComboBoxBuilder`, `ScrollableTextBoxBuilder`,
    `TextDialogBuilder`, `TextInputBuilder`, `TabbedPanelBuilder`.
  - Keep `CheckboxStateModel`s registered via `registerForWidget(card, ...)`.
- `timeline.d` & `commands.d` & `tutorial.d`:
  - Replace any remaining `ModelTracker` uses with `ModelHandle` /
    `ModelReader`.

### 3. `source/yvidtrim/view.d` (`MainView`)

- `MainViewParams`:
  - Replace `withModelTracker` / `withScrollbarTracker` with
    `withMainReader(ModelReader!MainModel)` and
    `withScrollbarHandle(ModelHandle!ScrollbarModel)` (plus `getMainReader()`,
    `getScrollbarHandle()`).
- **Eliminate `fModelsTracker`, `fThemeTracker`, `fSettingsTracker`, and
  `MainView.syncModels()`!**
  - `MainView` holds ONLY `ModelReader!MainModel fMainReader` (compile-time
    read-only — cannot mutate `MainModel`!) and `ModelReader!WindowMetricsModel`
    (optional, or subscribed directly via `watchWidgetView`).
  - Phase 2 derived-model sync (called ONLY from
    `MainController.onModelsChanged()` and `MainView` ctor / `syncForTest()`,
    NEVER from Phase 3 `update()`!):
    - `void syncDerivedModels(const MainModel m)`: runs
      `syncVideoVisibility(m)`, `syncZoom(m)`,
      `syncUiScaleDialog(m.uiScalePercent)`, `syncTextBoxes(m)`,
      `syncOptionsTab(m.optionsTab)`, `syncDialogs(m.activeOverlay)` (note:
      `syncDialogs` calls `showDialog`/`closeDialog` and `focusScaleWidth`,
      which commit registered models — running it in Phase 2 `onModelsChanged()`
      keeps Phase 3 strictly read-only!).
    - `void syncThemeCombos()`: syncs theme/control-look combobox models from
      `fUi.getTheme()`.
    - `void syncSettingsCombos()`: syncs mouse-open-action combobox model from
      `fUi.getSettings()`.
  - Phase 3 view sync (`ModelStore`-driven):
    - In ctor: subscribe
      - `store.watchWidgetView(fMainReader.getSlotId(), fWidgets.root, &update)`
        (when slot non-null)
      - `store.watchWidgetView(metricsSlot, fWidgets.root, &syncOverlaySizes)`
        where `metricsSlot = fUi.getWindowMetrics().getSlotId()`
    - `update()` checks `if (fMainReader.changed()) syncWidgets();` and NEVER
      commits any registered model!
    - `syncOverlaySizes()` clamps overlay card sizes whenever
      `WindowMetricsModel` commits (resize, scale change, fullscreen).
  - Keep `version (unittest) void syncForTest()` calling
    `syncDerivedModels(fMainReader.get())`, `syncThemeCombos()`,
    `syncSettingsCombos()`, `update()`, `syncOverlaySizes()` so existing
    headless `view.d` unit tests stay concise and green.

### 4. `source/yvidtrim/controller.d` (`MainController`)

- `MainControllerParams`:
  - Replace `withModelTracker`, `withScrollbarTracker`, `withOptionsTracker`
    with `withModelHandle(ModelHandle!MainModel)`,
    `withScrollbarHandle(ModelHandle!ScrollbarModel)`,
    `withOptionsHandle(ModelHandle!OptionsModel)`.
- `MainController`:
  - Stores `ModelHandle!MainModel fModel`,
    `ModelHandle!ScrollbarModel fScrollbar`,
    `ModelHandle!OptionsModel fOptions`, plus read-only readers
    `ModelReader!MainModel fMainSeen`, `ModelReader!OptionsModel fOptionsSeen`,
    `ModelReader!ThemeModel fThemeSeen`,
    `ModelReader!UiSettingsModel fSettingsSeen`, and
    `ModelReader!WindowMetricsModel fMetricsSeen`.
  - In ctor: subscribe `store.watchController(slot, this)` on `MainModel`,
    `OptionsModel`, `ThemeModel`, `UiSettingsModel`, and `WindowMetricsModel`.
  - Remove `override Effects update()`, `override void updateView()`, and
    `forwardWindowRedrawEvent()`!
  - Implement `override void onModelsChanged()`:
    - If `fMetricsSeen.changed()`: sync `pixelScaling` and `fullscreen` into
      `MainModel` (skipping commit when unchanged).
    - If `fOptionsSeen.changed()`: call `syncOptionsCommandState()`.
    - If `fMainSeen.changed()`: call `fView.syncDerivedModels(fModel.get())`.
    - If `fThemeSeen.changed()`: call `fView.syncThemeCombos()`.
    - If `fSettingsSeen.changed()`: call `fView.syncSettingsCombos()`.
    - Note: if `fMetricsSeen.changed()` commits `MainModel`, either check
      `fMainSeen.changed()` right after in the same call or let the next
      convergence pass pick it up cleanly (same step, well under 4 passes!).
  - In `handleEvent`:
    - Remove `windowEnterFullscreen`/`windowLeaveFullscreen`/`windowResized`/
      `windowExposed`/`windowDisplayScaleChanged` interception (now driven by
      `WindowMetricsModel`!). Check if any headless `controller.d` unit test
      calls `ctrl.handleEvent(windowResized)` directly without `EventLoop` and
      update it to dispatch through `runQueuedEvents(ui)` so `EventLoop`
      updates `WindowMetricsModel`.
    - Replace `HandleResult.consumedUpdate()` / `consumedView()` with
      `HandleResult.consumed()`.
    - On quit command: call `getUiSystem().requestQuit()` and return
      `HandleResult.consumed()`.
  - In `onTimer`:
    - Shuttle, dwell, audio, status, and busy timers commit models via
      `ModelHandle` or call `fView.advanceBusyIndicator(dt)` directly (which
      marks the busy indicator widget dirty) and return `Effects()`.
    - Verify shuttle/audio ticks now update `MainView` AND timeline
      `ScrollbarWidgetView` in the **same** step with **one** render!

### 5. Zero-Match Check in `source/yvidtrim/`

```bash
rdmd .agents/skills/search-code/scripts/search_code.d --expect-none \
  -e '\b(ModelTracker|requestUpdate|syncModels|updateView)\b' source/yvidtrim/
```

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
