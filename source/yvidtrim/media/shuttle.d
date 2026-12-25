/**
 * NLE J-K-L shuttle, frame/second stepping, marks, loop, and exit-dump state.
 */
module yvidtrim.media.shuttle;

import yvidtrim.media.player : TransportHost;
import yvidtrim.media.probe : KeyframeIndex;

/// Supported J-K-L shuttle speed multipliers.
immutable double[] shuttleSpeeds = [
  -32.0, -16.0, -8.0, -4.0, -2.0, -1.0, -0.5,
  0.0,
  0.5, 1.0, 2.0, 4.0, 8.0, 16.0, 32.0,
];

/// Interval in milliseconds for shuttle stepping timers.
enum uint shuttleTickIntervalMs = 60;

/// Hold threshold in milliseconds before K+J / K+L becomes 0.5x shuttle.
enum uint kDwellDelayMs = 250;

/// Clip duration threshold (us) enabling keyframe-only scrub preview.
enum long longClipThresholdUs = 30_000_000;

/// Fluent configuration parameters for `ShuttleController`.
struct ShuttleParams {
  /// Playback host driven by the controller (non-null).
  TransportHost host;
  /// Video keyframe timestamp index (may be empty for audio-only).
  KeyframeIndex keyframes;
  /// Total media duration in microseconds (>= 0).
  long durationUs;
  /// Single video frame duration in microseconds (> 0).
  long frameDurationUs = 40_000;
  /// Maximum valid timeline position in microseconds (>= 0).
  long lastPositionUs;
  /// True when the media has a video stream.
  bool hasVideo = true;

  /// Sets the transport host (non-null).
  ref ShuttleParams withHost(TransportHost v) return {
    host = v;
    return this;
  }

  /// Sets the keyframe index.
  ref ShuttleParams withKeyframes(KeyframeIndex v) return {
    keyframes = v;
    return this;
  }

  /// Sets the media duration in microseconds.
  ref ShuttleParams withDurationUs(long v) return {
    durationUs = v;
    return this;
  }

  /// Sets the frame duration in microseconds.
  ref ShuttleParams withFrameDurationUs(long v) return {
    frameDurationUs = v;
    return this;
  }

  /// Sets the last valid position in microseconds.
  ref ShuttleParams withLastPositionUs(long v) return {
    lastPositionUs = v;
    return this;
  }

  /// Sets whether the media has a video stream.
  ref ShuttleParams withHasVideo(bool v) return {
    hasVideo = v;
    return this;
  }
}

/// Observable shuttle, mark, loop, and timer-demand state.
struct ShuttleState {
  double speed = 0.0;
  bool playing;
  long positionUs;
  long markInUs;
  long markOutUs;
  long initialMarkOutUs;
  bool loopEnabled;
  bool muted;
  bool dragging;
  bool seekPending;
  uint presentedSeq;
  bool endOfStream;
  bool kHeld;
  bool marksDifferFromInitial;
  bool exportedCurrentMarks;
  bool needsShuttleTimer;
  bool needsDwellTimer;
  bool needsAudioUiTimer;
}

/// Pure main-thread NLE J-K-L shuttle, mark, loop, and scrub state machine.
final class ShuttleController {
public:
  @disable this();

  /// Constructs a paused `ShuttleController` at position 0 from `params`.
  this(ref ShuttleParams params) {
    assert(params.host !is null, "host must not be null");
    assert(params.frameDurationUs > 0, "frameDurationUs must be positive");
    assert(params.durationUs >= 0, "durationUs must be non-negative");
    assert(params.lastPositionUs >= 0, "lastPositionUs must be non-negative");
    fHost = params.host;
    fKeyframes = params.keyframes;
    fDurationUs = params.durationUs;
    fFrameDurationUs = params.frameDurationUs;
    fLastPositionUs = params.lastPositionUs;
    fHasVideo = params.hasVideo;
    fState.markOutUs = fLastPositionUs;
    fState.initialMarkOutUs = fLastPositionUs;
  }

  invariant {
    assert(fHost !is null);
    assert(fFrameDurationUs > 0);
    assert(fState.markInUs >= 0);
    assert(fState.markInUs <= fState.markOutUs);
    assert(fState.markOutUs <= fLastPositionUs);
  }

  /// Current immutable snapshot of the shuttle state.
  ref const(ShuttleState) getState() const return {
    return fState;
  }

  /// Media duration in microseconds.
  long getDurationUs() const {
    return fDurationUs;
  }

  /// Video frame duration in microseconds.
  long getFrameDurationUs() const {
    return fFrameDurationUs;
  }

  /// Maximum valid timeline position in microseconds.
  long getLastPositionUs() const {
    return fLastPositionUs;
  }

  /// True when the active media has a video stream.
  bool hasVideo() const {
    return fHasVideo;
  }

  /**
   * Toggles between `0` and `+1x` (`Space`). When starting playback in loop
   * mode outside `[markInUs, markOutUs)`, jumps to `markInUs`; otherwise at
   * `lastPositionUs` restarts from `0`.
   */
  void togglePlayPause() {
    if (fState.speed != 0.0) {
      applySpeed(0.0);
      return;
    }
    if (fState.loopEnabled) {
      if (fState.positionUs < fState.markInUs
          || fState.positionUs >= fState.markOutUs) {
        seekPrecise(fState.markInUs);
      }
    } else if (fState.positionUs >= fLastPositionUs) {
      seekPrecise(0);
    }
    applySpeed(1.0);
  }

  /// Pauses active playback or shuttle cleanly at the current position.
  void pause() {
    clearDwellState();
    fState.kHeld = false;
    if (fState.speed != 0.0) {
      applySpeed(0.0);
    }
  }

  /// Advances forward shuttle (`L` without `K`): `<= 0 -> +1`, else x2 to +32.
  void pressL() {
    const double next = fState.speed <= 0.0
      ? 1.0
      : (fState.speed < 32.0 ? fState.speed * 2.0 : 32.0);
    applySpeed(next);
  }

  /// Advances reverse shuttle (`J` without `K`): `>= 0 -> -1`, else x2 to -32.
  void pressJ() {
    const double next = fState.speed >= 0.0
      ? -1.0
      : (fState.speed > -32.0 ? fState.speed * 2.0 : -32.0);
    applySpeed(next);
  }

  /// Parks immediately at `0` and records `K` held state.
  void pressK() {
    fState.kHeld = true;
    clearDwellState();
    applySpeed(0.0);
  }

  /// Releases `K` and cancels any active K+J / K+L hold or dwell timer.
  void releaseK() {
    fState.kHeld = false;
    const bool wasTriggered = fDwellTriggered;
    clearDwellState();
    if (wasTriggered) {
      applySpeed(0.0);
    }
  }

