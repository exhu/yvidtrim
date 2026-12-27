/// Layout components for the CSS-inspired flexbox-lite engine.
///
/// Provides the type vocabulary for the four-phase layout model
/// described in
/// `documentation/archive/css_layout_essentials_for_a_c_gui_library.md`:
///   Phase 1 - Insets & Constraints (Insets, Dimension, min/max)
///   Phase 2 - Direction & Spacing (FlexDirection, gap)
///   Phase 3 - Sizing Modes (SizingMode: auto_, fixed, fraction)
///   Phase 4 - Alignment (JustifyContent, AlignItems)
module yguilib.widgets.layout_comp;
import std.typecons : Nullable;
import yguilib.render.render_types : PointF;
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

/// Names a widget as a target of `AttachedTo`.
class AttachId : WidgetComponent {
  this(string name) {
    this.name = name;
  }

  /// Should be unique among the visible widgets: the first match in tree
  /// order is used.
  string name;
}

/**
 * Places the widget over the widget whose `AttachId.name` is `target`,
 * anywhere in the same window: `pivot` of this widget is put on `targetPoint`
 * of the target. Only the position is set; the size comes from `Size` or
 * `Anchor` as usual.
 *
 * Out-of-flow: takes no space in the parent, like an `Anchor` widget. While no
 * target is shown, the widget and its children are neither painted nor hit;
 * `Widget.visible` is not changed.
 *
 * The target may be attached too, if it comes earlier in the tree. The widget
 * itself, its descendants and attached widgets later in the tree (with their
 * descendants) are not used as targets.
 */
class AttachedTo : WidgetComponent {
  this(string target) {
    this.target = target;
  }

  AttachedTo withPivot(PointF pivot) {
    this.pivot = pivot;
    return this;
  }

  AttachedTo withTargetPoint(PointF targetPoint) {
    this.targetPoint = targetPoint;
    return this;
  }

  AttachedTo withKeepInParent(bool keepInParent) {
    this.keepInParent = keepInParent;
    return this;
  }

  /// `AttachId.name` of the target.
  string target;
  /// Point of this widget: (0, 0) is its left top corner, (1, 1) the right
  /// bottom one. Values outside 0..1 leave a gap.
  PointF pivot = PointF(0.5f, 0.5f);
  /// Point of the target that `pivot` is put on, in the same units.
  PointF targetPoint = PointF(0.5f, 0.5f);
  /// Shifts the widget to stay in the content area of its parent. One that is
  /// larger than the area is aligned to its left or top edge.
  bool keepInParent = false;

package(yguilib):
  /// The last layout found the target. Written by `AttachSystem`.
  bool isResolved = false;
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

  // AttachedTo: centers by default
  auto attached = new AttachedTo("playButton");
  assert(attached.target == "playButton");
  assert(attached.pivot == PointF(0.5f, 0.5f));
  assert(attached.targetPoint == PointF(0.5f, 0.5f));
  assert(!attached.keepInParent && !attached.isResolved);
  attached.withPivot(PointF(0, 1))
    .withTargetPoint(PointF(1, 0))
    .withKeepInParent(true);
  assert(attached.pivot == PointF(0, 1));
  assert(attached.targetPoint == PointF(1, 0));
  assert(attached.keepInParent);
}
