# Phase 04: `yguilib` Utils, `helloworld`, & `guidemo` Shell Migration

## Goal

Migrate `yguilib/utils/*`, `yguilib/examples/helloworld/`, and the `guidemo`
shell (`DemoView`, `DemoController`, `HoverButtonController`, `guidemoapp.d`)
to `ModelHandle!T`, `ModelReader!T`, `ModelStore` watches, and
`UiSystem.requestQuit()`, eliminating `DemoView.syncModels()` and its dual
tracker.

## Files to Modify

- `yguilib/source/yguilib/utils/debugdraw.d`
- `yguilib/source/yguilib/utils/uiscale.d`
- `yguilib/examples/helloworld/app.d`
- `yguilib/examples/helloworld/view.d`
- `yguilib/examples/helloworld/controller.d`
- `source/guidemo/hover_button.d`
- `source/guidemo/view.d`
- `source/guidemo/controller.d`
- `source/guidemo/demo_ui.d`
- `source/guidemo/guidemoapp.d`

## Implementation Details

### 1. `DebugDrawController` (`yguilib/utils/debugdraw.d`)

- On `DebugDrawControllerBuilder`:
  - Add `ref DebugDrawControllerBuilder withWatchModel(ModelSlotId slot) return`
    (appends non-null `slot` to `fWatchSlots`).
- On `DebugDrawController`:
  - In ctor: for each `slot` in `builder.fWatchSlots`, call
    `builder.fUiSystem.getModelStore().watchController(slot, this)`.
  - In `cycleMode()`: call `syncTarget();` immediately (after updating `fMode`
    and invoking `fOnChange`).
  - Replace `override Effects update()` with `override void onModelsChanged()`
    calling `syncTarget();`!
  - In `handleEvent`: return `HandleResult.consumed()` instead of
    `consumedUpdate()`.
  - Update unit tests in `debugdraw.d` to verify `cycleMode()` applies
    immediately and watching a registered model re-targets in
    `onModelsChanged()` via `runQueuedEvents(ui)`.

### 2. `UiScaleController` (`yguilib/utils/uiscale.d`)

- In `handleEvent`: return `HandleResult.consumed()` instead of
  `consumedUpdate()` (changing scale updates `WindowMetricsModel` via
  `windowDisplayScaleChanged` and triggers `fOnChange`, which commits the app
  model).
- Update unit tests in `uiscale.d` if they asserted `effects.update`.

### 3. `helloworld` Example (`yguilib/examples/helloworld/`)

- `app.d`:
  - Create and register `HelloModel` via
    `auto handle = app.getUi().getModelStore().createShared!HelloModel();`.
  - Pass `handle.reader()` to `new HelloView(app.getUi(), handle.reader())`
    and `handle` to `new HelloController(app.getUi(), handle, view)`.
- `view.d`:
  - Replace `ModelTracker!HelloModel` with `ModelReader!HelloModel`.
  - Register
    `ui.getModelStore().watchWidgetView(reader.getSlotId(), root, &update)`
    when `!reader.getSlotId().isNull`.
  - `update()` checks `if (!reader.changed()) return;` and updates `helloLabel`.
- `controller.d`:
  - Replace `ModelTracker!HelloModel` with `ModelHandle!HelloModel`.
  - Remove `override Effects update()` and `override void updateView()`.
  - In `handleEvent`: mutate via `handle.mutate((m) { ... });` and return
    `HandleResult.consumed()`.
  - Update unit tests in `view.d` and `controller.d` to test via `ModelHandle`
    / `runQueuedEvents(ui)`.

### 4. `HoverButtonController` (`source/guidemo/hover_button.d`)

- `HoverButtonController` mutates widgets directly (no `VersionedModel`).
- Remove `override void updateView()`.
- Add a small helper `flushDirtyVisuals()` iterating `entries` and calling
  `applyVisualState(entry)` when `entry.visualDirty` is true.
