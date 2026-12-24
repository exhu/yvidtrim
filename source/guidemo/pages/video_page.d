/**
 * video_page.d - Page 12 showcase for `VideoSurface` playback: a synthetic
 * I420 stream with play/pause, seek, frame step, a scrubbing progress
 * scrollbar and a timecode label, plus a small tinted mirror view
 * (VideoFit.cover) of the same VideoStream.
 */
module guidemo.pages.video_page;

import guidemo.common : makeSectionCard;
import guidemo.model : VideoPageModel;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.options : ActivationOptions, SizeOptions;
import yguilib.controls.scrollbars : DragState, ScrollbarBuilder,
  ScrollbarModel, ScrollPos;
import yguilib.events.event_id : EventId;
import yguilib.events.payload : ViewEventDef;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.video.clock : frameFromPts, SystemClock;
import yguilib.video.frame : VideoEos;
import yguilib.video.frame_queue : VideoFrameQueue;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.layout_comp : AlignItems, FlexDirection,
  JustifyContent;
import yguilib.widgets.video_comp : VideoFit, VideoPresented,
  VideoStream;

/// Event ids of the Page 12 controls, video surface, and producer.
struct VideoPageEvents {
  ViewEventDef!VideoPresented presented;
  ViewEventDef!VideoEos eos;
  ViewEventDef!ScrollPos seek;
  ViewEventDef!DragState drag;
  EventId play;
  EventId back5;
  EventId frameBack;
  EventId frameFwd;
  EventId fwd5;
}

/// Capacity of the shared frame queue.
enum size_t videoQueueCapacity = 4;

/// Trackers and shared playback objects of VideoPage and its controller.
struct VideoPageTrackers {
  ModelTracker!VideoPageModel page;
  ModelTracker!ScrollbarModel progress;
  VideoFrameQueue queue;
  SystemClock clock;

  /// Creates default models, an empty queue and a paused clock at 0.
  static VideoPageTrackers make() {
    auto pageModel = new VideoPageModel();
    const long maxMs = progressMaxMs(pageModel.durationUs, pageModel.fps);
    return VideoPageTrackers(
      ModelTracker!VideoPageModel(pageModel),
      ModelTracker!ScrollbarModel(
        new ScrollbarModel().withRange(0, maxMs)
          .withValue(0).withVisibleSize(500).withStepSize(1000)
      ),
      new VideoFrameQueue(videoQueueCapacity),
      new SystemClock()
    );
  }

  /// Copies `other` with independent per-holder versions, sharing the
  /// queue and clock.
  static VideoPageTrackers from(ref VideoPageTrackers other) {
    return VideoPageTrackers(
      ModelTracker!VideoPageModel.from(other.page),
      ModelTracker!ScrollbarModel.from(other.progress),
      other.queue,
      other.clock
    );
  }
}

/// Returns the automatic VideoFit after `fit`, wrapping to the first one
/// (`VideoFit.zoom` needs a scale and is not cycled).
VideoFit nextVideoFit(VideoFit fit) {
  return fit >= VideoFit.stretch ? VideoFit.min : cast(VideoFit)(fit + 1);
}

/// Returns the two-line mirror view caption for `fit`.
string mirrorCaption(VideoFit fit) {
  import std.conv : to;

  return "Mirror view: same VideoStream, tinted.\n" ~
    "VideoFit." ~ fit.to!string ~ "  ([C] cycles the fit)";
}

unittest {
  assert(nextVideoFit(VideoFit.contain) == VideoFit.cover);
  assert(nextVideoFit(VideoFit.cover) == VideoFit.stretch);
  assert(nextVideoFit(VideoFit.stretch) == VideoFit.contain);
  assert(mirrorCaption(VideoFit.cover) ==
    "Mirror view: same VideoStream, tinted.\n" ~
    "VideoFit.cover  ([C] cycles the fit)");
}

/**
 * Formats `positionUs` and `durationUs` as
 * `HH:MM:SS:FF / HH:MM:SS:FF  frame N` at `fps` (> 0) frames per second.
 */
