/**
 * video_controller.d - Page 12 controller for the video playback showcase.
 *
 * Maps the page's view events onto the guidemo `VideoTransport`
 * (video_transport.d: play/pause, seeks, frame steps, scrubbing and end
 * of stream) and mirrors its state
 * into `VideoPageModel`. The synthetic source and its `VideoProducer` are
 * started on the first activation of the page, so they never run in
 * headless tests. Leaving the page pauses playback.
 */
module guidemo.pages.video_controller;

import guidemo.common : PageControllerParams, isKey, syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, VideoPageModel;
import guidemo.pages.video_page : VideoPage, VideoPageEvents,
  VideoPageTrackers, nextVideoFit;
import guidemo.pages.video_producer : SyntheticFrameSource,
  SyntheticVideoFormat;
import guidemo.pages.video_transport : TransportState, VideoTransport,
  VideoTransportParams;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.controls.scrollbars : ScrollbarModel;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.model : ModelTracker;
import yguilib.video.frame_queue : VideoFrameQueue;
import yguilib.video.producer : VideoProducer;
import yguilib.widgets.video_comp : notifyVideoClockChanged;

/// Parameters for constructing VideoPageController.
alias VideoPageControllerParams =
  PageControllerParams!(VideoPage, VideoPageTrackers);

/// Seek distance of the -5 s / +5 s buttons in microseconds.
enum long videoSeekStepUs = 5_000_000;

/// Controller handling Page 12 transport, scrubbing and presented frames.
final class VideoPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref VideoPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!VideoPageEvents();
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.tracker = ModelTracker!VideoPageModel.from(params.getTrackers().page);
    this.progressTracker = ModelTracker!ScrollbarModel.from(
      params.getTrackers().progress
    );
    this.page = params.page;
    this.queue = params.getTrackers().queue;
    const auto m = tracker.getModel();
    VideoTransportParams tp;
    tp.withQueue(params.getTrackers().queue)
      .withClock(params.getTrackers().clock)
      .withDurationUs(m.durationUs)
      .withFrameDurationUs(1_000_000 / m.fps)
      .withOnClockChanged(() => notifyVideoClockChanged(page.getVideoWidget()));
    this.transport = new VideoTransport(tp);
    syncPageStatus(this.demoTracker, DemoPage.video, page.formatStatus());
  }

  invariant {
    assert(page !is null);
    assert(queue !is null);
    assert(transport !is null);
  }

  /**
   * Stops and joins the producer thread (if started) and closes the
   * queue. Called when the controller is popped, which includes the main
   * loop's exit (`UiSystemImpl.mainEventLoop` pops every controller while
   * the window and GL context are still alive). Idempotent.
   */
  override void onPop() {
    transport.close();
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    if (demoChanged) {
      syncActivation();
    }
    const bool pageChanged = tracker.update();
    const bool progressChanged = progressTracker.update();
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.video,
      page.formatStatus()
    );
    if (statusChanged) {
      demoTracker.update();
      requestUpdate();
    }
    return (demoChanged || pageChanged || progressChanged || statusChanged)
      ? Effects.withView()
      : Effects();
  }

  override void updateView() {
    page.update();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.keyDown
        && isPageActive(demoTracker.getModel(), DemoPage.video)
        && isKey(ev, Keycode.c, Scancode.c)) {
      auto m = tracker.edit();
      m.mirrorFit = nextVideoFit(m.mirrorFit);
      tracker.commit(m);
      return HandleResult.consumedUpdate();
    }
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }
    if (handleTransport(ev.getView().id) || handleStream(ev)) {
      syncModel();
      requestUpdate();
      return HandleResult.consumedUpdate();
    }
    return super.handleEvent(ev);
  }

