/**
 * Main window view synchronizing `MainModel` state into `MainViewWidgets`.
 */
module yvidtrim.view;

import yguilib.controls.button : applyButtonRestColors;
import yguilib.controls.scrollbars : ScrollbarModel;
import yguilib.model : ModelTracker;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.video_components : VideoStream;
import yvidtrim.media.probe : formatTimecodeUs;
import yvidtrim.model : MainModel;
import yvidtrim.uitree.mainview : loopOffColors, loopOnColors, MainViewWidgets,
  makeMainViewWidgets;

/// Fluent parameters for constructing `MainView`.
struct MainViewParams {
  /// Active UI system (non-null).
  UiSystem ui;
  /// Optional video stream (`@nullable` for audio-only and headless tests).
  VideoStream stream;

  /// Tracked main application model (must be set via `withModelTracker`).
  ref ModelTracker!MainModel modelTracker() return {
    return fModelTracker.get;
  }

  /// Tracked scrollbar model (must be set via `withScrollbarTracker`).
  ref ModelTracker!ScrollbarModel scrollbarTracker() return {
    return fScrollbarTracker.get;
  }

  /// Sets the UI system (non-null).
  ref MainViewParams withUi(UiSystem v) return {
    ui = v;
    return this;
  }

  /// Sets the main model tracker.
  ref MainViewParams withModelTracker(ref ModelTracker!MainModel v) return {
    fModelTracker = ModelTracker!MainModel.from(v);
    return this;
  }

  /// Sets the scrollbar model tracker.
  ref MainViewParams withScrollbarTracker(
    ref ModelTracker!ScrollbarModel v
  ) return {
    fScrollbarTracker = ModelTracker!ScrollbarModel.from(v);
    return this;
  }

  /// Sets the optional video stream (`@nullable`).
  ref MainViewParams withStream(VideoStream v) return {
    stream = v;
    return this;
  }

private:
  import std.typecons : Nullable;

  Nullable!(ModelTracker!MainModel) fModelTracker;
  Nullable!(ModelTracker!ScrollbarModel) fScrollbarTracker;
}

/// Manages `MainViewWidgets` and synchronizes them with `MainModel`.
final class MainView {
public:
  @disable this();

  /// Builds the main player widget tree from `params` and syncs initial state.
  this(ref MainViewParams params) {
    assert(params.ui !is null, "UiSystem must not be null");
    fUi = params.ui;
    fTracker = ModelTracker!MainModel.from(params.modelTracker);
    fScrollbarTracker = ModelTracker!ScrollbarModel.from(
      params.scrollbarTracker
    );
    fWidgets = makeMainViewWidgets(fUi, params.stream, fScrollbarTracker);
    syncWidgets();
    fTracker.update();
  }

  invariant {
    assert(fUi !is null);
    assert(fWidgets.root !is null);
    assert(fWidgets.videoSurface !is null);
    assert(fWidgets.noVideoLabel !is null);
    assert(fWidgets.hudBadge !is null);
    assert(fWidgets.timeline.markerOverlay !is null);
    assert(fWidgets.timeline.state !is null);
    assert(fWidgets.timecodeLabel !is null);
    assert(fWidgets.marksLabel !is null);
    assert(fWidgets.filenameLabel !is null);
    assert(fWidgets.playButton !is null);
    assert(fWidgets.loopButton !is null);
  }

  /// Syncs widget state from `MainModel` if the model version changed.
  void update() {
    if (fTracker.update()) {
      syncWidgets();
    }
  }

  /// Marks whether the timeline thumb is currently being dragged by the user.
  void scrubDragging(bool active) {
    fScrubDragging = active;
  }

  /// True while the timeline thumb is being dragged.
  bool isScrubDragging() const {
    return fScrubDragging;
  }

  /// Root widget of the main window.
  Widget rootWidget() {
    return fWidgets.root;
  }

  /// Main video surface widget.
  Widget videoWidget() {
    return fWidgets.videoSurface;
  }

private:
  UiSystem fUi;
  ModelTracker!MainModel fTracker;
  ModelTracker!ScrollbarModel fScrollbarTracker;
  MainViewWidgets fWidgets;
  bool fScrubDragging;
  bool fLoopColorsSynced;
  bool fAppliedLoop;

  void syncWidgets() {
    const auto m = fTracker.model;
    syncVideoVisibility(m);
    syncHudBadge(m);
    syncInfoStrip(m);
    syncButtons(m);
    syncTimeline(m);
    syncScrollbar(m);
  }

