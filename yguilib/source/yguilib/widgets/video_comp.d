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
import yguilib.render.render_types : black, brightWhite, ColorF, PointF,
  RectF;
import yguilib.render.video_texture : VideoTexture;
import yguilib.internal.serhelpers : SerIgnore;
import yguilib.style : defaultVideoLetterbox;
import yguilib.theme : ThemeColor;
import yguilib.timers : TimerId, invalidTimerId;
import yguilib.video.clock : MediaClock;
import yguilib.video.frame : VideoFrame;
import yguilib.video.frame_queue : VideoFrameQueue;
import yguilib.widgets.widget : Widget, WidgetComponent, WidgetUpdateScope;

/// Payload sent by `VideoSystem` when a video frame is about to be shown.
struct VideoPresented {
  long ptsUs;
  uint generation;
}

/// How the video is fitted into the widget's content rect.
enum VideoFit {
  contain, /// Whole frame visible, aspect kept, letterbox bars.
  cover,   /// Content rect filled, aspect kept, overflow clipped.
  stretch, /// Content rect filled, aspect ignored.
  zoom,    /// Fixed scale and pan point, see `VideoPlacement`.
}

/// Where the video lies in an area.
struct VideoPlacement {
  VideoFit fit = VideoFit.contain;
  /// Logical units per display pixel (`VideoFit.zoom` only).
  float zoom = 1.0f;
  /**
   * Point of the video, normalized to 0..1, shown at the middle of the area
   * (`VideoFit.zoom` only). Clamped so that no gap opens on an axis where
   * the video overflows the area.
   */
  PointF center = PointF(0.5f, 0.5f);
}

/**
 * Where a video of display size `size` (square pixels) lands in `area`:
 * `contain` fits it inside (letterbox or pillarbox), `cover` fills `area`
 * and overflows it (the caller clips), `stretch` is `area`, `zoom` draws it
 * at `p.zoom` panned to `p.center`, centered on an axis where it fits. A
 * non-positive video size returns `area`.
 */
