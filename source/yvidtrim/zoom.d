/**
 * Pure zoom and pan math of the video viewport. Scales are physical screen
 * pixels per video display pixel (1 = 100%); positions, sizes and deltas are
 * logical units local to the viewport.
 */
module yvidtrim.zoom;

import std.math : ceil, floor, log2, pow;
import yguilib.render.render_types : PointF, RectF;
import yguilib.widgets.video_comp : videoRectFromArea, VideoFit,
  VideoPlacement;
import yvidtrim.media.geometry : PixelAspect;

/// Thickness of the pan scrollbars.
enum float zoomBarSize = 16.0f;

/// Largest scale.
enum float maxZoomScale = 32.0f;

/// What the user chose: fit the window, or a fixed scale and pan point.
struct ZoomState {
  /// Stretch or shrink to the viewport; `scale` and `center` are unused.
  bool fit = true;
  float scale = 1.0f;
  /// Video point (0..1) shown at the middle of the video area.
  PointF center = PointF(0.5f, 0.5f);
}

/// The sizes the zoom math depends on.
struct ZoomGeometry {
  /// Size of the whole viewport.
  PointF viewport = PointF(0.0f, 0.0f);
  /// Video display size in square source pixels.
  PointF display = PointF(0.0f, 0.0f);
  /// Physical pixels per logical unit.
  float pixelScaling = 1.0f;

  /// True when both the viewport and the video have a size.
  bool isValid() const pure nothrow @nogc @safe {
    return viewport.x > 0 && viewport.y > 0 && display.x > 0
      && display.y > 0 && pixelScaling > 0;
  }
}

/// The geometry of a `width` x `height` video with pixel shape `sar`.
ZoomGeometry makeZoomGeometry(
  PointF viewport, int width, int height, PixelAspect sar, float pixelScaling
) pure nothrow @nogc @safe {
  return ZoomGeometry(
    viewport, PointF(width * sar.ratio(), height), pixelScaling
  );
}

/// Which scrollbars are needed and the area left for the video.
struct ScrollLayout {
  bool barX;
  bool barY;
  PointF area = PointF(0.0f, 0.0f);
}

/// Axis of a pan scrollbar.
enum PanAxis {
  x,
  y,
}

/// Scroll position of one axis, for a scrollbar.
struct PanRange {
  float offset = 0.0f;
  /// Largest offset; 0 when the axis fits.
  float maxOffset = 0.0f;
  /// Visible length.
  float visible = 0.0f;
}

/// Scale at which the whole video just fits the viewport.
float fitScale(in ZoomGeometry g) pure nothrow @nogc @safe {
  if (!g.isValid()) {
    return 1.0f;
  }
  const float sx = g.viewport.x / g.display.x;
  const float sy = g.viewport.y / g.display.y;
  return (sx <= sy ? sx : sy) * g.pixelScaling;
}

/// The scale the video is shown at.
float effectiveScale(
  in ZoomState s, in ZoomGeometry g
) pure nothrow @nogc @safe {
  return s.fit ? fitScale(g) : s.scale;
}

/// `scale` limited to the zoom range, which reaches down to the fit scale.
float clampZoomScale(
  float scale, in ZoomGeometry g
) pure nothrow @nogc @safe {
  const float fit = fitScale(g);
  const float low = fit < 0.1f ? fit : 0.1f;
  return scale < low ? low : (scale > maxZoomScale ? maxZoomScale : scale);
}

/**
 * The next step of the ladder `2^(k/4)` above (`direction > 0`) or below
 * `scale`.
 */
float nextZoomStep(float scale, int direction) pure nothrow @nogc @safe {
  // Absorbs the rounding of a scale that already is a step.
  enum float slack = 1e-3f;
  const float k = log2(scale) * 4.0f;
  const float next = direction > 0
    ? floor(k + slack) + 1.0f : ceil(k - slack) - 1.0f;
  return pow(2.0f, next / 4.0f);
}

/// Placement of the video in the area of `scrollLayout`.
VideoPlacement placementFromZoom(
  in ZoomState s, in ZoomGeometry g
) pure nothrow @nogc @safe {
  if (s.fit) {
    return VideoPlacement(VideoFit.contain);
  }
  const float px = g.pixelScaling > 0 ? g.pixelScaling : 1.0f;
  return VideoPlacement(VideoFit.zoom, s.scale / px, s.center);
}

