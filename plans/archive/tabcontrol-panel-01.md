# Phase 01: Decouple `TabControl` Sync & Add `SwitcherModel` Binding

## Goal
Decouple `TabControl` from controller stack order and event consumption in
`yguilib/source/yguilib/controls/tabcontrol.d`, add a `TabControlSyncSystem`
for same-frame `TabsModel` sync, and add optional `SwitcherModel` selection
binding.

## Read First
- `codestyle.md`
- `yguilib/source/yguilib/controls/tabcontrol.d`
- `yguilib/source/yguilib/controls/internal/common.d` (`EventChoice`,
  `emitViewPayloadEvent`)
- `yguilib/source/yguilib/controls/scrollable_textbox.d` (for
  `registerScrollableTextBox` + `scrollableTextBoxKeySystem` pattern)
- `yguilib/source/yguilib/widgets/switcher_comp.d` (`SwitcherModel`)
- `yguilib/source/yguilib/widgets/internal/switcher_system.d`
  (`SwitcherSystem.switcherSystemPriority == -50`)

## Changes (`yguilib/source/yguilib/controls/tabcontrol.d`)

1. **Internal `buttonPress` -> public `switched` emission**:
   - In `TabControlBuilder`: replace `EventId fEventId` with `EventChoice fEvent`
     (resolving against `ev.switched.id` so `.event(nullEventId)` suppresses
     public emission while still switching tabs).
   - Keep `renameMap.set(ev.buttonPress, ev.buttonPress)` instead of renaming
     `ev.buttonPress` directly to `targetEvent`.
   - In `TabControlRegistration` and `TabControlEntry`: store `EventId event`
     (the public event id, may be `nullEventId`) and `EventId pressEvent` (the
     internal `buttonPress` id; `bindModel` fallback when `pressEvent.isNull`
     still matches if `ev.getView().widget` is a direct child of
     `tabsContainer` and `ev.getView().id` is in `renameIds`).
   - In `TabControlWidgetView.translateEventForViewWidget`: when `isTabPress`
     matches, resolve `tabIndex` from `tabsContainer`, call
     `super.translateEventForViewWidget(sourceEvent, viewWidget)` (keeping
     `ev.buttonPress` and setting `viewWidget`), and set
     `sourceEvent.getView().payload.set(TabIndex(tabIndex))`.
   - In `TabControlWidgetViewController.handleEvent`:
     - Handle `id == fEvents.buttonPress`: extract `tabIdx` from `TabIndex`,
       check `tabIdx < tabsCount` (or handle via `tcv.pressTab(viewWidget,
       tabIdx)` / `tcv.selectTab`), update `TabsModel.activeTab`, emit the
       public event via `emitViewPayloadEvent(getUiSystem(), targetEvent,
       viewWidget, TabIndex(tabIdx))` when `tabIdx` is valid and
       `!targetEvent.isNull`, and return `HandleResult.consumedUpdate()`.
     - Remove handling of the public `switched` / custom event from
       `TabControlWidgetViewController`.

2. **Same-frame `WidgetSystem` sync (`TabControlSyncSystem`)**:
   - Add `package(yguilib) final class TabControlSyncSystem : WidgetSystem`:
     - Priority `-60` (runs before `SwitcherSystem` at `-50` and `DataSystem`
       at `0`).
     - Phases: `SystemPhase.update | SystemPhase.preLayout`.
     - Holds `TabControlWidgetView` (assert non-null in constructor and
       `invariant`).
     - `update(ctx)`: calls `view.update()`.
     - `preLayout(ctx)`: if `view.update()` returns true, sets
       `ctx.unclippedDirty = true`.
   - In `registerTabControl(UiSystem ui)`: replace any existing
     `TabControlSyncSystem` and register a new one referencing the registered
     `TabControlWidgetView`.
   - Expose `WidgetSystem tabControlSyncSystem(UiSystem ui)` (assert `ui !is
     null`, returns `ui.findWidgetSystem!TabControlSyncSystem()`).

3. **Optional `SwitcherModel` selection binding**:
   - Add `Nullable!(ModelTracker!SwitcherModel) switcherTracker` to
     `TabControlRegistration` (with fluent
     `withSwitcherTracker(ref ModelTracker!SwitcherModel)`) and
     `TabControlEntry`.
   - Add `.switcherTracker(ref ModelTracker!SwitcherModel)` on
     `TabControlBuilder`.
   - In `TabControlWidgetView`: add `syncLinkedSwitcher(TabControlEntry entry)`
     that sets `sm.selectIndex(activeTab)` on `entry.switcherTracker` whenever
     `sm.selectNone || sm.activeName.length > 0 || sm.activeIndex != activeTab`.
     Call it on registration (`registerTabControl`), `selectTab`, and `update()`
     (when model changes).

4. **Unit tests in `tabcontrol.d`**:
   - Update existing unit tests for internal `buttonPress` -> public `switched`
     emission (verify `ButtonSystem` sends `buttonPress` with `TabIndex`,
     `ctrl.handleEvent` consumes it, updates `TabsModel`, and queues the public
     event on `ui`).
   - Add tests for:
     - App controller pushed *above* `TabControlWidgetViewController` consuming
       the public tab-switch event (`HandleResult.consumedUpdate()`) while
       `TabsModel` and button visuals still update.
     - External `TabsModel` edit synced in `TabControlSyncSystem.preLayout`
       (including linked `SwitcherModel` updated before `SwitcherSystem`).
     - `event(nullEventId)` suppressing public event emission while still
       updating `TabsModel` and linked `SwitcherModel`.

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
