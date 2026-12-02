/**
 * Media time for video presentation.
 */
module yguilib.video.clock;
import core.time : MonoTime;

/**
 * Read-only view of the media time. yguilib only reads it, on the main
 * thread; the client owns control (pause, resume, seek). A client with
 * audio (for example yvidtrim) implements it from the audio device
 * position so audio is the master clock. Implementations may read
 * atomics written by an audio thread.
 */
interface MediaClock {
  /// Current media time in microseconds.
  long nowUs();
  /// True while media time is frozen.
  bool paused();
  /// Playback rate (1 is real time).
  float rate();
}

/// Media clock the client controls (main thread). SystemClock
/// implements it; a client with audio implements it from the
/// audio device.
interface PlaybackClock : MediaClock {
  /// Freezes media time at its current value. No-op when paused.
  void pause();
  /// Lets media time advance again. No-op when running.
  void resume();
  /// Jumps to `us`; keeps the paused or running state.
  void seekTo(long us);
}

/// Pts in microseconds of frame `frameIndex` at `fps` (> 0).
long ptsFromFrame(long frameIndex, int fps) pure nothrow @nogc @safe {
  return frameIndex * 1_000_000 / fps;
}

/// Index of the frame nearest to `ptsUs` at `fps` (> 0).
long frameFromPts(long ptsUs, int fps) pure nothrow @nogc @safe {
  return (ptsUs * fps + 500_000) / 1_000_000;
}

/**
 * Default clock driven by a monotonic time source (`MonoTime`). Starts
 * paused at 0. Media time is `base + (source - anchor) * rate` while
 * running and `base` while paused.
 */
final class SystemClock : PlaybackClock {
  /// Creates a paused clock at 0 using `MonoTime`.
  this() {
    source = &monoNowUs;
    anchor = source();
  }

  invariant {
    assert(source !is null);
  }

  /// Current media time in microseconds.
  long nowUs() {
    if (fPaused) {
      return base;
    }
    return base + cast(long)(cast(double)(source() - anchor) * fRate);
  }

  /// True while media time is frozen.
  bool paused() {
    return fPaused;
  }

  /// Freezes media time at its current value. No-op when paused.
  void pause() {
    if (!fPaused) {
      base = nowUs();
      fPaused = true;
    }
  }

  /// Lets media time advance again. No-op when running.
  void resume() {
    if (fPaused) {
      anchor = source();
      fPaused = false;
    }
  }

  /// Jumps to `us`; keeps the paused or running state.
  void seekTo(long us) {
    base = us;
    anchor = source();
  }

  /// Playback rate (1 is real time).
  float rate() {
    return fRate;
  }

  /// Sets the playback rate `r` (> 0), rebasing so time stays continuous.
  void rate(float r) {
    assert(r > 0);
    rebase();
    fRate = r;
  }

  /**
   * Replaces the time source (microseconds, monotonic), for tests or
   * custom timing. Media time stays continuous across the switch.
   */
  void nowUsSource(long delegate() src) {
    assert(src !is null);
    if (!fPaused) {
      base = nowUs();
    }
    source = src;
    anchor = source();
  }

private:
  long delegate() source;
  long base;
  long anchor;
  float fRate = 1;
  bool fPaused = true;

  void rebase() {
    if (!fPaused) {
      base = nowUs();
      anchor = source();
    }
  }

  long monoNowUs() const {
    return (MonoTime.currTime - MonoTime.zero).total!"usecs";
  }
}

unittest {
  long fake = 1_000;
  auto c = new SystemClock();
  c.nowUsSource(() => fake);
  // Starts paused at 0.
  assert(c.paused());
  assert(c.nowUs() == 0);
  fake += 500;
  assert(c.nowUs() == 0);
  // Resume advances.
  c.resume();
  assert(!c.paused());
  fake += 300;
  assert(c.nowUs() == 300);
  // Pause freezes.
  c.pause();
  fake += 1_000;
  assert(c.nowUs() == 300);
  // seekTo while paused keeps the clock paused.
  c.seekTo(5_000);
  assert(c.paused());
  fake += 100;
  assert(c.nowUs() == 5_000);
  // seekTo while running continues from the new position.
  c.resume();
  fake += 200;
  assert(c.nowUs() == 5_200);
  c.seekTo(100);
  assert(!c.paused());
  assert(c.nowUs() == 100);
  fake += 50;
  assert(c.nowUs() == 150);
  // rate(2) doubles the speed without a jump.
  c.rate(2);
  assert(c.rate() == 2);
  assert(c.nowUs() == 150);
  fake += 100;
  assert(c.nowUs() == 350);
}

unittest {
  // Frame/pts conversions round to the nearest frame.
  assert(ptsFromFrame(0, 25) == 0);
  assert(ptsFromFrame(13, 25) == 520_000);
  assert(ptsFromFrame(1, 30) == 33_333);
  assert(frameFromPts(0, 25) == 0);
  assert(frameFromPts(500_000, 25) == 13);
  assert(frameFromPts(519_999, 25) == 13);
  assert(frameFromPts(33_333, 30) == 1);
  foreach (i; 0 .. 100) {
    assert(frameFromPts(ptsFromFrame(i, 30), 30) == i);
  }
  // SystemClock is usable through PlaybackClock.
  PlaybackClock pc = new SystemClock();
  pc.seekTo(1_000);
  assert(pc.paused());
  assert(pc.nowUs() == 1_000);
}

unittest {
  // The default MonoTime source does not advance while paused.
  auto c = new SystemClock();
  assert(c.paused());
  assert(c.nowUs() == 0);

  // MediaClock exposes rate() through the interface.
  MediaClock mc = c;
  assert(mc.rate() == 1.0f);
  c.rate(0.5f);
  assert(mc.rate() == 0.5f);
  c.rate(4.0f);
  assert(mc.rate() == 4.0f);
}
