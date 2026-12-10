/**
 * Decoder-agnostic worker thread that feeds a `VideoFrameQueue`.
 *
 * A client implements `FrameSource` (seek and decode one frame); the
 * `VideoProducer` owns the thread, the stop/seek mailbox, generation
 * tracking, push retries and the end-of-stream report.
 *
 * Threads: the GUI thread calls `start`, `seek` and `stop` (commands go
 * through a mutex-protected mailbox); `FrameSource` methods and `onEnd`
 * run on the worker thread. The worker never holds the mailbox mutex
 * while it calls the source or the queue, because the queue calls frame
 * `release` callbacks under its own lock and a source may lock its own
 * pool there.
 */
module yguilib.video.producer;
import core.sync.condition : Condition;
import core.sync.mutex : Mutex;
import core.thread : Thread;
import core.time : Duration, msecs;
import yguilib.video.frame : releaseFrame, VideoFrame;
import yguilib.video.frame_queue : VideoFrameQueue;

/// Result of FrameSource.next.
enum DecodeStatus {
  frame,       /// The frame argument was filled.
  again,       /// Nothing yet (time budget used up); call `next` again.
  endOfStream, /// No more frames after the current position.
  failed,      /// Unrecoverable decode error for this position.
}

/**
 * Frame decoder driven by a `VideoProducer`. All methods run on the
 * producer's worker thread only.
 */
interface FrameSource {
  /**
   * Repositions the source: the next frame is the one at (or nearest)
   * `ptsUs`. Precise seeking (decoding forward to the target) is the
   * source's job.
   */
  void seek(long ptsUs);

  /**
   * Decodes the next frame. On `frame`, `f` is filled (pts, pixels,
   * `release`); the producer sets its generation. Must not block longer
   * than about 20 ms: return `again` instead so stop and seek commands
   * are seen promptly. `failed` means an unrecoverable decode error for
   * this position.
   */
  DecodeStatus next(ref VideoFrame f);
}

/**
 * Worker thread pulling frames from a `FrameSource` into a
 * `VideoFrameQueue`.
 *
 * The thread is a daemon, so a missing `stop` cannot hang process exit;
 * the owner still calls `stop` (and closes the queue) on shutdown.
 */
final class VideoProducer {
  @disable this();

  /**
   * Creates a stopped producer pulling from `source` (non-null) into
   * `queue` (non-null). `onEnd` (may be null) runs on the worker thread
   * once per generation: with `failed = false` at end of stream, with
   * `failed = true` after a decode failure. It must only do thread-safe
   * work, for example `UiSystem.sendAppEvent`.
   */
  this(
    VideoFrameQueue queue, FrameSource source,
    void delegate(uint generation, bool failed) nothrow onEnd
  ) {
    assert(queue !is null, "queue must not be null");
    assert(source !is null, "source must not be null");
    this.queue = queue;
    this.source = source;
    this.onEnd = onEnd;
    mutex = new Mutex();
    cond = new Condition(mutex);
  }

  invariant {
    assert(queue !is null);
    assert(source !is null);
    assert(mutex !is null);
    assert(cond !is null);
  }

  /**
   * GUI thread. Starts the worker at `ptsUs` with the queue's current
   * generation. Must not be running.
   */
  void start(long ptsUs) {
    assert(thread is null, "producer already started");
    {
      mutex.lock();
      scope (exit) mutex.unlock();
      mail = Mailbox.init;
      mail.hasSeek = true;
      mail.seekPtsUs = ptsUs;
      mail.seekGeneration = queue.getGeneration();
    }
    thread = new Thread(&run);
    thread.isDaemon = true;
    thread.start();
  }

  /**
   * GUI thread. Makes the worker continue at `ptsUs` with frames of
   * `generation` (the value returned by `queue.flush()`).
   */
  void seek(long ptsUs, uint generation) {
    mutex.lock();
    scope (exit) mutex.unlock();
    mail.hasSeek = true;
    mail.seekPtsUs = ptsUs;
    mail.seekGeneration = generation;
    cond.notifyAll();
  }

