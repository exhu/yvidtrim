/**
 * Frame scheduling and upload for `VideoSurface` widgets.
 *
 * `VideoSystem` pops due frames from each surface's queue, re-arms a
 * one-shot timer for the next pts while the clock runs, and uploads the
 * pending frame in the render phase (before `WidgetPainterSystem` draws
 * it). Producer threads reach it only through the queue's `onWake`
 * callback, which posts a `Kind.widgetSystem` event routed directly to
 * this system (see `WidgetSystem.postSystemEvent`).
 */
module yguilib.widget.internal.video_system;

package(yguilib):

import std.typecons : Nullable;
import yguilib.events : AppEvent;
import yguilib.events.builder : ViewAppEventBuilder;
import yguilib.render : Renderer;
import yguilib.timercontrol : TimerId, invalidTimerId;
import yguilib.timers : TimerMode;
import yguilib.video.frame : VideoFrame, releaseFrame;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widget.video_components : VideoSurface;
import yguilib.widget.visible : VisibleWidgets;
import yguilib.widget.widget_view : passViewEvent;
import yguilib.window : Window;

/// Schedules, uploads and announces the frames of `VideoSurface`s.
final class VideoSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override @property int priority() const nothrow @safe {
    return videoSystemPriority;
  }

  override @property SystemPhase phases() const nothrow @safe {
    return SystemPhase.preLayout | SystemPhase.render;
  }

  override void onUnregister() {
    forgetAll();
    super.onUnregister();
  }

  override void onWindowClosed(Window window) {
    forgetAll();
  }

  override void onWidgetReleased(Widget w) {
    const ptrdiff_t i = indexOfWidget(w);
    if (i >= 0) {
      forgetAt(i);
    }
  }

  /// Consumes the queue wake (`wakeCode`) and reschedules its surface.
  override SystemEventResult handleSystemEvent(
    in AppEvent.SystemData data,
    ref WidgetSystemContext ctx
  ) {
    if (data.code != wakeCode) {
      return SystemEventResult(false, false);
    }
    // A wake sent before the widget was released finds no entry.
    const ptrdiff_t i = indexOfWidget(data.widget);
    if (i >= 0) {
      fKnown[i].surface.queue().clearWakePending();
      schedule(fKnown[i]);
    }
    return SystemEventResult(true, false);
  }

  override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
    foreach (ref k; fKnown) {
      if (k.surface.timer == id) {
        k.surface.timer = invalidTimerId; // one-shot: already gone
        schedule(k);
        return;
      }
    }
  }

  /// Discovers visible surfaces and reschedules on clock changes.
  override void preLayout(ref WidgetSystemContext ctx) {
    pruneDetached();
    discover(ctx.visibleWidgets);
    foreach (ref k; fKnown) {
      VideoSurface s = k.surface;
      if (s.clockVersion != s.seenClockVersion) {
        s.seenClockVersion = s.clockVersion;
        schedule(k);
      }
    }
  }

  /**
   * Presents the pending frame of every visible surface (uploading it
   * when there is a renderer) and drops the pending frame of hidden
   * ones without uploading.
   */
  override void render(ref WidgetSystemContext ctx) {
    pruneDetached();
    discover(ctx.visibleWidgets);
    ++fRenderPass;
    foreach (ref vw; ctx.visibleWidgets) {
      if (vw.widget is null || vw.widget.components.videoSurface is null) {
        continue;
      }
      const ptrdiff_t i = indexOfWidget(vw.widget);
      if (i < 0) {
        continue;
      }
      fKnown[i].renderPass = fRenderPass;
      if (fKnown[i].surface.hasPending) {
        presentPending(fKnown[i], ctx.renderer);
      }
    }
    foreach (ref k; fKnown) {
      if (k.renderPass != fRenderPass && k.surface.hasPending) {
        dropPending(k.surface);
      }
    }
  }