private:
  /// Handles the transport buttons; returns false for other events.
  bool handleTransport(EventId id) {
    if (id == fEvents.play) {
      transport.togglePlay();
    } else if (id == fEvents.back5) {
      transport.seekBy(-videoSeekStepUs);
    } else if (id == fEvents.fwd5) {
      transport.seekBy(videoSeekStepUs);
    } else if (id == fEvents.frameBack) {
      transport.stepFrames(-1);
    } else if (id == fEvents.frameFwd) {
      transport.stepFrames(1);
    } else {
      return false;
    }
    return true;
  }

  /// Handles scrubbing, presented frames and end of stream.
  bool handleStream(AppEvent ev) {
    if (fEvents.seek.matches(ev)) {
      transport.seekTo(fEvents.seek.payload(ev).offset * 1000);
    } else if (fEvents.drag.matches(ev)) {
      if (fEvents.drag.payload(ev).active) {
        transport.beginDrag();
      } else {
        transport.endDrag();
      }
    } else if (fEvents.presented.matches(ev)) {
      const p = fEvents.presented.payload(ev);
      transport.onPresented(p.ptsUs, p.generation);
    } else if (fEvents.eos.matches(ev)) {
      // The producer pushed the last frame of this generation; the
      // transport pauses once the last frame is shown.
      transport.onEnd(fEvents.eos.payload(ev).generation);
    } else {
      return false;
    }
    return true;
  }

  /// Starts the producer on the first activation; pauses when leaving.
  void syncActivation() {
    const bool active = isPageActive(demoTracker.getModel(), DemoPage.video);
    if (active && transport.getProducer() is null) {
      startProducer();
    } else if (!active && transport.getState().playing) {
      transport.pause();
      syncModel();
    }
  }

  /// Creates the synthetic source and producer and starts the worker at
  /// the model position.
  void startProducer() {
    import yguilib.events.app_event : ViewAppEventBuilder;
    import yguilib.uisystem : UiSystem;

    const auto m = tracker.getModel();
    SyntheticVideoFormat fmt;
    fmt.withFps(m.fps).withDurationUs(m.durationUs);
    auto source = new SyntheticFrameSource(fmt);
    // Runs on the worker thread; sendAppEvent is thread-safe.
    import yguilib.video.frame : VideoEos;

    UiSystem ui = getUiSystem();
    const eosDef = fEvents.eos;
    void onEnd(uint generation, bool failed) nothrow {
      try {
        ui.sendAppEvent(eosDef.make(null, VideoEos(generation)));
      } catch (Exception) {
        // Event queue errors are fatal in practice; keep nothrow.
      }
    }
    auto producer = new VideoProducer(queue, source, &onEnd);
    transport.attachProducer(producer);
    producer.start(m.positionUs);
  }

  /// Copies the transport state into the page and progress models.
  void syncModel() {
    const TransportState s = transport.getState();
    auto m = tracker.edit();
    m.playing = s.playing;
    m.positionUs = s.positionUs;
    m.pendingGeneration = s.pendingGeneration;
    m.dragging = s.dragging;
    m.resumeAfterDrag = s.resumeAfterDrag;
    m.endOfStream = s.endOfStream;
    tracker.commit(m);

    if (!s.dragging) {
      const long ms =
        progressTracker.getModel().clampValue(s.positionUs / 1000);
      if (progressTracker.getModel().value != ms) {
        auto pm = progressTracker.edit();
        pm.value = ms;
        progressTracker.commit(pm);
      }
    }
  }

  const VideoPageEvents fEvents;
  ModelTracker!DemoModel demoTracker;
  ModelTracker!VideoPageModel tracker;
  ModelTracker!ScrollbarModel progressTracker;
  VideoFrameQueue queue;
  VideoPage page;
  VideoTransport transport;
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.render.render_types : RectF;

  auto ui = makeHeadlessUiSystem();
  auto root = WidgetBuilder.make(ui).name("testRoot")
    .rect(RectF(0, 0, 1280, 720)).build();
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto trackers = VideoPageTrackers.make();
  auto page = new VideoPage(ui, root, trackers);
  VideoPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(trackers)
    .withPage(page);
  auto ctrl = new VideoPageController(params);
  scope (exit) ctrl.onPop();
  auto clock = trackers.clock;
  long fakeUs = 0;
  clock.nowUsSource(() => fakeUs);
  const auto m = trackers.page.getModel();

  import yguilib.controls.scrollbars : DragState, ScrollPos;
  import yguilib.video.frame : VideoEos;
  import yguilib.widgets.video_comp : VideoPresented;

  const events = ui.getEvents().set!VideoPageEvents();
  bool sendAction(EventId id) {
    return ctrl.handleEvent(ViewAppEventBuilder(id).build()).consume;
  }

  bool sendEv(AppEvent ev) {
    return ctrl.handleEvent(ev).consume;
  }

  // Play/Pause toggles the clock and `playing`.
  assert(clock.getPaused() && !m.playing);
  assert(sendAction(events.play));
  assert(!clock.getPaused() && m.playing);
  assert(sendAction(events.play));
  assert(clock.getPaused() && !m.playing);

  // +5 s seeks: position, clock and a new pending generation.
  const uint g0 = trackers.queue.getGeneration();
  assert(sendAction(events.fwd5));
  assert(m.positionUs == 5_000_000);
  assert(clock.getNowUs() == 5_000_000);
  assert(m.pendingGeneration == g0 + 1);
  assert(trackers.progress.getModel().value == 5_000);
  assert(sendAction(events.back5));
  assert(m.positionUs == 0);
  assert(trackers.progress.getModel().value == 0);
  assert(sendAction(events.back5));
  assert(m.positionUs == 0, "clamped at 0");

  // A frame step pauses and moves by one frame (40 ms at 25 fps).
  assert(sendAction(events.play));
  assert(sendAction(events.frameFwd));
  assert(clock.getPaused() && !m.playing);
  assert(m.positionUs == 40_000);
  assert(clock.getNowUs() == 40_000);
  assert(trackers.progress.getModel().value == 40);
  assert(sendAction(events.frameBack));
  assert(m.positionUs == 0);
  assert(trackers.progress.getModel().value == 0);
  const uint gStep = m.pendingGeneration;
  assert(gStep == trackers.queue.getGeneration());

  // Scrollbar seek is in milliseconds.
  assert(sendEv(events.seek.make(null, ScrollPos(12_000))));
  assert(m.positionUs == 12_000_000);
  assert(trackers.progress.getModel().value == 12_000);

  // Drag start pauses a playing clock; drag end resumes it and syncs
  // progress when clamped or mismatched.
  assert(sendAction(events.play));
  assert(sendEv(events.drag.make(null, DragState(true))));
  assert(clock.getPaused() && m.dragging && m.resumeAfterDrag);
  assert(sendEv(
    events.presented.make(null, VideoPresented(15_000_000, m.pendingGeneration))
  ));
  assert(trackers.progress.getModel().value
    == 12_000, "deferred while dragging");
  assert(sendEv(events.drag.make(null, DragState(false))));
  assert(!clock.getPaused() && m.playing && !m.dragging);
  assert(trackers.progress.getModel().value == 15_000, "synced on drag end");
  assert(sendEv(events.seek.make(null, ScrollPos(12_000))));
  // A drag while paused stays paused.
  assert(sendAction(events.play));
  assert(sendEv(events.drag.make(null, DragState(true))));
  assert(sendEv(events.drag.make(null, DragState(false))));
  assert(clock.getPaused() && !m.playing);

  // Presented events of an old generation are ignored.
  const uint g = m.pendingGeneration;
  assert(sendEv(events.presented.make(null, VideoPresented(7_000_000, g - 1))));
  assert(m.positionUs == 12_000_000);
  assert(trackers.progress.getModel().value == 12_000);
  assert(sendEv(events.presented.make(null, VideoPresented(12_040_000, g))));
  assert(m.positionUs == 12_040_000);
  assert(trackers.progress.getModel().value == 12_040);

  // videoEos pauses once the last frame is shown.
  assert(sendEv(events.seek.make(null, ScrollPos(59_920))));
  assert(m.positionUs == 59_920_000);
  assert(sendAction(events.play));
  assert(m.playing && m.positionUs == 59_920_000);
  assert(sendEv(events.eos.make(null, VideoEos(m.pendingGeneration - 1))));
  assert(m.playing && !m.endOfStream, "stale eos ignored");
  assert(sendEv(events.eos.make(null, VideoEos(m.pendingGeneration))));
  assert(m.playing, "queued frames are still shown");
  assert(sendEv(
    events.presented.make(null, VideoPresented(59_960_000, m.pendingGeneration))
  ));
  assert(clock.getPaused() && !m.playing);
  assert(trackers.progress.getModel().value == 59_960);
  assert(trackers.progress.getModel().value
    == trackers.progress.getModel().getEffMax());
  // A seek clears the end-of-stream flag.
  assert(sendAction(events.frameBack));
  assert(!m.endOfStream && m.positionUs == 59_920_000);
  assert(sendAction(events.frameFwd));
  assert(m.positionUs == 59_960_000);
  // Play at the end restarts from 0.
  assert(sendAction(events.play));
  assert(m.positionUs == 0 && m.playing);

  // Unrelated events are not consumed.
  const otherEvId = ui.getEvents().register("test.video.other");
  assert(!sendAction(otherEvId));

  // [C] cycles the mirror fit only while the page is active.
  import yguilib.widgets.video_comp : VideoFit;

  AppEvent keyC = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.c, Scancode.c)
  );
  assert(!ctrl.handleEvent(keyC).consume, "page inactive");
  assert(m.mirrorFit == VideoFit.cover);
  auto dmActive = demoTracker.edit();
  dmActive.activePage = DemoPage.video;
  // No ctrl.update(): activation would start the producer thread.
  demoTracker.commit(dmActive);
  assert(ctrl.handleEvent(keyC).consume);
  assert(m.mirrorFit == VideoFit.stretch);
  assert(ctrl.handleEvent(keyC).consume);
  assert(m.mirrorFit == VideoFit.contain);
  assert(ctrl.handleEvent(keyC).consume);
  assert(m.mirrorFit == VideoFit.cover);

  // Leaving the page pauses; no producer was started.
  assert(ctrl.transport.getProducer() is null);
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.layoutPainter;
  demoTracker.commit(dm);
  ctrl.update();
  assert(clock.getPaused() && !m.playing);
}

