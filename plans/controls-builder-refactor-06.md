# Phase 6: Refactor Layer, Dialog, Tooltip & PopupMenu Builders + Update Docs

## Goal

Finish deduplicating the remaining `*Builder` structs in `ui_layers.d`,
`tooltip.d`, `dialog.d`, and `popup_menu.d`, then update documentation
(`.agents/skills/gui-widget/SKILL.md`, `ARCHITECTURE.md`, and `TODO.md`) to
reflect the new composition-based builder conventions.

## Prerequisites

Phases 1–5 are complete.

## Constraints

- Follow `codestyle.md` (80-col lines, 2-space indent, no overloaded methods,
  no default parameters, <= 5 parameters per function).
- Keep `ARCHITECTURE.md` strictly under 250 lines.
- Do not use D mixin templates.

## Changes

### 1. `yguilib/source/yguilib/controls/ui_layers.d`

1. Extract private `OverlayLayerSpec` struct composed inside both
   `DialogLayerBuilder` and `PopupMenuLayerBuilder`:
   ```d
   /// Shared configuration and switcher-layer setup for modal/popup overlays.
   private struct OverlayLayerSpec {
     static OverlayLayerSpec make(string defaultName, ColorF defaultBackdrop) {
       OverlayLayerSpec s;
       s.fDefaultName = defaultName;
       s.fBackdrop = defaultBackdrop;
       return s;
     }

     void setName(string layerName) { fName = layerName; }
     void setBackdropColor(ColorF color) { fBackdrop = color; }
     void setBackdropMouseDownEvent(EventId id) { fMouseDownEvent.setId(id); }

     string resolvedName() const nothrow @safe @nogc {
       return orDefault(fName, fDefaultName);
     }

     /// Starts a hidden, hittable, full-window switcher overlay layer.
     /// `parent` is allowed to be null.
     WidgetBuilder startSwitcherLayer(
       UiSystem ui,
       Widget parent,
       EventId defaultBackdropEvent
     ) const {
       assert(ui !is null, "ui must not be null");
       auto switcherModel = new SwitcherModel();
       switcherModel.selectNone = true;
       auto switcherTracker = ModelTracker!SwitcherModel(switcherModel);
       const clickEvent = fMouseDownEvent.resolve(
         ui.getEvents(), defaultBackdropEvent
       );
       auto b = fullWindowLayerBuilder(
         ui, parent, resolvedName(), RectF(0, 0, 0, 0), false
       ).handleInput(true)
         .switcher(switcherTracker)
         .switcherHideWhenEmpty(true);
       if (fBackdrop.a > 0.0f) {
         b.bg(fBackdrop);
       }
       if (!clickEvent.isNull) {
         b.onMouseDown(clickEvent);
       }
       return b;
     }

   private:
     string fDefaultName;
     string fName;
     ColorF fBackdrop;
     EventChoice fMouseDownEvent;
   }
   ```
2. Update `DialogLayerBuilder` and `PopupMenuLayerBuilder` to compose
   `OverlayLayerSpec fSpec = OverlayLayerSpec.make(...)`, delegate `name`,
   `backdropColor`, `backdropMouseDownEvent` to `fSpec`, and use
   `fSpec.startSwitcherLayer(...)` + `finishLayer!C(ui, b)` (deleting the old
   `layerBuilder` helper).
3. Update `ContentLayerBuilder.build` to use `fullWindowLayerBuilder(ui,
   parent, layerName, initialRect, true)` from `yguilib.controls.internal.common`.
4. Verify `UiLayersBuilder` and all `ui_layers.d` unit tests pass unchanged.

### 2. `yguilib/source/yguilib/controls/tooltip.d`

1. Update `TooltipLayerBuilder.build` to start the layer via
   `fullWindowLayerBuilder(ui, parent, layerName, RectF(0, 0, 0, 0), true)`.

### 3. `yguilib/source/yguilib/controls/dialog.d`

1. In `DialogCardBuilder.build`: replace manual `.roundBg`/`.bgRadius`/
   `.border`/`.borderWidth` calls with
   `applyFace(b, FaceSpec(bg, border, look.cardBorderWidth, look.cardRadius))`.
2. In `DialogHeaderBuilder`: replace `bool fCloseCustom; EventId fCloseEvent;`
   with `EventChoice fClose;` (using `fClose.setId(id)` and
   `fClose.resolve(ui.getEvents(), ui.getEvents().set!DialogEvents().close)`).
3. In `TextDialogBuilder`: replace `bool fCloseCustom; EventId fCloseEvent;`
   with `EventChoice fClose;`. When `fClose.isCustom()` (add a 1-line
   `bool isCustom() const` or `EventId rawId()` on `EventChoice`, or forward
   the resolved id via `hb.closeEvent(fClose.resolve(...))`!), pass the event
   cleanly to `DialogHeaderBuilder` without duplicating `fCloseCustom` state.

### 4. `yguilib/source/yguilib/controls/popup_menu.d`

1. Replace the manual `map.set(...)` lines in `internalEventMap` with
   `identityEventMap([ev.itemEnter, ev.itemLeave, ev.itemDown, ev.itemUp])`
   from `yguilib.controls.internal.common`.

### 5. Documentation & Plan Status Updates

1. **`.agents/skills/gui-widget/SKILL.md`**:
   - Update Tier 2 builder guidance:
     - Note `SizeOptions` / `.sizing(in SizeOptions)` (`yguilib.controls.options`)
       for control builders (and that `ControlOptions` is supported on
       `ButtonBuilder`, `CheckboxBuilder`, `ComboBoxBuilder`, and
       `TextInputBuilder`).
     - Note uniform `build(UiSystem ui, Widget parent, RectF rect)` +
       `.registry(UiRegistry)` for composite controls.
     - Note internal composition helpers (`ControlBase`, `ModelBinding!M`,
       `EventChoice`, `applyFace`, `identityEventMap`, `attachRenamedView`,
       `findBuilderView`, `buildArrowButton`, `buildAttachedScrollbar`,
       `fullWindowLayerBuilder`) and explicitly state: use composition
       (structs & functions), no D mixin templates.
2. **`ARCHITECTURE.md`**:
   - Ensure the `controls/` description accurately reflects `options.d`
     (`SizeOptions`, `ControlOptions`, `ActivationOptions`) and internal
     builder helpers while keeping total line count strictly **< 250 lines**.
3. **`TODO.md`**:
   - Remove the controls-builder-refactor tracking entry if it was added to
     `TODO.md`.
4. **`plans/controls-builder-refactor.md`**:
   - Mark all 6 phases `done`.

## Verification

```bash
rdmd .agents/skills/search-code/scripts/search_code.d --zero "FluentBuilderSizing|BuilderSizeSpec|ButtonConfig|createButton" yguilib/source/ source/
rdmd .agents/skills/search-code/scripts/search_code.d --zero "mixin " yguilib/source/yguilib/controls/
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
```

## Done Criteria

- All 19 `*Builder` structs across all 12 modules in
  `yguilib/source/yguilib/controls/` use composition (structs & functions),
  with zero D mixin templates.
- `gui-widget/SKILL.md` and `ARCHITECTURE.md` (< 250 lines) are updated.
- Full verification (`run_verify.d --checks` and `gui_widget.d --audit`) passes.
