/**
 * Main-thread playback state machine shared by video clients.
 *
 * `VideoTransport` drives a `PlaybackClock`, a `VideoFrameQueue` and an
 * optional `VideoProducer`: play/pause, seeks, frame steps, scrubbing and
 * end of stream. It implements the seek protocol (flush the queue, move
 * the clock, tell the producer the new generation) and filters presented
 * and end-of-stream reports of stale generations.
 *
 * Threads: every method runs on the GUI thread. The client mirrors
 * `state` into its model; widgets are notified through the
 * `onClockChanged` delegate, so this module imports no widget code.
 */
module guidemo.pages.video_transport;
import yguilib.video.clock : PlaybackClock;
import yguilib.video.frame_queue : VideoFrameQueue;
import yguilib.video.producer : VideoProducer;

/// Playback state a controller mirrors into its model.
struct TransportState {
  bool playing;
  long positionUs;        /// Shown frame pts or seek target.
  uint pendingGeneration; /// Generation of the last seek.
  bool endOfStream;       /// End reported for pendingGeneration.
  bool dragging;
  bool resumeAfterDrag;
}

/// Parameters for constructing VideoTransport.
struct VideoTransportParams {
  /// Frame queue (non-null).
  VideoFrameQueue queue;
  /// Clock driven by the transport (non-null).
  PlaybackClock clock;
  /// Stream length in microseconds (> frameDurationUs).
  long durationUs;
  /// Duration of one frame in microseconds (> 0).
  long frameDurationUs;
  /**
   * Runs after every play, pause or seek, for example to notify the
   * video widget. May be null.
   */
  void delegate() onClockChanged;

  /// Sets the frame queue (non-null).
  ref VideoTransportParams withQueue(VideoFrameQueue q) return {
    queue = q;
    return this;
  }

  /// Sets the clock (non-null).
  ref VideoTransportParams withClock(PlaybackClock c) return {
    clock = c;
    return this;
  }

  /// Sets the stream length in microseconds.
  ref VideoTransportParams withDurationUs(long us) return {
    durationUs = us;
    return this;
  }

  /// Sets the duration of one frame in microseconds.
  ref VideoTransportParams withFrameDurationUs(long us) return {
    frameDurationUs = us;
    return this;
  }

  /// Sets the clock-changed callback `cb` (may be null).
  ref VideoTransportParams withOnClockChanged(void delegate() cb) return {
    onClockChanged = cb;
    return this;
  }
}

/// Play/pause, seek, frame step, scrub and end-of-stream logic.
final class VideoTransport {
  @disable this();

  /**
   * Creates a transport from fluent `params` (see
   * `VideoTransportParams` for the requirements). The initial state is
   * paused or playing like the clock, with the queue's current
   * generation pending.
   */
  this(ref VideoTransportParams params) {
    assert(params.queue !is null, "queue must not be null");
    assert(params.clock !is null, "clock must not be null");
    assert(params.frameDurationUs > 0, "frame duration must be positive");
    assert(
      params.durationUs > params.frameDurationUs,
      "duration must exceed a frame"
    );
    this.queue = params.queue;
    this.clock = params.clock;
    this.durationUs = params.durationUs;
    this.frameUs = params.frameDurationUs;
    this.onClockChanged = params.onClockChanged;
    fState.playing = !clock.getPaused();
    fState.pendingGeneration = queue.getGeneration();
  }

  invariant {
    assert(queue !is null);
    assert(clock !is null);
  }

  /**
   * Attaches the producer that receives seeks. `p` may be null (tests,
   * or before the producer exists). The client starts and owns it;
   * `close` stops it.
   */
  void attachProducer(VideoProducer p) {
    fProducer = p;
  }

  /// The attached producer; null when none is attached.
  VideoProducer getProducer() {
    return fProducer;
  }

  /// Current playback state.
  ref const(TransportState) getState() const return {
    return fState;
  }

  /// Pts of the last frame: duration minus one frame.
  long getLastFramePtsUs() const {
    return durationUs - frameUs;
  }

  /// Resumes the clock and marks playback as playing.
  void play() {
    clock.resume();
    setPlaying(true);
  }

  /// Pauses the clock and marks playback as paused.
  void pause() {
    clock.pause();
    setPlaying(false);
  }

  /// Pauses when playing; otherwise plays, from 0 when at the last frame.
  void togglePlay() {
    if (fState.playing) {
      pause();
      return;
    }
    if (fState.positionUs >= getLastFramePtsUs()) {
      seekTo(0);
    }
    play();
  }

