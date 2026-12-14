# Render API Refactoring Report: Custom OpenGL Interop

How to make `yguilib/source/yguilib/render/` coexist with application
OpenGL ES code and shaders, and what to change in the public API.

## 1. Why raw GL and the renderer clash today

### 1.1 Tracked state is never queried

`Renderer` tracks GL state and never reads it back (`renderer.d` module
doc, `getTargetState`):

- bound framebuffer, viewport, clear color, scissor (`ClipStack`);
- current program and a uniform-cache epoch (`ProgramTracker`,
  `internal/gl_util.d`).

Custom code that calls `glUseProgram`, `glBindFramebuffer`,
`glViewport` or `glScissor` makes that record wrong without any error.
The renderer then skips `glUseProgram` because it believes its program
is still bound, and skips uploading uniforms such as `uResolution`, so
the next draw uses the wrong program or wrong uniforms. In debug builds
the `getTargetState` assert fires later, far from the cause.

### 1.2 Text drawing is deferred

Glyph quads wait in `fTextBatch` until a flush. Raw GL issued before that
flush ends up behind text drawn earlier. `flush()` is public, but only
its doc comment mentions this.

### 1.3 GL state left bound

- The renderer leaves its VAO bound. If user code then calls
  `glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, ...)`, that changes the
  renderer's VAO. This is the worst hazard: it corrupts later draws.
- `Canvas.clip()` works through the stencil buffer
  (`internal/stencil_ops.d`). User draws are silently clipped by it. If
  user code changes `glStencilFunc`/`glStencilOp`/`glStencilMask`, the
  clip breaks for the rest of the frame.
- The renderer sets blend, depth and cull state before its own draws
  (`setupAlphaBlendState`, `TexturePipeline.setupBlendForMode`), so
  changes there do little harm. The active texture unit and the scissor
  are a different matter.

### 1.4 No texture interop in either direction

- `Texture`'s constructor, `getId()` and `borrowedFromInfo` are all
  `package(yguilib)`.
- `RenderTarget.getTextureId()` and `getDrawFbo()` are package-only too.

So an application cannot draw its own GL texture through `Canvas`, and
cannot feed a yguilib texture or render target to its own shader.

### 1.5 Missing coordinates

Custom code needs the pixel rect, the pixel scissor box, the
stencil-clip state and the current `Canvas` transform. A `CustomDraw`
delegate is called with a translated canvas, but the transform and clip
are not public.

## 2. Proposed public API

### A. Scoped native-GL block (the core change)

```d
/// Snapshot handed to user GL code; pixel values use GL's
/// bottom-left origin.
struct NativeGlContext {
  GLuint framebuffer;        // bound: draw into it, don't rebind
  int[4] viewport;           // pixels
  bool scissorEnabled;
  int[4] scissorBox;         // pixels, already applied
  bool stencilClipActive;    // Canvas.clip() in effect
  int stencilRef;            // honour the clip with
  int stencilMask;           //   glStencilFunc(GL_EQUAL, ref, mask)
  float totalScaling;
  float[16] logicToClip;     // ortho * Canvas transform, column-major
  RectF destPixels;          // the requested rect, in pixels
  bool premultipliedTarget;  // true inside a RenderTarget
}

// Renderer (or Canvas, which adds its transform and clip):
void nativeDraw(RectF logicRect,
  scope void delegate(in NativeGlContext) fn);
```

What `nativeDraw` does:

- Before: `flush()`, `glBindVertexArray(0)`,
  `glActiveTexture(GL_TEXTURE0)`. Return early if `logicRect` is
  off-screen or fully clipped.
- After (also on exceptions):
  - `fPrograms.invalidate()` (also resets the uniform-cache epoch);
  - re-bind the tracked framebuffer, viewport and clear color;
  - `clipStack.reapply(...)`, and `Canvas` re-applies its stencil clip;
  - reset `glStencilMask`, color mask and pixel-store state.
- Debug builds: compare `SavedTargetState.capture()` with the tracked
  state before restoring, and assert with a clear message, e.g.
  "native draw changed the framebuffer and didn't restore it".

Contract: inside the block any GL state may change except the bound
framebuffer, unless it is put back. The renderer resets everything
else afterwards. This is easier to explain and much harder to break
than "save and restore exactly what you touch".

Lower-level escape hatch: a public `Renderer.invalidateGlState()` (the
same restore, without the delegate) for code that cannot live inside a
callback.

### B. Texture interop

- Make `Texture.getId()` public (perhaps renamed `getGlName()`), plus
  `getPremultiplied()` and `getBottomUp()`: user shaders need the alpha
  and row-order conventions.
- Add public `Renderer.wrapTexture(in ExternalTextureInfo)` built on
  `borrowedFromInfo`, with fields `id`, `w`, `h`, `premultiplied`,
  `bottomUp` and `owned: bool`. With `owned`, `destroy()` deletes the
  GL texture; borrowed behaves as it does now.

This enables the cleanest pattern, with no state juggling at all:

```
user shaders --> user FBO --> wrapTexture --> Canvas.drawImage
                                              (clip, transform,
                                               shadow, alpha)
```

### C. RenderTarget access

A public `Texture.getGlName()` is enough to sample a `RenderTarget`. To
render custom GL into one, use `beginTarget(rt)` with `nativeDraw`; the
context's `framebuffer` field gives the FBO. Document that targets have
a depth24-stencil8 buffer (useful for 3D). Consider an option to create
one without stencil, or with depth only.

### D. Widget-level integration

`CustomDraw` code calls `canvas.nativeDraw(localRect, ...)`. The rect
gets the canvas translation applied, so it stays in widget-local
coordinates. Under rotation the scissor box covers only the bounding
box, so shaders should use `logicToClip` and the stencil fields.

### E. Lifetime and capabilities

- Public `Renderer.onBeforeDestroy(delegate)` hook, so user GL objects
  are freed while the context is still current. This fits the existing
  "explicit `destroy()`, no destructor" rule.
- Public read-only capabilities: `maxTextureSize`, `maxSamples`, the
  GLES/GLSL version (`#version 300 es`), and an extension check.
- Documented rules: main thread only, GL calls through `glad2.gles2`
  only (same loader, same function pointers as the application).

### F. Optional, larger: user shaders inside the Canvas pipeline

`Canvas.setFillStyle(FillStyle.shader(CustomShader))`, where the user
supplies only a fragment-shader body. yguilib links it with its own
vertex shader and standard uniforms (`uResolution`, transform,
paint-space uv) and passes a uniform callback. The program goes through
`ProgramTracker`, so no invalidation is needed. Shapes, clipping,
shadows and dashes then all work with custom shading. Best result for
2D effects, but a bigger job; do it after A and B.

## 3. Suggested order

1. B: public texture id plus `wrapTexture`. Small, and fully covers the
   "render offscreen, then draw the image" case.
2. A: `nativeDraw` and `invalidateGlState`, with the debug check.
   Covers drawing directly into the current target.
3. D and E: `CustomDraw` integration and lifetime hooks.
4. F: custom-shader paint, if 2D shader effects are a goal.

## 4. Testing and docs

Each step gets a GL test in `renderer_test.d`: inside a native block,
bind a foreign program, VAO and stencil state, then check that the next
`fillRect` and text draws produce correct pixels. In debug builds this
checks the restore itself, not just the debug assert.

`ARCHITECTURE.md` needs a short entry on the native-GL contract.
