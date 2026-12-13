/**
 * Video presentation component: a widget that shows the frames of a
 * `VideoFrameQueue` in sync with a client `MediaClock`. `VideoStream` is
 * the single consumer of one queue (pending frame, texture, timer);
 * `VideoSurface` is one widget's view of a stream. `VideoSystem` pops,
 * uploads and schedules the frames once per stream;
 * `WidgetPainterSystem` draws them in every view.
 * See also:
 * documentation/video_playback_architecture.md
 * documentation/video_playback_architecture_comments.md
 * guidemo: video_page.d
 */
module yguilib.widgets.video_comp;

import yguilib.events.event_id : EventId;
import yguilib.render.render_types : black, brightWhite, ColorF;
import yguilib.render.video_texture : VideoTexture;
import yguilib.internal.serhelpers : SerIgnore;
import yguilib.style : defaultVideoLetterbox;
import yguilib.timers : TimerId, invalidTimerId;
import yguilib.video.clock : MediaClock;
import yguilib.video.frame : VideoFrame;
import yguilib.video.frame_queue : VideoFrameQueue;
import yguilib.widgets.widget : Widget, WidgetComponent, WidgetUpdateScope;

/// Payload sent by `VideoSystem` when a video frame is presented.
struct VideoPresented {
  long ptsUs;
  uint generation;
}

/// How the video is fitted into the widget's content rect.
enum VideoFit {
  contain, /// Whole frame visible, aspect kept, letterbox bars.
  cover,   /// Content rect filled, aspect kept, overflow clipped.
  stretch, /// Content rect filled, aspect ignored.
}

/**
 * How the stored frames of a stream are shown: turned upright and with
 * their pixel shape applied.
 */
struct VideoOrientation {
  /// Clockwise quarter turns applied to a stored frame.
  int quarterTurns;
  /// Width over height of one stored pixel; must be positive.
  float pixelAspect = 1.0f;

  /// Shown width, in square pixels, of a `w` x `h` stored frame.
  float displayWidthFromFrameSize(int w, int h) const pure nothrow @nogc @safe {
    return (quarterTurns & 1) != 0 ? h : w * pixelAspect;
  }

  /// Shown height, in square pixels, of a `w` x `h` stored frame.
  float displayHeightFromFrameSize(
    int w, int h
  ) const pure nothrow @nogc @safe {
    return (quarterTurns & 1) != 0 ? w * pixelAspect : h;
  }
}

/**
 * The single consumer of `queue`, presenting its frames when `clock`
 * reaches their pts.
 *
 * The client owns the queue and the clock and controls the clock
 * (pause, resume, seek); after each such change it calls
 * `notifyVideoClockChanged` on any view (or `clockChanged`) so the
 * system reschedules. A new queue generation (`queue.flush()`) shows its
 * first frame at once, even while paused.
 *
 * Frames are popped, uploaded and timed once per stream, however many
 * `VideoSurface` views show it. Two streams must never share a queue.
 */
final class VideoStream {
  /**
   * Turn and pixel shape of the frames, shared by all views. Set it before
   * the stream is shown, or mark the views for update after a change.
   */
  VideoOrientation orientation;

  /// Creates a stream consuming `queue` (non-null) timed by `clock`
  /// (non-null).
  this(VideoFrameQueue queue, MediaClock clock) {
    assert(queue !is null, "queue must not be null");
    assert(clock !is null, "clock must not be null");
    fQueue = queue;
    fClock = clock;
  }

  invariant {
    assert(fQueue !is null);
    assert(fClock !is null);
  }

  /// The frame queue.
  VideoFrameQueue getQueue() {
    return fQueue;
  }

  /// The media clock.
  MediaClock getClock() {
    return fClock;
  }

  /// Pts in microseconds of the shown frame (0 before the first one).
  long getShownPtsUs() const {
    return fShownPtsUs;
  }

  /// Luma width of the shown frame (0 before the first one).
  int getVideoWidth() const {
    return fVideoWidth;
  }

  /// Luma height of the shown frame (0 before the first one).
  int getVideoHeight() const {
    return fVideoHeight;
  }

  /// True once a frame was shown.
  bool hasFrame() const {
    return fHasFrame;
  }

  /**
   * Tells the system that the clock was paused, resumed or seeked, so it
   * reschedules on the next frame. Prefer `notifyVideoClockChanged`,
   * which also marks the widget for update.
   */
  void clockChanged() {
    ++clockVersion;
  }

package(yguilib):
  /// Plane textures of the shown frame; created lazily by the system
  /// (stays null without a renderer).
  @SerIgnore VideoTexture tex;
  /// Frame taken from the queue and not yet presented (owned here while
  /// `hasPending`).
  @SerIgnore VideoFrame pending;
  /// True while `pending` holds a frame.
  bool hasPending;
  /// One-shot timer for the next frame, or `invalidTimerId`.
  TimerId timer = invalidTimerId;
  /// Bumped by `clockChanged`.
  uint clockVersion;
  /// `clockVersion` the system last scheduled for.
  uint seenClockVersion;
  /// Generation of the last presented frame. A newer queue generation
  /// means a seek is pending: its first frame is shown at once,
  /// ignoring pts and pause.
  uint seenGeneration = noGeneration;
  /// `seenGeneration` before the first frame, so that frame is shown at
  /// once like a seek.
  enum uint noGeneration = uint.max;
  /// Status fields written by the system on present.
  long fShownPtsUs;
  /// ditto
  int fVideoWidth;
  /// ditto
  int fVideoHeight;
  /// ditto
  bool fHasFrame;

private:
  @SerIgnore VideoFrameQueue fQueue;
  @SerIgnore MediaClock fClock;
}