private:
  /// System event code of the queue wake; consumed by
  /// `handleSystemEvent`.
  enum uint wakeCode = 1;

  /// A tracked widget and the surface the system set up.
  static struct KnownSurface {
    Widget widget;
    VideoSurface surface;
    /// `fRenderPass` of the last render that saw the widget visible.
    uint renderPass;
  }

  /**
   * Takes the next frame into `pending` and re-arms the timer:
   * a new queue generation takes its first frame at once; otherwise a
   * running clock takes the newest due frame (older ones are dropped).
   */
  void schedule(ref KnownSurface k) {
    if (takeFrame(k.surface)) {
      k.widget.update(WidgetUpdateScope.visuals);
    }
    rearmTimer(k.surface);
  }

  static bool takeFrame(VideoSurface s) {
    const uint gen = s.queue().generation();
    const bool seekTaken = s.hasPending && s.pending.generation == gen;
    Nullable!VideoFrame f;
    if (gen != s.seenGeneration && !seekTaken) {
      f = s.queue().popFirst();
    } else if (!s.clock().paused()) {
      f = s.queue().popDue(s.clock().nowUs());
    }
    if (f.isNull) {
      return false;
    }
    if (s.hasPending) {
      releaseFrame(s.pending);
    }
    s.pending = f.get;
    s.hasPending = true;
    return true;
  }

  /// One-shot timer for the head pts while running; none when paused or
  /// empty (the queue's wake reschedules).
  void rearmTimer(VideoSurface s) {
    stopTimer(s.timer);
    if (s.clock().paused()) {
      return;
    }
    const Nullable!long next = s.queue().peekNextPts();
    if (next.isNull) {
      return;
    }
    const long deltaUs = next.get - s.clock().nowUs();
    s.timer = startTimer(timerIntervalMs(deltaUs), TimerMode.oneShot);
  }

  /// `deltaUs` in whole milliseconds, at least 1.
  static uint timerIntervalMs(long deltaUs) pure nothrow @nogc @safe {
    const long ms = deltaUs / 1000;
    if (ms < 1) {
      return 1;
    }
    return ms > uint.max ? uint.max : cast(uint) ms;
  }

  void presentPending(ref KnownSurface k, Renderer r) {
    VideoSurface s = k.surface;
    VideoFrame f = s.pending;
    s.pending = VideoFrame.init;
    s.hasPending = false;
    s.seenGeneration = f.generation;
    s.fShownPtsUs = f.ptsUs;
    s.fVideoWidth = f.width;
    s.fVideoHeight = f.height;
    s.fHasFrame = true;
    if (s.tex is null && r !is null) {
      s.tex = r.createVideoTexture();
    }
    if (s.tex !is null) {
      s.tex.present(f);
    } else {
      releaseFrame(f);
    }
    sendPresented(k.widget, s, f);
  }

  void sendPresented(Widget w, VideoSurface s, in VideoFrame f) {
    if (s.presentedEventName is null || host is null) {
      return;
    }
    ulong[AppEvent.ViewData.valueSize] val;
    val[0] = cast(ulong) f.ptsUs;
    val[1] = f.generation;
    auto ev = ViewAppEventBuilder(s.presentedEventName)
      .widget(w)
      .valueArray(val)
      .build();
    passViewEvent(host, w, ev);
  }

  static void dropPending(VideoSurface s) {
    s.seenGeneration = s.pending.generation;
    releaseFrame(s.pending);
    s.pending = VideoFrame.init;
    s.hasPending = false;
  }

  /// Starts tracking new surfaces among `widgets` and schedules them.
  void discover(VisibleWidgets widgets) {
    foreach (ref vw; widgets) {
      Widget w = vw.widget;
      VideoSurface s = w is null ? null : w.components.videoSurface;
      if (s is null || indexOfWidget(w) >= 0) {
        continue;
      }
      fKnown ~= KnownSurface(w, s, 0);
      s.queue().onWake(wakeCallback(w));
      schedule(fKnown[$ - 1]);
    }
  }

  /// Forgets widgets whose surface was removed or replaced.
  void pruneDetached() {
    for (size_t i = fKnown.length; i > 0; --i) {
      const KnownSurface k = fKnown[i - 1];
      if (k.widget.components.videoSurface !is k.surface) {
        forgetAt(i - 1);
      }
    }
  }

  /**
   * Wake callback for the producer thread: posts the prebuilt
   * `Kind.widgetSystem` wake for `w` through the host captured on the
   * main thread (thread-safe). Null without a host.
   *
   * Runs on the producer thread, inside `VideoFrameQueue.push`, when the
   * queue was empty. `sendAppEvent` is the
   * only allowed path across threads and also wakes a main loop blocked
   * in `waitForEventsIfIdle`. The event is routed directly to this
   * system, so controllers (including modals) never see or block it.
   */
  void delegate() nothrow wakeCallback(Widget w) {
    // Captured here on the main thread: `host` is not read on the
    // producer thread, where `onUnregister` could race with it.
    WidgetSystemHost h = host;
    if (h is null) {
      return null;
    }
    const AppEvent wake = AppEvent.widgetSystemEvent(
      AppEvent.SystemData(this, w, wakeCode)
    );
    return () nothrow {
      try {
        h.sendAppEvent(wake);
      } catch (Exception e) {
        // A lost wake only delays the frame until the next reschedule.
      }
    };
  }

  /// Stops the timer, frees the texture and pending frame, clears the
  /// wake callback and removes entry `i`.
  void forgetAt(size_t i) {
    VideoSurface s = fKnown[i].surface;
    stopTimer(s.timer);
    if (s.tex !is null) {
      s.tex.destroy();
      s.tex = null;
    }
    if (s.hasPending) {
      releaseFrame(s.pending);
      s.hasPending = false;
    }
    s.queue().onWake(null);
    fKnown[i] = fKnown[$ - 1];
    fKnown = fKnown[0 .. $ - 1];
    fKnown.assumeSafeAppend();
  }

  void forgetAll() {
    while (fKnown.length > 0) {
      forgetAt(fKnown.length - 1);
    }
  }

  ptrdiff_t indexOfWidget(const Widget w) const {
    if (w is null) {
      return -1;
    }
    foreach (i, ref k; fKnown) {
      if (k.widget is w) {
        return i;
      }
    }
    return -1;
  }

  KnownSurface[] fKnown;
  uint fRenderPass;
}

