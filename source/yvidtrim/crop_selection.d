/**
 * Pure crop field parsing, handle hit-testing, and drag-rect math.
 */
module yvidtrim.crop_selection;

import std.typecons : Nullable;
import yguilib.render.render_types : PointF, RectF;
import yvidtrim.model : CropRect;
import yvidtrim.uitree.mainview : CropOverlayGeometry;

/// Axis of a numeric crop rectangle field in the Options dialog.
enum CropAxis {
  x,
  y,
  w,
  h,
}

/// Interactive handle or region hit-tested on `cropOverlay`.
enum CropDragHandle {
  none,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  top,
  bottom,
  left,
  right,
  move,
}

/// Snapshot of an active pointer drag on `cropOverlay`.
struct CropDragState {
  bool active;
  CropDragHandle handle = CropDragHandle.none;
  PointF startPos;
  CropRect startRect;
  RectF videoRect;
  int sourceWidth;
  int sourceHeight;
}

/// Hit radius in logical pixels around crop corners and edges.
enum float cropHitRadius = 20.0f;

/// Parses `text` as a base-10 integer, returning null on invalid input.
Nullable!int parseCropInt(string text) {
  import std.conv : ConvException, to;
  import std.string : strip;

  const string trimmed = strip(text);
  if (trimmed.length == 0) {
    return Nullable!int.init;
  }
  try {
    return Nullable!int(to!int(trimmed));
  } catch (ConvException) {
    return Nullable!int.init;
  }
}

/// Hit-tests `pos` (in `cropOverlay` content-local coords) against `geom`.
CropDragHandle hitTestCropHandle(
  PointF pos,
  in CropOverlayGeometry geom
) pure nothrow @nogc @safe {
  const RectF kr = geom.keptRect;
  if (kr.width <= 0.0f || kr.height <= 0.0f) {
    return CropDragHandle.none;
  }
  const float x0 = kr.x;
  const float y0 = kr.y;
  const float x1 = kr.x + kr.width;
  const float y1 = kr.y + kr.height;
  const float outR = cropHitRadius;
  // Cap inward reach to one-third of each axis so small crop rects keep a
  // draggable center (`move`) and opposite corners/edges never overlap.
  const float inX = minFloat(outR, kr.width / 3.0f);
  const float inY = minFloat(outR, kr.height / 3.0f);

  const bool nearLeft = pos.x >= x0 - outR && pos.x <= x0 + inX;
  const bool nearRight = pos.x >= x1 - inX && pos.x <= x1 + outR;
  const bool nearTop = pos.y >= y0 - outR && pos.y <= y0 + inY;
  const bool nearBottom = pos.y >= y1 - inY && pos.y <= y1 + outR;

  if (nearLeft && nearTop) {
    return CropDragHandle.topLeft;
  }
  if (nearRight && nearTop) {
    return CropDragHandle.topRight;
  }
  if (nearLeft && nearBottom) {
    return CropDragHandle.bottomLeft;
  }
  if (nearRight && nearBottom) {
    return CropDragHandle.bottomRight;
  }
  const bool inSpanX = pos.x >= x0 - outR && pos.x <= x1 + outR;
  const bool inSpanY = pos.y >= y0 - outR && pos.y <= y1 + outR;
  if (nearTop && inSpanX) {
    return CropDragHandle.top;
  }
  if (nearBottom && inSpanX) {
    return CropDragHandle.bottom;
  }
  if (nearLeft && inSpanY) {
    return CropDragHandle.left;
  }
  if (nearRight && inSpanY) {
    return CropDragHandle.right;
  }
  if (pos.x >= x0 && pos.x <= x1 && pos.y >= y0 && pos.y <= y1) {
    return CropDragHandle.move;
  }
  return CropDragHandle.none;
}

