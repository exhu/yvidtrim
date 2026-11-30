/**
 * video_page.d - Page 12 showcase for `VideoSurface` playback: a synthetic
 * I420 stream with play/pause, seek, frame step, a scrubbing progress
 * scrollbar and a timecode label, plus a small tinted mirror view
 * (VideoFit.cover) of the same VideoStream.
 */
module guidemo.pages.video_page;

import guidemo.common : makeSectionCard;
import guidemo.model : VideoPageModel;
import guidemo.pages.video_producer : frameFromPts;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.scrollbars : ScrollbarBuilder, ScrollbarModel;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.video.clock : SystemClock;
import yguilib.video.frame_queue : VideoFrameQueue;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.layout_components : AlignItems, FlexDirection,
  JustifyContent;
import yguilib.widget.video_components : VideoFit, VideoStream;

/// View event names of the Page 12 controls and video surface.
enum videoPresentedEvent = "videoPresented";
enum videoSeekEvent = "videoSeek";
enum videoDragEvent = "videoDrag";
enum videoPlayEvent = "videoPlay";
enum videoBack5Event = "videoBack5";
enum videoFrameBackEvent = "videoFrameBack";
enum videoFrameFwdEvent = "videoFrameFwd";
enum videoFwd5Event = "videoFwd5";

/// Capacity of the shared frame queue.
enum size_t videoQueueCapacity = 4;

/// Trackers and shared playback objects of VideoPage and its controller.
struct VideoPageTrackers {
  ModelTracker!VideoPageModel page;
  VideoFrameQueue queue;
  SystemClock clock;

  /// Creates a default model, an empty queue and a paused clock at 0.
  static VideoPageTrackers make() {
    return VideoPageTrackers(
      ModelTracker!VideoPageModel(new VideoPageModel()),
      new VideoFrameQueue(videoQueueCapacity),
      new SystemClock()
    );
  }

  /// Copies `other` with independent per-holder versions, sharing the
  /// queue and clock.
  static VideoPageTrackers from(ref VideoPageTrackers other) {
    return VideoPageTrackers(
      ModelTracker!VideoPageModel.from(other.page),
      other.queue,
      other.clock
    );
  }
}

