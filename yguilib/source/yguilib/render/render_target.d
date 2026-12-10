/**
 * GPU offscreen render target: created by `Renderer.createRenderTarget`,
 * drawn into between `Renderer.beginTarget` and `Renderer.endTarget`,
 * then drawn with `Renderer.drawImage(rt.getTexture(), ...)` or read back
 * with `toImage()`.
 */
module yguilib.render.render_target;

import glad2.gles2;
import yguilib.render.internal.gl_util : deleteTexture;
import yguilib.render.image : Image;
import yguilib.render.texture : BorrowedTextureInfo, Texture;

/**
 * RGBA8 color + depth24-stencil8 framebuffer, optionally multisampled.
 *
 * Without MSAA a single FBO renders straight into the color texture.
 * With MSAA, drawing goes to multisampled renderbuffers that
 * `Renderer.endTarget` resolves into the color texture.
 *
 * The color texture holds premultiplied alpha in GL row order (bottom
 * up); `getTexture()` is flagged accordingly so drawing it blends right.
 *
 * RAII rule (as for `Texture`): the GL objects are released only by an
 * explicit `destroy()` on the main thread while the GL context is
 * current. There is no destructor because the GC may finalize the
 * object on any thread or after the context is gone.
 */
final class RenderTarget {
  /// Width in pixels (0 when invalid).
  int getPixelWidth() const {
    return fPixelWidth;
  }

  /// Height in pixels (0 when invalid).
  int getPixelHeight() const {
    return fPixelHeight;
  }

  /// True while the GL objects are allocated and complete.
  bool isValid() const {
    return resolveFbo != 0;
  }

  /// True if drawing is multisampled (resolved at `endTarget`).
  bool isMsaa() const {
    return fSamples >= 2;
  }

  /**
   * Color texture (premultiplied, bottom-up), owned by the target: do
   * not `destroy()` it. A reallocation (resize) or `destroy()`
   * invalidates it and a resize creates a new one, so fetch it again
   * after `Renderer.resizeRenderTarget`. Never null; invalid when the
   * target is invalid. With MSAA it holds the content of the last
   * finished `endTarget`.
   */
  Texture getTexture() {
    return fTex;
  }

  /**
   * Reads the color texture back as a straight-alpha, top-down RGBA8
   * image (rgb un-premultiplied). Must not be called while the target
   * is being drawn into. Main thread only.
   *
   * Returns: the image, or null if the target is invalid.
   */
  Image toImage() {
    assert(active == 0, "toImage() on an active render target");
    if (!isValid()) {
      return null;
    }
    GLint prevRead = 0;
    glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &prevRead);
    auto img = new Image(fPixelWidth, fPixelHeight);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, resolveFbo);
    glPixelStorei(GL_PACK_ALIGNMENT, 4);
    glReadPixels(0, 0, fPixelWidth, fPixelHeight, GL_RGBA,
      GL_UNSIGNED_BYTE, img.pixels.ptr);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, cast(GLuint)prevRead);
    unpremultiply(img.pixels);
    img.flipVertical();
    return img;
  }

  /// Deletes the GL objects. Idempotent. Main thread only.
  void destroy() {
    assert(active == 0, "destroy() on an active render target");
    deleteAttachments();
  }

