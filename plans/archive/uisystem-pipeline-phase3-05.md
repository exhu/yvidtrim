# Phase 05: `guidemo` Pages 1-9 Migration (`ModelHandle` / `ModelReader`)

## Goal

Migrate the first 9 `guidemo` pages (views, controllers, and helper structs)
to `ModelHandle!T` (writers), `ModelReader!T` (read-only views), and
`ModelStore` subscriptions, eliminating their `override Effects update()`,
`override void updateView()`, and `requestUpdate()` ping-pong calls.

## Pages Covered (Pages 1-9)

1. `layout_painter_page.d` & `layout_painter_controller.d`
2. `textlabel_page.d` & `textlabel_controller.d`
3. `button_page.d` & `button_controller.d`
4. `button_system_page.d` & `button_system_controller.d`
5. `tabcontrol_page.d` & `tabcontrol_controller.d`
6. `scrollbars_page.d` & `scrollbars_controller.d`
7. `virtlist_page.d`, `virtlist_controller.d`, `virtlist_items.d`,
   `virtlist_providers.d`
8. `knob_page.d` & `knob_controller.d`
9. `simple_button_page.d` & `simple_button_controller.d`

Plus shared wiring in:
- `source/guidemo/common.d`
- `source/guidemo/demo_ui.d`

## Implementation Details

### 1. Shared Helpers in `source/guidemo/common.d` & `source/guidemo/demo_ui.d`

- In `source/guidemo/common.d`:
  - Add `PageModelParams(P, H)` (keep existing `PageControllerParams` until
    Phase 06 finishes pages 10-18):
    - Fields: `UiSystem ui`, `P page`, `Nullable!(ModelHandle!DemoModel) fDemo`,
      `Nullable!H fModels` (or direct struct `H` if default-init/copyable;
      `ModelHandle!T` has `@disable this()`, so wrap in `Nullable!H` just like
      before, with `.withUi(...)`, `.withDemo(ModelHandle!DemoModel)`,
      `.withModels(H)`, `.withPage(P)`).
  - Add `bool syncPageStatusHandle(ref ModelHandle!DemoModel demo,
    DemoPage page, string statusDetails)`:
    - Same logic as `syncPageStatus`: checks `isPageActive(demo.get(), page)`,
      skips commit if `statusText` is unchanged, otherwise calls
      `demo.mutate((m) { m.statusText = statusText; })` and returns `true`.
    - Because `DemoModel` is registered in `ModelStore`, committing it
      automatically wakes `DemoView.update()` in the **same** frame — NO
      `requestUpdate()` needed!
- In `source/guidemo/demo_ui.d`:
  - Add `registerModelPage!(P, C, H)(UiSystem ui, ModelHandle!DemoModel demo,
    Widget rootWidget, H models)` and
    `registerSimpleModelPage!(P, C, M)(UiSystem ui, ModelHandle!DemoModel demo,
    Widget rootWidget)` (creates `M` via `ui.getModelStore().createShared!M()`).
  - Switch Pages 1-9 in `registerDemoPages(...)` to use the new helpers with
    `demoHandle`.

### 2. Per-Page Migration Pattern (Simple Pages: 1, 2, 3, 4, 8, 9)

For each simple page (`LayoutPainter`, `TextLabel`, `Button`, `ButtonSystem`,
`Knob`, `SimpleButton`):

- **View (`*_page.d`)**:
  - Replace `ModelTracker!M` with `ModelReader!M` (compile-time read-only!).
  - Constructor takes `(UiSystem ui, Widget parent, ModelReader!M reader)`.
  - At end of constructor, if `!reader.getSlotId().isNull`:
    `ui.getModelStore().watchWidgetView(reader.getSlotId(), root, &update)`.
  - `update()` checks `if (!reader.changed()) return;` and updates widgets.
  - `formatStatus()` reads `reader.get()`.
