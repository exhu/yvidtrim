/**
 * Bounded, thread-safe queue of decoded video frames.
 *
 * A producer thread pushes frames; the main thread pops the frame that is
 * due at the current media time. A full queue blocks or fails the push,
 * which gives back-pressure while playback is paused.
 */
module yguilib.video.frame_queue;
import core.atomic : atomicLoad, atomicOp, atomicStore, cas;
import core.sync.condition : Condition;
import core.sync.mutex : Mutex;
import core.time : Duration, MonoTime;
import std.typecons : Nullable;
import yguilib.internal.allochelpers : RingBuffer;
import yguilib.video.frame : releaseFrame, VideoFrame;

/**
 * Bounded FIFO of `VideoFrame`s, owning every frame it holds.
 *
 * `push`, `generation` and `isClosed` may be called from any thread; all
 * other methods are main-thread only. Frames are popped in FIFO order and
 * their pts must not decrease within one generation.
 *
 * The queue has a single consumer: one `VideoStream`, because pops are
 * destructive. Its `onWake` callback has a single owner too (setting it
 * replaces the previous one). Several views share frames by sharing the
 * stream, never by sharing the queue.
 */
final class VideoFrameQueue {
  /// Outcome of `push`.
  enum PushResult {
    accepted, /// The queue owns the frame now.
    full,     /// Still full after the wait; the caller keeps the frame.
    stale,    /// Generation older than the queue's; caller keeps it.
    closed,   /// The queue is closed; the caller keeps the frame.
  }

  /// Creates an empty queue holding at most `capacity` (>= 1) frames.
  this(size_t capacity) {
    assert(capacity >= 1);
    maxFrames = capacity;
    ring.reserve(capacity);
    mutex = new Mutex();
    cond = new Condition(mutex);
  }

  invariant {
    assert(maxFrames >= 1);
    assert(mutex !is null);
    assert(cond !is null);
  }

  /**
   * Any thread. Offers `f` to the queue, waiting up to `wait` while it is
   * full. On `accepted` the queue owns the frame and clears `f`'s release
   * and plane pointers so the caller cannot release it twice; on any
   * other result the caller still owns `f`. May call `onWake` (outside
   * the lock) when the push makes an empty queue non-empty.
   */
  PushResult push(ref VideoFrame f, Duration wait) {
    const PushOutcome o = pushLocked(f, wait);
    if (o.wakeCb !is null) {
      o.wakeCb();
    }
    return o.result;
  }

  /// Any thread. Current generation, read atomically.
  uint getGeneration() const {
    return atomicLoad(fGeneration);
  }

  /// Any thread. True once `close` was called.
  bool isClosed() const {
    return atomicLoad(fClosed);
  }

  /**
   * Main thread. Increments the generation, releases every queued frame
   * and wakes blocked producers. Returns the new generation.
   */
  uint flush() {
    mutex.lock();
    scope (exit) mutex.unlock();
    const uint gen = atomicOp!"+="(fGeneration, 1);
    releaseAllLocked();
    debug {
      hasLastPushed = false;
    }
    cond.notifyAll();
    return gen;
  }

  /**
   * Main thread. Among queued frames with `ptsUs <= nowUs`, releases all
   * but the newest and returns that one (the caller owns it). Returns
   * null when the queue is empty or its head is still in the future.
   */
  Nullable!VideoFrame popDue(long nowUs) {
    mutex.lock();
    scope (exit) mutex.unlock();
    if (ring.empty || ring[0].ptsUs > nowUs) {
      return Nullable!VideoFrame.init;
    }
    VideoFrame due = takeHeadLocked();
    while (!ring.empty && ring[0].ptsUs <= nowUs) {
      releaseFrame(due);
      due = takeHeadLocked();
    }
    cond.notifyAll();
    return Nullable!VideoFrame(due);
  }

  /**
   * Main thread. Pops the head regardless of its pts (the caller owns
   * it), or returns null when the queue is empty.
   */
  Nullable!VideoFrame popFirst() {
    mutex.lock();
    scope (exit) mutex.unlock();
    if (ring.empty) {
      return Nullable!VideoFrame.init;
    }
    VideoFrame f = takeHeadLocked();
    cond.notifyAll();
    return Nullable!VideoFrame(f);
  }

  /// Main thread. Pts of the head frame, or null when the queue is empty.
  Nullable!long peekNextPts() {
    mutex.lock();
    scope (exit) mutex.unlock();
    if (ring.empty) {
      return Nullable!long.init;
    }
    return Nullable!long(ring[0].ptsUs);
  }

  /// Main thread. Number of queued frames.
  size_t length() {
    mutex.lock();
    scope (exit) mutex.unlock();
    return ring.length;
  }

  /**
   * Main thread. Closes the queue: later pushes return `closed`, queued
   * frames are released and blocked producers wake up. Idempotent.
   */
  void close() {
    mutex.lock();
    scope (exit) mutex.unlock();
    atomicStore(fClosed, true);
    releaseAllLocked();
    cond.notifyAll();
  }