package(yguilib.render):
  /**
   * Empty target; `samples` >= 2 makes it multisampled. Call
   * `allocate` before use.
   */
  this(int samples) {
    fSamples = samples >= 2 ? samples : 0;
    fTex = new Texture();
  }

  /// Number of `Renderer.beginTarget` frames using this target (0 or 1).
  int active;

  /**
   * Deletes and recreates the attachments with `pw` x `ph` pixels (both
   * positive) and checks completeness (errors are logged). Content is
   * undefined afterwards.
   *
   * Returns: true on success; on failure the target is invalid.
   */
  bool allocate(int pw, int ph, GLuint currentFbo) {
    import yguilib.render.internal.offscreen : AttachmentIds,
      allocateRenderbuffer, allocateTargetTexture, attachAndCheck;

    assert(pw > 0 && ph > 0);
    deleteAttachments();
    glGenFramebuffers(1, &resolveFbo);
    glGenTextures(1, &colorTex);
    allocateTargetTexture(colorTex, pw, ph);
    bool ok;
    if (isMsaa()) {
      ok = attachAndCheck(
        AttachmentIds(resolveFbo, colorTex, 0, 0),
        currentFbo,
        "Render target resolve"
      );
      if (ok) {
        glGenFramebuffers(1, &msaaFbo);
        glGenRenderbuffers(1, &msaaColorRb);
        glGenRenderbuffers(1, &depthStencilRb);
        allocateRenderbuffer(msaaColorRb, GL_RGBA8, fSamples, pw, ph);
        allocateRenderbuffer(
          depthStencilRb, GL_DEPTH24_STENCIL8, fSamples, pw, ph
        );
        ok = attachAndCheck(
          AttachmentIds(msaaFbo, 0, msaaColorRb, depthStencilRb),
          currentFbo,
          "Render target MSAA"
        );
      }
    } else {
      glGenRenderbuffers(1, &depthStencilRb);
      allocateRenderbuffer(depthStencilRb, GL_DEPTH24_STENCIL8, 0, pw, ph);
      ok = attachAndCheck(
        AttachmentIds(resolveFbo, colorTex, 0, depthStencilRb),
        currentFbo,
        "Render target"
      );
    }
    if (!ok) {
      deleteAttachments();
      return false;
    }
    fPixelWidth = pw;
    fPixelHeight = ph;
    BorrowedTextureInfo info;
    info.id = colorTex;
    info.width = pw;
    info.height = ph;
    info.premultiplied = true;
    info.bottomUp = true;
    fTex = Texture.borrowedFromInfo(info);
    return true;
  }

  /// GL name of the color texture (0 when invalid).
  GLuint getTextureId() const {
    return colorTex;
  }

  /// Framebuffer to draw into: the MSAA FBO or the resolve FBO.
  GLuint getDrawFbo() const {
    return isMsaa() ? msaaFbo : resolveFbo;
  }

  /**
   * Blits the MSAA color into the color texture (scissor off when
   * `scissorEnabled`), then binds `restoredFbo` (read and draw). Caller
   * restores the scissor state. Returns: true if it ran (MSAA), false if
   * no-op (caller must bind `restoredFbo`).
   */
  bool resolve(GLuint restoredFbo, bool scissorEnabled) {
    if (!isMsaa() || !isValid()) {
      return false;
    }
    if (scissorEnabled) {
      glDisable(GL_SCISSOR_TEST);
    }
    glBindFramebuffer(GL_READ_FRAMEBUFFER, msaaFbo);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, resolveFbo);
    glBlitFramebuffer(0, 0, fPixelWidth, fPixelHeight, 0, 0, fPixelWidth,
      fPixelHeight, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    glBindFramebuffer(GL_FRAMEBUFFER, restoredFbo);
    return true;
  }

private:
  /// Deletes every GL object and invalidates `fTex`.
  void deleteAttachments() {
    if (fTex.isValid()) {
      fTex.releaseBorrowed();
    }
    deleteFramebuffer(resolveFbo);
    deleteFramebuffer(msaaFbo);
    if (colorTex != 0) {
      deleteTexture(colorTex);
      colorTex = 0;
    }
    deleteRenderbuffer(msaaColorRb);
    deleteRenderbuffer(depthStencilRb);
    fPixelWidth = 0;
    fPixelHeight = 0;
  }

  static void deleteFramebuffer(ref GLuint fbo) {
    if (fbo != 0) {
      glDeleteFramebuffers(1, &fbo);
      fbo = 0;
    }
  }

  static void deleteRenderbuffer(ref GLuint rb) {
    import yguilib.render.internal.offscreen : deleteTrackedRenderbuffer =
      deleteRenderbuffer;
    if (rb != 0) {
      deleteTrackedRenderbuffer(rb);
      rb = 0;
    }
  }

  invariant {
    assert(fTex !is null);
  }

  int fPixelWidth;
  int fPixelHeight;
  /// MSAA sample count (0 = no MSAA).
  const int fSamples;
  /// Resolve FBO (the only FBO without MSAA) and its color texture.
  GLuint resolveFbo;
  GLuint colorTex;
  /// Multisampled FBO and color renderbuffer (MSAA only).
  GLuint msaaFbo;
  GLuint msaaColorRb;
  /// Depth24-stencil8 renderbuffer of the draw FBO.
  GLuint depthStencilRb;
  Texture fTex;
}

