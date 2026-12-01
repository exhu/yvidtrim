/**
 * video_producer.d - Synthetic I420 frame source for the Page 12 video
 * showcase. Simulates a decoder driven by a yguilib `VideoProducer`.
 *
 * Threads: `next` and `seek` run on the producer's worker thread; the
 * frame `release` callback (which takes the pool mutex) may run on any
 * thread, including under the queue's lock. The pool mutex is never
 * held while calling into the queue.
 */
module guidemo.pages.video_producer;

import core.sync.condition : Condition;
import core.sync.mutex : Mutex;
import core.time : Duration, msecs;
import std.typecons : Nullable;
import yguilib.video.clock : frameFromPts, ptsFromFrame;
import yguilib.video.frame : VideoFrame, VideoFrameStorage, VideoPixelFormat,
  YuvMatrix, YuvRange, releaseFrame;
import yguilib.video.producer : DecodeStatus, FrameSource;

/// View event sent (via the producer's `onEnd`) once per generation when
/// the stream ends; `value[0]` is the generation.
enum videoEosEvent = "videoEos";

/// Number of frame buffers in the producer pool.
enum size_t videoPoolSize = 8;

/// Size, rate and length of the synthetic stream.
struct SyntheticVideoFormat {
  /// Luma width (even, > 0).
  int width = 1280;
  /// Luma height (even, > 0).
  int height = 720;
  /// Frames per second (> 0).
  int fps = 25;
  /// Stream length in microseconds (> 0).
  long durationUs = 60_000_000;

  /// Sets the luma size.
  ref SyntheticVideoFormat withSize(int w, int h) return {
    width = w;
    height = h;
    return this;
  }

  /// Sets the frame rate.
  ref SyntheticVideoFormat withFps(int framesPerSecond) return {
    fps = framesPerSecond;
    return this;
  }

  /// Sets the stream length in microseconds.
  ref SyntheticVideoFormat withDurationUs(long us) return {
    durationUs = us;
    return this;
  }
}

/**
 * Simulated decoder: fills I420 frames (75% colour bars, a moving white
 * box and a 16-bit frame-number strip) from a pool of `videoPoolSize`
 * buffers for a `VideoProducer`.
 */
final class SyntheticFrameSource : FrameSource {
  @disable this();

  /// Creates a source positioned at pts 0 producing frames in `fmt`.
  this(in SyntheticVideoFormat fmt) {
    assert(fmt.width > 0 && fmt.width % 2 == 0, "width must be even");
    assert(fmt.height > 0 && fmt.height % 2 == 0, "height must be even");
    assert(fmt.fps > 0 && fmt.durationUs > 0);
    this.fmt = fmt;
    mutex = new Mutex();
    cond = new Condition(mutex);
    foreach (ref slot; pool) {
      slot.owner = this;
      slot.data = new ubyte[frameBytes()];
      slot.free = true;
      fillBars(slot.data, BarRect(0, 0, fmt.width, fmt.height));
    }
  }

  invariant {
    assert(mutex !is null);
    assert(cond !is null);
  }

  /// Worker thread. The next frame is the one nearest to `ptsUs`.
  void seek(long ptsUs) {
    frameIndex = frameFromPts(ptsUs, fmt.fps);
  }

  /**
   * Worker thread. Fills `f` with the next frame; `again` when no pool
   * buffer frees up within 20 ms, `endOfStream` past the duration.
   */
  DecodeStatus next(ref VideoFrame f) {
    if (ptsFromFrame(frameIndex, fmt.fps) >= fmt.durationUs) {
      return DecodeStatus.endOfStream;
    }
    const Nullable!size_t idx = acquireBuffer(20.msecs);
    if (idx.isNull) {
      return DecodeStatus.again;
    }
    f = fillFrame(idx.get, frameIndex);
    ++frameIndex;
    return DecodeStatus.frame;
  }

