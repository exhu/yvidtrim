/**
 * GPU plane textures of the latest presented video frame, created by
 * `Renderer.createVideoTexture` and drawn with `Renderer.drawVideo`.
 */
module yguilib.render.video_texture;

import glad2.gles2;
import yguilib.render.internal.gl_util : PlaneImage, allocPlaneTexture,
  deleteTexture, updatePlaneTexture;
import yguilib.video.frame : VideoFrame, VideoFrameStorage,
  VideoPixelFormat, YuvMatrix, YuvRange, hasPixels, planeBytesPerPixel,
  planeCount, planeSize, releaseFrame;

/**
 * One GL texture per plane of the last frame passed to `present` (RGBA:
 * one `RGBA8`; I420: three `R8`; NV12: `R8` plus `RG8`).
 *
 * Software (`cpu`) frames are copied into the plane textures and
 * released (`releaseFrame`) right after the upload. A future `dmaBuf`
 * frame will instead be imported via EGLImage into the same plane
 * textures and held until the next `present`, guarded by a
 * `glFenceSync`.
 *
 * RAII rule (as `Texture`): the GL objects are released only by an
 * explicit `destroy()` on the main thread while the GL context is
 * current. There is no destructor because the GC may finalize the
 * object on any thread or after the context is gone.
 */
final class VideoTexture {
  /**
   * Uploads `f` and takes over its release: `releaseFrame(f)` is called
   * after the upload. Main thread only, with the GL context current.
   * `f` must be a `cpu` frame with pixels and a positive size. The plane
   * textures are reallocated only when the format or the size changes.
   */
  void present(ref VideoFrame f) {
    assert(f.storage == VideoFrameStorage.cpu, "only cpu frames");
    assert(hasPixels(f), "frame has no pixels");
    assert(f.width > 0 && f.height > 0, "frame size must be positive");
    if (!fHasFrame || f.format != fFormat || f.width != fWidth
        || f.height != fHeight) {
      reallocate(f.format, f.width, f.height);
    }
    foreach (i; 0 .. planeCount(f.format)) {
      const ps = planeSize(f.format, i, f.width, f.height);
      assert(f.planes[i].data !is null, "plane data must not be null");
      const PlaneImage img = PlaneImage(
        f.planes[i].data, planeBytesPerPixel(f.format, i), ps.width,
        ps.height, f.planes[i].pitch
      );
      updatePlaneTexture(fIds[i], img);
    }
    fPtsUs = f.ptsUs;
    fMatrix = f.matrix;
    fRange = f.range;
    fHasFrame = true;
    releaseFrame(f);
  }

  /// Luma width in pixels of the presented frame (0 before or destroyed).
  int getWidth() const {
    return fWidth;
  }

  /// Luma height in pixels of the presented frame (0 before or destroyed).
  int getHeight() const {
    return fHeight;
  }

  /// True after a `present` and until `destroy()`.
  bool hasFrame() const {
    return fHasFrame;
  }

  /// Presentation time of the presented frame in microseconds.
  long getPtsUs() const {
    return fPtsUs;
  }

  /// Pixel format of the presented frame.
  VideoPixelFormat getFormat() const {
    return fFormat;
  }

  /// Deletes the plane textures. Idempotent. Main thread only.
  void destroy() {
    deletePlanes();
    fWidth = 0;
    fHeight = 0;
    fHasFrame = false;
  }

package(yguilib):
  /// Empty video texture; see `Renderer.createVideoTexture`.
  this() {
  }

  /// Plane texture ids (unused planes and before `present`: 0).
  GLuint[3] getPlaneIds() const {
    return fIds;
  }

  /// YUV matrix of the presented frame.
  YuvMatrix getMatrix() const {
    return fMatrix;
  }

  /// YUV range of the presented frame.
  YuvRange getRange() const {
    return fRange;
  }

private:
  /// Replaces the plane textures with ones for `fmt` at `w` x `h`.
  void reallocate(VideoPixelFormat fmt, int w, int h) {
    deletePlanes();
    foreach (i; 0 .. planeCount(fmt)) {
      const ps = planeSize(fmt, i, w, h);
      fIds[i] = allocPlaneTexture(
        planeBytesPerPixel(fmt, i), ps.width, ps.height
      );
    }
    fFormat = fmt;
    fWidth = w;
    fHeight = h;
  }

  void deletePlanes() {
    foreach (ref id; fIds) {
      if (id != 0) {
        deleteTexture(id);
        id = 0;
      }
    }
  }

  GLuint[3] fIds;
  int fWidth;
  int fHeight;
  VideoPixelFormat fFormat;
  YuvMatrix fMatrix;
  YuvRange fRange;
  long fPtsUs;
  bool fHasFrame;
}
