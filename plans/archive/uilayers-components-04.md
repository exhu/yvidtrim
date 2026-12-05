# Phase 4: Docs and TODO

Part of [uilayers-components](uilayers-components.md).

## Tasks
1. ARCHITECTURE.md: rewrite the "UI layers" paragraph (~line 136) without
   `WidgetUiRole`: layers are identified by their components
   (`DialogLayerComponent`, `PopupMenuLayerComponent`,
   `TooltipLayerComponent`), registered by component type, fetched via
   `UiSystem.dialogLayer()/popupMenuLayer()/tooltipLayer()`, built by
   `UiLayersBuilder`/`createUiLayers`. Mention new modules
   `yguilib.common`, `widget/tooltip_comp.d`,
   `widget/internal/tooltip_system.d`. Keep under 250 lines, 80 cols.
2. TODO.md: remove the first item (reusable uitree layers / WidgetUiRole).
3. `search-code`: no `WidgetUiRole`, widget `.role`, `get!Tooltip`.
4. Run the `check` skill and
   `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`.

Do not commit.
