# Video Playback Architecture (as built, iteration 1)

What the video playback work actually built: software frames presented by
yguilib, fed by a client producer. The original proposal is
`video_playback_design.md`; where the two differ, this file is right.

## 1. Scope

yguilib does presentation only:
- holds decoded frames in a bounded, thread-safe queue;
- shows the frame that is due at a client-supplied media time;
- uploads planes to GL textures and converts YUV to RGB in a shader;
- fits the frame into a widget (contain, cover, stretch, zoom) with
  letterbox;
- turns the frame upright and applies its pixel shape
  (`VideoOrientation`), then crops, turns, mirrors and scales it per view
  (`VideoTransform`);
- shows one stream in any number of widgets (one upload per frame);
- reports each presented frame to the controller as a view event.

It also offers an optional decoder-agnostic helper: `VideoProducer` (a
worker thread driving a client `FrameSource`). guidemo adds
`VideoTransport` (main-thread play/pause/seek/step/scrub/EOS over a
`PlaybackClock`).

yguilib does not:
- decode (no FFmpeg; the `FrameSource` is the client's code);
- play or mix audio, or own any audio device;
- seek a decoder itself (`VideoProducer` forwards seeks to the source);
- drive the clock: presentation only reads `MediaClock`.

## 2. Modules and Ownership

```
yguilib/source/yguilib/
  video/frame.d          VideoFrame descriptor, formats, releaseFrame,
                         planeCount/planeSize/planeBytesPerPixel (no GL)
  video/frame_queue.d    VideoFrameQueue: bounded FIFO, generations,
                         popDue/popFirst, back-pressure, onWake
  video/clock.d          MediaClock (read-only), PlaybackClock, SystemClock,
                         ptsFromFrame/frameFromPts
  video/producer.d       FrameSource (client decoder), DecodeStatus,
                         VideoProducer (worker thread, mailbox, onEnd)
  (guidemo) pages/video_transport.d  VideoTransport + VideoTransportParams,
                         TransportState (main-thread playback logic)
  render/video_texture.d VideoTexture: one GL texture per plane of the
                         last presented frame; explicit destroy()
  render/internal/yuv_pipeline.d
                         YuvPipeline (yuv.frag.glsl), yuvCoefficients
  render/renderer.d      Renderer.createVideoTexture, drawVideo,
                         drawTurnedVideo
  widgets/video_comp.d
                         VideoStream (queue consumer: pending, texture,
                         timer, orientation), VideoSurface view (fit,
                         zoom, center, transform, letterbox, tint),
                         VideoFit, VideoPlacement, videoRectFromArea,
                         notifyVideoClockChanged
  widgets/internal/video_system.d
                         VideoSystem (built in, priority -10): per
                         stream schedule, timer, wake, upload; per
                         view presented event
  widgets/internal/widget_painter.d
                         painter hook: drawVideoSurface
  widgets/builder.d      videoSurface(stream), videoFit, videoTint,
                         videoPresentedEvent
  controls/scrollbars.d  dragEvent: thumb drag start/end view event
source/guidemo/pages/
  video_page.d           Page 12 view: surface, tinted mirror view,
                         progress bar, timecode, transport buttons;
                         owns queue + SystemClock
  video_controller.d     VideoPageController: view events ->
                         VideoTransport, model sync, onPop() shutdown
  video_producer.d       SyntheticFrameSource: I420 FrameSource
```

Ownership: the client creates the queue and clock (guidemo:
`VideoPageModels`), wraps them in one `VideoStream` and passes that
stream to each `VideoSurface` view. `VideoSystem` fills the stream's
`VideoTexture` and pending frame and destroys them when it forgets the
last view of the stream (widget released, component removed or replaced,
window closed, system unregistered).

## 3. Threads and Data Flow

```
 producer thread                 main (GUI) thread
 (VideoProducer)                 (VideoTransport in the controller)
 ---------------                 -----------------
 FrameSource.next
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
                            Renderer.drawTurnedVideo -> YuvPipeline
```

The producer only touches the queue (`push`, `getGeneration`) and
`sendAppEvent` (in `VideoProducer`'s `onEnd` delegate). Everything else,
including `flush`, `close`, all pops and `VideoTransport`, is main-thread
only.

One consumer per queue, N views:

```
 VideoFrameQueue --pop (once)--> VideoStream  pending, tex, timer,
                                    |         seenGeneration, clockVersion
                                    | one upload per presented frame
              +---------------------+--------------------+
              v                     v                    v
      VideoSurface (view)   VideoSurface (view)   VideoSurface (view)
      fit, letterbox, tint, presentedEvent        (per widget)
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
  they must be thread-safe and must not call back into the queue.
  `VideoProducer` holds no lock while calling the source or the queue, so
  `release` may lock the source's pool (as `SyntheticFrameSource` does).

## 5. Generation and Seek Protocol

`VideoTransport.seekTo` implements steps 1-3 (step 3 through its
`onClockChanged` delegate); `onPresented` / `onEnd` implement step 7.

1. Controller: `g = queue.flush()` bumps the generation, releases queued
   frames and wakes a producer blocked in `push`.
2. Controller: `clock.seekTo(target)` and tells the producer
   `seek(target, g)`; it records `pendingGeneration = g`.
3. Controller: `notifyVideoClockChanged(widget)` bumps the `clockVersion`
   of the widget's stream and marks the widget for a visuals update; one
   view is enough, the reschedule updates every view of the stream.
4. `VideoProducer`: frames still in flight with an older generation get
   `stale` and are released; it calls `FrameSource.seek(target)` and then
   pushes frames of generation `g`.
5. `VideoSystem.takeFrame`: when
   `queue.getGeneration() != seenGeneration`, it takes the queue head with
   `popFirst`, ignoring pts and pause, so the seek target shows at once
   even while paused. If `pending` already
   holds a frame of the current generation it does not pop again (two
   reschedules before a render would otherwise skip the seek frame).
6. Render: presenting the frame sets `seenGeneration = f.generation`;
   from then on normal pts scheduling applies.
7. The presented event (`ViewEventDef!VideoPresented`) carries
   `VideoPresented(ptsUs, generation)` in `ViewData.payload`. It is sent
   before step 6, see "One render per frame".
   Presented events already in the message bus from before the seek
   still carry the old generation; the controller ignores any with
   `generation < pendingGeneration`, so the position does not jump back.
   End-of-stream reports (`onEnd`) are filtered the same way.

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
- Running clock: `popDue(clock.getNowUs())` takes the newest due frame and
  drops older ones. Paused clock: nothing is popped (except a new
  generation's first frame).
- `rearmTimer` stops the old timer and starts one one-shot timer at the
  head pts (`(pts - now) / rate / 1000` ms, at least 1; `rate` is
  `clock.getRate()`, at least 0.01). No timer while paused and none while
  the queue is empty, so an idle player costs no CPU.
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
  uploads it once into its `VideoTexture`.
- One render per frame: taking a frame sends the presented event to every
  view with a non-null `presentedEvent` that was visible in the last render
  (in visible widget order), then a system event (`showCode`) to
  `VideoSystem`, which marks the views for update. Events keep their order,
  so the controller has already moved its timecode when the views get dirty,
  and one render shows both:

  ```
  timer: take frame -> [presented] [showCode]   nothing dirty, no render
  next step: presented -> controller updates; showCode -> views dirty
             -> one render
  ```

  Without an event the views are marked at once. A view that was not visible
  in the last render gets its event while it is drawn, and so a second render.
- Painter hook (`WidgetPainterSystem.drawWidget`): after the background
  and before the text label, `drawVideoSurface` draws the stream's
  texture for each view with that view's settings: it fills the content
  rect with `letterbox`, gets the video rect from `videoRectFromArea`
  (display size after orientation and `transform`, plus `fit`, `zoom` and
  `center`) and draws (with `tint`) inside its own
  `pushClipRect(content rect)` (so `cover` and `zoom` overflow is
  clipped). `zoom` snaps the rect to whole physical pixels. Nothing is
  drawn before the first upload.
- `Renderer.drawVideo(vt, dest, srcPx, tint)`: like `drawImageRegion`,
  ignores the Canvas transform and Canvas clip, honours `pushClipRect`.
  It flushes batched text first. `drawTurnedVideo` adds clockwise quarter
  turns; a negative `srcPx` width or height mirrors that axis.

## 8. Audio Sync for Clients

yguilib never controls time. A client with audio (the yvidtrim plan)
implements `PlaybackClock` from the audio device position (for example
atomics written by the audio thread: played samples / rate, minus device
latency); its `pause`, `resume` and `seekTo` drive the audio stream.
Video follows audio: `popDue` drops late frames, early ones wait for
their timer. `VideoTransport` takes such a clock unchanged. `SystemClock`
(MonoTime, `rate`, `seekTo`) covers clients without audio.

## 9. guidemo Video Page (Page 12, reach with Ctrl+Tab)

- Uses the yguilib helpers: `SyntheticFrameSource` (a `FrameSource`)
  fills 1280x720 25 fps I420 frames (colour bars, moving box, frame
  number strip) from an 8-buffer pool; a `VideoProducer` pushes them into
  a 4-frame queue; its `onEnd` sends `fEvents.eos` (`VideoEos(generation)`)
  via `sendAppEvent`. Both start on the first activation, never in tests.
- Controls: Play/Pause, -5 s, +5 s, -1/+1 frame (pause, then seek),
  progress scrollbar (seek in ms; `dragEvent` pauses while dragging and
  resumes afterwards if it was playing), timecode label.
- Mirror view: a small second `VideoSurface` of the main view's
  `VideoStream` in the info card (`VideoFit.cover`, light blue
  `videoTint`, no presented event). The controller notifies only the
  main view; pause, seek and frame step update both.
- `VideoPageController` maps view events onto a `VideoTransport` (from
  fluent `VideoTransportParams`) and copies its `TransportState` into
  `VideoPageModel`. The transport follows section 5, ignores stale
  presented/EOS reports and pauses once EOS was seen and the last frame
  shown. Play at the end restarts from 0. Leaving the page pauses.
- `onPop()` calls `transport.close()` (stops and joins the producer,
  closes the queue). `UiSystemImpl.mainEventLoop` pops every controller
  on exit (also on an exception) while the window and GL context are
  still alive, so clients need no extra shutdown call.

## 10. Writing a Decoder

A client implements `FrameSource`; `VideoProducer` calls it on its
worker thread and does the rest (commands, generations, push retries,
releasing rejected frames, one `onEnd` per generation).
- `seek(ptsUs)`: the next frame is the one at (or nearest) the target;
  precise seeking is the source's job.
- `next(ref f)`: fills `f` (format, size, pts, planes, `release`; the
  producer sets `generation`) and returns `frame`; `again` when nothing
  is ready within about 20 ms (so stop and seek stay prompt);
  `endOfStream` past the last frame; `failed` on a decode error.
- Back-pressure: the queue capacity (plus the frame being pushed and the
  stream's pending one) bounds the frames in flight, so a frame pool
  needs only a few buffers more than the queue holds.

FFmpeg sketch (pseudo-code; bindings via the `wrap-c-lib` skill):
```
seek(target):
  av_seek_frame(fmt, stream, toStreamTs(target), AVSEEK_FLAG_BACKWARD)
  avcodec_flush_buffers(codec)          // at a keyframe <= target
  dropBefore = target                   // next() drops earlier frames
next(f):
  until the ~20 ms budget is used up:
    r = avcodec_receive_frame(codec, av)
    if r == EAGAIN: av_read_frame + avcodec_send_packet (null packet
                    at end of file to drain); continue
    if r == AVERROR_EOF: return endOfStream
    if r < 0: return failed
    pts = av.best_effort_timestamp in stream time_base -> us
    if pts < dropBefore: av_frame_unref(av); continue
    f: format, size, pts; planes[i] = av.data[i] / av.linesize[i];
       matrix/range from av.colorspace / av.color_range;
       release = av_frame_free wrapper, releaseCtx = av
    av = av_frame_alloc()               // the old one is owned by f
    return frame
  return again
```
`release` may run on any thread (often under the queue lock): it only
frees the `AVFrame` (or returns it to a pool), never calls the queue.

## 11. Extension Points

- VAAPI decoding is implemented as a download path: the FFmpeg wrapper
  copies each hardware surface to system memory (NV12) and the frame
  takes the normal `cpu` upload path (`--sw-decode` disables it).
  Zero-copy presentation is still future work (next item).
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

## 12. Known Limitations / Future Work

- Views are found only among visible widgets; streams are tracked in a
  small linear `KnownStream[]` (view lookup is linear over all views). A
  stream none of whose views was ever shown does not drain its queue; the
  producer then blocks on back-pressure.
- Per-view effects are limited to placement (`fit`, `zoom`, `center`),
  `transform`, `letterbox` and `tint`; all views share one texture, so
  other effects need a client draw hook.
- Timers have millisecond granularity (the interval rounds down); a timer
  that fires before the pts re-arms for 1 ms, so a frame can show about
  1 ms late.
- A press that the input system drops silently (thumb hidden mid-press)
  sends no scrollbar drag end.

## 13. Testing

All tests are D unittests, run through `dub test --compiler=ldc2`.
- `video/frame.d`, `frame_queue.d`, `clock.d`: release, plane sizes,
  FIFO, flush, stale, popDue, full/close (threaded), onWake, clock math,
  pts/frame conversions, `PlaybackClock`.
- `video/producer.d`: fake source (fill, prompt stop, seek generation,
  one `onEnd` per generation, failure, closed queue, all released).
- guidemo `pages/video_transport.d`: play/pause, seek clamp, frame steps,
  drag, stale presented/EOS, pause at end, close; a seek with a real
  producer.
- `render/video_test.d`: GL tests of `VideoTexture` and `drawVideo`
  (all formats, odd sizes, padded pitch, orientation, reallocation,
  release, no-ops) in a hidden `GlTestWindow`.
- `render/internal/yuv_pipeline.d`: `yuvCoefficients`.
- `widgets/internal/video_system.d`: headless `VideoRig` tests (pause,
  seek, timers, empty-queue wake, late and hidden frames, presented
  event, release); two views of one stream (one pop, one timer, seek
  updates both, view release re-points the wake, per-view presented
  events, one hidden view, announcing before showing); the debug
  shared-queue assert; one GL test of
  a pillarboxed main view plus a tinted stretch view of the same upload.
- `widgets/video_comp.d` (`videoRectFromArea`), `widgets/builder.d`,
  `controls/scrollbars.d` (drag events).
- `source/guidemo/pages/video_*.d`: controller protocol, page sync and
  timecodes, mirror view on the same stream, `SyntheticFrameSource`
  frames and pool, a `VideoProducer` over it (fill, seek, release).
