/**
 * layout_axis.d - Main/cross axis geometry shared by widget layout systems
 * and `yguilib.controls` (`Axis`), plus widget-layout axis helpers.
 */
module yguilib.widgets.internal.layout_axis;

import yguilib.render.render_types : PointF, RectF;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.layout_comp : Dimension, FlexDirection, Size,
  SizingMode;

package(yguilib):

/// Returns true if `w` takes no space in its parent: it is placed by its
/// `Anchor` or `AttachedTo`.
bool isOutOfFlow(const Widget w) nothrow @safe @nogc {
  assert(w !is null);
  return w.components.anchor !is null || w.components.attachedTo !is null;
}

/// Axis projection helper mapping main/cross layout operations to X/Y.
struct Axis {
  bool isRow = true;

  /// Creates an `Axis` from a `FlexDirection`.
  static Axis of(FlexDirection d) nothrow @safe @nogc {
    return Axis(d == FlexDirection.row);
  }

  /// Returns `p`'s coordinate along the main axis.
  float mainCoord(PointF p) const nothrow @safe @nogc {
    return isRow ? p.x : p.y;
  }

  /// Returns `p`'s coordinate along the cross axis.
  float crossCoord(PointF p) const nothrow @safe @nogc {
    return isRow ? p.y : p.x;
  }

  /// Returns `r`'s position along the main axis.
  float mainPos(RectF r) const nothrow @safe @nogc {
    return isRow ? r.x : r.y;
  }

  /// Returns `r`'s position along the cross axis.
  float crossPos(RectF r) const nothrow @safe @nogc {
    return isRow ? r.y : r.x;
  }

  /// Returns `r`'s extent along the main axis.
  float mainSize(RectF r) const nothrow @safe @nogc {
    return isRow ? r.width : r.height;
  }

  /// Returns `r`'s extent along the cross axis.
  float crossSize(RectF r) const nothrow @safe @nogc {
    return isRow ? r.height : r.width;
  }

  /// Constructs a `PointF` from main and cross coordinates.
  PointF makePoint(float main, float cross) const nothrow @safe @nogc {
    return isRow ? PointF(main, cross) : PointF(cross, main);
  }

  /// Returns a copy of `p` with its main-axis coordinate replaced by `main`.
  PointF withMainCoord(PointF p, float main) const nothrow @safe @nogc {
    return isRow ? PointF(main, p.y) : PointF(p.x, main);
  }

  /// Creates a `Size` with `fraction(1.0f)` on main axis and `auto_` on cross.
  Size fillMain() const {
    auto sz = new Size();
    if (isRow) {
      sz.width = Dimension(1.0f, SizingMode.fraction);
    } else {
      sz.height = Dimension(1.0f, SizingMode.fraction);
    }
    return sz;
  }

  /// Sets the cross-axis dimension of `sz` to `fixed(crossLen)`.
  void applyFixedCrossSize(Size sz, float crossLen) const {
    assert(sz !is null, "sz must not be null");
    if (isRow) {
      sz.height = Dimension(crossLen, SizingMode.fixed);
    } else {
      sz.width = Dimension(crossLen, SizingMode.fixed);
    }
  }

  /// Creates a `Size` filling the main axis with fixed `crossLen` on cross.
  Size fillMainFixedCross(float crossLen) const {
    auto sz = fillMain();
    applyFixedCrossSize(sz, crossLen);
    return sz;
  }
}

/// Returns child's size on main axis (width for row, height for column).
float mainSize(const Widget w, bool isRow) {
  return Axis(isRow).mainSize(w.rect);
}

/// Sets child's size on main axis (width for row, height for column).
void assignMainSize(Widget w, bool isRow, float val) {
  if (isRow) {
    w.rect.width = val;
  } else {
    w.rect.height = val;
  }
}

/// Returns child's size on cross axis (height for row, width for column).
float crossSize(const Widget w, bool isRow) {
  return Axis(isRow).crossSize(w.rect);
}

/// Sets child's size on cross axis (height for row, width for column).
void assignCrossSize(Widget w, bool isRow, float val) {
  if (isRow) {
    w.rect.height = val;
  } else {
    w.rect.width = val;
  }
}

