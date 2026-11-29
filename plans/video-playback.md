# Video Playback (iteration 1, software frames)

Decoder-agnostic video presentation in yguilib plus a guidemo Video page
fed by a synthetic producer. Design: `documentation/video_playback_design.md`.

## Goals
- yguilib presents frames only: no decoder, no audio library.
- Sync via a read-only `MediaClock` supplied by the client, so yvidtrim can
  later make audio the master clock without changing yguilib.
- Formats: I420, NV12, RGBA (CPU storage); `dmaBuf` declared for later.
- guidemo page: play/pause/resume, seek +-5 s, frame step, progress
  scrollbar with live scrubbing (pause during drag, resume after),
  timecode label. Controller learns the shown frame from a per-frame view
  event (`[pts, generation]`).

## Shared Rules (every phase)
- Read `AGENTS.md` and `codestyle.md` first; follow `.editorconfig`.
- 80-col lines, null-safety asserts/invariants, `package(yguilib)` for
  internals, no `public import`, no `package.d`.
- GL objects: explicit main-thread `destroy()`, no destructors.
- Cross-thread to GUI only via `UiSystem.sendAppEvent`.
- Verify with `rdmd .agents/skills/build-and-test/scripts/run_verify.d
  --checks` (never run tests without a timeout).
- Do not commit. Keep existing comments and docstrings.

## Phases
```
phase  file                     content                          status
-----  -----------------------  -------------------------------  -------
01     video-playback-01.md     frame, queue, clock (no GL)      done
02     video-playback-02.md     VideoTexture + YuvPipeline (GL)  done
03     video-playback-03.md     VideoSurface + VideoSystem       done
04     video-playback-04.md     guidemo Video page, scrollbar    done
05     video-playback-05.md     documentation                    pending
```

## Notes
(phases append deviations from the plan here)

Phase 01 (codestyle.md forbids `out` params and multiple constructors):
- `planeSize(fmt, plane, w, h)` returns `PlaneSize { int width; int
  height; }` instead of `out pw, out ph`.
- `VideoFrameQueue.popDue(long nowUs)` and `popFirst()` return
  `Nullable!VideoFrame`; `peekNextPts()` returns `Nullable!long`. The
  caller owns a returned frame and must `releaseFrame` it.
- `SystemClock` has only `this()` (MonoTime); the test source is set with
  `nowUsSource(long delegate())`, which keeps media time continuous.
- Accepted `push` clears `f.release`, `f.releaseCtx` and the plane
  pointers. `release` callbacks run under the queue lock, so they must
  not call back into the queue. `flush` also resets the debug pts-order
  tracking.
- ARCHITECTURE.md is not updated here (it is at 249/250 lines); phase 05
  adds `video/` to it.

Phase 02 (codestyle: no `out` params, > 5 params take a struct):
- `updatePlaneTexture(GLuint id, const ref PlaneImage img)` with
  `PlaneImage { data, bpp, w, h, pitch }` (like `RgbaSubImage`);
  `allocPlaneTexture(bpp, w, h)` as planned. Telemetry records a plane
  as `ceil(w * bpp / 4)` x `h` RGBA texels (it assumes 4 bytes/texel).
- The pipeline lives in `render/internal/yuv_pipeline.d` (keeps the
  video imports out of the 1137-line `pipelines.d`).
- `YuvPipeline.draw(in YuvPlanes p, in TexturedQuad q, in Viewport vp)`
  with `YuvPlanes { GLuint[3] ids; format; matrix; range; width;
  height; }`; `Renderer.drawVideo` builds it from the `VideoTexture`
  package getters.
- `static YuvCoefficients yuvCoefficients(YuvMatrix, YuvRange)` returns
  `YuvCoefficients { float[9] mat /* column-major */; float[3] offset; }`.
  Matrix, offset and chroma scale are cached per `ProgramTracker` epoch.
- Extra shader uniform `vec2 uChromaScale` = `(w / 2) / chromaW`, so odd
  sizes sample chroma at the right place.
- rgba layout outputs `texture(uY) * uColor` (keeps texture alpha).
- The plan's "75% red" Y=63, U=102, V=240 is 100% red in BT.709 limited;
  tests check it as (255, 0, 0) and 75% red as Y=51, U=109, V=212 ->
  (191, 0, 0).

Phase 03:
- `VideoSurface.seenGeneration` starts at `noGeneration` (`uint.max`),
  so the first frame is shown at once, like a seek, even while paused.
- `schedule` does not `popFirst` again while `pending` already holds a
  frame of the current generation (two reschedules before a render would
  otherwise skip the seek frame); a running clock may still replace it
  with a due frame.
- Status fields are package `fShownPtsUs`, `fVideoWidth`,
  `fVideoHeight`, `fHasFrame`; `clockVersion` is package too.
  `tex`, `pending`, `queue` and `clock` are `@SerIgnore`.
- Without a renderer (headless) a visible surface's pending frame is
  released without upload but still counts as presented: status fields
  and the presented event are updated. Hidden surfaces only update
  `seenGeneration` and release the frame.
- The presented event goes through `passViewEvent` (view renaming, then
  `host.sendAppEvent`), like VirtList's metrics event.
- Wake event: view event `"yguilib.videoSystem.wake"` with the widget.
  The system consumes it, but `UiSystemController` sits at the bottom of
  the controller stack, so user controllers see it first (unconsumed by
  `DefaultController`). A controller that consumes every view event
  would starve the wake.
- Tracking is a small `KnownSurface[]` (linear search), discovered from
  `ctx.visibleWidgets` in `preLayout` and `render`; entries whose
  `videoSurface` was removed or replaced are forgotten.
- Builder: `videoSurface(queue, clock)`, `videoFit(fit)`,
  `videoPresentedEvent(name)`.

Phase 04:
- Scrollbar drag events: `ScrollbarRegistration.withDragEventName` and
  `ScrollbarBuilder.dragEvent`. The view only records state;
  `ScrollbarWidgetView.takeDragChanges()` returns unreported
  `isDragging` flips, and the controller emits them (value 1/0) after
  each scrollbar event, in `updateView` (zero range ends a drag) and in
  `unregisterViewWidget` (widget release ends a drag). A press that the
  input system drops silently (thumb hidden mid-press) still sends no
  thumb up, so no drag end either.
- `SyntheticVideoProducer(ui, queue, in SyntheticVideoFormat fmt)`: the
  planned `w/h/fps/durationUs` default params became a struct with
  fluent `with...` setters (codestyle: no defaults, <= 3 ctor params).
  Chroma pitch is `width / 2`. Only the box rect is restored per buffer;
  the strip is redrawn in full each frame.
- `videoEos` carries `value[0]` = generation; stale ones are ignored.
  EOS arrives while the queue still holds frames, so the controller sets
  `VideoPageModel.endOfStream` (new field) and pauses only once the last
  frame (`duration - frameDur`) is presented.
- Drag pause sets `playing = false` (button shows "Play") until the drag
  end resumes. Leaving the page pauses; returning does not resume.
- Shutdown: no UiSystem/controller shutdown hook exists. The worker is a
  daemon thread, and `main` calls `VideoPageController.shutdown()` (stop
  + join, `queue.close()`) in a `scope (exit)` after `app.run()`. So
  `registerDemoPages` returns the controller, created by a dedicated
  `registerVideoPage` (`registerTrackedPage` returns only the page).
- The producer starts on the first activation of the page (never in
  tests), with `seek(positionUs, queue.generation())` before `start`.
- `DemoPage.video` is page 12 (no digit key; reach it with Tab).