version (unittest) {
  import core.time : Duration;
  import yguilib.render.render_types : ColorF, RectF;
  import yguilib.video.clock : MediaClock;
  import yguilib.video.frame_queue : VideoFrameQueue;
  import yguilib.widget.test_fixture : MockWidgetSystemHost;
  import yguilib.widget.visible : VisibleWidget;
  import yguilib.widget.video_components : notifyVideoClockChanged;

  private:
  /// Test clock with a settable time and pause state.
  final class FakeClock : MediaClock {
    long now;
    bool frozen = true;

    override long nowUs() {
      return now;
    }

    override bool paused() {
      return frozen;
    }
  }

  /// Mock host that hands out timer ids and records intervals and stops.
  final class TimerHost : MockWidgetSystemHost {
    uint[] intervals;
    TimerId[] stopped;
    TimerId nextTimer = 1;

    override TimerId startSystemTimer(
      WidgetSystem target,
      uint intervalMs,
      TimerMode mode
    ) {
      assert(mode == TimerMode.oneShot);
      intervals ~= intervalMs;
      return nextTimer++;
    }

    override void stopTimer(TimerId id) {
      stopped ~= id;
    }
  }

  /// Calls of `countRelease`.
  int releases;

  void countRelease(void* ctx) nothrow {
    ++releases;
  }

  /// Pushes a pixel-less 4x2 frame at `ptsUs` of the queue's generation.
  void pushFrame(VideoFrameQueue q, long ptsUs) {
    VideoFrame f;
    f.ptsUs = ptsUs;
    f.generation = q.generation();
    f.width = 4;
    f.height = 2;
    f.release = &countRelease;
    assert(q.push(f, Duration.zero) == VideoFrameQueue.PushResult.accepted);
  }

  /// A headless `VideoSystem` with one visible video widget.
  final class VideoRig {
    TimerHost host;
    VideoSystem sys;
    FakeClock clock;
    VideoFrameQueue queue;
    Widget w;
    bool visible = true;

    this() {
      host = new TimerHost();
      sys = new VideoSystem();
      sys.onRegister(host);
      clock = new FakeClock();
      queue = new VideoFrameQueue(8);
      w = new Widget(1);
      w.rect = RectF(0, 0, 160, 90);
      w.components.videoSurface = new VideoSurface(queue, clock);
    }

    VideoSurface surface() {
      return w.components.videoSurface;
    }

    WidgetSystemContext context() {
      WidgetSystemContext ctx;
      ctx.host = host;
      ctx.root = w;
      if (visible) {
        ctx.visibleWidgets = [VisibleWidget(w, w.rect)];
      }
      return ctx;
    }

    void preLayout() {
      auto ctx = context();
      sys.preLayout(ctx);
    }

    void render() {
      auto ctx = context();
      sys.render(ctx);
    }

    void fireTimer() {
      auto ctx = context();
      sys.onTimer(ctx, surface().timer, 0.0f);
    }

    /// Dispatches the last sent event, which must be the wake.
    void deliverWake() {
      assert(host.sentEvents.length > 0);
      const AppEvent ev = host.sentEvents[$ - 1];
      assert(ev.kind == AppEvent.Kind.widgetSystem);
      assert(ev.system.target is sys);
      assert(ev.system.widget is w);
      assert(ev.system.code == VideoSystem.wakeCode);
      host.sentEvents = host.sentEvents[0 .. $ - 1];
      auto ctx = context();
      assert(sys.handleSystemEvent(ev.system, ctx).consumed);
    }
  }
}

