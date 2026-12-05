# UI layers identified by components (remove WidgetUiRole)

## Context
`Widget.role` (`WidgetUiRole`) duplicates the layer components: the dialog
layer has `DialogLayerComponent`, the popup menu layer has
`PopupMenuLayerComponent`; the role is only read by the `UiSystemImpl`
registry and by asserts that check role *and* component. The tooltip layer
is not registered; `TooltipLayerComponent`, `Tooltip` and `TooltipSystem`
live in `yguilib.controls` as custom components (against AGENTS.md).
yvidtrim and guidemo assemble the layers by hand.

Outcome: no role field; layers keyed by component type; tooltip layer is a
registered built-in; one helper builds all layers.

Decisions: registry keyed by component type (`TypeInfo_Class`); tooltip
components and `TooltipSystem` move into `yguilib.widget`; `WidgetColors`
moves to new `yguilib.common` without a re-export from `controls.common`.

## Phases
| # | File | Status |
|---|------|--------|
| 1 | [Move tooltip into yguilib.widget](uilayers-components-01.md) | done |
| 2 | [Remove WidgetUiRole, key layers by type](uilayers-components-02.md) | done |
| 3 | [Default layers helper](uilayers-components-03.md) | done |
| 4 | [Docs and TODO](uilayers-components-04.md) | done |

## Verification
- Each phase: `rdmd .agents/skills/build-and-test/scripts/run_verify.d
  --checks`.
- End: no matches for `WidgetUiRole`, `\.role\b`, `get!Tooltip`; smoke run
  guidemo and yvidtrim (tooltips, dialogs, popup menus, layers topmost).
