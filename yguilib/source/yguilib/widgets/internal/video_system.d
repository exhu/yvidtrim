/**
 * Frame scheduling and upload for `VideoStream`s shown by `VideoSurface`
 * widgets.
 *
 * `VideoSystem` tracks streams, each with the list of its known view
 * widgets. Per stream it pops due frames from the queue, re-arms a
 * one-shot timer for the next pts while the clock runs, and uploads the
 * pending frame once in the render phase (before `WidgetPainterSystem`
 * draws it in every view). Producer threads reach it only through the
 * queue's `onWake` callback, which posts a `Kind.widgetSystem` event
 * routed directly to this system (see `WidgetSystem.postSystemEvent`);
 * the event names the stream's first view.
 *
 * A frame is announced (`VideoSurface.presentedEvent`) when it is taken
 * from the queue, and its views are marked for update only by a system
 * event posted after the announcement. Controllers have then moved their
 * timecode and the like, and one render shows both.
 */
module yguilib.widgets.internal.video_system;

package(yguilib):

import std.algorithm.mutation : remove;
import std.algorithm.searching : canFind;
import std.typecons : Nullable;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : nullEventId;
import yguilib.render.renderer : Renderer;
import yguilib.timers : invalidTimerId, TimerId, TimerMode;
import yguilib.video.frame : VideoFrame, releaseFrame;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.video_comp : VideoPresented, VideoStream,
  VideoSurface;
import yguilib.widgets.visible : VisibleWidgets;
import yguilib.widgets.widget_view : passViewEvent;
import yguilib.window : Window;

/**
 * Schedules, uploads and announces the frames of `VideoStream`s. Each
 * stream is scheduled, timed and uploaded once, however many
 * `VideoSurface` views show it; its texture and wake callback are
 * released when its last view is forgotten.
 */
final class VideoSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override int getPriority() const nothrow @safe {
    return videoSystemPriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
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
    const ViewPos p = indexOfView(w);
    if (p.found()) {
      removeViewAt(p.stream, p.view);
    }
  }

  /// Consumes the queue wake (`wakeCode`) and reschedules its stream.
  override SystemEventResult handleSystemEvent(
    in AppEvent.SystemData data,
    ref WidgetSystemContext ctx
  ) {
    if (data.code == showCode) {
      foreach (ref k; fKnown) {
        if (k.stream.hasPending) {
          markViews(k);
        }
      }
      return SystemEventResult(true, false);
    }
    if (data.code != wakeCode) {
      return SystemEventResult(false, false);
    }
    // A wake sent before the widget was released finds no entry.
    const ViewPos p = indexOfView(data.widget);
    if (p.found()) {
      fKnown[p.stream].stream.getQueue().clearWakePending();
      schedule(fKnown[p.stream]);
    }
    return SystemEventResult(true, false);
  }

  override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
    foreach (ref k; fKnown) {
      if (k.stream.timer == id) {
        k.stream.timer = invalidTimerId; // one-shot: already gone
        schedule(k);
        return;
      }
    }
  }

  /// Discovers visible surfaces and reschedules on clock changes.
  override void preLayout(ref WidgetSystemContext ctx) {
    pruneDetached();
    discover(ctx.getPreLayoutWidgets());
    foreach (ref k; fKnown) {
      VideoStream s = k.stream;
      if (s.clockVersion != s.seenClockVersion) {
        s.seenClockVersion = s.clockVersion;
        schedule(k);
      }
    }
  }

  /**
   * Presents the pending frame of every stream with a visible view
   * (uploading it once when there is a renderer) and drops the pending
   * frame of streams without one, without uploading.
   */
  override void render(ref WidgetSystemContext ctx) {
    pruneDetached();
    discover(ctx.visibleWidgets);
    foreach (ref k; fKnown) {
      clearKeepingMemory(k.shown);
    }
    foreach (ref vw; ctx.visibleWidgets) {
      const ViewPos p = indexOfView(vw.widget);
      if (p.found()) {
        fKnown[p.stream].shown ~= vw.widget;
      }
    }
    foreach (ref k; fKnown) {
      if (!k.stream.hasPending) {
        continue;
      }
      if (k.shown.length > 0) {
        presentPending(k, ctx.renderer);
      } else {
        dropPending(k.stream);
      }
    }
  }