  /// GUI thread. Stops the worker and joins it. Idempotent.
  void stop() {
    if (thread is null) {
      return;
    }
    {
      mutex.lock();
      scope (exit) mutex.unlock();
      mail.stop = true;
      cond.notifyAll();
    }
    thread.join();
    thread = null;
  }

  /// True after `start` and before `stop` (even if the worker exited).
  bool getRunning() const {
    return thread !is null;
  }

private:
  /// Pending GUI-to-worker commands.
  static struct Mailbox {
    bool stop;
    bool hasSeek;
    long seekPtsUs;
    uint seekGeneration;
  }

  /// Kind of mail taken by the worker.
  enum MailKind {
    none,
    seek,
    stop,
  }

  /// Result of `takeMail`; `seekPtsUs` is valid for `MailKind.seek`.
  static struct TakenMail {
    MailKind kind;
    long seekPtsUs;
  }

  /// Result of `pushFrame`.
  enum PushOutcome {
    pushed,
    dropped,
    closed,
  }

  VideoFrameQueue queue;
  FrameSource source;
  void delegate(uint generation, bool failed) nothrow onEnd;
  Mutex mutex;
  Condition cond;
  Mailbox mail;
  Thread thread;
  // Worker-thread state.
  uint workerGeneration;
  bool endSent;

  // Worker thread entry point.
  void run() {
    while (true) {
      const TakenMail m = takeMail();
      if (m.kind == MailKind.stop) {
        return;
      }
      if (m.kind == MailKind.seek) {
        source.seek(m.seekPtsUs);
      }
      if (endSent) {
        waitForMail(50.msecs);
        continue;
      }
      if (decodeOne() == PushOutcome.closed) {
        return;
      }
    }
  }

  // Takes pending mail; a seek also resets the worker generation and
  // the end report. The caller applies the seek to the source.
  TakenMail takeMail() {
    mutex.lock();
    scope (exit) mutex.unlock();
    if (mail.stop) {
      return TakenMail(MailKind.stop, 0);
    }
    if (!mail.hasSeek) {
      return TakenMail(MailKind.none, 0);
    }
    mail.hasSeek = false;
    workerGeneration = mail.seekGeneration;
    endSent = false;
    return TakenMail(MailKind.seek, mail.seekPtsUs);
  }

  bool hasMail() {
    mutex.lock();
    scope (exit) mutex.unlock();
    return mail.stop || mail.hasSeek;
  }

  void waitForMail(Duration timeout) {
    mutex.lock();
    scope (exit) mutex.unlock();
    if (!mail.stop && !mail.hasSeek) {
      cond.wait(timeout);
    }
  }

  // Asks the source for one frame and pushes it, or reports the end.
  PushOutcome decodeOne() {
    VideoFrame f;
    final switch (source.next(f)) {
      case DecodeStatus.frame:
        f.generation = workerGeneration;
        return pushFrame(f);
      case DecodeStatus.again:
        return PushOutcome.dropped;
      case DecodeStatus.endOfStream:
        reportEnd(false);
        return PushOutcome.dropped;
      case DecodeStatus.failed:
        reportEnd(true);
        return PushOutcome.dropped;
    }
  }

  // Calls `onEnd` once per generation.
  void reportEnd(bool failed) {
    if (endSent) {
      return;
    }
    endSent = true;
    if (onEnd !is null) {
      onEnd(workerGeneration, failed);
    }
  }

  // Pushes `f`, retrying while the queue is full and no command waits.
  PushOutcome pushFrame(ref VideoFrame f) {
    while (true) {
      final switch (queue.push(f, 10.msecs)) {
        case VideoFrameQueue.PushResult.accepted:
          return PushOutcome.pushed;
        case VideoFrameQueue.PushResult.stale:
          releaseFrame(f);
          // The seek command follows the flush; wait for it.
          waitForMail(10.msecs);
          return PushOutcome.dropped;
        case VideoFrameQueue.PushResult.closed:
          releaseFrame(f);
          return PushOutcome.closed;
        case VideoFrameQueue.PushResult.full:
          if (hasMail()) {
            releaseFrame(f);
            return PushOutcome.dropped;
          }
          break;
      }
    }
  }
}

