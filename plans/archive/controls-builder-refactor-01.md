# Phase 1: Shared Builder Primitives & Internal Helpers

## Goal

Add the non-breaking composition primitives (`SizeOptions`, `ControlBase`,
`ModelBinding!M`, and shared event/view/layer/tooltip helpers) with unit tests.
Do not change existing `*Builder` public APIs or delete `FluentBuilderSizing` /
`BuilderSizeSpec` yet (later phases migrate callers and delete them).

## Constraints

- Read `codestyle.md` before writing code (2-space indent, max 80-col lines, no
  overloaded functions, no default parameter values, <= 5 parameters per
  function, visibility section labels, no `public import`).
- `yguilib.widgets` must never import `yguilib.controls`.
- Keep all existing tests green without modifying any `*Builder` call sites.

## Changes

### 1. `yguilib/source/yguilib/controls/options.d`

1. Add public struct `SizeOptions` (value struct whose `with...` methods return
   a changed copy, matching `ControlOptions`):
   - Public static factories:
     - `static SizeOptions fixed(float w, float h)`
     - `static SizeOptions autoSize()`
     - `static SizeOptions fromSize(Size sz)` (asserts `sz !is null`)
   - Public fluent modifiers:
     - `SizeOptions withSize(Size sz)` (asserts `sz !is null`; sets `fCustom`
       and nullifies `fWidth`, `fHeight`, `fMinWidth`, `fMinHeight`,
       `fMaxWidth`, `fMaxHeight`)
     - `SizeOptions withFixedSize(float w, float h)`
     - `SizeOptions withFixedWidth(float w)`
     - `SizeOptions withFixedHeight(float h)`
     - `SizeOptions withAutoSize()`
     - `SizeOptions withAutoWidth()`
     - `SizeOptions withAutoHeight()`
     - `SizeOptions withFractionWidth(float wFr)`
     - `SizeOptions withFractionHeight(float hFr)`
     - `SizeOptions withMinWidth(float minW)`
     - `SizeOptions withMinHeight(float minH)`
     - `SizeOptions withMaxWidth(float maxW)`
     - `SizeOptions withMaxHeight(float maxH)`
   - `package(yguilib):` helpers:
     - `static Dimension fixedOrAuto(float v) nothrow @safe @nogc`
     - `static RectF resolveInitialRect(RectF r, const Size sz) nothrow @safe @nogc`
       (applies positive fixed `sz.width`/`sz.height` to `r`; `sz` may be null)
     - `bool hasCustomSize() const nothrow @safe @nogc`
     - `bool hasMinWidth() const nothrow @safe @nogc`
     - `Size resolve(Dimension defaultWidth, Dimension defaultHeight)`
       (preserves `fCustom` object identity when `withSize` was used, applies
       any later axis/min/max overrides)
     - `Size resolveAuto()` (calls `resolve` with `auto_`, `auto_`)
     - `Size resolveFixed(float w, float h)` (calls `resolve` with fixed `w`,
       `h`)
     - `Size resolveFixedRect(RectF rect)` (calls `resolveFixed(rect.width,
       rect.height)`)
     - `Size resolveFromRect(RectF rect)` (calls `resolve(fixedOrAuto(
       rect.width), fixedOrAuto(rect.height))`)
   - Private fields: `Size fCustom`, `Nullable!Dimension fWidth`, `fHeight`,
     `Nullable!float fMinWidth`, `fMinHeight`, `fMaxWidth`, `fMaxHeight`.

2. Add `package(yguilib)` method on `ControlOptions`:
   ```d
   /// Attaches `Tooltip` to `b` when `tooltip` is set. When
   /// `allowCaptionTooltip` is false, an empty/null string adds no tooltip.
   void applyTooltipTo(WidgetBuilder b, bool allowCaptionTooltip) const {
     assert(b !is null, "b must not be null");
     if (tooltip.isNull) {
       return;
     }
     const string text = tooltip.get;
     if (allowCaptionTooltip || text.length > 0) {
       b.component(Tooltip.withText(text));
     }
   }
   ```

3. Update the module doc comment to include `SizeOptions`.

4. Add unit tests in `options.d` covering:
   - `SizeOptions` defaults, `fixed`, `autoSize`, `fromSize`, partial axis
     overrides, min/max constraints, `withSize` clearing prior overrides and
     preserving identity, `resolveAuto`, `resolveFixed`, `resolveFixedRect`,
     `resolveFromRect`, and `resolveInitialRect` (including `RectF.init` / NaN).
   - `ControlOptions.applyTooltipTo` with `allowCaptionTooltip = true` vs
     `false` (unset, empty/caption, non-empty).

### 2. `yguilib/source/yguilib/controls/internal/common.d`

