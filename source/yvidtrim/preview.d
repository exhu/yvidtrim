/**
 * Full preview: how the source frame is shown with the export options
 * applied, in the order of the re-encode filters (crop, rotate, flips,
 * scale).
 */
module yvidtrim.preview;

import yguilib.render.render_types : PointF, RectF;
import yguilib.widgets.video_comp : VideoTransform;
import yvidtrim.model : OptionsModel, ScaleSize;
import yvidtrim.reencode : RotateAngle;

/**
 * The view transform showing what exporting with `opt` produces, with
 * `displaySize` set to the output size in square source pixels. Returns the
 * identity transform while the source size is unknown. The even-dimension
 * pad is not shown.
 */
VideoTransform previewTransformFromOptions(
  const OptionsModel opt
) nothrow @safe @nogc {
  VideoTransform t;
  if (opt.sourceWidth <= 0 || opt.sourceHeight <= 0) {
    return t;
  }
  if (opt.cropEnabled) {
    const float w = opt.sourceWidth;
    const float h = opt.sourceHeight;
    t.crop = RectF(
      opt.cropRect.x / w, opt.cropRect.y / h,
      opt.cropRect.w / w, opt.cropRect.h / h
    );
  }
  if (opt.rotateEnabled) {
    t.quarterTurns = quarterTurnsFromAngle(opt.rotateAngle);
  }
  t.flipHorizontal = opt.flipHorizontal;
  t.flipVertical = opt.flipVertical;
  t.displaySize = outputDisplaySize(opt);
  return t;
}

private:

int quarterTurnsFromAngle(RotateAngle angle) pure nothrow @nogc @safe {
  final switch (angle) {
    case RotateAngle.cw90:
      return 1;
    case RotateAngle.half180:
      return 2;
    case RotateAngle.ccw90:
      return 3;
  }
}

PointF outputDisplaySize(const OptionsModel opt) nothrow @safe @nogc {
  if (opt.scaleEnabled) {
    const ScaleSize size = opt.outputScaleSize();
    return PointF(size.w, size.h);
  }
  // Like the source view: pixels keep their height.
  const ScaleSize size = opt.inputScaleSize();
  return PointF(size.w * opt.inputScaleSar().ratio(), size.h);
}

unittest {
  import yvidtrim.media.geometry : PixelAspect;
  import yvidtrim.model : CropRect, ScaleAxis;

  auto opt = new OptionsModel();
  assert(previewTransformFromOptions(opt) == VideoTransform.init);

  opt.sourceWidth = 400;
  opt.sourceHeight = 200;
  VideoTransform t = previewTransformFromOptions(opt);
  assert(t.crop == RectF(0, 0, 1, 1) && t.quarterTurns == 0);
  assert(t.displaySize == PointF(400, 200));

  // A disabled crop or rotation is ignored.
  opt.cropRect = CropRect(100, 50, 200, 100);
  opt.rotateAngle = RotateAngle.ccw90;
  assert(previewTransformFromOptions(opt) == t);

  opt.cropEnabled = true;
  opt.rotateEnabled = true;
  opt.flipVertical = true;
  t = previewTransformFromOptions(opt);
  assert(t.crop == RectF(0.25f, 0.25f, 0.5f, 0.5f));
  assert(t.quarterTurns == 3 && t.flipVertical && !t.flipHorizontal);
  assert(t.displaySize == PointF(100, 200));

  opt.scaleEnabled = true;
  opt.setScaleDimension(ScaleAxis.w, 50);
  assert(previewTransformFromOptions(opt).displaySize == PointF(50, 100));

  // Anamorphic: unscaled keeps the pixel shape, scaled has square pixels.
  auto wide = new OptionsModel();
  wide.sourceWidth = 720;
  wide.sourceHeight = 576;
  wide.sourceSar = PixelAspect(2, 1);
  assert(previewTransformFromOptions(wide).displaySize == PointF(1440, 576));
  wide.rotateEnabled = true;
  assert(previewTransformFromOptions(wide).displaySize == PointF(288, 720));
  wide.scaleEnabled = true;
  assert(previewTransformFromOptions(wide).displaySize == PointF(576, 1440));
}