  void syncVideoVisibility(const MainModel m) {
    const bool showVideo =
      m.hasVideo && fWidgets.videoSurface.components.videoSurface !is null;
    updateVisibility(fWidgets.videoSurface, showVideo);
    updateVisibility(fWidgets.noVideoLabel, !m.hasVideo);
  }

  void syncHudBadge(const MainModel m) {
    const bool showSpeed = m.speed != 0.0 && m.speed != 1.0;
    const bool showHud = showSpeed || m.loopEnabled;
    const string text = formatHudText(m.speed, showSpeed, m.loopEnabled);
    updateCaption(fWidgets.hudBadge, text);
    updateVisibility(fWidgets.hudBadge, showHud);
  }

  void syncInfoStrip(const MainModel m) {
    const long fd = m.frameDurationUs > 0 ? m.frameDurationUs : 40_000;
    const long posClamped = m.positionUs > 0 ? m.positionUs : 0;
    const long frameIdx = (posClamped + fd / 2) / fd;
    const string tcText = formatTimecodeLine(
      posClamped, m.durationUs, fd, frameIdx, m.speed
    );
    updateCaption(fWidgets.timecodeLabel, tcText);

    const long durUs = m.markOutUs > m.markInUs ? m.markOutUs - m.markInUs : 0;
    const string marksText = formatMarksLine(
      m.markInUs, m.markOutUs, durUs, fd
    );
    updateCaption(fWidgets.marksLabel, marksText);
    updateCaption(fWidgets.filenameLabel, m.filename);
  }

  void syncButtons(const MainModel m) {
    updateCaption(fWidgets.playButton, m.playing ? "Pause" : "Play");
    updateCaption(fWidgets.loopButton, m.loopEnabled ? "Loop: ON" : "Loop");
    if (!fLoopColorsSynced || fAppliedLoop != m.loopEnabled) {
      fLoopColorsSynced = true;
      fAppliedLoop = m.loopEnabled;
      applyButtonRestColors(
        fWidgets.loopButton,
        m.loopEnabled ? loopOnColors : loopOffColors
      );
    }
  }

  void syncTimeline(const MainModel m) {
    auto st = fWidgets.timeline.state;
    const bool changed = st.durationUs != m.durationUs
      || st.markInUs != m.markInUs
      || st.markOutUs != m.markOutUs
      || st.posUs != m.positionUs;
    if (!changed) {
      return;
    }
    st.durationUs = m.durationUs;
    st.markInUs = m.markInUs;
    st.markOutUs = m.markOutUs;
    st.posUs = m.positionUs;
    fWidgets.timeline.markerOverlay.update(WidgetUpdateScope.visuals);
  }

  void syncScrollbar(const MainModel m) {
    if (fScrubDragging) {
      return;
    }
    const long maxMs = m.durationUs > 0 ? m.durationUs / 1000 : 0;
    const long rawPosMs = m.positionUs > 0 ? m.positionUs / 1000 : 0;
    const long posMs = rawPosMs > maxMs ? maxMs : rawPosMs;
    const long visMs = maxMs > 40 ? maxMs / 40 : 1;
    const long stepMs = m.frameDurationUs >= 1000
      ? m.frameDurationUs / 1000
      : 1;

    const auto sb = fScrollbarTracker.model;
    if (sb.min == 0 && sb.max == maxMs && sb.visibleSize == visMs
        && sb.stepSize == stepMs && sb.value == posMs) {
      return;
    }
    auto edit = fScrollbarTracker.edit();
    edit.updateMetrics(0, maxMs, visMs, stepMs, posMs);
    fScrollbarTracker.commit(edit);
  }
}

private:

void updateVisibility(Widget w, bool visible) {
  if (w.visible != visible) {
    w.visible = visible;
    w.update(WidgetUpdateScope.layout);
  }
}

void updateCaption(Widget w, string caption) {
  if (w.components.textLabel !is null
      && w.components.textLabel.caption != caption) {
    w.components.textLabel.caption = caption;
    w.update(WidgetUpdateScope.content);
  }
}

string formatSpeedTag(double speed) {
  import std.format : format;

  if (speed == 0.0) {
    return "0x";
  }
  if (speed == 0.5) {
    return "0.5x";
  }
  if (speed == -0.5) {
    return "-0.5x";
  }
  const long whole = cast(long) speed;
  if (speed == cast(double) whole) {
    return format("%dx", whole);
  }
  return format("%.1fx", speed);
}

