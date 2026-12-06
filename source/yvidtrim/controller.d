/**
 * Main player controller handling keyboard shortcuts, view events, timers,
 * and smart-cut stdout command dumping.
 */
module yvidtrim.controller;

import std.path : baseName;
import yguilib.commands : CommandPayload, CommandPhase, CommandSource;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.controls.scrollbars : ScrollbarModel;
import yguilib.events : AppEvent;
import yguilib.events.builder : ViewAppEventBuilder;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.timercontrol : TimerId, invalidTimerId;
import yguilib.timers : TimerMode;
import yguilib.uisystem : UiSystem;
import yguilib.widget.dialog_layer_comp : DialogLayerEvents;
import yvidtrim.commands : isYvidtrimCommand, YvidtrimCommands;
import yvidtrim.media.player : PlayerSession;
import yvidtrim.media.probe : formatMediaInfoText, formatTimestampMs,
  KeyframeIndex, MediaInfo;
import yvidtrim.media.shuttle : kDwellDelayMs, ShuttleController,
  ShuttleState, shuttleTickIntervalMs;
import yvidtrim.model : MainModel, OverlayKind, ViewportUiMode;
import yvidtrim.smartcut.planner : buildSmartCutPlan, formatPlanForStdout,
  OutputPathRequest, resolveOutputPath, SmartCutPlan, SmartCutRequest;
import yvidtrim.smartcut.runner : ExportEventQueue, ExportRunner,
  ExportSnapshot, ExportStatus;
import yvidtrim.uitree.mainview : MainEvents;
import yvidtrim.timecode_parse : parseJumpTimecode;
import yvidtrim.version_info : yvidtrimVersionBanner;
import yvidtrim.view : MainView;

version (unittest) {
  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
  import yguilib.commands : CommandDef;
  import yvidtrim.commands : dispatchKeyForTest, fireForTest,
    registerYvidtrimCommands;
}

/// Interval in milliseconds for audio-only playback UI updates.
enum uint audioUiRefreshIntervalMs = 33;

/// Delay in milliseconds before showing the seek busy indicator.
enum uint busyShowDelayMs = 120;

/// Interval in milliseconds for the busy indicator spinner animation (~60 FPS).
enum uint busyAnimIntervalMs = 16;

/// Fluent parameters for constructing `MainController`.
struct MainControllerParams {
  /// Active UI system (non-null).
  UiSystem ui;
  /// Registered main-window event ids.
  MainEvents events;
  /// Main window view (non-null).
  MainView view;
  /// Shuttle and mark state machine (non-null).
  ShuttleController shuttle;
  /// Probed media metadata.
  MediaInfo mediaInfo;
  /// Video keyframe index.
  KeyframeIndex keyframes;
  /// Active player session (`@nullable` for headless unit tests).
  PlayerSession session;
  /// Explicit `-o`/`--output` path override (empty for auto-naming).
  string explicitOutput;
  /// Output directory override for auto-naming (empty for input dir).
  string outputDir;
  /// True when `-y`/`--overwrite` was supplied.
  bool overwrite;

  /// Tracked main application model (must be set via `withModelTracker`).
  ref ModelTracker!MainModel modelTracker() return {
    return fModelTracker.get;
  }

  /// Tracked scrollbar model (must be set via `withScrollbarTracker`).
  ref ModelTracker!ScrollbarModel scrollbarTracker() return {
    return fScrollbarTracker.get;
  }

  /// Sets the UI system (non-null).
  ref MainControllerParams withUi(UiSystem v) return {
    ui = v;
    return this;
  }

  /// Sets the main model tracker.
  ref MainControllerParams withModelTracker(
    ref ModelTracker!MainModel v
  ) return {
    fModelTracker = ModelTracker!MainModel.from(v);
    return this;
  }

  /// Sets the scrollbar model tracker.
  ref MainControllerParams withScrollbarTracker(
    ref ModelTracker!ScrollbarModel v
  ) return {
    fScrollbarTracker = ModelTracker!ScrollbarModel.from(v);
    return this;
  }

  /// Sets the registered main-window event ids.
  ref MainControllerParams withEvents(in MainEvents v) return {
    events = v;
    return this;
  }

  /// Sets the main view (non-null).
  ref MainControllerParams withView(MainView v) return {
    view = v;
    return this;
  }

  /// Sets the shuttle controller (non-null).
  ref MainControllerParams withShuttle(ShuttleController v) return {
    shuttle = v;
    return this;
  }

  /// Sets the probed media metadata.
  ref MainControllerParams withMediaInfo(MediaInfo v) return {
    mediaInfo = v;
    return this;
  }

  /// Sets the keyframe index.
  ref MainControllerParams withKeyframes(KeyframeIndex v) return {
    keyframes = v;
    return this;
  }

  /// Sets the player session (`@nullable`).
  ref MainControllerParams withSession(PlayerSession v) return {
    session = v;
    return this;
  }

  /// Sets the explicit output path override.
  ref MainControllerParams withExplicitOutput(string v) return {
    explicitOutput = v;
    return this;
  }

  /// Sets the output directory override for auto-named exports.
  ref MainControllerParams withOutputDir(string v) return {
    outputDir = v;
    return this;
  }

  /// Sets whether collision overwrite is enabled.
  ref MainControllerParams withOverwrite(bool v) return {
    overwrite = v;
    return this;
  }

private:
  import std.typecons : Nullable;

  Nullable!(ModelTracker!MainModel) fModelTracker;
  Nullable!(ModelTracker!ScrollbarModel) fScrollbarTracker;
}

/// Main application controller coordinating input, shuttle, view, and exit.
final class MainController : DefaultController {
public:
  @disable this();

  /// Constructs `MainController` from `params` and syncs initial state.
  this(ref MainControllerParams params) {
    assert(params.ui !is null, "UiSystem must not be null");
    assert(params.view !is null, "MainView must not be null");
    assert(params.shuttle !is null, "ShuttleController must not be null");
    super(params.ui);
    fModelTracker = ModelTracker!MainModel.from(params.modelTracker);
    fScrollbarTracker = ModelTracker!ScrollbarModel.from(
      params.scrollbarTracker
    );
    fEvents = params.events;
    fCommands = params.ui.commands().eventRegistry().set!YvidtrimCommands();
    fDialogEvents = params.ui.events().set!DialogLayerEvents();
    fView = params.view;
    fShuttle = params.shuttle;
    fMediaInfo = params.mediaInfo;
    fKeyframes = params.keyframes;
    fSession = params.session;
    fExplicitOutput = params.explicitOutput;
    fOutputDir = params.outputDir;
    fOverwrite = params.overwrite;
    fExportQueue = new ExportEventQueue(&postExportWakeEvent);
    fExportRunner = new ExportRunner(fExportQueue);
    ensureInfoTextPopulated();
    syncFullscreenModel(uiSystem.isFullscreen());
    syncFromShuttle();
  }

  invariant {
    assert(fView !is null);
    assert(fShuttle !is null);
    assert(fExportQueue !is null);
    assert(fExportRunner !is null);
  }

  override void onPop() {
    stopAllTimers();
    if (fExportQueue.currentStatus() == ExportStatus.running) {
      fExportRunner.requestCancel();
    }
    fExportRunner.waitForCompletion();
    if (fSession !is null) {
      fSession.close();
    }
  }

  override Effects update() {
    return fModelTracker.update() ? Effects.withView() : Effects();
  }

  override bool updateView() {
    fView.update();
    return true;
  }

  override Effects onTimer(TimerId id, float dt) {
    if (id == invalidTimerId) {
      return Effects();
    }
    if (id == fShuttleTimerId) {
      fShuttle.onShuttleTick(cast(double) dt);
      return syncFromShuttle()
        ? (Effects.withUpdate() | Effects.withView())
        : Effects.withView();
    }
    if (id == fDwellTimerId) {
      fDwellTimerId = invalidTimerId;
      fShuttle.onDwellTimer();
      return syncFromShuttle()
        ? (Effects.withUpdate() | Effects.withView())
        : Effects.withView();
    }
    if (id == fAudioUiTimerId) {
      fShuttle.onAudioUiTick();
      return syncFromShuttle()
        ? (Effects.withUpdate() | Effects.withView())
        : Effects.withView();
    }
    if (id == fBusyDelayTimerId) {
      return handleBusyDelayTimer();
    }
    if (id == fBusyAnimTimerId) {
      return handleBusyAnimTimer(dt);
    }
    return Effects();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.kind == AppEvent.Kind.windowEnterFullscreen
        || ev.kind == AppEvent.Kind.windowLeaveFullscreen) {
      syncFullscreenModel(ev.kind == AppEvent.Kind.windowEnterFullscreen);
      return forwardWindowRedrawEvent(ev);
    }
    if (ev.kind == AppEvent.Kind.windowResized
        || ev.kind == AppEvent.Kind.windowExposed
        || ev.kind == AppEvent.Kind.windowDisplayScaleChanged) {
      return forwardWindowRedrawEvent(ev);
    }
    if (ev.kind == AppEvent.Kind.view) {
      if (isYvidtrimCommand(fCommands, ev.view.id)) {
        return handleCommand(ev);
      }
      if (handleViewEvent(ev)) {
        return HandleResult.consumedUpdate();
      }
    }
    return super.handleEvent(ev);
  }

  /// True when marks differ from initial defaults and were not exported.
  bool shouldDumpOnExit() const {
    return fShuttle.shouldDumpOnExit();
  }

  /// Formats the smart-cut shell command(s) for the current marks.
  string formatExitDump() const {
    return formatPlanForStdout(buildCurrentSmartCutPlan());
  }

