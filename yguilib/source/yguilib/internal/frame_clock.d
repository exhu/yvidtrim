/**
 * frame_clock.d - `FrameClock`: one-shot frame requests of animations, run
 * together once per displayed frame.
 */
module yguilib.internal.frame_clock;

import yguilib.internal.allochelpers : ReusableArray, SmallBuffer;
import yguilib.timers : displayFps, FrameTime;

package(yguilib):

/// Refresh rate used when the display does not report one.
enum float fallbackRefreshHz = 60.0f;

/**
 * Decides when requested frames run.
 *
 * - After a frame whose buffer swap waits for the display, the next one is due
 *   at once: the swap is the wait.
 * - Otherwise (nothing drawn, no vsync, hidden window) it is due one display
 *   period later, so the event loop never spins.
 * - A swap that should wait but returns at once several times in a row is not
 *   trusted until the animations end.
 */
struct FrameClock {
  /// Sets the display refresh rate; an unusable value means
  /// `fallbackRefreshHz`.
  void setRefreshHz(float hz) {
    const float usable = hz >= 1.0f && hz <= 1000.0f ? hz : fallbackRefreshHz;
    fPeriodNs = cast(long) (nsPerSec / usable);
  }

  /// Requests one frame for `owner`, at most `maxFps` per second
  /// (`displayFps` = no limit). Requests for one frame are merged and the
  /// highest rate wins.
  void request(Object owner, uint maxFps, long nowNs) {
    assert(owner !is null, "frame owner must not be null");
    const ptrdiff_t idx = findIndex(owner);
    if (idx < 0) {
      if (fEntries.empty) {
        fShortGaps = 0;
        fSwapUntrusted = false;
      }
      fEntries.push(Entry(owner, maxFps, nowNs, nowNs, true, true));
      return;
    }
    Entry* e = &fEntries[cast(size_t) idx];
    e.maxFps = e.isRequested ? fasterFps(e.maxFps, maxFps) : maxFps;
    e.isRequested = true;
  }

  /// Drops the request of `owner`; no-op without one.
  void cancel(const Object owner) {
    fEntries.compact((const ref Entry e) => e.owner !is owner);
  }

  bool isRequested(const Object owner) const {
    const ptrdiff_t idx = findIndex(owner);
    return idx >= 0 && fEntries[cast(size_t) idx].isRequested;
  }

  /// Milliseconds until the next frame, rounded up; -1 without a request.
  int nextWaitTimeoutMs(long nowNs) const {
    import std.algorithm.comparison : max, min;

    bool found = false;
    long earliestNs = 0;
    foreach (const ref e; fEntries[]) {
      if (e.isRequested && (!found || e.dueNs < earliestNs)) {
        earliestNs = e.dueNs;
        found = true;
      }
    }
    if (!found) {
      return -1;
    }
    const long waitNs = max(earliestNs, fNextFrameNs) - nowNs;
    if (waitNs <= 0) {
      return 0;
    }
    return cast(int) min(cast(long) int.max, (waitNs + 999_999L) / 1_000_000L);
  }

  /**
   * Calls `onFrame` for every owner whose frame is due; it requests again to
   * continue. Returns true if there was one: call `endFrame` after rendering.
   */
  bool runDueFrames(
    long nowNs,
    scope void delegate(Object owner, in FrameTime time) onFrame
  ) {
    assert(onFrame !is null);
    if (nowNs < fNextFrameNs) {
      return false;
    }
    SmallBuffer!(Object, 16) due;
    foreach (ref e; fEntries[]) {
      // The nearest display frame is good enough for a limited rate.
      if (e.isRequested && e.dueNs - fPeriodNs / 2 <= nowNs) {
        due.push(e.owner);
      }
    }
    if (due.empty) {
      return false;
    }
    noteFrameStart(nowNs);
    foreach (owner; due[]) {
      const ptrdiff_t idx = findIndex(owner);
      if (idx >= 0) { // else cancelled by an earlier onFrame
        const FrameTime time = advance(fEntries[cast(size_t) idx], nowNs);
        onFrame(owner, time);
      }
    }
    fEntries.compact((const ref Entry e) => e.isRequested);
    return true;
  }

