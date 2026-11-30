/**
 * video_controller.d - Page 12 controller for the video playback showcase.
 *
 * Owns the synthetic producer (started on the first activation of the
 * page, so it never runs in headless tests) and drives the shared
 * `SystemClock` and `VideoFrameQueue`: play/pause, seeks, frame steps,
 * scrubbing and end of stream. Leaving the page pauses playback.
 */
module guidemo.pages.video_controller;

import guidemo.common : PageControllerParams, isKey, syncPageShellView,
  syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, VideoPageModel;
import guidemo.pages.video_page : VideoPage, VideoPageTrackers,
  videoBack5Event, videoDragEvent, videoFrameBackEvent, videoFrameFwdEvent,
  videoFwd5Event, videoPlayEvent, videoPresentedEvent, videoSeekEvent,
  nextVideoFit;
import guidemo.pages.video_producer : SyntheticVideoFormat,
  SyntheticVideoProducer, videoEosEvent;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.events : AppEvent;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.model : ModelTracker;
import yguilib.video.clock : SystemClock;
import yguilib.video.frame_queue : VideoFrameQueue;
import yguilib.widget.video_components : notifyVideoClockChanged;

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
    this.demoTracker = ModelTracker!DemoModel.from(params.demoTracker);
    this.tracker = ModelTracker!VideoPageModel.from(params.trackers.page);
    this.queue = params.trackers.queue;
    this.clock = params.trackers.clock;
    this.page = params.page;
    syncPageShellView(
      this.demoTracker.model,
      DemoPage.video,
      page.rootWidget()
    );
    syncPageStatus(this.demoTracker, DemoPage.video, page.formatStatus());
  }

  invariant {
    assert(page !is null);
    assert(queue !is null);
    assert(clock !is null);
  }

  /**
   * Stops and joins the producer thread (if started) and closes the
   * queue. Called when the controller is popped, which includes the main
   * loop's exit (`UiSystemImpl.mainEventLoop` pops every controller while
   * the window and GL context are still alive). Idempotent.
   */
  override void onPop() {
    if (producer !is null) {
      producer.stop();
    }
    queue.close();
  }

  override bool update() {
    const bool demoChanged = demoTracker.update();
    if (demoChanged) {
      syncActivation();
    }
    const bool pageChanged = tracker.update();
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.video,
      page.formatStatus()
    );
    if (statusChanged) {
      demoTracker.update();
    }
    return demoChanged || pageChanged || statusChanged;
  }

  override bool updateView() {
    page.update();
    syncPageShellView(demoTracker.model, DemoPage.video, page.rootWidget());
    return true;
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.kind == AppEvent.Kind.keyDown
        && isPageActive(demoTracker.model, DemoPage.video)
        && isKey(ev, Keycode.c, Scancode.c)) {
      auto m = tracker.edit();
      m.mirrorFit = nextVideoFit(m.mirrorFit);
      tracker.commit(m);
      return HandleResult(HandleResult.Result.update, true);
    }
    if (ev.kind != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }
    if (handleTransport(ev.view.eventName) || handleStream(ev)) {
      return HandleResult(HandleResult.Result.update, true);
    }
    return super.handleEvent(ev);
  }

