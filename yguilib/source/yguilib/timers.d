module yguilib.timers;
import std.math : isFinite;
import std.math.remainder : fmod;

/// Controls whether a registered UiSystem timer fires once or repeats.
enum TimerMode {
  oneShot,
  repeat,
}

/// Standard timer intervals in milliseconds.
enum TimerIntervalMs : uint {
  fps60 = 16,
}

/// Opaque identifier for a registered timer (0 = invalid / inactive).
alias TimerId = uint;
enum TimerId invalidTimerId = 0;

/// Time of one animation frame, the same for everything animated in it.
struct FrameTime {
  /// Monotonic time of the frame in nanoseconds.
  long nowNs = 0;
  /// Seconds since the previous frame of this animation, limited after a
  /// stall; one frame interval for the first.
  float dtSec = 0;
}

/// Value of `maxFps` in frame requests: every frame the display shows.
enum uint displayFps = 0;

/// Controls how AnimationTimer behaves when elapsed reaches duration.
enum AnimationWrapMode {
  once,          /// Clamps at 1.0 and pauses.
  loop,          /// Wraps continuously in [0, 1).
  loopInclusive, /// Reaches 1.0 for one update, then resets to 0.
  pingPong,      /// Bounces between 0.0 and 1.0.
}

/// Time counter primarily for animations. Duration in float means seconds.
struct AnimationTimer {
  /// Append seconds passed.
  void update(float step) {
    if (
      fPaused ||
      !(fDuration > 0) ||
      !isFinite(fDuration) ||
      !(step > 0) ||
      !isFinite(step)
    ) {
      return;
    }
    final switch (mode) {
      case AnimationWrapMode.once:
        elapsed += step;
        if (elapsed >= fDuration) {
          elapsed = fDuration;
          fPaused = true;
        }
        break;
      case AnimationWrapMode.loop:
        elapsed = fmod(elapsed + step, fDuration);
        break;
      case AnimationWrapMode.loopInclusive:
        // Reset on the update after reaching duration so 1.0 is observable.
        if (elapsed >= fDuration)
          elapsed = 0;
        elapsed += step;
        if (elapsed > fDuration)
          elapsed = fDuration;
        break;
      case AnimationWrapMode.pingPong:
        elapsed = fmod(elapsed + step, 2.0f * fDuration);
        break;
    }
  }

  /// Resets elapsed time and pauses.
  void stop() {
    fPaused = true;
    elapsed = 0;
  }

  /// Configures duration and wrap mode, resetting elapsed to 0
  /// (remains paused).
  void start(float newDuration, AnimationWrapMode newMode) {
    fDuration = newDuration;
    mode = newMode;
    elapsed = 0;
  }

  void setPaused(bool isPaused) nothrow @safe {
    fPaused = isPaused;
  }

  bool getPaused() const nothrow @safe {
    return fPaused;
  }

  float getDuration() const nothrow @safe {
    return fDuration;
  }

  void setDuration(float newDuration) nothrow @safe {
    fDuration = newDuration;
    if (!(fDuration > 0) || !isFinite(fDuration)) {
      elapsed = 0;
    } else {
      const float maxElapsed = mode == AnimationWrapMode.pingPong
        ? 2.0f * fDuration
        : fDuration;
      if (elapsed > maxElapsed) {
        elapsed = maxElapsed;
      }
    }
  }

  /// Advances toward duration (forward=true) or 0 (forward=false).
  void stepTowards(float step, bool forward) nothrow @safe {
    if (
      !(fDuration > 0) ||
      !isFinite(fDuration) ||
      !(step > 0) ||
      !isFinite(step)
    ) {
      return;
    }
    const float target = forward ? fDuration : 0.0f;
    if (elapsed < target) {
      elapsed += step;
      if (elapsed >= target) {
        elapsed = target;
        fPaused = true;
      } else {
        fPaused = false;
      }
    } else if (elapsed > target) {
      elapsed -= step;
      if (elapsed <= target) {
        elapsed = target;
        fPaused = true;
      } else {
        fPaused = false;
      }
    } else {
      fPaused = true;
    }
  }

  bool isAtTarget(bool forward) const nothrow @safe {
    if (!(fDuration > 0) || !isFinite(fDuration)) {
      return true;
    }
    return forward ? (elapsed >= fDuration) : (elapsed <= 0.0f);
  }

  /// returns [0..1]
  float getProgress() const nothrow @safe {
    import std.algorithm.comparison : clamp;
    if (!(fDuration > 0) || !isFinite(fDuration)) {
      return 0;
    }
    if (mode == AnimationWrapMode.pingPong) {
      float t = elapsed / fDuration;
      return clamp(t <= 1.0f ? t : 2.0f - t, 0, 1f);
    }
    return clamp(elapsed / fDuration, 0, 1f);
  }