private:
/**
 * Converts premultiplied RGBA8 `px` to straight alpha in place:
 * rgb = rgb * 255 / a (rounded, clamped to 255) when a > 0.
 */
void unpremultiply(ubyte[] px) nothrow @safe @nogc {
  for (size_t i = 0; i + 3 < px.length; i += 4) {
    const uint a = px[i + 3];
    if (a == 0 || a == 255) {
      continue;
    }
    foreach (k; 0 .. 3) {
      const uint v = (px[i + k] * 255u + a / 2) / a;
      px[i + k] = cast(ubyte)(v > 255 ? 255 : v);
    }
  }
}

// Un-premultiply rounding and clamping (no GL calls).
unittest {
  ubyte[] px = [
    128, 0, 0, 128,  64, 64, 64, 64,  10, 20, 30, 0,
    200, 100, 50, 255,  90, 10, 0, 80,
  ];
  unpremultiply(px);
  assert(px[0 .. 4] == [255, 0, 0, 128]);
  assert(px[4 .. 8] == [255, 255, 255, 64]);
  assert(px[8 .. 12] == [10, 20, 30, 0]);
  assert(px[12 .. 16] == [200, 100, 50, 255]);
  // 90 * 255 / 80 = 286 -> clamped; 10 * 255 / 80 = 31.9 -> 32.
  assert(px[16 .. 20] == [255, 32, 0, 80]);
}

