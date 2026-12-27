# Phase 03: Composite Controls Part 2 & `WidgetViewControllerBase` Cleanup

## Goal

Finish migrating the remaining six standard composite controls to `ModelStore`
watches and `ModelHandle!T`/`ModelReader!T`, then eliminate the unconditional
`WidgetViewControllerBase.update()`/`updateView()` broadcast scan across all
10 standard controls:

1. `Scrollbar` (`scrollbars.d`).
2. `ScrollableTextBox` (`scrollable_textbox.d`) & `TextDialogBuilder`
   (`dialog.d`).
3. `VirtList` (`virtlist.d`).
4. `FileDialog` (`internal/file_dialog_view.d`, `file_dialog_controller.d`).
5. `TextInput` (`text_input.d`).
6. `ResizeGrip` (`resize_grip.d`, wired to `WindowMetricsModel`).
7. Retire `WidgetViewControllerBase.update()` and `updateView()`
   (`yguilib/widgets/widget_view.d`).

## Files to Modify

- `yguilib/source/yguilib/controls/scrollbars.d`
- `yguilib/source/yguilib/controls/scrollable_textbox.d`
- `yguilib/source/yguilib/controls/dialog.d`
- `yguilib/source/yguilib/controls/virtlist.d`
- `yguilib/source/yguilib/controls/internal/file_dialog_view.d`
- `yguilib/source/yguilib/controls/file_dialog_controller.d`
- `yguilib/source/yguilib/controls/text_input.d`
- `yguilib/source/yguilib/controls/resize_grip.d`
- `yguilib/source/yguilib/widgets/widget_view.d`
- `yguilib/source/yguilib/internal/uisystem_test.d`

## Implementation Details

### 1. `Scrollbar` (`scrollbars.d`)

- On `ScrollbarBuilder`: add `.modelHandle(ModelHandle!ScrollbarModel h)`
  (keep `.modelTracker` until Phase 08). Resolve model with
  `resolveOrCreateForWidget(ui, root, () => new ScrollbarModel())`.
- In `ScrollbarEntry`:
  - Replace `ModelTracker!ScrollbarModel tracker` with
    `ModelHandle!ScrollbarModel handle`, `ModelReader!ScrollbarModel reader`,
    and `UiSystem ui` (allowed to be null only in isolated non-UiSystem tests).
  - Add `void syncFromModel()`:
    - Checks `if (!reader.changed()) return;`.
    - Tracks `wasDragging`, runs `ScrollbarWidgetView.syncEntryVisuals(this)`.
    - If `wasDragging && !isDragging` and `!dragEvent.isNull && ui !is null`,
      emits `DragState(false)` via `emitViewPayloadEvent(ui, ...)` directly!
- In `ScrollbarWidgetView`:
  - Subscribe `store.watchWidgetView(slot, root, &entry.syncFromModel)` when
    registering/binding an entry (when `ui !is null` and
    `ui.getModelStore() !is null`).
  - Keep `ScrollbarWidgetView.update()` working for direct test calls.
- In `ScrollbarWidgetViewController`:
  - Remove `override void updateView()` (drag-end events caused by model
    changes are now emitted by `entry.syncFromModel()`!).
  - In `handleEvent`: return `HandleResult.consumed()` instead of
    `consumedView()` (visuals are already synced and widgets marked dirty in
    the handler).

### 2. `ScrollableTextBox` & `TextDialogBuilder` (`dialog.d`)

- On `ScrollableTextBoxBuilder` and `TextDialogBuilder`:
  - Add `.modelHandle(ModelHandle!ScrollableTextBoxModel h)` (keeping
    `.modelTracker` until Phase 08).
  - In `ScrollableTextBoxBuilder.build()`: resolve `ScrollableTextBoxModel`
    with `resolveOrCreateForWidget` (`() => new ScrollableTextBoxModel()`),
    and register the internal `ScrollbarModel` via
    `ui.getModelStore().registerForWidget(root, sbModel)` so the child
    scrollbar's `watchWidgetView` fires automatically when metrics update!
- In `ScrollableTextBoxEntry`:
  - Store `ModelHandle!ScrollableTextBoxModel handle`,
    `ModelReader!ScrollableTextBoxModel reader`, and
    `ModelHandle!ScrollbarModel scrollbarHandle`.
  - Add `void syncFromModel()` calling
    `if (reader.changed()) syncModelToWidgets(this);`.
- In `ScrollableTextBoxWidgetView`:
  - Subscribe `store.watchWidgetView(slot, root, &entry.syncFromModel)` when
    registering a text box.
