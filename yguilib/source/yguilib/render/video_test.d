/**
 * GL tests of `VideoTexture` and `Renderer.drawVideo`: every pixel
 * format, odd sizes, padded pitches, orientation, reallocation, frame
 * release and no-op cases, drawn in a hidden `GlTestWindow`.
 */
module yguilib.render.video_test;

version (unittest):

import glad2.gles2;
import yguilib.render.renderer;
import yguilib.render.internal.gl_test_util : GlTestWindow, nearPixel,
  readAt;
import yguilib.render.render_types;
import yguilib.render.video_texture : VideoTexture;
import yguilib.video.frame;

/// A test frame filled with one color in the top and one in the bottom half.
struct FrameSpec {
  VideoPixelFormat format;
  int width;
  int height;
  /// Y, U, V (or R, G, B, A for rgba8) of rows `< height / 2`.
  ubyte[4] top;
  /// Y, U, V (or R, G, B, A) of the other rows.
  ubyte[4] bottom;
  /// Garbage bytes after each row (a multiple of 4).
  int pad;
}

/// Pixel buffers backing a test frame; must outlive its `present`.
final class FrameData {
  ubyte[][3] planes;
}

/// Calls of `countRelease`.
int releaseCount;

/// Release callback of the test frames.
void countRelease(void* ctx) nothrow {
  assert(ctx !is null);
  ++releaseCount;
}

/// Fills `d` per `s` and returns a frame referencing it.
VideoFrame buildFrame(in FrameSpec s, FrameData d) {
  assert(d !is null);
  VideoFrame f;
  f.format = s.format;
  f.width = s.width;
  f.height = s.height;
  f.ptsUs = 1000;
  foreach (i; 0 .. planeCount(s.format)) {
    const ps = planeSize(s.format, i, s.width, s.height);
    const int bpp = planeBytesPerPixel(s.format, i);
    const int pitch = ps.width * bpp + s.pad;
    d.planes[i] = new ubyte[pitch * ps.height];
    d.planes[i][] = 0xA5;
    foreach (row; 0 .. ps.height) {
      fillRow(s, i, row, d.planes[i][row * pitch .. row * pitch + pitch]);
    }
    f.planes[i] = VideoPlane(d.planes[i].ptr, pitch);
  }
  f.release = &countRelease;
  f.releaseCtx = cast(void*)d;
  return f;
}

/// Writes the texels of `row` of plane `plane` (padding stays garbage).
void fillRow(in FrameSpec s, int plane, int row, ubyte[] dst) {
  const bool chroma = plane > 0 && s.format != VideoPixelFormat.rgba8;
  const int lumaRow = chroma ? row * 2 : row;
  const ubyte[4] c = lumaRow < s.height / 2 ? s.top : s.bottom;
  const ps = planeSize(s.format, plane, s.width, s.height);
  foreach (x; 0 .. ps.width) {
    final switch (s.format) {
      case VideoPixelFormat.rgba8:
        dst[x * 4 .. x * 4 + 4] = c[];
        break;
      case VideoPixelFormat.i420:
        dst[x] = c[plane];
        break;
      case VideoPixelFormat.nv12:
        if (plane == 0) {
          dst[x] = c[0];
        } else {
          dst[x * 2] = c[1];
          dst[x * 2 + 1] = c[2];
        }
        break;
    }
  }
}

/**
 * Presents `s` to `vt` (checking the single release) and draws it 1:1
 * at (10, 10) over a blue background.
 */
void presentAndDraw(Renderer r, VideoTexture vt, in FrameSpec s) {
  auto d = new FrameData();
  VideoFrame f = buildFrame(s, d);
  const int before = releaseCount;
  vt.present(f);
  assert(releaseCount == before + 1);
  assert(f.release is null && f.planes[0].data is null);
  r.clearFrame(ColorF(0, 0, 1, 1));
  r.drawVideo(
    vt, RectF(10, 10, s.width, s.height), RectF(0, 0, s.width, s.height),
    ColorF(1, 1, 1, 1)
  );
}

/// Every pixel of the `w` x `h` rect at (10, 10) is (cr, cg, cb) +-3.
bool rectIs(int w, int h, int cr, int cg, int cb) {
  foreach (y; 0 .. h) {
    foreach (x; 0 .. w) {
      if (!nearPixel(readAt(10 + x, 10 + y), cr, cg, cb, 3)) {
        return false;
      }
    }
  }
  return true;
}