  /// Main thread. Re-arms `onWake`; call it after handling a wake.
  void clearWakePending() {
    atomicStore(wakePending, false);
  }

  /// Wake callback, or null when none is set.
  void delegate() nothrow onWake() {
    mutex.lock();
    scope (exit) mutex.unlock();
    return fOnWake;
  }

  /**
   * Sets the wake callback (null clears it). Set it before the producer
   * starts. It runs on the producer's thread, once per empty-to-non-empty
   * push until `clearWakePending`, and must only do thread-safe work, for
   * example `UiSystem.sendAppEvent`.
   */
  void onWake(void delegate() nothrow cb) {
    mutex.lock();
    scope (exit) mutex.unlock();
    fOnWake = cb;
  }

private:
  // Reserved up front; never holds more than `maxFrames`, so never grows.
  RingBuffer!VideoFrame ring;
  size_t maxFrames;
  Mutex mutex;
  Condition cond;
  shared uint fGeneration;
  shared bool fClosed;
  shared bool wakePending;
  void delegate() nothrow fOnWake;
  debug {
    bool hasLastPushed;
    uint lastPushedGeneration;
    long lastPushedPts;
  }

  // Result of `pushLocked`: wakeCb is the callback to run after unlock.
  static struct PushOutcome {
    PushResult result;
    void delegate() nothrow wakeCb;
  }

  // Takes the lock; waits while full; enqueues on success.
  PushOutcome pushLocked(ref VideoFrame f, Duration wait) {
    mutex.lock();
    scope (exit) mutex.unlock();
    PushResult r = rejection(f);
    if (r != PushResult.accepted) {
      return PushOutcome(r, null);
    }
    if (ring.length == maxFrames) {
      const MonoTime deadline = MonoTime.currTime + wait;
      while (ring.length == maxFrames) {
        const MonoTime now = MonoTime.currTime;
        if (now >= deadline) {
          return PushOutcome(PushResult.full, null);
        }
        cond.wait(deadline - now);
        r = rejection(f);
        if (r != PushResult.accepted) {
          return PushOutcome(r, null);
        }
      }
    }
    checkPtsOrder(f);
    const bool wasEmpty = ring.empty;
    ring.push(f);
    f.release = null;
    f.releaseCtx = null;
    foreach (ref p; f.planes) {
      p.data = null;
    }
    const bool wake =
      wasEmpty && fOnWake !is null && cas(&wakePending, false, true);
    return PushOutcome(PushResult.accepted, wake ? fOnWake : null);
  }

  // Lock held. `accepted` means "not rejected".
  PushResult rejection(in VideoFrame f) const {
    if (atomicLoad(fClosed)) {
      return PushResult.closed;
    }
    if (f.generation < atomicLoad(fGeneration)) {
      return PushResult.stale;
    }
    return PushResult.accepted;
  }

  // Lock held. Asserts that pts never decreases within one generation.
  void checkPtsOrder(in VideoFrame f) {
    debug {
      assert(
        !hasLastPushed ||
        f.generation != lastPushedGeneration ||
        f.ptsUs >= lastPushedPts,
        "VideoFrameQueue: pts decreased within one generation"
      );
      hasLastPushed = true;
      lastPushedGeneration = f.generation;
      lastPushedPts = f.ptsUs;
    }
  }

  // Lock held, queue not empty.
  VideoFrame takeHeadLocked() {
    assert(!ring.empty);
    return ring.tryPopFront().get;
  }

  // Lock held. Pops and releases each frame; `ring.clear()` would drop
  // them without calling their release callbacks.
  void releaseAllLocked() {
    while (!ring.empty) {
      VideoFrame f = takeHeadLocked();
      releaseFrame(f);
    }
  }
}

version (unittest) {
  import core.time : msecs;

  shared int testReleaseCount;

  void countTestRelease(void* ctx) nothrow {
    atomicOp!"+="(testReleaseCount, 1);
  }

  VideoFrame testFrame(long ptsUs, uint generation) {
    VideoFrame f;
    f.ptsUs = ptsUs;
    f.generation = generation;
    f.release = &countTestRelease;
    return f;
  }

  VideoFrameQueue.PushResult pushTestFrame(
    VideoFrameQueue q, long ptsUs, uint generation
  ) {
    assert(q !is null);
    VideoFrame f = testFrame(ptsUs, generation);
    const auto r = q.push(f, Duration.zero);
    // The caller keeps ownership of a rejected frame.
    releaseFrame(f);
    return r;
  }

  /// Releases a frame returned by `popFirst` or `popDue`, if any.
  void releasePopped(Nullable!VideoFrame popped) nothrow {
    if (!popped.isNull) {
      VideoFrame f = popped.get;
      releaseFrame(f);
    }
  }
}