// Registered as a built-in system; priority and phases.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  assert(ui.systemPipeline.findSystem!VideoSystem() !is null);
  auto sys = new VideoSystem();
  assert(sys.priority == WidgetSystem.videoSystemPriority);
  assert(sys.phases == (SystemPhase.preLayout | SystemPhase.render));
}

// Paused: the first frame and the first frame of a new generation are
// taken regardless of pts; no timer starts.
unittest {
  auto rig = new VideoRig();
  rig.preLayout();
  assert(rig.queue.onWake() !is null);
  pushFrame(rig.queue, 100);
  rig.deliverWake();
  assert(rig.surface().hasPending && rig.surface().pending.ptsUs == 100);
  rig.render();
  assert(rig.surface().shownPtsUs() == 100);
  assert(rig.surface().seenGeneration == 0);

  // Same generation while paused: nothing is taken, even when due.
  rig.clock.now = 300;
  pushFrame(rig.queue, 200);
  rig.deliverWake();
  notifyVideoClockChanged(rig.w);
  rig.preLayout();
  assert(!rig.surface().hasPending);

  // Seek: flush + push takes the far-future frame at once.
  const uint gen = rig.queue.flush();
  pushFrame(rig.queue, 5_000_000);
  rig.deliverWake();
  assert(rig.surface().hasPending);
  assert(rig.surface().pending.ptsUs == 5_000_000);
  // A second reschedule before render keeps the seek frame.
  pushFrame(rig.queue, 5_040_000);
  rig.surface().clockChanged();
  rig.preLayout();
  assert(rig.surface().pending.ptsUs == 5_000_000);
  rig.render();
  assert(rig.surface().shownPtsUs() == 5_000_000);
  assert(rig.surface().seenGeneration == gen);
  assert(rig.host.intervals.length == 0);
  assert(rig.surface().timer == invalidTimerId);
}