// YUV formats: uniform colors at even and odd sizes, tight and padded.
unittest {
  auto w = GlTestWindow("test_video_yuv");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();
  auto r = w.getRenderer();
  auto vt = r.createVideoTexture();
  assert(vt !is null);
  scope(exit) vt.destroy();
  scope(exit) w.endTargets();

  static struct Case {
    ubyte[4] yuv;
    int[3] rgb;
  }
  const Case[] cases = [
    Case([235, 128, 128, 0], [255, 255, 255]), // white
    Case([16, 128, 128, 0], [0, 0, 0]),        // black
    Case([63, 102, 240, 0], [255, 0, 0]),      // 100% red, BT.709 limited
    Case([51, 109, 212, 0], [191, 0, 0]),      // 75% red, BT.709 limited
  ];
  const int[2][] sizes = [[6, 4], [5, 3]];
  foreach (fmt; [VideoPixelFormat.i420, VideoPixelFormat.nv12]) {
    foreach (sz; sizes) {
      foreach (pad; [0, 8]) {
        foreach (c; cases) {
          const FrameSpec s = FrameSpec(fmt, sz[0], sz[1], c.yuv, c.yuv, pad);
          presentAndDraw(r, vt, s);
          assert(rectIs(sz[0], sz[1], c.rgb[0], c.rgb[1], c.rgb[2]));
          // outside the destination stays blue
          assert(nearPixel(readAt(10 + sz[0] + 2, 10), 0, 0, 255, 0));
        }
      }
    }
  }
  assert(vt.getPtsUs() == 1000 && vt.getFormat() == VideoPixelFormat.nv12);
  assert(glGetError() == GL_NO_ERROR);
}

// RGBA round trip, orientation of every format and the tint.
unittest {
  auto w = GlTestWindow("test_video_rgba");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();
  auto r = w.getRenderer();
  auto vt = r.createVideoTexture();
  scope(exit) vt.destroy();
  scope(exit) w.endTargets();

  // RGBA round trip, tight and padded pitch, even and odd sizes.
  const ubyte[4] rgba = [10, 200, 30, 255];
  foreach (pad; [0, 8]) {
    presentAndDraw(r, vt, FrameSpec(VideoPixelFormat.rgba8, 6, 4, rgba,
      rgba, pad));
    assert(rectIs(6, 4, 10, 200, 30));
    presentAndDraw(r, vt, FrameSpec(VideoPixelFormat.rgba8, 5, 3, rgba,
      rgba, pad));
    assert(rectIs(5, 3, 10, 200, 30));
  }

  // Top-down orientation: top half first, scaled 10x.
  struct Orient {
    VideoPixelFormat format;
    ubyte[4] top;
    ubyte[4] bottom;
    int[3] topRgb;
    int[3] bottomRgb;
  }
  const Orient[] orients = [
    Orient(VideoPixelFormat.rgba8, [255, 0, 0, 255], [0, 0, 255, 255],
      [255, 0, 0], [0, 0, 255]),
    Orient(VideoPixelFormat.i420, [235, 128, 128, 0], [63, 102, 240, 0],
      [255, 255, 255], [255, 0, 0]),
    Orient(VideoPixelFormat.nv12, [235, 128, 128, 0], [63, 102, 240, 0],
      [255, 255, 255], [255, 0, 0]),
  ];
  foreach (o; orients) {
    auto d = new FrameData();
    VideoFrame f = buildFrame(FrameSpec(o.format, 8, 8, o.top, o.bottom,
      8), d);
    vt.present(f);
    r.clearFrame(ColorF(0, 0, 0, 1));
    r.drawVideo(vt, RectF(0, 0, 80, 80), RectF(0, 0, 8, 8),
      ColorF(1, 1, 1, 1));
    const t = o.topRgb;
    const b = o.bottomRgb;
    assert(nearPixel(readAt(40, 10), t[0], t[1], t[2], 3));
    assert(nearPixel(readAt(40, 70), b[0], b[1], b[2], 3));
    // a source sub-rect: only the bottom half
    r.clearFrame(ColorF(0, 0, 0, 1));
    r.drawVideo(vt, RectF(0, 0, 80, 80), RectF(0, 4, 8, 4),
      ColorF(1, 1, 1, 1));
    assert(nearPixel(readAt(40, 20), b[0], b[1], b[2], 3));
  }

  // 50% alpha tint over black halves the color.
  presentAndDraw(r, vt, FrameSpec(VideoPixelFormat.i420, 6, 4,
    [235, 128, 128, 0], [235, 128, 128, 0], 0));
  r.clearFrame(ColorF(0, 0, 0, 1));
  r.drawVideo(vt, RectF(10, 10, 6, 4), RectF(0, 0, 6, 4),
    ColorF(1, 1, 1, 0.5f));
  assert(rectIs(6, 4, 128, 128, 128));

  // The plane uploads restore the default unpack state.
  GLint unpackAlign;
  GLint rowLen;
  glGetIntegerv(GL_UNPACK_ALIGNMENT, &unpackAlign);
  glGetIntegerv(GL_UNPACK_ROW_LENGTH, &rowLen);
  assert(unpackAlign == 4 && rowLen == 0);
  assert(glGetError() == GL_NO_ERROR);
}