private:
  ModelTracker!MainModel fModelTracker;
  ModelTracker!ScrollbarModel fScrollbarTracker;
  const MainEvents fEvents;
  const YvidtrimCommands fCommands;
  const DialogLayerEvents fDialogEvents;
  MainView fView;
  ShuttleController fShuttle;
  MediaInfo fMediaInfo;
  KeyframeIndex fKeyframes;
  PlayerSession fSession;
  string fExplicitOutput;
  string fOutputDir;
  bool fOverwrite;
  ExportEventQueue fExportQueue;
  ExportRunner fExportRunner;
  bool fExportAutoScroll = true;

  TimerId fShuttleTimerId = invalidTimerId;
  TimerId fDwellTimerId = invalidTimerId;
  TimerId fAudioUiTimerId = invalidTimerId;
  TimerId fBusyDelayTimerId = invalidTimerId;
  TimerId fBusyAnimTimerId = invalidTimerId;
  bool fBusyVisible;
  uint fLastPresentedSeq;

  HandleResult forwardWindowRedrawEvent(AppEvent ev) {
    auto res = super.handleEvent(ev);
    if (res.effects == Effects()) {
      return HandleResult(Effects.withView(), res.consume);
    }
    return res;
  }

  /// Handles a command event (fired by a key binding or a button).
  HandleResult handleCommand(AppEvent ev) {
    const CommandPayload payload = ev.view.payload.get!CommandPayload();
    const EventId id = ev.view.id;
    if (payload.phase == CommandPhase.release) {
      handleShuttleRelease(id);
    } else if (id == fCommands.quit.id) {
      return HandleResult.consumedQuit();
    } else if (id == fCommands.escape.id) {
      return handleEscapeCommand();
    } else if (!handlePlaybackCommand(id, payload)
        && !handleStepCommand(id)
        && !handleMarkCommand(id)
        && !handleViewCommand(id)
        && !handleOverlayCommand(id)) {
      return HandleResult.nothing();
    }
    syncFromShuttle();
    return HandleResult.consumedUpdate();
  }

  /// Esc without a shown dialog (the barrier is off): leaves fullscreen.
  HandleResult handleEscapeCommand() {
    if (fModelTracker.model.activeOverlay == OverlayKind.none
        && uiSystem.isFullscreen()) {
      applyFullscreen(false);
      return HandleResult.consumedUpdate();
    }
    return HandleResult.nothing();
  }

  /// Dialog cancel (Esc while an overlay is shown): closes Help/Info, and
  /// the Export overlay only once the export finished.
  void handleOverlayCancel() {
    const auto m = fModelTracker.model;
    if (m.activeOverlay == OverlayKind.help
        || m.activeOverlay == OverlayKind.info
        || m.activeOverlay == OverlayKind.jumpTo
        || (m.activeOverlay == OverlayKind.exportLog && m.exportFinished)) {
      closeOverlay();
    }
  }

  /// Release of K, J or L (the K-held neighbor logic of J and L).
  void handleShuttleRelease(EventId id) {
    if (id == fCommands.shuttleK.id) {
      fShuttle.releaseK();
    } else if (id == fCommands.shuttleJ.id) {
      fShuttle.releaseKNeighbor(-1);
    } else if (id == fCommands.shuttleL.id) {
      fShuttle.releaseKNeighbor(1);
    }
  }

  bool handlePlaybackCommand(EventId id, in CommandPayload payload) {
    // With K held, J / L (keys only) step or slow-shuttle instead.
    const bool neighbor = fShuttle.state().kHeld
      && payload.source == CommandSource.key;
    if (id == fCommands.playPause.id) {
      fShuttle.togglePlayPause();
    } else if (id == fCommands.shuttleK.id) {
      fShuttle.pressK();
    } else if (id == fCommands.shuttleJ.id) {
      if (neighbor) {
        fShuttle.pressKNeighbor(-1);
      } else {
        fShuttle.pressJ();
      }
    } else if (id == fCommands.shuttleL.id) {
      if (neighbor) {
        fShuttle.pressKNeighbor(1);
      } else {
        fShuttle.pressL();
      }
    } else if (id == fCommands.toggleLoop.id) {
      fShuttle.toggleLoop();
    } else if (id == fCommands.mute.id) {
      fShuttle.toggleMute();
    } else {
      return false;
    }
    return true;
  }

  bool handleStepCommand(EventId id) {
    if (id == fCommands.stepFrameBack.id) {
      fShuttle.stepFrames(-1);
    } else if (id == fCommands.stepFrameFwd.id) {
      fShuttle.stepFrames(1);
    } else if (id == fCommands.stepSecondBack.id) {
      fShuttle.stepSeconds(-1);
    } else if (id == fCommands.stepSecondFwd.id) {
      fShuttle.stepSeconds(1);
    } else if (id == fCommands.jumpStart.id) {
      fShuttle.jumpToStart();
    } else if (id == fCommands.jumpEnd.id) {
      fShuttle.jumpToEnd();
    } else {
      return false;
    }
    return true;
  }

  bool handleMarkCommand(EventId id) {
    if (id == fCommands.markIn.id) {
      fShuttle.markInAtCurrent();
    } else if (id == fCommands.markOut.id) {
      fShuttle.markOutAtCurrent();
    } else if (id == fCommands.jumpMarkIn.id) {
      fShuttle.jumpToMarkIn();
    } else if (id == fCommands.jumpMarkOut.id) {
      fShuttle.jumpToMarkOut();
    } else {
      return false;
    }
    return true;
  }

  bool handleViewCommand(EventId id) {
    if (id == fCommands.fullscreen.id) {
      toggleFullscreen();
    } else if (id == fCommands.viewMode.id) {
      cycleViewportUiMode();
    } else {
      return false;
    }
    return true;
  }

  bool handleOverlayCommand(EventId id) {
    if (id == fCommands.info.id) {
      openOverlay(OverlayKind.info);
    } else if (id == fCommands.help.id) {
      openOverlay(OverlayKind.help);
    } else if (id == fCommands.jumpTo.id) {
      openJumpOverlay();
    } else if (id == fCommands.exportCut.id) {
      startExportOverlay();
    } else if (id == fCommands.dumpPlan.id) {
      dumpPlanToStdout();
    } else {
      return false;
    }
    return true;
  }

  bool handleViewEvent(AppEvent ev) {
    const EventId id = ev.view.id;
    if (fEvents.videoPresented.matches(ev)) {
      const p = fEvents.videoPresented.payload(ev);
      fShuttle.onPresented(p.ptsUs, p.generation);
    } else if (fEvents.videoEos.matches(ev)) {
      fShuttle.onEnd(fEvents.videoEos.payload(ev).generation);
    } else if (fEvents.timelineDrag.matches(ev)) {
      handleTimelineDrag(fEvents.timelineDrag.payload(ev).active);
    } else if (fEvents.timelineSeek.matches(ev)) {
      handleTimelineSeek(fEvents.timelineSeek.payload(ev).offset * 1000L);
    } else if (handleOverlayViewEvent(ev, id)) {
      return true;
    } else {
      return false;
    }
    syncFromShuttle();
    return true;
  }

  bool handleOverlayViewEvent(AppEvent ev, EventId id) {
    if (id == fEvents.exportUpdate) {
      handleExportUpdate();
      return true;
    }
    if (id == fEvents.overlayClose || id == fEvents.overlayBackdropClick) {
      const auto ov = fModelTracker.model.activeOverlay;
      if (ov == OverlayKind.help || ov == OverlayKind.info
          || ov == OverlayKind.jumpTo) {
        closeOverlay();
      }
      return true;
    }
    if (id == fDialogEvents.cancel) {
      handleOverlayCancel();
      return true;
    }
    if (id == fEvents.jumpEdited.id) {
      handleJumpEdited(fEvents.jumpEdited.payload(ev).text);
      return true;
    }
    if (id == fEvents.exportAction) {
      handleExportActionButton();
      return true;
    }
    if (id == fEvents.exportLogChanged) {
      return true;
    }
    return false;
  }

  void handleTimelineDrag(bool active) {
    fView.scrubDragging(active);
    if (active) {
      fShuttle.beginDrag();
    } else {
      fShuttle.endDrag();
    }
  }

  void handleTimelineSeek(long targetUs) {
    if (fShuttle.state().dragging) {
      fShuttle.scrubTo(targetUs);
      return;
    }
    fShuttle.beginDrag();
    fShuttle.scrubTo(targetUs);
    fShuttle.endDrag();
  }

  SmartCutPlan buildCurrentSmartCutPlan() const {
    const auto st = fShuttle.state();
    MediaInfo infoCopy = cloneMediaInfo(fMediaInfo);
    const string outPath = resolveOutputPath(
      OutputPathRequest()
        .withInputPath(infoCopy.path)
        .withExplicitOutput(fExplicitOutput)
        .withOutputDir(fOutputDir)
        .withOverwrite(fOverwrite)
        .withMarkInUs(st.markInUs)
        .withMarkOutUs(st.markOutUs)
    );
    SmartCutRequest req;
    req.withMediaInfo(infoCopy)
      .withKeyframes(fKeyframes)
      .withInputPath(infoCopy.path)
      .withOutputPath(outPath)
      .withMarkInUs(st.markInUs)
      .withMarkOutUs(st.markOutUs);
    return buildSmartCutPlan(req);
  }

  void dumpPlanToStdout() {
    printPlanToStdout(buildCurrentSmartCutPlan());
    fShuttle.markExported();
  }

  void printPlanToStdout(in SmartCutPlan plan) {
    import std.stdio : stdout, write;

    const string dump = formatPlanForStdout(plan);
    if (dump.length > 0) {
      write(dump);
      stdout.flush();
    }
  }

  void ensureInfoTextPopulated() {
    if (fModelTracker.model.infoText.length > 0
        || fMediaInfo.path.length == 0) {
      return;
    }
    auto m = fModelTracker.edit();
    m.infoText =
      formatMediaInfoText(fMediaInfo, fKeyframes)
      ~ "\n\n"
      ~ yvidtrimVersionBanner();
    fModelTracker.commit(m);
  }

  bool isExportRunning() const {
    const auto m = fModelTracker.model;
    return m.activeOverlay == OverlayKind.exportLog && !m.exportFinished;
  }

  /// Opens the `kind` overlay; a no-op while it is already open or an
  /// export runs (overlays close via dialog cancel, Close or backdrop).
  void openOverlay(OverlayKind kind) {
    if (isExportRunning() || fModelTracker.model.activeOverlay == kind) {
      return;
    }
    fShuttle.pause();
    fView.resetOverlayScroll(kind);
    auto m = fModelTracker.edit();
    m.activeOverlay = kind;
    fModelTracker.commit(m);
  }

  /// Opens the jump-to-timecode dialog preset with the current position.
  void openJumpOverlay() {
    if (isExportRunning() || !fModelTracker.model.hasVideo) {
      return;
    }
    fView.presetJumpText(formatTimestampMs(fShuttle.state().positionUs));
    auto m = fModelTracker.edit();
    m.jumpError = "";
    fModelTracker.commit(m);
    openOverlay(OverlayKind.jumpTo);
  }

  /// Applies the committed jump field text: a valid timecode seeks (clamped
  /// to the media) and closes the dialog; otherwise the field keeps its
  /// previous text and the dialog shows the reason.
  void handleJumpEdited(string text) {
    const parsed = parseJumpTimecode(text);
    if (!parsed.ok) {
      auto m = fModelTracker.edit();
      m.jumpError = parsed.error;
      fModelTracker.commit(m);
      return;
    }
    const long durUs = fShuttle.durationUs();
    handleTimelineSeek(durUs > 0 && parsed.us > durUs ? durUs : parsed.us);
    closeOverlay();
  }

  void closeOverlay() {
    auto m = fModelTracker.edit();
    m.activeOverlay = OverlayKind.none;
    fModelTracker.commit(m);
  }

  void startExportOverlay() {
    import std.format : format;

    if (isExportRunning()) {
      return;
    }
    fShuttle.pause();
    SmartCutPlan plan = buildCurrentSmartCutPlan();
    printPlanToStdout(plan);
    fShuttle.markExported();

    fExportAutoScroll = true;
    fView.clearExportLog();
    if (plan.warnings.length > 0) {
      string[] warnLines;
      warnLines.reserve(plan.warnings.length);
      foreach (w; plan.warnings) {
        warnLines ~= "Warning: " ~ w;
      }
      fView.appendExportLogLines(warnLines, fExportAutoScroll);
    }

    auto m = fModelTracker.edit();
    m.activeOverlay = OverlayKind.exportLog;
    m.exportStatus = ExportStatus.running;
    m.exportTitle = "Export: " ~ baseName(plan.outputPath);
    m.exportStepTitle = plan.steps.length > 0
      ? format("Step 1/%d: %s", plan.steps.length, plan.steps[0].description)
      : "Preparing export...";
    m.exportProgress = 0.0;
    m.exportProgressText = "0%  Starting...";
    m.exportFinished = false;
    fModelTracker.commit(m);

    fExportRunner.start(plan);
  }

  void handleExportActionButton() {
    const auto m = fModelTracker.model;
    if (m.activeOverlay != OverlayKind.exportLog) {
      return;
    }
    if (m.exportFinished) {
      closeOverlay();
    } else {
      fExportRunner.requestCancel();
      handleExportUpdate();
    }
  }

  void handleExportUpdate() {
    import std.format : format;

    const ExportSnapshot snap = fExportQueue.drain();
    if (snap.newLines.length > 0) {
      fView.appendExportLogLines(snap.newLines, fExportAutoScroll);
    }
    const bool finished = snap.status == ExportStatus.succeeded
      || snap.status == ExportStatus.failed
      || snap.status == ExportStatus.cancelled;
    auto m = fModelTracker.edit();
    m.exportStatus = snap.status;
    if (snap.stepCount > 0 && snap.stepDescription.length > 0) {
      m.exportStepTitle = format(
        "Step %d/%d: %s",
        snap.stepIndex + 1, snap.stepCount, snap.stepDescription
      );
    }
    m.exportProgress = snap.overallProgress;
    if (snap.progressText.length > 0) {
      m.exportProgressText = snap.progressText;
    }
    m.exportFinished = finished;
    fModelTracker.commit(m);
  }

  void postExportWakeEvent() nothrow {
    try {
      uiSystem.sendAppEvent(ViewAppEventBuilder(fEvents.exportUpdate).build());
    } catch (Throwable) {
    }
  }

  void toggleFullscreen() {
    applyFullscreen(!uiSystem.isFullscreen());
  }

  void applyFullscreen(bool enabled) {
    uiSystem.fullscreen(enabled);
    syncFullscreenModel(uiSystem.isFullscreen());
  }

  void syncFullscreenModel(bool enabled) {
    if (fModelTracker.model.fullscreen == enabled) {
      return;
    }
    auto m = fModelTracker.edit();
    m.fullscreen = enabled;
    fModelTracker.commit(m);
  }

  void cycleViewportUiMode() {
    auto m = fModelTracker.edit();
    m.viewportUiMode = nextViewportUiMode(fModelTracker.model.viewportUiMode);
    fModelTracker.commit(m);
  }

  bool syncFromShuttle() {
    syncTimers();
    syncModelFromShuttle();
    return syncScrollbarFromShuttle();
  }

  bool syncScrollbarFromShuttle() {
    const ShuttleState st = fShuttle.state();
    if (st.dragging) {
      return false;
    }
    const long durUs = fShuttle.durationUs();
    const long fdUs = fShuttle.frameDurationUs();
    const long maxMs = durUs > 0 ? durUs / 1000 : 0;
    const long rawPosMs = st.positionUs > 0 ? st.positionUs / 1000 : 0;
    const long posMs = rawPosMs > maxMs ? maxMs : rawPosMs;
    const long visMs = maxMs > 40 ? maxMs / 40 : 1;
    const long stepMs = fdUs >= 1000 ? fdUs / 1000 : 1;

    const auto sb = fScrollbarTracker.model;
    if (sb.min == 0 && sb.max == maxMs && sb.visibleSize == visMs
        && sb.stepSize == stepMs && sb.value == posMs) {
      return false;
    }
    auto edit = fScrollbarTracker.edit();
    edit.updateMetrics(0, maxMs, visMs, stepMs, posMs);
    fScrollbarTracker.commit(edit);
    return true;
  }

  void syncModelFromShuttle() {
    const ShuttleState st = fShuttle.state();
    const auto cur = fModelTracker.model;
    const bool hasVid = fShuttle.hasVideo();
    const long durUs = fShuttle.durationUs();
    const long fdUs = fShuttle.frameDurationUs();
    if (cur.hasVideo == hasVid && cur.playing == st.playing
        && cur.speed == st.speed && cur.positionUs == st.positionUs
        && cur.durationUs == durUs && cur.frameDurationUs == fdUs
        && cur.markInUs == st.markInUs && cur.markOutUs == st.markOutUs
        && cur.loopEnabled == st.loopEnabled && cur.muted == st.muted
        && cur.seekBusy == fBusyVisible) {
      return;
    }
    auto m = fModelTracker.edit();
    m.hasVideo = hasVid;
    m.playing = st.playing;
    m.speed = st.speed;
    m.positionUs = st.positionUs;
    m.durationUs = durUs;
    m.frameDurationUs = fdUs;
    m.markInUs = st.markInUs;
    m.markOutUs = st.markOutUs;
    m.loopEnabled = st.loopEnabled;
    m.muted = st.muted;
    m.seekBusy = fBusyVisible;
    fModelTracker.commit(m);
  }

  void syncTimers() {
    const ShuttleState st = fShuttle.state();
    const bool wantShuttle = st.needsShuttleTimer && !st.dragging;
    syncRepeatTimer(fShuttleTimerId, wantShuttle, shuttleTickIntervalMs);
    syncDwellTimer(st.needsDwellTimer);
    const bool wantAudioUi = st.needsAudioUiTimer && !st.dragging;
    syncRepeatTimer(fAudioUiTimerId, wantAudioUi, audioUiRefreshIntervalMs);
    syncBusyTimers(st.seekPending, st.presentedSeq);
  }

  void syncBusyTimers(bool pending, uint presentedSeq) {
    if (presentedSeq != fLastPresentedSeq) {
      fLastPresentedSeq = presentedSeq;
      stopTimer(fBusyDelayTimerId);
      stopTimer(fBusyAnimTimerId);
      fBusyVisible = false;
    }
    if (pending) {
      if (!fBusyVisible && fBusyDelayTimerId == invalidTimerId) {
        fBusyDelayTimerId = startTimer(busyShowDelayMs, TimerMode.oneShot);
      }
      return;
    }
    stopTimer(fBusyDelayTimerId);
    stopTimer(fBusyAnimTimerId);
    fBusyVisible = false;
  }

  Effects handleBusyDelayTimer() {
    fBusyDelayTimerId = invalidTimerId;
    if (!fShuttle.state().seekPending) {
      return Effects();
    }
    fBusyVisible = true;
    syncRepeatTimer(fBusyAnimTimerId, true, busyAnimIntervalMs);
    syncModelFromShuttle();
    return Effects.withUpdate() | Effects.withView();
  }

  Effects handleBusyAnimTimer(float dt) {
    if (!fBusyVisible || !fShuttle.state().seekPending) {
      stopTimer(fBusyAnimTimerId);
      return Effects();
    }
    fView.advanceBusyIndicator(dt);
    return Effects.withView();
  }

  void syncRepeatTimer(ref TimerId id, bool active, uint intervalMs) {
    if (active) {
      if (id == invalidTimerId) {
        id = startTimer(intervalMs, TimerMode.repeat);
      }
    } else {
      stopTimer(id);
    }
  }

  void syncDwellTimer(bool active) {
    if (active) {
      if (fDwellTimerId == invalidTimerId) {
        fDwellTimerId = startTimer(kDwellDelayMs, TimerMode.oneShot);
      }
    } else {
      stopTimer(fDwellTimerId);
    }
  }

  void stopAllTimers() {
    stopTimer(fShuttleTimerId);
    stopTimer(fDwellTimerId);
    stopTimer(fAudioUiTimerId);
    stopTimer(fBusyDelayTimerId);
    stopTimer(fBusyAnimTimerId);
  }
}

