/**
 * Top-right animated busy spinner pill displayed over the video viewport
 * while a seek or scrub frame decode is pending.
 */
module yvidtrim.uitree.busy_indicator;

import std.math : fmod, isFinite, PI;
import yguilib.render.renderer : Renderer;
import yguilib.render.canvas : Canvas;
import yguilib.render.path2d : Path2d;
import yguilib.render.canvas_types : LineCap, StrokeStyle;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.builder : WidgetBuilder;
import yvidtrim.uitree.theme : videoBadgeBg, videoBadgeBorder;

/// Angular velocity of the busy spinner arc in radians per second (1.25 rev/s).
enum float busyAngularSpeedRad = cast(float)(2.5 * PI);

/// Full circle in radians.
enum float twoPiRad = cast(float)(2.0 * PI);

/// Sweep angle of the active spinner arc (~105 degrees).
enum float busyArcSweepRad = cast(float)(PI * 7.0 / 12.0);

/// Mutable animation state drawn by the busy indicator `CustomDraw` layer.
final class BusyIndicatorState {
  float angleRad = 0.0f;
}

/// Constructed widget handles for the video busy indicator overlay.
struct BusyIndicatorWidgets {
  Widget root;
  BusyIndicatorState state;
}

/**
 * Builds a small 26x26 rounded pill anchored to the top-right corner of
 * `parent`, matching the height, inset, and translucent styling of `hudBadge`.
 *
 * `parent` is `@nullable` for isolated headless unit tests.
 */
BusyIndicatorWidgets buildBusyIndicator(UiSystem ui, Widget parent) {
  assert(ui !is null, "UiSystem must not be null");

  auto state = new BusyIndicatorState();
  auto drawPath = new Path2d();

  auto root = WidgetBuilder.make(ui)
    .parent(parent)
    .name("busyIndicator")
    .rect(RectF(0, 0, 26, 26))
    .fixedSize(26.0f, 26.0f)
    .anchorRight(12.0f)
    .anchorTop(12.0f)
    .roundBg(videoBadgeBg)
    .bgRadius(5.0f)
    .border(videoBadgeBorder)
    .borderWidth(1.0f)
    .visible(false)
    .onDraw((Renderer r, in Widget w) {
      drawBusySpinner(r, w, state, drawPath);
    })
    .build();

  return BusyIndicatorWidgets(root, state);
}

/// Advances the spinner phase angle by `dtSec` seconds, wrapped to `[0, 2*PI)`.
void advanceBusyAngle(BusyIndicatorState state, float dtSec) {
  assert(state !is null, "state must not be null");
  if (!isFinite(dtSec) || dtSec <= 0.0f) {
    return;
  }
  const float next = state.angleRad + dtSec * busyAngularSpeedRad;
  state.angleRad = isFinite(next) ? fmod(next, twoPiRad) : 0.0f;
}

private:

void drawBusySpinner(
  Renderer r,
  in Widget widget,
  const BusyIndicatorState state,
  Path2d drawPath
) {
  if (r is null || state is null || drawPath is null) {
    return;
  }
  Canvas c = r.getCanvas();
  if (c is null) {
    return;
  }
  const RectF area = widget.getContentArea();
  const float minDim = area.width < area.height ? area.width : area.height;
  const float radius = minDim * 0.5f - 6.0f;
  if (radius < 2.0f) {
    return;
  }
  const PointF center = PointF(area.width * 0.5f, area.height * 0.5f);

  c.setLineWidth(2.2f);
  c.setLineCap(LineCap.round);

  drawPath.clear();
  drawPath.arc(center, radius, 0.0f, twoPiRad, false);
  c.setStrokeStyle(StrokeStyle.solid(ColorF(0.95f, 0.97f, 1.0f, 0.22f)));
  c.stroke(drawPath);

  drawPath.clear();
  drawPath.arc(
    center, radius, state.angleRad, state.angleRad + busyArcSweepRad, false
  );
  c.setStrokeStyle(StrokeStyle.solid(ColorF(0.95f, 0.97f, 1.0f, 0.95f)));
  c.stroke(drawPath);
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.layout_comp : SizingMode;

  auto ui = makeHeadlessUiSystem();
  auto bi = buildBusyIndicator(ui, null);

  assert(bi.root !is null);
  assert(bi.state !is null);
  assert(bi.root.name == "busyIndicator");
  assert(!bi.root.visible);
  assert(!bi.root.handleInput);
  assert(bi.root.components.focus is null);
  assert(bi.root.components.customDraw !is null);
  assert(bi.root.components.size !is null);
  assert(bi.root.components.size.width.mode == SizingMode.fixed);
  assert(bi.root.components.size.width.value == 26.0f);
  assert(bi.root.components.size.height.mode == SizingMode.fixed);
  assert(bi.root.components.size.height.value == 26.0f);
  assert(bi.root.components.anchor !is null);
  assert(!bi.root.components.anchor.right.isNull);
  assert(bi.root.components.anchor.right.get == 12.0f);
  assert(!bi.root.components.anchor.top.isNull);
  assert(bi.root.components.anchor.top.get == 12.0f);

  // Angle advancement ignores non-positive/NaN dt and wraps modulo 2*PI.
  advanceBusyAngle(bi.state, 0.0f);
  advanceBusyAngle(bi.state, -0.5f);
  advanceBusyAngle(bi.state, float.nan);
  assert(bi.state.angleRad == 0.0f);

  advanceBusyAngle(bi.state, 0.1f);
  assert(bi.state.angleRad > 0.0f && bi.state.angleRad < twoPiRad);

  advanceBusyAngle(bi.state, 10.0f);
  assert(bi.state.angleRad >= 0.0f && bi.state.angleRad < twoPiRad);
}