/// Returns the VideoFit after `fit`, wrapping to the first one.
VideoFit nextVideoFit(VideoFit fit) {
  return fit == VideoFit.max ? VideoFit.min : cast(VideoFit)(fit + 1);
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

/// Formats `frames` at `fps` (> 0) as `HH:MM:SS:FF`.
string timecodeFromFrames(long frames, int fps) {
  import std.format : format;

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
    tracker = ModelTracker!VideoPageModel.from(trackers.page);
    const auto m = tracker.model;
    progressTracker = ModelTracker!ScrollbarModel(
      new ScrollbarModel().withRange(0, m.durationUs / 1000)
        .withValue(0).withVisibleSize(500).withStepSize(1000)
    );
    root = WidgetBuilder.make(ui)
      .parent(parent)
      .name("videoPage")
      .rect(RectF(0, 0, 1280, 720))
      .build();

    buildPlayerSection(trackers);
    buildInfoSection();
    buildMirrorView();
    syncWidgets();
  }

  invariant {
    assert(root !is null);
    assert(video !is null);
    assert(mirror !is null);
    assert(mirrorLabel !is null);
    assert(timecodeLabel !is null);
    assert(playButton !is null);
  }

  /// Syncs the timecode, play caption, progress value and mirror fit from
  /// the model.
  void update() {
    if (tracker.update()) {
      syncWidgets();
    }
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    import std.format : format;

    const auto m = tracker.model;
    return format(
      "%s | %s",
      m.playing ? "Playing" : "Paused",
      formatTimecode(m.positionUs, m.durationUs, m.fps)
    );
  }

  /// Returns the widget holding the main VideoSurface.
  Widget videoWidget() {
    return video;
  }

  /// Returns the widget holding the mirror view of the main video stream.
  Widget mirrorWidget() {
    return mirror;
  }

  /// Returns the page root widget.
  Widget rootWidget() {
    return root;
  }

  /// Shows or hides the page.
  void visible(bool visible) {
    if (root.visible != visible) {
      root.visible = visible;
      root.update(WidgetUpdateScope.layout);
    }
  }

  /// Returns whether the page is visible.
  bool visible() const {
    return root.visible;
  }

private:
  void syncWidgets() {
    const auto m = tracker.model;
    updateCaption(
      timecodeLabel, formatTimecode(m.positionUs, m.durationUs, m.fps)
    );
    updateCaption(playButton, m.playing ? "Pause" : "Play");
    if (!m.dragging) {
      const long ms = progressTracker.model.clampValue(m.positionUs / 1000);
      if (progressTracker.model.value != ms) {
        auto pm = progressTracker.edit();
        pm.value = ms;
        progressTracker.commit(pm);
      }
    }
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
      .videoPresentedEvent(videoPresentedEvent)
      .build();

    ScrollbarBuilder sb;
    sb.name("videoProgressBar")
      .modelTracker(progressTracker)
      .event(videoSeekEvent)
      .dragEvent(videoDragEvent)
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

    makeButton(row, "videoBack5Btn", "-5 s", videoBack5Event);
    makeButton(row, "videoFrameBackBtn", "-1 frame", videoFrameBackEvent);
    playButton = makeButton(row, "videoPlayBtn", "Play", videoPlayEvent);
    makeButton(row, "videoFrameFwdBtn", "+1 frame", videoFrameFwdEvent);
    makeButton(row, "videoFwd5Btn", "+5 s", videoFwd5Event);
  }

  Widget makeButton(
    Widget parent,
    string btnName,
    string caption,
    string actionEvent
  ) {
    ButtonBuilder b;
    return b.name(btnName)
      .text(caption)
      .fixedSize(100.0f, 34.0f)
      .action(actionEvent)
      .build(ui, parent, RectF(0, 0, 100, 34));
  }

  void buildInfoSection() {
    infoCard = makeSectionCard(
      ui,
      root,
      RectF(840, 68, 420, 572),
      "2. Presentation Pipeline",
      "videoInfoCard"
    );

    WidgetBuilder.make(ui)
      .parent(infoCard)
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
  }

  /// Builds a second view of the main video's stream in the info card:
  /// one upload per frame, drawn tinted with the model's fit (cover by
  /// default, cycled with [C]), no event.
  void buildMirrorView() {
    const VideoFit fit = tracker.model.mirrorFit;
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
      .videoSurface(video.components.videoSurface.stream())
      .videoFit(fit)
      .videoTint(ColorF(0.55f, 0.85f, 1.0f, 1.0f))
      .build();
  }

  UiSystem ui;
  ModelTracker!VideoPageModel tracker;
  ModelTracker!ScrollbarModel progressTracker;
  Widget root;
  Widget video;
  Widget infoCard;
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
  auto page = new VideoPage(ui, parent, trackers);
  assert(page.videoWidget().components.videoSurface !is null);
  assert(page.videoWidget().components.videoSurface.presentedEventName ==
    videoPresentedEvent);
  // The mirror is a second view of the same stream, without an event.
  auto mirrorView = page.mirrorWidget().components.videoSurface;
  assert(mirrorView !is null);
  assert(mirrorView.stream() is
    page.videoWidget().components.videoSurface.stream());
  assert(mirrorView.presentedEventName is null);

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.children) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(page.rootWidget());

  // update() syncs the label and play caption; the bar follows unless
  // dragging.
  auto m = trackers.page.edit();
  m.positionUs = 2_000_000;
  m.playing = true;
  trackers.page.commit(m);
  page.update();
  assert(page.timecodeLabel.components.textLabel.caption ==
    "00:00:02:00 / 00:01:00:00  frame 50");
  assert(page.playButton.components.textLabel.caption == "Pause");
  assert(page.progressTracker.model.value == 2000);

  m = trackers.page.edit();
  m.dragging = true;
  m.positionUs = 9_000_000;
  trackers.page.commit(m);
  page.update();
  assert(page.progressTracker.model.value == 2000);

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
