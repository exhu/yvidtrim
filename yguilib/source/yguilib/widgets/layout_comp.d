/// Layout components for the CSS-inspired flexbox-lite engine.
///
/// Provides the type vocabulary for the four-phase layout model
/// described in `documentation/css_layout_essentials_for_a_c_gui_library.md`:
///   Phase 1 - Insets & Constraints (Insets, Dimension, min/max)
///   Phase 2 - Direction & Spacing (FlexDirection, gap)
///   Phase 3 - Sizing Modes (SizingMode: auto_, fixed, fraction)
///   Phase 4 - Alignment (JustifyContent, AlignItems)
module yguilib.widgets.layout_comp;
import std.typecons : Nullable;
import yguilib.render.render_types : RectF;
import yguilib.widgets.widget;

/// How a single dimension (width or height) is sized.
///
/// Every widget dimension should be one of these three modes
/// rather than a bare pixel value, so the layout engine can
/// distinguish between content-driven, explicit, and flexible
/// sizing during the measure/arrange passes.
enum SizingMode {
  /// Measured from content (intrinsic). The layout engine
  /// queries the widget's content (text extents, icon size, etc.)
  /// to determine the natural size.
  /// For FlexContainer it's sum of children sizes in FlexDirection,
  /// and max for cross axis. If there're no children, then
  /// text or other content/visible component size.
  auto_,
  /// Explicit value in logical points.
  /// Final pixel size = `value * dpiScale`.
  fixed,
  /// Absorbs remaining free space on the container's axis.
  /// The `value` field acts as a flex-grow weight: widgets with
  /// equal `value` share leftover space equally.
  fraction,
}

/// A dimension value paired with its sizing mode.
///
/// Used for width, height, minWidth, maxWidth, etc.
/// When `mode` is `auto_`, `value` is ignored by the engine.
struct Dimension {
  float value = 0;
  SizingMode mode = SizingMode.auto_;
}

struct Insets {
  float top = 0;
  float right = 0;
  float bottom = 0;
  float left = 0;

  static Insets all(float val) {
    return Insets(val, val, val, val);
  }

  static Insets vh(float vertical, float horizontal) {
    return Insets(vertical, horizontal, vertical, horizontal);
  }

  static Insets horizontal(float val) {
    return Insets(0, val, 0, val);
  }

  static Insets vertical(float val) {
    return Insets(val, 0, val, 0);
  }

  Insets withTop(float val) const {
    Insets res = this;
    res.top = val;
    return res;
  }

  Insets withRight(float val) const {
    Insets res = this;
    res.right = val;
    return res;
  }

  Insets withBottom(float val) const {
    Insets res = this;
    res.bottom = val;
    return res;
  }

  Insets withLeft(float val) const {
    Insets res = this;
    res.left = val;
    return res;
  }
}

/// Direction a flex container lays out its children along the
/// main axis. The cross axis is always perpendicular.
enum FlexDirection {
  /// Children flow left-to-right (main = X, cross = Y).
  row,
  /// Children flow top-to-bottom (main = Y, cross = X).
  column,
}

/// Distribution of children along the main axis.
enum JustifyContent {
  /// Pack children at the start of the main axis.
  start,
  /// Push children to the far end of the main axis.
  end,
  /// Center children along the main axis.
  center,
  /// Pin first/last children to container edges; distribute
  /// remaining space evenly between interior children.
  spaceBetween,
}

/// Alignment of children along the cross axis.
enum AlignItems {
  /// Pin children to the start of the cross axis.
  start,
  /// Pin children to the end of the cross axis.
  end,
  /// Center children along the cross axis.
  center,
  /// Stretch children to fill the container's cross-axis
  /// extent. This is the default behaviour.
  stretch,
}

/// Whether a flex container wraps overflowing children onto additional lines.
enum FlexWrap {
  /// Single line; children may overflow the container's main axis (default).
  nowrap,
  /// Children exceeding the container's main axis wrap onto new lines along
  /// the cross axis.
  wrap,
}

/// Flex container component (CSS `display: flex`).
///
/// Attach to a `Widget` to make it lay out its children
/// according to the flexbox-lite model. A container without
/// this component uses no automatic layout.
class FlexContainer : WidgetComponent {
  this() {}

  FlexContainer withDirection(FlexDirection direction) {
    this.direction = direction;
    return this;
  }

  FlexContainer withGap(float gap) {
    this.gap = gap;
    return this;
  }

  FlexContainer withJustify(JustifyContent justify) {
    this.justify = justify;
    return this;
  }

