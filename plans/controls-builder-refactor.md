# Controls `*Builder` Composition Refactor Plan

Refactor all 19 `*Builder` structs in `yguilib/source/yguilib/controls/` to
share duplicated logic and data through composable value structs and free
functions, removing D mixin templates (`mixin FluentBuilderSizing!Self`) and
avoiding inheritance.

## Goals & Constraints

- **Composition over mixins/inheritance:** Delete `mixin template
  FluentBuilderSizing` and `BuilderSizeSpec` from `yguilib.widgets.layout_comp`.
  Expose sizing via a fluent value struct `SizeOptions` in
  `yguilib.controls.options` and a single `.sizing(in SizeOptions)` setter on
  each sized builder (matching `ControlOptions` and `ActivationOptions`).
- **Uniform builder surface:**
  - Move `UiRegistry` to `.registry(UiRegistry)` on `ScrollbarBuilder`,
    `ScrollableTextBoxBuilder`, `TabControlBuilder`, `TabbedPanelBuilder`, and
    `VirtListBuilder`, so all widget builders share
    `build(UiSystem ui, Widget parent, RectF rect)`.
  - Support `.options(ControlOptions)` on `ComboBoxBuilder` and
    `TextInputBuilder` in addition to `ButtonBuilder` and `CheckboxBuilder`.
  - Remove unused `ButtonConfig` and `createButton` from `button.d`.
- **Shared structs & functions (no new D modules, strictly acyclic):**
  - `yguilib.controls.options`: `SizeOptions` (fluent sizing + `resolve*`
    helpers), `ControlOptions.applyTooltipTo`.
  - `yguilib.controls.internal.common`: `ControlBase` (default/custom name +
    `SizeOptions` + 4-arg `startRoot`), `assertEventRegistered`,
    `resolveOptionalEvent`, `identityEventMap`, `attachRenamedView`,
    `applyDefaultCommandTooltip`, `fullWindowLayerBuilder`, plus existing
    `FaceSpec`/`applyFace` and `EventChoice`.
  - `yguilib.controls.internal.composite_view`: `ModelBinding!M`,
    `findBuilderView!V`.
  - `yguilib.controls.button` (`package(yguilib)`): `ArrowButtonSpec` +
    `buildArrowButton`.
  - `yguilib.controls.scrollbars` (`package(yguilib)`):
    `AttachedScrollbarSpec` + `buildAttachedScrollbar`.
  - `yguilib.controls.ui_layers` (`private`): `OverlayLayerSpec` +
    `buildSwitcherLayer!C`.
- **Code style:** Follow `codestyle.md` and `AGENTS.md` (80-col lines, 2-space
  indent, no overloaded functions, no default parameter values, <= 5 parameters,
  visibility section labels, no `public import`, `ARCHITECTURE.md` < 250 lines).

## Module Dependency Topology (Acyclic)

```
  yguilib.controls.options
  (SizeOptions, ControlOptions, ActivationOptions)
        ^
        |
  yguilib.controls.internal.common        yguilib.controls.internal.composite_view
  (ControlBase, FaceSpec/applyFace,       (ModelBinding!M, findBuilderView!V)
   EventChoice, assertEventRegistered,
   identityEventMap, attachRenamedView,
   applyDefaultCommandTooltip,
   fullWindowLayerBuilder)
        ^                                       ^
        |                                       |
  +-----+------------------+--------------------+
  |                        |
  yguilib.controls.button  |
  (ButtonBuilder,          |
   pkg ArrowButtonSpec,    |
   pkg buildArrowButton)   |
        ^                  |
        +--------+---------+
                 |
  yguilib.controls.scrollbars             Leaf controls
  (ScrollbarBuilder,                      (checkbox, combobox, text_input,
   pkg AttachedScrollbarSpec,              tooltip, popup_menu, ui_layers)
   pkg buildAttachedScrollbar)
        ^
        |
  Composite controls
  (tabcontrol, tabbed_panel, scrollable_textbox, virtlist, dialog)
```

## Phase Status

Execute each phase in a fresh subagent given only its phase file, then update
the status table below. Every phase must compile and pass
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`.

| Phase | File | Summary | Status |
|---|---|---|---|
| 1 | [controls-builder-refactor-01.md](controls-builder-refactor-01.md) | Shared builder primitives (`SizeOptions`, `ControlBase`, `ModelBinding!M`, event/view/layer helpers) | pending |
| 2 | [controls-builder-refactor-02.md](controls-builder-refactor-02.md) | `ButtonBuilder` & `CheckboxBuilder` (+ `buildArrowButton`, remove `ButtonConfig`/`createButton`) | pending |
| 3 | [controls-builder-refactor-03.md](controls-builder-refactor-03.md) | `ComboBoxBuilder`, `TextInputBuilder`, `TextInputMenuLayerBuilder` (+ `ControlOptions`) | pending |
| 4 | [controls-builder-refactor-04.md](controls-builder-refactor-04.md) | `ScrollbarBuilder`, `ScrollableTextBoxBuilder`, `VirtListBuilder` (3-arg `build`, `buildAttachedScrollbar`) | pending |
| 5 | [controls-builder-refactor-05.md](controls-builder-refactor-05.md) | `TabControlBuilder`, `TabbedPanelBuilder`, delete `FluentBuilderSizing` & `BuilderSizeSpec` | pending |
| 6 | [controls-builder-refactor-06.md](controls-builder-refactor-06.md) | Layer, dialog, tooltip, popup menu builders + docs (`SKILL.md`, `ARCHITECTURE.md`, `TODO.md`) | pending |

## Proposed `TODO.md` Update

While this plan is pending execution, add to `TODO.md` (and remove on Phase 6
completion):

```markdown
- refactor `yguilib.controls` `*Builder` structs to use composition instead of
  `FluentBuilderSizing` mixin (`plans/controls-builder-refactor.md`)
```