string formatHudText(double speed, bool showSpeed, bool loopEnabled) {
  if (showSpeed && loopEnabled) {
    return formatSpeedTag(speed) ~ "  LOOP";
  }
  if (showSpeed) {
    return formatSpeedTag(speed);
  }
  if (loopEnabled) {
    return "LOOP";
  }
  return "";
}

string formatTimecodeLine(
  long posUs,
  long durUs,
  long fd,
  long frameIdx,
  double speed
) {
  import std.format : format;

  return format(
    "%s / %s  frame %d  [%s]",
    formatTimecodeUs(posUs, fd),
    formatTimecodeUs(durUs, fd),
    frameIdx,
    formatSpeedTag(speed)
  );
}

string formatMarksLine(long markInUs, long markOutUs, long durUs, long fd) {
  import std.format : format;

  return format(
    "In %s  Out %s  (Dur %s)",
    formatTimecodeUs(markInUs, fd),
    formatTimecodeUs(markOutUs, fd),
    formatTimecodeUs(durUs, fd)
  );
}

unittest {
  import yguilib.controls.button : ButtonComponent;
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());

  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker);
  auto view = new MainView(vp);

  assert(view.rootWidget() !is null);
  assert(view.fWidgets.noVideoLabel.visible);
  assert(!view.fWidgets.videoSurface.visible);
  assert(!view.fWidgets.hudBadge.visible);
  assert(view.fWidgets.playButton.components.textLabel.caption == "Play");
  assert(view.fWidgets.loopButton.components.textLabel.caption == "Loop");

  auto loopComp = view.fWidgets.loopButton.components.get!ButtonComponent();
  assert(loopComp !is null);
  assert(loopComp.style.normal == loopOffColors);

  auto m = modelTracker.edit();
  m.hasVideo = false;
  m.playing = true;
  m.speed = 2.0;
  m.positionUs = 1_040_000;
  m.durationUs = 10_000_000;
  m.frameDurationUs = 40_000;
  m.markInUs = 1_000_000;
  m.markOutUs = 6_000_000;
  m.loopEnabled = true;
  m.filename = "clip.mp4";
  modelTracker.commit(m);

  view.update();

  assert(view.fWidgets.noVideoLabel.visible);
  assert(!view.fWidgets.videoSurface.visible);
  assert(view.fWidgets.hudBadge.visible);
  assert(view.fWidgets.hudBadge.components.textLabel.caption == "2x  LOOP");
  assert(view.fWidgets.playButton.components.textLabel.caption == "Pause");
  assert(view.fWidgets.loopButton.components.textLabel.caption == "Loop: ON");
  assert(loopComp.style.normal == loopOnColors);
  assert(view.fWidgets.filenameLabel.components.textLabel.caption ==
    "clip.mp4");
  assert(view.fWidgets.timecodeLabel.components.textLabel.caption ==
    "00:00:01:01 / 00:00:10:00  frame 26  [2x]");
  assert(view.fWidgets.marksLabel.components.textLabel.caption ==
    "In 00:00:01:00  Out 00:00:06:00  (Dur 00:00:05:00)");
  assert(view.fWidgets.timeline.state.markInUs == 1_000_000);
  assert(view.fWidgets.timeline.state.markOutUs == 6_000_000);
  assert(sbTracker.model.max == 10_000);
  assert(sbTracker.model.value == 1_040);

  // While dragging, ScrollbarModel is not overwritten by update().
  view.scrubDragging(true);
  auto m2 = modelTracker.edit();
  m2.positionUs = 3_000_000;
  modelTracker.commit(m2);
  view.update();
  assert(sbTracker.model.value == 1_040);
  view.scrubDragging(false);
  auto m3 = modelTracker.edit();
  m3.positionUs = 3_500_000;
  modelTracker.commit(m3);
  view.update();
  assert(sbTracker.model.value == 3_500);
}

unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.video.clock : SystemClock;
  import yguilib.video.frame_queue : VideoFrameQueue;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  auto stream = new VideoStream(new VideoFrameQueue(2), new SystemClock());
  auto initModel = new MainModel();
  initModel.hasVideo = true;
  auto modelTracker = ModelTracker!MainModel(initModel);
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());

  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withStream(stream);
  auto view = new MainView(vp);

  assert(view.videoWidget().visible);
  assert(!view.fWidgets.noVideoLabel.visible);

  auto m = modelTracker.edit();
  m.hasVideo = false;
  modelTracker.commit(m);
  view.update();
  assert(!view.videoWidget().visible);
  assert(view.fWidgets.noVideoLabel.visible);
}