  FlexContainer withAlign(AlignItems align_) {
    this.alignItems = align_;
    return this;
  }

  FlexContainer withWrap(FlexWrap wrap) {
    this.wrap = wrap;
    return this;
  }

  FlexContainer withCrossGap(float crossGap) {
    import std.typecons : nullable;
    this.crossGap = nullable(crossGap);
    return this;
  }

  /// Spacing between wrapped lines along the cross axis.
  /// Falls back to `gap` when `crossGap` is not explicitly set.
  float effectiveCrossGap() const nothrow @safe @nogc {
    return crossGap.isNull ? gap : crossGap.get();
  }

  static FlexContainer row(float gap) {
    return new FlexContainer()
      .withDirection(FlexDirection.row)
      .withGap(gap);
  }

  static FlexContainer column(float gap) {
    return new FlexContainer()
      .withDirection(FlexDirection.column)
      .withGap(gap);
  }

  // -- Phase 2: Direction & Spacing --

  /// Main axis direction for child flow.
  FlexDirection direction = FlexDirection.row;
  /// Spacing between children along the main axis, in logical
  /// points. Replaces per-child margin hacks.
  float gap = 0;

  // -- Phase 4: Alignment --

  /// How children are distributed along the main axis.
  JustifyContent justify = JustifyContent.start;
  /// How children are aligned along the cross axis.
  AlignItems alignItems = AlignItems.stretch;
  /// Whether overflowing children wrap onto additional cross-axis lines.
  FlexWrap wrap = FlexWrap.nowrap;
  /// Optional spacing between wrapped lines along the cross axis.
  /// When null, `gap` is used for both axes.
  Nullable!float crossGap;
}

/// Sizing component carrying a widget's own dimensional style.
///
/// Holds explicit width/height plus min/max constraints
/// (Phase 1 & 3).  Every widget that participates in
/// layout should carry this component.
class Size : WidgetComponent {
  this() {}

  Size withPadding(Insets insets) {
    this.padding = insets;
    return this;
  }

  Size withMargin(Insets insets) {
    this.margin = insets;
    return this;
  }

  Size withMinSize(float minW, float minH) {
    this.minWidth = minW;
    this.minHeight = minH;
    return this;
  }

  Size withMaxSize(float maxW, float maxH) {
    this.maxWidth = maxW;
    this.maxHeight = maxH;
    return this;
  }

  static Size fixed(float w, float h) {
    auto sz = new Size();
    sz.width = Dimension(w, SizingMode.fixed);
    sz.height = Dimension(h, SizingMode.fixed);
    return sz;
  }

  static Size autoSize() {
    auto sz = new Size();
    sz.width = Dimension(0, SizingMode.auto_);
    sz.height = Dimension(0, SizingMode.auto_);
    return sz;
  }

  static Size fraction(float wFr, float hFr) {
    auto sz = new Size();
    sz.width = Dimension(
      wFr,
      wFr > 0.0f ? SizingMode.fraction : SizingMode.auto_
    );
    sz.height = Dimension(
      hFr,
      hFr > 0.0f ? SizingMode.fraction : SizingMode.auto_
    );
    return sz;
  }

  // -- Phase 3: Sizing Modes --

  /// Desired width of the widget.
  Dimension width;
  /// Desired height of the widget.
  Dimension height;

  // -- Phase 1: Size Bounds --

  /// Minimum width constraint (logical points). Zero means
  /// unconstrained.
  float minWidth = 0;
  /// Maximum width constraint (logical points).
  /// `float.infinity` means unconstrained.
  float maxWidth = float.infinity;
  /// Minimum height constraint (logical points). Zero means
  /// unconstrained.
  float minHeight = 0;
  /// Maximum height constraint (logical points).
  /// `float.infinity` means unconstrained.
  float maxHeight = float.infinity;

  // -- Phase 1: Insets --

  /// Inner insets — shrinks the content area for children.
  /// Note: Border component also affects, i.e. children/content area is what
  /// left after (padding + border.width)
  Insets padding;

  /// Outer clearance from sibling widgets (applied by the parent
  /// flex container during arrangement).
  Insets margin;
}

/// Anchors a widget against its parent's content bounds.
///
/// Out-of-flow: ignored by parent `FlexContainer` flow and positioned
/// relative to the parent's content area (deducting border and padding).
class Anchor : WidgetComponent {
  this() {}

  Anchor withRight(float right) {
    import std.typecons : nullable;
    this.right = nullable(right);
    return this;
  }

  Anchor withBottom(float bottom) {
    import std.typecons : nullable;
    this.bottom = nullable(bottom);
    return this;
  }

