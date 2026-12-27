# Phase 05: Migrate `SwitcherSystem` & `TextEditSystem`, Register Models & Docs

Part of `plans/uisystem-pipeline-phase2.md`.
Depends on Phase 04 (system models and `PressActionSystem` migrated).

## Objective

Migrate `SwitcherSystem` and `TextEditSystem` to watch their live widgets'
`ModelStore` slots via `onModelsChanged(ctx)` and drop `SystemPhase.update`
from both systems (leaving only `StateLookSystem` on `SystemPhase.update`, so
hover/press never walks the widget tree for switchers or text edits). Register
all production `SwitcherModel` and `TextEditModel` instances with explicit
owners in `ModelStore`, and update `ARCHITECTURE.md`, the research doc status
note, and `TODO.md`.

## Changes

### 1. Migrate `SwitcherSystem`

File: `yguilib/source/yguilib/widgets/internal/switcher_system.d`

- Change `getPhases()` from `SystemPhase.update | SystemPhase.preLayout` to
  `SystemPhase.preLayout` only; remove `override void update(...)`.
- Add private `ReusableArray!Widget fWatched;` (from
  `yguilib.internal.allochelpers`).
- Add `package(yguilib) void watchWidget(Widget w)`:
  - If `w is null || w.getReleased() || w.components.switcher is null ||
    host is null || host.getModelStore() is null`: return.
  - Get `const slot = w.components.switcher.tracker.getModel().getSlotId();`
  - If `slot.isNull`: return (isolated/unregistered test model; still synced
    by `preLayout`).
  - If `fWatched.addUnique(w)`: call
    `host.getModelStore().watchSystem(slot, this);`.
- Implement `override bool onModelsChanged(ref WidgetSystemContext ctx)`:
  - Iterate `fWatched[]` (O(watched switchers), no full tree walk!) and call
    `syncSwitcher(w)` on each live widget.
  - Return `false` (`syncSwitcher` already calls
    `widget.update(WidgetUpdateScope.layout)` on any visibility change, which
    makes `root.isTreeLayoutDirty()` true and triggers Phase 3 render).
- In `override void preLayout(ref WidgetSystemContext ctx)`:
  - Keep `syncTree(ctx.root)` (handles newly added children, newly visible
    switchers, and manually-attached components); while visiting a widget with
    `w.components.switcher !is null`, also call `watchWidget(w)` so any
    registered switcher attached without `WidgetBuilder` is lazily subscribed.
- In `override void onWidgetReleased(Widget w)`:
  - Keep parent switcher sync (`syncSwitcherExcluding(parent, w)`).
  - Also remove `w` from `fWatched`: if removed and `w.components.switcher`
    had a registered live slot that no remaining widget in `fWatched[]` shares,
    call `host.getModelStore().unwatchSystem(slot, this)` (when `host !is null`
    and `slot` is alive).
- In `override void onUnregister()`:
  - Call `fWatched.clear(); super.onUnregister();`.
- In `WidgetBuilder.switcher(ref ModelTracker!SwitcherModel tracker)`
  (`yguilib/source/yguilib/widgets/builder.d`):
  - After attaching `fWidget.components.switcher`, if `fUi !is null` and
    `auto sys = fUi.findWidgetSystem!SwitcherSystem()`:
    call `sys.watchWidget(fWidget);`.

### 2. Migrate `TextEditSystem`

File: `yguilib/source/yguilib/widgets/internal/text_edit_system.d`

- Change `getPhases()` to `SystemPhase.capture | SystemPhase.event |
  SystemPhase.preLayout` (dropping `SystemPhase.update`); remove
  `override void update(...)`.
- Add private `ReusableArray!Widget fWatched;`.
- Add `package(yguilib) void watchWidget(Widget w)`:
  - If `w is null || w.getReleased() || w.components.textEdit is null ||
    host is null || host.getModelStore() is null`: return.
  - Get `const slot = w.components.textEdit.tracker.getModel().getSlotId();`
  - If `slot.isNull`: return.
  - If `fWatched.addUnique(w)`: call
    `host.getModelStore().watchSystem(slot, this);`.
