# Phase 02: Composite Controls Part 1 (`Checkbox`, `ComboBox`, `TabControl`)

## Goal

Migrate the first four standard composite controls to `ModelStore`-driven
per-widget view watches (`watchWidgetView`), `ModelHandle!T`/`ModelReader!T`,
and widget-owned auto-registration:

1. Shared helpers in `yguilib/controls/internal/composite_view.d`.
2. `Checkbox` (`checkbox_model.d`, `checkbox_view.d`, `checkbox.d`).
3. `ComboBox` (`combobox.d`).
4. `TabControl` & `TabbedPanel` (`tabcontrol.d`, `tabbed_panel.d`), removing
   `TabbedPanel.fUi` and its `AppEvent.makeNoRepeatUpdate()` hack.

## Files to Modify

- `yguilib/source/yguilib/controls/internal/composite_view.d`
- `yguilib/source/yguilib/controls/checkbox_model.d`
- `yguilib/source/yguilib/controls/checkbox_view.d`
- `yguilib/source/yguilib/controls/checkbox.d`
- `yguilib/source/yguilib/controls/combobox.d`
- `yguilib/source/yguilib/controls/tabcontrol.d`
- `yguilib/source/yguilib/controls/tabbed_panel.d`

## Implementation Details

### 1. `composite_view.d` Helpers

- Add `ModelHandleBinding(M : VersionedModel)` (or extend `ModelBinding!M`
  using distinct method names — remember `codestyle.md` forbids D function
  overloads!):
  - `void setModel(M model)`
  - `void setHandle(ModelHandle!M handle)`
  - Transitional `void setTracker(ref ModelTracker!M src)` (kept until
    Phase 08 removes all `ModelTracker` callers)
  - `ModelHandle!M resolveOrCreateForWidget(UiSystem ui, Widget owner,
    scope M delegate() makeDefault)`:
    - Resolves the model (or calls `makeDefault()` if unbound).
    - If `ui.getModelStore() !is null`, calls
      `ui.getModelStore().ensureRegisteredForWidget(owner, model)` and returns
      the `ModelHandle!M`; otherwise returns `ModelHandle!M(model)`.
  - `ModelHandle!M requireForWidget(UiSystem ui, Widget owner, string message)`:
    - Asserts bound, calls `ensureRegisteredForWidget(owner, model)` when
      `ui.getModelStore() !is null`.
- Note: check `ModelHandle!M` internals — `ModelStore.ensureRegisteredForWidget`
  can accept `M`, and `ModelHandle!M` can expose `package(yguilib) T rawModel()`
  (or `ModelBinding` can store `M fModel` directly) so `ModelHandleBinding`
  does not need to duplicate `ModelTracker` state.

### 2. `Checkbox` (`checkbox_model.d`, `checkbox_view.d`, `checkbox.d`)

- In `CheckboxModel` (`checkbox_model.d`):
  - Add `package(yguilib) ModelSlotId watchSlotId() const nothrow @safe @nogc`
    returning `getSlotId()`.
  - In `CommandCheckboxModel`: override `watchSlotId()` to return
    `fState.getSlotId()` (the system-registered `CommandStateModel` slot).
- In `CheckboxBuilder.build()` (`checkbox.d`):
  - If `cast(CommandCheckboxModel) userModel is null` and
    `ui.getModelStore() !is null`, call
    `ui.getModelStore().ensureRegisteredForWidget(root, userModel)`.
  - Pass `ui` into `view.bindCheckbox(ui, root, box, label, checkboxStyle)`
    (or use a small `CheckboxBindParams` struct so constructor/method param
    count stays <= 3-4 clean args per `codestyle.md`).
- In `CheckboxEntry` (`checkbox_view.d`):
  - Replace `ModelTracker!CheckboxModel fTracker` with
    `ModelReader!CheckboxModel fReader`.
  - Give `fLabel` a lightweight `StateLook` in `setStyle()` whose `normal`,
    `checked`, `hovered`, and `pressed` text colors are `style.textColor`,
    `disabled` text color is `style.disabledTextColor`, and `sinkPx = 0.0f`
    (call `labelLook.reset(fLabel)`). Because `applyColors` only touches
    `textLabel` when `background`/`border` are null, `StateLookSystem.preLayout`
    automatically updates `fLabel`'s disabled color whenever an ancestor's
    `inputEnabled` changes — without `CheckboxWidgetView` polling!
  - In `bindCheckbox()`: if `ui.getModelStore() !is null` and
    `!model.watchSlotId().isNull`, register
    `ui.getModelStore().watchWidgetView(slot, root, &e.syncFromModel)` where
    `slot = model.watchSlotId()`.
  - `e.syncFromModel()` runs `e.sync()` (returns `void`). Keep
    `CheckboxWidgetView.update()` working for direct unit-test calls.
  - Note: in `checkbox_view.d`'s ancestor-disabled test, ensure `showChanges()`
    also passes `labelOf(cb)` into `StateLookSystem.preLayout` (just like
    `WidgetSystemPipeline` does at runtime!).

### 3. `ComboBox` (`combobox.d`)

- On `ComboBoxBuilder`:
  - Add `.model(ComboBoxModel m)` and
    `.modelHandle(ModelHandle!ComboBoxModel h)`.
  - Keep `.tracker(ref ModelTracker!ComboBoxModel t)` temporarily until
    Phases 05-07 migrate callers (removed in Phase 08).
  - In `build()`: resolve model via `requireForWidget(ui, w, ...)` so an
    unregistered `ComboBoxModel` is auto-registered as widget-owned.