  /// Number of pool buffers not held by a frame.
  size_t freeBufferCount() {
    mutex.lock();
    scope (exit) mutex.unlock();
    size_t n = 0;
    foreach (ref slot; pool) {
      n += slot.free ? 1 : 0;
    }
    return n;
  }

private:
  /// One pool buffer: Y, U and V planes back to back.
  static struct PoolSlot {
    SyntheticFrameSource owner;
    ubyte[] data;
    bool free;
    bool hasBox;
    BarRect box;
  }

  /// Axis-aligned luma rectangle (even coordinates and sizes).
  static struct BarRect {
    int x;
    int y;
    int w;
    int h;
  }

  SyntheticVideoFormat fmt;
  Mutex mutex;
  Condition cond;
  PoolSlot[videoPoolSize] pool;
  // Worker-thread state.
  long frameIndex;

  enum int stripHeight = 32;
  enum int stripBits = 16;

  size_t lumaBytes() const {
    return cast(size_t) fmt.width * fmt.height;
  }

  size_t chromaBytes() const {
    return cast(size_t) (fmt.width / 2) * (fmt.height / 2);
  }

  size_t frameBytes() const {
    return lumaBytes() + 2 * chromaBytes();
  }

  int boxSize() const {
    return (fmt.height / 6) & ~1;
  }

  // Takes a free pool buffer, waiting up to `timeout`; null on timeout.
  Nullable!size_t acquireBuffer(Duration timeout) {
    mutex.lock();
    scope (exit) mutex.unlock();
    foreach (attempt; 0 .. 2) {
      foreach (i, ref slot; pool) {
        if (slot.free) {
          slot.free = false;
          return Nullable!size_t(i);
        }
      }
      if (attempt == 0) {
        cond.wait(timeout);
      }
    }
    return Nullable!size_t.init;
  }

  // Frame `release` callback: returns the buffer to the pool.
  static void releaseSlot(void* ctx) nothrow {
    auto slot = cast(PoolSlot*) ctx;
    slot.owner.returnSlot(slot);
  }

  void returnSlot(PoolSlot* slot) nothrow {
    try {
      mutex.lock();
      scope (exit) mutex.unlock();
      slot.free = true;
      cond.notifyAll();
    } catch (Exception) {
      // Mutex and condition errors are fatal in practice; keep nothrow.
    }
  }

  // Draws frame `index` into buffer `idx` and wraps it (generation 0;
  // the producer sets it).
  VideoFrame fillFrame(size_t idx, long index) {
    PoolSlot* slot = &pool[idx];
    const long pts = ptsFromFrame(index, fmt.fps);
    if (slot.hasBox) {
      fillBars(slot.data, slot.box);
    }
    slot.box = boxRect(pts, index);
    slot.hasBox = true;
    fillRect(slot.data, slot.box, YuvColor(235, 128, 128));
    drawFrameStrip(slot.data, index);
    return wrapFrame(slot, pts);
  }

  VideoFrame wrapFrame(PoolSlot* slot, long pts) {
    VideoFrame f;
    f.storage = VideoFrameStorage.cpu;
    f.format = VideoPixelFormat.i420;
    f.width = fmt.width;
    f.height = fmt.height;
    f.matrix = YuvMatrix.bt709;
    f.range = YuvRange.limited;
    f.ptsUs = pts;
    const ubyte* base = slot.data.ptr;
    f.planes[0].data = base;
    f.planes[0].pitch = fmt.width;
    f.planes[1].data = base + lumaBytes();
    f.planes[1].pitch = fmt.width / 2;
    f.planes[2].data = base + lumaBytes() + chromaBytes();
    f.planes[2].pitch = fmt.width / 2;
    f.release = &releaseSlot;
    f.releaseCtx = cast(void*) slot;
    return f;
  }

  // Box x follows pts over the duration; y bounces with frame % 50.
  BarRect boxRect(long pts, long frameIndex) const {
    const int box = boxSize();
    const long travelX = fmt.width - box;
    const long travelY = fmt.height - stripHeight - box;
    const long clampedPts = pts < fmt.durationUs ? pts : fmt.durationUs;
    const int x = cast(int) (clampedPts * travelX / fmt.durationUs);
    const int y = cast(int) ((frameIndex % 50) * travelY / 49);
    return BarRect(x & ~1, y & ~1, box, box);
  }

