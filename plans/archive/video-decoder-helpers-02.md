# Phase 2: VideoTransport (main-thread playback state machine)

Overview: `plans/video-decoder-helpers.md`. Read `AGENTS.md` and
`codestyle.md` first and follow them. Do not commit. Phase 1 added
`PlaybackClock` (`video/clock.d`) and `VideoProducer` (`video/producer.d`).

## Context
`source/guidemo/pages/video_controller.d` implements the seek protocol
and transport logic inline. Move it into yguilib so any client
(guidemo now, yvidtrim with FFmpeg later) reuses it. `video/` must not
import widgets, `UiSystem`, guidemo or yvidtrim: the widget notify is a
delegate.

Read before coding:
- `source/guidemo/pages/video_controller.d` (`seekTo`, `togglePlay`,
  `pause`, `resume`, `setPlaying`, `handleDrag`, `handlePresented`,
  `handleEos`, `pauseIfAtEnd`, `frameDurationUs`, `lastFramePtsUs`,
  `onPop`, and the unittest)
- `documentation/video_playback_architecture.md` section 5
- `yguilib/source/yguilib/video/producer.d`, `clock.d`

## Tasks

### 1. New `yguilib/source/yguilib/video/transport.d`
```d
/// Playback state a controller mirrors into its model.
struct TransportState {
  bool playing;
  long positionUs;        // shown frame pts or seek target
  uint pendingGeneration; // generation of the last seek
  bool endOfStream;       // end reported for pendingGeneration
  bool dragging;
  bool resumeAfterDrag;
}

final class VideoTransport {
  this(VideoFrameQueue queue, PlaybackClock clock, long durationUs,
       long frameDurationUs, void delegate() onClockChanged);
  void attachProducer(VideoProducer p); // may stay null (tests)
  VideoProducer producer();
  ref const(TransportState) state() const return;
  long lastFramePtsUs() const;          // duration - frame
  void play();        // resume clock, playing = true, notify
  void pause();       // pause clock, playing = false, notify
  void togglePlay();  // at/after last frame: seekTo(0) then play
  void seekTo(long us);   // clamp [0, lastFramePtsUs]; protocol below
  void seekBy(long deltaUs);
  void stepFrames(long n); // pause, then seekBy(n * frame)
  void beginDrag();   // remember playing; pause if playing
  void endDrag();     // resume if paused by the drag
  bool onPresented(long ptsUs, uint generation); // false when stale
  bool onEnd(uint generation);                   // false when stale
  void close();       // stop producer (if any), queue.close(); idempotent
}
```
- `seekTo`: `g = queue.flush(); clock.seekTo(t); producer.seek(t, g)`
  if attached; state: pendingGeneration = g, positionUs = t,
  endOfStream = false; call `onClockChanged` (may be null).
- `onPresented`: ignore when `generation < pendingGeneration`; else set
  position and `pauseIfAtEnd`. `onEnd`: same filter, set endOfStream,
  `pauseIfAtEnd`. `pauseIfAtEnd`: endOfStream && playing &&
  position >= lastFramePtsUs -> pause.
- Initial `pendingGeneration = queue.generation()`, paused state from
  the clock. Asserts for non-null queue/clock, duration > frame > 0.
- Keep the guidemo doc comments where code moves.

### 2. Tests (in `transport.d`)
Port the protocol part of the controller unittest using a `SystemClock`
with `nowUsSource` and no producer (25 fps, 60 s): play/pause toggles;
+5 s / -5 s with clamp at 0 and at the last frame; frame step pauses
and moves 40 ms both ways; drag while playing pauses then resumes, drag
while paused stays paused; stale presented/EOS ignored; EOS then last
presented frame pauses; a seek clears endOfStream; play at the end
restarts from 0; `onClockChanged` call count; `close` idempotent and
closes the queue. Add one test with a real `VideoProducer` and a tiny
fake `FrameSource` checking that `seekTo` makes the next queued frame
carry the new generation (deadline-bounded waits, stop in scope(exit)).

### 3. Meson
Register `source/yguilib/video/transport.d` in `yguilib/meson.build`
like `producer.d`.

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
passes. Report changed files and test results.