string formatTimecode(long positionUs, long durationUs, int fps) {
  import std.format : format;

  assert(fps > 0, "fps must be positive");
  const long frame = frameFromPts(positionUs, fps);
  return format(
    "%s / %s  frame %d",
    timecodeFromFrames(frame, fps),
    timecodeFromFrames(frameFromPts(durationUs, fps), fps),
    frame
  );
}

/// Formats `frames` (>= 0) at `fps` (> 0) as `HH:MM:SS:FF`.
string timecodeFromFrames(long frames, int fps) {
  import std.format : format;

  assert(fps > 0, "fps must be positive");
  assert(frames >= 0, "frames must be non-negative");
  const long totalSeconds = frames / fps;
  return format(
    "%02d:%02d:%02d:%02d",
    totalSeconds / 3600,
    (totalSeconds / 60) % 60,
    totalSeconds % 60,
    frames % fps
  );
}

unittest {
  assert(formatTimecode(0, 60_000_000, 25) ==
    "00:00:00:00 / 00:01:00:00  frame 0");
  assert(formatTimecode(1_040_000, 60_000_000, 25) ==
    "00:00:01:01 / 00:01:00:00  frame 26");
  assert(formatTimecode(3_723_960_000, 7_200_000_000, 25) ==
    "01:02:03:24 / 02:00:00:00  frame 93099");
  // 30 fps pts are truncated (33333 us); they still map to their frame.
  assert(formatTimecode(33_333, 1_000_000, 30) ==
    "00:00:00:01 / 00:00:01:00  frame 1");
}

/**
 * Page 12 widget container showing a VideoSurface with transport controls
 * and a second, tinted view of the same VideoStream.
 */
final class VideoPage {
  @disable this();

  /// Constructs VideoPage sharing models and playback objects with
  /// `trackers`.
  this(UiSystem ui, Widget parent, ref VideoPageTrackers trackers) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    assert(trackers.queue !is null, "queue must not be null");
    assert(trackers.clock !is null, "clock must not be null");
    this.ui = ui;
    fEvents = ui.getEvents().registerSet!VideoPageEvents("guidemo.video");
    tracker = ModelTracker!VideoPageModel.from(trackers.page);
    root = WidgetBuilder.make(ui)
      .parent(parent)
      .name("videoPage")
      .rect(RectF(0, 0, 1280, 720))
      .build();