- **Controller (`*_controller.d`)**:
  - Holds `ModelHandle!DemoModel fDemo`, `ModelHandle!M fModel`, and `P fPage`.
  - In ctor:
    - `store.watchController(fDemo.getSlotId(), this)` (when slot non-null).
    - `store.watchController(fModel.getSlotId(), this)` (when slot non-null).
    - Call initial `syncPageStatusHandle(fDemo, DemoPage.xxx,
      fPage.formatStatus())`.
  - Remove `override Effects update()`, `override void updateView()`, and all
    `requestUpdate()` calls!
  - Implement `override void onModelsChanged()`:
    - Call `syncPageStatusHandle(fDemo, DemoPage.xxx, fPage.formatStatus());`
      (and any page-specific derived model logic, e.g., stopping timers when
      page becomes inactive).
  - In `handleEvent`: mutate via `fModel.edit()`/`commit()` or
    `fModel.mutate(...)` and return `HandleResult.consumed()` (not
    `consumedUpdate()`).
  - In `onTimer` / `onFrame` (e.g., `LayoutPainterPageController`): mutate
    `fModel` via `ModelHandle` and return `Effects()` (not `Effects.withView()`
    or `Effects.withUpdate()`).
- **Unit tests**:
  - Register standalone test models in `ui.getModelStore().createShared!M()`
    (or `registerShared`), drive via `runQueuedEvents(ui)` where loop behavior
    is tested, and assert view updates happen without manual `update()` /
    `updateView()`.

### 3. Multi-Model Pages (Pages 5, 6, 7)

- **`TabControlPage` (`tabcontrol_page.d`, `tabcontrol_controller.d`)**:
  - Replace `TabControlPageTrackers` with `TabControlPageModels` storing
    `ModelHandle!TabControlPageModel page` and `ModelHandle!TabsModel` handles
    for the demo tab controls (created via `store.registerShared(...)` in
    `TabControlPageModels.make(ModelStore store)`).
  - `TabControlPage` takes `TabControlPageModels` (or a readers+handles view
    struct: `ModelReader!TabControlPageModel` for read-only page state +
    `ModelHandle!TabsModel` passed to `TabControlBuilder.modelHandle(...)`).
  - Subscribe `watchWidgetView` on `pageModel` (and any `TabsModel` whose state
    is reflected in page labels).
  - Controller watches `DemoModel`, `TabControlPageModel`, and `TabsModel`s in
    `ModelStore`; moves `update()` logic to `onModelsChanged()`.
- **`ScrollbarsPage` (`scrollbars_page.d`, `scrollbars_controller.d`)**:
  - Replace `ScrollbarsPageTrackers` with `ScrollbarsPageModels.make(store)`
    holding `ModelHandle!ScrollbarsPageModel` + `ModelHandle!ScrollbarModel`s.
  - Pass `.modelHandle(...)` to `ScrollbarBuilder`.
  - Subscribe `watchWidgetView` on page + scrollbar models for status labels;
    controller watches them in `onModelsChanged()`.
- **`VirtListPage` (`virtlist_page.d`, `virtlist_controller.d`,
  `virtlist_items.d`, `virtlist_providers.d`)**:
  - Replace `VirtListPageTrackers` with `VirtListPageModels.make(store)`
    holding `ModelHandle!VirtListPageModel` + `ModelHandle!VirtListModel`s
    (and `ScrollableTextBoxModel` if any).
  - Pass `.modelHandle(...)` to `VirtListBuilder` / `ScrollableTextBoxBuilder`.
  - Check `virtlist_items.d` and `virtlist_providers.d` for any `ModelTracker`
    fields/parameters and migrate them to `ModelReader` / `ModelHandle`.
  - Controller watches models in `ModelStore`, moves `update()` logic to
    `onModelsChanged()`, drops `update()`, `updateView()`, `requestUpdate()`,
    and `Effects.withUpdate()` / `Effects.withView()`.

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