  Anchor withLeft(float left) {
    import std.typecons : nullable;
    this.left = nullable(left);
    return this;
  }

  Anchor withTop(float top) {
    import std.typecons : nullable;
    this.top = nullable(top);
    return this;
  }

  /// Offset from parent's left content edge in logical points.
  Nullable!float left;
  /// Offset from parent's top content edge in logical points.
  Nullable!float top;
  /// Offset from parent's right content edge in logical points.
  Nullable!float right;
  /// Offset from parent's bottom content edge in logical points.
  Nullable!float bottom;
}

/**
 * Per-axis sizing override accumulator for fluent control builders.
 *
 * Tracks width, height, min/max constraints, and an optional custom `Size`
 * independently so setting one axis (e.g. `.fractionWidth(1.0f)`) keeps the
 * builder's default sizing on the other axis.
 */
struct BuilderSizeSpec {
  /// Returns `Dimension(v, SizingMode.fixed)` when `v > 0`, else `auto_`.
  static Dimension fixedOrAuto(float v) nothrow @safe @nogc {
    return v > 0.0f
      ? Dimension(v, SizingMode.fixed)
      : Dimension(0.0f, SizingMode.auto_);
  }

  /// Applies positive fixed dimensions of `sz` to `r` (matching
  /// `WidgetBuilder.fixedWidth`/`fixedHeight`). `sz` is allowed to be null
  /// (returns `r` unchanged).
  static RectF resolveInitialRect(RectF r, const Size sz) nothrow @safe @nogc {
    if (sz is null) {
      return r;
    }
    if (sz.width.mode == SizingMode.fixed && sz.width.value > 0.0f) {
      r.width = sz.width.value;
    }
    if (sz.height.mode == SizingMode.fixed && sz.height.value > 0.0f) {
      r.height = sz.height.value;
    }
    return r;
  }

  /// Replaces the size specification with `sz` (`sz` must not be null).
  void setCustom(Size sz) {
    assert(sz !is null, "sz must not be null");
    fCustom = sz;
    fWidth.nullify();
    fHeight.nullify();
    fMinWidth.nullify();
    fMinHeight.nullify();
    fMaxWidth.nullify();
    fMaxHeight.nullify();
  }

  void setFixedSize(float w, float h) {
    fWidth = Dimension(w, SizingMode.fixed);
    fHeight = Dimension(h, SizingMode.fixed);
  }

  void setFixedWidth(float w) {
    fWidth = Dimension(w, SizingMode.fixed);
  }

  void setFixedHeight(float h) {
    fHeight = Dimension(h, SizingMode.fixed);
  }

  void setAutoSize() {
    fWidth = Dimension(0.0f, SizingMode.auto_);
    fHeight = Dimension(0.0f, SizingMode.auto_);
  }

  void setAutoWidth() {
    fWidth = Dimension(0.0f, SizingMode.auto_);
  }

  void setAutoHeight() {
    fHeight = Dimension(0.0f, SizingMode.auto_);
  }

  void setFractionWidth(float wFr) {
    fWidth = Dimension(wFr, SizingMode.fraction);
  }

  void setFractionHeight(float hFr) {
    fHeight = Dimension(hFr, SizingMode.fraction);
  }

  void setMinWidth(float minW) {
    fMinWidth = minW;
  }

  void setMinHeight(float minH) {
    fMinHeight = minH;
  }

  void setMaxWidth(float maxW) {
    fMaxWidth = maxW;
  }

  void setMaxHeight(float maxH) {
    fMaxHeight = maxH;
  }

  /// True when a custom `Size` component was supplied via `setCustom`.
  bool hasCustomSize() const nothrow @safe @nogc {
    return fCustom !is null;
  }

  /// True when an explicit `minWidth` override was set.
  bool hasMinWidth() const nothrow @safe @nogc {
    return !fMinWidth.isNull;
  }