/// Scrollbars needed for `s`; showing one can make the other necessary.
ScrollLayout scrollLayout(
  in ZoomState s, in ZoomGeometry g
) pure nothrow @nogc @safe {
  ScrollLayout res;
  res.area = g.viewport;
  if (s.fit || !g.isValid()) {
    return res;
  }
  const float w = g.display.x * s.scale / g.pixelScaling;
  const float h = g.display.y * s.scale / g.pixelScaling;
  // Half a unit of slack: an exact fit must not show a bar.
  foreach (pass; 0 .. 2) {
    res.barX = w > res.area.x + 0.5f;
    res.barY = h > res.area.y + 0.5f;
    res.area.x = g.viewport.x - (res.barY ? zoomBarSize : 0.0f);
    res.area.y = g.viewport.y - (res.barX ? zoomBarSize : 0.0f);
  }
  res.barX = w > res.area.x + 0.5f;
  res.barY = h > res.area.y + 0.5f;
  return res;
}

/// The video rect in viewport coordinates.
RectF zoomedVideoRect(
  in ZoomState s, in ZoomGeometry g
) pure nothrow @nogc @safe {
  const PointF area = scrollLayout(s, g).area;
  return videoRectFromArea(
    RectF(0, 0, area.x, area.y), g.display, placementFromZoom(s, g)
  );
}

/**
 * `s` at `newScale` (clamped to the range), keeping the video point under
 * `anchor` in place as far as the pan range allows.
 */
ZoomState zoomAt(
  in ZoomState s, in ZoomGeometry g, float newScale, PointF anchor
) pure nothrow @nogc @safe {
  if (!g.isValid()) {
    return s;
  }
  const RectF old = zoomedVideoRect(s, g);
  const float u = unitClamp((anchor.x - old.x) / old.width);
  const float v = unitClamp((anchor.y - old.y) / old.height);

  ZoomState next = ZoomState(false, clampZoomScale(newScale, g));
  const PointF area = scrollLayout(next, g).area;
  const float w = g.display.x * next.scale / g.pixelScaling;
  const float h = g.display.y * next.scale / g.pixelScaling;
  next.center.x = (area.x * 0.5f - (anchor.x - u * w)) / w;
  next.center.y = (area.y * 0.5f - (anchor.y - v * h)) / h;
  return clampCenter(next, g);
}

/// `s` with the video moved by `delta`, as a drag does.
ZoomState panBy(
  in ZoomState s, in ZoomGeometry g, PointF delta
) pure nothrow @nogc @safe {
  if (s.fit || !g.isValid()) {
    return s;
  }
  ZoomState next = clampCenter(s, g);
  const RectF r = zoomedVideoRect(next, g);
  next.center.x -= delta.x / r.width;
  next.center.y -= delta.y / r.height;
  return clampCenter(next, g);
}

/// Scroll position of `axis`.
PanRange panRange(
  in ZoomState s, in ZoomGeometry g, PanAxis axis
) pure nothrow @nogc @safe {
  if (s.fit || !g.isValid()) {
    return PanRange.init;
  }
  const RectF r = zoomedVideoRect(s, g);
  const PointF area = scrollLayout(s, g).area;
  const bool isX = axis == PanAxis.x;
  const float length = isX ? r.width : r.height;
  const float visible = isX ? area.x : area.y;
  if (length <= visible) {
    return PanRange(0.0f, 0.0f, visible);
  }
  return PanRange(isX ? -r.x : -r.y, length - visible, visible);
}

/// `s` scrolled to `offset` on `axis`.
ZoomState withPanOffset(
  in ZoomState s, in ZoomGeometry g, PanAxis axis, float offset
) pure nothrow @nogc @safe {
  const float delta = panRange(s, g, axis).offset - offset;
  return panBy(
    s, g,
    axis == PanAxis.x ? PointF(delta, 0.0f) : PointF(0.0f, delta)
  );
}

private:

float unitClamp(float v) pure nothrow @nogc @safe {
  return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
}

/// The center actually shown: within the pan range, 0.5 on a fitting axis.
ZoomState clampCenter(
  ZoomState s, in ZoomGeometry g
) pure nothrow @nogc @safe {
  const PointF area = scrollLayout(s, g).area;
  const float w = g.display.x * s.scale / g.pixelScaling;
  const float h = g.display.y * s.scale / g.pixelScaling;
  float axisCenter(float center, float visible, float length) {
    if (length <= visible) {
      return 0.5f;
    }
    const float half = visible * 0.5f / length;
    return center < half ? half : (center > 1.0f - half ? 1.0f - half : center);
  }

  s.center.x = axisCenter(s.center.x, area.x, w);
  s.center.y = axisCenter(s.center.y, area.y, h);
  return s;
}