    buildPlayerSection(trackers);
    auto infoCard = buildInfoSection();
    buildMirrorView(infoCard);
    update();
  }

  invariant {
    assert(ui !is null);
    assert(root !is null);
    assert(video !is null);
    assert(mirror !is null);
    assert(mirrorLabel !is null);
    assert(timecodeLabel !is null);
    assert(playButton !is null);
  }

  /// Syncs the timecode, play caption and mirror fit from the model.
  void update() {
    if (tracker.update()) {
      syncWidgets();
    }
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    import std.format : format;

    const auto m = tracker.getModel();
    return format(
      "%s | %s",
      m.playing ? "Playing" : "Paused",
      formatTimecode(m.positionUs, m.durationUs, m.fps)
    );
  }

  /// Returns the widget holding the main VideoSurface.
  Widget getVideoWidget() {
    return video;
  }

  /// Returns the widget holding the mirror view of the main video stream.
  Widget getMirrorWidget() {
    return mirror;
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Returns whether the page is visible.
  bool getVisible() const {
    return root.visible;
  }

private:
  void syncWidgets() {
    const auto m = tracker.getModel();
    updateCaption(
      timecodeLabel, formatTimecode(m.positionUs, m.durationUs, m.fps)
    );
    updateCaption(playButton, m.playing ? "Pause" : "Play");
    auto mirrorView = mirror.components.videoSurface;
    if (mirrorView.fit != m.mirrorFit) {
      mirrorView.fit = m.mirrorFit;
      mirror.update(WidgetUpdateScope.visuals);
    }
    updateCaption(mirrorLabel, mirrorCaption(m.mirrorFit));
  }

  static void updateCaption(Widget w, string text) {
    if (w.components.textLabel !is null &&
        w.components.textLabel.caption != text) {
      w.components.textLabel.caption = text;
      w.update(WidgetUpdateScope.content);
    }
  }

  void buildPlayerSection(ref VideoPageTrackers trackers) {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 800, 572),
      "1. VideoSurface Playback (synthetic 1280x720 I420, 25 fps)",
      "videoPlayerCard"
    );

    video = WidgetBuilder.make(ui)
      .parent(card)
      .name("videoSurface")
      .rect(RectF(16, 36, 768, 432))
      .bg(ColorF(0.0f, 0.0f, 0.0f, 1.0f))
      .videoSurface(new VideoStream(trackers.queue, trackers.clock))
      .videoFit(VideoFit.contain)
      .videoPresentedEvent(fEvents.presented.id)
      .build();

    ScrollbarBuilder sb;
    sb.name("videoProgressBar")
      .modelTracker(trackers.progress)
      .event(fEvents.seek.id)
      .dragEvent(fEvents.drag.id)
      .direction(FlexDirection.row)
      .build(ui, card, RectF(16, 474, 768, 22), ui);

    timecodeLabel = WidgetBuilder.make(ui)
      .parent(card)
      .name("videoTimecodeLabel")
      .rect(RectF(16, 500, 768, 20))
      .text("00:00:00:00 / 00:00:00:00  frame 0")
      .textColor(ColorF(0.95f, 0.90f, 0.40f, 1.0f))
      .fontSize(13.0f)
      .build();

    buildTransportButtons(card);
  }

  void buildTransportButtons(Widget card) {
    auto row = WidgetBuilder.make(ui)
      .parent(card)
      .name("videoTransportRow")
      .rect(RectF(16, 526, 768, 34))
      .flexRow()
      .gap(8.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    makeButton(row, "videoBack5Btn", "-5 s", fEvents.back5);
    makeButton(row, "videoFrameBackBtn", "-1 frame", fEvents.frameBack);
    playButton = makeButton(row, "videoPlayBtn", "Play", fEvents.play);
    makeButton(row, "videoFrameFwdBtn", "+1 frame", fEvents.frameFwd);
    makeButton(row, "videoFwd5Btn", "+5 s", fEvents.fwd5);
  }

  Widget makeButton(
    Widget parent,
    string btnName,
    string caption,
    EventId actionEvent
  ) {
    ButtonBuilder b;
    return b.name(btnName)
      .text(caption)
      .sizing(SizeOptions.fixed(100.0f, 34.0f))
      .activation(ActivationOptions.fromAction(actionEvent))
      .build(ui, parent, RectF(0, 0, 100, 34));
  }

  Widget buildInfoSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(840, 68, 420, 572),
      "2. Presentation Pipeline",
      "videoInfoCard"
    );

    WidgetBuilder.make(ui)
      .parent(card)
      .name("videoInfoBody")
      .rect(RectF(16, 40, 388, 278))
      .text(
        "- A producer thread fills I420 frames from an\n" ~
          "  8-buffer pool into a 4-frame VideoFrameQueue.\n" ~
          "- VideoSystem pops the frame due at SystemClock\n" ~
          "  time, uploads its planes and draws it\n" ~
          "  letterboxed (VideoFit.contain).\n" ~
          "- Each presented frame sends [pts, generation];\n" ~
          "  frames older than the last seek are ignored.\n" ~
          "- Seek: queue.flush(), clock.seekTo(),\n" ~
          "  producer.seek(); the first frame of the new\n" ~
          "  generation shows at once, even when paused.\n" ~
          "- Dragging the progress thumb pauses playback;\n" ~
          "  it resumes when the drag ends.\n" ~
          "- Frames: 75% colour bars, a white box moving\n" ~
          "  with pts and frame % 50, and a 16-bit\n" ~
          "  frame-number strip at the bottom."
      )
      .textColor(ColorF(0.75f, 0.80f, 0.88f, 1.0f))
      .fontSize(12.0f)
      .multiline(true)
      .build();
    return card;
  }

  /// Builds a second view of the main video's stream in the info card:
  /// one upload per frame, drawn tinted with the model's fit (cover by
  /// default, cycled with [C]), no event.
  void buildMirrorView(Widget infoCard) {
    assert(infoCard !is null, "infoCard must not be null");
    const VideoFit fit = tracker.getModel().mirrorFit;
    mirrorLabel = WidgetBuilder.make(ui)
      .parent(infoCard)
      .name("videoMirrorLabel")
      .rect(RectF(16, 322, 388, 36))
      .text(mirrorCaption(fit))
      .textColor(ColorF(0.75f, 0.80f, 0.88f, 1.0f))
      .fontSize(12.0f)
      .multiline(true)
      .ellipsis(false)
      .build();

    mirror = WidgetBuilder.make(ui)
      .parent(infoCard)
      .name("videoMirror")
      .rect(RectF(16, 362, 388, 194))
      .bg(ColorF(0.0f, 0.0f, 0.0f, 1.0f))
      .videoSurface(video.components.videoSurface.getStream())
      .videoFit(fit)
      .videoTint(ColorF(0.55f, 0.85f, 1.0f, 1.0f))
      .build();
  }

  UiSystem ui;
  const VideoPageEvents fEvents;
  ModelTracker!VideoPageModel tracker;
  Widget root;
  Widget video;
  Widget mirror;
  Widget mirrorLabel;
  Widget timecodeLabel;
  Widget playButton;
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto parent = WidgetBuilder.make(ui).name("testRoot")
    .rect(RectF(0, 0, 1280, 720)).build();
  auto trackers = VideoPageTrackers.make();
  assert(trackers.progress.getModel().max == 59_960);
  auto page = new VideoPage(ui, parent, trackers);
  assert(!page.tracker.update(), "initial model version consumed");
  assert(page.getVideoWidget().components.videoSurface !is null);
  assert(page.getVideoWidget().components.videoSurface.presentedEvent ==
    ui.getEvents().set!VideoPageEvents().presented.id);
  // The mirror is a second view of the same stream, without an event.
  auto mirrorView = page.getMirrorWidget().components.videoSurface;
  assert(mirrorView !is null);
  assert(mirrorView.getStream() is
    page.getVideoWidget().components.videoSurface.getStream());
  assert(mirrorView.presentedEvent.isNull);

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(page.getRootWidget());

  // update() syncs the label and play caption.
  auto m = trackers.page.edit();
  m.positionUs = 2_000_000;
  m.playing = true;
  trackers.page.commit(m);
  page.update();
  assert(page.timecodeLabel.components.textLabel.caption ==
    "00:00:02:00 / 00:01:00:00  frame 50");
  assert(page.playButton.components.textLabel.caption == "Pause");

  // update() applies the mirror fit and its caption.
  assert(mirrorView.fit == VideoFit.cover);
  m = trackers.page.edit();
  m.mirrorFit = VideoFit.stretch;
  trackers.page.commit(m);
  page.update();
  assert(mirrorView.fit == VideoFit.stretch);
  assert(page.mirrorLabel.components.textLabel.caption ==
    mirrorCaption(VideoFit.stretch));
}

private:

/// Returns the progress bar upper bound in milliseconds (last frame PTS).
long progressMaxMs(long durationUs, int fps) pure nothrow @nogc @safe {
  import std.algorithm.comparison : max;

  assert(fps > 0, "fps must be positive");
  return max(0L, (durationUs - 1_000_000 / fps) / 1000);
}

unittest {
  assert(progressMaxMs(60_000_000, 25) == 59_960);
  assert(progressMaxMs(40_000, 25) == 0);
  assert(progressMaxMs(10_000, 25) == 0);
  assert(progressMaxMs(1_000_000, 30) == 966);
}