// Running: the timer interval is next pts - now in ms, at least 1.
unittest {
  auto rig = new VideoRig();
  rig.clock.frozen = false;
  rig.clock.now = 1000;
  pushFrame(rig.queue, 1000);
  pushFrame(rig.queue, 21_000);
  pushFrame(rig.queue, 41_000);
  rig.preLayout();
  assert(rig.surface().pending.ptsUs == 1000);
  assert(rig.host.intervals == [20]);
  assert(rig.surface().timer == 1);
  rig.render();

  rig.clock.now = 21_500;
  rig.fireTimer();
  assert(rig.surface().pending.ptsUs == 21_000);
  assert(rig.host.intervals == [20, 19]);
  rig.render();

  rig.clock.now = 40_500;
  rig.fireTimer();
  assert(!rig.surface().hasPending);
  assert(rig.host.intervals == [20, 19, 1]);

  // Pause: the clock change stops the timer and starts none.
  const TimerId active = rig.surface().timer;
  rig.clock.frozen = true;
  notifyVideoClockChanged(rig.w);
  rig.preLayout();
  assert(rig.host.stopped == [active]);
  assert(rig.surface().timer == invalidTimerId);
  assert(rig.host.intervals.length == 3);
}

// Running with an empty queue starts no timer; the wake schedules.
unittest {
  auto rig = new VideoRig();
  rig.clock.frozen = false;
  pushFrame(rig.queue, 0);
  rig.preLayout();
  rig.render();
  assert(rig.host.intervals.length == 0);
  assert(rig.host.sentEvents.length == 0);

  rig.clock.now = 1500;
  pushFrame(rig.queue, 2000);
  rig.deliverWake();
  assert(!rig.surface().hasPending);
  assert(rig.host.intervals == [1]);
  rig.clock.now = 2000;
  rig.fireTimer();
  assert(rig.surface().pending.ptsUs == 2000);

  // Other system event codes pass through.
  auto ctx = rig.context();
  const auto other = AppEvent.SystemData(
    rig.sys, rig.w, VideoSystem.wakeCode + 1
  );
  assert(!rig.sys.handleSystemEvent(other, ctx).consumed);
}

// Late frames are dropped; a hidden surface releases its frame unseen.
unittest {
  auto rig = new VideoRig();
  rig.clock.frozen = false;
  pushFrame(rig.queue, 0);
  rig.preLayout();
  rig.render();
  const int before = releases;
  pushFrame(rig.queue, 10);
  pushFrame(rig.queue, 20);
  pushFrame(rig.queue, 30);
  rig.deliverWake();
  rig.clock.now = 35;
  rig.fireTimer();
  assert(rig.surface().pending.ptsUs == 30);
  assert(releases == before + 2);
  rig.render(); // no renderer: released without upload
  assert(releases == before + 3);
  assert(rig.surface().shownPtsUs() == 30);

  rig.clock.now = 100;
  pushFrame(rig.queue, 50);
  rig.deliverWake();
  rig.visible = false;
  rig.render();
  assert(releases == before + 4);
  assert(!rig.surface().hasPending);
  assert(rig.surface().shownPtsUs() == 30);
}

// The presented event carries [pts, generation].
unittest {
  auto rig = new VideoRig();
  rig.surface().presentedEventName = "framePresented";
  rig.preLayout();
  const uint gen = rig.queue.flush();
  pushFrame(rig.queue, 777_000);
  rig.deliverWake();
  rig.render();
  assert(rig.host.sentEvents.length == 1);
  const AppEvent ev = rig.host.sentEvents[0];
  assert(ev.view.eventName == "framePresented");
  assert(ev.view.widget is rig.w);
  assert(ev.view.value[0] == 777_000);
  assert(ev.view.value[1] == gen);
}

