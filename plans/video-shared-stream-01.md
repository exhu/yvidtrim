# Phase 01: VideoStream, VideoSurface view split, VideoSystem per stream

Overview: `plans/video-shared-stream.md` (read its Context, Decisions and
Shared Rules first).

Read first: `yguilib/source/yguilib/widget/video_components.d`,
`widget/internal/video_system.d` (incl. its unittests and `VideoRig`),
`widget/internal/widget_painter.d` (`drawVideoSurface`),
`widget/builder.d` (`videoSurface`, `videoFit`, `videoPresentedEvent` and
their unittest), `video/frame_queue.d` (class doc).

## 1. `widget/video_components.d`
- Add `final class VideoStream` (not a `WidgetComponent`): constructor
  `this(VideoFrameQueue queue, MediaClock clock)` with non-null asserts
  and invariant; move from `VideoSurface` the queue/clock, `tex`,
  `pending`, `hasPending`, `timer`, `clockVersion`, `seenClockVersion`,
  `seenGeneration`/`noGeneration`, status fields and their getters, and
  `clockChanged()`. Keep and move the existing docstrings.
- `VideoSurface` keeps `fit`, `letterbox`, `presentedEventName` (keep
  its long doc), adds `ColorF tint = brightWhite` (doc: color multiplied
  into the video, e.g. dim or tint one view). Single constructor
  `this(VideoStream stream)` (non-null assert + invariant); remove
  `this(queue, clock)`. `stream()` getter only: remove `queue()`,
  `clock()`, status getters and `clockChanged()` from `VideoSurface`
  (they live on `VideoStream`); update every caller.
- Class doc of `VideoSurface`: several surfaces may share one stream
  (same frames, one upload, own fit/letterbox/tint/event); several
  streams must never share one queue.
- `notifyVideoClockChanged(w)`: unchanged signature, bumps the stream.
- Unittests: construction of stream and surface; two surfaces sharing
  a stream see the same `clockVersion` after one notify.

## 2. `video/frame_queue.d`
- Class doc: state that the queue has a single consumer (one
  `VideoStream`); `onWake` has a single owner. No code change.

## 3. `widget/internal/video_system.d`
- Replace `KnownSurface` with `KnownStream { VideoStream stream;
  Widget[] views; uint renderPass; }`. Lookup helpers:
  `indexOfStream(VideoStream)`, `indexOfView(Widget)` (returns stream
  index and view index).
- `discover`: for each visible widget with a `videoSurface` not yet
  known, find or create its stream entry and append the widget. On
  stream creation set `onWake(wakeCallback(firstView))` and `schedule`.
  `debug` assert that no other known stream has the same queue.
- `handleSystemEvent`: resolve `data.widget` to its stream (any view);
  not found -> consume and ignore (as today).
- `onTimer`, `preLayout` clock check, `schedule`, `takeFrame`,
  `rearmTimer`, `presentPending`, `dropPending`: operate on the stream.
- `render`: mark each stream seen if any of its views is visible;
  present once per stream; then `sendPresented` for each visible view
  whose surface has a non-null `presentedEventName`. Streams with no
  visible view drop pending.
- `pruneDetached` / `onWidgetReleased`: remove only the view; when a
  stream's view list becomes empty, `forgetStream` (stop timer, destroy
  `tex`, release pending, `onWake(null)`). If the removed view was the
  one captured in the wake callback and others remain, re-set
  `onWake(wakeCallback(views[0]))`.
- Update the module doc and `VideoSystem` docs for streams.

## 4. `widget/internal/widget_painter.d`
- `drawVideoSurface`: read `tex` from `vs.stream()`; use `vs.fit`,
  `vs.letterbox`, and pass `vs.tint` instead of `brightWhite`.

## 5. `widget/builder.d`
- Replace `videoSurface(queue, clock)` with
  `videoSurface(VideoStream stream)`; add `videoTint(ColorF)` (assert
  `videoSurface` first). Update the builder unittest.

## 5b. guidemo (minimal, to keep it building)
- `video_page.d`: create `new VideoStream(trackers.queue,
  trackers.clock)` and pass it to `.videoSurface(stream)`. Fix any
  guidemo reads of `videoSurface.shownPtsUs()` etc. to go through
  `stream()`. The mirror view is phase 02.

## 6. Tests (`video_system.d`)
Adapt `VideoRig` (field paths change to `surface().stream()...` where
needed); keep all existing tests passing. Add:
- Two widgets with surfaces sharing one stream: one frame pushed ->
  one wake, one `popDue`, one release after render; both widgets'
  surfaces report the same `shownPtsUs`; only one timer is armed.
- Seek with two views: after `flush` + push, both show the seek frame.
- Releasing one view keeps the stream, texture, timer and `onWake`
  (re-pointed if needed) for the other; releasing the last clears all.
- Presented event sent once per visible view with a non-null name.
- One view hidden, other visible: frame is still presented.
- GL test: two views of one stream at different rects/fits both show
  the frame (extend the existing GL test or add one; follow the
  `scope(exit)` ordering rule in AGENTS.md).

## 7. Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`.
yguilib, guidemo and yvidtrim must build. Append deviations to
the overview's Notes and set phase 01 status to done.
