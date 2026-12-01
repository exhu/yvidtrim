# Phase 1: PlaybackClock, pts helpers, VideoProducer

Overview: `plans/video-decoder-helpers.md`. Read `AGENTS.md` and
`codestyle.md` first and follow them (80 columns, D style, comments).
Do not commit. Do not touch guidemo in this phase except where a moved
symbol requires an import change.

## Context
`source/guidemo/pages/video_producer.d` (`SyntheticVideoProducer`) mixes a
generic worker-thread skeleton with synthetic frame drawing. This phase
extracts the generic part into yguilib so a future FFmpeg decoder only
implements a small `FrameSource` interface. yguilib must not import
`guidemo`, `yvidtrim` or `UiSystem` from `video/`.

Read before coding:
- `source/guidemo/pages/video_producer.d` (worker: `run`, `takeMail`,
  `hasMail`, `waitForMail`, `sendEosOnce`, `produceOne`, `pushFrame`;
  the lock rule in the module comment)
- `yguilib/source/yguilib/video/frame_queue.d` (push results, threads)
- `yguilib/source/yguilib/video/frame.d` (`releaseFrame`)
- `yguilib/source/yguilib/video/clock.d`
- `documentation/video_playback_architecture.md` sections 3-5

## Tasks

### 1. `yguilib/source/yguilib/video/clock.d`
- Add, after `MediaClock`:
  ```d
  /// Media clock the client controls (main thread). SystemClock
  /// implements it; a client with audio implements it from the
  /// audio device.
  interface PlaybackClock : MediaClock {
    void pause();
    void resume();
    void seekTo(long us);
  }
  ```
  with doc comments per method; `SystemClock : PlaybackClock`.
- Move `ptsFromFrame(long frameIndex, int fps)` and
  `frameFromPts(long ptsUs, int fps)` (pure nothrow @nogc @safe) here
  from guidemo `video_producer.d`, with a unittest; update guidemo
  imports (`video_producer.d`, and any other user found with the
  `search-code` skill) so the build stays green.

### 2. New `yguilib/source/yguilib/video/producer.d`
```d
/// Result of FrameSource.next.
enum DecodeStatus { frame, again, endOfStream, failed }

interface FrameSource {
  // Worker thread only.
  void seek(long ptsUs);
  DecodeStatus next(ref VideoFrame f);
}

final class VideoProducer {
  this(VideoFrameQueue queue, FrameSource source,
       void delegate(uint generation, bool failed) nothrow onEnd);
  void start(long ptsUs);   // gen = queue.generation(); applies seek
  void seek(long ptsUs, uint generation); // GUI thread, mailbox
  void stop();              // GUI thread; joins; idempotent
  bool running() const;
}
```
Document contracts:
- `FrameSource.seek`: next frame is the one at (or nearest) `ptsUs`;
  precise seeking (decode forward to target) is the source's job.
- `FrameSource.next`: on `frame`, `f` is filled (pts, generation is set
  by the producer, release set); must not block longer than ~20 ms,
  returning `again` instead so stop/seek are seen promptly. `failed`
  means an unrecoverable decode error for this position.
- `onEnd` runs on the worker thread, once per generation, for
  `endOfStream` (failed = false) or `failed` (failed = true); it must
  only do thread-safe work (e.g. `UiSystem.sendAppEvent`). May be null.

Worker loop (port the guidemo logic):
- Apply a pending seek: set worker generation, call `source.seek`,
  clear the end-sent flag. `start(ptsUs)` queues an initial seek.
- After end/failure: report once, then wait for mail (50 ms) and loop.
- `next` -> `again`: loop (check mail). `frame`: set `f.generation`,
  push with 10 ms waits: `accepted` -> continue; `stale` -> release,
  wait for mail 10 ms; `full` -> retry unless mail pending (then
  release); `closed` -> release and exit the thread.
- If `next` returns `frame` but mail arrived meanwhile, pushing is still
  fine (stale is handled).
- Mailbox mutex is never held while calling `source` or `queue`.
- Thread is a daemon. `invariant` for non-null queue/source/mutex/cond.

### 3. Tests (in `producer.d`)
A fake `FrameSource` producing tiny rgba8 frames at fixed fps with a
thread-safe release counter (`core.atomic`), configurable duration, and
an option to return `failed` at a given frame. Cover:
- start fills the queue to capacity; `stop` is prompt; all frames are
  released after `queue.close()` + `stop`.
- seek: `g = queue.flush(); p.seek(t, g)` -> the next head has
  generation `g` and pts at `t` (frame-rounded).
- `onEnd` called once per generation at end of stream; again after a
  seek to near the end; `failed = true` for the failure path.
- `closed` queue makes the worker exit (`running` stays true until
  `stop`, which still joins quickly).
Every wait loop has a `MonoTime` deadline (5 s); `scope (exit)` stops
the producer. Never assert inside `scope (exit)`.

### 4. Meson
Add `source/yguilib/video/producer.d` to `yguilib/meson.build` next to
`video/frame_queue.d` (check whether the test target picks sources from
the same list; register it the same way as `frame_queue.d`).

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
passes. Report changed files and test results.