version (unittest) {
  import core.atomic : atomicLoad, atomicOp, atomicStore;
  import core.time : MonoTime, seconds;
  import yguilib.video.clock : frameFromPts, ptsFromFrame;
  import yguilib.video.frame : VideoPixelFormat;

package(yguilib.video):
  /// Fake source: 2x2 rgba8 frames at a fixed rate, counting releases.
  final class ProducerTestSource : FrameSource {
    /// `failAtFrame` < 0 never fails.
    this(int fps, long durationUs, long failAtFrame) {
      assert(fps > 0 && durationUs > 0);
      this.fps = fps;
      this.durationUs = durationUs;
      this.failAtFrame = failAtFrame;
    }

    void seek(long ptsUs) {
      frameIndex = frameFromPts(ptsUs, fps);
    }

    DecodeStatus next(ref VideoFrame f) {
      if (frameIndex == failAtFrame) {
        return DecodeStatus.failed;
      }
      const long pts = ptsFromFrame(frameIndex, fps);
      if (pts >= durationUs) {
        return DecodeStatus.endOfStream;
      }
      f.format = VideoPixelFormat.rgba8;
      f.width = 2;
      f.height = 2;
      f.ptsUs = pts;
      f.planes[0].data = pixels.ptr;
      f.planes[0].pitch = 8;
      f.release = &countRelease;
      f.releaseCtx = cast(void*) this;
      atomicOp!"+="(produced, 1);
      ++frameIndex;
      return DecodeStatus.frame;
    }

    /// Frames handed out so far.
    int getProducedCount() const {
      return atomicLoad(produced);
    }

    /// Frames released so far.
    int getReleasedCount() const {
      return atomicLoad(released);
    }

  private:
    static immutable ubyte[16] pixels;
    int fps;
    long durationUs;
    long failAtFrame;
    long frameIndex;
    shared int produced;
    shared int released;

    static void countRelease(void* ctx) nothrow {
      auto s = cast(ProducerTestSource) ctx;
      atomicOp!"+="(s.released, 1);
    }
  }

  /// Polls `done` every millisecond for up to 5 s; returns its last value.
  bool waitForCondition(scope bool delegate() done) {
    const MonoTime deadline = MonoTime.currTime + 5.seconds;
    while (!done() && MonoTime.currTime < deadline) {
      Thread.sleep(1.msecs);
    }
    return done();
  }

  /// Records `onEnd` calls (worker thread) for the test thread.
  final class EndRecorder {
    shared int calls;
    shared uint lastGeneration;
    shared bool lastFailed;

    void record(uint generation, bool failed) nothrow {
      atomicStore(lastGeneration, generation);
      atomicStore(lastFailed, failed);
      atomicOp!"+="(calls, 1);
    }
  }
}

unittest {
  // start fills the queue; stop is prompt; every frame is released.
  auto queue = new VideoFrameQueue(4);
  auto src = new ProducerTestSource(25, 10_000_000, -1);
  auto p = new VideoProducer(queue, src, null);
  assert(!p.getRunning());
  scope (exit) queue.close();
  scope (exit) p.stop();
  p.start(0);
  assert(p.getRunning());
  assert(waitForCondition(() => queue.length() == 4));
  const MonoTime t0 = MonoTime.currTime;
  p.stop();
  assert(MonoTime.currTime - t0 < 1.seconds, "stop was not prompt");
  assert(!p.getRunning());
  p.stop();
  queue.close();
  assert(src.getProducedCount() >= 4);
  assert(src.getReleasedCount() == src.getProducedCount());
}

