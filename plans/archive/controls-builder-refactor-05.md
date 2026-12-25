# Phase 5: Refactor `TabControlBuilder` & `TabbedPanelBuilder`, Delete Mixin & Legacy Helpers

## Goal

Refactor `TabControlBuilder` (`yguilib/source/yguilib/controls/tabcontrol.d`)
and `TabbedPanelBuilder` (`yguilib/source/yguilib/controls/tabbed_panel.d`) to
compose `ControlBase` + `SizeOptions` and `ModelBinding!M`, unify
`.registry(UiRegistry)` + 3-arg `build(UiSystem, Widget, RectF)`, migrate all
call sites, and delete the now-unused `mixin template FluentBuilderSizing`,
`BuilderSizeSpec`, and superseded `assignBuilder*`/`ensureDefaultModelTracker`
free functions.

## Prerequisites

Phases 1–4 are complete (no other builders still use `FluentBuilderSizing`,
`BuilderSizeSpec`, or `assignBuilder*`/`ensureDefaultModelTracker`).

## Constraints

- Follow `codestyle.md` (80-col lines, 2-space indent, no overloaded methods,
  no default parameters, <= 5 parameters per function).
- Do not use D mixin templates.

## Changes

### 1. `yguilib/source/yguilib/controls/tabcontrol.d`

1. Refactor `TabControlBuilder`:
   - Remove `mixin FluentBuilderSizing!TabControlBuilder;`, `string widgetName`,
     `Nullable!(ModelTracker!TabsModel) tabsTracker`,
     `Nullable!(ModelTracker!SwitcherModel) fSwitcherTracker`, and private
     `ArrowButtonSpec` / `buildArrowButton` / `registerBuiltTabControl`.
   - Compose:
     - `ControlBase fBase = ControlBase.withDefaultName("tabControl");`
     - `ModelBinding!TabsModel fTabs;`
     - `ModelBinding!SwitcherModel fSwitcher;`
     - `UiRegistry fRegistry;`
   - Public fluent setters:
     - `name(string)` -> `fBase.setName`
     - `sizing(in SizeOptions)` -> `fBase.setSizing`
     - `model(TabsModel)` -> `fTabs.setModel`
     - `modelTracker(ref ModelTracker!TabsModel)` -> `fTabs.setTracker`
     - `switcherTracker(ref ModelTracker!SwitcherModel)` ->
       `fSwitcher.setTracker`
     - `registry(UiRegistry reg)` -> `fRegistry = reg`
     - Keep `event`, `ctrlTabSwitch`, `keyScope`, `direction`, `gap`,
       `justify`, `alignItems`, `buttonSize`, `style`.
   - Change `build` signature to 3 arguments:
     `Widget build(UiSystem ui, Widget parent, RectF rect)`
   - Inside `build`:
     - Resolve tabs tracker: `auto tr = fTabs.resolveOrCreate(() =>
       new TabsModel(null, 0));`
     - Build `renameMap` via `identityEventMap([ev.buttonPress, ev.scrollLeft,
       ev.scrollRight, ev.scrollChanged, ev.nextTab, ev.prevTab])`.
     - Resolve `Size` via `fBase.sizing.resolve(defaultW, defaultH)` (using
       `SizeOptions.fixedOrAuto`) and start root via
       `fBase.startRoot(ui, parent, rect, rootSize)`.
     - Use `buildArrowButton(ui, root, ArrowButtonSpec(...))` from
       `yguilib.controls.button` for `leftBtn` and `rightBtn` (with
       `enabled = false`, `visible = false`, `style = bs.pressStyleWith(
       bs.inactive)` with `.disabled = btnStyle.disabled`).
     - Register with `findBuilderView!TabControlWidgetView(ui, fRegistry,
       tabControlWidgetViewName)`.
2. Update unit tests in `tabcontrol.d` to 3-arg `.build(...)` (with
   `.registry(...)` where a custom registry is tested) and
   `.sizing(SizeOptions...)`.

### 2. `yguilib/source/yguilib/controls/tabbed_panel.d`