  /// Linearly maps progress [0..1] into [minVal..maxVal].
  float map(float minVal, float maxVal) const nothrow @safe {
    return minVal + (maxVal - minVal) * getProgress();
  }

private:
  float elapsed = 0;
  float fDuration = 1;
  AnimationWrapMode mode = AnimationWrapMode.loop;
  bool fPaused = true;

}

unittest {
  import std.math.operations : isClose;
  // Starts paused with zero progress; updates while paused are ignored.
  AnimationTimer timer;
  timer.start(1.0f, AnimationWrapMode.loopInclusive);
  timer.setPaused(true);
  assert(isClose(timer.getProgress(), 0.0f));
  timer.update(0.5f);
  assert(isClose(timer.getProgress(), 0.0f));
  timer.setPaused(false);
  timer.update(0.5f);
  assert(isClose(timer.getProgress(), 0.5f));
  timer.update(0.5f);
  assert(isClose(timer.getProgress(), 1f));
  // loopInclusive wraps on the next update after reaching 1.0.
  timer.update(0.25f);
  assert(isClose(timer.getProgress(), 0.25f));
  timer.update(0.9f);
  assert(isClose(timer.getProgress(), 1f));
  timer.update(0.2f);
  assert(isClose(timer.getProgress(), 0.2f));

  // loop stays in [0, 1) and preserves sub-frame overshoot.
  timer.start(1.0f, AnimationWrapMode.loop);
  timer.setPaused(false);
  timer.update(0.5f);
  assert(isClose(timer.getProgress(), 0.5f));
  timer.update(0.75f);
  assert(isClose(timer.getProgress(), 0.25f));

  // once clamps to 1.0 and pauses.
  timer.start(1.0f, AnimationWrapMode.once);
  timer.setPaused(false);
  timer.update(0.6f);
  assert(isClose(timer.getProgress(), 0.6f));
  timer.update(0.8f);
  assert(isClose(timer.getProgress(), 1.0f));
  timer.update(0.5f);
  assert(isClose(timer.getProgress(), 1.0f));

  // pingPong bounces 0 -> 1 -> 0.
  timer.start(1.0f, AnimationWrapMode.pingPong);
  timer.setPaused(false);
  timer.update(0.5f);
  assert(isClose(timer.getProgress(), 0.5f));
  timer.update(0.5f);
  assert(isClose(timer.getProgress(), 1.0f));
  timer.update(0.5f);
  assert(isClose(timer.getProgress(), 0.5f));
  timer.update(0.5f);
  assert(isClose(timer.getProgress(), 0.0f));
}

unittest {
  import std.math.operations : isClose;

  // AnimationTimer stepTowards, isAtTarget, map, paused, duration, stop, NaN.
  AnimationTimer t;
  t.start(1.0f, AnimationWrapMode.once);
  assert(t.getPaused());
  assert(t.isAtTarget(false));
  assert(!t.isAtTarget(true));

  t.stepTowards(0.4f, true);
  assert(!t.getPaused());
  assert(isClose(t.getProgress(), 0.4f));
  assert(isClose(t.map(0.2f, 1.0f), 0.52f));

  // NaN step is ignored cleanly.
  t.stepTowards(float.nan, true);
  t.update(float.nan);
  assert(isClose(t.getProgress(), 0.4f));

  // Reverse mid-way back toward 0.
  t.stepTowards(0.2f, false);
  assert(!t.getPaused());
  assert(isClose(t.getProgress(), 0.2f));
  t.stepTowards(0.5f, false);
  assert(t.getPaused());
  assert(t.isAtTarget(false));
  assert(isClose(t.getProgress(), 0.0f));

  // Forward to completion.
  t.setDuration(0.5f);
  assert(isClose(t.getDuration(), 0.5f));
  t.stepTowards(0.5f, true);
  assert(t.getPaused());
  assert(t.isAtTarget(true));
  assert(isClose(t.getProgress(), 1.0f));

  // stop() resets progress and pauses.
  t.stop();
  assert(t.getPaused());
  assert(isClose(t.getProgress(), 0.0f));

  // duration(<= 0) and NaN reset progress to 0.
  t.start(1.0f, AnimationWrapMode.once);
  t.setPaused(false);
  t.update(0.5f);
  t.setDuration(0.0f);
  assert(isClose(t.getProgress(), 0.0f));
  t.setDuration(float.nan);
  assert(isClose(t.getProgress(), 0.0f));
  assert(t.isAtTarget(true));

  // pingPong getDuration() preserves return half up to 2 * duration.
  t.start(1.0f, AnimationWrapMode.pingPong);
  t.setPaused(false);
  t.update(1.5f); // return half: progress = 0.5
  assert(isClose(t.getProgress(), 0.5f));
  t.setDuration(1.0f);
  assert(isClose(t.getProgress(), 0.5f));
  t.setDuration(0.6f); // clamps elapsed from 1.5 to 1.2 -> progress = 0.0
  assert(isClose(t.getProgress(), 0.0f));
}
