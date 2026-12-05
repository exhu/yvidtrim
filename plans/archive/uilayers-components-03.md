# Phase 3: Default layers helper

Part of [uilayers-components](uilayers-components.md). Read AGENTS.md and
codestyle.md first. After phases 1-2, all three layers (dialog, popup menu,
tooltip) are registered with `UiSystem` and fetched via
`ui.dialogLayer()/popupMenuLayer()/tooltipLayer()`.

## Tasks
1. In `yguilib/source/yguilib/controls/ui_layers.d` add:
   - `struct UiLayers { Widget dialogLayer; Widget popupMenuLayer;
     Widget tooltipLayer; void raiseToTop(Widget root); }` — `raiseToTop`
     moves the three layers to the last children of `root` in order
     `dialog | popupMenu | tooltip` (for apps that build layers before
     content).
   - `struct UiLayersBuilder { DialogLayerBuilder dialog;
     PopupMenuLayerBuilder popupMenu; TooltipLayerBuilder tooltip;
     UiLayers build(UiSystem ui, Widget root); }` building in that order.
   - `UiLayers createUiLayers(UiSystem ui, Widget root)` with defaults.
   - Unittests (order, registration, `raiseToTop` after adding content).
   Check how children are reordered today in
   `source/guidemo/guidemoapp.d:moveToLastChild` and reuse/replace it with a
   proper Widget API if one exists.
2. yvidtrim `source/yvidtrim/uitree/mainview.d:buildLayers`: use
   `UiLayersBuilder` (dialog backdrop event `overlayBackdropClickEvent`,
   tooltip name `"tooltipLayer"`). Keep `buildOverlays` working (it needs
   `ui.dialogLayer()`), keep `MainViewWidgets` fields (or a `UiLayers`
   member) and the tests around `mainview.d` ~457-474.
3. guidemo `source/guidemo/guidemoapp.d` (~188-202): build layers with
   `UiLayersBuilder` (tooltip name `"demoTooltipLayer"`) before the pages,
   call `raiseToTop(rootWidget)` after the pages, delete `moveToLastChild`.
   Keep the `TextInputMenuLayerBuilder` call.

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
Do not commit.
