# Shared Video Stream (one queue, many views)

## Context
TODO.md asked whether `VideoSurface` can show the same video source (same
queue, same frame time) in several widgets with different sizes, placement
or effects. Today it cannot:

- Two `VideoSurface`s on one `VideoFrameQueue`: `popDue`/`popFirst` are
  destructive, so frames are split between widgets; `discover()` overwrites
  the queue's single `onWake` (last widget wins), `forgetAt()` clears it
  for everyone; after `flush()` only one surface gets the seek frame.
- One `VideoSurface` on two widgets: draws the same texture twice (good),
  but `fKnown` has two entries sharing one timer, `forgetAt()` of one
  widget destroys `tex` and clears `onWake` for the other, and `fit`,
  `letterbox`, `presentedEventName` cannot differ per widget.

Goal: split per-stream state (consumer of the queue) from per-view state
(how one widget draws it). A queue has exactly one consumer: the stream.

```
 producer --push--> VideoFrameQueue --pop--> VideoStream (1 per queue)
                                              pending, tex, timer, wake
                                                 |  uploaded once
                       +-------------------------+-----------+
                       v                         v           v
               VideoSurface (view)       VideoSurface    VideoSurface
               fit, letterbox, tint      ...             ...
               presentedEventName
```

## Decisions (recommended defaults; change before running if needed)
- New `final class VideoStream` in `yguilib.widget.video_components`
  (it owns a `VideoTexture`, so it lives next to the component, not in
  the GL-free `yguilib.video`). Public: `this(queue, clock)`, `queue()`,
  `clock()`, `shownPtsUs`, `videoWidth`, `videoHeight`, `hasFrame`,
  `clockChanged()`. `package(yguilib)`: `tex`, `pending`, `hasPending`,
  `timer`, `clockVersion`, `seenClockVersion`, `seenGeneration`, status
  fields (moved from `VideoSurface`).
- `VideoSurface` becomes the per-widget view with a single constructor
  `this(VideoStream)`: the client always creates the stream explicitly
  (no hidden private stream; `this(queue, clock)` is removed). Fields
  `fit`, `letterbox`, new `ColorF tint = brightWhite` (passed to
  `drawVideo`; the minimal per-view "effect"), `presentedEventName`,
  and a `stream()` getter. No forwarding getters: queue, clock and
  status are read from `stream()`. Builder: only
  `videoSurface(VideoStream)`.
- `presentedEventName` stays per view: on present, each visible view of
  the stream with a non-null name gets its own view event.
- `VideoSystem` tracks streams (not widgets): each `KnownStream` has the
  stream and its list of known view widgets; schedule, timer, wake and
  upload happen once per stream. The wake event's `widget` is the
  stream's first view (any live view finds the stream). Texture and
  `onWake` are released when the last view is forgotten.
- Debug assert in `VideoSystem.discover`: two distinct known streams
  never share a queue (documents and enforces single consumer).
- Hidden: a stream with no visible view drops its pending frame without
  upload (same rule as today, now per stream).
- `notifyVideoClockChanged(w)` keeps its signature: it bumps the
  stream of `w`'s view, so calling it on any one view reschedules all.

## Shared Rules (every phase)
- Read `AGENTS.md` and `codestyle.md` first; follow `.editorconfig`.
- 80-col lines, null-safety asserts/invariants, `package(yguilib)` for
  internals, no `public import`. Keep existing comments and docstrings.
- GUI/GL on main thread only; cross-thread only via `sendAppEvent`.
- Verify with `rdmd .agents/skills/build-and-test/scripts/run_verify.d
  --checks` (never run tests without a timeout).
- Do not commit.

## Phases
```
phase  file                      content                          status
-----  ------------------------  -------------------------------  -------
01     video-shared-stream-01.md VideoStream, view split, system  done
02     video-shared-stream-02.md guidemo mirror view, docs, TODO  done
```

## Notes
(phases append deviations from the plan here)

Phase 01:
- `VideoSystem.removeViewAt`: when the view named in the wake callback
  goes and others remain, besides re-pointing `onWake` it also calls
  `queue.clearWakePending()` and reschedules the stream. A wake already
  posted for the removed view is ignored (unknown widget), which would
  otherwise leave `wakePending` set and stall the queue.
- Helpers not named in the plan: `VideoSystem.ViewPos` (result of
  `indexOfView`), `isViewOf`, `assertQueueUnshared` (the debug
  single-consumer assert, covered by a `debug unittest`).
- Presented events go out in `ctx.visibleWidgets` order (one per
  visible known view with a non-null name).
- `ARCHITECTURE.md` video tree comment and Video paragraph updated in
  place (file stays at 249 lines).
- Not updated (left for phase 02 docs): `documentation/
  video_playback_architecture.md` still lists `videoSurface(queue,
  clock)`; `video_playback_architecture_comments.md` mentions
  `VideoSurface.seenGeneration` (now `VideoStream.seenGeneration`).
- One verify run hit a 30 s `yguilib_test` TIMEOUT instead of a fast
  failure while a new test had a wrong assert; the rerun failed fast at
  the assert. After the fix all runs pass.

Phase 02:
- Mirror view sits in the info card ("2. Presentation Pipeline"): the
  body text shrank from 516 to 296 px height; below it a caption label
  `videoMirrorLabel` and the `videoMirror` widget (388x194,
  `VideoFit.cover`, tint `ColorF(0.55, 0.85, 1.0, 1)`). The player card
  is unchanged. `VideoPage.mirrorWidget()` getter added for the test.
- `ARCHITECTURE.md` needed no change (phase 01 already names
  `VideoStream` on the tree line and in the Video paragraph).
- Also updated the `guidemoapp.d` header (feature list item 6) and
  section 1 (Scope) of the architecture doc.
- Pause/seek/step updating both views was verified by the existing
  phase 01 VideoSystem tests (seek with two views), not by running
  guidemo; guidemo was not launched.