/**
 * One widget's view of a `VideoStream`: shows the stream's current frame
 * with its own fit, letterbox, tint and presented event.
 *
 * Several surfaces may share one stream: they show the same frames,
 * uploaded once, each with its own fit, letterbox, tint and event.
 * Several streams must never share one queue. Queue, clock and playback
 * status are read from `getStream()`.
 */
final class VideoSurface : WidgetComponent {
  /// How the frame is fitted into the content rect.
  VideoFit fit = VideoFit.contain;
  /// Color of the content rect around the fitted frame.
  ColorF letterbox = defaultVideoLetterbox;
  /// Color multiplied into the video, e.g. to dim or tint one view.
  ColorF tint = brightWhite;
  /**
   * View event sent after each presented frame with `value[0]` = pts in
   * microseconds (`cast(ulong)`) and `value[1]` = frame generation.
   * Null means no event.
   *
   * It is a controller-visible view event rather than a callback
   * because it is sent from the render phase
   * (`VideoSystem.presentPending` -> `sendPresented`), where mutating
   * the model or widget tree is unsafe. As a queued view event it
   * reaches the controller's `handleEvent` on the next loop step, so
   * the controller can update its model (timecode label, scrubber
   * position, frame-step state, ignoring stale generations after a
   * seek) and get the normal update and render passes. It follows the
   * controller-stack rules (a modal may consume it), unlike the
   * internal queue wake, a `Kind.widgetSystem` event routed only to
   * `VideoSystem`.
   *
   * Each visible view of a stream with a non-null event id gets its own
   * event for a presented frame.
   */
  EventId presentedEvent;

  /// Creates a view of `stream` (non-null).
  this(VideoStream stream) {
    assert(stream !is null, "stream must not be null");
    fStream = stream;
  }

  invariant {
    assert(fStream !is null);
  }

  /// The shown stream.
  VideoStream getStream() {
    return fStream;
  }

private:
  @SerIgnore VideoStream fStream;
}

/**
 * Marks the clock of the stream of `w`'s `VideoSurface` as changed (after
 * pause, resume or seek) and schedules a visuals update so the system
 * reschedules; every view of that stream follows. `w` must be non-null
 * and have a `videoSurface`.
 */
void notifyVideoClockChanged(Widget w) {
  assert(w !is null, "widget must not be null");
  assert(w.components.videoSurface !is null, "widget has no VideoSurface");
  w.components.videoSurface.getStream().clockChanged();
  w.update(WidgetUpdateScope.visuals);
}

unittest {
  import yguilib.video.clock : SystemClock;

  auto q = new VideoFrameQueue(2);
  auto c = new SystemClock();
  auto st = new VideoStream(q, c);
  assert(st.getQueue() is q && st.getClock() is c);
  assert(!st.hasFrame() && st.getShownPtsUs() == 0);
  assert(st.getVideoWidth() == 0 && st.getVideoHeight() == 0);
  assert(st.timer == invalidTimerId && !st.hasPending);
  assert(st.seenGeneration == VideoStream.noGeneration);
  assert(st.tex is null);

  auto s = new VideoSurface(st);
  assert(s.getStream() is st);
  assert(s.fit == VideoFit.contain && s.letterbox == black);
  assert(s.tint == brightWhite);
  assert(s.presentedEvent.isNull);

  auto w = new Widget(1);
  w.components.videoSurface = s;
  w.setDirty(false);
  notifyVideoClockChanged(w);
  assert(st.clockVersion == 1 && st.seenClockVersion == 0);
  assert(w.getDirty());
  assert(w.components.getNonNullComponentNames() == ["videoSurface"]);
  w.release();
  assert(w.components.videoSurface is null);
}

unittest {
  VideoOrientation o;
  assert(o.displayWidthFromFrameSize(720, 576) == 720);
  assert(o.displayHeightFromFrameSize(720, 576) == 576);
  o.pixelAspect = 2.0f;
  assert(o.displayWidthFromFrameSize(100, 50) == 200);
  assert(o.displayHeightFromFrameSize(100, 50) == 50);
  // A quarter turn swaps the sides, pixel shape included.
  o.quarterTurns = 1;
  assert(o.displayWidthFromFrameSize(100, 50) == 50);
  assert(o.displayHeightFromFrameSize(100, 50) == 200);
  o.quarterTurns = 2;
  assert(o.displayWidthFromFrameSize(100, 50) == 200);
}

// Two surfaces sharing a stream see the same clockVersion after one
// notify.
unittest {
  import yguilib.video.clock : SystemClock;

  auto st = new VideoStream(new VideoFrameQueue(2), new SystemClock());
  auto a = new Widget(1);
  auto b = new Widget(2);
  a.components.videoSurface = new VideoSurface(st);
  b.components.videoSurface = new VideoSurface(st);
  b.setDirty(false);
  notifyVideoClockChanged(a);
  assert(a.components.videoSurface.getStream().clockVersion == 1);
  assert(b.components.videoSurface.getStream().clockVersion == 1);
  assert(!b.getDirty()); // only the notified widget is marked
  a.release();
  b.release();
}