// Render target drawing, read back, state round trip, nesting, MSAA,
// blitting onto the window and resizing (needs a GL window).
unittest {
  import std.math : abs;
  import yguilib.render.renderer : Renderer;
  import yguilib.render.path2d : Path2d;
  import yguilib.render.canvas_types : FillStyle;
  import yguilib.render.internal.clip_stack : ClipStack;
  import yguilib.render.internal.gl_test_util : GlTestWindow, readAt,
    rectPath;
  import yguilib.render.render_types : ColorF, PointF, RectF;

  auto w = GlTestWindow("test_render_target");
  scope(exit) w.destroy();
  scope(exit) w.endTargets();
  Renderer r = w.getRenderer();

  bool near4(in ubyte[] px, int cr, int cg, int cb, int ca) {
    return abs(px[0] - cr) <= 3 && abs(px[1] - cg) <= 3
      && abs(px[2] - cb) <= 3 && abs(px[3] - ca) <= 3;
  }

  const(ubyte)[] imageAt(in Image img, int x, int y) {
    const size_t o = (cast(size_t)y * img.getWidth() + x) * 4;
    return img.pixels[o .. o + 4];
  }

  // 1. Half-alpha red in the top half reads back straight, row 0 = top.
  RenderTarget rt = r.createRenderTarget(40, 30, false);
  assert(rt !is null && rt.isValid() && !rt.isMsaa());
  scope(exit) rt.destroy();
  RenderTarget b = r.createRenderTarget(20, 20, false);
  assert(b !is null);
  scope(exit) b.destroy();
  RenderTarget ms = r.createRenderTarget(40, 30, true);
  assert(ms !is null && ms.isValid());
  scope(exit) ms.destroy();
  // On a failed assert close open targets before destroying them.
  scope(exit) w.endTargets();
  assert(rt.getPixelWidth() == 40 && rt.getPixelHeight() == 30);
  assert(rt.getTexture().getPremultiplied() && rt.getTexture().getBottomUp());
  assert(rt.getTexture().getWidth() == 40 && rt.getTexture().getHeight() == 30);
  assert(!r.inTarget());
  r.beginTarget(rt, true);
  assert(r.inTarget());
  assert(r.getPixelWidth() == 40 && r.getPixelHeight() == 30);
  r.drawFillRect(RectF(0, 0, 40, 15), ColorF(1, 0, 0, 0.5f));
  r.endTarget();
  assert(!r.inTarget());
  Image img = rt.toImage();
  assert(img !is null && img.getWidth() == 40 && img.getHeight() == 30);
  assert(near4(imageAt(img, 5, 5), 255, 0, 0, 128));
  assert(near4(imageAt(img, 35, 14), 255, 0, 0, 128));
  assert(near4(imageAt(img, 5, 25), 0, 0, 0, 0));

  // 2. Viewport, scissor, fbo, clear color and the clip stack restored.
  GLint fboBefore = 0;
  glGetIntegerv(GL_FRAMEBUFFER_BINDING, &fboBefore);
  r.clearFrame(ColorF(0, 0, 0, 1));
  r.pushClipRect(RectF(10, 10, 50, 50));
  r.beginTarget(rt, true);
  assert(glIsEnabled(GL_SCISSOR_TEST) == GL_FALSE);
  // Unclipped inside the target.
  r.drawFillRect(RectF(0, 0, 40, 30), ColorF(0, 1, 0, 1));
  r.endTarget();
  GLint fboAfter = 0;
  glGetIntegerv(GL_FRAMEBUFFER_BINDING, &fboAfter);
  assert(fboAfter == fboBefore);
  GLint[4] vp;
  glGetIntegerv(GL_VIEWPORT, vp.ptr);
  assert(vp == [0, 0, 320, 240]);
  assert(r.getPixelWidth() == 320 && r.getPixelHeight() == 240);
  assert(glIsEnabled(GL_SCISSOR_TEST) == GL_TRUE);
  GLint[4] box;
  glGetIntegerv(GL_SCISSOR_BOX, box.ptr);
  assert(box == ClipStack.scissorBox(RectF(10, 10, 50, 50), 320, 240, 1));
  GLfloat[4] cc;
  glGetFloatv(GL_COLOR_CLEAR_VALUE, cc.ptr);
  assert(cc == [0, 0, 0, 1]);
  r.drawFillRect(RectF(0, 0, 320, 240), ColorF(1, 1, 1, 1));
  assert(near4(readAt(20, 20), 255, 255, 255, 255));
  assert(near4(readAt(100, 100), 0, 0, 0, 255));
  r.popClipRect();
  img = rt.toImage();
  assert(near4(imageAt(img, 0, 0), 0, 255, 0, 255));
  assert(near4(imageAt(img, 39, 29), 0, 255, 0, 255));

  // 3. Canvas clip and fill style survive a target pass.
  auto cv = r.getCanvas();
  const blue = FillStyle.solid(ColorF(0, 0, 1, 1));
  const green = FillStyle.solid(ColorF(0, 1, 0, 1));
  r.clearFrame(ColorF(0, 0, 0, 1));
  cv.save();
  cv.clip(rectPath(RectF(0, 0, 20, 20)));
  cv.setFillStyle(blue);
  r.beginTarget(rt, true);
  assert(cv.getFillStyle().getColor() == FillStyle.init.getColor());
  cv.setFillStyle(green);
  cv.fill(rectPath(RectF(0, 0, 40, 30)));
  r.endTarget();
  assert(cv.getFillStyle().getColor() == blue.getColor());
  cv.fill(rectPath(RectF(0, 0, 320, 240)));
  assert(near4(readAt(10, 10), 0, 0, 255, 255));
  assert(near4(readAt(100, 100), 0, 0, 0, 255));
  cv.restore();
  img = rt.toImage();
  assert(near4(imageAt(img, 35, 25), 0, 255, 0, 255));

  // 4. Nested: B's texture drawn into A.
  r.beginTarget(rt, true);
  r.beginTarget(b, true);
  assert(r.getPixelWidth() == 20);
  r.drawFillRect(RectF(0, 0, 20, 10), ColorF(1, 0, 0, 1));
  version (assert) {
    import core.exception : AssertError;
    import std.exception : assertThrown;

    // Feedback loop: drawing an active target's texture.
    assertThrown!AssertError(
      r.drawImage(b.getTexture(), RectF(0, 0, 5, 5), ColorF(1, 1, 1, 1))
    );
    assertThrown!AssertError(
      r.drawImage(rt.getTexture(), RectF(0, 0, 5, 5), ColorF(1, 1, 1, 1))
    );
  }
  r.endTarget();
  assert(r.getPixelWidth() == 40 && r.inTarget());
  r.drawImage(b.getTexture(), RectF(0, 0, 20, 20), ColorF(1, 1, 1, 1));
  r.endTarget();
  img = rt.toImage();
  assert(near4(imageAt(img, 5, 5), 255, 0, 0, 255));
  assert(near4(imageAt(img, 5, 15), 0, 0, 0, 0));
  assert(near4(imageAt(img, 30, 5), 0, 0, 0, 0));

  // 5. MSAA vs plain: same interior, MSAA edge has partial alpha.
  auto tri = new Path2d();
  tri.moveTo(PointF(0, 0));
  tri.lineTo(PointF(40, 0));
  tri.lineTo(PointF(0, 30));
  tri.closePath();
  foreach (t; [rt, ms]) {
    r.beginTarget(t, true);
    cv.setFillStyle(FillStyle.solid(ColorF(1, 1, 1, 1)));
    cv.fill(tri);
    r.endTarget();
    img = t.toImage();
    assert(near4(imageAt(img, 3, 3), 255, 255, 255, 255));
    assert(near4(imageAt(img, 36, 26), 0, 0, 0, 0));
  }
  if (ms.isMsaa()) {
    img = ms.toImage();
    bool partial = false;
    foreach (i; 0 .. img.getWidth() * img.getHeight()) {
      const ubyte a = img.pixels[i * 4 + 3];
      partial = partial || (a > 0 && a < 255);
    }
    assert(partial);
  }

  // 6. Blit onto an opaque window: no dark fringe.
  r.beginTarget(rt, true);
  r.drawFillRect(RectF(0, 0, 20, 30), ColorF(1, 1, 1, 0.5f));
  r.drawFillRect(RectF(20, 0, 20, 30), ColorF(1, 0, 0, 0.5f));
  r.endTarget();
  r.clearFrame(ColorF(0, 0, 0, 1));
  r.drawImage(rt.getTexture(), RectF(100, 100, 40, 30), ColorF(1, 1, 1, 1));
  assert(near4(readAt(110, 115), 128, 128, 128, 255));
  assert(near4(readAt(130, 115), 128, 0, 0, 255));
  // A half tint halves the premultiplied color.
  r.clearFrame(ColorF(0, 0, 0, 1));
  r.drawImage(rt.getTexture(), RectF(100, 100, 40, 30),
    ColorF(1, 1, 1, 0.5f));
  assert(near4(readAt(110, 115), 64, 64, 64, 255));

  // 7. Resize only on a pixel size change; destroy is idempotent.
  Texture before = rt.getTexture();
  assert(r.resizeRenderTarget(rt, 39.5f, 29.2f));
  assert(rt.getTexture() is before && rt.getPixelWidth() == 40);
  assert(r.resizeRenderTarget(rt, 64, 48));
  assert(rt.getPixelWidth() == 64 && rt.getPixelHeight() == 48);
  assert(!before.isValid() && rt.getTexture().isValid());
  assert(rt.getTexture().getWidth() == 64);
  assert(!r.resizeRenderTarget(rt, float.nan, 10));
  assert(rt.getPixelWidth() == 64);
  assert(r.createRenderTarget(0, 10, true) is null);
  assert(r.createRenderTarget(float.infinity, 10, true) is null);
  RenderTarget tiny = r.createRenderTarget(0.1f, 0.1f, false);
  assert(tiny.getPixelWidth() == 1 && tiny.getPixelHeight() == 1);
  tiny.destroy();
  tiny.destroy();
  assert(!tiny.isValid() && !tiny.getTexture().isValid());
  assert(tiny.toImage() is null);

  assert(glGetError() == GL_NO_ERROR);
}