  /// Seeks to `us` clamped to `[0, last frame pts]`.
  void seekTo(long us) {
    const long last = getLastFramePtsUs();
    const long target = us < 0 ? 0 : (us > last ? last : us);
    const uint g = queue.flush();
    clock.seekTo(target);
    if (fProducer !is null) {
      fProducer.seek(target, g);
    }
    fState.pendingGeneration = g;
    fState.positionUs = target;
    fState.endOfStream = false;
    notifyClockChanged();
  }

  /// Seeks by `deltaUs` from the current position (clamped).
  void seekBy(long deltaUs) {
    seekTo(fState.positionUs + deltaUs);
  }

  /// Pauses, then moves `n` frames (negative steps back).
  void stepFrames(long n) {
    pause();
    seekBy(n * frameUs);
  }

  /// Scrubbing starts: remembers whether to resume and pauses if playing.
  void beginDrag() {
    fState.dragging = true;
    fState.resumeAfterDrag = fState.playing;
    if (fState.resumeAfterDrag) {
      pause();
    }
  }

  /// Scrubbing ends: resumes if `beginDrag` paused playback.
  void endDrag() {
    const bool resumeNow = fState.resumeAfterDrag;
    fState.dragging = false;
    fState.resumeAfterDrag = false;
    if (resumeNow) {
      play();
    }
  }

  /**
   * The frame at `ptsUs` of `generation` was shown. Returns false (and
   * changes nothing) for a generation older than the last seek.
   */
  bool onPresented(long ptsUs, uint generation) {
    if (generation < fState.pendingGeneration) {
      return false;
    }
    fState.positionUs = ptsUs;
    pauseIfAtEnd();
    return true;
  }

  /**
   * The producer pushed the last frame of `generation`; the queue may
   * still hold a few frames, so playback pauses once the last frame is
   * shown. Returns false (and changes nothing) for a stale generation.
   */
  bool onEnd(uint generation) {
    if (generation < fState.pendingGeneration) {
      return false;
    }
    fState.endOfStream = true;
    pauseIfAtEnd();
    return true;
  }

  /**
   * Stops and joins the producer (if attached) and closes the queue.
   * Idempotent.
   */
  void close() {
    if (fProducer !is null) {
      fProducer.stop();
    }
    queue.close();
  }

private:
  VideoFrameQueue queue;
  PlaybackClock clock;
  const long durationUs;
  const long frameUs;
  void delegate() onClockChanged;
  /// Null until attached (and in tests).
  VideoProducer fProducer;
  TransportState fState;

  void setPlaying(bool playing) {
    fState.playing = playing;
    notifyClockChanged();
  }

  void notifyClockChanged() {
    if (onClockChanged !is null) {
      onClockChanged();
    }
  }

  void pauseIfAtEnd() {
    if (fState.endOfStream && fState.playing
        && fState.positionUs >= getLastFramePtsUs()) {
      pause();
    }
  }
}