  /**
   * Starts a K+J (`dir == -1`) or K+L (`dir == +1`) neighbor press. Tap before
   * 250 ms steps 1 frame; hold past `onDwellTimer()` shuttles at +-0.5x.
   */
  void pressKNeighbor(int dir) {
    assert(dir == -1 || dir == 1, "dir must be -1 or +1");
    if (!fState.kHeld) {
      return;
    }
    if (fNeighborHeld && fNeighborDir == dir) {
      return;
    }
    fNeighborDir = dir;
    fNeighborHeld = true;
    fDwellTriggered = false;
    fState.needsDwellTimer = true;
  }

  /// Releases a K+J / K+L neighbor press, stepping 1 frame if tapped.
  void releaseKNeighbor(int dir) {
    assert(dir == -1 || dir == 1, "dir must be -1 or +1");
    if (!fNeighborHeld || fNeighborDir != dir) {
      return;
    }
    const bool wasTriggered = fDwellTriggered;
    clearDwellState();
    if (wasTriggered) {
      applySpeed(0.0);
    } else {
      stepFrames(dir);
    }
  }

  /// Fires after 250 ms dwell while K+J or K+L is held, starting +-0.5x.
  void onDwellTimer() {
    if (!fNeighborHeld || fDwellTriggered) {
      return;
    }
    fDwellTriggered = true;
    fState.needsDwellTimer = false;
    applySpeed(fNeighborDir * 0.5);
  }

  /// Starts shuttling at 0.5x in direction dir, or stops when it already runs.
  void toggleHalfSpeed(int dir) {
    assert(dir == -1 || dir == 1, "dir must be -1 or +1");
    clearDwellState();
    applySpeed(fState.speed == dir * 0.5 ? 0.0 : dir * 0.5);
  }

  /// Pauses and steps `n` video frames (clamped to `[0, lastPositionUs]`).
  void stepFrames(long n) {
    pauseWithoutParkSeek();
    seekPrecise(fState.positionUs + n * fFrameDurationUs);
  }

  /// Seeks by `s` seconds, parking if currently in shuttle mode.
  void stepSeconds(long s) {
    if (fState.speed >= 8.0 || fState.speed < 0.0) {
      pauseWithoutParkSeek();
    }
    seekPrecise(fState.positionUs + s * 1_000_000L);
  }

  /// Jumps to timeline start (`0`), parking if currently in shuttle mode.
  void jumpToStart() {
    if (fState.speed >= 8.0 || fState.speed < 0.0) {
      pauseWithoutParkSeek();
    }
    seekPrecise(0);
  }

  /// Pauses and jumps to `lastPositionUs`.
  void jumpToEnd() {
    pauseWithoutParkSeek();
    seekPrecise(fLastPositionUs);
  }

  /// Jumps to `markInUs`, parking if currently in shuttle mode.
  void jumpToMarkIn() {
    if (fState.speed >= 8.0 || fState.speed < 0.0) {
      pauseWithoutParkSeek();
    }
    seekPrecise(fState.markInUs);
  }

  /// Jumps to `markOutUs`, parking if currently in shuttle mode.
  void jumpToMarkOut() {
    if (fState.speed >= 8.0 || fState.speed < 0.0) {
      pauseWithoutParkSeek();
    }
    seekPrecise(fState.markOutUs);
  }

  /// Sets Mark-In to current position, auto-swapping if past Mark-Out.
  void markInAtCurrent() {
    const long pos = clampPos(fState.positionUs);
    if (pos > fState.markOutUs) {
      fState.markInUs = fState.markOutUs;
      fState.markOutUs = pos;
    } else {
      fState.markInUs = pos;
    }
    updateMarkTracking();
  }

  /// Sets Mark-Out to current position, auto-swapping if before Mark-In.
  void markOutAtCurrent() {
    const long pos = clampPos(fState.positionUs);
    if (pos < fState.markInUs) {
      fState.markOutUs = fState.markInUs;
      fState.markInUs = pos;
    } else {
      fState.markOutUs = pos;
    }
    updateMarkTracking();
  }

  /// Sets the marks back to the first and last frame of the media.
  void resetMarks() {
    fState.markInUs = 0;
    fState.markOutUs = fLastPositionUs;
    updateMarkTracking();
  }

  /// Toggles loop playback between `markInUs` and `markOutUs`.
  void toggleLoop() {
    fState.loopEnabled = !fState.loopEnabled;
  }

  /// Toggles audio mute state and forwards it to the transport host.
  void toggleMute() {
    setMuted(!fState.muted);
  }

  /// Sets audio mute state to `enabled` and forwards it to the transport host.
  void setMuted(bool enabled) {
    fState.muted = enabled;
    fHost.setMuted(fState.muted);
  }

  /// Records that the current marks have been exported.
  void markExported() {
    fState.exportedCurrentMarks = true;
  }

  /// True when marks differ from initial defaults and have not been exported.
  bool shouldDumpOnExit() const {
    return fState.marksDifferFromInitial && !fState.exportedCurrentMarks;
  }

  /// Advances timer-driven shuttle modes (`>= +8x` or `<= -0.5x`).
  void onShuttleTick(double dtSec) {
    if (!fState.playing || !fState.needsShuttleTimer || fState.dragging
        || dtSec <= 0.0) {
      return;
    }
    const long deltaUs = cast(long)(dtSec * fState.speed * 1_000_000.0);
    if (deltaUs == 0) {
      return;
    }
    const long rawTarget = fState.positionUs + deltaUs;
    if (deltaUs < 0) {
      if (fState.loopEnabled) {
        fState.positionUs = rawTarget <= fState.markInUs
          ? fState.markOutUs
          : clampPos(rawTarget);
      } else if (rawTarget <= 0) {
        parkAtZero();
        return;
      } else {
        fState.positionUs = clampPos(rawTarget);
      }
    } else {
      if (fState.loopEnabled) {
        fState.positionUs = rawTarget >= fState.markOutUs
          ? fState.markInUs
          : clampPos(rawTarget);
      } else if (rawTarget >= fLastPositionUs) {
        parkAtEnd();
        return;
      } else {
        fState.positionUs = clampPos(rawTarget);
      }
    }
    dispatchShuttleSeek();
  }

