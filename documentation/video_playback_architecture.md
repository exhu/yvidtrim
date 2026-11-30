# Video Playback Architecture (as built, iteration 1)

What the video playback work actually built: software frames presented by
yguilib, fed by a client producer. The original proposal is
`video_playback_design.md`; where the two differ, this file is right.

## 1. Scope

yguilib does presentation only:
- holds decoded frames in a bounded, thread-safe queue;
- shows the frame that is due at a client-supplied media time;
- uploads planes to GL textures and converts YUV to RGB in a shader;
- fits the frame into a widget (contain, cover, stretch) with letterbox;
- shows one stream in any number of widgets (one upload per frame);
- reports each presented frame to the controller as a view event.

yguilib does not:
- decode (no FFmpeg; the producer is the client's code);
- play or mix audio, or own any audio device;
- seek a decoder: the client flushes the queue and tells its producer;
- control the clock: `MediaClock` is read-only for yguilib.

## 2. Modules and Ownership

```
yguilib/source/yguilib/
  video/frame.d          VideoFrame descriptor, formats, releaseFrame,
                         planeCount/planeSize/planeBytesPerPixel (no GL)
  video/frame_queue.d    VideoFrameQueue: bounded FIFO, generations,
                         popDue/popFirst, back-pressure, onWake
  video/clock.d          MediaClock (read-only interface), SystemClock
  render/video_texture.d VideoTexture: one GL texture per plane of the
                         last presented frame; explicit destroy()
  render/internal/yuv_pipeline.d
                         YuvPipeline (yuv.frag.glsl), yuvCoefficients
  render/package.d       Renderer.createVideoTexture, Renderer.drawVideo
  widget/video_components.d
                         VideoStream (queue consumer: pending, texture,
                         timer), VideoSurface view (fit, letterbox,
                         tint), VideoFit, notifyVideoClockChanged
  widget/internal/video_system.d
                         VideoSystem (built in, priority -10): per
                         stream schedule, timer, wake, upload; per
                         view presented event
  widget/internal/widget_painter.d
                         painter hook: drawVideoSurface, fitRect
  widget/builder.d       videoSurface(stream), videoFit, videoTint,
                         videoPresentedEvent
  controls/scrollbars.d  dragEvent: thumb drag start/end view event
source/guidemo/pages/
  video_page.d           Page 12 view: surface, tinted mirror view,
                         progress bar, timecode, transport buttons;
                         owns queue + SystemClock
  video_controller.d     VideoPageController: transport, seek, scrub,
                         presented/EOS handling, onPop() shutdown
  video_producer.d       SyntheticVideoProducer: I420 worker thread
```

Ownership: the client creates the queue and clock (guidemo:
`VideoPageTrackers`), wraps them in one `VideoStream` and passes that
stream to each `VideoSurface` view. `VideoSystem` fills the stream's
`VideoTexture` and pending frame and destroys them when it forgets the
last view of the stream (widget released, component removed or replaced,
window closed, system unregistered).

## 3. Threads and Data Flow

```
 producer thread                 main (GUI) thread
 ---------------                 -----------------
 decode/fill frame
      |
      v  push(f, wait)
 +----------------+  onWake (empty -> non-empty, once until cleared)
 | VideoFrameQueue|----------> UiSystem.sendAppEvent(widgetSystem
 | (mutex, cond)  |              event: VideoSystem, widget, wake)
 +----------------+                     |
      ^   popFirst/popDue               v  MessageBus -> main loop
      |   peekNextPts       +--------------------------+ (no controllers)
      +---------------------| VideoSystem              |
                            |  handleSystemEvent (wake)|
         TimerService ----->|  onTimer (next pts)      |
         one-shot           |  preLayout (clock change)|
                            |  render: present pending |
                            +------------+-------------+
                                         | VideoTexture.present
                                         v (upload, release frame)
                            WidgetPainterSystem.drawVideoSurface
                                         |
                                         v
                            Renderer.drawVideo -> YuvPipeline
```

The producer only touches the queue (`push`, `generation`, `isClosed`) and
`sendAppEvent`. Everything else, including `flush`, `close` and all pops,
is main-thread only.

One consumer per queue, N views:

```
 VideoFrameQueue --pop (once)--> VideoStream  pending, tex, timer,
                                    |         seenGeneration, clockVersion
                                    | one upload per presented frame
              +---------------------+--------------------+
              v                     v                    v
      VideoSurface (view)   VideoSurface (view)   VideoSurface (view)
      fit, letterbox, tint, presentedEventName    (per widget)
```

Pops are destructive, so a queue has exactly one consumer: its
`VideoStream`. `VideoSystem.discover` debug-asserts that two known streams
never share a queue. Any number of widgets show the same stream, each
through its own `VideoSurface`; they all show the same frame at the same
time but may differ in size, placement, fit, letterbox and tint.

## 4. Frame Lifetime and Release

- Whoever holds a `VideoFrame` calls `releaseFrame` exactly once. It is
  idempotent and clears `release`, `releaseCtx` and the plane pointers.
- `push` results:
  - `accepted`: the queue owns the frame; the caller's copy is cleared.
  - `full` (still full after `wait`), `stale` (generation older than the
    queue's) and `closed`: the caller keeps the frame and must release or
    reuse it.
- The queue releases frames on `flush`, `close`, and in `popDue` for late
  frames (all due frames but the newest).
- A popped frame is owned by `VideoStream.pending` until the render
  phase. A newer pop replaces it (the old one is released).
- `VideoTexture.present` copies the planes and releases the frame right
  after the upload, so a cpu frame is never held past the render phase.
- Headless (no renderer), or a stream with no visible view, releases the
  pending frame without uploading.
- `release` callbacks run on the main thread, often under the queue lock:
  they must be thread-safe and must not call back into the queue. The
  guidemo producer therefore never holds its own mutex while calling the
  queue (its release callback takes that mutex).

## 5. Generation and Seek Protocol

1. Controller: `g = queue.flush()` bumps the generation, releases queued
   frames and wakes a producer blocked in `push`.
2. Controller: `clock.seekTo(target)` and tells the producer
   `seek(target, g)`; it records `pendingGeneration = g`.
3. Controller: `notifyVideoClockChanged(widget)` bumps the `clockVersion`
   of the widget's stream and marks the widget for a visuals update; one
   view is enough, the reschedule updates every view of the stream.
4. Producer: frames still in flight with an older generation get `stale`
   and go back to its pool; it then pushes frames of generation `g`.
5. `VideoSystem.takeFrame`: when `queue.generation() != seenGeneration`,
   it takes the queue head with `popFirst`, ignoring pts and pause, so
   the seek target shows at once even while paused. If `pending` already
   holds a frame of the current generation it does not pop again (two
   reschedules before a render would otherwise skip the seek frame).
6. Render: presenting the frame sets `seenGeneration = f.generation`;
   from then on normal pts scheduling applies.
7. The presented event carries `value[0]` = pts, `value[1]` = generation.
   Presented events already in the message bus from before the seek
   still carry the old generation; the controller ignores any with
   `generation < pendingGeneration`, so the position does not jump back.

`seenGeneration` starts at `noGeneration` (`uint.max`), so the very first
frame is treated like a seek and shown at once. A stream without a
visible view that drops its pending frame also updates `seenGeneration`.

## 6. Scheduling

- `VideoSystem` tracks streams, not widgets: each `KnownStream` holds the
  stream and its known view widgets (never empty). Pop, timer, wake and
  upload happen once per stream.
- `schedule(k)` = `takeFrame` + `rearmTimer`; a taken frame marks every
  view for a visuals update. It runs on the wake event, on the stream's
  timer, in `preLayout` when `clockVersion` changed, and when the first
  visible view of a stream is discovered (later views just join).
- Running clock: `popDue(clock.nowUs())` takes the newest due frame and
  drops older ones. Paused clock: nothing is popped (except a new
  generation's first frame).
- `rearmTimer` stops the old timer and starts one one-shot timer at the
  head pts (`(pts - now) / 1000` ms, at least 1). No timer while paused
  and none while the queue is empty, so an idle player costs no CPU.
- Empty queue: the next `push` that makes it non-empty calls `onWake`
  (once until `clearWakePending`, which `handleSystemEvent` calls); the
  wake event reschedules.
- The wake is a `Kind.widgetSystem` event (`WidgetSystem.postSystemEvent`
  is the general helper). The main loop routes it directly to
  `VideoSystem.handleSystemEvent`, bypassing the controller stack, so no
  controller (not even a modal one) sees or blocks it. The wake delegate
  captures the host and a prebuilt wake event on the main thread and
  calls `sendAppEvent` from the producer thread, so the unshared `host`
  field is never read there (it could race `onUnregister`).
- Clients call `notifyVideoClockChanged(w)` after every pause, resume or
  seek; `preLayout` notices the new `clockVersion` and reschedules.
- Wake owner: the wake event names `views[0]` of the stream. When that
  view goes and others remain, `onWake` is re-pointed at the new first
  view, `clearWakePending` is called and the stream rescheduled (a wake
  already posted for the old view is ignored and would stall the queue).
  When the last view goes, the timer, texture, pending frame and `onWake`
  are released.

## 7. Rendering

- Plane textures (`VideoTexture`): RGBA8 one `RGBA8`; I420 three `R8`;
  NV12 `R8` + `RG8`. Chroma planes are `(w + 1) / 2` x `(h + 1) / 2`.
  Textures are reallocated only on a format or size change; uploads honour
  the row pitch.
- `YuvPipeline` uses the texture vertex shader and `yuv.frag.glsl`:
  layout 0 (RGBA) outputs `texture(uY) * uColor`; I420/NV12 sample Y and
  chroma (`uChromaScale` = `(w / 2) / chromaW` for odd sizes), apply
  `uYuvToRgb * (yuv - uOffset)`, clamp, and multiply by `uColor`.
- `yuvCoefficients(matrix, range)`: BT.601, BT.709, BT.2020; limited range
  scales Y by 255/219 and chroma by 255/224. Cached per `ProgramTracker`
  epoch. Blending is straight alpha (as `TexturePipeline`).
- Render: a stream with a pending frame and at least one visible view
  uploads it once into its `VideoTexture`; every visible view with a
  `presentedEventName` then gets its own presented event (in visible
  widget order).
- Painter hook (`WidgetPainterSystem.drawWidget`): after the background
  and before the text label, `drawVideoSurface` draws the stream's
  texture for each view with that view's settings: it fills the content
  rect with `letterbox`, computes `fitRect` from `fit` and draws (with
  `tint`) inside its own
  `pushClipRect(content rect)` (so `cover` overflow is clipped). Nothing
  is drawn before the first upload.
- `Renderer.drawVideo(vt, dest, srcPx, tint)`: like `drawImageRegion`,
  ignores the Canvas transform and Canvas clip, honours `pushClipRect`.
  It flushes batched text first.

## 8. Audio Sync for Clients

yguilib never controls time. A client with audio (the yvidtrim plan)
implements `MediaClock` from the audio device position (for example
atomics written by the audio thread: played samples / rate, minus device
latency) and reports `paused()`. Video then follows audio: late frames are
dropped by `popDue`, early ones wait for their timer. Pause, resume and
seek stay in the client: it stops its audio stream, flushes the queue,
seeks its decoder and calls `notifyVideoClockChanged`. `SystemClock`
(MonoTime, `rate`, `seekTo`) covers clients without audio.

## 9. guidemo Video Page (Page 12, reach with Tab)

- `SyntheticVideoProducer` (daemon thread) fills 1280x720 25 fps I420
  frames (75% colour bars, moving box, frame-number strip) from an
  8-buffer pool into a 4-frame queue; it sends `videoEos` (`value[0]` =
  generation) at the end of the stream. It starts on the first page
  activation, never in tests.
- Controls: Play/Pause, -5 s, +5 s, -1/+1 frame (pause, then seek),
  progress scrollbar (seek in ms; `dragEvent` pauses while dragging and
  resumes afterwards if it was playing), timecode label.
- Mirror view: a small second `VideoSurface` of the main view's
  `VideoStream` in the info card (`VideoFit.cover`, light blue
  `videoTint`, no presented event). The controller notifies only the
  main view; pause, seek and frame step update both.
- `VideoPageController` follows section 5 for every seek, updates
  `positionUs` only from presented events of the pending generation,
  ignores stale EOS, and pauses once EOS was seen and the last frame was
  presented. Play at the end restarts from 0. Leaving the page pauses.
- `VideoPageController.onPop()` stops and joins the producer and calls
  `queue.close()`. `UiSystemImpl.mainEventLoop` pops every controller on
  exit (also on an exception) while the window and GL context are still
  alive, so clients need no extra shutdown call.

## 10. Extension Points

- DMA-BUF / VAAPI: `VideoFrameStorage.dmaBuf` with `dmaPlanes` and
  `drmFourcc` is declared but unused. `VideoTexture.present` would import
  the planes via EGLImage into the same plane textures and hold the frame
  until the next `present`, guarded by a `glFenceSync`, instead of
  releasing it after upload.
- PBO uploads: double-buffered pixel buffer objects in
  `VideoTexture.present` to make the copy asynchronous.
- P010 / HDR: 16-bit plane textures, a new layout in the shader, BT.2020
  PQ/HLG transfer and tone mapping.
- Partial redraw: today a new frame dirties the widget and the whole frame
  is redrawn; a damage-rect path would redraw only the surface.

## 11. Known Limitations / Future Work

- Views are found only among visible widgets; streams are tracked in a
  small linear `KnownStream[]` (view lookup is linear over all views). A
  stream none of whose views was ever shown does not drain its queue; the
  producer then blocks on back-pressure.
- Per-view effects are limited to `fit`, `letterbox` and `tint`; all
  views share one texture, so other effects need a client draw hook.
- Timers have millisecond granularity (the interval rounds down); a timer
  that fires before the pts re-arms for 1 ms, so a frame can show about
  1 ms late.
- A press that the input system drops silently (thumb hidden mid-press)
  sends no scrollbar drag end.

## 12. Testing

All tests run through `meson test` (`yguilib_test`, `guidemo_test`).
- `video/frame.d`, `frame_queue.d`, `clock.d`: release, plane sizes,
  FIFO, flush, stale, popDue, full/close (threaded), onWake, clock math.
- `render/video_test.d`: GL tests of `VideoTexture` and `drawVideo`
  (all formats, odd sizes, padded pitch, orientation, reallocation,
  release, no-ops) in a hidden `GlTestWindow`.
- `render/internal/yuv_pipeline.d`: `yuvCoefficients`.
- `widget/internal/video_system.d`: headless `VideoRig` tests (pause,
  seek, timers, empty-queue wake, late and hidden frames, presented
  event, release); two views of one stream (one pop, one timer, seek
  updates both, view release re-points the wake, per-view presented
  events, one hidden view); the debug shared-queue assert; one GL test of
  a pillarboxed main view plus a tinted stretch view of the same upload.
- `widget/video_components.d`, `widget/builder.d`, `widget_painter.d`
  (`fitRect`), `controls/scrollbars.d` (drag events).
- `source/guidemo/pages/video_*.d`: controller protocol, page sync and
  timecodes, mirror view on the same stream, producer frames and seeks.
