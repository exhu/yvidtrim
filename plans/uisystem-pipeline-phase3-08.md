# Phase 08: Retire `ModelTracker!T` Completely

## Goal

Finish removing the last remaining `ModelTracker!T` uses inside `yguilib`
(`SwitcherComponent`, `TextEditComponent`, `PressAction`, `WidgetBuilder`,
composite builders' transitional `.tracker`/`.modelTracker`/`.switcherTracker`
shims, and internal tests), then delete `ModelTracker` from `yguilib/model.d`
and `check_null_safety.d`.

## Files to Modify

- `yguilib/source/yguilib/model.d`
- `yguilib/source/yguilib/model_store.d`
- `yguilib/source/yguilib/widgets/switcher_comp.d`
- `yguilib/source/yguilib/widgets/internal/switcher_system.d`
- `yguilib/source/yguilib/widgets/text_edit_comp.d`
- `yguilib/source/yguilib/widgets/internal/text_edit_system.d`
- `yguilib/source/yguilib/widgets/input_comp.d`
- `yguilib/source/yguilib/widgets/internal/press_action_system.d`
- `yguilib/source/yguilib/widgets/builder.d`
- `yguilib/source/yguilib/controls/internal/composite_view.d`
- `yguilib/source/yguilib/controls/combobox.d`
- `yguilib/source/yguilib/controls/dialog.d`
- `yguilib/source/yguilib/controls/scrollbars.d`
- `yguilib/source/yguilib/controls/scrollable_textbox.d`
- `yguilib/source/yguilib/controls/tabcontrol.d`
- `yguilib/source/yguilib/controls/tabbed_panel.d`
- `yguilib/source/yguilib/controls/text_input.d`
- `yguilib/source/yguilib/controls/ui_layers.d`
- `yguilib/source/yguilib/controls/virtlist.d`
- `yguilib/source/yguilib/app.d` (doc example)
- `yguilib/source/yguilib/commands/registry.d` (docs + unit tests)
- `yguilib/source/yguilib/commands/bindings_json.d` (unit tests)
- `yguilib/source/yguilib/controls/checkbox_model.d` (unit tests)
- `yguilib/source/yguilib/widgets/internal/dialog_layer_system.d` (unit tests)
- `yguilib/source/yguilib/widgets/internal/layout_system.d` (unit tests)
- `yguilib/source/yguilib/widgets/internal/popup_menu_system.d` (unit tests)
- `yguilib/source/yguilib/widgets/internal/system_pipeline.d` (unit tests)
- `yguilib/source/yguilib/widgets/internal/widget_painter.d` (unit tests)
- `yguilib/source/yguilib/widgets/test_fixture.d` (unit tests)
- Any remaining callers in `source/` (verify via `search-code`)
- `.agents/skills/check/scripts/check_null_safety.d`

## Implementation Details

### 1. Migrate `SwitcherComponent` & `WidgetBuilder.switcher`

- In `yguilib/widgets/switcher_comp.d`:
  - Replace `@SerIgnore ModelTracker!SwitcherModel tracker` with
    `@SerIgnore ModelHandle!SwitcherModel modelHandle` and
    `@SerIgnore ModelReader!SwitcherModel reader` (initialized from
    `modelHandle.reader()` in `this(ModelHandle!SwitcherModel handle)`).
  - Update `activeChildExcluding` to read `reader.get()`.
- In `yguilib/widgets/internal/switcher_system.d`:
  - `syncSwitcherExcluding`: call `comp.reader.changed()`.
  - `selectSwitcherChild`: edit/commit via `comp.modelHandle`.
  - `watchWidget`: read `w.components.switcher.modelHandle.getSlotId()`.
