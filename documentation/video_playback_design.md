# Video Playback over Widget Surfaces (yguilib design proposal)

> As built: see `video_playback_architecture.md`.

Generic, decoder-agnostic film playback in yguilib: software decoding first,
with the interfaces shaped so VAAPI (or similar) hardware decoding can be
added later without changing the component or system.

## Core Ideas

1. **yguilib knows video frames, not decoders.** It gets a frame
   descriptor, a thread-safe frame queue, a clock, a GPU-side
   `VideoTexture`, and a component + system. FFmpeg (later VAAPI) stays in
   `yvidtrim-clibs` behind a producer thread in `source/yvidtrim/`.
   guidemo can demo video with a synthetic test-pattern producer and no
   FFmpeg at all.
2. **Upload YUV planes, convert in a shader**, instead of `sws_scale` to
   RGBA. Per-plane textures plus a YUV->RGB shader are faster in software,
   and the same shader works for hardware frames: a VAAPI/DMA-BUF NV12
   surface imports as one R8 and one RG8 texture, the same layout as the
   software NV12 path.
3. **`VideoTexture` owns frame lifetime.** The decoder hands a frame to
   the texture, which decides when to release it: software frames right
   after upload, hardware frames only once the GPU has finished sampling
   them. Pause needs no special case: the last frame simply stays held.

```
 decoder thread (yvidtrim)            main thread (yguilib)
 +----------------------+   push   +----------------+  popUpTo(now)
 | FFmpeg / VAAPI       |--------->| VideoFrameQueue|-------------+
 | -> VideoFrame        |          +----------------+             |
 +----------------------+   wake (sendAppEvent, first frame)      v
          ^                                              +---------------+
          | seek/pause (app channel)                     |  VideoSystem  |
 +----------------------+                                | timer @ pts   |
 | MainController       |-- clock.pause/resume/seekTo -->| present(f)    |
 +----------------------+                                +-------+-------+
                                                                 v
                                     WidgetPainterSystem -> Renderer
                                     drawVideo(VideoTexture) [YuvPipeline]
```

## 1. Frame Descriptor (`render/video_frame.d`)

No GL and no FFmpeg types, so a producer on another thread can fill it.

```d
enum VideoPixelFormat { rgba8, i420, nv12 /* later: p010, ... */ }
enum YuvMatrix { bt601, bt709, bt2020 }
enum YuvRange  { limited, full }

struct VideoPlane { const(ubyte)* data; int pitch; }

enum VideoFrameStorage { cpu, dmaBuf /* future: vaapi via DMA-BUF */ }

struct DmaBufPlane { int fd; uint offset; uint pitch; ulong modifier; }

struct VideoFrame {
  VideoFrameStorage storage;
  VideoPixelFormat format;
  int width, height;          // luma size; chroma = (w+1)/2 etc.
  YuvMatrix matrix; YuvRange range;
  long ptsUs;                 // presentation time, microseconds
  uint generation;            // bumped by producer on seek/flush
  VideoPlane[3] planes;       // storage == cpu
  DmaBufPlane[3] dmaPlanes;   // storage == dmaBuf (unused in iteration 1)
  uint drmFourcc;             // storage == dmaBuf
  // Returns the buffer to the producer's pool (e.g. av_frame_unref).
  // Must be thread-safe: it is called on the main thread.
  void function(void* ctx) nothrow release;
  void* releaseCtx;
}
```

- The `dmaBuf` fields describe a plain Linux DMA-BUF. VAAPI exports to it
  with `vaExportSurfaceHandle` or `av_hwframe_map` to `DRM_PRIME`, so
  yguilib never depends on libva.
- Adding the variant now keeps the system and component code unchanged
  later. Only `VideoTexture` branches on `storage`.

## 2. Renderer Extension

### `render/video_texture.d`

```d
final class VideoTexture {
  /// Takes ownership of `f`; releases the previously held frame when safe.
  void present(ref VideoFrame f);    // main thread, GL current
  int width() const; int height() const;
  bool hasFrame() const;
  long ptsUs() const;                // pts of the frame being shown
  void destroy();                    // explicit, like Texture/RenderTarget
package(yguilib):
  GLuint[3] planeTex; VideoPixelFormat fmt; YuvMatrix m; YuvRange r;
}
```

