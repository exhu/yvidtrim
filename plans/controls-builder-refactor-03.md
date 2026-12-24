# Phase 3: Refactor `ComboBoxBuilder`, `TextInputBuilder`, and `TextInputMenuLayerBuilder`

## Goal

Refactor `ComboBoxBuilder` (`yguilib/source/yguilib/controls/combobox.d`) and
`TextInputBuilder` / `TextInputMenuLayerBuilder`
(`yguilib/source/yguilib/controls/text_input.d`) to compose `ControlBase`,
`ControlOptions`, and `ModelBinding!M`, remove `mixin FluentBuilderSizing`,
eliminate the `ComboBoxBuilder.autoWidth()` shadowing hack and
`TextInputBuilder`'s eager `TextEditComponent` allocation, and migrate all
call sites.

## Prerequisites

Phase 1 and Phase 2 are complete.

## Constraints

- Follow `codestyle.md` (80-col lines, 2-space indent, no overloaded methods,
  no default parameters, <= 5 parameters per function).
- Do not use D mixin templates.

## Changes

### 1. `yguilib/source/yguilib/controls/combobox.d`

1. Remove `mixin FluentBuilderSizing!ComboBoxBuilder;`, `string fName;`,
   `bool fAutoWidth;`, and the shadowed `autoWidth()` method.
2. Compose:
   - `ControlBase fBase = ControlBase.withDefaultName("comboBox");`
   - `ControlOptions fOptions;`
   - `ModelBinding!ComboBoxModel fModel;`
3. Public fluent setters:
   - `ref ComboBoxBuilder name(string widgetName) return` -> `fBase.setName`
   - `ref ComboBoxBuilder sizing(in SizeOptions s) return` -> `fBase.setSizing`
   - `ref ComboBoxBuilder options(ControlOptions o) return` -> `fOptions = o`
   - `ref ComboBoxBuilder tracker(ref ModelTracker!ComboBoxModel t) return` ->
     `fModel.setTracker(t)`
   - Keep `style`, `changedEvent`, `registry`.
4. Simplify `sizeFor(RectF rect)`:
   ```d
   Size sizeFor(RectF rect) {
     Size sz = fBase.sizing.resolveFixedRect(rect);
     if (!fBase.sizing.hasCustomSize() && !fBase.sizing.hasMinWidth() &&
         sz.width.mode == SizingMode.auto_) {
       sz.minWidth = rect.width;
     }
     return sz;
   }
   ```
   Passing `.sizing(SizeOptions().withAutoWidth())` now cleanly sets
   `sz.width.mode = auto_` and defaults `sz.minWidth = rect.width` without any
   shadowing flag.
5. In `build(UiSystem ui, Widget parent, RectF rect)`:
   - Retrieve tracker via `auto tr = fModel.require("tracker() is required");`.
   - Read `const string rootName = fBase.resolvedName();`.
   - Forward `fOptions` and `SizeOptions.fromSize(sizeFor(rect))` to the inner
     `ButtonBuilder`:
     ```d
     Widget w = bb.name(rootName)
       .style(fStyle.button)
       .text(captionFromModel(tr.getModel()))
       .sizing(SizeOptions.fromSize(sizeFor(rect)))
       .options(fOptions)
       .activation(ActivationOptions.fromAction(ev.pressInternal))
       .build(ui, parent, rect);
     ```
   - Attach view via `attachRenamedView(w, comboBoxWidgetViewName,
     ev.pressInternal, ev.press)`.
   - Look up view via `findBuilderView!ComboBoxWidgetView(ui, fRegistry,
     comboBoxWidgetViewName)`.
6. Update `combobox.d` unit tests: migrate `.fractionWidth(...)` /
   `.autoWidth()` to `.sizing(SizeOptions...)` and add a test verifying
   `ComboBoxBuilder.options(ControlOptions...)` (visible, focusable, anchor,
   tooltip).

### 2. `yguilib/source/yguilib/controls/text_input.d`

1. Refactor `TextInputBuilder`:
   - Remove `mixin FluentBuilderSizing!TextInputBuilder;`, `string fName`, and
     eager `TextEditComponent fComp`.
   - Compose:
     - `ControlBase fBase = ControlBase.withDefaultName("textInput");`
     - `ControlOptions fOptions;`
     - `ModelBinding!TextEditModel fModel;`
   - Public fluent setters:
     - `ref TextInputBuilder name(string widgetName) return` -> `fBase.setName`
     - `ref TextInputBuilder sizing(in SizeOptions s) return` ->
       `fBase.setSizing`
     - `ref TextInputBuilder options(ControlOptions o) return` ->
       `fOptions = o`
     - `ref TextInputBuilder tracker(ref ModelTracker!TextEditModel t) return`
       -> `fModel.setTracker(t)`
     - Keep `style`, `editedEvent`, `selectionEvent`, `registry`,
       `contextMenu`.
   - In `build(UiSystem ui, Widget parent, RectF rect)`:
     - Retrieve tracker via `auto tr = fModel.require("tracker() is required");`.
     - Validate `fEditedEvent` and `fSelectionEvent` using
       `assertEventRegistered`.
     - Construct `auto comp = new TextEditComponent(
       ModelTracker!TextEditModel.from(tr));` inside `build()` (not in
       `tracker()`).
     - Resolve size via `fBase.sizing.resolveFixedRect(rect)` and start root
       via `fBase.startRoot(ui, parent, rect, resolvedSize).builder`.
     - Style background/border via `applyFace(b, FaceSpec(fStyle.bg,
       fStyle.border, fStyle.borderWidth, fStyle.cornerRadius))`.
     - Apply `fOptions.applyTo(b)` and `fOptions.applyTooltipTo(b, false)`
       (replaces hardcoded `.focus(false)`; default `ControlOptions` keeps
       `focusable = true`, `visible = true`).
   - In `attachContextMenu`: use `attachRenamedView(w, textInputWidgetViewName,
     ev.mouseDownInternal, ev.mouseDown)` and `findBuilderView!TextInputWidgetView(
     ui, fRegistry, textInputWidgetViewName)`.
2. Refactor `TextInputMenuLayerBuilder`:
   - Use `findBuilderView!TextInputWidgetView(ui, fRegistry,
     textInputWidgetViewName)`.
3. Update `text_input.d` unit tests: migrate `.fractionWidth(...)` etc. to
   `.sizing(SizeOptions...)` and add a test verifying
   `TextInputBuilder.options(ControlOptions...)` (visible, focusable, anchor,
   tooltip).

### 3. Migrate All `ComboBoxBuilder` & `TextInputBuilder` Call Sites

Update sizing calls on `ComboBoxBuilder` and `TextInputBuilder` to
`.sizing(SizeOptions...)` across all callers:

- `source/guidemo/guidemoapp.d` (verify if any sizing calls exist)
- `source/guidemo/pages/popupmenu_page.d`
- `source/guidemo/pages/textedit_page.d`
- `source/yvidtrim/uitree/overlays.d`
- `yguilib/source/yguilib/controls/popup_menu.d` (if referenced in tests)
- `yguilib/source/yguilib/internal/uisystem_impl.d`

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
```

## Done Criteria

- Neither `combobox.d` nor `text_input.d` uses `FluentBuilderSizing`.
- `ComboBoxBuilder` has no `fAutoWidth` flag or shadowed `autoWidth()`.
- Both `ComboBoxBuilder` and `TextInputBuilder` support `.options(ControlOptions)`.
- `TextInputBuilder` allocates `TextEditComponent` inside `build()`.
- All checks, C tests, D tests, and widget audits pass.