- In `yguilib/widgets/builder.d`:
  - Update `WidgetBuilder.switcher(ModelHandle!SwitcherModel handle)` (and add
    `WidgetBuilder.switcherModel(SwitcherModel m)` if convenient for raw
    unregistered models — auto-registering via
    `fUi.getModelStore().ensureRegisteredForWidget(fWidget, m)` when
    `fUi.getModelStore() !is null`, and similarly ensuring `handle`'s model is
    registered if standalone!).
  - Call `sys.watchWidget(fWidget)` AFTER registration so `SwitcherSystem`
    always receives a live slot!
  - Update callers of `WidgetBuilder.switcher(...)` (including `ui_layers.d`,
    `tabbed_panel.d`, `guidemo/view.d`, `guidemo/pages/canvas_page.d`,
    `yvidtrim/uitree/mainview.d`).

### 2. Migrate `TextEditComponent` & `TextEditSystem`

- In `yguilib/widgets/text_edit_comp.d`:
  - Replace `@SerIgnore ModelTracker!TextEditModel tracker` with
    `@SerIgnore ModelHandle!TextEditModel modelHandle` and
    `@SerIgnore ModelReader!TextEditModel reader` (initialized in
    `this(ModelHandle!TextEditModel handle)`).
  - Update `resetDraftFromModel()` to read `reader.get()`.
- In `yguilib/widgets/internal/text_edit_system.d`:
  - Update all `comp.tracker` reads/writes to use `comp.reader` (for
    `changed()` / `get()`) and `comp.modelHandle` (for cursor
    `edit()` / `commit()`).
  - `watchWidget`: read `w.components.textEdit.modelHandle.getSlotId()`.
- Update `TextInputBuilder` (`text_input.d`) and `MainView.focusScaleWidth`
  (`source/yvidtrim/view.d`) and `yvidtrim` tests if they accessed
  `field.components.textEdit.tracker` directly.

### 3. Migrate `PressAction.commandTracker`

- In `yguilib/widgets/input_comp.d`:
  - Replace `Nullable!(ModelTracker!CommandStateModel) commandTracker` with
    `Nullable!(ModelReader!CommandStateModel) commandReader`.
  - Update `bindCommand(...)` to set
    `ModelReader!CommandStateModel(registry.getStateModel())`.
- In `yguilib/widgets/internal/press_action_system.d`:
  - Replace `commandTracker` references with `commandReader` (`.changed()`,
    `.get()`).

### 4. Remove Transitional Tracker Shims on Composite Builders & `TabbedPanel`

- In `composite_view.d`: remove `ModelTracker` import, `setTracker`,
  `bindCompositeModel` tracker overloads, and simplify `ModelBinding!M` to
  work solely with `M` and `ModelHandle!M`.
- Remove transitional `.tracker(...)`, `.modelTracker(...)`,
  `.switcherTracker(...)` methods from `ComboBoxBuilder`, `TabControlBuilder`,
  `TabbedPanelBuilder`, `ScrollbarBuilder`, `ScrollableTextBoxBuilder`,
  `TextDialogBuilder`, `VirtListBuilder`, `TextInputBuilder`.
- In `TabbedPanel`: remove `tabsTracker` and `switcherTracker` fields,
  keeping clean `ModelHandle!TabsModel tabs` and
  `ModelHandle!SwitcherModel switcher` (update any remaining accesses).

### 5. Delete `ModelTracker` from `yguilib/model.d` & Update Tests

- Delete `struct ModelTracker` and its unittest from `yguilib/model.d`;
  update doc comments on `VersionedModel` to reference `ModelHandle!T`,
  `ModelReader!T`, and `ModelStore`.
- Update `yguilib/model_store.d` unit test #4 (drop the `ModelTracker`
  sub-case) and all remaining `yguilib` unit tests (`commands/registry.d`,
  `commands/bindings_json.d`, `checkbox_model.d`, `dialog_layer_system.d`,
  `layout_system.d`, `popup_menu_system.d`, `system_pipeline.d`,
  `widget_painter.d`, `test_fixture.d`, `app.d` docstring).
- Remove `ModelTracker` from `.agents/skills/check/scripts/check_null_safety.d`
  (keeping `ModelHandle`, `ModelReader`, `ModelSlotId`).

### 6. Zero-Match Verification

```bash
rdmd .agents/skills/search-code/scripts/search_code.d --expect-none \
  --word ModelTracker
```

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
