# Phase 2: Refactor `ButtonBuilder` and `CheckboxBuilder`

## Goal

Refactor `ButtonBuilder` (`yguilib/source/yguilib/controls/button.d`) and
`CheckboxBuilder` (`yguilib/source/yguilib/controls/checkbox.d`) to compose
`ControlBase` + `SizeOptions`, remove `mixin FluentBuilderSizing`, remove dead
`ButtonConfig` / `createButton`, add shared `package(yguilib)` arrow-button
helper in `button.d`, and migrate all `ButtonBuilder` / `CheckboxBuilder`
call sites.

## Prerequisites

Phase 1 (`controls-builder-refactor-01.md`) is complete (`SizeOptions`,
`ControlBase`, `ControlOptions.applyTooltipTo`, `assertEventRegistered`,
`applyDefaultCommandTooltip`, `applyFace`).

## Constraints

- Follow `codestyle.md` (80-col lines, 2-space indent, no overloaded methods,
  no default parameters, <= 5 parameters per function).
- Do not use D mixin templates.

## Changes

### 1. `yguilib/source/yguilib/controls/button.d`

1. Remove `ButtonConfig` struct, `createButton` function, and `applyButtonFace`
   helper (unused outside `button.d` unit tests; verified zero external
   callers). Update module header doc comment accordingly.
2. Refactor `ButtonBuilder`:
   - Remove `mixin FluentBuilderSizing!ButtonBuilder;` and `ButtonConfig config;`.
   - Compose `ControlBase fBase = ControlBase.withDefaultName("button");`,
     `ButtonShapeStyle fShape;`, `string fText = "Button";`,
     `ControlOptions fOptions;`, `ActivationOptions fActivation;`.
   - Replace `name(string)` to delegate to `fBase.setName(buttonName)`.
   - Add `ref ButtonBuilder sizing(in SizeOptions s) return` delegating to
     `fBase.setSizing(s)`.
   - Update `.text()`, `.bg()`, `.border()`, `.radius()`, `.padding()`,
     `.fontSize()`, `.style()` so:
     - `.bg(c)` sets `buttonStyle.normal.bg = c`.
     - `.border(c, w)` sets `buttonStyle.normal.border = c` and
       `fShape.borderWidth = w`.
     - `.radius(r)` sets `fShape.cornerRadius = r`.
     - `.padding(v, h)` sets `fShape.padding = Insets.vh(v, h)`.
     - `.fontSize(pt)` sets `fShape.fontSize = pt`.
     - `.style(s)` assigns `buttonStyle = s` directly (no secondary color
       fields to synchronize; later `.bg()`/`.border()` still override
       `buttonStyle.normal`).
     - `.icon(glyph, s)` sets `fText = ""`, `iconGlyph`, `iconStyle`,
       `hasIcon = true`.
   - Simplify `makePressAction`: read `const EventId event =
     fActivation.getAction();`, validate with `assertEventRegistered`.
   - Simplify `makeStateLook`: `look.style = buttonStyle;` (no copy from
     `config.normalBg/borderColor/textColor`).
   - Simplify `prepareCommand`: no `config.actionEvent` check (enforced by
     `ActivationOptions`); call `applyDefaultCommandTooltip(ui.getCommands(),
     commandId, fOptions)`.
   - Simplify `makeButtonBase`: resolve size via
     `fBase.sizing.resolveFixed(initW, initH)`, call
     `fBase.startRoot(ui, parent, rect, sz).builder`, apply `fShape.padding`,
     `applyFace(b, FaceSpec(buttonStyle.normal.bg, buttonStyle.normal.border,
     fShape.borderWidth, fShape.cornerRadius))`, text label fields from
     `fText`/`buttonStyle.normal.text`/`fShape.fontSize`, and
     `fOptions.applyTooltipTo(b, true)`.