/// Computes the updated `CropRect` for pointer position `pos` during `drag`.
CropRect applyCropDrag(
  in CropDragState drag,
  PointF pos
) nothrow @nogc @safe {
  import std.algorithm : clamp;
  import std.math : round;

  if (!drag.active || drag.handle == CropDragHandle.none
      || drag.sourceWidth <= 0 || drag.sourceHeight <= 0
      || drag.videoRect.width <= 0.0f || drag.videoRect.height <= 0.0f) {
    return drag.startRect;
  }
  const int vw = drag.sourceWidth;
  const int vh = drag.sourceHeight;
  const CropRect sr = drag.startRect.clampToVideo(vw, vh);
  const int dx = cast(int) round(
    (pos.x - drag.startPos.x) * vw / drag.videoRect.width
  );
  const int dy = cast(int) round(
    (pos.y - drag.startPos.y) * vh / drag.videoRect.height
  );

  if (drag.handle == CropDragHandle.move) {
    const int nx = clamp(sr.x + dx, 0, vw - sr.w);
    const int ny = clamp(sr.y + dy, 0, vh - sr.h);
    return CropRect(nx, ny, sr.w, sr.h);
  }

  int x0 = sr.x;
  int y0 = sr.y;
  int x1 = sr.x + sr.w;
  int y1 = sr.y + sr.h;

  final switch (drag.handle) {
  case CropDragHandle.none:
  case CropDragHandle.move:
    break;
  case CropDragHandle.topLeft:
    x0 = clamp(x0 + dx, 0, x1 - 1);
    y0 = clamp(y0 + dy, 0, y1 - 1);
    break;
  case CropDragHandle.topRight:
    x1 = clamp(x1 + dx, x0 + 1, vw);
    y0 = clamp(y0 + dy, 0, y1 - 1);
    break;
  case CropDragHandle.bottomLeft:
    x0 = clamp(x0 + dx, 0, x1 - 1);
    y1 = clamp(y1 + dy, y0 + 1, vh);
    break;
  case CropDragHandle.bottomRight:
    x1 = clamp(x1 + dx, x0 + 1, vw);
    y1 = clamp(y1 + dy, y0 + 1, vh);
    break;
  case CropDragHandle.top:
    y0 = clamp(y0 + dy, 0, y1 - 1);
    break;
  case CropDragHandle.bottom:
    y1 = clamp(y1 + dy, y0 + 1, vh);
    break;
  case CropDragHandle.left:
    x0 = clamp(x0 + dx, 0, x1 - 1);
    break;
  case CropDragHandle.right:
    x1 = clamp(x1 + dx, x0 + 1, vw);
    break;
  }
  return CropRect(x0, y0, x1 - x0, y1 - y0);
}

private:

float minFloat(float a, float b) pure nothrow @nogc @safe {
  return a <= b ? a : b;
}