  /// Polls `host.getClockNowUs()` for audio-only playback & loop wrap.
  void onAudioUiTick() {
    if (!fState.playing || fState.dragging || fState.needsShuttleTimer) {
      return;
    }
    const long nowUs = clampPos(fHost.getClockNowUs());
    fState.positionUs = nowUs;
    if (fState.speed > 0.0 && fState.speed <= 4.0) {
      if (fState.loopEnabled && nowUs >= fState.markOutUs) {
        seekPrecise(fState.markInUs);
      } else if (!fState.loopEnabled && fState.endOfStream
          && nowUs >= fLastPositionUs) {
        parkAtEnd();
      }
    }
  }

  /// Handles a newly presented video frame PTS and generation.
  void onPresented(long ptsUs, uint generation) {
    if (generation < fMaxSeenGeneration) {
      return;
    }
    fMaxSeenGeneration = generation;
    if (generation >= fPendingSeekGen && fState.seekPending) {
      fState.seekPending = false;
      fState.presentedSeq++;
    }
    if (fState.dragging || !fState.playing) {
      return;
    }
    if (fState.needsShuttleTimer) {
      if (!fState.seekPending && fShuttleSeekDeferred) {
        dispatchShuttleSeek();
      }
      return;
    }
    fState.positionUs = clampPos(ptsUs);
    if (fState.speed > 0.0 && fState.speed <= 4.0) {
      if (fState.loopEnabled && ptsUs >= fState.markOutUs) {
        seekPrecise(fState.markInUs);
      } else if (!fState.loopEnabled && fState.endOfStream
          && ptsUs >= fLastPositionUs) {
        parkAtEnd();
      }
    }
  }

  /// Handles producer end-of-stream notification for `generation`.
  void onEnd(uint generation) {
    if (generation < fPendingSeekGen) {
      return;
    }
    fState.seekPending = false;
    if (!fState.playing) {
      fShuttleSeekDeferred = false;
      fState.endOfStream = true;
      return;
    }
    if (fState.needsShuttleTimer) {
      if (fShuttleSeekDeferred) {
        fShuttleSeekDeferred = false;
        dispatchShuttleSeek();
      }
      return;
    }
    fShuttleSeekDeferred = false;
    fState.endOfStream = true;
    if (fState.loopEnabled) {
      seekPrecise(fState.markInUs);
      return;
    }
    parkAtEnd();
  }

  /// Begins timeline scrubbing, pausing active playback until `endDrag()`.
  void beginDrag() {
    if (fState.dragging) {
      return;
    }
    fState.dragging = true;
    fResumeAfterDrag = fState.playing;
    fResumeSpeedAfterDrag = fState.speed;
    if (fState.playing) {
      pauseWithoutParkSeek();
    }
  }

  /**
   * Scrubs to `targetUs`, using keyframe-only preview when `durationUs` is at
   * least 30 seconds on video media.
   */
  void scrubTo(long targetUs) {
    const long clamped = clampPos(targetUs);
    const bool kfPreview = fHasVideo && fDurationUs >= longClipThresholdUs;
    fState.positionUs = clamped;
    fState.endOfStream = false;
    fLastSeekWasKeyframe = kfPreview;
    fHasLastKeyframeSeek = false;
    fShuttleSeekDeferred = false;
    const uint gen = fHost.seek(clamped, kfPreview);
    markSeekPending(gen);
  }

  /// Finishes scrubbing with a final precise seek and resumes if was playing.
  void endDrag() {
    if (!fState.dragging) {
      return;
    }
    fState.dragging = false;
    seekPrecise(fState.positionUs);
    const bool resume = fResumeAfterDrag;
    const double resumeSpeed =
      fResumeSpeedAfterDrag != 0.0 ? fResumeSpeedAfterDrag : 1.0;
    fResumeAfterDrag = false;
    fResumeSpeedAfterDrag = 0.0;
    if (resume) {
      const bool blockedAtEnd = !fState.loopEnabled
        && resumeSpeed > 0.0 && fState.positionUs >= fLastPositionUs;
      const bool blockedAtStart = !fState.loopEnabled
        && resumeSpeed < 0.0 && fState.positionUs <= 0;
      if (blockedAtEnd) {
        fState.endOfStream = true;
      } else if (!blockedAtStart) {
        applySpeed(resumeSpeed);
      }
    }
  }

private:
  TransportHost fHost;
  KeyframeIndex fKeyframes;
  const long fDurationUs;
  const long fFrameDurationUs;
  const long fLastPositionUs;
  const bool fHasVideo;
  ShuttleState fState;
  int fNeighborDir;
  bool fNeighborHeld;
  bool fDwellTriggered;
  bool fLastSeekWasKeyframe;
  bool fShuttleSeekDeferred;
  bool fHasLastKeyframeSeek;
  long fLastKeyframeSeekUs;
  bool fResumeAfterDrag;
  double fResumeSpeedAfterDrag = 0.0;
  uint fMaxSeenGeneration;
  uint fPendingSeekGen;

  static bool isKeyframeSpeed(double spd) pure nothrow @nogc @safe {
    return spd >= 8.0 || spd <= -2.0;
  }

  static bool isShuttleTimerSpeed(double spd) pure nothrow @nogc @safe {
    return spd >= 8.0 || spd <= -0.5;
  }

  long clampPos(long us) const {
    if (us < 0) {
      return 0;
    }
    return us > fLastPositionUs ? fLastPositionUs : us;
  }

  void clearDwellState() {
    fNeighborDir = 0;
    fNeighborHeld = false;
    fDwellTriggered = false;
    fState.needsDwellTimer = false;
  }

  void updateMarkTracking() {
    fState.exportedCurrentMarks = false;
    fState.marksDifferFromInitial =
      fState.markInUs != 0 || fState.markOutUs != fState.initialMarkOutUs;
  }

  void markSeekPending(uint gen) {
    if (fHasVideo) {
      fPendingSeekGen = gen;
      fState.seekPending = true;
    }
  }

  void seekPrecise(long targetUs) {
    const long clamped = clampPos(targetUs);
    fState.positionUs = clamped;
    fState.endOfStream = false;
    fLastSeekWasKeyframe = false;
    fHasLastKeyframeSeek = false;
    fShuttleSeekDeferred = false;
    const uint gen = fHost.seek(clamped, false);
    markSeekPending(gen);
  }

  void seekKeyframePreview(long targetUs) {
    const long clamped = clampPos(targetUs);
    fState.endOfStream = false;
    fLastSeekWasKeyframe = true;
    fHasLastKeyframeSeek = true;
    fLastKeyframeSeekUs = clamped;
    fShuttleSeekDeferred = false;
    const uint gen = fHost.seek(clamped, true);
    markSeekPending(gen);
  }

