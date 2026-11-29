# Phase 01: Video frame, frame queue, media clock (no GL)

Part of `plans/video-playback.md` (read its "Shared Rules"). Background:
`documentation/video_playback_design.md` sections 1 and 3.

## Goal
Add the decoder-agnostic, GL-free building blocks under
`yguilib/source/yguilib/video/`. Add every new module to `yguilib_src` in
`yguilib/meson.build` so its unittests run in the existing `yguilib_test`.

## 1. `video/frame.d` (module `yguilib.video.frame`)
- `enum VideoPixelFormat { rgba8, i420, nv12 }`
- `enum YuvMatrix { bt601, bt709, bt2020 }`, `enum YuvRange { limited,
  full }`, `enum VideoFrameStorage { cpu, dmaBuf }`.
- `struct VideoPlane { const(ubyte)* data; int pitch; }`
- `struct DmaBufPlane { int fd = -1; uint offset; uint pitch; ulong
  modifier; }`: declared for future VAAPI/DMA-BUF import, unused now.
- `struct VideoFrame`: `storage`, `format`, `width`, `height`, `matrix`
  (default bt709), `range` (default limited), `long ptsUs`, `uint
  generation`, `VideoPlane[3] planes`, `DmaBufPlane[3] dmaPlanes`, `uint
  drmFourcc`, and `void function(void* ctx) nothrow release` plus `void*
  releaseCtx`. Document ownership: whoever holds the frame calls
  `releaseFrame` exactly once, and `release` must be thread-safe because
  it can run on the main thread while the producer runs.
- `void releaseFrame(ref VideoFrame f) nothrow`: calls `release` if set,
  then clears `release`, `releaseCtx` and the plane pointers. Idempotent.
- `bool hasPixels(in VideoFrame f)` (release set or plane 0 non-null),
  `int planeCount(VideoPixelFormat)` (rgba8 1, i420 3, nv12 2), `void
  planeSize(fmt, plane, w, h, out pw, out ph)` (chroma `(w+1)/2`,
  `(h+1)/2`), `int planeBytesPerPixel(fmt, plane)` (rgba 4, nv12 plane 1
  is 2, everything else 1).

## 2. `video/frame_queue.d` (module `yguilib.video.frame_queue`)
`final class VideoFrameQueue`, bounded and thread-safe. Use
`core.sync.mutex.Mutex` and `core.sync.condition.Condition`, plus a
fixed-capacity array ring that you write yourself. Don't use
`allochelpers.RingBuffer` unless it is a thread-agnostic fixed ring.
- `this(size_t capacity)` (assert capacity >= 1).
- `enum PushResult { accepted, full, stale, closed }`.
- Any thread:
  - `PushResult push(ref VideoFrame f, Duration wait)`: if the queue is
    closed, returns `closed`. If `f.generation < generation()`, returns
    `stale`. When full, waits up to `wait` on the condition, rechecking
    closed and stale, then returns `full`. The queue takes ownership only
    on `accepted`, and then clears `f`'s release so the caller can't
    double-release.
  - `uint generation() const`, read atomically.
  - `bool isClosed()`.
- On `accepted`: if the queue was empty before the push and `onWake` is
  set, use an atomic `cas` to move `wakePending` from false to true, and
  call `onWake()` outside the lock when it succeeds.
- Main thread:
  - `uint flush()`: increments the generation, releases every queued
    frame, `notifyAll`, returns the new generation.
  - `bool popDue(long nowUs, out VideoFrame f)`: among queued frames with
    `ptsUs <= nowUs`, releases all but the newest and returns that one. It
    returns false when the head is in the future. `notifyAll` after any
    pop.
  - `bool popFirst(out VideoFrame f)`: pops the head regardless of pts.
  - `bool peekNextPts(out long pts)`, `size_t length()`.
  - `void close()`: sets closed, releases all, `notifyAll`. Idempotent.
  - `void clearWakePending()`: the consumer calls it after handling a
    wake.
  - Property `void delegate() nothrow onWake` (get/set). Set it before the
    producer starts. Document that it runs on the producer's thread and
    must only do thread-safe work (for example `sendAppEvent`).
- Frames are popped in FIFO order. Assert on push that pts never
  decreases within one generation (debug only).

## 3. `video/clock.d` (module `yguilib.video.clock`)
- `interface MediaClock { long nowUs(); bool paused(); }`. Doc: read-only
  view of the media time. yguilib only reads it, on the main thread. The
  client owns control: pause, resume and seek. A client with audio (for
  example yvidtrim) implements it from the audio device position so audio
  is the master clock. Implementations may read atomics written by an
  audio thread.
- `final class SystemClock : MediaClock`. Default monotonic clock:
  - `this()` uses `MonoTime`.
  - `this(long delegate() nowUsSource)` for tests.
  - Starts paused at 0.
  - Methods: `pause()`, `resume()`, `seekTo(long us)` (keeps the paused
    state), `rate(float r)` / `float rate()` (r > 0, rebases when
    changed), `bool paused()`, `long nowUs()`.
  - Time model: `base + (source - anchor) * rate` while running, `base`
    while paused.

## Tests (unittest blocks in each module)
- frame: `releaseFrame` is idempotent and the release counter is 1;
  `planeSize` with odd sizes.
- queue:
  - push and pop FIFO
  - `flush` releases every queued frame (count them) and the generation
    grows
  - a stale push is rejected and the caller keeps ownership
  - `popDue` drops late frames and returns the newest due one
  - a future head returns false
  - a full queue push with 1 ms wait returns `full`
  - `close` unblocks a push that waits on a `core.thread.Thread` with a
    long wait (join with a timeout guard)
  - `onWake` fires once until `clearWakePending`
- clock (fake source): starts paused, resume advances, pause freezes,
  `seekTo` while paused and while running, `rate(2)` doubles the speed.

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.

## Report
Summarise the API as built, along with any deviations, in a few lines.
Append the deviations to the "Notes" section of `plans/video-playback.md`.
