# Phase 1: Move tooltip into `yguilib.widget`

Part of [uilayers-components](uilayers-components.md). Read AGENTS.md and
codestyle.md first; use the `gui-widget` skill for component/system work.

## Background
`yguilib/source/yguilib/controls/tooltip.d` holds the per-widget `Tooltip`
component, `TooltipStyle`, `TooltipTiming`, `TooltipLayerComponent` (all
attached via `components.set/get!/has!`, i.e. custom components),
`TooltipLayerBuilder`, `createTooltipLayer`, `isDescendantOrSelf`,
`findUnobstructedTooltipTarget` and `TooltipSystem`. AGENTS.md requires
yguilib-provided components to be built-in `WidgetComponents` fields in
`yguilib/source/yguilib/widget/` and their systems in
`yguilib/source/yguilib/widget/internal/`; `yguilib.widget` must not import
`yguilib.controls`.

## Tasks
1. Create `yguilib/source/yguilib/common.d` (module `yguilib.common`, public
   shared API). Move `struct WidgetColors` there from
   `yguilib/controls/common.d`. Do NOT re-export it from `controls.common`;
   update every import of `WidgetColors` in yguilib, `source/guidemo/` and
   `source/yvidtrim/`.
2. Create `yguilib/source/yguilib/widget/tooltip_comp.d` with `Tooltip`,
   `TooltipStyle`, `TooltipTiming`, `TooltipLayerComponent`. Add field
   `TooltipTiming timing;` to `TooltipLayerComponent` (layer-level timing).
   Add built-in fields `Tooltip tooltip;` and
   `TooltipLayerComponent tooltipLayer;` to `WidgetComponents`
   (`widget/package.d`, next to `dialogLayer`/`popupMenuLayer`), and
   `WidgetBuilder` setters modelled on `dialogLayerComponent`
   (`widget/builder.d` ~line 832); check names do not clash with existing
   builder methods.
3. Move `TooltipSystem`, `findUnobstructedTooltipTarget`,
   `isDescendantOrSelf` to
   `yguilib/source/yguilib/widget/internal/tooltip_system.d`. The system
   reads timing from the layer's `TooltipLayerComponent.timing` (drop
   `withTiming`/`timing()` setters on the system or keep them only if still
   needed by tests — prefer the component). Register it in the
   `UiSystemImpl` constructor next to `DialogLayerSystem`
   (`yguilib/internal/uisystem_impl.d` ~line 69). Remove
   `registerWidgetSystem(new TooltipSystem())` from
   `source/yvidtrim/app.d` and `source/guidemo/guidemoapp.d`.
4. Add `TooltipLayerBuilder.timing(in TooltipTiming)`. `controls/tooltip.d`
   keeps only `TooltipLayerBuilder` and `createTooltipLayer` (+ their tests).
5. Replace all `components.get!Tooltip`, `has!Tooltip`, `set(Tooltip…)`,
   `get!/has!TooltipLayerComponent` with the built-in fields (search with
   the `search-code` skill; sites in `controls/hover_button_system.d`,
   `controls/internal/button_support.d`, `controls/tabcontrol.d`, guidemo
   pages, `hover_button.d`, `yvidtrim/uitree/mainview.d`).
6. Move tests with the code they test; update `yguilib/meson.build` sources
   and unittest targets (shared `test_main.d`).
7. Keep existing comments/docstrings.

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes;
no `get!Tooltip`/`has!Tooltip`/`TooltipLayerComponent` custom-component use
remains. Do not commit.
