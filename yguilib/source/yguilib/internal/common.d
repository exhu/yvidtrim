/**
 * common.d - Internal helpers shared across `yguilib` packages (`widget`
 * and `controls`) without exposing them as public API.
 */
module yguilib.internal.common;

import std.typecons : Nullable;
import yguilib.render.render_types : PointF, RectF;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget;
import yguilib.widgets.system : WidgetSystemContext;
import yguilib.widgets.visible : VisibleWidget;

package(yguilib):

/// Returns the topmost visible, live, `handleInput` widget at `p`, or null
/// when none matches.
Nullable!VisibleWidget hitTestTopmost(
  ref WidgetSystemContext ctx,
  PointF p
) {
  foreach_reverse (ref vw; ctx.visibleWidgets) {
    if (vw.widget is null || vw.widget.getReleased() ||
        !vw.widget.visible || !vw.widget.handleInput) {
      continue;
    }
    if (vw.containsPoint(p)) {
      return Nullable!VisibleWidget(vw);
    }
  }
  return Nullable!VisibleWidget.init;
}

/// Sums `rect.x/y` up the parent chain (the collector's absolute origin).
/// `w` is allowed to be null (returns `(0, 0)`).
PointF absOriginOf(Widget w) nothrow @safe @nogc {
  float x = 0.0f;
  float y = 0.0f;
  for (Widget p = w; p !is null; p = p.getParent()) {
    x += p.rect.x;
    y += p.rect.y;
  }
  return PointF(x, y);
}

/// Absolute content rect of `w` from the sum of ancestor rect offsets.
RectF absContentRect(Widget w) {
  assert(w !is null, "w must not be null");
  const PointF origin = absOriginOf(w);
  const RectF ca = w.getContentArea();
  return RectF(origin.x + ca.x, origin.y + ca.y, ca.width, ca.height);
}

/// Returns true if `w` has an active (input-enabled) modal `Focus`.
bool isModalRoot(const Widget w) {
  return w.components.focus !is null && w.components.focus.modalRoot &&
    isEffectivelyEnabled(w);
}

/// Returns the last active modal root in pre-order inside the visible part
/// of `w`'s subtree (`w` included), or null.
Widget lastModalRootIn(Widget w) {
  if (w.getReleased() || !w.visible) {
    return null;
  }
  Widget last = isModalRoot(w) ? w : null;
  foreach (child; w.getChildren()) {
    Widget found = lastModalRootIn(child);
    if (found !is null) {
      last = found;
    }
  }
  return last;
}

/// Returns the focus scope root for the window root `root`: the last active
/// modal root, else `root`; null when `root` is null, released or hidden.
Widget scopeRootFromRoot(Widget root) {
  if (root is null || root.getReleased() || !isEffectivelyVisible(root)) {
    return null;
  }
  Widget modal = lastModalRootIn(root);
  return modal !is null ? modal : root;
}

/// True if `w` (allowed to be null) is a live, effectively visible, active
/// modal root (e.g. the dialog layer while a dialog is shown).
bool isShownModalRoot(Widget w) {
  return w !is null && !w.getReleased() && isModalRoot(w) &&
    isEffectivelyVisible(w);
}

unittest {
  import yguilib.widgets.layout_comp : Insets, Size;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto root = fix.makeRootWithRect(RectF(10, 20, 300, 200));
  auto child = fix.makeChildWithRect(root, RectF(30, 40, 100, 50));
  child.components.size = new Size();
  child.components.size.padding = Insets(4, 6, 4, 6);
  child.handleInput = true;

  auto overlay = fix.makeChildWithRect(root, RectF(50, 50, 80, 40));
  overlay.handleInput = true;

  auto nonInput = fix.makeChildWithRect(root, RectF(30, 40, 100, 50));
  nonInput.handleInput = false;

  assert(absOriginOf(null) == PointF(0, 0));
  assert(absOriginOf(root) == PointF(10, 20));
  assert(absOriginOf(child) == PointF(40, 60));

  const RectF ca = child.getContentArea();
  assert(
    absContentRect(child) == RectF(40 + ca.x, 60 + ca.y, ca.width, ca.height)
  );

  WidgetSystemContext ctx;
  ctx.visibleWidgets = [
    VisibleWidget(child, RectF(40, 60, 100, 50), false, RectF.init),
    VisibleWidget(overlay, RectF(60, 70, 80, 40), false, RectF.init),
    VisibleWidget(nonInput, RectF(40, 60, 100, 50), false, RectF.init),
  ];

  // Topmost hittable widget wins; nonInput is skipped.
  auto h1 = hitTestTopmost(ctx, PointF(70, 80));
  assert(!h1.isNull && h1.get().widget is overlay);
  auto h2 = hitTestTopmost(ctx, PointF(45, 65));
  assert(!h2.isNull && h2.get().widget is child);
  auto h3 = hitTestTopmost(ctx, PointF(5, 5));
  assert(h3.isNull);

  // Hidden widgets are skipped.
  overlay.visible = false;
  auto h4 = hitTestTopmost(ctx, PointF(70, 80));
  assert(!h4.isNull && h4.get().widget is child);
}
