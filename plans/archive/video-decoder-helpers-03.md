# Phase 3: port guidemo video page onto the helpers

Overview: `plans/video-decoder-helpers.md`. Read `AGENTS.md` and
`codestyle.md` first and follow them. Do not commit. Phases 1-2 added
`PlaybackClock` + pts helpers (`yguilib/video/clock.d`), `FrameSource` /
`VideoProducer` (`video/producer.d`) and `VideoTransport`
(`video/transport.d`); read them first.

## Tasks

### 1. `source/guidemo/pages/video_producer.d`
Replace `SyntheticVideoProducer` with
`final class SyntheticFrameSource : FrameSource`:
- Keep `SyntheticVideoFormat`, `videoPoolSize`, `videoEosEvent`, the
  pool (`PoolSlot`, mutex/condition, `releaseSlot`, `returnSlot`,
  `freeBufferCount`), drawing (`fillFrame`, `wrapFrame`, `boxRect`,
  `drawFrameStrip`, bars, `fillBars`, `fillRect`).
- Constructor: `this(in SyntheticVideoFormat fmt)` (no UiSystem/queue).
- `seek(ptsUs)`: frame index = `frameFromPts(ptsUs, fps)`.
- `next(ref VideoFrame f)`: past duration -> `endOfStream`; acquire a
  buffer with 20 ms timeout -> `again` on timeout; else fill, advance
  the frame index, return `frame`. (Generation is set by the producer;
  `fillFrame` keeps a generation parameter only if tests need it.)
- Remove the worker thread, mailbox and push code (now in yguilib).
- Update the module doc comment (threads: `next`/`seek` on the
  producer's worker; release callback from any thread).
- Tests: keep the frame-fill test (adapt construction). Replace the
  thread test with `VideoProducer` + `SyntheticFrameSource`: fills the
  queue, flush + seek(500 ms) yields head pts 520 000 with the new
  generation, stop + close returns all buffers to the pool. Add an
  end-of-stream test: `onEnd` delegate receives the generation once.

### 2. `source/guidemo/pages/video_controller.d`
- Own a `VideoTransport` built with `VideoTransportParams` (fluent
  `withQueue/withClock/withDurationUs/withFrameDurationUs/
  withOnClockChanged`, constructor takes it by `ref`) from
  `trackers.queue`, `trackers.clock` (a `PlaybackClock`; `SystemClock`
  is), model `durationUs` and `1_000_000 / fps`, and
  `() => notifyVideoClockChanged(page.videoWidget())`.
- Constructors must keep <= 3 parameters (codestyle.md section 4).
- Map events: play -> `togglePlay`; back/fwd 5 -> `seekBy(-/+
  videoSeekStepUs)`; frame back/fwd -> `stepFrames(-1 / +1)`; seek ->
  `seekTo(ms * 1000)`; drag -> `beginDrag`/`endDrag`; presented ->
  `onPresented`; `videoEosEvent` -> `onEnd`.
- After each handled event, copy `transport.state` into
  `VideoPageModel` (`playing`, `positionUs`, `pendingGeneration`,
  `dragging`, `resumeAfterDrag`, `endOfStream`) with one
  `tracker.edit()`/`commit` (a small `syncModel()` helper). Model fields
  and `video_page.d` stay unchanged.
- `syncActivation`: on first activation create `SyntheticFrameSource`,
  `VideoProducer(queue, source, onEnd)` where `onEnd` sends
  `ViewAppEventBuilder(videoEosEvent).value(generation)` via the
  captured `UiSystem` (`sendAppEvent` is thread-safe), `attachProducer`,
  `start(model.positionUs)`. Leaving the page pauses (`transport.pause`
  + sync) when playing.
- `onPop` -> `transport.close()`.
- Unittest: keep the event-mapping coverage from the old test (it
  should pass largely unchanged since behaviour is identical), the [C]
  mirror-fit checks, and the inactive-page pause; no producer started.

### 3. Housekeeping
- `meson.build`: file list unchanged unless a module was renamed.
- Use the `search-code` skill to confirm no remaining references to
  `SyntheticVideoProducer` in sources (docs are updated in phase 4).

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
passes. Report changed files and test results.