// Reallocation on format or size change, release, destroy and no-ops.
unittest {
  auto w = GlTestWindow("test_video_lifecycle");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();
  auto r = w.getRenderer();
  auto vt = r.createVideoTexture();
  scope(exit) vt.destroy();
  scope(exit) w.endTargets();

  // An empty video texture and null are no-ops.
  assert(!vt.hasFrame() && vt.getWidth() == 0 && vt.getPlaneIds() == [0, 0, 0]);
  r.clearFrame(ColorF(0, 0, 1, 1));
  r.drawVideo(vt, RectF(10, 10, 6, 4), RectF(0, 0, 6, 4),
    ColorF(1, 1, 1, 1));
  r.drawVideo(null, RectF(10, 10, 6, 4), RectF(0, 0, 6, 4),
    ColorF(1, 1, 1, 1));
  assert(rectIs(6, 4, 0, 0, 255));

  const ubyte[4] white = [235, 128, 128, 0];
  const int before = releaseCount;
  presentAndDraw(r, vt, FrameSpec(VideoPixelFormat.i420, 6, 4, white,
    white, 0));
  assert(vt.hasFrame() && vt.getWidth() == 6 && vt.getHeight() == 4);
  const GLuint[3] ids = vt.getPlaneIds();
  assert(ids[0] != 0 && ids[1] != 0 && ids[2] != 0);
  assert(vt.getMatrix() == YuvMatrix.bt709
    && vt.getRange() == YuvRange.limited);

  // Same format and size: the plane textures are kept.
  presentAndDraw(r, vt, FrameSpec(VideoPixelFormat.i420, 6, 4, white,
    white, 8));
  assert(vt.getPlaneIds() == ids);

  // Size change: reallocated with the new size.
  presentAndDraw(r, vt, FrameSpec(VideoPixelFormat.i420, 5, 3, white,
    white, 0));
  assert(vt.getWidth() == 5 && vt.getHeight() == 3);
  assert(rectIs(5, 3, 255, 255, 255));

  // Format change: nv12 has two planes.
  presentAndDraw(r, vt, FrameSpec(VideoPixelFormat.nv12, 5, 3, white,
    white, 0));
  const GLuint[3] nvIds = vt.getPlaneIds();
  assert(nvIds[0] != 0 && nvIds[1] != 0 && nvIds[2] == 0);
  assert(vt.getFormat() == VideoPixelFormat.nv12);
  assert(rectIs(5, 3, 255, 255, 255));
  assert(releaseCount == before + 4);

  // destroy() is idempotent; drawing afterwards is a no-op.
  vt.destroy();
  vt.destroy();
  assert(!vt.hasFrame() && vt.getWidth() == 0 && vt.getHeight() == 0);
  assert(vt.getPlaneIds() == [0, 0, 0]);
  r.clearFrame(ColorF(0, 0, 1, 1));
  r.drawVideo(vt, RectF(10, 10, 5, 3), RectF(0, 0, 5, 3),
    ColorF(1, 1, 1, 1));
  assert(rectIs(5, 3, 0, 0, 255));

  // Presenting again after destroy() allocates new textures.
  presentAndDraw(r, vt, FrameSpec(VideoPixelFormat.rgba8, 2, 2,
    [0, 255, 0, 255], [0, 255, 0, 255], 0));
  assert(rectIs(2, 2, 0, 255, 0));
  assert(releaseCount == before + 5);

  // Quarter turns: the green top row of a 2x2 frame moves to the right,
  // bottom and left.
  presentAndDraw(r, vt, FrameSpec(VideoPixelFormat.rgba8, 2, 2,
    [0, 255, 0, 255], [0, 0, 255, 255], 0));
  // Middle of the top, right, bottom and left side of the drawn square.
  const int[2][4] sides = [[18, 12], [23, 18], [18, 23], [12, 18]];
  foreach (turns; 0 .. 4) {
    r.clearFrame(ColorF(0, 0, 0, 1));
    r.drawTurnedVideo(vt, RectF(10, 10, 16, 16), RectF(0, 0, 2, 2),
      ColorF(1, 1, 1, 1), turns);
    const int[2] top = sides[turns];
    const int[2] bottom = sides[(turns + 2) % 4];
    assert(nearPixel(readAt(top[0], top[1]), 0, 255, 0, 8));
    assert(nearPixel(readAt(bottom[0], bottom[1]), 0, 0, 255, 8));
  }
  assert(glGetError() == GL_NO_ERROR);
}
