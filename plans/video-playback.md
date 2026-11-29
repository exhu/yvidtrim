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
02     video-playback-02.md     VideoTexture + YuvPipeline (GL)  pending
03     video-playback-03.md     VideoSurface + VideoSystem       pending
04     video-playback-04.md     guidemo Video page, scrollbar    pending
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
