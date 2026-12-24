# Phase 4: Refactor `ScrollbarBuilder`, `ScrollableTextBoxBuilder`, and `VirtListBuilder`

## Goal

Refactor `ScrollbarBuilder` (`yguilib/source/yguilib/controls/scrollbars.d`),
`ScrollableTextBoxBuilder` (`yguilib/source/yguilib/controls/scrollable_textbox.d`),
and `VirtListBuilder` (`yguilib/source/yguilib/controls/virtlist.d`) to:

- Compose `ControlBase` + `SizeOptions` and `ModelBinding!M`, removing
  `mixin FluentBuilderSizing`.
- Unify `UiRegistry` as a `.registry(UiRegistry)` builder setter so all three
  share `build(UiSystem ui, Widget parent, RectF rect)`.
- Reuse `buildArrowButton`, `buildAttachedScrollbar`, `applyFace`,
  `identityEventMap`, `assertEventRegistered` / `resolveOptionalEvent`, and
  `findBuilderView`.
- Migrate all call sites across `yguilib/`, `source/guidemo/`, and
  `source/yvidtrim/`.

## Prerequisites

Phases 1–3 are complete (`SizeOptions`, `ControlBase`, `ModelBinding!M`,
`identityEventMap`, `assertEventRegistered`, `resolveOptionalEvent`,
`findBuilderView`, `ArrowButtonSpec` / `buildArrowButton`).

## Constraints

- Follow `codestyle.md` (80-col lines, 2-space indent, no overloaded methods,
  no default parameters, <= 5 parameters per function).
- Do not use D mixin templates.

## Changes

### 1. `yguilib/source/yguilib/controls/scrollbars.d`

1. Refactor `ScrollbarBuilder`:
   - Remove `mixin FluentBuilderSizing!ScrollbarBuilder;`, `string widgetName`,
     `Nullable!(ModelTracker!ScrollbarModel) sbTracker`, and private
     `ArrowBtnSpec` / `buildArrowBtn` / `registerBuiltScrollbar`.
   - Compose:
     - `ControlBase fBase = ControlBase.withDefaultName("scrollbar");`
     - `ModelBinding!ScrollbarModel fModel;`
     - `UiRegistry fRegistry;`
   - Public fluent setters:
     - `name(string)` -> `fBase.setName`
     - `sizing(in SizeOptions)` -> `fBase.setSizing`
     - `model(ScrollbarModel)` -> `fModel.setModel`
     - `modelTracker(ref ModelTracker!ScrollbarModel)` -> `fModel.setTracker`
     - `registry(UiRegistry reg)` -> `fRegistry = reg` (null falls back to `ui`)
     - Keep `event`, `dragEvent`, `direction`, `style`, `thickness`.
   - Change `build` signature to 3 arguments:
     `Widget build(UiSystem ui, Widget parent, RectF rect)`
   - Inside `build`:
     - Resolve tracker: `auto tr = fModel.resolveOrCreate(() => new ScrollbarModel());`
     - Build `renameMap` via `identityEventMap([ev.dec, ev.inc, ev.trackDown,
       ev.trackDrag, ev.trackUp, ev.trackChanged, ev.thumbDown, ev.thumbDrag,
       ev.thumbUp])`.
     - Resolve `Size` via `fBase.sizing.resolve(...)` (using
       `SizeOptions.fixedOrAuto`) and start root via
       `fBase.startRoot(ui, parent, rect, rootSize)`.
     - Use `buildArrowButton(ui, root, ArrowButtonSpec(...))` from
       `yguilib.controls.button` for `decBtn` and `incBtn`.
     - Use `applyFace` in `buildTrack` and `buildThumb`.
     - Validate `fEventId` and `fDragEventId` via `assertEventRegistered`.
     - Register with `findBuilderView!ScrollbarWidgetView(ui, fRegistry,
       scrollbarWidgetViewName)`.
2. Add `package(yguilib)` helper for embedded scrollbars (reused by
   `ScrollableTextBoxBuilder` and `VirtListBuilder`):
   ```d
   package(yguilib):

   /// Parameters for building a flex-attached scrollbar inside a composite.
   struct AttachedScrollbarSpec {
     string name;
     FlexDirection direction = FlexDirection.column;
     float thickness = 0.0f;
     float mainLength = 0.0f;
     EventId event;
     ScrollbarStyle style;
     /// Optional registry override; null falls back to `ui`.
     UiRegistry registry;
   }

   /// Builds a scrollbar sized to fill its main axis (`fraction(1.0f)`,
   /// `min = 1.0f`) and fixed to `spec.thickness` on its cross axis.
   Widget buildAttachedScrollbar(
     UiSystem ui,
     Widget parent,
     ref ModelTracker!ScrollbarModel tracker,
     in AttachedScrollbarSpec spec
   ) { ... }
   ```
   Include a unit test in `scrollbars.d` covering `buildAttachedScrollbar`
   (both row and column directions) and `.registry(...)` + `.sizing(...)`.
3. Update all `ScrollbarBuilder` unit tests in `scrollbars.d` to 3-arg
   `.build(ui, parent, rect)` (using `.registry(...)` where a custom registry
   is tested) and `.sizing(SizeOptions...)`.

### 2. `yguilib/source/yguilib/controls/scrollable_textbox.d`