On the Renderer:

```d
VideoTexture createVideoTexture();
void drawVideo(VideoTexture vt, RectF dest, RectF srcPx, ColorF tint);
```

### Software upload path (iteration 1)

- Allocate the plane textures (`R8`, `RG8` for the NV12 UV plane, or
  `RGBA8`) only when the size or format changes.
- After that, each frame is a `glTexSubImage2D` with
  `GL_UNPACK_ROW_LENGTH = pitch`. The window requests a GLES 3.0 context,
  which supports both formats and the row-length setting.
- Don't reuse `replaceRgbaTextureImage`: it calls `glTexImage2D` every
  time, which reallocates the texture and inflates telemetry. Add
  `allocPlaneTexture` and `updatePlaneTexture` to `gl_util.d`.
- Release the frame right after upload: `glTexSubImage2D` copies the data
  before it returns.
- Optional later step: two pixel buffer objects (PBOs) in ping-pong for
  asynchronous upload. The API above doesn't change.

### Hardware upload path (future)

- `eglCreateImageKHR` with `EGL_LINUX_DMA_BUF_EXT`, one image per plane,
  then `glEGLImageTargetTexture2DOES` into the same `planeTex[]`.
- Hold the frame until the next `present` and until a `glFenceSync`
  placed after the draw has signalled. Releasing a VAAPI surface while the
  GPU still samples it causes tearing or garbage.
- Needs a small EGL addition to `yguilib-clibs`, with function pointers
  loaded through `SDL_EGL_GetProcAddress`. SDL's GLES context must
  actually be EGL-backed: check that on X11 or force it with the SDL EGL
  hint.
- Keep a software fallback: the import can fail when the driver doesn't
  support the format modifier.

### `YuvPipeline` (`pipelines.d` + `shaders/yuv.frag.glsl`)

- Reuses the textured-quad vertex shader.
- Fragment uniforms: `uY`, `uU`, `uV` (or `uUV`), `uLayout` (i420, nv12
  or rgba), `mat3 uYuvToRgb` and `vec3 uOffset`. The matrix and offset are
  computed on the CPU from the matrix and range.
- Output is opaque: straight-alpha blend with `tint`, no premultiply
  issues.
- `drawVideo` follows `drawImageRegion`: `flush()`, use `ProgramTracker`
  (no GL queries), ignore the Canvas transform, honour `pushClipRect`.
- 10-bit formats (P010) need `EXT_texture_norm16` or an integer-texture
  path. Out of scope for iteration 1; the producer converts to NV12.

## 3. Time and Queue (shared with producers)

**`VideoFrameQueue`**, bounded at about 3 to 8 frames:

- Thread-safe `push`, which blocks or fails when full. That gives
  back-pressure while paused without extra logic.
- Main-thread `popUpTo(nowUs)`: drops and releases late frames, returns
  the newest due one.
- `peekNextPts()` and `flush(newGeneration)`, which releases everything
  with an older generation.
- On `push`, the queue calls a wake callback only for the first frame of
  a generation, or when it goes from empty to non-empty while nobody waits
  on a timer. The callback does `host.sendAppEvent(...)`. This respects
  the "cross-thread only via sendAppEvent" rule without one event per
  frame.

**`MediaClock`**, an interface with a default `SystemClock` (`MonoTime`,
rate, paused flag):

```d
interface MediaClock {
  long nowUs();
  bool paused();
  void pause(); void resume(); void seekTo(long us); void rate(float r);
}
```

Being an interface lets a future audio sink become the master clock.

## 4. Component and System

### `widget/video_components.d`