  // 16 blocks across the bottom strip, MSB first: white = 1, black = 0.
  void drawFrameStrip(ubyte[] data, long frameIndex) {
    const int blockW = (fmt.width / stripBits) & ~1;
    foreach (bit; 0 .. stripBits) {
      const bool on = ((frameIndex >> (stripBits - 1 - bit)) & 1) != 0;
      fillRect(
        data,
        BarRect(bit * blockW, fmt.height - stripHeight, blockW, stripHeight),
        on ? YuvColor(235, 128, 128) : YuvColor(16, 128, 128)
      );
    }
  }

  static struct YuvColor {
    ubyte y;
    ubyte u;
    ubyte v;
  }

  /// BT.709 limited-range 75% colour bars: white, yellow, cyan, green,
  /// magenta, red, blue.
  static immutable YuvColor[7] bars = [
    YuvColor(180, 128, 128),
    YuvColor(168, 44, 136),
    YuvColor(145, 147, 44),
    YuvColor(133, 63, 52),
    YuvColor(63, 193, 204),
    YuvColor(51, 109, 212),
    YuvColor(28, 212, 120),
  ];

  YuvColor barAt(int x) const {
    const size_t i = cast(size_t) x * bars.length / fmt.width;
    return bars[i < bars.length ? i : bars.length - 1];
  }

  // Repaints the colour bars inside `r`.
  void fillBars(ubyte[] data, in BarRect r) {
    foreach (x; r.x .. r.x + r.w) {
      const YuvColor c = barAt(x);
      foreach (y; r.y .. r.y + r.h) {
        data[cast(size_t) y * fmt.width + x] = c.y;
      }
    }
    const int cw = fmt.width / 2;
    foreach (cx; r.x / 2 .. (r.x + r.w) / 2) {
      const YuvColor c = barAt(cx * 2);
      foreach (cy; r.y / 2 .. (r.y + r.h) / 2) {
        const size_t off = cast(size_t) cy * cw + cx;
        data[lumaBytes() + off] = c.u;
        data[lumaBytes() + chromaBytes() + off] = c.v;
      }
    }
  }

  // Fills `r` (even coordinates) with a solid colour.
  void fillRect(ubyte[] data, in BarRect r, in YuvColor c) {
    foreach (y; r.y .. r.y + r.h) {
      const size_t row = cast(size_t) y * fmt.width;
      data[row + r.x .. row + r.x + r.w] = c.y;
    }
    const int cw = fmt.width / 2;
    foreach (cy; r.y / 2 .. (r.y + r.h) / 2) {
      const size_t row = cast(size_t) cy * cw;
      const size_t u0 = lumaBytes() + row + r.x / 2;
      const size_t v0 = u0 + chromaBytes();
      data[u0 .. u0 + r.w / 2] = c.u;
      data[v0 .. v0 + r.w / 2] = c.v;
    }
  }
}

// Frame fill (box, strip, bars) and pool return on release; no thread.
unittest {
  SyntheticVideoFormat fmt;
  fmt.withSize(320, 180).withFps(25).withDurationUs(2_000_000);
  auto p = new SyntheticFrameSource(fmt);
  assert(p.freeBufferCount() == videoPoolSize);

  // Frame 25 (pts 1 s): box at x = 0.5 * (320 - 30) = 145 -> 144.
  const Nullable!size_t idx = p.acquireBuffer(1.msecs);
  assert(!idx.isNull);
  assert(p.freeBufferCount() == videoPoolSize - 1);
  VideoFrame f = p.fillFrame(idx.get, 25);
  assert(f.ptsUs == 1_000_000);
  assert(f.generation == 0);
  assert(f.format == VideoPixelFormat.i420);
  assert(f.matrix == YuvMatrix.bt709 && f.range == YuvRange.limited);
  assert(f.planes[0].pitch == 320 && f.planes[1].pitch == 160);

  const ubyte* yp = f.planes[0].data;
  const int boxY = cast(int) ((25 % 50) * (180 - 32 - 30) / 49) & ~1;
  assert(yp[boxY * 320 + 144] == 235);
  assert(yp[boxY * 320 + 143] != 235);
  // Top-left corner is the white 75% bar.
  assert(yp[0] == 180);
  assert(f.planes[1].data[0] == 128);
  // Strip: 25 = 0b11001 -> bits 11, 12 and 15 set (MSB first).
  const int stripRow = (180 - 16) * 320;
  const int blockW = 20;
  assert(yp[stripRow + 11 * blockW + 1] == 235);
  assert(yp[stripRow + 13 * blockW + 1] == 16);
  assert(yp[stripRow + 15 * blockW + 1] == 235);

  // Reusing the buffer restores the old box area to bars.
  releaseFrame(f);
  assert(p.freeBufferCount() == videoPoolSize);
  VideoFrame g = p.fillFrame(idx.get, 0);
  assert(g.planes[0].data[boxY * 320 + 144] != 235);
  releaseFrame(g);
  assert(p.freeBufferCount() == videoPoolSize);
}

