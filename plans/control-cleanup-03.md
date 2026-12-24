# Phase 3. Tabs: sync in the controller, `ViewArguments`

File: `yguilib/source/yguilib/controls/tabcontrol.d`. The model to copy is
`controls/checkbox_view.d` with `controls/checkbox.d`.

## A. Sync without the system

`TabControlSyncSystem` calls `TabControlWidgetView.update()` in `update` and
`preLayout`, before `SwitcherSystem` (-50), so that a changed `TabsModel` and
the linked `SwitcherModel` show in the same frame. The controller already does
the same: `WidgetViewControllerBase.update()` returns `Effects.withView()`, and
its `updateView()` calls `view.update()`.

Order in one loop step (`UiSystemImpl.runPhase2Updates`, `runPhase3Render`):

1. `Controller.update()` of all, then the `update` phase of the systems
2. timers
3. `updateView()` of the controllers that asked for it
4. `preLayout`: `SwitcherSystem`, `DataSystem`, then layout and render

So a model changed in 1 is synced in 3, before the switcher reads it in 4.

Not covered, and to be checked **before** removing anything:
- A model changed without an update request, for example by a controller that
  returns only `Effects.view`, or in a timer without `Effects.update`.
- A model changed inside `updateView()` of a controller that runs after the tab
  controller.

List every place that commits a `TabsModel` in `source/` and `yguilib/`. If one
is not covered, fix that place (`requestUpdate`); if that is not reasonable,
stop and tell the user, and keep the system.

First write the test that must stay green: through the loop steps, commit a
`TabsModel`, run one step, and compare the visible page of the switcher. Then
remove `update` and `preLayout` from `TabControlSyncSystem`. Ctrl+Tab stays
until phase 4; rename the system to `TabControlKeySystem`.

## B. `ViewArguments`

- Declare the model parameter `tabs` (`TabsModel`), and `switcher`
  (`SwitcherModel`) only when one is given, because `checkViewArguments`
  requires every declared model to be passed.
- Declare the tab-switch event (payload `TabIndex`) in `declaredEvents`; the
  user's event goes into `ViewArguments.events`, the null id suppresses it.
- The controller sends the declared event with `passViewEvent`, like
  `CheckboxWidgetViewController`. Today `emitViewPayloadEvent` sends it straight
  to the controllers. Now ancestors with a `ViewComponent` see it first: check
  `TabbedPanel` and the options dialog of yvidtrim for renames that match.
- `TabControlEntry` loses `event`; it keeps widgets, trackers and scroll state.
- `bindModel`, `bindModelWithModel` and `registerTabControlWithModel` are called
  only from tests of this file. Remove them and rewrite these tests with the
  builder.
- The public API of `TabControlBuilder` and `TabbedPanelBuilder` stays the same.

## Tests

- The test "External TabsModel edits sync in TabControlSyncSystem.preLayout"
  becomes the loop test of part A.
- Tests that call `tabControlSyncSystem(ui).preLayout`: `tabbed_panel.d`.
- Null event, unmapped event, two tab controls with different events.
- By hand: guidemo tabs page and header tabs (also changed by number keys);
  the options dialog of yvidtrim.