  /**
   * Produces the final `Size` component using `defaultWidth` and
   * `defaultHeight` for any unspecified axes. Preserves object identity when
   * `setCustom` was used.
   */
  Size resolve(Dimension defaultWidth, Dimension defaultHeight) {
    Size sz = fCustom !is null ? fCustom : new Size();
    if (fCustom is null) {
      sz.width = fWidth.isNull ? defaultWidth : fWidth.get;
      sz.height = fHeight.isNull ? defaultHeight : fHeight.get;
    } else {
      if (!fWidth.isNull) {
        sz.width = fWidth.get;
      }
      if (!fHeight.isNull) {
        sz.height = fHeight.get;
      }
    }
    if (!fMinWidth.isNull) {
      sz.minWidth = fMinWidth.get;
    }
    if (!fMinHeight.isNull) {
      sz.minHeight = fMinHeight.get;
    }
    if (!fMaxWidth.isNull) {
      sz.maxWidth = fMaxWidth.get;
    }
    if (!fMaxHeight.isNull) {
      sz.maxHeight = fMaxHeight.get;
    }
    return sz;
  }

private:
  Size fCustom;
  Nullable!Dimension fWidth;
  Nullable!Dimension fHeight;
  Nullable!float fMinWidth;
  Nullable!float fMinHeight;
  Nullable!float fMaxWidth;
  Nullable!float fMaxHeight;
}

/**
 * Mixin adding standard fluent sizing methods (`.size`, `.fixedSize`,
 * `.fixedWidth`, `.fixedHeight`, `.autoSize`, `.autoWidth`, `.autoHeight`,
 * `.fractionWidth`, `.fractionHeight`, `.minWidth`, `.minHeight`, `.maxWidth`,
 * `.maxHeight`) backed by `BuilderSizeSpec fSizeSpec` to a builder struct
 * `Self`.
 */
mixin template FluentBuilderSizing(Self) {
  /// Sets a custom `Size` component (`sz` must not be null).
  ref Self size(Size sz) return {
    fSizeSpec.setCustom(sz);
    return this;
  }

  /// Sets a fixed `w` x `h` size.
  ref Self fixedSize(float w, float h) return {
    fSizeSpec.setFixedSize(w, h);
    return this;
  }

  /// Sets width in fixed sizing mode.
  ref Self fixedWidth(float w) return {
    fSizeSpec.setFixedWidth(w);
    return this;
  }

  /// Sets height in fixed sizing mode.
  ref Self fixedHeight(float h) return {
    fSizeSpec.setFixedHeight(h);
    return this;
  }

  /// Sizes both width and height to content.
  ref Self autoSize() return {
    fSizeSpec.setAutoSize();
    return this;
  }

  /// Sizes width to content.
  ref Self autoWidth() return {
    fSizeSpec.setAutoWidth();
    return this;
  }

  /// Sizes height to content.
  ref Self autoHeight() return {
    fSizeSpec.setAutoHeight();
    return this;
  }

  /// Sets width in fraction sizing mode with flex-grow weight `wFr`.
  ref Self fractionWidth(float wFr) return {
    fSizeSpec.setFractionWidth(wFr);
    return this;
  }

  /// Sets height in fraction sizing mode with flex-grow weight `hFr`.
  ref Self fractionHeight(float hFr) return {
    fSizeSpec.setFractionHeight(hFr);
    return this;
  }

  /// Sets the minimum width constraint.
  ref Self minWidth(float minW) return {
    fSizeSpec.setMinWidth(minW);
    return this;
  }

  /// Sets the minimum height constraint.
  ref Self minHeight(float minH) return {
    fSizeSpec.setMinHeight(minH);
    return this;
  }

  /// Sets the maximum width constraint.
  ref Self maxWidth(float maxW) return {
    fSizeSpec.setMaxWidth(maxW);
    return this;
  }

  /// Sets the maximum height constraint.
  ref Self maxHeight(float maxH) return {
    fSizeSpec.setMaxHeight(maxH);
    return this;
  }

private:
  import yguilib.widgets.layout_comp : BuilderSizeSpec, Size;

  BuilderSizeSpec fSizeSpec;
}