unittest {
  // FIFO push and pop.
  alias R = VideoFrameQueue.PushResult;
  auto q = new VideoFrameQueue(4);
  assert(pushTestFrame(q, 10, 0) == R.accepted);
  assert(pushTestFrame(q, 20, 0) == R.accepted);
  assert(pushTestFrame(q, 30, 0) == R.accepted);
  assert(q.length() == 3);
  assert(q.peekNextPts().get == 10);
  foreach (expected; [10, 20, 30]) {
    Nullable!VideoFrame f = q.popFirst();
    assert(!f.isNull);
    assert(f.get.ptsUs == expected);
    releasePopped(f);
  }
  assert(q.popFirst().isNull);
  assert(q.peekNextPts().isNull);
}

unittest {
  // Accepted push clears the caller's release; flush releases all.
  alias R = VideoFrameQueue.PushResult;
  atomicStore(testReleaseCount, 0);
  auto q = new VideoFrameQueue(4);
  VideoFrame f = testFrame(1, 0);
  assert(q.push(f, Duration.zero) == R.accepted);
  assert(f.release is null);
  assert(pushTestFrame(q, 2, 0) == R.accepted);
  assert(pushTestFrame(q, 3, 0) == R.accepted);
  const uint before = q.getGeneration();
  const uint gen = q.flush();
  assert(gen == before + 1);
  assert(q.getGeneration() == gen);
  assert(q.length() == 0);
  assert(atomicLoad(testReleaseCount) == 3);
}

unittest {
  // A stale push is rejected and the caller keeps ownership.
  alias R = VideoFrameQueue.PushResult;
  auto q = new VideoFrameQueue(2);
  q.flush();
  VideoFrame f = testFrame(5, 0);
  assert(q.push(f, Duration.zero) == R.stale);
  assert(f.release !is null);
  releaseFrame(f);
  assert(q.length() == 0);
  assert(pushTestFrame(q, 5, q.getGeneration()) == R.accepted);
  q.close();
}

unittest {
  // popDue drops late frames and returns the newest due one.
  atomicStore(testReleaseCount, 0);
  auto q = new VideoFrameQueue(8);
  foreach (pts; [100, 200, 300, 400]) {
    assert(pushTestFrame(q, pts, 0) == VideoFrameQueue.PushResult.accepted);
  }
  Nullable!VideoFrame f = q.popDue(350);
  assert(!f.isNull);
  assert(f.get.ptsUs == 300);
  assert(atomicLoad(testReleaseCount) == 2);
  assert(q.length() == 1);
  // A future head returns null and keeps the frame.
  assert(q.popDue(399).isNull);
  assert(q.length() == 1);
  releasePopped(f);
  assert(atomicLoad(testReleaseCount) == 3);
  q.close();
  assert(atomicLoad(testReleaseCount) == 4);
}

unittest {
  // A full queue push with a short wait returns full.
  alias R = VideoFrameQueue.PushResult;
  auto q = new VideoFrameQueue(1);
  assert(pushTestFrame(q, 1, 0) == R.accepted);
  VideoFrame f = testFrame(2, 0);
  assert(q.push(f, 1.msecs) == R.full);
  assert(f.release !is null);
  q.close();
  assert(q.isClosed());
  q.close();
  assert(q.push(f, Duration.zero) == R.closed);
  releaseFrame(f);
}

unittest {
  // close unblocks a push waiting on another thread.
  import core.thread : Thread;
  import core.time : seconds;
  alias R = VideoFrameQueue.PushResult;
  auto q = new VideoFrameQueue(1);
  assert(pushTestFrame(q, 1, 0) == R.accepted);
  shared int result = -1;
  auto t = new Thread({
    VideoFrame f = testFrame(2, 0);
    atomicStore(result, cast(int) q.push(f, 30.seconds));
    releaseFrame(f);
  });
  t.isDaemon = true;
  t.start();
  Thread.sleep(20.msecs);
  q.close();
  const MonoTime deadline = MonoTime.currTime + 5.seconds;
  while (t.isRunning && MonoTime.currTime < deadline) {
    Thread.sleep(1.msecs);
  }
  assert(!t.isRunning, "blocked push was not woken by close");
  t.join();
  assert(atomicLoad(result) == cast(int) R.closed);
}

unittest {
  // onWake fires once until clearWakePending.
  auto q = new VideoFrameQueue(4);
  int wakes;
  q.onWake(() nothrow { ++wakes; });
  assert(pushTestFrame(q, 1, 0) == VideoFrameQueue.PushResult.accepted);
  assert(wakes == 1);
  assert(pushTestFrame(q, 2, 0) == VideoFrameQueue.PushResult.accepted);
  assert(wakes == 1);
  releasePopped(q.popFirst());
  releasePopped(q.popFirst());
  assert(pushTestFrame(q, 3, 0) == VideoFrameQueue.PushResult.accepted);
  assert(wakes == 1);
  q.clearWakePending();
  assert(pushTestFrame(q, 4, 0) == VideoFrameQueue.PushResult.accepted);
  assert(wakes == 1); // Not empty before this push.
  releasePopped(q.popFirst());
  releasePopped(q.popFirst());
  assert(pushTestFrame(q, 5, 0) == VideoFrameQueue.PushResult.accepted);
  assert(wakes == 2);
  q.close();
}
