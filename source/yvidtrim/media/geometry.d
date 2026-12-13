/**
 * Frame sizes and pixel shapes of rotated and anamorphic video.
 */
module yvidtrim.media.geometry;

/// Width over height of one stored pixel (sample aspect ratio).
struct PixelAspect {
  int num = 1;
  int den = 1;

  /// True when pixels are square.
  bool isSquare() const pure nothrow @nogc @safe {
    return num == den;
  }

  /// The aspect of the same pixel after a quarter turn.
  PixelAspect inverted() const pure nothrow @nogc @safe {
    return PixelAspect(den, num);
  }

  /// `num / den`, 1 when either is not positive.
  float ratio() const pure nothrow @nogc @safe {
    return num > 0 && den > 0 ? cast(float) num / den : 1.0f;
  }
}

/// Width and height of a video frame.
struct FrameSize {
  int w;
  int h;
}

/**
 * Square-pixel size showing a `size` frame of `sar` pixels at its display
 * aspect: the short side is stretched up, to the nearest even number.
 * Returns `size` for square pixels or a non-positive argument.
 */
FrameSize squarePixelSize(
  FrameSize size, PixelAspect sar
) pure nothrow @nogc @safe {
  if (sar.isSquare() || sar.num <= 0 || sar.den <= 0
      || size.w <= 0 || size.h <= 0) {
    return size;
  }
  return sar.num > sar.den
    ? FrameSize(nearestEven(size.w, sar.num, sar.den), size.h)
    : FrameSize(size.w, nearestEven(size.h, sar.den, sar.num));
}

private:

/// `value * num / den` rounded to the nearest even number, at least 2.
int nearestEven(int value, int num, int den) pure nothrow @nogc @safe {
  const long even = (cast(long) value * num + den) / (2L * den) * 2;
  if (even < 2) {
    return 2;
  }
  return even > int.max - 1 ? int.max - 1 : cast(int) even;
}

unittest {
  assert(PixelAspect().isSquare() && PixelAspect().ratio() == 1.0f);
  assert(PixelAspect(16, 15).inverted() == PixelAspect(15, 16));
  assert(PixelAspect(0, 1).ratio() == 1.0f);

  const pal = FrameSize(720, 576);
  assert(squarePixelSize(pal, PixelAspect(1, 1)) == pal);
  assert(squarePixelSize(pal, PixelAspect(0, 0)) == pal);
  assert(squarePixelSize(pal, PixelAspect(16, 15)) == FrameSize(768, 576));
  // Turned: the pixels are tall, so the height is stretched.
  assert(squarePixelSize(FrameSize(576, 720), PixelAspect(15, 16))
    == FrameSize(576, 768));
  // NTSC widescreen: 853.33 goes to the even 854.
  assert(squarePixelSize(FrameSize(720, 480), PixelAspect(32, 27))
    == FrameSize(854, 480));
  assert(squarePixelSize(FrameSize(0, 480), PixelAspect(2, 1))
    == FrameSize(0, 480));
}
