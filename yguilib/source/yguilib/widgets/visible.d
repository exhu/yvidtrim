module yguilib.widgets.visible;

import yguilib.render.render_types : PointF, RectF;
import yguilib.widgets.widget : Widget;

/// Represents a visible widget in pre-order (root-to-leaf, back-to-front)
/// traversal along with its resolved screen-space rectangle and active
/// ancestor clip rectangle.
struct VisibleWidget {
  Widget widget;
  RectF absRect;
  bool hasClip;
  RectF clipRect;

  /// Returns true if `p` is inside `absRect` and (when `hasClip` is true)
  /// inside `clipRect`.
  bool containsPoint(in PointF p) const {
    if (hasClip && !clipRect.contains(p)) {
      return false;
    }
    return absRect.contains(p);
  }
}

/// Contiguous slice of visible widgets in pre-order (root-to-leaf).
alias VisibleWidgets = VisibleWidget[];

unittest {
  auto base = new Widget(1);
  // VisibleWidget.containsPoint
  auto vwUnclipped = VisibleWidget(
    base, RectF(10, 10, 50, 50), false, RectF()
  );
  assert(vwUnclipped.containsPoint(PointF(10, 10)));
  assert(vwUnclipped.containsPoint(PointF(59, 59)));
  assert(!vwUnclipped.containsPoint(PointF(60, 10)));

  auto vwClipped = VisibleWidget(
    base, RectF(10, 10, 50, 50), true, RectF(20, 20, 15, 15)
  );
  assert(vwClipped.containsPoint(PointF(25, 25)));
  assert(!vwClipped.containsPoint(PointF(15, 15)));
  assert(!vwClipped.containsPoint(PointF(40, 40)));
}