unittest {
  // seek: the next head has the flushed generation and the target pts.
  auto queue = new VideoFrameQueue(4);
  auto src = new ProducerTestSource(25, 10_000_000, -1);
  auto p = new VideoProducer(queue, src, null);
  scope (exit) queue.close();
  scope (exit) p.stop();
  p.start(0);
  assert(waitForCondition(() => queue.length() == 4));
  const uint g = queue.flush();
  p.seek(500_000, g);
  assert(waitForCondition(() => queue.length() > 0));
  auto first = queue.popFirst();
  assert(!first.isNull);
  VideoFrame head = first.get;
  assert(head.generation == g);
  // frameFromPts(500 ms) = frame 13 -> pts 520 ms.
  assert(head.ptsUs == 520_000);
  releaseFrame(head);
  p.stop();
  queue.close();
  assert(src.getReleasedCount() == src.getProducedCount());
}

unittest {
  // onEnd runs once per generation at end of stream.
  auto queue = new VideoFrameQueue(8);
  // 25 fps, 200 ms: frames 0 .. 4.
  auto src = new ProducerTestSource(25, 200_000, -1);
  auto rec = new EndRecorder();
  auto p = new VideoProducer(queue, src, &rec.record);
  scope (exit) queue.close();
  scope (exit) p.stop();
  const uint g0 = queue.getGeneration();
  p.start(0);
  assert(waitForCondition(() => atomicLoad(rec.calls) == 1));
  assert(atomicLoad(rec.lastGeneration) == g0);
  assert(!atomicLoad(rec.lastFailed));
  assert(queue.length() == 5);
  // The worker keeps polling its mailbox but does not report again.
  Thread.sleep(120.msecs);
  assert(atomicLoad(rec.calls) == 1);

  // A seek near the end reports again with the new generation.
  const uint g1 = queue.flush();
  p.seek(160_000, g1);
  assert(waitForCondition(() => atomicLoad(rec.calls) == 2));
  assert(atomicLoad(rec.lastGeneration) == g1);
  assert(!atomicLoad(rec.lastFailed));
  assert(queue.length() == 1);
  assert(queue.peekNextPts().get == 160_000);
  Thread.sleep(120.msecs);
  assert(atomicLoad(rec.calls) == 2);
  p.stop();
  queue.close();
  assert(src.getReleasedCount() == src.getProducedCount());
}

unittest {
  // A decode failure reports onEnd with failed = true, once.
  auto queue = new VideoFrameQueue(8);
  auto src = new ProducerTestSource(25, 10_000_000, 2);
  auto rec = new EndRecorder();
  auto p = new VideoProducer(queue, src, &rec.record);
  scope (exit) queue.close();
  scope (exit) p.stop();
  p.start(0);
  assert(waitForCondition(() => atomicLoad(rec.calls) == 1));
  assert(atomicLoad(rec.lastFailed));
  assert(queue.length() == 2);
  Thread.sleep(120.msecs);
  assert(atomicLoad(rec.calls) == 1);
  p.stop();
  queue.close();
  assert(src.getReleasedCount() == src.getProducedCount());
}

unittest {
  // A closed queue makes the worker exit; stop still joins quickly.
  auto queue = new VideoFrameQueue(2);
  auto src = new ProducerTestSource(25, 10_000_000, -1);
  auto p = new VideoProducer(queue, src, null);
  scope (exit) queue.close();
  scope (exit) p.stop();
  p.start(0);
  assert(waitForCondition(() => queue.length() == 2));
  queue.close();
  // After the exit nothing is decoded any more.
  Thread.sleep(50.msecs);
  const int produced = src.getProducedCount();
  Thread.sleep(50.msecs);
  assert(src.getProducedCount() == produced, "worker kept decoding");
  assert(p.getRunning());
  const MonoTime t0 = MonoTime.currTime;
  p.stop();
  assert(MonoTime.currTime - t0 < 1.seconds, "stop was not prompt");
  assert(!p.getRunning());
  assert(src.getReleasedCount() == src.getProducedCount());
}