- Implement `override bool onModelsChanged(ref WidgetSystemContext ctx)`:
  - Sync `focused` (if non-null) and each live widget in `fWatched[]` via
    `syncModel(w, ctx)` (which calls `refresh` -> `w.update(visuals)` when
    text/draft actually changed).
  - Return `false`.
- In `override void preLayout(ref WidgetSystemContext ctx)`:
  - Keep `pollFocus(ctx)`, `syncModels(ctx)` (and lazily call `watchWidget(w)`
    for any visited `TextEditComponent`), and `needsRefresh`.
- In `override void onWidgetReleased(Widget w)`:
  - Remove `w` from `fWatched`; if removed and its model slot is live and not
    shared by another widget in `fWatched[]`, call
    `host.getModelStore().unwatchSystem(slot, this)`.
  - Keep existing `dragEdit`/`focused` cleanup.
- In `override void onUnregister()`:
  - Call `fWatched.clear();` along with existing cleanup.
- In `TextInputBuilder.build(UiSystem ui, Widget parent, RectF rect)`
  (`yguilib/source/yguilib/controls/text_input.d`):
  - After building `Widget w`, if
    `auto sys = ui.findWidgetSystem!TextEditSystem()`:
    call `sys.watchWidget(w);`.

### 3. Register Production `SwitcherModel` & `TextEditModel` Instances

Register each production `SwitcherModel` / `TextEditModel` with its explicit
owner in `ui.getModelStore()`:

- **`yguilib` controls:**
  - `yguilib/source/yguilib/controls/ui_layers.d`: register layer
    `SwitcherModel` with `ui.getModelStore().registerForWidget(layer,
    switcherModel)` (and call `SwitcherSystem.watchWidget(layer)` if
    registered after `.switcher(...)`, or register before building or use
    `registerForWidget` right after `build` + `watchWidget`).
    *Tip:* to ensure `WidgetBuilder.switcher(...)` sees the registered slot
    immediately, either register the model before `.switcher(...)` when the
    owner widget already exists, or pass `registerForWidget(w, model)` right
    after `build()` and call `watchWidget(w)` (or have `WidgetBuilder` expose
    a tiny `build()` sequence / `registerShared` when owner is the app).
    Prefer `registerForWidget(w, model)` for widget-owned models so
    `releaseWidget(w)` disposes them automatically!
  - `yguilib/source/yguilib/controls/tabbed_panel.d`: register `switcherModel`
    for the panel root widget (`registerForWidget(root, switcherModel)` +
    `watchWidget(content)`).
  - `yguilib/source/yguilib/controls/internal/file_dialog_view.d`: register
    `pathText`, `nameText`, `folderName` for `e.card`
    (`ui.getModelStore().registerForWidget(card, ...)` in `FileDialogEntry`
    ctor — `card` already exists before `buildField` calls `TextInputBuilder`!).
- **`source/yvidtrim/`:**
  - `source/yvidtrim/uitree/mainview.d`: register overlay `SwitcherModel` via
    `ui.getModelStore().registerForWidget(overlaySwitcher, swModel)` (and
    subscribe via `preLayout` or `registerForWidget(root, swModel)` before
    building `overlaySwitcher` so `WidgetBuilder.switcher` subscribes
    immediately!).
  - `source/yvidtrim/uitree/overlays.d`: register the `TextEditModel`s for
    the jump/options input fields via `ui.getModelStore().registerForWidget`
    (on the overlay card / root widget before `TextInputBuilder.build`, so
    `TextInputBuilder.build` subscribes immediately!).