1. Refactor `ScrollableTextBoxBuilder`:
   - Remove `mixin FluentBuilderSizing!ScrollableTextBoxBuilder;`,
     `string widgetName`, `Nullable!(ModelTracker!ScrollableTextBoxModel)
     boxTracker`, and private `buildScrollbar`.
   - Compose:
     - `ControlBase fBase = ControlBase.withDefaultName("scrollableTextBox");`
     - `ModelBinding!ScrollableTextBoxModel fModel;`
     - `UiRegistry fRegistry;`
   - Public fluent setters:
     - `name(string)` -> `fBase.setName`
     - `sizing(in SizeOptions)` -> `fBase.setSizing`
     - `model(ScrollableTextBoxModel)` -> `fModel.setModel`
     - `modelTracker(ref ModelTracker!ScrollableTextBoxModel)` ->
       `fModel.setTracker`
     - `registry(UiRegistry reg)` -> `fRegistry = reg`
     - Keep `text`, `event`, `style`, `keyboardScroll`.
   - Change `build` signature to 3 arguments:
     `Widget build(UiSystem ui, Widget parent, RectF rect)`
   - Inside `build`:
     - Resolve tracker: `auto tr = fModel.resolveOrCreate(() =>
       ScrollableTextBoxModel.withText(fInitialText));`
     - Build `renameMap` via `identityEventMap([...])`.
     - Resolve `Size` via `fBase.sizing.resolveFromRect(rect)` and start root
       via `fBase.startRoot(ui, parent, rect, rootSize)`.
     - Build the vertical scrollbar via `buildAttachedScrollbar(ui, root,
       sbTracker, AttachedScrollbarSpec(...))`.
     - Register with `findBuilderView!ScrollableTextBoxWidgetView(ui,
       fRegistry, scrollableTextBoxWidgetViewName)`.
2. Update unit tests in `scrollable_textbox.d` to 3-arg `.build(...)` and
   `.sizing(SizeOptions...)`.

### 3. `yguilib/source/yguilib/controls/virtlist.d`

1. Refactor `VirtListBuilder`:
   - Remove `mixin FluentBuilderSizing!VirtListBuilder;`, `string widgetName`,
     `Nullable!(ModelTracker!VirtListModel) listTracker`, private
     `ScrollbarSpec` / `buildScrollbar` / `registerBuiltVirtList`.
   - Compose:
     - `ControlBase fBase = ControlBase.withDefaultName("virtList");`
     - `ModelBinding!VirtListModel fModel;`
     - `UiRegistry fRegistry;`
   - Public fluent setters:
     - `name(string)` -> `fBase.setName`
     - `sizing(in SizeOptions)` -> `fBase.setSizing`
     - `model(VirtListModel)` -> `fModel.setModel`
     - `modelTracker(ref ModelTracker!VirtListModel)` -> `fModel.setTracker`
     - `registry(UiRegistry reg)` -> `fRegistry = reg`
     - Keep `provider`, `event`, `direction`, `gap`, `defaultItemSize`,
       `stretchCrossAxis`, `style`.
   - Change `build` signature to 3 arguments:
     `Widget build(UiSystem ui, Widget parent, RectF rect)`
   - Inside `build`:
     - Resolve tracker: `auto tr = fModel.resolveOrCreate(() => new VirtListModel());`
     - Resolve event via `resolveOptionalEvent(ui.getEvents(), fEventId,
       ev.changed.id, "virtlist event id is not registered in this registry")`.
     - Build `renameMap` via `identityEventMap([ev.metricsChanged,
       ev.mainScroll, ev.crossScroll])`.
     - Resolve `Size` via `fBase.sizing.resolveFromRect(rect)` and start root
       via `fBase.startRoot(ui, parent, rect, rootSize)`.
     - Build right and bottom scrollbars via `buildAttachedScrollbar`.
     - Use `applyFace` in `buildViewport` and `buildCornerBox`.
     - Register with `findBuilderView!VirtListWidgetView(ui, fRegistry,
       virtListWidgetViewName)`.
2. Update unit tests in `virtlist.d` to 3-arg `.build(...)` and
   `.sizing(SizeOptions...)`.

### 4. Migrate All Call Sites

Update sizing calls to `.sizing(SizeOptions...)` and 4-arg
`.build(ui, parent, rect, reg)` calls to `.registry(reg).build(ui, parent, rect)`
(omitting `.registry(...)` when `reg` was `null` or `ui`) across all callers:

- `yguilib/source/yguilib/controls/dialog.d` (`TextDialogBuilder` ->
  `textBoxBuilder`)
- `yguilib/source/yguilib/internal/uisystem_impl.d`
- `source/guidemo/pages/scrollbars_page.d`
- `source/guidemo/pages/video_page.d`
- `source/guidemo/pages/virtlist_page.d`
- `source/yvidtrim/uitree/mainview.d`
- `source/yvidtrim/uitree/overlays.d`
- `source/yvidtrim/uitree/timeline.d`

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
```

## Done Criteria

- `scrollbars.d`, `scrollable_textbox.d`, and `virtlist.d` no longer use
  `FluentBuilderSizing`.
- All three builders take `.registry(UiRegistry)` and 3-arg
  `build(UiSystem, Widget, RectF)`.
- `buildAttachedScrollbar` is shared by `ScrollableTextBoxBuilder` and
  `VirtListBuilder`.
- All checks, C tests, D tests, and widget audits pass.