// Releasing the widget releases pending, stops the timer, clears onWake.
unittest {
  auto rig = new VideoRig();
  rig.clock.frozen = false;
  pushFrame(rig.queue, 0);
  pushFrame(rig.queue, 40_000);
  rig.preLayout();
  assert(rig.surface().hasPending);
  const TimerId active = rig.surface().timer;
  assert(active != invalidTimerId);
  const int before = releases;
  VideoSurface s = rig.surface();
  rig.sys.onWidgetReleased(rig.w);
  assert(releases == before + 1);
  assert(!s.hasPending);
  assert(rig.host.stopped == [active]);
  assert(s.timer == invalidTimerId);
  assert(rig.queue.onWake() is null);

  // A stale wake for the forgotten widget is consumed and ignored.
  auto ctx = rig.context();
  ctx.visibleWidgets = null;
  const AppEvent wake = AppEvent.widgetSystemEvent(
    AppEvent.SystemData(rig.sys, rig.w, VideoSystem.wakeCode)
  );
  assert(wake.system.target is rig.sys);
  assert(rig.sys.handleSystemEvent(wake.system, ctx).consumed);
  assert(!s.hasPending);
}

// GL: a painted VideoSurface shows the I420 frame (contain) inside and
// the letterbox color in the pillarbox bars.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, nearPixel,
    readAt;
  import yguilib.video.frame : VideoPixelFormat, VideoPlane;
  import yguilib.widget.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widget.internal.widget_painter : WidgetPainterSystem;

  auto win = GlTestWindow("test_video_system");
  scope(exit) win.destroy();
  scope(exit) win.endTargets();
  auto r = win.renderer();

  auto rig = new VideoRig();
  rig.w.rect = RectF(20, 20, 100, 50);
  rig.surface().letterbox = ColorF(1, 0, 0, 1);
  scope(exit) rig.sys.onWidgetReleased(rig.w);
  scope(exit) win.endTargets();

  // 4x4 white (Y=235, U=V=128, BT.709 limited).
  ubyte[16] luma = 235;
  ubyte[4] cb = 128;
  ubyte[4] cr = 128;
  VideoFrame f;
  f.format = VideoPixelFormat.i420;
  f.width = 4;
  f.height = 4;
  f.planes[0] = VideoPlane(luma.ptr, 4);
  f.planes[1] = VideoPlane(cb.ptr, 2);
  f.planes[2] = VideoPlane(cr.ptr, 2);
  f.release = &countRelease;
  const int before = releases;
  assert(rig.queue.push(f, Duration.zero) ==
    VideoFrameQueue.PushResult.accepted);

  auto collector = new VisibleWidgetsCollector;
  auto widgets = collector.collectVisibleWithViewport(
    rig.w, 320.0f, 240.0f, false
  );
  WidgetSystemContext ctx;
  ctx.host = rig.host;
  ctx.root = rig.w;
  ctx.renderer = r;
  ctx.visibleWidgets = widgets;
  rig.sys.render(ctx);
  assert(releases == before + 1); // uploaded and released
  assert(rig.surface().tex !is null && rig.surface().tex.hasFrame());

  r.clearFrame(ColorF(0, 0, 1, 1));
  auto painter = new WidgetPainterSystem();
  painter.drawTree(widgets, r);
  // Content 100x50, square frame: video at x 45..94, bars at 20..44 and
  // 95..119.
  assert(nearPixel(readAt(70, 45), 255, 255, 255, 3));
  assert(nearPixel(readAt(46, 21), 255, 255, 255, 3));
  assert(nearPixel(readAt(93, 68), 255, 255, 255, 3));
  assert(nearPixel(readAt(30, 45), 255, 0, 0, 0));
  assert(nearPixel(readAt(110, 45), 255, 0, 0, 0));
  assert(nearPixel(readAt(5, 5), 0, 0, 255, 0));
  assert(nearPixel(readAt(70, 80), 0, 0, 255, 0));
}