/// Sets child's position on main axis (x for row, y for column).
void assignMainPos(Widget w, bool isRow, float val) {
  if (isRow) {
    w.rect.x = val;
  } else {
    w.rect.y = val;
  }
}

/// Sets child's position on cross axis (y for row, x for column).
void assignCrossPos(Widget w, bool isRow, float val) {
  if (isRow) {
    w.rect.y = val;
  } else {
    w.rect.x = val;
  }
}

/// Returns the child's margin-start on the main axis.
float mainMarginStart(const Widget w, bool isRow) {
  const Size sz = w.components.size;
  if (sz is null) {
    return 0.0f;
  }
  return isRow ? sz.margin.left : sz.margin.top;
}

/// Returns the child's margin-end on the main axis.
float mainMarginEnd(const Widget w, bool isRow) {
  const Size sz = w.components.size;
  if (sz is null) {
    return 0.0f;
  }
  return isRow ? sz.margin.right : sz.margin.bottom;
}

/// Returns the child's margin-start on the cross axis.
float crossMarginStart(const Widget w, bool isRow) {
  const Size sz = w.components.size;
  if (sz is null) {
    return 0.0f;
  }
  return isRow ? sz.margin.top : sz.margin.left;
}

/// Returns the child's margin-end on the cross axis.
float crossMarginEnd(const Widget w, bool isRow) {
  const Size sz = w.components.size;
  if (sz is null) {
    return 0.0f;
  }
  return isRow ? sz.margin.bottom : sz.margin.right;
}

/// Small tolerance for main-axis fit checks during flex line wrapping.
enum float wrapFitEpsilon = 1e-4f;

/// Returns size + margins on main axis (outer extent).
float mainOuterSize(const Widget w, bool isRow) {
  return mainSize(w, isRow)
    + mainMarginStart(w, isRow)
    + mainMarginEnd(w, isRow);
}

/// Base outer size on the main axis used for flex line breaking.
/// Fraction-sized children contribute their minimum constraint plus margins
/// so line breaks stay idempotent across repeated layout passes.
float wrapBaseMainOuterSize(const Widget w, bool isRow) {
  const Size sz = w.components.size;
  if (sz !is null) {
    const bool isFraction = isRow
      ? sz.width.mode == SizingMode.fraction
      : sz.height.mode == SizingMode.fraction;
    if (isFraction) {
      import std.algorithm.comparison : max;
      const float minVal = max(0.0f, isRow ? sz.minWidth : sz.minHeight);
      return minVal + mainMarginStart(w, isRow) + mainMarginEnd(w, isRow);
    }
  }
  return mainOuterSize(w, isRow);
}

/// Returns size + margins on cross axis (outer extent).
float crossOuterSize(const Widget w, bool isRow) {
  return crossSize(w, isRow)
    + crossMarginStart(w, isRow)
    + crossMarginEnd(w, isRow);
}