unittest {
  // Insets constructors
  const Insets i1 = Insets.all(8.0f);
  assert(i1.top == 8.0f && i1.right == 8.0f && i1.bottom == 8.0f &&
    i1.left == 8.0f);

  const Insets i2 = Insets.vh(6.0f, 12.0f);
  assert(i2.top == 6.0f && i2.bottom == 6.0f);
  assert(i2.left == 12.0f && i2.right == 12.0f);

  const Insets i3 = Insets(5.0f, 10.0f, 15.0f, 20.0f);
  assert(i3.top == 5.0f && i3.right == 10.0f && i3.bottom == 15.0f &&
    i3.left == 20.0f);

  const Insets i4 = Insets.horizontal(10.0f)
    .withTop(14.0f)
    .withBottom(15.0f);
  assert(i4.left == 10.0f && i4.right == 10.0f);
  assert(i4.top == 14.0f && i4.bottom == 15.0f);

  const Insets i5 = Insets.vertical(8.0f)
    .withLeft(4.0f)
    .withRight(12.0f);
  assert(i5.top == 8.0f && i5.bottom == 8.0f);
  assert(i5.left == 4.0f && i5.right == 12.0f);

  // FlexContainer builder
  auto fc = FlexContainer.row(8.0f)
    .withJustify(JustifyContent.center)
    .withAlign(AlignItems.stretch);
  assert(fc.direction == FlexDirection.row);
  assert(fc.gap == 8.0f);
  assert(fc.justify == JustifyContent.center);
  assert(fc.alignItems == AlignItems.stretch);
  assert(fc.wrap == FlexWrap.nowrap);
  assert(fc.crossGap.isNull);
  assert(fc.effectiveCrossGap() == 8.0f);

  fc.withWrap(FlexWrap.wrap).withCrossGap(12.0f);
  assert(fc.wrap == FlexWrap.wrap);
  assert(!fc.crossGap.isNull && fc.crossGap.get() == 12.0f);
  assert(fc.effectiveCrossGap() == 12.0f);

  // Size builder & factories
  auto szFixed = Size.fixed(100.0f, 50.0f)
    .withPadding(Insets.all(4.0f))
    .withMargin(Insets.all(2.0f))
    .withMinSize(80.0f, 0.0f)
    .withMaxSize(200.0f, float.infinity);
  assert(szFixed.width.mode == SizingMode.fixed);
  assert(szFixed.width.value == 100.0f);
  assert(szFixed.padding.top == 4.0f);
  assert(szFixed.margin.left == 2.0f);
  assert(szFixed.minWidth == 80.0f);
  assert(szFixed.maxWidth == 200.0f);

  auto szAuto = Size.autoSize();
  assert(szAuto.width.mode == SizingMode.auto_);

  auto szFrac = Size.fraction(1.0f, 0.0f);
  assert(szFrac.width.mode == SizingMode.fraction);
  assert(szFrac.height.mode == SizingMode.auto_);

  auto szFracY = Size.fraction(0.0f, 1.0f);
  assert(szFracY.width.mode == SizingMode.auto_);
  assert(szFracY.height.mode == SizingMode.fraction);

  // Anchor builder
  auto anch = new Anchor()
    .withLeft(5.0f)
    .withTop(10.0f)
    .withRight(15.0f)
    .withBottom(20.0f);
  assert(!anch.left.isNull && anch.left.get == 5.0f);
  assert(!anch.right.isNull && anch.right.get == 15.0f);
  assert(!anch.bottom.isNull && anch.bottom.get == 20.0f);

  // BuilderSizeSpec: defaults, partial axis override, constraints, custom Size
  BuilderSizeSpec defSpec;
  Size defSz = defSpec.resolve(
    BuilderSizeSpec.fixedOrAuto(120.0f),
    BuilderSizeSpec.fixedOrAuto(0.0f)
  );
  assert(defSz.width.mode == SizingMode.fixed && defSz.width.value == 120.0f);
  assert(defSz.height.mode == SizingMode.auto_);

  BuilderSizeSpec partialSpec;
  partialSpec.setFractionWidth(1.0f);
  partialSpec.setMinWidth(10.0f);
  partialSpec.setMaxHeight(200.0f);
  Size partialSz = partialSpec.resolve(
    Dimension(80.0f, SizingMode.fixed),
    Dimension(28.0f, SizingMode.fixed)
  );
  assert(partialSz.width.mode == SizingMode.fraction);
  assert(partialSz.width.value == 1.0f);
  assert(partialSz.height.mode == SizingMode.fixed);
  assert(partialSz.height.value == 28.0f);
  assert(partialSz.minWidth == 10.0f);
  assert(partialSz.maxHeight == 200.0f);

  Size custom = Size.fixed(50.0f, 30.0f);
  BuilderSizeSpec customSpec;
  customSpec.setCustom(custom);
  customSpec.setMinHeight(12.0f);
  Size resolvedCustom = customSpec.resolve(
    Dimension(0.0f, SizingMode.auto_),
    Dimension(0.0f, SizingMode.auto_)
  );
  assert(resolvedCustom is custom);
  assert(resolvedCustom.width.value == 50.0f);
  assert(resolvedCustom.minHeight == 12.0f);

  const RectF initR = BuilderSizeSpec.resolveInitialRect(
    RectF(5, 6, 0, 0),
    partialSz
  );
  assert(initR == RectF(5, 6, 0, 28.0f));

  const RectF initNanR = BuilderSizeSpec.resolveInitialRect(
    RectF.init,
    partialSz
  );
  assert(initNanR.height == 28.0f);
}