- Call `flushDirtyVisuals()` at the end of `handleButtonEvent()` and
  `onFrame()` (returning `HandleResult.consumed()` / `Effects()` instead of
  `Effects.withView()`).
- Update unit tests in `hover_button.d` accordingly.

### 5. `guidemo` Shell (`view.d`, `controller.d`, `demo_ui.d`, `guidemoapp.d`)

- `DemoView` (`source/guidemo/view.d`):
  - Constructor takes `UiSystem ui`, `ModelReader!DemoModel demoReader`,
    `ModelHandle!TabsModel tabsHandle`, `ModelHandle!SwitcherModel pagesHandle`
    (use a `DemoViewParams` struct so the constructor has <= 3 params per
    `codestyle.md`!).
  - **Eliminate `DemoView.syncModels()`, `modelsTracker`, and `tabsTracker`!**
  - `DemoView` stores ONLY `ModelReader!DemoModel fDemoReader` (compile-time
    read-only; cannot edit `DemoModel`!).
  - In ctor: build `TabControlBuilder` with `.modelHandle(tabsHandle)` and
    pages container with `WidgetBuilder.switcher(...)` (passing
    `ModelTracker!SwitcherModel(pagesHandle.rawModel)` or transitional helper
    until Phase 08 updates `WidgetBuilder.switcher`).
  - Subscribe
    `ui.getModelStore().watchWidgetView(fDemoReader.getSlotId(), view, &update)`
    when `!fDemoReader.getSlotId().isNull`.
  - `update()` checks `if (fDemoReader.changed())` and updates `statusLabel`
    and `hintLabel`.
- `DemoController` (`source/guidemo/controller.d`):
  - `DemoControllerParams` holds `UiSystem ui`, `ModelHandle!DemoModel`,
    `ModelHandle!TabsModel`, `ModelHandle!SwitcherModel` (no `DemoView`
    dependency needed at all!).
  - In ctor: watch `DemoModel` via
    `ui.getModelStore().watchController(fDemo.getSlotId(), this)`.
  - Remove `override Effects update()`, `override void updateView()`, and all
    `requestUpdate()` calls!
  - Implement `override void onModelsChanged()`:
    - If `fDemo.get().quitRequested`: call `getUiSystem().requestQuit()` and
      return.
    - Sync `fTabs.activeTab` and `fPages.activeIndex` from
      `fDemo.get().activePage` (skipping edit/commit when unchanged). Because
      both models are registered in `ModelStore`, committing them wakes
      `TabControlWidgetView` and `SwitcherSystem` in the **same** step!
  - In `handleEvent`:
    - `handleHeaderTabEvent`: commit `DemoModel` via `fDemo`, return
      `HandleResult.consumed()` (no `requestUpdate()`, no `consumedUpdate()`).
    - `handlePageCommand`: commit `DemoModel` via `fDemo`, return
      `HandleResult.consumed()`.
    - `handleQuit`: set `quitRequested = true`, call
      `getUiSystem().requestQuit()`, return `HandleResult.consumed()`.
- `demo_ui.d`:
  - Register `demoModel`, `tabsModel`, and `pagesSwitcherModel` in
    `ui.getModelStore()` via `registerShared(...)` (or `registerForWidget` for
    `pagesSwitcherModel` if owned by `content`; `registerShared` keeps it
    cleanly alive for `DemoController`).
  - Expose `ModelHandle!DemoModel modelHandle` on `DemoUi` (keeping
    `DemoModel model` if any test reads it).
  - For the 18 page registrations (migrated in Phases 05-06), temporarily pass
    `auto demoTracker = ModelTracker!DemoModel(demoModel);` into
    `registerDemoPages(...)` so all 18 pages keep compiling untouched until
    Phases 05-06!
- `guidemoapp.d`:
  - `pushDebugControllers` takes `ModelHandle!DemoModel demoHandle` instead of
    `ref ModelTracker!DemoModel`, calls
    `.withWatchModel(demoHandle.getSlotId())` on `DebugDrawControllerBuilder`,
    `demoHandle.mutate(...)`.

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