- In `ScrollableTextBoxWidgetViewController`:
  - Replace `HandleResult.consumedView()` / `consumedUpdate()` with
    `HandleResult.consumed()` (model commits and direct widget mutations drive
    Phase 2/3 automatically).

### 3. `VirtList` (`virtlist.d`)

- On `VirtListBuilder`:
  - Add `.modelHandle(ModelHandle!VirtListModel h)` (keep `.modelTracker`
    until Phase 08).
  - Resolve `VirtListModel` via `resolveOrCreateForWidget(ui, root, ...)`.
  - Register internal `mainScrollbar` and `crossScrollbar` `ScrollbarModel`s
    via `ui.getModelStore().registerForWidget(root, ...)`.
- In `VirtListEntry`:
  - Store `ModelHandle!VirtListModel handle`,
    `ModelReader!VirtListModel reader`,
    `ModelHandle!ScrollbarModel mainScrollbarHandle`, and
    `ModelHandle!ScrollbarModel crossScrollbarHandle`.
  - Add `void syncFromModel()` calling
    `if (reader.changed()) syncModelToViewport(this);`.
- In `VirtListWidgetView`:
  - Subscribe `store.watchWidgetView(slot, root, &entry.syncFromModel)` when
    registering a list.
- In `VirtListWidgetViewController`:
  - Replace `HandleResult.consumedUpdate()` / `consumedView()` with
    `HandleResult.consumed()`.

### 4. `FileDialog` (`internal/file_dialog_view.d`, `file_dialog_controller.d`)

- In `FileDialogEntry` (`internal/file_dialog_view.d`):
  - Register `model`, `folderModel`, `filterModel`, `hiddenModel`, and
    `listModel` in `store.registerForWidget(card, ...)` alongside the three
    `TextEditModel`s already registered there!
  - Replace `ModelTracker!FileDialogModel modelTracker` and
    `ModelTracker!NewFolderModel folderTracker` with
    `ModelReader!FileDialogModel modelReader` and
    `ModelReader!NewFolderModel folderReader`.
- In `FileDialogWidgetView.bindDialog(FileDialogEntry entry)`:
  - Subscribe:
    - `store.watchWidgetView(entry.model.getSlotId(), entry.card,
      &entry.syncDialogView)`
    - `store.watchWidgetView(entry.folderModel.getSlotId(), entry.card,
      &entry.syncFolderView)`
    where each checks `reader.changed()` and runs `syncDialog` /
    `syncFolderDialog`.
- In `FileDialogWidgetViewController` (`file_dialog_controller.d`):
  - Remove `requestUpdate();` from `show()`.
  - Replace `HandleResult.consumedUpdate()` with `HandleResult.consumed()`.

### 5. `TextInput` (`text_input.d`)

- On `TextInputBuilder`:
  - Add `.model(TextEditModel m)` and
    `.modelHandle(ModelHandle!TextEditModel h)` (keep `.tracker` until
    Phase 08).
  - In `build()`: call `requireForWidget(ui, w, ...)` so an unregistered
    `TextEditModel` is auto-registered as widget-owned BEFORE
    `TextEditSystem.watchWidget(w)` runs!
- In `TextInputWidgetViewController`:
  - Replace `HandleResult.consumedUpdate()` with `HandleResult.consumed()`.

### 6. `ResizeGrip` (`resize_grip.d`)

- In `ResizeGripWidgetViewController`:
  - Subscribe to `ui.getWindowMetrics().getSlotId()` via
    `store.watchController(ui.getWindowMetrics().getSlotId(), this)`.
  - In `override void onModelsChanged()`: call `pruneStaleState()` and
    `clampAllToParentBounds()` (reacts to both `windowResized` and UI scale
    changes!).
  - Keep `windowResized` handling in `handleEvent` only if isolated unit tests
    call `ctrl.handleEvent(windowResized)` directly without `EventLoop`;
    otherwise update that unit test to dispatch via `runQueuedEvents(ui)` or
    keep direct clamping in `handleEvent` as well (idempotent!).

### 7. Retire `WidgetViewControllerBase.update()` and `updateView()`

- In `yguilib/widgets/widget_view.d`:
  - Remove `override Effects update() { return Effects.withView(); }` and
    `override void updateView() { foreach (v; views) v.update(); }` from
    `WidgetViewControllerBase`!
  - Update doc comments on `WidgetViewController` and
    `WidgetViewControllerBase` to reflect `ModelStore`-driven view updates.
  - Update the unit test in `widget_view.d` (no longer asserts
    `ctrl.update() == Effects.withView()`).
  - Update `uisystem_test.d`: verify that a `Kind.update` event or hover no
    longer runs `updateView()` on standard composite controls, and verify that
    committing a control model wakes ONLY that control's view callback.

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
