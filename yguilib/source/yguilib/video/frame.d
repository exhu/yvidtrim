/**
 * Decoder-agnostic video frame descriptor.
 *
 * No GL and no decoder types, so a producer thread can fill it. Ownership:
 * whoever holds a `VideoFrame` calls `releaseFrame` on it exactly once (a
 * `VideoFrameQueue` or a video texture takes over that duty when it
 * accepts the frame). The `release` callback must be thread-safe: it can
 * run on the main thread while the producer thread keeps decoding.
 */
module yguilib.video.frame;

/// Pixel layout of a frame.
enum VideoPixelFormat {
  rgba8, /// One interleaved RGBA plane, 4 bytes per pixel.
  i420,  /// Y, U and V planes; chroma subsampled 2x2.
  nv12,  /// Y plane plus interleaved UV plane; chroma subsampled 2x2.
}

/// YUV to RGB conversion matrix.
enum YuvMatrix {
  bt601,
  bt709,
  bt2020,
}

/// YUV value range.
enum YuvRange {
  limited, /// Y in [16, 235], chroma in [16, 240].
  full,    /// All components in [0, 255].
}

/// Where the frame's pixels live.
enum VideoFrameStorage {
  cpu,    /// `VideoFrame.planes` point at CPU memory.
  dmaBuf, /// `VideoFrame.dmaPlanes` describe a Linux DMA-BUF (future).
}

/// One CPU plane: first byte of the plane and the row pitch in bytes.
struct VideoPlane {
  const(ubyte)* data;
  int pitch;
}

/// One DMA-BUF plane, declared for future VAAPI/DMA-BUF import (unused).
struct DmaBufPlane {
  int fd = -1;
  uint offset;
  uint pitch;
  ulong modifier;
}

/**
 * One decoded frame.
 *
 * `release` (null when the frame owns nothing) returns the buffer to the
 * producer, for example to its pool; it receives `releaseCtx` (may be
 * null). It must be thread-safe and must not call back into the queue
 * that holds the frame. Use `releaseFrame` instead of calling it directly.
 */
struct VideoFrame {
  VideoFrameStorage storage;
  VideoPixelFormat format;
  int width;  /// Luma width in pixels.
  int height; /// Luma height in pixels.
  YuvMatrix matrix = YuvMatrix.bt709;
  YuvRange range = YuvRange.limited;
  long ptsUs;      /// Presentation time in microseconds.
  uint generation; /// Queue generation at decode; `flush()` bumps it.
  VideoPlane[3] planes;      /// Valid when `storage == cpu`.
  DmaBufPlane[3] dmaPlanes;  /// Valid when `storage == dmaBuf`.
  uint drmFourcc;            /// Valid when `storage == dmaBuf`.
  void function(void* ctx) nothrow release;
  void* releaseCtx;
}

/// Payload sent when a video stream reaches end of stream.
struct VideoEos {
  uint generation;
}

/// Width and height of one plane in pixels (texels).
struct PlaneSize {
  int width;
  int height;
}

/**
 * Calls `f.release` if set, then clears `release`, `releaseCtx` and the
 * plane pointers. Idempotent: a second call does nothing.
 */
void releaseFrame(ref VideoFrame f) nothrow {
  auto fn = f.release;
  void* ctx = f.releaseCtx;
  f.release = null;
  f.releaseCtx = null;
  foreach (ref p; f.planes) {
    p.data = null;
  }
  if (fn !is null) {
    fn(ctx);
  }
}

/// True when the frame still owns or references pixels.
bool hasPixels(in VideoFrame f) nothrow @nogc {
  return f.release !is null || f.planes[0].data !is null;
}

/// Number of CPU planes for `fmt`.
int planeCount(VideoPixelFormat fmt) nothrow @nogc pure @safe {
  final switch (fmt) {
    case VideoPixelFormat.rgba8:
      return 1;
    case VideoPixelFormat.i420:
      return 3;
    case VideoPixelFormat.nv12:
      return 2;
  }
}

/**
 * Size of plane `plane` of a `w` x `h` frame in `fmt`. Chroma planes of
 * i420 and nv12 are `(w + 1) / 2` x `(h + 1) / 2`.
 */
PlaneSize planeSize(
  VideoPixelFormat fmt, int plane, int w, int h
) nothrow @nogc pure @safe {
  assert(plane >= 0 && plane < planeCount(fmt));
  if (plane == 0 || fmt == VideoPixelFormat.rgba8) {
    return PlaneSize(w, h);
  }
  return PlaneSize((w + 1) / 2, (h + 1) / 2);
}

/// Bytes per texel of plane `plane` in `fmt`.
int planeBytesPerPixel(
  VideoPixelFormat fmt, int plane
) nothrow @nogc pure @safe {
  assert(plane >= 0 && plane < planeCount(fmt));
  final switch (fmt) {
    case VideoPixelFormat.rgba8:
      return 4;
    case VideoPixelFormat.i420:
      return 1;
    case VideoPixelFormat.nv12:
      return plane == 1 ? 2 : 1;
  }
}

unittest {
  // releaseFrame calls release once and is idempotent.
  static int counter;
  static void countRelease(void* ctx) nothrow {
    assert(ctx !is null);
    ++counter;
  }
  counter = 0;
  static immutable ubyte[4] pixels = [1, 2, 3, 4];
  int ctxValue;
  VideoFrame f;
  f.planes[0] = VideoPlane(pixels.ptr, 4);
  f.release = &countRelease;
  f.releaseCtx = &ctxValue;
  assert(hasPixels(f));
  releaseFrame(f);
  releaseFrame(f);
  assert(counter == 1);
  assert(f.release is null);
  assert(f.releaseCtx is null);
  assert(f.planes[0].data is null);
  assert(!hasPixels(f));
}

unittest {
  // planeSize rounds chroma up for odd sizes.
  assert(planeSize(VideoPixelFormat.i420, 0, 5, 3) == PlaneSize(5, 3));
  assert(planeSize(VideoPixelFormat.i420, 1, 5, 3) == PlaneSize(3, 2));
  assert(planeSize(VideoPixelFormat.i420, 2, 5, 3) == PlaneSize(3, 2));
  assert(planeSize(VideoPixelFormat.nv12, 1, 7, 1) == PlaneSize(4, 1));
  assert(planeSize(VideoPixelFormat.rgba8, 0, 7, 9) == PlaneSize(7, 9));
  assert(planeCount(VideoPixelFormat.rgba8) == 1);
  assert(planeCount(VideoPixelFormat.i420) == 3);
  assert(planeCount(VideoPixelFormat.nv12) == 2);
  assert(planeBytesPerPixel(VideoPixelFormat.rgba8, 0) == 4);
  assert(planeBytesPerPixel(VideoPixelFormat.nv12, 0) == 1);
  assert(planeBytesPerPixel(VideoPixelFormat.nv12, 1) == 2);
  assert(planeBytesPerPixel(VideoPixelFormat.i420, 2) == 1);
}