// Phase 3 oldest-to-newest order: ScrollbarWidgetViewController.updateView()
// runs before VideoPageController.updateView() and still sees EOS at once.
unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.render.render_types : RectF;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;
  import yguilib.widgets.builder : WidgetBuilder;

  Widget findByName(Widget w, string name) {
    if (w.name == name) {
      return w;
    }
    foreach (child; w.getChildren()) {
      if (auto hit = findByName(child, name)) {
        return hit;
      }
    }
    return null;
  }

  auto ui = makeHeadlessUiSystem();
  auto sbCtrl = registerScrollbars(ui);
  ui.pushController(sbCtrl);
  auto root = WidgetBuilder.make(ui).name("testRoot")
    .rect(RectF(0, 0, 1280, 720)).build();
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto trackers = VideoPageTrackers.make();
  auto page = new VideoPage(ui, root, trackers);
  VideoPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(trackers)
    .withPage(page);
  auto ctrl = new VideoPageController(params);
  scope (exit) ctrl.onPop();
  ui.pushController(ctrl);

  auto incBtn = findByName(page.getRootWidget(), "videoProgressBarIncBtn");
  assert(incBtn !is null && incBtn.inputEnabled);

  import yguilib.controls.scrollbars : ScrollPos;
  import yguilib.video.frame : VideoEos;
  import yguilib.widgets.video_comp : VideoPresented;

  const events = ui.getEvents().set!VideoPageEvents();
  bool sendAction(EventId id) {
    return ctrl.handleEvent(ViewAppEventBuilder(id).build()).consume;
  }

  bool sendEv(AppEvent ev) {
    return ctrl.handleEvent(ev).consume;
  }

  assert(sendEv(events.seek.make(null, ScrollPos(59_920))));
  assert(sendAction(events.play));
  const uint gen = trackers.page.getModel().pendingGeneration;
  assert(sendEv(events.eos.make(null, VideoEos(gen))));
  assert(sendEv(
    events.presented.make(null, VideoPresented(59_960_000, gen))
  ));

  // Scrollbar view updates before ctrl.updateView() in Phase 3.
  assert(ctrl.update() == Effects.withView());
  import yguilib.controls.scrollbars : ScrollbarWidgetView,
    scrollbarWidgetViewName;
  import yguilib.widgets.widget_view : findWidgetView;
  findWidgetView!ScrollbarWidgetView(ui, scrollbarWidgetViewName).update();
  assert(!incBtn.inputEnabled, "increment arrow disables at EOS");
  ctrl.updateView();
}