version (unittest) {
  ZoomGeometry testGeometry() {
    return ZoomGeometry(PointF(800, 450), PointF(1600, 900), 1.0f);
  }
}

// Fit scale, ladder steps and clamps.
unittest {
  import std.math : isClose;

  ZoomGeometry g = testGeometry();
  assert(fitScale(g) == 0.5f);
  assert(effectiveScale(ZoomState.init, g) == 0.5f);
  assert(effectiveScale(ZoomState(false, 2.0f), g) == 2.0f);
  g.pixelScaling = 2.0f;
  assert(fitScale(g) == 1.0f);
  assert(fitScale(ZoomGeometry.init) == 1.0f);

  assert(isClose(nextZoomStep(1.0f, 1), pow(2.0f, 0.25f)));
  assert(isClose(nextZoomStep(1.0f, -1), pow(2.0f, -0.25f)));
  // From between two steps to the neighbor, not past it.
  assert(isClose(nextZoomStep(0.47f, 1), 0.5f));
  assert(isClose(nextZoomStep(0.52f, -1), 0.5f));
  float s = 0.5f;
  foreach (i; 0 .. 8) {
    s = nextZoomStep(s, 1);
  }
  assert(isClose(s, 2.0f));

  g = testGeometry();
  assert(clampZoomScale(100.0f, g) == maxZoomScale);
  assert(clampZoomScale(0.001f, g) == 0.1f);
  g.display = PointF(16_000, 9_000);
  assert(clampZoomScale(0.001f, g) == 0.05f);
}

// Scrollbars appear per axis, and one can force the other.
unittest {
  const ZoomGeometry g = testGeometry();
  assert(scrollLayout(ZoomState.init, g) ==
    ScrollLayout(false, false, PointF(800, 450)));
  assert(scrollLayout(ZoomState(false, 0.5f), g) ==
    ScrollLayout(false, false, PointF(800, 450)));
  assert(scrollLayout(ZoomState(false, 1.0f), g) ==
    ScrollLayout(true, true, PointF(784, 434)));

  ZoomGeometry wide = g;
  wide.display = PointF(3200, 880);
  // Only the width overflows; its bar then covers the height too.
  assert(scrollLayout(ZoomState(false, 0.5f), wide) ==
    ScrollLayout(true, true, PointF(784, 434)));
  wide.display = PointF(3200, 800);
  assert(scrollLayout(ZoomState(false, 0.5f), wide) ==
    ScrollLayout(true, false, PointF(800, 434)));
}

// Zooming keeps the point under the anchor; panning and scrolling clamp.
unittest {
  import std.math : isClose;

  const ZoomGeometry g = testGeometry();
  // The video point at (200, 100) of the fitted picture is (0.25, 2/9).
  const ZoomState z = zoomAt(ZoomState.init, g, 2.0f, PointF(200, 100));
  const RectF r = zoomedVideoRect(z, g);
  assert(!z.fit && z.scale == 2.0f);
  assert(isClose(r.x + 0.25f * r.width, 200.0f));
  assert(isClose(r.y + r.height * 2.0f / 9.0f, 100.0f));

  const ZoomState full = ZoomState(false, 1.0f);
  assert(zoomedVideoRect(full, g) == RectF(-408, -233, 1600, 900));
  const ZoomState moved = panBy(full, g, PointF(8, -3));
  assert(isClose(zoomedVideoRect(moved, g).x, -400.0f));
  assert(isClose(zoomedVideoRect(moved, g).y, -236.0f));
  const ZoomState corner = panBy(full, g, PointF(10_000, 10_000));
  assert(isClose(zoomedVideoRect(corner, g).x, 0.0f, 1e-3, 1e-3));
  assert(isClose(zoomedVideoRect(corner, g).y, 0.0f, 1e-3, 1e-3));
  assert(panBy(ZoomState.init, g, PointF(5, 5)) == ZoomState.init);

  const PanRange x = panRange(full, g, PanAxis.x);
  assert(isClose(x.offset, 408.0f) && x.maxOffset == 816.0f);
  assert(x.visible == 784.0f);
  const ZoomState end = withPanOffset(full, g, PanAxis.x, 816.0f);
  assert(isClose(panRange(end, g, PanAxis.x).offset, 816.0f));
  assert(isClose(panRange(end, g, PanAxis.y).offset, 233.0f));
  assert(panRange(ZoomState.init, g, PanAxis.x) == PanRange.init);
}
