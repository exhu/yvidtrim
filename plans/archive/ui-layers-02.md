# Phase 02: Popup menus on the shared popup-menu layer

Overview: `plans/ui-layers.md`. Depends on phase 01
(`yguilib.controls.ui_layers`, `UiSystem.popupMenuLayer()`). Read `AGENTS.md`,
`codestyle.md`, and use the `gui-widget` skill.

## Goal
All popup menus share one `popupMenuLayer` widget per window. At most one menu
is open at a time.

## Current state
`yguilib/source/yguilib/controls/popup_menu.d`: `PopupMenuBuilder.build(ui,
parent)` creates its own hidden full-window layer (anchored, `onMouseDown(
popupMenuOutsideEvent)`), a panel child, and attaches
`PopupMenuLayerComponent(panel)` (`widget/popup_menu_comp.d`) to the layer.
`PopupMenuSystem` (`widget/internal/popup_menu_system.d`) finds layers with
the marker in `ctx.unclippedWidgets` and places the panel. `PopupMenu.open`
sizes the layer (`ensureLayerSize`), shows it, switches `renameEvents`, and
pushes `PopupMenuController`; `close` hides, pops, sends action/closed events.

## Tasks
1. `PopupMenuBuilder.build(ui)` parents the panel under
   `ui.popupMenuLayer()` (assert non-null). Keep `build(ui, parent)` only if
   `parent.role == WidgetUiRole.popupMenuLayer` (assert). Remove the per-menu
   layer and `ensureLayerSize` if no longer needed.
2. Rework the marker so `PopupMenuSystem` positions the active panel (e.g.
   marker on the panel, or the shared layer's component tracks the active
   panel). Panels of closed menus are hidden.
3. `open()` closes any other open menu on the same layer first (sending its
   closed event), shows the layer and its panel, pushes the controller.
   `close()` hides the panel, then the layer. An outside click on the shared
   layer goes to the active menu. Keep existing rename-map and controller
   push/pop semantics and event payloads (`viewWidget` may now be the panel or
   layer: keep it consistent and update docs).
4. Update `TextInputMenuLayerBuilder` (`controls/text_input.d`), guidemo setup
   (`source/guidemo/guidemoapp.d` near 167-184: create dialog layer, popup
   menu layer, then tooltip layer as last root children), and
   `source/guidemo/pages/popupmenu_page.d` / `popupmenu_controller.d`.
5. Update tests (`TestFrame`, `MenuHarness`/`HarnessUi` in popup_menu.d,
   text_input tests, guidemo tests) to create a shared layer. Add a test that
   opening menu B closes menu A, and one for outside-click close.

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