private:
  /// Handles the transport buttons; returns false for other events.
  bool handleTransport(string eventName) {
    const auto m = tracker.model;
    const long frameUs = frameDurationUs();
    if (eventName == videoPlayEvent) {
      togglePlay();
    } else if (eventName == videoBack5Event) {
      seekTo(m.positionUs - videoSeekStepUs);
    } else if (eventName == videoFwd5Event) {
      seekTo(m.positionUs + videoSeekStepUs);
    } else if (eventName == videoFrameBackEvent) {
      pause();
      seekTo(m.positionUs - frameUs);
    } else if (eventName == videoFrameFwdEvent) {
      pause();
      seekTo(m.positionUs + frameUs);
    } else {
      return false;
    }
    return true;
  }

  /// Handles scrubbing, presented frames and end of stream.
  bool handleStream(AppEvent ev) {
    const string eventName = ev.view.eventName;
    if (eventName == videoSeekEvent) {
      seekTo(cast(long) ev.view.value[0] * 1000);
    } else if (eventName == videoDragEvent) {
      handleDrag(ev.view.value[0] != 0);
    } else if (eventName == videoPresentedEvent) {
      handlePresented(
        cast(long) ev.view.value[0], cast(uint) ev.view.value[1]
      );
    } else if (eventName == videoEosEvent) {
      handleEos(cast(uint) ev.view.value[0]);
    } else {
      return false;
    }
    return true;
  }

  /// Starts the producer on the first activation; pauses when leaving.
  void syncActivation() {
    const bool active = isPageActive(demoTracker.model, DemoPage.video);
    if (active && producer is null) {
      const auto m = tracker.model;
      SyntheticVideoFormat fmt;
      fmt.withFps(m.fps).withDurationUs(m.durationUs);
      producer = new SyntheticVideoProducer(uiSystem(), queue, fmt);
      producer.seek(m.positionUs, queue.generation());
      producer.start();
    } else if (!active && tracker.model.playing) {
      pause();
    }
  }

  long frameDurationUs() const {
    return 1_000_000 / tracker.model.fps;
  }

  long lastFramePtsUs() const {
    return tracker.model.durationUs - frameDurationUs();
  }

  /// Seeks to `us` clamped to `[0, last frame pts]`.
  void seekTo(long us) {
    const long last = lastFramePtsUs();
    const long target = us < 0 ? 0 : (us > last ? last : us);
    const uint g = queue.flush();
    clock.seekTo(target);
    if (producer !is null) {
      producer.seek(target, g);
    }
    auto m = tracker.edit();
    m.pendingGeneration = g;
    m.positionUs = target;
    m.endOfStream = false;
    tracker.commit(m);
    notifyVideoClockChanged(page.videoWidget());
  }

  void togglePlay() {
    if (tracker.model.playing) {
      pause();
      return;
    }
    if (tracker.model.positionUs >= lastFramePtsUs()) {
      seekTo(0);
    }
    resume();
  }

  void pause() {
    clock.pause();
    setPlaying(false);
  }

  void resume() {
    clock.resume();
    setPlaying(true);
  }

  void setPlaying(bool playing) {
    auto m = tracker.edit();
    m.playing = playing;
    tracker.commit(m);
    notifyVideoClockChanged(page.videoWidget());
  }

  void handleDrag(bool started) {
    auto m = tracker.edit();
    if (started) {
      m.dragging = true;
      m.resumeAfterDrag = m.playing;
      tracker.commit(m);
      if (tracker.model.resumeAfterDrag) {
        pause();
      }
      return;
    }
    const bool resumeNow = m.resumeAfterDrag;
    m.dragging = false;
    m.resumeAfterDrag = false;
    tracker.commit(m);
    if (resumeNow) {
      resume();
    }
  }

  void handlePresented(long ptsUs, uint generation) {
    if (generation < tracker.model.pendingGeneration) {
      return;
    }
    auto m = tracker.edit();
    m.positionUs = ptsUs;
    tracker.commit(m);
    pauseIfAtEnd();
  }

  /// The producer pushed the last frame of `generation`; the queue may
  /// still hold a few frames, so playback pauses once the last frame is
  /// shown.
  void handleEos(uint generation) {
    if (generation < tracker.model.pendingGeneration) {
      return;
    }
    auto m = tracker.edit();
    m.endOfStream = true;
    tracker.commit(m);
    pauseIfAtEnd();
  }

  void pauseIfAtEnd() {
    const auto m = tracker.model;
    if (m.endOfStream && m.playing && m.positionUs >= lastFramePtsUs()) {
      pause();
    }
  }

  ModelTracker!DemoModel demoTracker;
  ModelTracker!VideoPageModel tracker;
  VideoFrameQueue queue;
  SystemClock clock;
  VideoPage page;
  /// Started on the first page activation; null before (and in tests).
  SyntheticVideoProducer producer;
}