1. Refactor `TabbedPanelBuilder`:
   - Remove `mixin FluentBuilderSizing!TabbedPanelBuilder;`, `string fName`,
     `Nullable!(ModelTracker!TabsModel) fTabsTracker`.
   - Compose:
     - `ControlBase fBase = ControlBase.withDefaultName("tabbedPanel");`
     - `ModelBinding!TabsModel fTabs;`
     - `UiRegistry fRegistry;`
   - Public fluent setters:
     - `name(string)` -> `fBase.setName`
     - `sizing(in SizeOptions)` -> `fBase.setSizing`
     - `model(TabsModel)` -> `fTabs.setModel`
     - `modelTracker(ref ModelTracker!TabsModel)` -> `fTabs.setTracker`
     - `registry(UiRegistry reg)` -> `fRegistry = reg`
     - Keep `tabs`, `activeTab`, `event`, `ctrlTabSwitch`, `direction`,
       `style`, `tabStyle`, `tabGap`, `panelGap`, `buttonSize`, `framed`,
       `sizeToLargestPage`.
   - Change `build` signature to 3 arguments:
     `TabbedPanel build(UiSystem ui, Widget parent, RectF rect)`
   - Inside `build`:
     - Resolve tracker: `auto tr = fTabs.resolveOrCreate(() =>
       new TabsModel(fTabNames, fActiveTab));`
     - Resolve `Size` via `fBase.sizing.resolveAuto()` and start root via
       `fBase.startRoot(ui, parent, rect, rootSize)`.
     - Forward `fRegistry` to `tcBuilder.registry(fRegistry)` and call 3-arg
       `tcBuilder.build(ui, root, RectF(0, 0, 0, 0))`.
   - In `buildContent`: replace manual `roundBg`/`bgRadius`/`border`/
     `borderWidth` block with `applyFace(cb, FaceSpec(fStyle.contentBg,
     fStyle.contentBorder, fStyle.contentBorderWidth, fStyle.contentRadius))`
     plus `.padding(fStyle.contentPadding)`.
2. Update unit tests in `tabbed_panel.d` to 3-arg `.build(...)` and
   `.sizing(SizeOptions...)`.

### 3. Migrate All `TabControlBuilder` & `TabbedPanelBuilder` Call Sites

Update sizing calls to `.sizing(SizeOptions...)` and 4-arg `.build(..., reg)`
to `.registry(reg).build(ui, parent, rect)` (omitting `.registry(...)` when
`reg` was `null` or `ui`) across all callers:

- `source/guidemo/pages/tabcontrol_page.d`
- `source/guidemo/view.d`
- `source/yvidtrim/uitree/overlays.d`
- `yguilib/source/yguilib/internal/uisystem_impl.d`

### 4. Delete Superseded Mixin & Legacy Helpers

1. **`yguilib/source/yguilib/widgets/layout_comp.d`**:
   - Delete `struct BuilderSizeSpec`, `mixin template FluentBuilderSizing`, and
     the `BuilderSizeSpec` unit-test block at the end of `layout_comp.d`
     (fully covered by `SizeOptions` tests in `controls/options.d`).
   - Clean up any now-unused imports in `layout_comp.d`.
2. **`yguilib/source/yguilib/controls/internal/composite_view.d`**:
   - Delete `assignBuilderModel`, `assignBuilderTracker`, and
     `ensureDefaultModelTracker` (replaced by `ModelBinding!M`).
   - Remove the old test assertions for those 3 deleted functions (retaining
     the `ModelBinding!M`, `findBuilderView!V`, and `resolveBuilderRegistry`
     unit tests).

## Verification

```bash
rdmd .agents/skills/search-code/scripts/search_code.d --zero "FluentBuilderSizing|BuilderSizeSpec" yguilib/source/ source/
rdmd .agents/skills/search-code/scripts/search_code.d --zero "mixin " yguilib/source/yguilib/controls/
rdmd .agents/skills/search-code/scripts/search_code.d --zero "assignBuilderModel|assignBuilderTracker|ensureDefaultModelTracker" yguilib/source/
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
```

## Done Criteria

- Zero occurrences of `FluentBuilderSizing` or `BuilderSizeSpec` remain in
  `yguilib/source/` or `source/`.
- Zero `mixin ` statements exist in `yguilib/source/yguilib/controls/`.
- All 9 sized control builders compose `ControlBase` + `SizeOptions` and
  share `build(UiSystem, Widget, RectF)`.
- All checks, C tests, D tests, and widget audits pass.