```d
final class VideoSurface : WidgetComponent {
  VideoFrameQueue queue;     // non-null
  MediaClock clock;          // non-null
  VideoFit fit = VideoFit.contain;   // contain/cover/stretch
  ColorF letterbox = colors.black;
  // read-only status, written by VideoSystem:
  long shownPtsUs() const; int videoW() const; int videoH() const;
package(yguilib):
  VideoTexture tex;          // created lazily by the system
  TimerId timer;
  /// Generation of the last presented frame. A newer queue generation
  /// means a seek is pending: its first frame is shown at once,
  /// ignoring pts and pause.
  uint seenGeneration;
}
```

### `widget/internal/video_system.d`

`VideoSystem : WidgetSystem` uses the `event`, `onTimer` and `render`
phases.

- **event**: the queue's wake event, or a playback state change from the
  controller (a `view` event, or the widget calls `update(visuals)`)
  -> `schedule(w)`.
- **onTimer, or the first frame after a seek**:
  1. Read `now = clock.nowUs()`, then `f = queue.popUpTo(now)`.
  2. If there is a frame: `tex.present(f)`, update the status fields,
     `w.update(WidgetUpdateScope.visuals)`.
  3. If the clock is running, re-arm a one-shot timer for
     `queue.peekNextPts() - now`. If the queue is empty, use a short poll
     interval (or rely on the wake event). If paused, don't re-arm: zero
     CPU while idle.
- **Drawing**: add a `VideoSurface` branch to `WidgetPainterSystem`,
  after the background and before text, `CustomDraw` and children, so
  overlays (trim markers, OSD) draw on top in the right z-order. A
  separate render-phase system would draw outside painter order.
- **`onWidgetReleased`**: stop the timer and `tex.destroy()`, which also
  releases the held frame.

Timing driven by presentation time, instead of a fixed `fps60` repeat,
avoids judder at 24/25/30 fps, stops cleanly on pause and fits the
"zero-CPU idle" rule. Millisecond timer resolution is fine; vsync-locked
pacing could come later.

## 5. Pause, Resume, Seek and Step

```
op          clock                queue / producer          VideoTexture
----------  -------------------  ------------------------  ----------------
pause       pause(): nowUs       fills up, producer        keeps last frame
            frozen               blocks on push            (hw: surface
                                                           stays held)
resume      resume()             unblocks                  system re-arms
                                                           its timer
seek        seekTo(t)            controller tells decoder; first new-gen
                                 decoder flush(gen+1),     frame -> wake ->
                                 decodes from keyframe,    present, even
                                 discards until t          while paused
frame step  seekTo(nextPts)      pop exactly one frame     present
(trimmer)   while paused
EOS/error   -                    producer ->               last frame stays
                                 sendAppEvent(user)        visible
```

Effect on each piece:

- **Renderer**: none, beyond the frame-ownership rule.
- **Component**: needs a clock and generation tracking.
- **System**: handles "show a frame while paused" (seek and step).

Seek and decoder control belong to the yvidtrim controller and decoder,
not yguilib, since they are decoder-specific (keyframes, exact vs fast
seek).

## 6. Rest-of-UI Cost

A dirty tree repaints the whole frame, so at 60 fps everything else is
redrawn every frame too. Acceptable for iteration 1 (text is batched). If
profiling shows it matters, cache the static UI in a `RenderTarget`, or
add a dirty-rect path for `VideoSurface` widgets.

## 7. Suggested Phases

1. `VideoFrame`, `VideoFrameQueue`, `SystemClock`, with headless unit
   tests (generation flush, late-frame dropping, release counting).
2. `VideoTexture` + `YuvPipeline` for I420, NV12 and RGBA. GL tests render
   known YUV values and check them with `readPixels` (601/709,
   limited/full range).
3. `VideoSurface`, `VideoSystem`, painter hook; guidemo "Video" page
   driven by a synthetic colour-bar producer thread with pause, resume,
   seek and step.
4. yvidtrim: `yvidtrim_ffmpeg.[ch]` wrapper (via the `wrap-c-lib` skill)
   and a decoder thread pushing `AVFrame`-backed `VideoFrame`s with zero
   copies.
5. Later: PBO uploads, EGL DMA-BUF import + VAAPI, P010/HDR.

Each phase also updates `ARCHITECTURE.md` (a short "Video" paragraph).