  void pauseWithoutParkSeek() {
    fState.speed = 0.0;
    fState.playing = false;
    fState.needsShuttleTimer = false;
    fState.needsAudioUiTimer = false;
    fShuttleSeekDeferred = false;
    fHasLastKeyframeSeek = false;
    fHost.pause();
  }

  void parkAtZero() {
    pauseWithoutParkSeek();
    seekPrecise(0);
  }

  void parkAtEnd() {
    const bool needSeek =
      fState.positionUs < fLastPositionUs || fLastSeekWasKeyframe;
    pauseWithoutParkSeek();
    if (needSeek) {
      seekPrecise(fLastPositionUs);
    } else {
      fState.positionUs = fLastPositionUs;
    }
    fState.endOfStream = true;
  }

  void applySpeed(double newSpeed) {
    const double oldSpeed = fState.speed;
    if (newSpeed == oldSpeed) {
      return;
    }
    if (!fState.loopEnabled && newSpeed > 0.0
        && fState.positionUs >= fLastPositionUs) {
      parkAtEnd();
      return;
    }
    const bool wasKf = isKeyframeSpeed(oldSpeed) || fLastSeekWasKeyframe;
    const bool needFinalPrecise = wasKf || fShuttleSeekDeferred;
    const bool wasEos = fState.endOfStream;
    fShuttleSeekDeferred = false;
    if (!isKeyframeSpeed(newSpeed)) {
      fHasLastKeyframeSeek = false;
    }
    fState.speed = newSpeed;
    fState.playing = newSpeed != 0.0;
    fState.needsShuttleTimer = isShuttleTimerSpeed(newSpeed);
    fState.needsAudioUiTimer =
      fState.playing && !fState.needsShuttleTimer && !fHasVideo;

    if (newSpeed == 0.0) {
      fHost.pause();
      if (needFinalPrecise) {
        seekPrecise(fState.positionUs);
      }
      return;
    }
    if (newSpeed > 0.0 && newSpeed <= 4.0) {
      if (needFinalPrecise || wasEos) {
        seekPrecise(fState.positionUs);
      }
      fHost.setAudioEnabled(newSpeed == 1.0);
      fHost.setPlaybackRate(cast(float)newSpeed);
      fHost.play();
      return;
    }
    fState.endOfStream = false;
    fHost.setAudioEnabled(false);
    fHost.pause();
  }

  void dispatchShuttleSeek() {
    if (!isKeyframeSpeed(fState.speed) || !fHasVideo
        || fKeyframes.length() == 0) {
      if (fState.seekPending) {
        fShuttleSeekDeferred = true;
        return;
      }
      seekPrecise(fState.positionUs);
      return;
    }
    const auto kf = fKeyframes.atOrBefore(fState.positionUs, 0);
    const long kfTarget = kf.isNull ? fKeyframes.timestampsUs()[0] : kf.get;
    if (fHasLastKeyframeSeek && kfTarget == fLastKeyframeSeekUs) {
      return;
    }
    if (fState.seekPending) {
      fShuttleSeekDeferred = true;
      return;
    }
    seekKeyframePreview(kfTarget);
  }
}

version (unittest) {
  struct RecordedSeek {
    long targetUs;
    bool keyframeOnly;
  }

  final class FakeTransportHost : TransportHost {
  public:
    RecordedSeek[] seeks;
    int playCalls;
    int pauseCalls;
    int muteCalls;
    int notifyCalls;
    float[] rates;
    bool[] audioStates;
    bool isPaused = true;
    bool isAudioEnabled = true;
    bool isMuted;
    float currentRate = 1.0f;
    long nowUs;
    uint lastGeneration;

    uint seek(long targetUs, bool keyframeOnly) {
      seeks ~= RecordedSeek(targetUs, keyframeOnly);
      nowUs = targetUs;
      lastGeneration++;
      return lastGeneration;
    }

    void play() {
      playCalls++;
      isPaused = false;
    }

    void pause() {
      pauseCalls++;
      isPaused = true;
    }

    void setPlaybackRate(float r) {
      currentRate = r;
      rates ~= r;
    }

    void setAudioEnabled(bool enabled) {
      isAudioEnabled = enabled;
      audioStates ~= enabled;
    }

    void setMuted(bool enabled) {
      muteCalls++;
      isMuted = enabled;
    }

    long getClockNowUs() {
      return nowUs;
    }

    void notifyClockChanged() {
      notifyCalls++;
    }
  }

  ShuttleController makeTestShuttle(
    FakeTransportHost host,
    KeyframeIndex kf,
    long durationUs,
    long frameDurationUs,
    bool hasVideo
  ) {
    ShuttleParams p;
    const long lastPos = hasVideo && durationUs > frameDurationUs
      ? durationUs - frameDurationUs
      : durationUs;
    p.withHost(host).withKeyframes(kf).withDurationUs(durationUs)
      .withFrameDurationUs(frameDurationUs).withLastPositionUs(lastPos)
      .withHasVideo(hasVideo);
    return new ShuttleController(p);
  }
}

unittest {
  // Speed ladder J/L/K transitions and execution modes.
  auto host = new FakeTransportHost();
  const auto kf = KeyframeIndex([0L, 2_000_000L, 4_000_000L, 6_000_000L]);
  auto sh = makeTestShuttle(host, kf, 10_000_000, 40_000, true);
  assert(sh.getDurationUs() == 10_000_000);
  assert(sh.getFrameDurationUs() == 40_000);
  assert(sh.getLastPositionUs() == 9_960_000);
  assert(sh.hasVideo());
  assert(shuttleSpeeds.length == 15);

  const auto s = &sh.getState();
  assert(s.speed == 0.0 && !s.playing);
  assert(!s.needsShuttleTimer && !s.needsDwellTimer && !s.needsAudioUiTimer);

  // L ladder: 0 -> +1 -> +2 -> +4 -> +8 -> +16 -> +32 -> +32.
  sh.pressL();
  assert(s.speed == 1.0 && s.playing && host.isAudioEnabled);
  assert(host.currentRate == 1.0f && !host.isPaused);
  assert(!s.needsShuttleTimer && !s.needsAudioUiTimer);

  sh.pressL();
  assert(s.speed == 2.0 && !host.isAudioEnabled && host.currentRate == 2.0f);
  assert(!s.needsShuttleTimer);

  sh.pressL();
  assert(s.speed == 4.0 && !host.isAudioEnabled && host.currentRate == 4.0f);
  assert(!s.needsShuttleTimer);

  sh.pressL();
  assert(s.speed == 8.0 && s.needsShuttleTimer && host.isPaused);

  sh.pressL();
  assert(s.speed == 16.0 && s.needsShuttleTimer);

  sh.pressL();
  assert(s.speed == 32.0 && s.needsShuttleTimer);

  sh.pressL();
  assert(s.speed == 32.0);

  // J from positive -> -1 -> -2 -> -4 -> -8 -> -16 -> -32 -> -32.
  sh.pressJ();
  assert(s.speed == -1.0 && s.needsShuttleTimer && host.isPaused);
  assert(!host.isAudioEnabled);

  sh.pressJ();
  assert(s.speed == -2.0 && s.needsShuttleTimer);

  sh.pressJ();
  assert(s.speed == -4.0);
  sh.pressJ();
  assert(s.speed == -8.0);
  sh.pressJ();
  assert(s.speed == -16.0);
  sh.pressJ();
  assert(s.speed == -32.0);
  sh.pressJ();
  assert(s.speed == -32.0);

  // L from negative -> +1x, issuing a precise seek when leaving keyframe mode.
  const size_t seeksBefore = host.seeks.length;
  sh.pressL();
  assert(s.speed == 1.0 && host.isAudioEnabled && host.currentRate == 1.0f);
  assert(!s.needsShuttleTimer && !host.isPaused);
  assert(host.seeks.length == seeksBefore + 1);
  assert(!host.seeks[$ - 1].keyframeOnly);

  // K from +1x pauses without an extra seek.
  const size_t seeksAt1x = host.seeks.length;
  sh.pressK();
  assert(s.speed == 0.0 && !s.playing && s.kHeld && host.isPaused);
  assert(host.seeks.length == seeksAt1x);
  sh.releaseK();
  assert(!s.kHeld);
}