private:

ViewportUiMode nextViewportUiMode(ViewportUiMode mode) {
  final switch (mode) {
    case ViewportUiMode.full:
      return ViewportUiMode.videoOnly;
    case ViewportUiMode.videoOnly:
      return ViewportUiMode.videoTimeTopLeft;
    case ViewportUiMode.videoTimeTopLeft:
      return ViewportUiMode.videoTimeBottomRight;
    case ViewportUiMode.videoTimeBottomRight:
      return ViewportUiMode.full;
  }
}

MediaInfo cloneMediaInfo(in MediaInfo src) {
  MediaInfo copy;
  copy.path = src.path;
  copy.formatName = src.formatName;
  copy.durationUs = src.durationUs;
  copy.startTimeUs = src.startTimeUs;
  copy.bitRate = src.bitRate;
  copy.primaryVideoIndex = src.primaryVideoIndex;
  copy.primaryAudioIndex = src.primaryAudioIndex;
  copy.frameDurationUs = src.frameDurationUs;
  copy.lastPositionUs = src.lastPositionUs;
  copy.streams = src.streams.dup;
  return copy;
}

unittest {
  import std.string : indexOf;
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));
  ui.pushController(registerScrollableTextBox(ui));
  auto host = new FakeTransportHost();

  MediaInfo info;
  info.path = "/tmp/sample.mp4";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  info.lastPositionUs = 9_960_000;
  info.primaryVideoIndex = 0;
  StreamInfo vst;
  vst.index = 0;
  vst.kind = StreamKind.video;
  vst.codecName = "h264";
  info.streams = [vst];

  auto kf = KeyframeIndex([0L, 2_000_000L, 4_000_000L, 6_000_000L, 8_000_000L]);
  ShuttleParams sp;
  sp.withHost(host)
    .withKeyframes(kf)
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(info.lastPositionUs)
    .withHasVideo(true);
  auto shuttle = new ShuttleController(sp);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.events().registerSet!MainEvents("yvidtrim.main");
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events);
  auto view = new MainView(vp);

  MainControllerParams cp;
  cp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events)
    .withView(view)
    .withShuttle(shuttle)
    .withMediaInfo(info)
    .withKeyframes(kf);
  auto ctrl = new MainController(cp);

  HandleResult sendKey(AppEvent ev) {
    return dispatchKeyForTest(ctrl, ui, ev);
  }

  AppEvent keyEv(
    AppEvent.Kind kind,
    Keycode key,
    Scancode sc,
    ushort mod,
    bool rep
  ) {
    return AppEvent.keyEvent(kind, AppEvent.KeyData(1, key, sc, mod, rep));
  }

  // `x` is intentionally unused and must remain unhandled.
  auto xRes = sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.x, Scancode.x, 0, false)
  );
  assert(xRes == HandleResult.nothing());
  assert(!xRes.consume);

  // Space toggles play -> +1x, then pause -> 0x.
  assert(sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.space, Scancode.space, 0, false)
  ).consume);
  assert(shuttle.state().playing && shuttle.state().speed == 1.0);
  assert(sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.space, Scancode.space, 0, false)
  ).consume);
  assert(!shuttle.state().playing && shuttle.state().speed == 0.0);

  // J / L shuttle and timer lifecycle.
  assert(sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.l, Scancode.l, 0, false)
  ).consume);
  assert(shuttle.state().speed == 1.0);
  assert(ctrl.fShuttleTimerId == invalidTimerId);
  foreach (_; 0 .. 3) {
    sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.l, Scancode.l, 0, false)
    );
  }
  assert(shuttle.state().speed == 8.0);
  assert(ctrl.fShuttleTimerId != invalidTimerId);

  // K parks immediately and stops shuttle timer.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.k, Scancode.k, 0, false)
  );
  assert(shuttle.state().speed == 0.0);
  assert(ctrl.fShuttleTimerId == invalidTimerId);

  // K + tap L steps +1 frame; K + hold L -> dwell timer -> +0.5x.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.l, Scancode.l, 0, false)
  );
  assert(ctrl.fDwellTimerId != invalidTimerId);
  sendKey(
    keyEv(AppEvent.Kind.keyUp, Keycode.l, Scancode.l, 0, false)
  );
  assert(ctrl.fDwellTimerId == invalidTimerId);
  assert(shuttle.state().positionUs == 40_000);

  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.l, Scancode.l, 0, false)
  );
  const TimerId dwellId = ctrl.fDwellTimerId;
  assert(dwellId != invalidTimerId);
  assert(ctrl.onTimer(dwellId, 0.25f).view);
  assert(shuttle.state().speed == 0.5);
  sendKey(
    keyEv(AppEvent.Kind.keyUp, Keycode.l, Scancode.l, 0, false)
  );
  assert(shuttle.state().speed == 0.0);
  sendKey(
    keyEv(AppEvent.Kind.keyUp, Keycode.k, Scancode.k, 0, false)
  );

  // Step brackets, Shift+arrows, Home/End, marks auto-swap, Shift+I/O.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.rightbracket, Scancode.rightbracket,
      0, false)
  );
  assert(shuttle.state().positionUs == 80_000);
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.leftbracket, Scancode.leftbracket,
      0, false)
  );
  assert(shuttle.state().positionUs == 40_000);

  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.right, Scancode.right,
      Keymod.shift, false)
  );
  assert(shuttle.state().positionUs == 1_040_000);
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.o, Scancode.o, 0, false)
  );
  assert(shuttle.state().markOutUs == 1_040_000);

  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.right, Scancode.right,
      Keymod.shift, false)
  );
  // Setting In past Out auto-swaps.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.i, Scancode.i, 0, false)
  );
  assert(shuttle.state().markInUs == 1_040_000);
  assert(shuttle.state().markOutUs == 2_040_000);
  assert(ctrl.shouldDumpOnExit());
  assert(ctrl.formatExitDump().indexOf("ffmpeg") >= 0);

  // Shift+I / Shift+O jump to marks; Home / End jump to bounds.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.home, Scancode.home, 0, false)
  );
  assert(shuttle.state().positionUs == 0);
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.o, Scancode.o, Keymod.shift, false)
  );
  assert(shuttle.state().positionUs == 2_040_000);
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.i, Scancode.i, Keymod.shift, false)
  );
  assert(shuttle.state().positionUs == 1_040_000);
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.end, Scancode.end, 0, false)
  );
  assert(shuttle.state().positionUs == 9_960_000);

  // Shift+L toggles loop.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.l, Scancode.l, Keymod.shift, false)
  );
  assert(shuttle.state().loopEnabled);

  // Enter marks current marks as exported and clears exit-dump flag.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.return_, Scancode.return_, 0, false)
  );
  assert(!ctrl.shouldDumpOnExit());

  // Timeline drag + seek + quit.
  import yguilib.controls.scrollbars : DragState, ScrollPos;

  ctrl.handleEvent(events.timelineDrag.make(null, DragState(true)));
  assert(view.isScrubDragging());
  ctrl.handleEvent(events.timelineSeek.make(null, ScrollPos(3_000)));
  assert(shuttle.state().positionUs == 3_000_000);
  ctrl.handleEvent(events.timelineDrag.make(null, DragState(false)));
  assert(!view.isScrubDragging());

  auto qRes = sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.q, Scancode.q, 0, false)
  );
  assert(qRes.effects.quit);
  assert(qRes.consume);

  ctrl.onPop();
  assert(ctrl.fShuttleTimerId == invalidTimerId);
  assert(ctrl.fDwellTimerId == invalidTimerId);
  assert(ctrl.fAudioUiTimerId == invalidTimerId);
  assert(ctrl.fBusyDelayTimerId == invalidTimerId);
  assert(ctrl.fBusyAnimTimerId == invalidTimerId);
}

unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));
  ui.pushController(registerScrollableTextBox(ui));
  auto host = new FakeTransportHost();

  MediaInfo info;
  info.path = "/tmp/audio.mp3";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  info.lastPositionUs = 10_000_000;
  info.primaryAudioIndex = 0;
  StreamInfo ast;
  ast.index = 0;
  ast.kind = StreamKind.audio;
  ast.codecName = "mp3";
  info.streams = [ast];

  ShuttleParams sp;
  sp.withHost(host)
    .withKeyframes(KeyframeIndex.init)
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(info.lastPositionUs)
    .withHasVideo(false);
  auto shuttle = new ShuttleController(sp);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.events().registerSet!MainEvents("yvidtrim.main");
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events);
  auto view = new MainView(vp);

  MainControllerParams cp;
  cp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events)
    .withView(view)
    .withShuttle(shuttle)
    .withMediaInfo(info)
    .withKeyframes(KeyframeIndex.init);
  auto ctrl = new MainController(cp);

  HandleResult sendKey(AppEvent ev) {
    return dispatchKeyForTest(ctrl, ui, ev);
  }

  // Audio-only playback activates 33 ms UI refresh timer and stops on pause.
  ctrl.handleEvent(fireForTest(cmds.playPause));
  assert(shuttle.state().playing);
  assert(ctrl.fAudioUiTimerId != invalidTimerId);
  host.nowUs = 2_500_000;
  assert(ctrl.onTimer(ctrl.fAudioUiTimerId, 0.033f).view);
  assert(shuttle.state().positionUs == 2_500_000);

  ctrl.handleEvent(fireForTest(cmds.playPause));
  assert(!shuttle.state().playing);
  assert(ctrl.fAudioUiTimerId == invalidTimerId);

  ctrl.onPop();
}