1. Update `makeControlRoot` to call `SizeOptions.resolveInitialRect(rect, size)`
   instead of `BuilderSizeSpec.resolveInitialRect(rect, size)`.

2. Add `ControlBase` struct (`package(yguilib):`):
   ```d
   /// Composed root name + sizing options shared by sized control builders.
   struct ControlBase {
     /// Returns a `ControlBase` with fallback `defaultName` (usable in struct
     /// field initializers).
     static ControlBase withDefaultName(string defaultName)
     nothrow @safe @nogc {
       ControlBase b;
       b.fDefaultName = defaultName;
       return b;
     }

     void setName(string widgetName) nothrow @safe @nogc {
       fName = widgetName;
     }

     void setSizing(in SizeOptions opts) nothrow @safe @nogc {
       fSizing = opts;
     }

     string resolvedName() const nothrow @safe @nogc {
       return orDefault(fName, fDefaultName);
     }

     ref SizeOptions sizing() return nothrow @safe @nogc {
       return fSizing;
     }

     /// Starts the control root widget using `resolvedName()` and `size`.
     /// `parent` is allowed to be null.
     ControlRoot startRoot(
       UiSystem ui,
       Widget parent,
       RectF rect,
       Size size
     ) const {
       return makeControlRoot(ui, parent, resolvedName(), rect, size);
     }

   private:
     string fDefaultName;
     string fName;
     SizeOptions fSizing;
   }
   ```

3. Add shared event, view, command-tooltip, and layer helpers
   (`package(yguilib):`):
   - `void assertEventRegistered(EventRegistry registry, EventId id, string msg)`
     (asserts `registry !is null` and `id.isNull || registry.isRegistered(id)`).
   - `EventId resolveOptionalEvent(EventRegistry registry, EventId id, EventId fallback, string msg)`
     (returns `id.isNull ? fallback : id`, asserts non-null result registered).
   - `EventIdMap identityEventMap(const(EventId)[] ids)`
     (maps each `id` in `ids` to itself).
   - `void attachRenamedView(Widget w, string viewName, EventId fromId, EventId toId)`
     (asserts `w !is null`, creates `ViewComponent` with `widgetViewName =
     viewName` and `renameIds.set(fromId, toId)`, assigns `w.components.view`,
     calls `w.update(WidgetUpdateScope.parentView)`).
   - `void applyDefaultCommandTooltip(CommandRegistry commands, EventId commandId, ref ControlOptions opts)`
     (when `opts.tooltip.isNull`, computes `commandTooltipText(commands,
     commandId)` and sets `opts = opts.withTooltipText(tip)` when non-empty).
   - `WidgetBuilder fullWindowLayerBuilder(UiSystem ui, Widget parent, string layerName, RectF rect, bool visible)`
     (builds a 4-edge-anchored `autoSize()` layer widget under `parent`
     (nullable) with `name`, `rect`, `visible`).

4. Add unit tests in `internal/common.d` covering `ControlBase`,
   `assertEventRegistered`, `resolveOptionalEvent`, `identityEventMap`,
   `attachRenamedView`, `applyDefaultCommandTooltip`, and
   `fullWindowLayerBuilder`.

### 3. `yguilib/source/yguilib/controls/internal/composite_view.d`

1. Add `ModelBinding(M : VersionedModel)` struct (`package(yguilib):`):
   - `void setModel(M model)` (asserts `model !is null`)
   - `void setTracker(ref ModelTracker!M src)` (asserts `src.getModel() !is null`,
     copies via `ModelTracker!M.from(src)`)
   - `bool isBound() const nothrow @safe @nogc`
   - `ref ModelTracker!M resolveOrCreate(scope M delegate() makeDefault)`
   - `ref ModelTracker!M require(string message)`
   - Keep `assignBuilderModel`, `assignBuilderTracker`, and
     `ensureDefaultModelTracker` intact for now (deleted in Phase 5).

2. Add `findBuilderView` free function (`package(yguilib):`):
   ```d
   /// Resolves `registry` (falling back to `ui`) and looks up `viewName`.
   /// `registry` is allowed to be null.
   V findBuilderView(V : WidgetView)(
     UiSystem ui,
     UiRegistry registry,
     string viewName
   ) {
     return findWidgetView!V(resolveBuilderRegistry(ui, registry), viewName);
   }
   ```

3. Add unit tests in `internal/composite_view.d` covering `ModelBinding!M`
   (`isBound`, `setModel`, `setTracker`, `resolveOrCreate` with/without prior
   binding, `require`) and `findBuilderView!V` (with null and custom registry).

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
```

## Done Criteria

- `SizeOptions`, `ControlOptions.applyTooltipTo`, `ControlBase`, event/view/
  tooltip/layer helpers, `ModelBinding!M`, and `findBuilderView!V` exist and
  are covered by unit tests.
- All checks, C tests, D tests, and widget audits pass.