unittest {
  // K+J / K+L tap (< 250 ms) vs hold (>= 250 ms dwell).
  auto host = new FakeTransportHost();
  auto sh = makeTestShuttle(
    host, KeyframeIndex([0L]), 10_000_000, 40_000, true
  );
  const auto s = &sh.getState();

  sh.stepFrames(5);
  assert(s.positionUs == 200_000);

  // Tap K+L: steps +1 frame.
  sh.pressK();
  assert(s.kHeld);
  sh.pressKNeighbor(1);
  assert(s.needsDwellTimer);
  sh.releaseKNeighbor(1);
  assert(!s.needsDwellTimer && s.speed == 0.0);
  assert(s.positionUs == 240_000);

  // Tap K+J: steps -1 frame.
  sh.pressKNeighbor(-1);
  assert(s.needsDwellTimer);
  sh.releaseKNeighbor(-1);
  assert(!s.needsDwellTimer && s.positionUs == 200_000);

  // Hold K+L past dwell: +0.5x continuous muted; release returns to 0.
  sh.pressKNeighbor(1);
  sh.onDwellTimer();
  assert(!s.needsDwellTimer && s.speed == 0.5 && s.playing);
  assert(!host.isAudioEnabled && host.currentRate == 0.5f && !host.isPaused);
  assert(!s.needsShuttleTimer);
  sh.releaseKNeighbor(1);
  assert(s.speed == 0.0 && !s.playing && host.isPaused);

  // Hold K+J past dwell: -0.5x reverse shuttle; release returns to 0.
  sh.pressKNeighbor(-1);
  sh.onDwellTimer();
  assert(s.speed == -0.5 && s.playing && s.needsShuttleTimer);
  sh.releaseKNeighbor(-1);
  assert(s.speed == 0.0 && !s.playing);

  // Releasing K while holding neighbor stops active 0.5x hold cleanly.
  sh.pressKNeighbor(1);
  sh.onDwellTimer();
  assert(s.speed == 0.5);
  sh.releaseK();
  assert(!s.kHeld && s.speed == 0.0 && !s.needsDwellTimer);
}

unittest {
  // Exact-speed keyframe shuttle, GOP deduplication, and keyframe-to-precise.
  auto host = new FakeTransportHost();
  const auto kf = KeyframeIndex([0L, 2_000_000L, 4_000_000L, 6_000_000L]);
  auto sh = makeTestShuttle(host, kf, 8_000_000, 40_000, true);
  const auto s = &sh.getState();

  // +8x with 60 ms tick advances +480 ms (exact 8x), seeks 0s KF once.
  sh.pressL();
  sh.pressL();
  sh.pressL();
  sh.pressL();
  assert(s.speed == 8.0);
  sh.onShuttleTick(0.06);
  assert(s.positionUs == 480_000);
  assert(host.seeks[$ - 1] == RecordedSeek(0, true));
  sh.onPresented(0, host.lastGeneration);

  // Additional ticks within the same [0s, 2s) GOP do not issue redundant seeks.
  const size_t seeksAtKf0 = host.seeks.length;
  sh.onShuttleTick(0.06);
  assert(s.positionUs == 960_000);
  assert(host.seeks.length == seeksAtKf0);

  // Crossing 2s seeks to 2s KF while keeping exact virtual playhead.
  sh.onShuttleTick(0.15);
  assert(s.positionUs == 2_160_000);
  assert(host.seeks.length == seeksAtKf0 + 1);
  assert(host.seeks[$ - 1] == RecordedSeek(2_000_000, true));
  sh.onPresented(2_000_000, host.lastGeneration);

  // +32x with 0.125s tick -> +4.0s lands at 6.16s, seeks to 6s KF.
  sh.pressL();
  sh.pressL();
  assert(s.speed == 32.0);
  sh.onShuttleTick(0.125);
  assert(s.positionUs == 6_160_000);
  assert(host.seeks[$ - 1] == RecordedSeek(6_000_000, true));
  sh.onPresented(6_000_000, host.lastGeneration);

  // Parking via K from keyframe mode issues one precise seek at current pos.
  const size_t n = host.seeks.length;
  sh.pressK();
  sh.releaseK();
  assert(s.speed == 0.0 && !s.playing);
  assert(host.seeks.length == n + 1);
  assert(host.seeks[$ - 1] == RecordedSeek(6_160_000, false));
  sh.onPresented(6_160_000, host.lastGeneration);

  // Reverse -2x advances at exact -2x (-120 ms per 60 ms tick), does not snap.
  sh.pressJ();
  sh.pressJ();
  assert(s.speed == -2.0);
  sh.onShuttleTick(0.06);
  assert(s.positionUs == 6_040_000);
  assert(host.seeks[$ - 1] == RecordedSeek(6_000_000, true));
  sh.onPresented(6_000_000, host.lastGeneration);

  // Crossing below 6s seeks 4s KF; staying inside [4s, 6s) deduplicates seeks.
  sh.onShuttleTick(0.06);
  assert(s.positionUs == 5_920_000);
  assert(host.seeks[$ - 1] == RecordedSeek(4_000_000, true));
  sh.onPresented(4_000_000, host.lastGeneration);
  const size_t seeksAtKf4 = host.seeks.length;
  sh.onShuttleTick(0.06);
  assert(s.positionUs == 5_800_000);
  assert(host.seeks.length == seeksAtKf4);

  // Reverse -4x moves at -4x; crossing into [0s, 2s) seeks 0s KF without park.
  sh.pressJ();
  assert(s.speed == -4.0);
  sh.onShuttleTick(1.0);
  assert(s.positionUs == 1_800_000 && s.playing && s.speed == -4.0);
  assert(host.seeks[$ - 1] == RecordedSeek(0, true));
  sh.onPresented(0, host.lastGeneration);

  // Reaching <= 0s parks cleanly at 0 with a precise seek.
  sh.onShuttleTick(0.5);
  assert(s.positionUs == 0 && s.speed == 0.0 && !s.playing);
  assert(host.seeks[$ - 1] == RecordedSeek(0, false));
}