unittest {
  import std.algorithm.searching : canFind;
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.widget.text_edit_comp : TextEditPayload;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));
  ui.pushController(registerScrollableTextBox(ui));
  auto host = new FakeTransportHost();

  MediaInfo info;
  info.path = "/tmp/overlay_sample.mp4";
  info.formatName = "mp4";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  info.lastPositionUs = 9_960_000;
  info.primaryVideoIndex = 0;
  StreamInfo vst;
  vst.index = 0;
  vst.kind = StreamKind.video;
  vst.codecName = "h264";
  vst.width = 1280;
  vst.height = 720;
  info.streams = [vst];

  auto kf = KeyframeIndex([0L, 5_000_000L]);
  ShuttleParams sp;
  sp.withHost(host)
    .withKeyframes(kf)
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(info.lastPositionUs)
    .withHasVideo(true);
  auto shuttle = new ShuttleController(sp);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.events().registerSet!MainEvents("yvidtrim.main");
  const dialogCancelEv = ui.events().set!DialogLayerEvents().cancel;
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events);
  auto view = new MainView(vp);

  MainControllerParams cp;
  cp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events)
    .withView(view)
    .withShuttle(shuttle)
    .withMediaInfo(info)
    .withKeyframes(kf);
  auto ctrl = new MainController(cp);

  HandleResult sendKey(AppEvent ev) {
    return dispatchKeyForTest(ctrl, ui, ev);
  }

  AppEvent keyEv(Keycode key, Scancode sc, ushort mod) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, key, sc, mod, false)
    );
  }

  assert(modelTracker.model.infoText.canFind("overlay_sample.mp4"));
  assert(modelTracker.model.infoText.canFind(yvidtrimVersionBanner()));

  // Dispatches like the event loop's controller pass, modal barrier
  // included, then syncs the view (shows/hides the overlay dialogs).
  HandleResult dispatch(AppEvent ev) {
    HandleResult res;
    if (!((ev.isKeyboardEvent() || ev.isMouseEvent()) && ui.modalActive())) {
      res = ev.isKeyboardEvent()
        ? dispatchKeyForTest(ctrl, ui, ev) : ctrl.handleEvent(ev);
    }
    view.update();
    return res;
  }

  HandleResult dispatchView(EventId id) {
    return dispatch(ViewAppEventBuilder(id).build());
  }

  HandleResult dispatchCommand(CommandDef def) {
    return dispatch(fireForTest(def));
  }

  AppEvent question = keyEv(Keycode.question, Scancode.slash,
    Keymod.shift);

  // Start playback, then open Help via `?` -> playback pauses immediately.
  dispatch(keyEv(Keycode.space, Scancode.space, 0));
  assert(shuttle.state().playing);
  dispatch(question);
  assert(!shuttle.state().playing);
  assert(modelTracker.model.activeOverlay == OverlayKind.help);
  assert(ui.modalActive());

  // The modal barrier blocks player keys and `?` while Help is open.
  assert(!dispatch(keyEv(Keycode.space, Scancode.space, 0)).consume);
  assert(!shuttle.state().playing);
  assert(!dispatch(question).consume);
  assert(modelTracker.model.activeOverlay == OverlayKind.help);
  // Opening Help again while it is open is a no-op.
  ctrl.handleEvent(fireForTest(cmds.help));
  assert(modelTracker.model.activeOverlay == OverlayKind.help);
  // Esc arrives as the dialog layer's cancel event and closes Help.
  dispatchView(dialogCancelEv);
  assert(modelTracker.model.activeOverlay == OverlayKind.none);
  assert(!ui.modalActive());

  // Help button opens Help (a second press keeps it open), backdrop click
  // dismisses it; the backdrop event comes from the shared dialog layer.
  assert(ui.dialogLayer().components.mouseEvent.mouseDown
    == events.overlayBackdropClick);
  dispatchCommand(cmds.help);
  assert(modelTracker.model.activeOverlay == OverlayKind.help);
  ctrl.handleEvent(fireForTest(cmds.help));
  assert(modelTracker.model.activeOverlay == OverlayKind.help);
  dispatchView(events.overlayBackdropClick);
  assert(modelTracker.model.activeOverlay == OverlayKind.none);

  // Ctrl+Alt+I opens Info and pauses playback; while open it is blocked;
  // the Close button dismisses it.
  dispatchCommand(cmds.playPause);
  assert(shuttle.state().playing);
  AppEvent ctrlAltI = keyEv(Keycode.i, Scancode.i,
    Keymod.ctrl | Keymod.alt);
  dispatch(ctrlAltI);
  assert(!shuttle.state().playing);
  assert(modelTracker.model.activeOverlay == OverlayKind.info);
  assert(!dispatch(ctrlAltI).consume);
  assert(modelTracker.model.activeOverlay == OverlayKind.info);
  dispatchView(events.overlayClose);
  assert(modelTracker.model.activeOverlay == OverlayKind.none);

  // Export running -> Esc/cancel/backdrop do not dismiss -> Cancel ->
  // cancel closes.
  dispatchCommand(cmds.playPause);
  assert(shuttle.state().playing);
  ctrl.fExportQueue.reset("/tmp/out.mp4", 1);
  ctrl.fExportQueue.pushStepUpdate(
    "frame=10 time=00:00:01.00", true, 0, "Stream copy", 0.5, "50%"
  );
  {
    shuttle.pause();
    auto m = modelTracker.edit();
    m.activeOverlay = OverlayKind.exportLog;
    m.exportStatus = ExportStatus.running;
    m.exportFinished = false;
    modelTracker.commit(m);
  }
  dispatchView(events.exportUpdate);
  assert(!shuttle.state().playing);
  assert(modelTracker.model.activeOverlay == OverlayKind.exportLog);
  assert(modelTracker.model.exportProgress == 0.5);
  assert(!modelTracker.model.exportFinished);
  assert(ui.modalActive());

  assert(!dispatch(keyEv(Keycode.escape, Scancode.escape, 0)).consume);
  dispatchView(dialogCancelEv);
  dispatchView(events.overlayBackdropClick);
  assert(modelTracker.model.activeOverlay == OverlayKind.exportLog);

  // Clicking Cancel transitions to cancelled & finished ("Close" button).
  dispatchView(events.exportAction);
  assert(modelTracker.model.exportStatus == ExportStatus.cancelled);
  assert(modelTracker.model.exportFinished);

  // Cancel (Esc) now dismisses the Export overlay (as does Close).
  dispatchView(dialogCancelEv);
  assert(modelTracker.model.activeOverlay == OverlayKind.none);
  assert(!ui.modalActive());

  // G opens the jump dialog preset with the current time; Esc closes it.
  dispatch(keyEv(Keycode.g, Scancode.g, 0));
  assert(modelTracker.model.activeOverlay == OverlayKind.jumpTo);
  dispatchView(dialogCancelEv);
  assert(modelTracker.model.activeOverlay == OverlayKind.none);

  // A rejected entry keeps the dialog open with the note; a valid one seeks
  // (clamped to the duration), clears the note and closes the dialog.
  AppEvent jumpEdit(string text) {
    return events.jumpEdited.make(null, TextEditPayload(text, 0, 0, 0));
  }
  dispatchCommand(cmds.jumpTo);
  dispatch(jumpEdit("60:60"));
  assert(modelTracker.model.activeOverlay == OverlayKind.jumpTo);
  assert(modelTracker.model.jumpError.length > 0);
  dispatch(jumpEdit("1.5"));
  assert(modelTracker.model.activeOverlay == OverlayKind.none);
  const long jumped = shuttle.state().positionUs;
  assert(jumped >= 1_460_000 && jumped <= 1_540_000);
  dispatchCommand(cmds.jumpTo);
  assert(modelTracker.model.jumpError.length == 0);
  dispatch(jumpEdit("99:"));
  assert(shuttle.state().positionUs > jumped
    && shuttle.state().positionUs <= shuttle.durationUs());
  assert(modelTracker.model.activeOverlay == OverlayKind.none);

  // Ctrl+Enter starts export, pauses playback, and marks marks exported.
  sendKey(keyEv(Keycode.right, Scancode.right, 0));
  sendKey(keyEv(Keycode.i, Scancode.i, 0));
  assert(ctrl.shouldDumpOnExit());
  sendKey(keyEv(Keycode.return_, Scancode.return_, Keymod.ctrl));
  assert(modelTracker.model.activeOverlay == OverlayKind.exportLog);
  assert(!ctrl.shouldDumpOnExit());

  ctrl.onPop();
}

