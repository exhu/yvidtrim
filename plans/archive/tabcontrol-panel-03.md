# Phase 03: Migrate `yvidtrim` & `guidemo`, Update Docs & `TODO.md`

## Goal
Migrate `yvidtrim`'s Options dialog and `guidemo`'s `TabControlPage` Section 1
to `TabbedPanelBuilder`, consume tab-switch events in all app controllers,
update `ARCHITECTURE.md`, and remove the two completed items from `TODO.md`.

## Read First
- `codestyle.md`
- `yguilib/source/yguilib/controls/tabbed_panel.d`
- `source/yvidtrim/uitree/overlays.d` (lines 290-355, 650-745)
- `source/yvidtrim/view.d` (lines 315-370, 1265-1427)
- `source/yvidtrim/controller.d` (lines 320-340, 2940-2956)
- `source/guidemo/pages/tabcontrol_page.d`
- `source/guidemo/pages/tabcontrol_controller.d`
- `source/guidemo/controller.d`
- `ARCHITECTURE.md`
- `TODO.md`

## Changes

### 1. `yvidtrim` Migration
- `source/yvidtrim/uitree/overlays.d`:
  - Replace manual `optionsTabsGroup`, `TabsModel`, `TabControlBuilder`,
    `SwitcherModel`, and framed `optionsPageSwitcher` boilerplate in
    `buildOptionsOverlay` with `TabbedPanelBuilder` (`.name("optionsTabs")`,
    `.tabs(["Basic", "Crop"])`, `.event(events.optionsTabSwitch)`,
    `.buttonSize(90.0f, 28.0f)`).
  - Store `Nullable!TabbedPanel fOptionsTabs` in `OverlayWidgets` with
    `ref TabbedPanel getOptionsTabs() return` (and keep `optionsTabControl` /
    `optionsPageSwitcher` pointing to `panel.tabControl` / `panel.content` so
    existing callers/tests stay clean; remove redundant separate
    `fOptionsTabsTracker` / `fOptionsSwitcherTracker` fields if superseded by
    `getOptionsTabs().tabsTracker` / `switcherTracker`).
- `source/yvidtrim/view.d`:
  - Simplify `syncOptionsTab(OptionsTab tab)` to close `optionsContainerCombo`
    when leaving `Basic` and call `fWidgets.overlays.getOptionsTabs().selectTab(idx)`.
  - Update `view.d` unit tests to use `getOptionsTabs().tabsTracker` /
    `switcherTracker` and verify that the live `App` layout test passes.
    (Note: in the live `App` test around line 1366, if it sends
    `optionsTabSwitch` directly without `MainController` pushed, verify what
    the test expects — e.g. send `TabControlEvents.buttonPress` on tab 1 or
    assert what's appropriate.)
- `source/yvidtrim/controller.d`:
  - Change `fEvents.optionsTabSwitch` handling from `HandleResult.update()` to
    `HandleResult.consumedUpdate()` and remove the obsolete comment about
    leaving it unconsumed.
  - Update any `controller.d` unit tests expecting `!hr.consume` on
    `optionsTabSwitch`.

### 2. `guidemo` Migration
- `source/guidemo/pages/tabcontrol_page.d`:
  - Migrate Section 1 (`buildSwitcherSection`) to `TabbedPanelBuilder`
    (`.name("subTabs")`, `.tabs(["Overview", "Telemetry", "Settings"])`,
    `.event(fEvents.pageTabSwitch)`, `.buttonSize(160.0f, 30.0f)`,
    `.tabGap(10.0f)`, `.panelGap(10.0f)`, `.framed(false)`).
  - Parent the 3 sub-panel boxes under `panel.content`, removing manual
    `subTabsTracker`, `subPanelTracker`, and `updateSubPanels(...)`.
  - Update the Settings panel explanatory text to accurately describe the
    decoupled internal `buttonPress` -> public event + `TabbedPanel` flow.
- `source/guidemo/pages/tabcontrol_controller.d`:
  - Return `HandleResult.consumedUpdate()` for `pageTabSwitch`,
    `dynamicTabSwitch`, and `verticalTabSwitch`.
  - Update the unit test assertions (`assert(hrSub.consume)` etc.).
- `source/guidemo/controller.d`:
  - Return `HandleResult.consumedUpdate()` for `headerTabSwitch` and update
    its unit test if it asserted `!consume`.

### 3. Docs & `TODO.md`
- `ARCHITECTURE.md`:
  - Mention `tabbed_panel.d` under `yguilib/source/yguilib/controls/`.
  - Keep total lines strictly under 250.
- `TODO.md`:
  - Remove the two completed `TabControl` items (lines 1-11).

## Verification
```bash
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
rdmd .agents/skills/check/scripts/check_line_length.d -f --max-lines 249 ARCHITECTURE.md
```