unittest {
  assert(parseCropInt("42").get == 42);
  assert(parseCropInt(" -15 ").get == -15);
  assert(parseCropInt("").isNull);
  assert(parseCropInt("abc").isNull);
  assert(parseCropInt("12.5").isNull);

  CropOverlayGeometry geom;
  geom.videoRect = RectF(0, 0, 200, 100);
  geom.keptRect = RectF(40, 20, 100, 50);

  assert(hitTestCropHandle(PointF(40, 20), geom) == CropDragHandle.topLeft);
  assert(hitTestCropHandle(PointF(140, 20), geom) == CropDragHandle.topRight);
  assert(hitTestCropHandle(PointF(40, 70), geom) == CropDragHandle.bottomLeft);
  assert(
    hitTestCropHandle(PointF(140, 70), geom) == CropDragHandle.bottomRight
  );
  assert(hitTestCropHandle(PointF(90, 20), geom) == CropDragHandle.top);
  assert(hitTestCropHandle(PointF(90, 70), geom) == CropDragHandle.bottom);
  assert(hitTestCropHandle(PointF(40, 45), geom) == CropDragHandle.left);
  assert(hitTestCropHandle(PointF(140, 45), geom) == CropDragHandle.right);
  assert(hitTestCropHandle(PointF(90, 45), geom) == CropDragHandle.move);
  assert(hitTestCropHandle(PointF(10, 10), geom) == CropDragHandle.none);

  // Enlarged hit radius: outward reach is full `cropHitRadius` (20 px).
  assert(hitTestCropHandle(PointF(20, 0), geom) == CropDragHandle.topLeft);
  assert(hitTestCropHandle(PointF(19, 0), geom) == CropDragHandle.none);
  assert(
    hitTestCropHandle(PointF(160, 90), geom) == CropDragHandle.bottomRight
  );
  assert(hitTestCropHandle(PointF(90, 0), geom) == CropDragHandle.top);
  assert(hitTestCropHandle(PointF(90, 90), geom) == CropDragHandle.bottom);
  assert(hitTestCropHandle(PointF(20, 45), geom) == CropDragHandle.left);
  assert(hitTestCropHandle(PointF(160, 45), geom) == CropDragHandle.right);

  // Small crop rect: inward reach is capped to width/3 and height/3 so all
  // corners, edges, and the interior `move` region remain disjoint.
  CropOverlayGeometry smallGeom;
  smallGeom.videoRect = RectF(0, 0, 200, 200);
  smallGeom.keptRect = RectF(100, 100, 18, 12);
  assert(
    hitTestCropHandle(PointF(100, 100), smallGeom) == CropDragHandle.topLeft
  );
  assert(
    hitTestCropHandle(PointF(118, 100), smallGeom) == CropDragHandle.topRight
  );
  assert(
    hitTestCropHandle(PointF(100, 112), smallGeom) == CropDragHandle.bottomLeft
  );
  assert(
    hitTestCropHandle(PointF(118, 112), smallGeom)
      == CropDragHandle.bottomRight
  );
  assert(
    hitTestCropHandle(PointF(130, 90), smallGeom) == CropDragHandle.topRight
  );
  assert(hitTestCropHandle(PointF(109, 100), smallGeom) == CropDragHandle.top);
  assert(
    hitTestCropHandle(PointF(109, 112), smallGeom) == CropDragHandle.bottom
  );
  assert(hitTestCropHandle(PointF(100, 106), smallGeom) == CropDragHandle.left);
  assert(
    hitTestCropHandle(PointF(118, 106), smallGeom) == CropDragHandle.right
  );
  assert(hitTestCropHandle(PointF(109, 106), smallGeom) == CropDragHandle.move);

  CropDragState drag;
  drag.active = true;
  drag.handle = CropDragHandle.move;
  drag.startPos = PointF(90, 45);
  drag.startRect = CropRect(100, 50, 200, 100);
  drag.videoRect = RectF(0, 0, 200, 100);
  drag.sourceWidth = 400;
  drag.sourceHeight = 200;

  // Move right by 20px screen = +40px video; clamp at right edge.
  assert(applyCropDrag(drag, PointF(110, 45)) == CropRect(140, 50, 200, 100));
  assert(applyCropDrag(drag, PointF(300, 200)) == CropRect(200, 100, 200, 100));
  assert(applyCropDrag(drag, PointF(-50, -50)) == CropRect(0, 0, 200, 100));

  // Resize topLeft past bottomRight clamps to minimum 1x1.
  drag.handle = CropDragHandle.topLeft;
  assert(applyCropDrag(drag, PointF(200, 200)) == CropRect(299, 149, 1, 1));

  // Resize bottomRight clamps to video bounds.
  drag.handle = CropDragHandle.bottomRight;
  assert(applyCropDrag(drag, PointF(500, 500)) == CropRect(100, 50, 300, 150));

  // Resize left/right/top/bottom edges individually.
  drag.handle = CropDragHandle.left;
  assert(applyCropDrag(drag, PointF(80, 45)) == CropRect(80, 50, 220, 100));
  drag.handle = CropDragHandle.right;
  assert(applyCropDrag(drag, PointF(100, 45)) == CropRect(100, 50, 220, 100));
  drag.handle = CropDragHandle.top;
  assert(applyCropDrag(drag, PointF(90, 40)) == CropRect(100, 40, 200, 110));
  drag.handle = CropDragHandle.bottom;
  assert(applyCropDrag(drag, PointF(90, 50)) == CropRect(100, 50, 200, 110));
}
