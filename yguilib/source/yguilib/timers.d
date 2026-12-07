module yguilib.timers;
import std.math : isFinite;
import std.math.remainder : fmod;
import yguilib.controller : Controller;
import yguilib.widget.system : WidgetSystem;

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

/// Main-thread timer registration service replacing per-event timeoutMs.
interface TimerControl {
  /**
   * Starts a timer owned by `target` (must not be null), firing on the main
   * thread during Phase 2b of the event loop (after Phase 1 input drain and
   * Phase 2a model-sync `update()`, and before Phase 3 `updateView()` and
   * rendering).
   *
   * When due in Phase 2b, `UiSystem` calls `target.onTimer(id, dt)`. If it
   * returns `true`, `target.updateView()` is scheduled for Phase 3.
   * Automatically cancelled when `target` is popped from `ControllerList`.
   *
   * Note: Timers are not deduplicated per `target`. Calling this multiple
   * times for the same owner registers independent timers; if multiple are
   * due in the same event-loop step, `onTimer` is called independently for
   * each due timer `(id, dt)`. Calling `startControllerTimer()` /
   * `stopTimer()` from inside `onTimer()` is safe.
   */
  TimerId startControllerTimer(
    Controller target,
    uint intervalMs,
    TimerMode mode
  );

  /**
   * Starts a timer owned by `target` (must not be null), firing on the main
   * thread during Phase 2b of the event loop.
   *
   * When due in Phase 2b, `UiSystem` calls `target.onTimer(ctx, id, dt)`
   * regardless of `SystemPhase` flags, before Phase 3 layout and rendering.
   * Automatically cancelled when `target` is unregistered via
   * `unregisterWidgetSystem()`.
   */
  TimerId startSystemTimer(
    WidgetSystem target,
    uint intervalMs,
    TimerMode mode
  );

  /// Cancels an active timer. Passing `invalidTimerId` (0) or an already
  /// stopped/expired ID is a safe no-op.
  void stopTimer(TimerId id);

  /// Returns `true` if `id` refers to a currently active timer.
  bool isTimerActive(TimerId id) const;
}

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

  void paused(bool isPaused) nothrow @safe {
    fPaused = isPaused;
  }

  bool paused() const nothrow @safe {
    return fPaused;
  }

  float duration() const nothrow @safe {
    return fDuration;
  }

  void duration(float newDuration) nothrow @safe {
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
  float progress() const nothrow @safe {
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
    return minVal + (maxVal - minVal) * progress();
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
  timer.paused(true);
  assert(isClose(timer.progress(), 0.0f));
  timer.update(0.5f);
  assert(isClose(timer.progress(), 0.0f));
  timer.paused(false);
  timer.update(0.5f);
  assert(isClose(timer.progress(), 0.5f));
  timer.update(0.5f);
  assert(isClose(timer.progress(), 1f));
  // loopInclusive wraps on the next update after reaching 1.0.
  timer.update(0.25f);
  assert(isClose(timer.progress(), 0.25f));
  timer.update(0.9f);
  assert(isClose(timer.progress(), 1f));
  timer.update(0.2f);
  assert(isClose(timer.progress(), 0.2f));

  // loop stays in [0, 1) and preserves sub-frame overshoot.
  timer.start(1.0f, AnimationWrapMode.loop);
  timer.paused(false);
  timer.update(0.5f);
  assert(isClose(timer.progress(), 0.5f));
  timer.update(0.75f);
  assert(isClose(timer.progress(), 0.25f));

  // once clamps to 1.0 and pauses.
  timer.start(1.0f, AnimationWrapMode.once);
  timer.paused(false);
  timer.update(0.6f);
  assert(isClose(timer.progress(), 0.6f));
  timer.update(0.8f);
  assert(isClose(timer.progress(), 1.0f));
  timer.update(0.5f);
  assert(isClose(timer.progress(), 1.0f));

  // pingPong bounces 0 -> 1 -> 0.
  timer.start(1.0f, AnimationWrapMode.pingPong);
  timer.paused(false);
  timer.update(0.5f);
  assert(isClose(timer.progress(), 0.5f));
  timer.update(0.5f);
  assert(isClose(timer.progress(), 1.0f));
  timer.update(0.5f);
  assert(isClose(timer.progress(), 0.5f));
  timer.update(0.5f);
  assert(isClose(timer.progress(), 0.0f));
}

unittest {
  import std.math.operations : isClose;

  // AnimationTimer stepTowards, isAtTarget, map, paused, duration, stop, NaN.
  AnimationTimer t;
  t.start(1.0f, AnimationWrapMode.once);
  assert(t.paused());
  assert(t.isAtTarget(false));
  assert(!t.isAtTarget(true));

  t.stepTowards(0.4f, true);
  assert(!t.paused());
  assert(isClose(t.progress(), 0.4f));
  assert(isClose(t.map(0.2f, 1.0f), 0.52f));

  // NaN step is ignored cleanly.
  t.stepTowards(float.nan, true);
  t.update(float.nan);
  assert(isClose(t.progress(), 0.4f));

  // Reverse mid-way back toward 0.
  t.stepTowards(0.2f, false);
  assert(!t.paused());
  assert(isClose(t.progress(), 0.2f));
  t.stepTowards(0.5f, false);
  assert(t.paused());
  assert(t.isAtTarget(false));
  assert(isClose(t.progress(), 0.0f));

  // Forward to completion.
  t.duration(0.5f);
  assert(isClose(t.duration(), 0.5f));
  t.stepTowards(0.5f, true);
  assert(t.paused());
  assert(t.isAtTarget(true));
  assert(isClose(t.progress(), 1.0f));

  // stop() resets progress and pauses.
  t.stop();
  assert(t.paused());
  assert(isClose(t.progress(), 0.0f));

  // duration(<= 0) and NaN reset progress to 0.
  t.start(1.0f, AnimationWrapMode.once);
  t.paused(false);
  t.update(0.5f);
  t.duration(0.0f);
  assert(isClose(t.progress(), 0.0f));
  t.duration(float.nan);
  assert(isClose(t.progress(), 0.0f));
  assert(t.isAtTarget(true));

  // pingPong duration() preserves return half up to 2 * duration.
  t.start(1.0f, AnimationWrapMode.pingPong);
  t.paused(false);
  t.update(1.5f); // return half: progress = 0.5
  assert(isClose(t.progress(), 0.5f));
  t.duration(1.0f);
  assert(isClose(t.progress(), 0.5f));
  t.duration(0.6f); // clamps elapsed from 1.5 to 1.2 -> progress = 0.0
  assert(isClose(t.progress(), 0.0f));
}