- In `ComboBoxEntry`:
  - Store `ModelHandle!ComboBoxModel handle` and
    `ModelReader!ComboBoxModel reader`.
  - Add `void syncView()` checking
    `if (reader.changed()) ComboBoxWidgetView.syncEntry(this);`.
- In `ComboBoxWidgetView.addEntry()`:
  - If `e.ui.getModelStore() !is null` and `!e.handle.getSlotId().isNull`,
    call `e.ui.getModelStore().watchWidgetView(slot, e.widget, &e.syncView)`
    with `slot = e.handle.getSlotId()`.
- In `ComboBoxWidgetViewController`:
  - `handleMenuAction`: mutate via `e.handle.edit()`/`commit()`, do NOT need
    `HandleResult.consumedUpdate()` (return `HandleResult.consumed()`, because
    committing `ComboBoxModel` automatically schedules `e.syncView` and wakes
    any controller watching the model!). Keep `syncEntry(e)` or let `ModelStore`
    sync it — check existing unit tests calling `ctrl.handleEvent(ev)` directly
    without `runQueuedEvents` and keep direct sync if unit tests assert
    immediate caption change after `handleEvent`, OR update those tests.
  - `handlePress`: return `HandleResult.consumed()` (opening `PopupMenu`
    marks widgets dirty directly).

### 4. `TabControl` & `TabbedPanel` (`tabcontrol.d`, `tabbed_panel.d`)

- On `TabControlBuilder`:
  - Add `.modelHandle(ModelHandle!TabsModel h)` and
    `.switcherHandle(ModelHandle!SwitcherModel h)` (keeping `.modelTracker` /
    `.switcherTracker` temporarily until Phases 05-07).
  - In `build()`: resolve `TabsModel` via
    `resolveOrCreateForWidget(ui, root, ...)` and, if a switcher model is
    provided, `ensureRegisteredForWidget(root, ...)`.
- In `TabControlEntry`:
  - Replace `ModelTracker!TabsModel tracker` with `ModelHandle!TabsModel handle`
    + `ModelReader!TabsModel reader`.
  - Replace `Nullable!(ModelTracker!SwitcherModel) switcherTracker` with
    `Nullable!(ModelHandle!SwitcherModel) switcherHandle`, and
    `ModelTracker!TabsModel switcherSource` with
    `ModelReader!TabsModel switcherSource`.
  - Add `void syncView()` that runs `if (reader.changed()) syncTabsCount(this);`
    and clears `viewDirty`.
- In `TabControlWidgetView`:
  - Store `UiSystem fUi` (passed via `registerTabControl` / ctor, or passed
    from `TabControlBuilder.build` when binding).
  - When binding an entry (`registerTabControl` / `bindModel`): subscribe
    `store.watchWidgetView(tabsSlot, root, &entry.syncView)` (owned by `root`,
    so `releaseWidget(root)` cleans it up automatically).
- In `TabControlWidgetViewController`:
  - Subscribe to `tabsSlot` via `store.watchController(tabsSlot, this)` when
    an entry has a linked `switcherHandle` (and clean up or rely on slot
    disposal; when `tabsSlot` is shared, unwatch in `unregisterViewWidget` if
    no other entry watches that same `tabsSlot`).
  - Move linked switcher syncing out of `override Effects update()` into
    `override void onModelsChanged()`! Remove `override Effects update()` from
    `TabControlWidgetViewController`.
  - In `handleEvent`: `buttonPress` / `nextTab` / `prevTab` commit `TabsModel`
    and linked `SwitcherModel` directly -> return `HandleResult.consumed()`
    instead of `consumedUpdate()` (committing notifies `ModelStore`!).
    `scrollLeft`/`scrollRight`/`scrollChanged` mutate widgets directly ->
    return `HandleResult.consumed()` instead of `consumedView()`.
- In `TabbedPanel` & `TabbedPanelBuilder` (`tabbed_panel.d`):
  - Add `.modelHandle(ModelHandle!TabsModel h)` on `TabbedPanelBuilder`.
  - Register `TabsModel` (if created/unregistered) and `SwitcherModel` via
    `ensureRegisteredForWidget(root, ...)`.
  - Remove `private UiSystem fUi;` from `TabbedPanel` and remove
    `fUi.sendAppEvent(AppEvent.makeNoRepeatUpdate());` from `selectTab()`!
    (Keep `tabsTracker` / `switcherTracker` fields on `TabbedPanel` ONLY if
    external callers in `yvidtrim`/`guidemo` still access them before
    Phases 05-07, OR add `ModelHandle!TabsModel tabsHandle` /
    `ModelHandle!SwitcherModel switcherHandle` alongside and drop the tracker
    fields in Phase 08.)

## Unit Tests to Add / Verify

- `checkbox_view.d` & `checkbox.d`: committing `CheckboxStateModel` or
  `CommandStateModel` updates the checkbox automatically via
  `runQueuedEvents(ui)` without calling `updateView()` or `ctrl.update()`;
  unsubscribes it cleanly.
- `combobox.d`: committing `ComboBoxModel` updates caption and menu items via
  `runQueuedEvents(ui)` without `updateView()`.
- `tabcontrol.d` & `tabbed_panel.d`: committing `TabsModel` (and calling
  `panel.selectTab(...)`) updates `TabControl` and linked `SwitcherModel` via
  `runQueuedEvents(ui)` with zero `Kind.update` events posted.

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
