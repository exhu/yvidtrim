# Phase 04: guidemo Video page + scrollbar drag events

Part of `plans/video-playback.md` (read its "Shared Rules" and "Notes").
Depends on phases 01-03:
- `yguilib.video.frame`, `.frame_queue` (`VideoFrameQueue`), `.clock`
  (`MediaClock`, `SystemClock`)
- `yguilib.widget.video_components` (`VideoSurface`, `VideoFit`,
  `notifyVideoClockChanged`)
- the built-in `VideoSystem`, which sends `presentedEventName` view events
  with `value[0] = pts us` and `value[1] = generation`

Use the `gui-widget` skill (views, controllers, builders). Read first:
- `source/guidemo/guidemoapp.d` (`registerDemoPages`,
  `registerTrackedPage`)
- `source/guidemo/model.d` (`DemoPage`, page metadata)
- `source/guidemo/view.d`, `source/guidemo/common.d`
- `source/guidemo/pages/scrollbars_page.d` and `scrollbars_controller.d`
  (patterns and tests)
- `yguilib/source/yguilib/controls/scrollbars.d`
- the root `meson.build` (`guidemo_lib_src`)

## 1. Scrollbar drag events (yguilib/controls/scrollbars.d)
- Add an optional `ScrollbarRegistration.withDragEventName(string)` (and
  the matching `ScrollbarBuilder` setter if the builder wraps the
  registration).
- When set, emit a view event of that name from the scrollbar view widget
  with `value[0] = 1` when a thumb drag starts (thumb down) and 0 when it
  ends (thumb up, or the drag is cancelled by release or disable). Use the
  existing internal `isDragging` state and the same event-sending path as
  the value-changed event.
- Add a unittest next to the existing thumb down/up tests.

## 2. source/guidemo/pages/video_producer.d
`final class SyntheticVideoProducer` simulates a decoder thread.
- `this(UiSystem ui, VideoFrameQueue queue, int w = 1280, int h = 720,
  int fps = 25, long durationUs = 60_000_000)`.
- `start()`, `seek(long ptsUs, uint generation)`, `stop()` (joins). The
  mailbox is mutex-protected; GUI-to-worker commands are allowed.
- Pool of 8 I420 buffers (`ubyte[]`, Y/U/V with pitch = width). The frame
  `release` callback returns its buffer to the pool, mutex-protected and
  nothrow. The worker waits for a free buffer with a condition and a
  timeout, so `stop` stays responsive.
- Frame content is cheap to generate:
  - Fill the background with 75% colour bars once per buffer allocation.
  - Each frame draws a white box whose x position is
    `(pts / duration) * (w - box)` and that also moves vertically with
    `frame % 50`.
  - A 16-bit frame-number strip (white or black blocks) at the bottom.
  - Restore the dirty rects before reuse, or redraw fully if that is
    simpler and fast enough.
- Loop:
  1. Take commands from the mailbox.
  2. If `nextPts >= duration`, send the `videoEos` view event via
     `ui.sendAppEvent` once per generation, then wait for a command.
  3. Otherwise fill a frame (`generation` = current, `pts` = `frame *
     1e6 / fps`, bt709 limited) and `queue.push(f, 10.msecs)`.
  4. `stale` or `closed`: release the frame back to the pool (`closed`
     also exits). `full`: retry while checking the mailbox.
- Worker-to-GUI messages go only through `ui.sendAppEvent`.
- Shutdown: if the app or `UiSystem` has a shutdown or controller-removal
  hook, call `stop()` and `queue.close()` from it. Otherwise make the
  thread a daemon (`isDaemon = true`) and also close the queue in the
  controller's teardown, if one exists. Document what was chosen.

## 3. Model (source/guidemo/model.d)
- Add `DemoPage.video` (append it last) with tab/status metadata such as
  "Video" and "Video playback".
- `final class VideoPageModel : VersionedModel` (match the other page
  models), with `bool playing`, `long positionUs`, `long durationUs =
  60_000_000`, `int fps = 25`, `uint pendingGeneration`, `bool dragging`
  and `bool resumeAfterDrag`.

## 4. source/guidemo/pages/video_page.d (view)
Model it on `scrollbars_page.d`, using a section card.
- The video widget (fixed 16:9, for example 768x432), with a
  `VideoSurface` (fit contain, letterbox black, `presentedEventName =
  videoPresentedEvent`).
- The progress scrollbar: range 0..duration in ms, step 1000, visible size
  small. It sends the value event `videoSeekEvent` and the drag event
  `videoDragEvent`.
- A timecode `TextLabel`: `HH:MM:SS:FF / HH:MM:SS:FF  frame N`. Put the
  formatting in a pure helper with a unittest.
- Buttons with event names: Play/Pause (label follows `playing`), -5 s,
  -1 frame, +1 frame, +5 s.
- `update()` syncs the label, the play button caption and the scrollbar
  value (in ms) from the trackers. Don't move the scrollbar while
  `dragging`.
- The view receives the queue and clock from the controller params or
  trackers, whichever fits `registerTrackedPage`. Keep construction order
  valid: the view may create its widget before the controller owns the
  producer, so pass shared objects in through the trackers struct, for
  example `VideoPageTrackers { ModelTracker!VideoPageModel page;
  VideoFrameQueue queue; SystemClock clock; }`.

## 5. source/guidemo/pages/video_controller.d
Model it on `scrollbars_controller.d`.
- It owns the producer and starts it on construction, or on the first
  activation of the page, so it doesn't run in tests.
- `seekTo(long us)`: clamp to `[0, duration - frameDur]`, then:
  1. `g = queue.flush()`
  2. `clock.seekTo(us)`
  3. `producer.seek(us, g)` (skip when there is no producer, in tests)
  4. `pendingGeneration = g`
  5. `positionUs = us`
  6. `notifyVideoClockChanged(videoWidget)`
- Play/Pause: `clock.resume()` or `pause()`, set `playing`, notify. When
  resuming at the end of the stream, seek to 0 first.
- ±5 s: `seekTo(pos ± 5 s)`. ±1 frame: pause, then `seekTo(pos ±
  frameDur)`.
- Seek event (scrollbar value in ms): `seekTo(value * 1000)`.
- Drag event: on 1, set `dragging`; if playing, pause and set
  `resumeAfterDrag`. On 0, clear `dragging`; if `resumeAfterDrag`, resume.
- Presented event: if `value[1] < pendingGeneration`, ignore it.
  Otherwise set `positionUs = value[0]`.
- `videoEos`: pause and set `playing = false`.
- Leaving the page: pause playback (optional; document what was chosen).
- Register it in `guidemoapp.d` through `registerTrackedPage`. Add the new
  sources to `guidemo_lib_src` in the root `meson.build`.

## Tests
Controller unittests in the style of `scrollbars_controller.d`, with a
headless UI and no producer thread:
- Play/Pause toggles `clock.paused()` and `playing`.
- The ±5 s and ±1 frame buttons update `positionUs`, the clock and
  `pendingGeneration`; a frame step pauses.
- A drag start or end pauses and resumes.
- A presented event with an old generation is ignored.
- `videoEos` pauses.

Also add the timecode formatter test and a producer unit test (no
thread): frame fill and the buffer pool return on release.

## Verify
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
  passes.
- Run guidemo with the `run` skill: open the Video page and check
  playback, pause, the seek buttons, scrubbing and the timecode. Take an
  F12 screenshot if the skill supports it.

## Report
Summarise what was built, the shutdown approach and any deviations in a
few lines, and append the deviations to "Notes" in
`plans/video-playback.md`.
