# Phase 02: VideoTexture + YuvPipeline (GL)

Part of `plans/video-playback.md` (read its "Shared Rules" and "Notes").
Background: `documentation/video_playback_design.md` section 2. Depends
on phase 01 (`yguilib.video.frame`: `VideoFrame`, `VideoPixelFormat`,
`YuvMatrix`, `YuvRange`, `releaseFrame`, plane helpers).

Read first: `render/texture.d`, `render/package.d` (`createTexture`,
`drawImageRegion`, `initialize`, `destroy`, `textureUv`),
`render/internal/pipelines.d` (`TexturePipeline`, `ProgramMesh`),
`render/internal/gl_util.d` (`uploadRgbaTexture`,
`replaceRgbaTextureImage`, telemetry), `internal/assets.d`, the shaders
`texture.vert.glsl` and `texture.frag.glsl`, and
`render/internal/gl_test_util.d` with `render/package_test.d` for the GL
test pattern. The context is GLES 3.0 (`#version 300 es`).

## 1. gl_util.d
- `GLuint allocPlaneTexture(int bpp, int w, int h)`: bpp 1 means
  `GL_R8`/`GL_RED`, 2 means `GL_RG8`/`GL_RG`, 4 means `GL_RGBA8`/`GL_RGBA`.
  Uses `glTexImage2D` with null data, linear filtering, clamp-to-edge,
  telemetry alloc, and leaves no texture bound.
- `void updatePlaneTexture(GLuint id, int bpp, const(void)* data, int w,
  int h, int pitch)`: `glTexSubImage2D` with `GL_UNPACK_ALIGNMENT` 1 and
  `GL_UNPACK_ROW_LENGTH = pitch / bpp` when it isn't tight. Reset both
  afterwards (alignment back to 4, which the RGBA path expects).
- Reuse `deleteTexture` for deletion.

## 2. render/video_texture.d (module `yguilib.render.video_texture`)
`final class VideoTexture`, created by `Renderer.createVideoTexture()`.
The constructor is `package(yguilib)`.
- `void present(ref VideoFrame f)`: main thread, GL current. Assert
  `f.storage == VideoFrameStorage.cpu` and `hasPixels(f)`.
  - Reallocate the plane textures only when the format or size changes.
  - Upload each plane, store the pts, matrix and range, then call
    `releaseFrame(f)`.
  - Doc: software frames are released right after upload. A future
    `dmaBuf` frame is imported via EGLImage into the same plane textures
    and held until the next `present`, plus a `glFenceSync`.
- `int width() const`, `int height() const`, `bool hasFrame() const`,
  `long ptsUs() const`, `VideoPixelFormat format() const`.
- `void destroy()`: idempotent, main thread, deletes the plane textures.
- `package(yguilib)`: `GLuint[3] planeIds`, `YuvMatrix matrix`, `YuvRange
  range` getters.
- RAII doc like `Texture`: no destructor.

## 3. Shader + assets
- `yguilib/assets/yguilib/shaders/yuv.frag.glsl`: inputs match
  `texture.vert.glsl` (check its varyings).
  - Uniforms: `sampler2D uY, uU, uV`; `int uLayout` (0 rgba, 1 i420, 2
    nv12); `mat3 uYuvToRgb`; `vec3 uOffset`; `vec4 uColor`.
  - rgba: `tex(uY)`. i420: y = `uY.r`, u = `uU.r`, v = `uV.r`. nv12: u, v
    = `uU.rg`.
  - Output `rgb = clamp(uYuvToRgb * (yuv - uOffset))`, alpha 1, times
    `uColor`.
- `internal/assets.d`: add `yuvFragmentShaderSource`. Register the shader
  file in meson if assets are listed there (check how `texture.frag.glsl`
  is referenced).

## 4. YuvPipeline (render/internal/pipelines.d)
- Struct modelled on `TexturePipeline`: `initialize(ProgramTracker*)`,
  `destroy()`.
- `draw(in GLuint[3] ids, VideoPixelFormat fmt, YuvMatrix m, YuvRange r,
  in TexturedQuad q, Viewport vp)`: binds units 0..2, sets the uniforms
  (cache the matrix per program epoch only if `ProgramTracker` offers
  it), uses the straight blend from `TexturePipeline.setupBlendForMode`,
  then sets the active texture back to unit 0 and unbinds.
- `static void yuvCoefficients(YuvMatrix, YuvRange, out float[9] mat, out
  float[3] offset)`: a pure function.
  - Limited range: Y offset 16/255 scale 255/219, chroma offset 128/255
    scale 255/224.
  - Full range: chroma offset 128/255.
  - Kr/Kb: 601 is 0.299/0.114, 709 is 0.2126/0.0722, 2020 is 0.2627/0.0593.
  - Column-major layout for `glUniformMatrix3fv`, so document it.
- If `pipelines.d` would exceed the line limit (see the `check` skill),
  put the pipeline in `render/internal/yuv_pipeline.d`.

## 5. Renderer (render/package.d)
- `VideoTexture createVideoTexture()`: returns null when not initialized.
- `void drawVideo(VideoTexture vt, RectF dest, RectF srcPx, ColorF
  tint)`: no-op if not initialized, null, or `!vt.hasFrame()`. Otherwise
  `flush()`, then the UV from `srcPx` (as in `textureUv`; the texture is
  top-down), then the pipeline with `logicViewport()`. The Canvas
  transform is ignored and the `pushClipRect` scissor applies, the same
  as `drawImageRegion`. Document this.
- Initialize and destroy the `YuvPipeline` together with the other
  pipelines.

## Tests
GL tests in a new `render/video_test.d` (add to meson the way
`package_test.d` is added) or in `package_test.d` if it stays under the
line limit. Use the `gl_test_util` helpers and remember the AGENTS.md
`scope(exit)` rule for targets.
- `yuvCoefficients` (no GL): limited bt709 Y=235, U=V=128 maps to white
  ~1.0; Y=16 maps to black; full-range bt601 known values.
- For each format, build a small frame (for example 6x4 and an odd 5x3)
  in memory with known colours: white, black, 75% red per BT.709 limited
  (Y=63, U=102, V=240). Present it, `drawVideo` 1:1, `readPixels`, and
  check within ±3.
- RGBA path round trip.
- A pitch larger than the width (padding filled with garbage) still draws
  correctly.
- A size change reallocates the textures (new ids or sizes reported).
- The release callback ran exactly once per `present`.
- `destroy()` is idempotent; `drawVideo` with null or empty input is a
  no-op.

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.

## Report
Summarise the API as built and any deviations in a few lines, and append
the deviations to "Notes" in `plans/video-playback.md`.