unittest {
  import yguilib.widgets.layout_comp : Insets;

  auto w = new Widget(1);
  w.rect = RectF(10, 20, 30, 40);

  // Row
  assert(mainSize(w, true) == 30);
  assert(crossSize(w, true) == 40);
  assignMainSize(w, true, 100);
  assignCrossSize(w, true, 200);
  assert(w.rect.width == 100);
  assert(w.rect.height == 200);

  assignMainPos(w, true, 50);
  assignCrossPos(w, true, 60);
  assert(w.rect.x == 50);
  assert(w.rect.y == 60);

  // Column
  assert(mainSize(w, false) == 200);
  assert(crossSize(w, false) == 100);
  assignMainSize(w, false, 75);
  assignCrossSize(w, false, 85);
  assert(w.rect.height == 75);
  assert(w.rect.width == 85);

  assignMainPos(w, false, 15);
  assignCrossPos(w, false, 25);
  assert(w.rect.y == 15);
  assert(w.rect.x == 25);

  // Margin tests without Size component
  assert(mainMarginStart(w, true) == 0.0f);
  assert(mainMarginEnd(w, true) == 0.0f);
  assert(crossMarginStart(w, true) == 0.0f);
  assert(crossMarginEnd(w, true) == 0.0f);
  assert(mainOuterSize(w, true) == 85.0f);
  assert(crossOuterSize(w, true) == 75.0f);

  // With Size component
  auto sz = new Size;
  sz.margin = Insets(5, 10, 15, 20); // top=5, right=10, bottom=15, left=20
  w.components.size = sz;

  // Row: main=X (left=20, right=10), cross=Y (top=5, bottom=15)
  assert(mainMarginStart(w, true) == 20.0f);
  assert(mainMarginEnd(w, true) == 10.0f);
  assert(crossMarginStart(w, true) == 5.0f);
  assert(crossMarginEnd(w, true) == 15.0f);
  assert(mainOuterSize(w, true) == 85.0f + 20.0f + 10.0f);
  assert(crossOuterSize(w, true) == 75.0f + 5.0f + 15.0f);

  // Column: main=Y (top=5, bottom=15), cross=X (left=20, right=10)
  assert(mainMarginStart(w, false) == 5.0f);
  assert(mainMarginEnd(w, false) == 15.0f);
  assert(crossMarginStart(w, false) == 20.0f);
  assert(crossMarginEnd(w, false) == 10.0f);
  assert(mainOuterSize(w, false) == 75.0f + 5.0f + 15.0f);
  assert(crossOuterSize(w, false) == 85.0f + 20.0f + 10.0f);

  // wrapBaseMainOuterSize uses minWidth/minHeight for fraction children
  sz.width = Dimension(1.0f, SizingMode.fraction);
  sz.minWidth = 30.0f;
  assert(wrapBaseMainOuterSize(w, true) == 30.0f + 20.0f + 10.0f);
  assert(wrapBaseMainOuterSize(w, false) == 75.0f + 5.0f + 15.0f);
}

unittest {
  const Axis row = Axis.of(FlexDirection.row);
  assert(row.isRow);
  const PointF p = PointF(12.0f, 34.0f);
  const RectF r = RectF(10.0f, 20.0f, 100.0f, 50.0f);

  assert(row.mainCoord(p) == 12.0f);
  assert(row.crossCoord(p) == 34.0f);
  assert(row.mainPos(r) == 10.0f);
  assert(row.crossPos(r) == 20.0f);
  assert(row.mainSize(r) == 100.0f);
  assert(row.crossSize(r) == 50.0f);
  assert(row.makePoint(5.0f, 9.0f) == PointF(5.0f, 9.0f));
  assert(row.withMainCoord(p, 99.0f) == PointF(99.0f, 34.0f));

  const Size rowFill = row.fillMain();
  assert(rowFill.width.mode == SizingMode.fraction);
  assert(rowFill.width.value == 1.0f);
  assert(rowFill.height.mode == SizingMode.auto_);

  const Size rowFixedCross = row.fillMainFixedCross(16.0f);
  assert(rowFixedCross.width.mode == SizingMode.fraction);
  assert(rowFixedCross.height.mode == SizingMode.fixed);
  assert(rowFixedCross.height.value == 16.0f);

  const Axis col = Axis.of(FlexDirection.column);
  assert(!col.isRow);
  assert(col.mainCoord(p) == 34.0f);
  assert(col.crossCoord(p) == 12.0f);
  assert(col.mainPos(r) == 20.0f);
  assert(col.crossPos(r) == 10.0f);
  assert(col.mainSize(r) == 50.0f);
  assert(col.crossSize(r) == 100.0f);
  assert(col.makePoint(5.0f, 9.0f) == PointF(9.0f, 5.0f));
  assert(col.withMainCoord(p, 99.0f) == PointF(12.0f, 99.0f));

  const Size colFill = col.fillMain();
  assert(colFill.height.mode == SizingMode.fraction);
  assert(colFill.height.value == 1.0f);
  assert(colFill.width.mode == SizingMode.auto_);

  const Size colFixedCross = col.fillMainFixedCross(18.0f);
  assert(colFixedCross.height.mode == SizingMode.fraction);
  assert(colFixedCross.width.mode == SizingMode.fixed);
  assert(colFixedCross.width.value == 18.0f);
}