version (unittest) {
  /// Polls `done` every millisecond for up to 5 s; returns its last value.
  bool waitForSynthetic(scope bool delegate() done) {
    import core.thread : Thread;
    import core.time : MonoTime, seconds;

    const MonoTime deadline = MonoTime.currTime + 5.seconds;
    while (!done() && MonoTime.currTime < deadline) {
      Thread.sleep(1.msecs);
    }
    return done();
  }
}

// A VideoProducer fills the queue from the source, seeks with a new
// generation and returns every buffer after stop + close.
unittest {
  import yguilib.video.frame_queue : VideoFrameQueue;
  import yguilib.video.producer : VideoProducer;

  auto queue = new VideoFrameQueue(4);
  SyntheticVideoFormat fmt;
  fmt.withSize(64, 36).withFps(25).withDurationUs(1_000_000);
  auto src = new SyntheticFrameSource(fmt);
  auto p = new VideoProducer(queue, src, null);
  scope (exit) queue.close();
  scope (exit) p.stop();
  p.start(0);
  assert(waitForSynthetic(() => queue.length() == 4));
  const uint g = queue.flush();
  p.seek(500_000, g);
  assert(waitForSynthetic(() => queue.length() > 0));
  auto first = queue.popFirst();
  assert(!first.isNull);
  VideoFrame head = first.get;
  assert(head.generation == g);
  // frameFromPts(500 ms) = frame 13 -> pts 520 ms.
  assert(head.ptsUs == 520_000);
  releaseFrame(head);
  p.stop();
  assert(!p.running());
  queue.close();
  assert(src.freeBufferCount() == videoPoolSize);
}

// End of stream: onEnd receives the generation once.
unittest {
  import core.atomic : atomicLoad, atomicOp, atomicStore;
  import core.thread : Thread;
  import yguilib.video.frame_queue : VideoFrameQueue;
  import yguilib.video.producer : VideoProducer;

  auto queue = new VideoFrameQueue(8);
  SyntheticVideoFormat fmt;
  // 25 fps, 200 ms: frames 0 .. 4.
  fmt.withSize(64, 36).withFps(25).withDurationUs(200_000);
  auto src = new SyntheticFrameSource(fmt);
  shared int calls;
  shared uint lastGeneration;
  shared bool lastFailed;
  auto p = new VideoProducer(queue, src, (uint generation, bool failed) {
    atomicStore(lastGeneration, generation);
    atomicStore(lastFailed, failed);
    atomicOp!"+="(calls, 1);
  });
  scope (exit) queue.close();
  scope (exit) p.stop();
  const uint g0 = queue.generation();
  p.start(0);
  assert(waitForSynthetic(() => atomicLoad(calls) == 1));
  assert(atomicLoad(lastGeneration) == g0);
  assert(!atomicLoad(lastFailed));
  assert(queue.length() == 5);
  Thread.sleep(120.msecs);
  assert(atomicLoad(calls) == 1, "reported once per generation");
  p.stop();
  queue.close();
  assert(src.freeBufferCount() == videoPoolSize);
}