unittest {
  import std.algorithm.searching : canFind;
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));
  ui.pushController(registerScrollableTextBox(ui));
  auto host = new FakeTransportHost();

  MediaInfo info;
  info.path = "/tmp/sample.mp4";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  info.lastPositionUs = 9_960_000;
  info.primaryVideoIndex = 0;
  StreamInfo vst;
  vst.index = 0;
  vst.kind = StreamKind.video;
  vst.codecName = "h264";
  info.streams = [vst];

  auto kf = KeyframeIndex([0L, 2_000_000L, 4_000_000L]);
  ShuttleParams sp;
  sp.withHost(host)
    .withKeyframes(kf)
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(info.lastPositionUs)
    .withHasVideo(true);
  auto shuttle = new ShuttleController(sp);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.events().registerSet!MainEvents("yvidtrim.main");
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events);
  auto view = new MainView(vp);

  MainControllerParams cp;
  cp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events)
    .withView(view)
    .withShuttle(shuttle)
    .withMediaInfo(info)
    .withKeyframes(kf)
    .withOutputDir("/tmp/yvidtrim_test_outdir");
  auto ctrl = new MainController(cp);

  HandleResult sendKey(AppEvent ev) {
    return dispatchKeyForTest(ctrl, ui, ev);
  }

  foreach (key; [Keycode.right, Keycode.i]) {
    dispatchKeyForTest(ctrl, ui, AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, key, key == Keycode.i ? Scancode.i : Scancode.right,
        0, false)
    ));
  }
  assert(ctrl.shouldDumpOnExit());
  assert(ctrl.formatExitDump().canFind("/tmp/yvidtrim_test_outdir/sample-"));
  ctrl.onPop();
}

unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));
  ui.pushController(registerScrollableTextBox(ui));
  auto host = new FakeTransportHost();

  MediaInfo info;
  info.path = "/tmp/sample.mp4";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  info.lastPositionUs = 9_960_000;
  info.primaryVideoIndex = 0;
  StreamInfo vst;
  vst.index = 0;
  vst.kind = StreamKind.video;
  vst.codecName = "h264";
  info.streams = [vst];

  auto kf = KeyframeIndex([0L, 2_000_000L]);
  ShuttleParams sp;
  sp.withHost(host)
    .withKeyframes(kf)
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(info.lastPositionUs)
    .withHasVideo(true);
  auto shuttle = new ShuttleController(sp);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.events().registerSet!MainEvents("yvidtrim.main");
  const dialogCancelEv = ui.events().set!DialogLayerEvents().cancel;
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events);
  auto view = new MainView(vp);

  MainControllerParams cp;
  cp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events)
    .withView(view)
    .withShuttle(shuttle)
    .withMediaInfo(info)
    .withKeyframes(kf);
  auto ctrl = new MainController(cp);

  HandleResult sendKey(AppEvent ev) {
    return dispatchKeyForTest(ctrl, ui, ev);
  }

  AppEvent keyEv(Keycode key, Scancode sc, ushort mod) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, key, sc, mod, false)
    );
  }

  // M key and Mute button toggle mute on shuttle, host, and model.
  assert(!modelTracker.model.muted && !host.isMuted);
  assert(sendKey(keyEv(Keycode.m, Scancode.m, 0)).consume);
  assert(modelTracker.model.muted && host.isMuted);
  assert(ctrl.handleEvent(fireForTest(cmds.mute))
    .consume);
  assert(!modelTracker.model.muted && !host.isMuted);

  // Dispatches like the event loop's controller pass, modal barrier
  // included, then syncs the view (shows/hides the overlay dialogs).
  HandleResult dispatch(AppEvent ev) {
    HandleResult res;
    if (!((ev.isKeyboardEvent() || ev.isMouseEvent()) && ui.modalActive())) {
      res = ev.isKeyboardEvent()
        ? dispatchKeyForTest(ctrl, ui, ev) : ctrl.handleEvent(ev);
    }
    view.update();
    return res;
  }

  // F and Full button toggle fullscreen; Esc exits fullscreen after overlays.
  assert(!ui.isFullscreen() && !modelTracker.model.fullscreen);
  assert(dispatch(keyEv(Keycode.f, Scancode.f, 0)).consume);
  assert(ui.isFullscreen() && modelTracker.model.fullscreen);

  // Esc (as dialog cancel) dismisses Help first, keeping fullscreen.
  assert(dispatch(keyEv(Keycode.question, Scancode.slash, Keymod.shift))
    .consume);
  assert(modelTracker.model.activeOverlay == OverlayKind.help);
  assert(!dispatch(keyEv(Keycode.escape, Scancode.escape, 0)).consume);
  assert(modelTracker.model.activeOverlay == OverlayKind.help);
  assert(dispatch(ViewAppEventBuilder(dialogCancelEv).build()).consume);
  assert(modelTracker.model.activeOverlay == OverlayKind.none);
  assert(ui.isFullscreen() && modelTracker.model.fullscreen);

  // Esc with no overlay exits fullscreen; next Esc is unhandled.
  assert(dispatch(keyEv(Keycode.escape, Scancode.escape, 0)).consume);
  assert(!ui.isFullscreen() && !modelTracker.model.fullscreen);
  auto escPlain = dispatch(keyEv(Keycode.escape, Scancode.escape, 0));
  assert(escPlain == HandleResult.nothing());

  // Full button and WM fullscreen events sync model state.
  assert(
    ctrl.handleEvent(fireForTest(cmds.fullscreen))
      .consume
  );
  assert(ui.isFullscreen() && modelTracker.model.fullscreen);
  auto leaveRes = ctrl.handleEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowLeaveFullscreen, AppEvent.WindowData(1, 1280, 720, 1.0f)
  ));
  assert(leaveRes.effects.view);
  assert(!modelTracker.model.fullscreen);
  auto enterRes = ctrl.handleEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowEnterFullscreen,
    AppEvent.WindowData(1, 1920, 1080, 1.0f)
  ));
  assert(enterRes.effects.view);
  assert(modelTracker.model.fullscreen);

  // V cycles all 4 ViewportUiMode states while preserving playback & overlays.
  assert(modelTracker.model.viewportUiMode == ViewportUiMode.full);
  assert(sendKey(keyEv(Keycode.space, Scancode.space, 0)).consume);
  assert(shuttle.state().playing);

  assert(sendKey(keyEv(Keycode.v, Scancode.v, 0)).consume);
  assert(modelTracker.model.viewportUiMode == ViewportUiMode.videoOnly);
  assert(shuttle.state().playing);

  assert(sendKey(keyEv(Keycode.v, Scancode.v, 0)).consume);
  assert(modelTracker.model.viewportUiMode == ViewportUiMode.videoTimeTopLeft);

  assert(sendKey(keyEv(Keycode.v, Scancode.v, 0)).consume);
  assert(
    modelTracker.model.viewportUiMode == ViewportUiMode.videoTimeBottomRight
  );

  // Help overlay blocks V while open; closing restores V cycling back to full.
  assert(dispatch(keyEv(Keycode.question, Scancode.slash, Keymod.shift))
    .consume);
  assert(modelTracker.model.activeOverlay == OverlayKind.help);
  auto blockedV = dispatch(keyEv(Keycode.v, Scancode.v, 0));
  assert(blockedV == HandleResult.nothing());
  assert(
    modelTracker.model.viewportUiMode == ViewportUiMode.videoTimeBottomRight
  );
  assert(dispatch(ViewAppEventBuilder(dialogCancelEv).build()).consume);
  assert(dispatch(keyEv(Keycode.v, Scancode.v, 0)).consume);
  assert(modelTracker.model.viewportUiMode == ViewportUiMode.full);

  ctrl.onPop();
}