unittest {
  // In-flight seek gating prevents starving -1x rewind and catches up cleanly.
  auto host = new FakeTransportHost();
  const auto kf = KeyframeIndex([0L, 5_000_000L]);
  auto sh = makeTestShuttle(host, kf, 10_000_000, 40_000, true);
  const auto s = &sh.getState();

  sh.stepSeconds(4);
  sh.onPresented(4_000_000, host.lastGeneration);
  assert(!s.seekPending && s.presentedSeq == 1);

  sh.pressJ();
  assert(s.speed == -1.0);
  sh.onShuttleTick(0.06);
  assert(s.positionUs == 3_940_000 && s.seekPending);
  const size_t seeksAfterFirst = host.seeks.length;
  const uint gen1 = host.lastGeneration;
  assert(host.seeks[$ - 1] == RecordedSeek(3_940_000, false));

  // Subsequent ticks while seekPending advance positionUs without aborting.
  sh.onShuttleTick(0.06);
  sh.onShuttleTick(0.06);
  assert(s.positionUs == 3_820_000);
  assert(host.seeks.length == seeksAfterFirst);

  // Presenting gen1 increments presentedSeq and dispatches deferred catch-up.
  sh.onPresented(3_940_000, gen1);
  assert(s.presentedSeq == 2);
  assert(host.seeks.length == seeksAfterFirst + 1);
  assert(host.seeks[$ - 1] == RecordedSeek(3_820_000, false));
  assert(s.seekPending);

  // Stopping while another tick is deferred issues final precise seek.
  sh.onShuttleTick(0.06);
  assert(s.positionUs == 3_760_000);
  const size_t seeksBeforeStop = host.seeks.length;
  sh.pressK();
  sh.releaseK();
  assert(!s.playing && s.speed == 0.0);
  assert(host.seeks.length == seeksBeforeStop + 1);
  assert(host.seeks[$ - 1] == RecordedSeek(3_760_000, false));
}

unittest {
  // Reverse -1x shuttle, stepping, jumps, and togglePlayPause.
  auto host = new FakeTransportHost();
  auto sh = makeTestShuttle(
    host, KeyframeIndex([0L]), 10_000_000, 40_000, true
  );
  const auto s = &sh.getState();

  sh.stepSeconds(2);
  sh.onPresented(2_000_000, host.lastGeneration);
  assert(s.positionUs == 2_000_000);
  sh.pressJ();
  assert(s.speed == -1.0);
  sh.onShuttleTick(0.06);
  assert(s.positionUs == 1_940_000);
  assert(host.seeks[$ - 1] == RecordedSeek(1_940_000, false));

  sh.togglePlayPause();
  assert(s.speed == 0.0 && !s.playing);

  sh.jumpToEnd();
  assert(s.positionUs == 9_960_000 && s.speed == 0.0);
  // Space at end restarts from 0 and plays +1x.
  sh.togglePlayPause();
  assert(s.speed == 1.0 && s.playing && s.positionUs == 0);

  sh.jumpToStart();
  assert(s.positionUs == 0);
  sh.stepFrames(-5);
  assert(s.positionUs == 0, "clamped at 0");
  sh.stepSeconds(100);
  assert(s.positionUs == 9_960_000, "clamped at lastPositionUs");
}

unittest {
  // Loop wrap (forward, reverse, Space start jump, EOS) and audio-only UI tick.
  auto host = new FakeTransportHost();
  const auto kf = KeyframeIndex([0L, 2_000_000L, 4_000_000L, 6_000_000L]);
  auto sh = makeTestShuttle(host, kf, 8_000_000, 40_000, true);
  const auto s = &sh.getState();

  sh.stepSeconds(2);
  sh.markInAtCurrent();
  sh.stepSeconds(3);
  sh.markOutAtCurrent();
  assert(s.markInUs == 2_000_000 && s.markOutUs == 5_000_000);
  sh.toggleLoop();
  assert(s.loopEnabled);

  // Space outside [markIn, markOut) jumps to markIn and plays.
  sh.jumpToStart();
  assert(s.positionUs == 0);
  sh.togglePlayPause();
  assert(s.playing && s.speed == 1.0 && s.positionUs == 2_000_000);

  // Stale generation ignored; reaching markOut wraps to markIn.
  sh.onPresented(3_000_000, 2);
  assert(s.positionUs == 3_000_000);
  sh.onPresented(1_000_000, 1);
  assert(s.positionUs == 3_000_000, "stale generation ignored");
  sh.onPresented(5_000_000, 2);
  assert(s.positionUs == 2_000_000, "forward loop wrapped to markIn");

  // Reverse -1x loop wraps at <= markIn to markOut.
  sh.pressJ();
  assert(s.speed == -1.0);
  sh.onShuttleTick(0.06);
  assert(s.positionUs == 5_000_000, "reverse loop wrapped to markOut");

  // Non-loop EOS parks at lastPositionUs without jumping to 0.
  sh.toggleLoop();
  sh.togglePlayPause();
  sh.togglePlayPause();
  assert(s.playing && s.speed == 1.0);
  sh.onEnd(host.lastGeneration);
  assert(!s.playing && s.speed == 0.0
    && s.positionUs == sh.getLastPositionUs());
  assert(s.endOfStream);

  // Audio-only mode sets needsAudioUiTimer and wraps via onAudioUiTick.
  auto aHost = new FakeTransportHost();
  auto aSh = makeTestShuttle(
    aHost, KeyframeIndex.init, 5_000_000, 40_000, false
  );
  const auto as = &aSh.getState();
  aSh.stepSeconds(1);
  aSh.markInAtCurrent();
  aSh.stepSeconds(2);
  aSh.markOutAtCurrent();
  aSh.toggleLoop();
  aSh.pressL();
  assert(as.playing && !as.needsShuttleTimer && as.needsAudioUiTimer);
  aHost.nowUs = 3_000_000;
  aSh.onAudioUiTick();
  assert(as.positionUs == 1_000_000, "audio loop wrapped to markIn");
}