private:
  /// System event code of the queue wake; consumed by
  /// `handleSystemEvent`.
  enum uint wakeCode = 1;
  /// System event code sent after the announcement of a frame: marks the
  /// views of every pending frame for update. Names no widget, so that it
  /// outlives released views.
  enum uint showCode = 2;

  /// A tracked stream and the view widgets that show it.
  static struct KnownStream {
    VideoStream stream;
    /// Known views; never empty. `views[0]` is named in the wake event.
    Widget[] views;
    /// Views visible in the last render.
    Widget[] shown;
    /// Views already told about the pending frame.
    Widget[] announced;
  }

  /// Position of a view in `fKnown`; both -1 when not found.
  static struct ViewPos {
    ptrdiff_t stream = -1;
    ptrdiff_t view = -1;

    bool found() const {
      return stream >= 0;
    }
  }

  /**
   * Takes the next frame into `pending` and re-arms the timer:
   * a new queue generation takes its first frame at once; otherwise a
   * running clock takes the newest due frame (older ones are dropped).
   *
   * The frame is announced to the views visible in the last render. The
   * views are marked for update after that event was handled, or at once
   * when nobody listens.
   */
  void schedule(ref KnownStream k) {
    if (takeFrame(k.stream)) {
      clearKeepingMemory(k.announced);
      if (announcePending(k)) {
        postSystemEvent(null, showCode);
      } else {
        markViews(k);
      }
    }
    rearmTimer(k.stream);
  }

  static void markViews(ref KnownStream k) {
    foreach (v; k.views) {
      v.update(WidgetUpdateScope.visuals);
    }
  }

  /// Announces the pending frame to every view in `k.shown` that was not
  /// told yet. Returns true if it sent an event.
  bool announcePending(ref KnownStream k) {
    bool sent = false;
    foreach (w; k.shown) {
      VideoSurface s = w.components.videoSurface;
      // A surface that was replaced meanwhile is pruned in the next pass.
      if (s is null || s.getStream() !is k.stream ||
          k.announced.canFind!((a, b) => a is b)(w)) {
        continue;
      }
      if (sendPresented(w, s, k.stream.pending)) {
        k.announced ~= w;
        sent = true;
      }
    }
    return sent;
  }

  static bool takeFrame(VideoStream s) {
    const uint gen = s.getQueue().getGeneration();
    const bool seekTaken = s.hasPending && s.pending.generation == gen;
    Nullable!VideoFrame f;
    if (gen != s.seenGeneration && !seekTaken) {
      f = s.getQueue().popFirst();
    } else if (!s.getClock().getPaused()) {
      f = s.getQueue().popDue(s.getClock().getNowUs());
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
  void rearmTimer(VideoStream s) {
    stopTimer(s.timer);
    if (s.getClock().getPaused()) {
      return;
    }
    const Nullable!long next = s.getQueue().peekNextPts();
    if (next.isNull) {
      return;
    }
    const long mediaDeltaUs = next.get - s.getClock().getNowUs();
    const float r = s.getClock().getRate();
    const float effRate = r > 0.01f ? r : 0.01f;
    const long wallDeltaUs = cast(long)(cast(double)mediaDeltaUs / effRate);
    s.timer = startTimer(timerIntervalMs(wallDeltaUs), TimerMode.oneShot);
  }

  /// `deltaUs` in whole milliseconds, at least 1.
  static uint timerIntervalMs(long deltaUs) pure nothrow @nogc @safe {
    const long ms = deltaUs / 1000;
    if (ms < 1) {
      return 1;
    }
    return ms > uint.max ? uint.max : cast(uint) ms;
  }

  /// Uploads the pending frame once and announces it to the visible views
  /// that `schedule` did not know to be visible.
  void presentPending(ref KnownStream k, Renderer r) {
    announcePending(k);
    VideoStream s = k.stream;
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
  }

  static void clearKeepingMemory(ref Widget[] list) {
    list.length = 0;
    list.assumeSafeAppend();
  }

  /// Returns false when `s` has no event or there is no host.
  bool sendPresented(Widget w, VideoSurface s, in VideoFrame f) {
    if (s.presentedEvent.isNull || host is null) {
      return false;
    }
    auto ev = ViewAppEventBuilder(s.presentedEvent)
      .widget(w)
      .payload(VideoPresented(f.ptsUs, f.generation))
      .build();
    passViewEvent(host, w, ev);
    return true;
  }

  static void dropPending(VideoStream s) {
    s.seenGeneration = s.pending.generation;
    releaseFrame(s.pending);
    s.pending = VideoFrame.init;
    s.hasPending = false;
  }

  /**
   * Starts tracking new views among `widgets`: appends each to its
   * stream's entry, creating and scheduling the entry (and setting the
   * queue wake) for a new stream.
   */
  void discover(VisibleWidgets widgets) {
    foreach (ref vw; widgets) {
      Widget w = vw.widget;
      VideoSurface s = w is null ? null : w.components.videoSurface;
      if (s is null || indexOfView(w).found()) {
        continue;
      }
      const ptrdiff_t i = indexOfStream(s.getStream());
      if (i >= 0) {
        fKnown[i].views ~= w;
        continue;
      }
      debug assertQueueUnshared(s.getStream());
      fKnown ~= KnownStream(s.getStream(), [w]);
      s.getStream().getQueue().onWake(wakeCallback(w));
      schedule(fKnown[$ - 1]);
    }
  }

  /// A queue has a single consumer: no other known stream may use the
  /// queue of `s`.
  void assertQueueUnshared(VideoStream s) {
    foreach (ref k; fKnown) {
      assert(k.stream is s || k.stream.getQueue() !is s.getQueue(),
        "two VideoStreams share one VideoFrameQueue");
    }
  }

  /// Forgets views whose surface was removed or now shows another
  /// stream.
  void pruneDetached() {
    for (size_t i = fKnown.length; i > 0; --i) {
      for (size_t j = fKnown[i - 1].views.length; j > 0; --j) {
        VideoSurface s = fKnown[i - 1].views[j - 1].components.videoSurface;
        if (s !is null && s.getStream() is fKnown[i - 1].stream) {
          continue;
        }
        if (removeViewAt(i - 1, j - 1)) {
          break; // stream forgotten; entry i - 1 is now another one
        }
      }
    }
  }

  /**
   * Removes view `vi` of stream entry `si`. The last view forgets the
   * stream (returns true). When the view named in the wake callback
   * goes, the wake is re-pointed at the new first view and the stream
   * rescheduled, since a wake already posted for the old view would be
   * ignored.
   */
  bool removeViewAt(size_t si, size_t vi) {
    Widget[] views = fKnown[si].views;
    if (views.length == 1) {
      forgetStreamAt(si);
      return true;
    }
    Widget removed = views[vi];
    fKnown[si].views = views[0 .. vi] ~ views[vi + 1 .. $];
    fKnown[si].shown = fKnown[si].shown.remove!(v => v is removed);
    fKnown[si].announced = fKnown[si].announced.remove!(v => v is removed);
    if (vi == 0) {
      VideoStream s = fKnown[si].stream;
      s.getQueue().onWake(wakeCallback(fKnown[si].views[0]));
      s.getQueue().clearWakePending();
      schedule(fKnown[si]);
    }
    return false;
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
  /// wake callback and removes stream entry `i`.
  void forgetStreamAt(size_t i) {
    VideoStream s = fKnown[i].stream;
    stopTimer(s.timer);
    if (s.tex !is null) {
      s.tex.destroy();
      s.tex = null;
    }
    if (s.hasPending) {
      releaseFrame(s.pending);
      s.hasPending = false;
    }
    s.getQueue().onWake(null);
    fKnown[i] = fKnown[$ - 1];
    fKnown = fKnown[0 .. $ - 1];
    fKnown.assumeSafeAppend();
  }

  void forgetAll() {
    while (fKnown.length > 0) {
      forgetStreamAt(fKnown.length - 1);
    }
  }

  ptrdiff_t indexOfStream(const VideoStream s) const {
    foreach (i, ref k; fKnown) {
      if (k.stream is s) {
        return i;
      }
    }
    return -1;
  }

  /// Stream and view index of `w` (null allowed: not found).
  ViewPos indexOfView(const Widget w) const {
    if (w is null) {
      return ViewPos.init;
    }
    foreach (i, ref k; fKnown) {
      foreach (j, v; k.views) {
        if (v is w) {
          return ViewPos(i, j);
        }
      }
    }
    return ViewPos.init;
  }

  KnownStream[] fKnown;
}

version (unittest) {
  import core.time : Duration;
  import yguilib.render.render_types : ColorF, RectF;
  import yguilib.video.clock : MediaClock;
  import yguilib.video.frame_queue : VideoFrameQueue;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.widgets.visible : VisibleWidget;
  import yguilib.widgets.video_comp : VideoFit,
    notifyVideoClockChanged;

  private:
  /// Test clock with a settable time, rate, and pause state.
  final class FakeClock : MediaClock {
    long now;
    bool frozen = true;
    float fRate = 1.0f;

    override long getNowUs() {
      return now;
    }

    override bool getPaused() {
      return frozen;
    }

    override float getRate() {
      return fRate;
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
    f.generation = q.getGeneration();
    f.width = 4;
    f.height = 2;
    f.release = &countRelease;
    assert(q.push(f, Duration.zero) == VideoFrameQueue.PushResult.accepted);
  }

  /**
   * A headless `VideoSystem` with one visible video widget `w` and,
   * after `addMirror`, a second view `mirror` of the same stream.
   */
  final class VideoRig {
    TimerHost host;
    VideoSystem sys;
    FakeClock clock;
    VideoFrameQueue queue;
    Widget w;
    bool visible = true;
    /// Second view of the stream; null until `addMirror`.
    Widget mirror;
    bool mirrorVisible = true;
    /// Widget the next wake event must name.
    Widget wakeWidget;

    this() {
      host = new TimerHost();
      sys = new VideoSystem();
      sys.onRegister(host);
      clock = new FakeClock();
      queue = new VideoFrameQueue(8);
      w = new Widget(1);
      w.rect = RectF(0, 0, 160, 90);
      w.components.videoSurface = new VideoSurface(
        new VideoStream(queue, clock)
      );
      wakeWidget = w;
    }

    VideoSurface getSurface() {
      return w.components.videoSurface;
    }

    VideoStream getStream() {
      return getSurface().getStream();
    }

    /// Adds `mirror`, a second view of `getStream()`.
    void addMirror() {
      mirror = new Widget(2);
      mirror.rect = RectF(0, 100, 80, 45);
      mirror.components.videoSurface = new VideoSurface(getStream());
    }

    VideoSurface getMirrorSurface() {
      return mirror.components.videoSurface;
    }

    WidgetSystemContext getContext() {
      WidgetSystemContext ctx;
      ctx.host = host;
      ctx.root = w;
      if (visible) {
        ctx.visibleWidgets ~= VisibleWidget(w, w.rect);
      }
      if (mirror !is null && mirrorVisible) {
        ctx.visibleWidgets ~= VisibleWidget(mirror, mirror.rect);
      }
      return ctx;
    }

    void preLayout() {
      auto ctx = getContext();
      sys.preLayout(ctx);
    }

    void render() {
      auto ctx = getContext();
      sys.render(ctx);
    }

    void fireTimer() {
      auto ctx = getContext();
      sys.onTimer(ctx, getStream().timer, 0.0f);
    }

    /// Dispatches the last sent event, which must be the wake.
    void deliverWake() {
      assert(host.sentEvents.length > 0);
      const AppEvent ev = host.sentEvents[$ - 1];
      assert(ev.getKind() == AppEvent.Kind.widgetSystem);
      assert(ev.getSystem().target is sys);
      assert(ev.getSystem().widget is wakeWidget);
      assert(ev.getSystem().code == VideoSystem.wakeCode);
      host.sentEvents = host.sentEvents[0 .. $ - 1];
      auto ctx = getContext();
      assert(sys.handleSystemEvent(ev.getSystem(), ctx).consumed);
    }

    /// Dispatches the last sent event, which must follow an announcement.
    void deliverShow() {
      assert(host.sentEvents.length > 1);
      const AppEvent ev = host.sentEvents[$ - 1];
      assert(ev.getKind() == AppEvent.Kind.widgetSystem);
      assert(ev.getSystem().code == VideoSystem.showCode);
      host.sentEvents = host.sentEvents[0 .. $ - 1];
      auto ctx = getContext();
      assert(sys.handleSystemEvent(ev.getSystem(), ctx).consumed);
    }
  }
}

// Registered as a built-in system; priority and phases.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  assert(ui.getSystemPipeline().findSystem!VideoSystem() !is null);
  auto sys = new VideoSystem();
  assert(sys.getPriority() == WidgetSystem.videoSystemPriority);
  assert(sys.getPhases() == (SystemPhase.preLayout | SystemPhase.render));
}

// Paused: the first frame and the first frame of a new generation are
// taken regardless of pts; no timer starts.
unittest {
  auto rig = new VideoRig();
  rig.preLayout();
  assert(rig.queue.onWake() !is null);
  pushFrame(rig.queue, 100);
  rig.deliverWake();
  assert(rig.getStream().hasPending && rig.getStream().pending.ptsUs == 100);
  rig.render();
  assert(rig.getStream().getShownPtsUs() == 100);
  assert(rig.getStream().seenGeneration == 0);

  // Same generation while paused: nothing is taken, even when due.
  rig.clock.now = 300;
  pushFrame(rig.queue, 200);
  rig.deliverWake();
  notifyVideoClockChanged(rig.w);
  rig.preLayout();
  assert(!rig.getStream().hasPending);

  // Seek: flush + push takes the far-future frame at once.
  const uint gen = rig.queue.flush();
  pushFrame(rig.queue, 5_000_000);
  rig.deliverWake();
  assert(rig.getStream().hasPending);
  assert(rig.getStream().pending.ptsUs == 5_000_000);
  // A second reschedule before render keeps the seek frame.
  pushFrame(rig.queue, 5_040_000);
  rig.getStream().clockChanged();
  rig.preLayout();
  assert(rig.getStream().pending.ptsUs == 5_000_000);
  rig.render();
  assert(rig.getStream().getShownPtsUs() == 5_000_000);
  assert(rig.getStream().seenGeneration == gen);
  assert(rig.host.intervals.length == 0);
  assert(rig.getStream().timer == invalidTimerId);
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
  assert(rig.getStream().pending.ptsUs == 1000);
  assert(rig.host.intervals == [20]);
  assert(rig.getStream().timer == 1);
  rig.render();

  rig.clock.now = 21_500;
  rig.fireTimer();
  assert(rig.getStream().pending.ptsUs == 21_000);
  assert(rig.host.intervals == [20, 19]);
  rig.render();

  rig.clock.now = 40_500;
  rig.fireTimer();
  assert(!rig.getStream().hasPending);
  assert(rig.host.intervals == [20, 19, 1]);

  // Pause: the clock change stops the timer and starts none.
  const TimerId active = rig.getStream().timer;
  rig.clock.frozen = true;
  notifyVideoClockChanged(rig.w);
  rig.preLayout();
  assert(rig.host.stopped == [active]);
  assert(rig.getStream().timer == invalidTimerId);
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
  assert(!rig.getStream().hasPending);
  assert(rig.host.intervals == [1]);
  rig.clock.now = 2000;
  rig.fireTimer();
  assert(rig.getStream().pending.ptsUs == 2000);

  // Other system event codes pass through.
  auto ctx = rig.getContext();
  const auto other = AppEvent.SystemData(
    rig.sys, rig.w, VideoSystem.showCode + 1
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
  assert(rig.getStream().pending.ptsUs == 30);
  assert(releases == before + 2);
  rig.render(); // no renderer: released without upload
  assert(releases == before + 3);
  assert(rig.getStream().getShownPtsUs() == 30);

  rig.clock.now = 100;
  pushFrame(rig.queue, 50);
  rig.deliverWake();
  rig.visible = false;
  rig.render();
  assert(releases == before + 4);
  assert(!rig.getStream().hasPending);
  assert(rig.getStream().getShownPtsUs() == 30);
}

// The presented event carries [pts, generation].
unittest {
  auto rig = new VideoRig();
  rig.getSurface().presentedEvent = rig.host.evId("framePresented");
  rig.preLayout();
  const uint gen = rig.queue.flush();
  pushFrame(rig.queue, 777_000);
  rig.deliverWake();
  rig.render();
  assert(rig.host.sentEvents.length == 1);
  const AppEvent ev = rig.host.sentEvents[0];
  assert(ev.getView().id == rig.host.evId("framePresented"));
  assert(ev.getView().widget is rig.w);
  const p = ev.getView().payload.get!VideoPresented();
  assert(p.ptsUs == 777_000);
  assert(p.generation == gen);
}

// Releasing the widget releases pending, stops the timer, clears onWake.
unittest {
  auto rig = new VideoRig();
  rig.clock.frozen = false;
  pushFrame(rig.queue, 0);
  pushFrame(rig.queue, 40_000);
  rig.preLayout();
  assert(rig.getStream().hasPending);
  const TimerId active = rig.getStream().timer;
  assert(active != invalidTimerId);
  const int before = releases;
  VideoStream s = rig.getStream();
  rig.sys.onWidgetReleased(rig.w);
  assert(releases == before + 1);
  assert(!s.hasPending);
  assert(rig.host.stopped == [active]);
  assert(s.timer == invalidTimerId);
  assert(rig.queue.onWake() is null);

  // A stale wake for the forgotten widget is consumed and ignored.
  auto ctx = rig.getContext();
  ctx.visibleWidgets = null;
  const AppEvent wake = AppEvent.widgetSystemEvent(
    AppEvent.SystemData(rig.sys, rig.w, VideoSystem.wakeCode)
  );
  assert(wake.getSystem().target is rig.sys);
  assert(rig.sys.handleSystemEvent(wake.getSystem(), ctx).consumed);
  assert(!s.hasPending);
}

// Two views of one stream: one wake, one pop, one release after render,
// the same shown pts and a single timer.
unittest {
  auto rig = new VideoRig();
  rig.addMirror();
  rig.clock.frozen = false;
  rig.clock.now = 1000;
  rig.preLayout();
  assert(rig.sys.fKnown.length == 1);
  assert(rig.sys.fKnown[0].views == [rig.w, rig.mirror]);
  assert(rig.getSurface().getStream() is rig.getMirrorSurface().getStream());

  const int before = releases;
  pushFrame(rig.queue, 1000);
  pushFrame(rig.queue, 41_000);
  assert(rig.host.sentEvents.length == 1); // one wake
  rig.deliverWake();
  assert(rig.getStream().pending.ptsUs == 1000);
  assert(rig.queue.length() == 1); // one pop
  assert(rig.host.intervals == [40]); // one timer
  rig.render();
  assert(releases == before + 1);
  assert(rig.getSurface().getStream().getShownPtsUs() == 1000);
  assert(rig.getMirrorSurface().getStream().getShownPtsUs() == 1000);

  rig.clock.now = 41_000;
  rig.fireTimer();
  rig.render();
  assert(releases == before + 2);
  assert(rig.getMirrorSurface().getStream().getShownPtsUs() == 41_000);
  assert(rig.host.intervals == [40]);
}

// Seek with two views: after flush + push both show the seek frame and
// both widgets are marked for update.
unittest {
  auto rig = new VideoRig();
  rig.addMirror();
  rig.preLayout();
  pushFrame(rig.queue, 100);
  rig.deliverWake();
  rig.render();

  const uint gen = rig.queue.flush();
  pushFrame(rig.queue, 5_000_000);
  rig.w.setDirty(false);
  rig.mirror.setDirty(false);
  rig.deliverWake();
  assert(rig.w.getDirty() && rig.mirror.getDirty());
  rig.render();
  assert(rig.getSurface().getStream().getShownPtsUs() == 5_000_000);
  assert(rig.getMirrorSurface().getStream().getShownPtsUs() == 5_000_000);
  assert(rig.getStream().seenGeneration == gen);
}

// Releasing one view keeps the stream, pending frame, timer and onWake
// (re-pointed at the remaining view); releasing the last clears all.
unittest {
  auto rig = new VideoRig();
  rig.addMirror();
  rig.clock.frozen = false;
  pushFrame(rig.queue, 0);
  pushFrame(rig.queue, 40_000);
  rig.preLayout();
  VideoStream s = rig.getStream();
  assert(s.hasPending && s.timer != invalidTimerId);
  const int before = releases;

  // The view named in the wake goes: the wake is re-pointed and the
  // stream rescheduled (the timer re-armed).
  rig.sys.onWidgetReleased(rig.w);
  rig.visible = false;
  rig.wakeWidget = rig.mirror;
  assert(rig.sys.fKnown.length == 1);
  assert(rig.sys.fKnown[0].views == [rig.mirror]);
  assert(releases == before);
  assert(s.hasPending && s.timer != invalidTimerId);
  assert(rig.host.intervals.length == 2);
  assert(rig.queue.onWake() !is null);
  rig.queue.onWake()();
  rig.deliverWake();

  // A stale wake for the released view is consumed and ignored.
  auto ctx = rig.getContext();
  const AppEvent stale = AppEvent.widgetSystemEvent(
    AppEvent.SystemData(rig.sys, rig.w, VideoSystem.wakeCode)
  );
  assert(rig.sys.handleSystemEvent(stale.getSystem(), ctx).consumed);

  // The last view goes: everything is released.
  const TimerId active = s.timer;
  rig.sys.onWidgetReleased(rig.mirror);
  assert(rig.sys.fKnown.length == 0);
  assert(releases == before + 1);
  assert(!s.hasPending && s.timer == invalidTimerId);
  assert(rig.host.stopped[$ - 1] == active);
  assert(rig.queue.onWake() is null);
}

// Releasing a view not named in the wake neither re-points nor
// reschedules; a detached surface is pruned the same way.
unittest {
  auto rig = new VideoRig();
  rig.addMirror();
  rig.clock.frozen = false;
  pushFrame(rig.queue, 0);
  pushFrame(rig.queue, 40_000);
  rig.preLayout();
  assert(rig.host.intervals == [40]);
  rig.mirror.components.videoSurface = null;
  rig.mirror = null;
  rig.preLayout();
  assert(rig.sys.fKnown.length == 1);
  assert(rig.sys.fKnown[0].views == [rig.w]);
  assert(rig.host.intervals == [40]);
  assert(rig.queue.onWake() !is null);
}

// The presented event is sent once per visible view with a non-null
// name.
unittest {
  auto rig = new VideoRig();
  rig.addMirror();
  rig.getSurface().presentedEvent = rig.host.evId("framePresented");
  rig.getMirrorSurface().presentedEvent = rig.host.evId("mirrorPresented");
  rig.preLayout();
  pushFrame(rig.queue, 100);
  rig.deliverWake();
  rig.render();
  assert(rig.host.sentEvents.length == 2);
  assert(rig.host.sentEvents[0].getView().id
    == rig.host.evId("framePresented"));
  assert(rig.host.sentEvents[0].getView().widget is rig.w);
  assert(rig.host.sentEvents[1].getView().id
    == rig.host.evId("mirrorPresented"));
  assert(rig.host.sentEvents[1].getView().widget is rig.mirror);
  assert(
    rig.host.sentEvents[1].getView().payload.get!VideoPresented().ptsUs == 100
  );
  rig.host.sentEvents = null;

  // A null name sends nothing for that view.
  rig.getMirrorSurface().presentedEvent = nullEventId;
  const uint gen = rig.queue.flush();
  pushFrame(rig.queue, 200);
  rig.deliverWake();
  rig.deliverShow();
  rig.render();
  assert(rig.host.sentEvents.length == 1);
  assert(rig.host.sentEvents[0].getView().widget is rig.w);
  assert(
    rig.host.sentEvents[0].getView().payload.get!VideoPresented().generation
      == gen
  );
  rig.host.sentEvents = null;

  // A hidden view gets no event.
  rig.getMirrorSurface().presentedEvent = rig.host.evId("mirrorPresented");
  rig.visible = false;
  rig.render();
  rig.queue.flush();
  pushFrame(rig.queue, 300);
  rig.deliverWake();
  rig.deliverShow();
  rig.render();
  assert(rig.host.sentEvents.length == 1);
  assert(rig.host.sentEvents[0].getView().widget is rig.mirror);
}

// A frame is announced when it is taken; its view is marked for update only
// by the event posted after the announcement, and rendering announces
// nothing again.
unittest {
  auto rig = new VideoRig();
  rig.getSurface().presentedEvent = rig.host.evId("framePresented");
  rig.preLayout();
  pushFrame(rig.queue, 100);
  rig.deliverWake();
  // Not rendered yet, so not known to be visible: marked at once.
  assert(rig.host.sentEvents.length == 0 && rig.w.getDirty());
  rig.render();
  assert(rig.host.sentEvents.length == 1);
  rig.host.sentEvents = null;

  rig.clock.frozen = false;
  rig.clock.now = 200;
  rig.w.setDirty(false);
  pushFrame(rig.queue, 200);
  rig.deliverWake();
  assert(!rig.w.getDirty());
  assert(rig.host.sentEvents.length == 2);
  const p = rig.host.sentEvents[0].getView().payload.get!VideoPresented();
  assert(p.ptsUs == 200);
  rig.deliverShow();
  assert(rig.w.getDirty());
  rig.render();
  assert(rig.host.sentEvents.length == 1);
  assert(rig.getStream().getShownPtsUs() == 200);
}

// A view shown after the frame was announced gets its event from the render;
// a view released before the frame is shown does not hold the others up.
unittest {
  auto rig = new VideoRig();
  rig.addMirror();
  rig.getSurface().presentedEvent = rig.host.evId("framePresented");
  rig.getMirrorSurface().presentedEvent = rig.host.evId("mirrorPresented");
  rig.preLayout();
  rig.mirrorVisible = false;
  rig.render();
  pushFrame(rig.queue, 100);
  rig.deliverWake();
  rig.deliverShow();
  assert(rig.host.sentEvents.length == 1);
  rig.mirrorVisible = true;
  rig.render();
  assert(rig.host.sentEvents.length == 2);
  assert(rig.host.sentEvents[1].getView().widget is rig.mirror);
  rig.host.sentEvents = null;

  rig.queue.flush();
  pushFrame(rig.queue, 200);
  rig.deliverWake();
  rig.mirror.setDirty(false);
  rig.sys.onWidgetReleased(rig.w);
  rig.visible = false;
  assert(rig.sys.fKnown[0].shown == [rig.mirror]);
  rig.deliverShow();
  assert(rig.mirror.getDirty());
  rig.render();
  assert(rig.getStream().getShownPtsUs() == 200);
}

// One view hidden, the other visible: the frame is still presented.
unittest {
  auto rig = new VideoRig();
  rig.addMirror();
  rig.preLayout();
  rig.visible = false;
  const int before = releases;
  pushFrame(rig.queue, 100);
  rig.deliverWake();
  rig.render();
  assert(releases == before + 1);
  assert(!rig.getStream().hasPending);
  assert(rig.getStream().hasFrame() && rig.getStream().getShownPtsUs() == 100);
  assert(rig.sys.fKnown[0].views.length == 2); // hidden view stays known
}

// Two streams never share a queue (debug builds assert in discover).
debug unittest {
  import core.exception : AssertError;
  import std.exception : assertThrown;

  auto rig = new VideoRig();
  rig.preLayout();
  rig.addMirror();
  rig.mirror.components.videoSurface = new VideoSurface(
    new VideoStream(rig.queue, rig.clock)
  );
  assertThrown!AssertError(rig.preLayout());
  assert(rig.sys.fKnown.length == 1);
}

// GL: painted VideoSurfaces show the I420 frame. The main view (contain)
// has the letterbox color in the pillarbox bars; a second view of the
// same stream (stretch, green tint) at another rect shows the same
// upload.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, nearPixel,
    readAt;
  import yguilib.video.frame : VideoPixelFormat, VideoPlane;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.internal.widget_painter : WidgetPainterSystem;

  auto win = GlTestWindow("test_video_system");
  scope(exit) win.destroy();
  scope(exit) win.endTargets();
  auto r = win.getRenderer();

  auto rig = new VideoRig();
  rig.w.rect = RectF(20, 20, 100, 50);
  rig.getSurface().letterbox = ColorF(1, 0, 0, 1);
  rig.addMirror();
  rig.mirror.rect = RectF(150, 20, 40, 100);
  rig.getMirrorSurface().fit = VideoFit.stretch;
  rig.getMirrorSurface().tint = ColorF(0, 1, 0, 1);
  scope(exit) rig.sys.onWidgetReleased(rig.w);
  scope(exit) rig.sys.onWidgetReleased(rig.mirror);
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
  ).dup;
  widgets ~= collector.collectVisibleWithViewport(
    rig.mirror, 320.0f, 240.0f, false
  );
  WidgetSystemContext ctx;
  ctx.host = rig.host;
  ctx.root = rig.w;
  ctx.renderer = r;
  ctx.visibleWidgets = widgets;
  rig.sys.render(ctx);
  assert(releases == before + 1); // uploaded once and released
  assert(rig.getStream().tex !is null && rig.getStream().tex.hasFrame());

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
  // Mirror 40x100 stretched, white tinted green; blue around it.
  assert(nearPixel(readAt(170, 70), 0, 255, 0, 3));
  assert(nearPixel(readAt(151, 21), 0, 255, 0, 3));
  assert(nearPixel(readAt(188, 118), 0, 255, 0, 3));
  assert(nearPixel(readAt(145, 70), 0, 0, 255, 0));
  assert(nearPixel(readAt(195, 70), 0, 0, 255, 0));

  // Releasing one view keeps the texture and wake for the other.
  rig.sys.onWidgetReleased(rig.w);
  assert(rig.getStream().tex !is null && rig.getStream().tex.hasFrame());
  assert(rig.queue.onWake() !is null);
}

// GL: a view's transform crops, turns and mirrors the frame.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, nearPixel,
    readAt;
  import yguilib.video.frame : VideoPixelFormat, VideoPlane;
  import yguilib.widgets.internal.widget_painter : WidgetPainterSystem;
  import yguilib.widgets.video_comp : VideoTransform;

  auto win = GlTestWindow("test_video_transform");
  scope(exit) win.destroy();
  auto r = win.getRenderer();

  auto rig = new VideoRig();
  rig.w.rect = RectF(20, 20, 100, 100);
  scope(exit) rig.sys.onWidgetReleased(rig.w);
  scope(exit) win.endTargets();

  // 4x4 I420: the left half white, the top right quarter black, the rest
  // gray.
  ubyte[16] luma = [
    235, 235, 16, 16, 235, 235, 16, 16,
    235, 235, 126, 126, 235, 235, 126, 126,
  ];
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
  assert(rig.queue.push(f, Duration.zero) ==
    VideoFrameQueue.PushResult.accepted);
  rig.preLayout();

  auto ctx = rig.getContext();
  ctx.renderer = r;
  rig.sys.render(ctx);
  assert(rig.getStream().tex !is null && rig.getStream().tex.hasFrame());

  // The right half (black over gray), turned cw: gray left, black right.
  VideoTransform t;
  t.crop = RectF(0.5f, 0, 0.5f, 1);
  t.quarterTurns = 1;
  rig.getSurface().transform = t;
  auto painter = new WidgetPainterSystem();
  void paint() {
    r.clearFrame(ColorF(0, 0, 1, 1));
    painter.drawTree(ctx.visibleWidgets, r);
  }

  // The 2x4 part turned is 4x2: rows 45..94 of the 100x100 widget at 20.
  paint();
  assert(nearPixel(readAt(30, 70), 128, 128, 128, 3));
  assert(nearPixel(readAt(110, 70), 0, 0, 0, 3));
  rig.getSurface().transform.flipHorizontal = true;
  paint();
  assert(nearPixel(readAt(30, 70), 0, 0, 0, 3));
  assert(nearPixel(readAt(110, 70), 128, 128, 128, 3));
}

// Playback rate scales the timer interval and clamps non-positive rates.
unittest {
  auto rig = new VideoRig();
  rig.clock.frozen = false;
  rig.clock.now = 1_000;
  rig.clock.fRate = 0.5f;
  pushFrame(rig.queue, 1_000);
  pushFrame(rig.queue, 21_000);
  rig.preLayout();
  rig.render();
  assert(rig.host.intervals == [40]);

  rig.clock.fRate = 4.0f;
  rig.clock.now = 21_000;
  pushFrame(rig.queue, 41_000);
  rig.fireTimer();
  rig.render();
  assert(rig.host.intervals == [40, 5]);

  rig.clock.fRate = 0.0f;
  rig.clock.now = 41_000;
  pushFrame(rig.queue, 51_000);
  rig.fireTimer();
  rig.render();
  assert(rig.host.intervals == [40, 5, 1_000]);
}