- **`source/guidemo/`:**
  - `source/guidemo/view.d`: register `pagesTracker`'s `SwitcherModel` via
    `ui.getModelStore().registerForWidget(content, swModel)` (before building
    `pages` so `WidgetBuilder.switcher` subscribes immediately!).
  - `source/guidemo/pages/canvas_page.d` & `canvas_controller.d`:
    - Register `slot7Tracker`'s `SwitcherModel` via
      `ui.getModelStore().registerForWidget(root, swModel)` (before building
      `slot7Switcher`).
    - Move `syncSlot7()` out of `CanvasPage.update()` (Phase 3) into a
      `void syncModels()` method called from `CanvasPageController.update()`
      (Phase 2), matching `DialogsPage.syncModels()` and `DemoView.syncModels()`
      so no `ModelStore` model is committed during Phase 3!
  - `source/guidemo/pages/dialogs_page.d`: register `titleTracker`'s
    `TextEditModel` via `ui.getModelStore().registerForWidget(root, ...)`.
  - `source/guidemo/pages/textedit_page.d`: register the 4 `TextEditModel`s
    via `ui.getModelStore().registerShared(...)` (or `registerForWidget` on
    page `root` — pass `ui` or register in `TextEditPage` ctor before
    `TextInputBuilder.build`).

### 4. Update Tests

- `yguilib/source/yguilib/widgets/internal/switcher_system.d`:
  - Update unittest: assert `sys.getPhases() == SystemPhase.preLayout`, test
    both `preLayout` (unregistered standalone model) and `ModelStore`-driven
    `onModelsChanged` + automatic unwatch on `onWidgetReleased`.
- `yguilib/source/yguilib/widgets/internal/text_edit_system.d`:
  - Update unittest: assert `(f.sys.getPhases() & SystemPhase.update) == 0`,
    test `ModelStore`-driven `onModelsChanged` syncing text changes on watched
    text edits without `SystemPhase.update`, and unwatch on `onWidgetReleased`.
- `yguilib/source/yguilib/internal/uisystem_test.d` (and any tests in
  `tabcontrol.d` / `text_input.d` that rely on committing a `SwitcherModel` or
  `TextEditModel` in `UiSystemImpl`):
  - Register those test models in `ui.getModelStore()`.
  - Add an integration test verifying:
    1. Committing a registered `SwitcherModel` on a clean tree wakes
       `SwitcherSystem.onModelsChanged`, reveals a hidden `hideWhenEmpty`
       switcher, and lays out in a single `stepForTest()` without
       `Effects.update`.
    2. Committing a registered `TextEditModel` on a clean tree wakes
       `TextEditSystem.onModelsChanged` and refreshes the widget in a single
       `stepForTest()` without `Effects.update`.
    3. Hover (`requestSystemUpdate()`) runs `StateLookSystem` only (0
       `SwitcherSystem` / `TextEditSystem` / `Controller` work).

### 5. Documentation & `TODO.md`

- `ARCHITECTURE.md` (must remain strictly under 300 lines):
  - Mention `model_store.d` in the `yguilib/source/yguilib/` tree listing.
  - Update Section 2 ("Phase 2 Sync, Timers & Model-View-Controller Loop") to
    reflect `ModelStore` bounded convergence, `ModelHandle!T` /
    `ModelReader!T` ownership/lifetimes, `removeController`, and selective
    system/view wakeups.
- `documentation/uisystem-pipeline-simplification.md`:
  - Update the top `> **Status:**` note to record that Phase 2 (Tier 2) is
    implemented via `plans/uisystem-pipeline-phase2.md` (phases 01-05) and
    Phase 3 (Tier 3) remains proposed.
- `TODO.md`:
  - Update the first bullet to:
    ```
    - implement phase 3 of @documentation/uisystem-pipeline-simplification.md
      (phases 1-2 done)
    ```

## Verification

Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
rdmd .agents/skills/check/scripts/check_line_length.d \
  -f --max-lines 299 ARCHITECTURE.md
```
Confirm all static checks, line limits, C tests, and D tests (`yguilib`,
`yvidtrim`, `guidemo`, `helloworld`) pass.