  /// Ends the frame of `runDueFrames`. `swapWaits`: it was drawn, and the
  /// buffer swap is expected to have waited for the display.
  void endFrame(bool swapWaits) {
    fExpectWait = swapWaits && !fSwapUntrusted;
    if (fExpectWait) {
      fNextFrameNs = 0;
      return;
    }
    const long next = fNextFrameNs + fPeriodNs;
    fNextFrameNs = next > fFrameNs ? next : fFrameNs + fPeriodNs;
  }

private:
  enum double nsPerSec = 1_000_000_000.0;
  /// Upper limit of `FrameTime.dtSec` for normal rates, so that animations do
  /// not jump after a stall.
  enum float maxDtSec = 0.1f;
  /// Swaps that may return early in a row: they fill the driver's queue.
  enum uint maxShortGaps = 4;

  struct Entry {
    Object owner;
    uint maxFps;
    long dueNs;
    long lastNs;
    bool isRequested;
    /// No frame yet: `lastNs` is not a frame time.
    bool isFirst;
  }

  static uint fasterFps(uint a, uint b) {
    if (a == displayFps || b == displayFps) {
      return displayFps;
    }
    return a > b ? a : b;
  }

  ptrdiff_t findIndex(const Object owner) const {
    foreach (i, const ref e; fEntries[]) {
      if (e.owner is owner) {
        return cast(ptrdiff_t) i;
      }
    }
    return -1;
  }

  void noteFrameStart(long nowNs) {
    if (fExpectWait && nowNs - fFrameNs < fPeriodNs / 2) {
      fShortGaps++;
      fSwapUntrusted = fSwapUntrusted || fShortGaps >= maxShortGaps;
    } else {
      fShortGaps = 0;
    }
    fFrameNs = nowNs;
  }

  /// Consumes the request of `e` and returns the time of its frame.
  FrameTime advance(ref Entry e, long nowNs) {
    import std.algorithm.comparison : max, min;

    const long limitNs = e.maxFps == displayFps
      ? 0
      : cast(long) (nsPerSec / e.maxFps);
    const long intervalNs = max(limitNs, fPeriodNs);
    const long elapsedNs = e.isFirst ? intervalNs : nowNs - e.lastNs;
    const float intervalSec = cast(float) (intervalNs / nsPerSec);
    const float dtSec = min(
      max(maxDtSec, 2.0f * intervalSec),
      cast(float) (max(0L, elapsedNs) / nsPerSec)
    );
    // Counting from the due time keeps the average rate.
    const long next = e.dueNs + limitNs;
    e.dueNs = next > nowNs ? next : nowNs + limitNs;
    e.lastNs = nowNs;
    e.isRequested = false;
    e.isFirst = false;
    return FrameTime(nowNs, dtSec);
  }

  ReusableArray!Entry fEntries;
  long fPeriodNs = cast(long) (nsPerSec / fallbackRefreshHz);
  /// Start time of the last frame.
  long fFrameNs = 0;
  /// Earliest time of the next frame.
  long fNextFrameNs = 0;
  /// The last swap should have waited for the display.
  bool fExpectWait = false;
  bool fSwapUntrusted = false;
  uint fShortGaps = 0;
}

version (unittest) {
  /// Runs a `FrameClock` on a fake time.
  struct ClockRig {
    FrameClock clock;
    long nowNs = 1_000_000_000L;
    /// Owners in call order, and the time of the last call.
    Object[] called;
    FrameTime last;

    /// Runs the due frames; `again` (may be null) requests the next one.
    bool frame(bool swapWaits, scope void delegate(Object) again) {
      const bool ran = clock.runDueFrames(nowNs, (Object o, in FrameTime t) {
        called ~= o;
        last = t;
        if (again !is null) {
          again(o);
        }
      });
      if (ran) {
        clock.endFrame(swapWaits);
      }
      return ran;
    }

    int waitMs() const {
      return clock.nextWaitTimeoutMs(nowNs);
    }
  }
}

// Requests are merged, last one frame, share its time and can be cancelled.
unittest {
  import std.math.operations : isClose;

  ClockRig rig;
  auto a = new Object();
  auto b = new Object();
  assert(rig.waitMs() == -1);
  assert(!rig.frame(false, null));

  rig.clock.request(a, displayFps, rig.nowNs);
  rig.clock.request(a, displayFps, rig.nowNs);
  rig.clock.request(b, displayFps, rig.nowNs);
  assert(rig.waitMs() == 0);
  assert(rig.frame(false, null));
  assert(rig.called == [a, b]);
  assert(rig.last.nowNs == rig.nowNs);
  // The first frame already moves the animation by one display period.
  assert(isClose(rig.last.dtSec, 1.0f / 60.0f, 1e-4f));
  assert(!rig.clock.isRequested(a));
  assert(rig.waitMs() == -1);

  rig.clock.request(a, displayFps, rig.nowNs);
  rig.clock.cancel(a);
  assert(!rig.clock.isRequested(a) && rig.waitMs() == -1);

  // Cancelled by the frame of another owner.
  rig.called = null;
  rig.nowNs += 100_000_000L;
  rig.clock.request(a, displayFps, rig.nowNs);
  rig.clock.request(b, displayFps, rig.nowNs);
  rig.frame(false, (Object o) { rig.clock.cancel(b); });
  assert(rig.called == [a]);
}