3. Add `package(yguilib)` arrow-button helper in `button.d` (for Phase 4
   `ScrollbarBuilder` and Phase 5 `TabControlBuilder`):
   ```d
   package(yguilib):

   /// Parameters for building a non-focusable icon arrow button.
   struct ArrowButtonSpec {
     string name;
     float width = 0.0f;
     float height = 0.0f;
     VectorIcon icon;
     IconStyle iconStyle;
     float cornerRadius = 0.0f;
     Insets padding;
     ButtonStyle style;
     float borderWidth = 0.0f;
     PressRepeat repeat;
     EventId event;
     bool enabled = true;
     bool visible = true;
   }

   /// Builds an icon arrow push button under `parent` (allowed to be null).
   Widget buildArrowButton(
     UiSystem ui,
     Widget parent,
     in ArrowButtonSpec spec
   ) { ... }
   ```
   Include a unit test in `button.d` verifying `buildArrowButton`.
4. Update `button.d` unit tests: migrate sizing calls to `.sizing(SizeOptions...)`
   and remove the obsolete `ButtonConfig` / `createButton` assertions.

### 2. `yguilib/source/yguilib/controls/checkbox.d`

1. Remove `mixin FluentBuilderSizing!CheckboxBuilder;` and `string widgetName;`.
2. Compose `ControlBase fBase = ControlBase.withDefaultName("checkbox");`.
3. Delegate `name(string)` to `fBase.setName` and add
   `ref CheckboxBuilder sizing(in SizeOptions s) return` delegating to
   `fBase.setSizing(s)`.
4. In `build`:
   - Validate `actionEvent` with `assertEventRegistered`.
   - Resolve `Size resolvedSize = fBase.sizing.resolveAuto();`.
   - Read `const string rootName = fBase.resolvedName();`.
   - Start root via `fBase.startRoot(ui, parent, rect, resolvedSize).builder`.
5. In `prepareCommand`: use `applyDefaultCommandTooltip(reg, commandId,
   fOptions)`.
6. In `buildBox`: replace manual `if (boxRadius > 0)` bg/border branching with
   `applyFace(b, FaceSpec(checkboxStyle.boxBg, checkboxStyle.boxBorder,
   checkboxStyle.borderWidth, checkboxStyle.boxRadius))`.
7. In `buildTapArea`: replace manual tooltip check with
   `fOptions.applyTooltipTo(b, false)`.
8. Update `checkbox.d` unit tests to use `.sizing(SizeOptions...)`.

### 3. Migrate All `ButtonBuilder` & `CheckboxBuilder` Call Sites

Update sizing calls (`.fixedSize`, `.fixedWidth`, `.fixedHeight`, `.autoSize`,
`.autoWidth`, `.autoHeight`, `.fractionWidth`, `.fractionHeight`, `.minWidth`,
`.minHeight`, `.maxWidth`, `.maxHeight`, `.size`) on `ButtonBuilder` and
`CheckboxBuilder` to `.sizing(SizeOptions...)` (importing `SizeOptions` from
`yguilib.controls.options`) across all callers:

- `yguilib/source/yguilib/controls/checkbox_view.d`
- `yguilib/source/yguilib/controls/combobox.d`
- `yguilib/source/yguilib/controls/dialog.d`
- `yguilib/source/yguilib/controls/scrollbars.d`
- `yguilib/source/yguilib/controls/tabcontrol.d`
- `yguilib/source/yguilib/commands/internal/command_key_system.d`
- `yguilib/source/yguilib/internal/uisystem_impl.d`
- `source/guidemo/pages/button_system_page.d`
- `source/guidemo/pages/dialogs_page.d`
- `source/guidemo/pages/input_modes_page.d`
- `source/guidemo/pages/popupmenu_page.d`
- `source/guidemo/pages/scrollbars_page.d`
- `source/guidemo/pages/simple_button_page.d`
- `source/guidemo/pages/tabcontrol_page.d`
- `source/guidemo/pages/video_page.d`
- `source/guidemo/pages/virtlist_page.d`
- `source/guidemo/shimmer_system.d`
- `source/yvidtrim/uitree/mainview.d`
- `source/yvidtrim/uitree/overlays.d`

## Verification

```bash
rdmd .agents/skills/search-code/scripts/search_code.d --zero "ButtonConfig|createButton" yguilib/source/ source/
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
```

## Done Criteria

- Neither `button.d` nor `checkbox.d` uses `FluentBuilderSizing`.
- `ButtonConfig` and `createButton` are completely removed.
- `ArrowButtonSpec` and `buildArrowButton` exist in `button.d` and are tested.
- All checks, C tests, D tests, and widget audits pass.
