# Phase 01: Layer roles, builders and UiSystem accessors (yguilib)

Overview: `plans/ui-layers.md`. Read `AGENTS.md` and `codestyle.md` first.

## Goal
Per-window shared layers for modal dialogs and popup menus, identified by
`WidgetUiRole` (`yguilib/source/yguilib/widget/package.d`, enum near line 267,
`Widget.role` field near line 514; currently unused).

## Tasks
1. New module `yguilib/source/yguilib/controls/ui_layers.d`:
   - `DialogLayerBuilder` and `PopupMenuLayerBuilder` (fluent: `name`,
     backdrop colour (dialog default semitransparent dim, e.g.
     `(0.02,0.03,0.05,0.72)`; popup menu default none/transparent),
     backdrop mouse-down view event name), finishing with
     `Widget build(UiSystem ui, Widget parent)`; plus convenience
     `createDialogLayer(ui, root)` / `createPopupMenuLayer(ui, root)`.
   - Each builds a widget anchored to all four edges with an empty rect,
     hidden by default, `handleInput`, `role` set to `dialogLayer` /
     `popupMenuLayer`, and registers it with the UiSystem.
   - Dialog layer: column flex centred on both axes, and the focus settings
     yvidtrim uses today (`focusModalRoot(true)`, `focusSkip(true)`,
     `focusGroupName(name)`); see `makeBackdrop` in
     `source/yvidtrim/uitree/overlays.d` for the exact builder calls.
2. `UiSystem` interface (`yguilib/source/yguilib/uisystem.d`):
   `Widget layerWidget(WidgetUiRole role)`, conveniences `dialogLayer()` and
   `popupMenuLayer()` (null if none), and a registration method used by the
   builders (`registerLayerWidget(Widget w)` – asserts role != regular and
   that no other live widget has that role).
   - Implement in `UiSystemImpl` (`yguilib/internal/uisystem_impl.d`) with a
     per-role registry; drop entries when the widget is released (check in
     `releaseWidget` and/or treat `released` widgets as absent).
   - Must work for headless UiSystems (`makeHeadlessUiSystem`).
   - Check other `UiSystem` implementors/wrappers (test doubles such as
     `StackUi` in `source/guidemo/pages/popupmenu_controller.d`, anything
     in `yguilib/controls/testing.d`) and forward the new methods.
3. Update `WidgetUiRole` doc comments to the contract: one per window,
   full-window, hidden by default, consumes clicks, created via
   `yguilib.controls.ui_layers`, retrieved via `UiSystem`.
4. Add the module to `yguilib_src` in `yguilib/meson.build`.
5. Unit tests: building registers; accessors return the widget; release
   clears the entry; layer properties (role, hidden, handleInput, anchor).

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