// Without a waiting swap, frames keep the display period and dt is limited.
unittest {
  import std.math.operations : isClose;

  ClockRig rig;
  rig.clock.setRefreshHz(100.0f);
  auto a = new Object();
  void again(Object o) {
    rig.clock.request(o, displayFps, rig.nowNs);
  }

  again(a);
  assert(rig.frame(false, &again));
  assert(rig.waitMs() == 10);
  rig.nowNs += 9_000_000L;
  assert(rig.waitMs() == 1 && !rig.frame(false, &again));
  // Woken 2 ms late: the next frame is not shifted by that.
  rig.nowNs += 3_000_000L;
  assert(rig.frame(false, &again));
  assert(isClose(rig.last.dtSec, 0.012f, 1e-4f));
  assert(rig.waitMs() == 8);
  rig.nowNs += 5_000_000_000L;
  assert(rig.frame(false, &again));
  assert(isClose(rig.last.dtSec, 0.1f, 1e-4f));
  assert(rig.waitMs() == 10);

  rig.clock.setRefreshHz(0.0f);
  assert(rig.clock.fPeriodNs == 16_666_666L);
  rig.clock.setRefreshHz(float.nan);
  assert(rig.clock.fPeriodNs == 16_666_666L);
}

// A waiting swap paces the frames; one that does not wait is replaced by the
// timed wait until the animations end.
unittest {
  ClockRig rig;
  auto a = new Object();
  void again(Object o) {
    rig.clock.request(o, displayFps, rig.nowNs);
  }

  again(a);
  foreach (_; 0 .. 20) {
    assert(rig.waitMs() == 0);
    assert(rig.frame(true, &again));
    rig.nowNs += 16_600_000L;
  }

  uint quick = 0;
  while (rig.waitMs() == 0) {
    assert(rig.frame(true, &again));
    rig.nowNs += 100_000L;
    quick++;
    assert(quick < 10);
  }
  foreach (_; 0 .. 5) {
    const int wait = rig.waitMs();
    assert(wait >= 16 && wait <= 17);
    rig.nowNs += wait * 1_000_000L;
    assert(rig.frame(true, &again));
  }

  // The next run trusts the swap again.
  rig.nowNs += 20_000_000L;
  assert(rig.frame(true, null));
  rig.nowNs += 20_000_000L;
  again(a);
  assert(rig.frame(true, &again));
  assert(rig.waitMs() == 0);
}

// maxFps keeps its average rate beside an unlimited animation and alone.
unittest {
  ClockRig rig;
  auto slow = new Object();
  auto fast = new Object();
  void again(Object o) {
    rig.clock.request(o, o is slow ? 25 : displayFps, rig.nowNs);
  }

  size_t count(Object o) {
    size_t n = 0;
    foreach (c; rig.called) {
      n += c is o ? 1 : 0;
    }
    return n;
  }

  again(slow);
  again(fast);
  foreach (_; 0 .. 120) { // 2 s at 60 Hz
    assert(rig.frame(true, &again));
    rig.nowNs += 16_666_667L;
  }
  assert(count(fast) == 120);
  assert(count(slow) >= 49 && count(slow) <= 51);

  rig.clock.cancel(fast);
  rig.called = null;
  foreach (_; 0 .. 25) {
    rig.nowNs += rig.waitMs() * 1_000_000L;
    assert(rig.frame(true, &again));
  }
  assert(count(slow) == 25);
  assert(rig.waitMs() >= 39 && rig.waitMs() <= 40);

  // The highest requested rate wins.
  rig.clock.request(slow, 10, rig.nowNs);
  assert(rig.clock.fEntries[0].maxFps == 25);
  rig.clock.request(slow, displayFps, rig.nowNs);
  assert(rig.clock.fEntries[0].maxFps == displayFps);
}
