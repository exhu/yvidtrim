/**
 * Video presentation component: a widget that shows the frames of a
 * `VideoFrameQueue` in sync with a client `MediaClock`. `VideoSystem`
 * pops, uploads and schedules the frames; `WidgetPainterSystem` draws
 * them.
 * See also:
 * documentation/video_playback_architecture.md
 * documentation/video_playback_architecture_comments.md
 * guidemo: video_page.d
 */
module yguilib.widget.video_components;

import yguilib.render.colors : black;
import yguilib.render.render_types : ColorF;
import yguilib.render.video_texture : VideoTexture;
import yguilib.serhelpers : SerIgnore;
import yguilib.timercontrol : TimerId, invalidTimerId;
import yguilib.video.clock : MediaClock;
import yguilib.video.frame : VideoFrame;
import yguilib.video.frame_queue : VideoFrameQueue;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.component : WidgetComponent;

/// How the video is fitted into the widget's content rect.
enum VideoFit {
  contain, /// Whole frame visible, aspect kept, letterbox bars.
  cover,   /// Content rect filled, aspect kept, overflow clipped.
  stretch, /// Content rect filled, aspect ignored.
}

/**
 * Shows the frames of `queue` when `clock` reaches their pts.
 *
 * The client owns both objects and controls the clock (pause, resume,
 * seek); after each such change it calls `notifyVideoClockChanged` so
 * the system reschedules. A new queue generation (`queue.flush()`)
 * shows its first frame at once, even while paused.
 */
final class VideoSurface : WidgetComponent {
  /// How the frame is fitted into the content rect.
  VideoFit fit = VideoFit.contain;
  /// Color of the content rect around the fitted frame.
  ColorF letterbox = black;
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
   */
  string presentedEventName;

  /// Creates a surface showing `queue` (non-null) timed by `clock`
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
  VideoFrameQueue queue() {
    return fQueue;
  }

  /// The media clock.
  MediaClock clock() {
    return fClock;
  }

  /// Pts in microseconds of the shown frame (0 before the first one).
  long shownPtsUs() const {
    return fShownPtsUs;
  }

  /// Luma width of the shown frame (0 before the first one).
  int videoWidth() const {
    return fVideoWidth;
  }

  /// Luma height of the shown frame (0 before the first one).
  int videoHeight() const {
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
 * Marks the clock of `w`'s `VideoSurface` as changed (after pause,
 * resume or seek) and schedules a visuals update so the system
 * reschedules. `w` must be non-null and have a `videoSurface`.
 */
void notifyVideoClockChanged(Widget w) {
  assert(w !is null, "widget must not be null");
  assert(w.components.videoSurface !is null, "widget has no VideoSurface");
  w.components.videoSurface.clockChanged();
  w.update(WidgetUpdateScope.visuals);
}

unittest {
  import yguilib.video.clock : SystemClock;

  auto q = new VideoFrameQueue(2);
  auto c = new SystemClock();
  auto s = new VideoSurface(q, c);
  assert(s.queue() is q && s.clock() is c);
  assert(s.fit == VideoFit.contain && s.letterbox == black);
  assert(s.presentedEventName is null);
  assert(!s.hasFrame() && s.shownPtsUs() == 0);
  assert(s.videoWidth() == 0 && s.videoHeight() == 0);
  assert(s.timer == invalidTimerId && !s.hasPending);

  auto w = new Widget(1);
  w.components.videoSurface = s;
  w.dirty = false;
  notifyVideoClockChanged(w);
  assert(s.clockVersion == 1 && s.seenClockVersion == 0);
  assert(w.dirty);
  assert(w.components.nonNullComponentNames() == ["videoSurface"]);
  w.release();
  assert(w.components.videoSurface is null);
}