unittest {
  import yguilib.video.clock : SystemClock;

  // 25 fps (40 ms frames), 60 s, no producer.
  auto queue = new VideoFrameQueue(4);
  auto clock = new SystemClock();
  long fakeUs = 0;
  clock.nowUsSource(() => fakeUs);
  int notified = 0;
  VideoTransportParams params;
  params.withQueue(queue).withClock(clock).withDurationUs(60_000_000)
    .withFrameDurationUs(40_000).withOnClockChanged(() { ++notified; });
  auto t = new VideoTransport(params);
  scope (exit) t.close();
  const auto s = &t.getState();
  assert(t.getProducer() is null);
  assert(t.getLastFramePtsUs() == 59_960_000);
  assert(s.pendingGeneration == queue.getGeneration());

  // Play/Pause toggles the clock and `playing`.
  assert(clock.getPaused() && !s.playing);
  t.togglePlay();
  assert(!clock.getPaused() && s.playing);
  t.togglePlay();
  assert(clock.getPaused() && !s.playing);
  assert(notified == 2);

  // +5 s seeks: position, clock and a new pending generation.
  const uint g0 = queue.getGeneration();
  t.seekBy(5_000_000);
  assert(s.positionUs == 5_000_000);
  assert(clock.getNowUs() == 5_000_000);
  assert(s.pendingGeneration == g0 + 1);
  assert(notified == 3);
  t.seekBy(-5_000_000);
  assert(s.positionUs == 0);
  t.seekBy(-5_000_000);
  assert(s.positionUs == 0, "clamped at 0");
  t.seekTo(70_000_000);
  assert(s.positionUs == 59_960_000, "clamped at the last frame");
  t.seekTo(0);

  // A frame step pauses and moves by one frame (40 ms at 25 fps).
  t.play();
  t.stepFrames(1);
  assert(clock.getPaused() && !s.playing);
  assert(s.positionUs == 40_000);
  assert(clock.getNowUs() == 40_000);
  t.stepFrames(-1);
  assert(s.positionUs == 0);
  assert(s.pendingGeneration == queue.getGeneration());
  t.seekTo(12_000_000);

  // Drag start pauses a playing clock; drag end resumes it.
  t.play();
  t.beginDrag();
  assert(clock.getPaused() && s.dragging && s.resumeAfterDrag);
  t.endDrag();
  assert(!clock.getPaused() && s.playing && !s.dragging);
  // A drag while paused stays paused.
  t.pause();
  t.beginDrag();
  assert(s.dragging && !s.resumeAfterDrag);
  t.endDrag();
  assert(clock.getPaused() && !s.playing && !s.dragging);

  // Presented reports of an old generation are ignored.
  const uint g = s.pendingGeneration;
  assert(!t.onPresented(7_000_000, g - 1));
  assert(s.positionUs == 12_000_000);
  assert(t.onPresented(12_040_000, g));
  assert(s.positionUs == 12_040_000);

  // End of stream pauses once the last frame is shown.
  t.seekTo(59_920_000);
  t.play();
  assert(s.playing && s.positionUs == 59_920_000);
  assert(!t.onEnd(s.pendingGeneration - 1));
  assert(s.playing && !s.endOfStream, "stale end ignored");
  assert(t.onEnd(s.pendingGeneration));
  assert(s.playing && s.endOfStream, "queued frames are still shown");
  assert(t.onPresented(59_960_000, s.pendingGeneration));
  assert(clock.getPaused() && !s.playing);
  // A seek clears the end-of-stream flag.
  t.stepFrames(-1);
  assert(!s.endOfStream && s.positionUs == 59_920_000);
  t.stepFrames(1);
  assert(s.positionUs == 59_960_000);
  // Play at the end restarts from 0.
  const int before = notified;
  t.togglePlay();
  assert(s.positionUs == 0 && s.playing);
  assert(clock.getNowUs() == 0);
  assert(notified == before + 2, "seek and play notify");

  // close is idempotent and closes the queue.
  assert(!queue.isClosed());
  t.close();
  assert(queue.isClosed());
  t.close();
  assert(queue.isClosed());
}

unittest {
  // A null onClockChanged is allowed; the initial state follows the clock.
  import yguilib.video.clock : SystemClock;

  auto queue = new VideoFrameQueue(2);
  auto clock = new SystemClock();
  clock.resume();
  VideoTransportParams params;
  params.withQueue(queue).withClock(clock).withDurationUs(1_000_000)
    .withFrameDurationUs(40_000).withOnClockChanged(null);
  auto t = new VideoTransport(params);
  scope (exit) t.close();
  assert(t.getState().playing);
  t.seekTo(500_000);
  t.pause();
  assert(!t.getState().playing && clock.getPaused());
}

unittest {
  // seekTo makes the next queued frame carry the new generation.
  import yguilib.video.clock : SystemClock;
  import yguilib.video.frame : releaseFrame, VideoFrame;
  import guidemo.pages.video_producer : SyntheticFrameSource,
    SyntheticVideoFormat, videoPoolSize, waitForSynthetic;

  auto queue = new VideoFrameQueue(4);
  auto clock = new SystemClock();
  SyntheticVideoFormat fmt;
  fmt.withFps(25).withDurationUs(10_000_000);
  auto src = new SyntheticFrameSource(fmt);
  auto p = new VideoProducer(queue, src, null);
  VideoTransportParams params;
  params.withQueue(queue).withClock(clock).withDurationUs(10_000_000)
    .withFrameDurationUs(40_000);
  auto t = new VideoTransport(params);
  t.attachProducer(p);
  assert(t.getProducer() is p);
  scope (exit) t.close();
  p.start(0);
  assert(waitForSynthetic(() => queue.length() == 4));
  t.seekTo(2_000_000);
  const uint g = t.getState().pendingGeneration;
  assert(g == queue.getGeneration());
  assert(waitForSynthetic(() => queue.length() > 0));
  auto first = queue.popFirst();
  assert(!first.isNull);
  VideoFrame head = first.get;
  assert(head.generation == g);
  assert(head.ptsUs == 2_000_000);
  releaseFrame(head);
  t.close();
  assert(!p.getRunning() && queue.isClosed());
  assert(src.getFreeBufferCount() == videoPoolSize);
}
