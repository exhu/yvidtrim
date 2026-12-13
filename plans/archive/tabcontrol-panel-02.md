# Phase 02: `TabbedPanelStyle` & `TabbedPanelBuilder` (`yguilib`)

## Goal
Add `TabbedPanelStyle` to `yguilib.style` and implement `TabbedPanel` +
`TabbedPanelBuilder` in `yguilib/source/yguilib/controls/tabbed_panel.d` so
tabbed pages need no manual boilerplate for `TabsModel`, `SwitcherModel`,
wrapper container, framed content container, or selection sync.

## Read First
- `codestyle.md`
- `yguilib/source/yguilib/style.d` (around `TabControlStyle`)
- `yguilib/source/yguilib/controls/tabcontrol.d` (updated in Phase 01)
- `yguilib/source/yguilib/controls/internal/common.d` (`EventChoice`,
  `orDefault`)
- `yguilib/source/yguilib/controls/internal/composite_view.d`
- `yguilib/source/yguilib/widgets/internal/switcher_system.d` (`syncSwitcher`)
- `.agents/skills/gui-widget/SKILL.md` (`WidgetBuilder` rules & naming)

## Changes

### 1. `yguilib/source/yguilib/style.d`
Add `TabbedPanelStyle` right after `TabControlStyle`:
- `TabControlStyle tabs;`
- `float tabGap = 4.0f;`
- `float panelGap = 0.0f;`
- `ColorF contentBg = ColorF(0.08f, 0.10f, 0.14f, 1.0f);`
- `ColorF contentBorder = ColorF(0.30f, 0.35f, 0.45f, 1.0f);`
- `float contentRadius = 6.0f;`
- `float contentBorderWidth = 1.0f;`
- `Insets contentPadding = Insets.all(12.0f);`

### 2. `yguilib/source/yguilib/controls/tabbed_panel.d` (NEW)
Module `yguilib.controls.tabbed_panel`:
- `struct TabbedPanel`:
  - `Widget root` (outer flex wrapper)
  - `Widget tabControl` (`TabControl` root widget)
  - `Widget content` (`SwitcherComponent` container holding pages)
  - `ModelTracker!TabsModel tabsTracker`
  - `ModelTracker!SwitcherModel switcherTracker`
  - `bool selectTab(size_t index)`:
    - Updates `tabsTracker` (`activeTab = index`) if changed and `index <
      tabNames.length`.
    - Updates `switcherTracker` (`selectIndex(index)`) if changed.
    - Calls `syncSwitcher(content)` synchronously when `content !is null` so
      page visibility updates immediately (allowing immediate `focusWidget` on
      a child of the newly active page).
    - Returns true if `activeTab` or switcher state changed.
- `struct TabbedPanelBuilder`:
  - Fluent setters (no default parameter values, no overloaded methods):
    - `.name(string panelName)` (default `"tabbedPanel"`)
    - `.tabs(string[] tabNames)` (used when no explicit model/tracker is set)
    - `.activeTab(size_t index)` (initial active tab when using `.tabs(...)`)
    - `.model(TabsModel m)`
    - `.modelTracker(ref ModelTracker!TabsModel tracker)`
    - `.event(EventId id)` (uses `EventChoice`; default `TabControlEvents.switched`,
      `nullEventId` suppresses public event)
    - `.direction(FlexDirection dir)` (default `FlexDirection.row`: tabs on
      top, content below -> wrapper is `FlexDirection.column`; when
      `FlexDirection.column`: vertical tabs on left, content on right ->
      wrapper is `FlexDirection.row`)
    - `.style(in TabbedPanelStyle s)`
    - `.tabStyle(in TabControlStyle s)`
    - `.tabGap(float g)`
    - `.panelGap(float g)`
    - `.buttonSize(float width, float height)`
    - `.framed(bool enabled)` (default `true`; when `false`, omits background,
      border, and padding on `content`)
    - `mixin FluentBuilderSizing!TabbedPanelBuilder;`
  - `TabbedPanel build(UiSystem ui, Widget parent, RectF rect, UiRegistry registry)`:
    - `assert(ui !is null)`; `parent` and `registry` allowed to be null.
    - Outer wrapper `root` named `rootName`, flex direction opposite of tab
      direction (`column` for row tabs, `row` for column tabs),
      `gap(fStyle.panelGap)`, `AlignItems.stretch`, sizing resolved from
      `fSizeSpec` defaulting to `autoSize()`.
    - Initializes `TabsModel` tracker (from explicit model/tracker or
      `new TabsModel(fTabNames, fActiveTab)`) and `SwitcherModel` tracker
      initialized with `selectIndex(tabsModel.activeTab)`.
    - Builds `TabControlBuilder` (`rootName ~ "TabControl"`) with
      `.modelTracker(...)`, `.switcherTracker(...)`, `.direction(...)`,
      `.style(fStyle.tabs)`, `.gap(fStyle.tabGap)`, and configured event.
    - Builds `content` (`rootName ~ "Content"`) as child of `root` with
      `.switcher(swTracker)`, `.flexDirection(FlexDirection.column)`,
      `.alignItems(AlignItems.stretch)`, `.autoSize()`, and when `fFramed`:
      `.roundBg(fStyle.contentBg)`, `.bgRadius(fStyle.contentRadius)`,
      `.border(fStyle.contentBorder)` + `.borderWidth(fStyle.contentBorderWidth)`
      (when `contentBorderWidth > 0`), and `.padding(fStyle.contentPadding)`.
    - Returns `TabbedPanel(root, tabControl, content, ...)`.

### 3. Unit tests in `tabbed_panel.d`
- Verify `verifyAllNamed(panel.root)`.
- Verify default framed vs `.framed(false)` styling on `panel.content`.
- Verify `direction(FlexDirection.row)` vs `direction(FlexDirection.column)`
  wrapper flex directions.
- Verify clicking a tab button (via `ButtonSystem` ->
  `TabControlWidgetViewController` -> `TabControlSyncSystem` + `SwitcherSystem`)
  updates `TabsModel`, `SwitcherModel`, page visibility, and emits the public
  event.
- Verify `panel.selectTab(index)` updates both models and toggles page
  visibility synchronously.

## Verification
```bash
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
