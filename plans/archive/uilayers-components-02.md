# Phase 2: Remove `WidgetUiRole`, key layers by component type

Part of [uilayers-components](uilayers-components.md). Read AGENTS.md and
codestyle.md first. Phase 1 already made `Tooltip`/`TooltipLayerComponent`
built-in (`yguilib/widget/tooltip_comp.d`, fields `tooltip`,
`tooltipLayer`).

## Tasks
1. Delete `enum WidgetUiRole` and the `Widget.role` field
   (`yguilib/widget/package.d`) and doc mentions (`dialog_layer_comp.d`,
   `popup_menu_comp.d`, `ui_layers.d`, `uisystem.d`).
2. Add `WidgetComponents.find(C : WidgetComponent)() inout` returning the
   built-in field of type `C` when `isBuiltinComponent!C`, otherwise the
   custom component (`get!C` static-asserts on built-ins). Unittest it.
3. `UiSystem` interface (`yguilib/uisystem.d` ~105-130): replace
   `layerWidget(WidgetUiRole)` / `registerLayerWidget(Widget)` with virtual
   `Widget layerWidget(TypeInfo_Class comp)` and
   `void registerLayerWidget(Widget w, TypeInfo_Class comp)`, plus final
   templates `layerWidget(C)()` and `registerLayerWidget(C)(Widget w)`
   (asserts `w.components.find!C !is null`). `dialogLayer()`,
   `popupMenuLayer()` and new `tooltipLayer()` wrap them. Document that a
   widget registered as a layer is the single live layer for that component
   type.
4. `UiSystemImpl` (`yguilib/internal/uisystem_impl.d` ~336-358, ~672):
   storage becomes `Widget[TypeInfo_Class]`; keep pruning released entries
   and the "another live widget already holds this layer" assert.
5. `controls/ui_layers.d`: `finishLayer` registers via
   `registerLayerWidget!DialogLayerComponent` / `!PopupMenuLayerComponent`
   (no role). `controls/tooltip.d` `TooltipLayerBuilder.build` registers
   `!TooltipLayerComponent`. Drop role asserts in `controls/dialog.d`
   (`requireDialogLayer`) and `controls/popup_menu.d` (`build`), keep the
   component asserts.
6. Tests: the tooltip builder test that builds a second ("standalone")
   layer in the same ui must use its own headless ui. Update ui_layers tests
   (`assertFullWindowLayer` etc.) and add a `tooltipLayer()` test. Update
   guidemo UiSystem stubs (`source/guidemo/hover_button.d` ~738-747,
   `source/guidemo/pages/popupmenu_controller.d` ~352-358) to the new
   signatures.

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes;
`search-code` finds no `WidgetUiRole` and no `.role` on widgets. Do not
commit.