RectF videoRectFromArea(
  in RectF area, PointF size, in VideoPlacement p
) pure nothrow @nogc @safe {
  if (size.x <= 0 || size.y <= 0 || p.fit == VideoFit.stretch) {
    return area;
  }
  if (p.fit == VideoFit.zoom) {
    const float w = size.x * p.zoom;
    const float h = size.y * p.zoom;
    return RectF(
      area.x + panOffset(area.width, w, p.center.x),
      area.y + panOffset(area.height, h, p.center.y),
      w, h
    );
  }
  const float sx = area.width / size.x;
  const float sy = area.height / size.y;
  const bool byWidth = p.fit == VideoFit.contain ? sx <= sy : sx >= sy;
  const float scale = byWidth ? sx : sy;
  const float w = size.x * scale;
  const float h = size.y * scale;
  return RectF(
    area.x + (area.width - w) * 0.5f, area.y + (area.height - h) * 0.5f,
    w, h
  );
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
 * How one view shows the upright frame of its stream: a part of it, turned,
 * then mirrored, then drawn at `displaySize`.
 */
struct VideoTransform {
  /// Shown part of the upright frame, normalized to 0..1.
  RectF crop = RectF(0.0f, 0.0f, 1.0f, 1.0f);
  /// Clockwise quarter turns applied to the cropped frame.
  int quarterTurns;
  /// Mirrors the turned picture left to right.
  bool flipHorizontal;
  /// Mirrors the turned picture top to bottom.
  bool flipVertical;
  /// Shown size in square pixels; zero derives it from the cropped frame.
  PointF displaySize = PointF(0.0f, 0.0f);

  /// Turns from a stored frame to the shown picture, within 0..3.
  int quarterTurnsFromOrientation(
    in VideoOrientation o
  ) const pure nothrow @nogc @safe {
    return ((o.quarterTurns + quarterTurns) % 4 + 4) % 4;
  }

  /**
   * Shown part of a stored `w` x `h` frame in its pixels. A negative width
   * or height mirrors that axis of the stored frame.
   */
  RectF sourceRectFromFrameSize(
    in VideoOrientation o, int w, int h
  ) const pure nothrow @nogc @safe {
    RectF r = storedCrop((o.quarterTurns % 4 + 4) % 4);
    // An odd total turn swaps the axes a flip of the picture mirrors.
    const bool odd = (quarterTurnsFromOrientation(o) & 1) != 0;
    if (odd ? flipVertical : flipHorizontal) {
      r.x += r.width;
      r.width = -r.width;
    }
    if (odd ? flipHorizontal : flipVertical) {
      r.y += r.height;
      r.height = -r.height;
    }
    return RectF(r.x * w, r.y * h, r.width * w, r.height * h);
  }

  /// Shown size of a stored `w` x `h` frame, in square pixels.
  PointF displaySizeFromFrameSize(
    in VideoOrientation o, int w, int h
  ) const pure nothrow @nogc @safe {
    if (displaySize.x > 0 && displaySize.y > 0) {
      return displaySize;
    }
    const float cw = o.displayWidthFromFrameSize(w, h) * crop.width;
    const float ch = o.displayHeightFromFrameSize(w, h) * crop.height;
    return (quarterTurns & 1) != 0 ? PointF(ch, cw) : PointF(cw, ch);
  }

private:

  /// `crop` in the coordinates of a frame stored `turns` turns back.
  RectF storedCrop(int turns) const pure nothrow @nogc @safe {
    const float right = 1.0f - crop.x - crop.width;
    const float bottom = 1.0f - crop.y - crop.height;
    switch (turns) {
      case 1:
        return RectF(crop.y, right, crop.height, crop.width);
      case 2:
        return RectF(right, bottom, crop.width, crop.height);
      case 3:
        return RectF(bottom, crop.x, crop.height, crop.width);
      default:
        return crop;
    }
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
  /// Scale of `VideoFit.zoom`, see `VideoPlacement.zoom`. After changing it
  /// or `center`, mark the widget for a visuals update.
  float zoom = 1.0f;
  /// Pan point of `VideoFit.zoom`, see `VideoPlacement.center`.
  PointF center = PointF(0.5f, 0.5f);
  /// Part, turn, mirroring and size of the shown frame. Mark the widget for
  /// a visuals update after changing it.
  VideoTransform transform;
  /// Color of the content rect around the fitted frame.
  ThemeColor letterbox = defaultVideoLetterbox;
  /// Color multiplied into the video, e.g. to dim or tint one view.
  ThemeColor tint = brightWhite;
  /**
   * View event sent for each frame about to be shown, with a
   * `VideoPresented` payload (pts in microseconds, frame generation).
   * Null means no event.
   *
   * It is sent when the frame is taken from the queue, and the frame is
   * drawn only after the event was handled: what the controller changes
   * in response is rendered together with the frame. The status fields of
   * the stream (`getShownPtsUs` etc.) still describe the previous frame.
   * A frame may be announced and then replaced by a newer one before it is
   * drawn. A view that was not visible in the last render gets the event
   * while its first frame is drawn.
   *
   * It is a controller-visible view event rather than a callback, since
   * it may be sent from the render phase, where mutating the model or
   * widget tree is unsafe. As a queued view event it
   * reaches the controller's `handleEvent` on the next loop step, so
   * the controller can update its model (timecode label, scrubber
   * position, frame-step state, ignoring stale generations after a
   * seek) and get the normal update and render passes. It follows the
   * controller-stack rules (a modal may consume it), unlike the
   * internal queue wake, a `Kind.widgetSystem` event routed only to
   * `VideoSystem`.
   *
   * Each visible view of a stream with a non-null event id gets its own
   * event for a frame.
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

  /// `fit`, `zoom` and `center` for `videoRectFromArea`.
  VideoPlacement getPlacement() const pure nothrow @nogc @safe {
    return VideoPlacement(fit, zoom, center);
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

// VideoTransform: source rect and size for every turn, with crop and flips.
unittest {
  const VideoOrientation upright;
  VideoTransform t;
  assert(t.sourceRectFromFrameSize(upright, 80, 40) == RectF(0, 0, 80, 40));
  assert(t.displaySizeFromFrameSize(upright, 80, 40) == PointF(80, 40));

  t.crop = RectF(0.125f, 0.25f, 0.5f, 0.25f);
  assert(t.sourceRectFromFrameSize(upright, 80, 40)
    == RectF(10, 10, 40, 10));
  RectF turned(int turns) {
    return t.sourceRectFromFrameSize(VideoOrientation(turns), 80, 40);
  }

  assert(turned(1) == RectF(20, 15, 20, 20));
  assert(turned(2) == RectF(30, 20, 40, 10));
  assert(turned(3) == RectF(40, 5, 20, 20));
  assert(turned(-1) == turned(3));

  // A turn of the view leaves the source part, and swaps the shown sides.
  t.quarterTurns = 1;
  assert(t.quarterTurnsFromOrientation(upright) == 1);
  assert(t.quarterTurnsFromOrientation(VideoOrientation(3)) == 0);
  assert(t.sourceRectFromFrameSize(upright, 80, 40)
    == RectF(10, 10, 40, 10));
  assert(t.displaySizeFromFrameSize(upright, 80, 40) == PointF(10, 40));

  // Flips mirror the shown picture: on a turned one, the other source axis.
  t.flipHorizontal = true;
  assert(t.sourceRectFromFrameSize(upright, 80, 40)
    == RectF(10, 20, 40, -10));
  t.quarterTurns = 0;
  assert(t.sourceRectFromFrameSize(upright, 80, 40)
    == RectF(50, 10, -40, 10));
  t.flipVertical = true;
  assert(t.sourceRectFromFrameSize(upright, 80, 40)
    == RectF(50, 20, -40, -10));

  t.displaySize = PointF(64, 48);
  assert(t.displaySizeFromFrameSize(upright, 80, 40) == PointF(64, 48));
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

private:

float panOffset(
  float area, float video, float center
) pure nothrow @nogc @safe {
  if (video <= area) {
    return (area - video) * 0.5f;
  }
  const float wanted = area * 0.5f - center * video;
  return wanted > 0.0f
    ? 0.0f : (wanted < area - video ? area - video : wanted);
}

// videoRectFromArea: contain letterboxes and pillarboxes, cover fills and
// overflows, stretch and a zero video size return the area.
unittest {
  import std.math : isClose;

  const RectF area = RectF(10, 20, 200, 100);
  RectF fit(float w, float h, VideoFit f) {
    return videoRectFromArea(area, PointF(w, h), VideoPlacement(f));
  }

  // 4:3 into 2:1 contain: pillarbox, height-limited.
  const RectF p = fit(400, 300, VideoFit.contain);
  assert(isClose(p.x, 10 + (200 - 400.0f / 3) / 2) && p.y == 20);
  assert(isClose(p.width, 400.0f / 3) && p.height == 100);
  // 4:1 into 2:1 contain: letterbox, width-limited.
  assert(fit(400, 100, VideoFit.contain) == RectF(10, 45, 200, 50));
  assert(fit(20, 10, VideoFit.contain) == area);
  assert(fit(400, 300, VideoFit.cover) == RectF(10, -5, 200, 150));
  assert(fit(400, 100, VideoFit.cover) == RectF(-90, 20, 400, 100));
  assert(fit(400, 300, VideoFit.stretch) == area);
  assert(fit(0, 300, VideoFit.contain) == area);
  assert(fit(400, 0, VideoFit.cover) == area);
}

// Zoom: centered on the axes that fit, panned and clamped on the others.
unittest {
  const RectF area = RectF(10, 20, 200, 100);
  RectF zoomed(float zoom, float cx, float cy) {
    return videoRectFromArea(
      area, PointF(100, 40),
      VideoPlacement(VideoFit.zoom, zoom, PointF(cx, cy))
    );
  }

  assert(zoomed(1, 0, 1) == RectF(60, 50, 100, 40));
  assert(zoomed(4, 0.5f, 0.5f) == RectF(-90, -10, 400, 160));
  assert(zoomed(4, 0, 0) == RectF(10, 20, 400, 160));
  assert(zoomed(4, 1, 1) == RectF(-190, -40, 400, 160));
  // Only the width overflows.
  assert(zoomed(2.5f, 1, 1) == RectF(-40, 20, 250, 100));
}