unittest {
  // Scrubbing preview mode (< 30s vs >= 30s) and marks auto-swap + exit dump.
  auto shortHost = new FakeTransportHost();
  auto shortSh = makeTestShuttle(
    shortHost, KeyframeIndex([0L]), 10_000_000, 40_000, true
  );
  shortSh.beginDrag();
  shortSh.scrubTo(4_000_000);
  assert(!shortHost.seeks[$ - 1].keyframeOnly);
  shortSh.endDrag();
  assert(!shortHost.seeks[$ - 1].keyframeOnly && !shortSh.getState().playing);

  auto longHost = new FakeTransportHost();
  auto longSh = makeTestShuttle(
    longHost, KeyframeIndex([0L]), 30_000_000, 40_000, true
  );
  longSh.pressL();
  longSh.beginDrag();
  assert(!longSh.getState().playing && longSh.getState().dragging);
  longSh.scrubTo(15_000_000);
  assert(longHost.seeks[$ - 1] == RecordedSeek(15_000_000, true));
  longSh.endDrag();
  assert(!longSh.getState().dragging && longSh.getState().playing);
  assert(longSh.getState().speed == 1.0);
  assert(longHost.seeks[$ - 1] == RecordedSeek(15_000_000, false));

  // Marks auto-swap & exit dump rules.
  const auto ls = &longSh.getState();
  assert(!ls.marksDifferFromInitial && !longSh.shouldDumpOnExit());

  longSh.stepSeconds(8 - 15);
  longSh.jumpToStart();
  longSh.stepSeconds(8);
  longSh.markInAtCurrent();
  assert(ls.markInUs == 8_000_000 && ls.markOutUs == 29_960_000);
  assert(ls.marksDifferFromInitial && longSh.shouldDumpOnExit());

  // Setting Out before In swaps them cleanly.
  longSh.jumpToStart();
  longSh.stepSeconds(3);
  longSh.markOutAtCurrent();
  assert(ls.markInUs == 3_000_000 && ls.markOutUs == 8_000_000);
  assert(longSh.shouldDumpOnExit());

  // Exporting clears exit-dump flag; changing mark re-arms it.
  longSh.markExported();
  assert(ls.exportedCurrentMarks && !longSh.shouldDumpOnExit());

  // Setting In past Out swaps them and resets exportedCurrentMarks.
  longSh.stepSeconds(7);
  longSh.markInAtCurrent();
  assert(ls.markInUs == 8_000_000 && ls.markOutUs == 10_000_000);
  assert(!ls.exportedCurrentMarks && longSh.shouldDumpOnExit());

  longSh.jumpToMarkIn();
  assert(ls.positionUs == 8_000_000);
  longSh.jumpToMarkOut();
  assert(ls.positionUs == 10_000_000);

  // Restoring initial bounds (0, lastPositionUs) clears marksDifferFromInitial.
  longSh.jumpToEnd();
  longSh.markOutAtCurrent();
  longSh.jumpToStart();
  longSh.markInAtCurrent();
  assert(!ls.marksDifferFromInitial && !longSh.shouldDumpOnExit());

  // resetMarks restores the initial bounds wherever the playhead is.
  longSh.jumpToStart();
  longSh.stepSeconds(3);
  longSh.markInAtCurrent();
  longSh.markOutAtCurrent();
  longSh.resetMarks();
  assert(ls.markInUs == 0 && ls.markOutUs == 29_960_000);
  assert(ls.positionUs == 3_000_000);
  assert(!ls.marksDifferFromInitial && !longSh.shouldDumpOnExit());

  // toggleMute and muted update ShuttleState and forward to TransportHost.
  assert(!ls.muted && !longHost.isMuted && longHost.muteCalls == 0);
  longSh.toggleMute();
  assert(ls.muted && longHost.isMuted && longHost.muteCalls == 1);
  longSh.toggleMute();
  assert(!ls.muted && !longHost.isMuted && longHost.muteCalls == 2);
  longSh.setMuted(true);
  assert(ls.muted && longHost.isMuted && longHost.muteCalls == 3);
  longSh.setMuted(false);
  assert(!ls.muted && !longHost.isMuted && longHost.muteCalls == 4);
}

unittest {
  // seekPending tracks video seek generations across scrub, present, and EOS.
  auto host = new FakeTransportHost();
  auto sh = makeTestShuttle(
    host, KeyframeIndex([0L, 5_000_000L]), 10_000_000, 40_000, true
  );
  const auto s = &sh.getState();
  assert(!s.seekPending);

  // Scrubbing sets seekPending; stale presentation does not clear it.
  sh.beginDrag();
  sh.scrubTo(2_000_000);
  const uint gen1 = host.lastGeneration;
  assert(s.seekPending && gen1 == 1);
  sh.scrubTo(4_000_000);
  const uint gen2 = host.lastGeneration;
  assert(s.seekPending && gen2 == 2);
  sh.onPresented(2_000_000, gen1);
  assert(s.seekPending, "stale generation must not clear seekPending");
  sh.onPresented(4_000_000, gen2);
  assert(!s.seekPending, "matching generation clears seekPending even paused");

  // endDrag issues a precise seek that re-arms seekPending until presented.
  sh.endDrag();
  const uint gen3 = host.lastGeneration;
  assert(s.seekPending && gen3 == 3);
  sh.onEnd(gen2);
  assert(s.seekPending, "stale EOS must not clear seekPending");
  sh.onEnd(gen3);
  assert(!s.seekPending, "matching EOS clears seekPending");

  // Audio-only media never sets seekPending.
  auto aHost = new FakeTransportHost();
  auto aSh = makeTestShuttle(
    aHost, KeyframeIndex.init, 10_000_000, 40_000, false
  );
  aSh.stepSeconds(2);
  assert(!aSh.getState().seekPending);
}