unittest {
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widget.builder : WidgetBuilder;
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
  const auto m = trackers.page.model;

  bool send(string name, ulong v0, ulong v1) {
    auto ev = ViewAppEventBuilder(name).valueArray([v0, v1, 0, 0]).build();
    return ctrl.handleEvent(ev).consume;
  }

  // Play/Pause toggles the clock and `playing`.
  assert(clock.paused() && !m.playing);
  assert(send(videoPlayEvent, 0, 0));
  assert(!clock.paused() && m.playing);
  assert(send(videoPlayEvent, 0, 0));
  assert(clock.paused() && !m.playing);

  // +5 s seeks: position, clock and a new pending generation.
  const uint g0 = trackers.queue.generation();
  assert(send(videoFwd5Event, 0, 0));
  assert(m.positionUs == 5_000_000);
  assert(clock.nowUs() == 5_000_000);
  assert(m.pendingGeneration == g0 + 1);
  assert(send(videoBack5Event, 0, 0));
  assert(m.positionUs == 0);
  assert(send(videoBack5Event, 0, 0));
  assert(m.positionUs == 0, "clamped at 0");

  // A frame step pauses and moves by one frame (40 ms at 25 fps).
  assert(send(videoPlayEvent, 0, 0));
  assert(send(videoFrameFwdEvent, 0, 0));
  assert(clock.paused() && !m.playing);
  assert(m.positionUs == 40_000);
  assert(clock.nowUs() == 40_000);
  assert(send(videoFrameBackEvent, 0, 0));
  assert(m.positionUs == 0);
  const uint gStep = m.pendingGeneration;
  assert(gStep == trackers.queue.generation());

  // Scrollbar seek is in milliseconds.
  assert(send(videoSeekEvent, 12_000, 0));
  assert(m.positionUs == 12_000_000);

  // Drag start pauses a playing clock; drag end resumes it.
  assert(send(videoPlayEvent, 0, 0));
  assert(send(videoDragEvent, 1, 0));
  assert(clock.paused() && m.dragging && m.resumeAfterDrag);
  assert(send(videoDragEvent, 0, 0));
  assert(!clock.paused() && m.playing && !m.dragging);
  // A drag while paused stays paused.
  assert(send(videoPlayEvent, 0, 0));
  assert(send(videoDragEvent, 1, 0));
  assert(send(videoDragEvent, 0, 0));
  assert(clock.paused() && !m.playing);

  // Presented events of an old generation are ignored.
  const uint g = m.pendingGeneration;
  assert(send(videoPresentedEvent, 7_000_000, g - 1));
  assert(m.positionUs == 12_000_000);
  assert(send(videoPresentedEvent, 12_040_000, g));
  assert(m.positionUs == 12_040_000);

  // videoEos pauses once the last frame is shown.
  assert(send(videoSeekEvent, 59_920, 0));
  assert(m.positionUs == 59_920_000);
  assert(send(videoPlayEvent, 0, 0));
  assert(m.playing && m.positionUs == 59_920_000);
  assert(send(videoEosEvent, m.pendingGeneration - 1, 0));
  assert(m.playing && !m.endOfStream, "stale eos ignored");
  assert(send(videoEosEvent, m.pendingGeneration, 0));
  assert(m.playing, "queued frames are still shown");
  assert(send(videoPresentedEvent, 59_960_000, m.pendingGeneration));
  assert(clock.paused() && !m.playing);
  // A seek clears the end-of-stream flag.
  assert(send(videoFrameBackEvent, 0, 0));
  assert(!m.endOfStream && m.positionUs == 59_920_000);
  assert(send(videoFrameFwdEvent, 0, 0));
  assert(m.positionUs == 59_960_000);
  // Play at the end restarts from 0.
  assert(send(videoPlayEvent, 0, 0));
  assert(m.positionUs == 0 && m.playing);

  // Unrelated events are not consumed.
  assert(!send("otherEvent", 0, 0));

  // [C] cycles the mirror fit only while the page is active.
  import yguilib.widget.video_components : VideoFit;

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
  assert(ctrl.producer is null);
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.layoutPainter;
  demoTracker.commit(dm);
  ctrl.update();
  assert(clock.paused() && !m.playing);
}