// Help/Info overlay scroll keys & wheel are kept from MainController by the
// modal barrier (no shuttle), while j/k drive shuttle once Help is closed.
unittest {
  import yguilib.controls.common : findWidgetView;
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox,
    ScrollableTextBoxEvents,
    ScrollableTextBoxWidgetView, scrollableTextBoxWidgetViewName;
  import yguilib.widget.internal.scroll_textbox_key_system :
    ScrollableTextBoxKeySystem;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.render.render_types : PointF, RectF;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widget : Widget;
  import yguilib.widget.scroll_components : ScrollableArea;
  import yguilib.widget.system : WidgetSystemContext;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));
  auto stbCtrl = registerScrollableTextBox(ui);
  ui.pushController(stbCtrl);
  auto host = new FakeTransportHost();

  MediaInfo info;
  info.path = "/tmp/scroll_overlay.mp4";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  info.lastPositionUs = 9_960_000;
  info.primaryVideoIndex = 0;
  StreamInfo vst;
  vst.index = 0;
  vst.kind = StreamKind.video;
  vst.codecName = "h264";
  info.streams = [vst];

  auto kf = KeyframeIndex([0L, 2_000_000L]);
  ShuttleParams sp;
  sp.withHost(host)
    .withKeyframes(kf)
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(info.lastPositionUs)
    .withHasVideo(true);
  auto shuttle = new ShuttleController(sp);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.events().registerSet!MainEvents("yvidtrim.main");
  const dialogCancelEv = ui.events().set!DialogLayerEvents().cancel;
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events);
  auto view = new MainView(vp);

  MainControllerParams cp;
  cp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events)
    .withView(view)
    .withShuttle(shuttle)
    .withMediaInfo(info)
    .withKeyframes(kf);
  auto ctrl = new MainController(cp);

  HandleResult sendKey(AppEvent ev) {
    return dispatchKeyForTest(ctrl, ui, ev);
  }

  Widget findByName(Widget w, string targetName) {
    if (w is null) {
      return null;
    }
    if (w.name == targetName) {
      return w;
    }
    foreach (c; w.children) {
      if (Widget found = findByName(c, targetName)) {
        return found;
      }
    }
    return null;
  }

  AppEvent keyEv(Keycode key, Scancode sc, ushort mod) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, key, sc, mod, false)
    );
  }

  auto keySys = ui.findWidgetSystem!ScrollableTextBoxKeySystem();
  assert(keySys !is null);

  // Capture -> controllers (with modal barrier) -> bubble (keySys).
  HandleResult dispatch(AppEvent ev) {
    WidgetSystemContext ctx;
    ctx.host = ui;
    ctx.root = view.rootWidget();
    if (keySys.handleCaptureEvent(ev, ctx).consumed) {
      return HandleResult.consumed();
    }
    const bool blocked = (ev.isKeyboardEvent() || ev.isMouseEvent()) &&
      ui.modalActive();
    if (!blocked) {
      auto res = ev.isKeyboardEvent()
        ? dispatchKeyForTest(ctrl, ui, ev) : ctrl.handleEvent(ev);
      if (res.consume) {
        return res;
      }
    }
    auto stbRes = stbCtrl.handleEvent(ev);
    if (stbRes.consume) {
      return stbRes;
    }
    if (keySys.handleEvent(ev, ctx).consumed) {
      return HandleResult.consumed();
    }
    return HandleResult.nothing();
  }

  Widget dialogLayer = findByName(view.rootWidget(), "dialogLayer");
  Widget helpCard = findByName(dialogLayer, "helpCard");
  Widget helpBox = findByName(helpCard, "helpTextBox");
  assert(dialogLayer !is null && helpCard !is null && helpBox !is null);
  assert(ui.dialogLayer() is dialogLayer);
  dialogLayer.rect = RectF(0, 0, 1280, 720);
  helpCard.rect = RectF(320, 120, 640, 480);
  helpBox.rect = RectF(16, 56, 608, 408);

  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );
  Widget area = stbv.scrollArea(helpBox);
  assert(area !is null);
  stbCtrl.handleEvent(
    ViewAppEventBuilder(
      ui.events().set!ScrollableTextBoxEvents().areaChanged
    )
      .widget(area)
      .viewWidget(helpBox)
      .payload(ScrollableArea.AppEventViewValue.pack(
        PointF(560, 1000), PointF(560, 400), PointF(0, 0)
      ))
      .build()
  );

  // Open Help overlay and confirm j/k/Up/Down/PgDn/PgUp/Ctrl+Home/End scroll.
  assert(
    dispatch(keyEv(Keycode.question, Scancode.slash, Keymod.shift)).consume
  );
  view.update();
  assert(dialogLayer.visible && helpCard.visible);
  assert(dispatch(keyEv(Keycode.j, Scancode.j, 0)).consume);
  assert(area.components.scrollableArea.offset.y == 24.0f);
  assert(shuttle.state().speed == 0.0);

  assert(dispatch(keyEv(Keycode.down, Scancode.down, 0)).consume);
  assert(area.components.scrollableArea.offset.y == 48.0f);
  assert(dispatch(keyEv(Keycode.k, Scancode.k, 0)).consume);
  assert(area.components.scrollableArea.offset.y == 24.0f);
  assert(dispatch(keyEv(Keycode.up, Scancode.up, 0)).consume);
  assert(area.components.scrollableArea.offset.y == 0.0f);
  assert(dispatch(keyEv(Keycode.pagedown, Scancode.pagedown, 0)).consume);
  assert(area.components.scrollableArea.offset.y == 400.0f);
  assert(dispatch(keyEv(Keycode.pageup, Scancode.pageup, 0)).consume);
  assert(area.components.scrollableArea.offset.y == 0.0f);
  assert(dispatch(keyEv(Keycode.end, Scancode.end, Keymod.ctrl)).consume);
  assert(area.components.scrollableArea.offset.y == 600.0f);
  assert(dispatch(keyEv(Keycode.home, Scancode.home, Keymod.ctrl)).consume);
  assert(area.components.scrollableArea.offset.y == 0.0f);

  // Wheel view event over helpBox scrolls (dispatched by InputSystem).
  import yguilib.widget.input_components : MouseEvent;

  assert(dispatch(
    ViewAppEventBuilder(ui.events().set!ScrollableTextBoxEvents().mouseWheel)
      .widget(helpBox)
      .viewWidget(helpBox)
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(
          64.0f, 124.0f, 0, true, 0.0f, -1.0f, 400.0f, 300.0f
        )
      ))
      .build()
  ).consume);
  assert(area.components.scrollableArea.offset.y == 40.0f);

  // Close Help: j/k now control J-K-L shuttle rather than scrolling Help.
  assert(dispatch(ViewAppEventBuilder(dialogCancelEv).build()).consume);
  view.update();
  assert(!dialogLayer.visible && !helpCard.visible);
  assert(dispatch(keyEv(Keycode.j, Scancode.j, 0)).consume);
  assert(shuttle.state().speed == -1.0);
  assert(dispatch(keyEv(Keycode.k, Scancode.k, 0)).consume);
  assert(shuttle.state().speed == 0.0);
  assert(area.components.scrollableArea.offset.y == 40.0f);

  ctrl.onPop();
}

// Seek busy indicator debounce, animation timer, and presentation/EOS cleanup.
unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));
  ui.pushController(registerScrollableTextBox(ui));
  auto host = new FakeTransportHost();

  MediaInfo info;
  info.path = "/tmp/busy_sample.mp4";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  info.lastPositionUs = 9_960_000;
  info.primaryVideoIndex = 0;
  StreamInfo vst;
  vst.index = 0;
  vst.kind = StreamKind.video;
  vst.codecName = "h264";
  info.streams = [vst];

  auto kf = KeyframeIndex([0L, 2_000_000L, 4_000_000L]);
  ShuttleParams sp;
  sp.withHost(host)
    .withKeyframes(kf)
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(info.lastPositionUs)
    .withHasVideo(true);
  auto shuttle = new ShuttleController(sp);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.events().registerSet!MainEvents("yvidtrim.main");
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events);
  auto view = new MainView(vp);

  MainControllerParams cp;
  cp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events)
    .withView(view)
    .withShuttle(shuttle)
    .withMediaInfo(info)
    .withKeyframes(kf);
  auto ctrl = new MainController(cp);

  HandleResult sendKey(AppEvent ev) {
    return dispatchKeyForTest(ctrl, ui, ev);
  }

  import yguilib.controls.scrollbars : DragState, ScrollPos;
  import yguilib.widget.video_components : VideoEos, VideoPresented;

  AppEvent presentedEv(long ptsUs, uint gen) {
    return events.videoPresented.make(null, VideoPresented(ptsUs, gen));
  }

  AppEvent eosEv(uint gen) {
    return events.videoEos.make(null, VideoEos(gen));
  }

  // Fast seek presented before debounce delay never shows busy indicator.
  ctrl.handleEvent(events.timelineDrag.make(null, DragState(true)));
  ctrl.handleEvent(events.timelineSeek.make(null, ScrollPos(2_000)));
  assert(!modelTracker.model.seekBusy);
  assert(ctrl.fBusyDelayTimerId != invalidTimerId);
  assert(ctrl.fBusyAnimTimerId == invalidTimerId);
  const uint genFast = host.lastGeneration;
  ctrl.handleEvent(presentedEv(2_000_000, genFast));
  assert(!modelTracker.model.seekBusy);
  assert(ctrl.fBusyDelayTimerId == invalidTimerId);
  assert(ctrl.fBusyAnimTimerId == invalidTimerId);

  // Slow seek: delay timer fires -> busy becomes visible and animates.
  ctrl.handleEvent(events.timelineSeek.make(null, ScrollPos(4_000)));
  const TimerId delayId = ctrl.fBusyDelayTimerId;
  assert(delayId != invalidTimerId);
  // Subsequent scrub while pending keeps the existing delay timer.
  ctrl.handleEvent(events.timelineSeek.make(null, ScrollPos(5_000)));
  assert(ctrl.fBusyDelayTimerId == delayId);
  assert(ctrl.onTimer(delayId, 0.12f).view);
  assert(ctrl.fBusyDelayTimerId == invalidTimerId);
  assert(modelTracker.model.seekBusy);
  assert(ctrl.fBusyAnimTimerId != invalidTimerId);
  assert(ctrl.onTimer(ctrl.fBusyAnimTimerId, 0.016f).view);

  // Matching presentation hides busy indicator and stops animation timer.
  const uint genSlow = host.lastGeneration;
  ctrl.handleEvent(presentedEv(5_000_000, genSlow));
  assert(!modelTracker.model.seekBusy);
  assert(ctrl.fBusyDelayTimerId == invalidTimerId);
  assert(ctrl.fBusyAnimTimerId == invalidTimerId);

  // EOS for pending generation also clears busy indicator.
  ctrl.handleEvent(events.timelineDrag.make(null, DragState(false)));
  const TimerId endDelayId = ctrl.fBusyDelayTimerId;
  assert(endDelayId != invalidTimerId);
  assert(ctrl.onTimer(endDelayId, 0.12f).view);
  assert(modelTracker.model.seekBusy);
  ctrl.handleEvent(eosEv(host.lastGeneration));
  assert(!modelTracker.model.seekBusy);
  assert(ctrl.fBusyAnimTimerId == invalidTimerId);

  // Rewind -1x: presenting a frame resets busy even when deferred seek fires.
  shuttle.stepSeconds(4);
  ctrl.handleEvent(presentedEv(4_000_000, host.lastGeneration));
  ctrl.handleEvent(fireForTest(cmds.shuttleJ));
  assert(ctrl.fShuttleTimerId != invalidTimerId);
  assert(ctrl.onTimer(ctrl.fShuttleTimerId, 0.06f).view);
  const uint rewindGen1 = host.lastGeneration;
  const TimerId rewindDelay1 = ctrl.fBusyDelayTimerId;
  assert(rewindDelay1 != invalidTimerId);
  // Second tick while pending defers seek; delay timer shows busy.
  assert(ctrl.onTimer(ctrl.fShuttleTimerId, 0.06f).view);
  assert(ctrl.onTimer(rewindDelay1, 0.12f).view);
  assert(modelTracker.model.seekBusy);
  // Presentation hides busy and starts a fresh delay timer for catch-up seek.
  ctrl.handleEvent(presentedEv(3_940_000, rewindGen1));
  assert(!modelTracker.model.seekBusy);
  assert(ctrl.fBusyAnimTimerId == invalidTimerId);
  assert(ctrl.fBusyDelayTimerId != invalidTimerId);
  assert(host.lastGeneration > rewindGen1);

  ctrl.onPop();
}

