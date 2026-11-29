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
}

/**
 * Default clock driven by a monotonic time source (`MonoTime`). Starts
 * paused at 0. Media time is `base + (source - anchor) * rate` while
 * running and `base` while paused.
 */
final class SystemClock : MediaClock {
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
  float rate() const {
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
  // The default MonoTime source does not advance while paused.
  auto c = new SystemClock();
  assert(c.paused());
  assert(c.nowUs() == 0);
}