unittest {
  // Non-loop end-of-video stops at lastPositionUs across play, FF, shuttle,
  // and scrollbar drag, and supports rewinding / -0.5x / reverse shuttle.
  auto host = new FakeTransportHost();
  const auto kf = KeyframeIndex([0L, 2_000_000L, 4_000_000L, 6_000_000L]);
  auto sh = makeTestShuttle(host, kf, 8_000_000, 40_000, true);
  const auto s = &sh.getState();
  const long endUs = sh.getLastPositionUs();
  assert(endUs == 7_960_000);

  // Fast forward (+2x) hitting EOS stops at endUs (does not jump to 0).
  sh.pressL();
  sh.pressL();
  assert(s.speed == 2.0 && s.playing);
  sh.onEnd(host.lastGeneration);
  assert(!s.playing && s.speed == 0.0 && s.positionUs == endUs);
  assert(s.endOfStream && host.isPaused);
  assert(host.seeks[$ - 1] == RecordedSeek(endUs, false));
  sh.onPresented(endUs, host.lastGeneration);

  // Pressing L or K+L (+0.5x) while stopped at endUs stays stopped at endUs.
  sh.pressL();
  assert(!s.playing && s.speed == 0.0 && s.positionUs == endUs);
  sh.pressK();
  sh.pressKNeighbor(1);
  sh.onDwellTimer();
  assert(!s.playing && s.speed == 0.0 && s.positionUs == endUs);
  sh.releaseKNeighbor(1);
  sh.releaseK();

  // Rewinding at -0.5x (K+J dwell) from endUs ignores producer EOF near end.
  sh.pressK();
  sh.pressKNeighbor(-1);
  sh.onDwellTimer();
  assert(s.playing && s.speed == -0.5 && s.needsShuttleTimer);
  sh.onShuttleTick(0.06);
  assert(s.positionUs == endUs - 30_000);
  assert(host.seeks[$ - 1] == RecordedSeek(endUs - 30_000, false));
  // Producer hits EOF immediately after decoding tail frames: must keep going.
  sh.onEnd(host.lastGeneration);
  assert(s.playing && s.speed == -0.5 && s.positionUs == endUs - 30_000);
  sh.onShuttleTick(0.06);
  assert(s.positionUs == endUs - 60_000 && s.playing);
  sh.releaseKNeighbor(-1);
  sh.releaseK();
  assert(!s.playing && s.speed == 0.0);

  // Forward shuttle (+8x) ignores mid-GOP producer EOF and stops at endUs.
  sh.jumpToStart();
  sh.stepSeconds(6);
  sh.onPresented(6_000_000, host.lastGeneration);
  sh.pressL();
  sh.pressL();
  sh.pressL();
  sh.pressL();
  assert(s.speed == 8.0 && s.needsShuttleTimer);
  sh.onShuttleTick(0.06);
  assert(s.positionUs == 6_480_000);
  assert(host.seeks[$ - 1] == RecordedSeek(6_000_000, true));
  // Last keyframe triggers EOF while virtual playhead is still before endUs.
  sh.onEnd(host.lastGeneration);
  assert(s.playing && s.speed == 8.0 && s.positionUs == 6_480_000);
  // Crossing endUs parks at endUs with a precise seek (no jump to 0).
  sh.onShuttleTick(0.3);
  assert(!s.playing && s.speed == 0.0 && s.positionUs == endUs);
  assert(s.endOfStream && host.seeks[$ - 1] == RecordedSeek(endUs, false));
  sh.onPresented(endUs, host.lastGeneration);

  // Reverse keyframe shuttle (-2x, -4x, -8x) from endUs works despite EOF.
  sh.pressJ();
  sh.pressJ();
  assert(s.playing && s.speed == -2.0 && s.needsShuttleTimer);
  sh.onShuttleTick(0.06);
  assert(s.positionUs == endUs - 120_000);
  assert(host.seeks[$ - 1] == RecordedSeek(6_000_000, true));
  sh.onEnd(host.lastGeneration);
  assert(s.playing && s.speed == -2.0);
  // Deferred tick while seekPending is dispatched even if EOS arrives first.
  sh.pressJ();
  sh.pressJ();
  assert(s.speed == -8.0);
  sh.onShuttleTick(0.3);
  assert(s.positionUs == endUs - 2_520_000);
  assert(host.seeks[$ - 1] == RecordedSeek(4_000_000, true));
  sh.onShuttleTick(0.3);
  assert(s.seekPending);
  sh.onEnd(host.lastGeneration);
  assert(s.playing && s.speed == -8.0);
  assert(host.seeks[$ - 1] == RecordedSeek(2_000_000, true));
  sh.pressK();
  sh.releaseK();

  // Dragging scrollbar to the end while playing stops at endUs (no resume).
  sh.jumpToStart();
  sh.pressL();
  assert(s.playing && s.speed == 1.0);
  sh.beginDrag();
  sh.scrubTo(8_000_000);
  assert(s.positionUs == endUs);
  sh.endDrag();
  assert(!s.dragging && !s.playing && s.speed == 0.0);
  assert(s.positionUs == endUs && s.endOfStream);
  assert(host.seeks[$ - 1] == RecordedSeek(endUs, false));

  // Dragging scrollbar to the end while rewinding resumes reverse playback.
  sh.onPresented(endUs, host.lastGeneration);
  sh.pressJ();
  assert(s.playing && s.speed == -1.0);
  sh.beginDrag();
  sh.scrubTo(8_000_000);
  sh.endDrag();
  assert(!s.dragging && s.playing && s.speed == -1.0);
  sh.onPresented(endUs, host.lastGeneration);
  sh.onShuttleTick(0.06);
  assert(s.positionUs == endUs - 60_000);
  sh.pause();

  // Stepping back 1 frame from endUs (EOF while paused) then Space plays to
  // endUs and stops cleanly via re-armed seek.
  sh.jumpToEnd();
  sh.stepFrames(-1);
  sh.onPresented(endUs - 40_000, host.lastGeneration);
  sh.onEnd(host.lastGeneration);
  assert(!s.playing && s.endOfStream);
  const size_t seeksBeforeResume = host.seeks.length;
  sh.togglePlayPause();
  assert(s.playing && s.speed == 1.0 && !s.endOfStream);
  assert(host.seeks.length == seeksBeforeResume + 1);
  sh.onEnd(host.lastGeneration);
  assert(!s.playing && s.speed == 0.0 && s.positionUs == endUs);

  // Audio-only non-loop EOS stops at lastPositionUs (does not jump to 0).
  auto aHost2 = new FakeTransportHost();
  auto aSh2 = makeTestShuttle(
    aHost2, KeyframeIndex.init, 5_000_000, 40_000, false
  );
  const auto as2 = &aSh2.getState();
  aSh2.pressL();
  assert(as2.playing && as2.speed == 1.0);
  aSh2.onEnd(aHost2.lastGeneration);
  assert(!as2.playing && as2.speed == 0.0 && as2.positionUs == 5_000_000);
  assert(as2.endOfStream);
}