// Regression: audio-only playback and long-GOP video rewind must update
// ScrollbarModel from MainController so ScrollbarWidgetViewController moves
// the thumb on every timer tick, not only on videoPresented/keyframe events.
unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  // 1. Audio-only playback advances ScrollbarModel on every audio UI tick.
  {
    auto ui = makeHeadlessUiSystem();
    auto sbCtrl = registerScrollbars(ui);
    ui.pushController(sbCtrl);
    ui.pushController(registerVirtList(ui));
    ui.pushController(registerScrollableTextBox(ui));
    auto host = new FakeTransportHost();

    MediaInfo info;
    info.path = "/tmp/audio_only.m4a";
    info.durationUs = 10_000_000;
    info.frameDurationUs = 40_000;
    info.lastPositionUs = 10_000_000;
    info.primaryAudioIndex = 0;
    StreamInfo ast;
    ast.index = 0;
    ast.kind = StreamKind.audio;
    ast.codecName = "aac";
    info.streams = [ast];

    ShuttleParams sp;
    sp.withHost(host)
      .withKeyframes(KeyframeIndex.init)
      .withDurationUs(info.durationUs)
      .withFrameDurationUs(info.frameDurationUs)
      .withLastPositionUs(info.lastPositionUs)
      .withHasVideo(false);
    auto shuttle = new ShuttleController(sp);

    const cmds = registerYvidtrimCommands(ui);
    const events = ui.events().registerSet!MainEvents("yvidtrim.main");
    auto modelTracker = ModelTracker!MainModel(new MainModel());
    auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
    MainViewParams vp;
    vp.withUi(ui)
      .withModelTracker(modelTracker)
      .withScrollbarTracker(sbTracker)
      .withEvents(events);
    auto view = new MainView(vp);

    MainControllerParams cp;
    cp.withUi(ui)
      .withModelTracker(modelTracker)
      .withScrollbarTracker(sbTracker)
      .withEvents(events)
      .withView(view)
      .withShuttle(shuttle)
      .withMediaInfo(info)
      .withKeyframes(KeyframeIndex.init);
    auto ctrl = new MainController(cp);

  HandleResult sendKey(AppEvent ev) {
    return dispatchKeyForTest(ctrl, ui, ev);
  }

    assert(sbTracker.model.max == 10_000);
    assert(sbTracker.model.value == 0);
    sbCtrl.update();

    ctrl.handleEvent(fireForTest(cmds.playPause));
    assert(ctrl.fAudioUiTimerId != invalidTimerId);

    host.nowUs = 1_500_000;
    assert(ctrl.onTimer(ctrl.fAudioUiTimerId, 0.033f).view);
    assert(sbTracker.model.value == 1_500);
    assert(sbCtrl.update().view);
    assert(sbCtrl.updateView());

    host.nowUs = 4_250_000;
    assert(ctrl.onTimer(ctrl.fAudioUiTimerId, 0.033f).view);
    assert(sbTracker.model.value == 4_250);
    assert(sbCtrl.update().view);

    // While dragging, controller does not overwrite ScrollbarModel.
    import yguilib.controls.scrollbars : DragState, ScrollPos;

    ctrl.handleEvent(events.timelineDrag.make(null, DragState(true)));
    ctrl.handleEvent(events.timelineSeek.make(null, ScrollPos(6_000)));
    assert(sbTracker.model.value == 4_250);
    ctrl.handleEvent(events.timelineDrag.make(null, DragState(false)));
    assert(sbTracker.model.value == 6_000);

    ctrl.onPop();
  }

  // 2. Long-GOP video rewind updates ScrollbarModel between keyframes even
  //    when no new keyframe seek or videoPresented event occurs.
  {
    auto ui = makeHeadlessUiSystem();
    auto sbCtrl = registerScrollbars(ui);
    ui.pushController(sbCtrl);
    ui.pushController(registerVirtList(ui));
    ui.pushController(registerScrollableTextBox(ui));
    auto host = new FakeTransportHost();

    MediaInfo info;
    info.path = "/tmp/long_gop.mp4";
    info.durationUs = 30_000_000;
    info.frameDurationUs = 40_000;
    info.lastPositionUs = 29_960_000;
    info.primaryVideoIndex = 0;
    StreamInfo vst;
    vst.index = 0;
    vst.kind = StreamKind.video;
    vst.codecName = "h264";
    info.streams = [vst];

    auto kf = KeyframeIndex([0L, 10_000_000L, 20_000_000L]);
    ShuttleParams sp;
    sp.withHost(host)
      .withKeyframes(kf)
      .withDurationUs(info.durationUs)
      .withFrameDurationUs(info.frameDurationUs)
      .withLastPositionUs(info.lastPositionUs)
      .withHasVideo(true);
    auto shuttle = new ShuttleController(sp);

    const cmds = registerYvidtrimCommands(ui);
    const events = ui.events().registerSet!MainEvents("yvidtrim.main");
    auto modelTracker = ModelTracker!MainModel(new MainModel());
    auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
    MainViewParams vp;
    vp.withUi(ui)
      .withModelTracker(modelTracker)
      .withScrollbarTracker(sbTracker)
      .withEvents(events);
    auto view = new MainView(vp);

    MainControllerParams cp;
    cp.withUi(ui)
      .withModelTracker(modelTracker)
      .withScrollbarTracker(sbTracker)
      .withEvents(events)
      .withView(view)
      .withShuttle(shuttle)
      .withMediaInfo(info)
      .withKeyframes(kf);
    auto ctrl = new MainController(cp);

  HandleResult sendKey(AppEvent ev) {
    return dispatchKeyForTest(ctrl, ui, ev);
  }

    shuttle.stepSeconds(18);
    ctrl.handleEvent(fireForTest(cmds.shuttleJ));
    ctrl.handleEvent(fireForTest(cmds.shuttleJ));
    assert(shuttle.state().speed == -2.0);
    assert(ctrl.fShuttleTimerId != invalidTimerId);
    sbCtrl.update();

    // First tick dispatches keyframe seek to 10s and moves thumb to 17.0s.
    assert(ctrl.onTimer(ctrl.fShuttleTimerId, 0.5f).view);
    const size_t seeksAfterFirst = host.seeks.length;
    assert(sbTracker.model.value == 17_000);
    assert(sbCtrl.update().view);

    // Subsequent ticks stay within the same 10s..20s GOP (no new seek),
    // yet ScrollbarModel still advances smoothly on every tick.
    assert(ctrl.onTimer(ctrl.fShuttleTimerId, 0.5f).view);
    assert(host.seeks.length == seeksAfterFirst);
    assert(sbTracker.model.value == 16_000);
    assert(sbCtrl.update().view);

    assert(ctrl.onTimer(ctrl.fShuttleTimerId, 0.5f).view);
    assert(host.seeks.length == seeksAfterFirst);
    assert(sbTracker.model.value == 15_000);
    assert(sbCtrl.update().view);

    ctrl.onPop();
  }
}
