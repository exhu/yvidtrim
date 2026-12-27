/**
 * Main player controller handling keyboard shortcuts, view events, timers,
 * and export (smart cut or re-encode) with stdout command dumping.
 */
module yvidtrim.controller;

import std.math : abs;
import std.path : baseName, dirName;
import yguilib.commands.registry : CommandPayload, CommandPhase, CommandSource;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.controls.combobox : ComboBoxEvents, ComboBoxSelection;
import yguilib.controls.dialog : showDialog;
import yguilib.controls.file_dialog : FileDialogResult, showFileDialog;
import yguilib.controls.message_box : MessageBoxBuilder, MessageBoxButtons,
  MessageBoxIcon, MessageBoxResult;
import yguilib.controls.scrollbars : ScrollbarModel;
import yguilib.controls.tabcontrol : TabIndex;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : Keycode;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : PointF, RectF;
import yguilib.settings : MouseOpenAction, UiSettingsModel;
import yguilib.theme : ControlLook, ThemeKind, ThemeModel;
import yguilib.timers : invalidTimerId, TimerId, TimerMode;
import yguilib.uisystem : UiSystem;
import yguilib.utils.uiscale : stepUiScalePercent, UiScaleController;
import yguilib.widgets.dialog_layer_comp : DialogLayerEvents;
import yguilib.widgets.input_comp : MouseEvent;
import yguilib.widgets.widget : Widget;
import yvidtrim.commands : isYvidtrimCommand, YvidtrimCommands;
import yvidtrim.crop_selection : applyCropDrag, CropAxis, CropDragHandle,
  CropDragState, hitTestCropHandle, parseCropInt;
import yvidtrim.media.player : PlayerSession, PlayerSessionParams;
import yvidtrim.media.probe : formatMediaInfoText, formatTimestampMs,
  KeyframeIndex, MediaInfo, probeMediaFile, ProbeResult, seekUsFromFrame;
import yvidtrim.media.shuttle : kDwellDelayMs, ShuttleController,
  ShuttleParams, ShuttleState, shuttleTickIntervalMs;
import yvidtrim.model : CropRect, MainModel, OptionsModel, OptionsTab,
  OverlayKind, ScaleAxis, ScaleSize, StepMode, tutorialPageCount,
  ViewportUiMode;
import yvidtrim.reencode : audioBitrateDefault, audioCodecsForContainer,
  buildReencodePlan, clampAudioBitrate, clampVideoCrf,
  extensionFromContainer, ProresProfile, ReencodeContainer, ReencodeRequest,
  RotateAngle, videoCodecsForContainer, videoQualityRange;
import yvidtrim.preview : previewTransformFromOptions;
import yvidtrim.screenshot : buildScreenshotArgv, ScreenshotRequest,
  ScreenshotRunner;
import yvidtrim.smartcut.planner : buildSmartCutPlan, formatPlanForStdout,
  OutputPathRequest, resolveFramePath, resolveOutputPath, SmartCutPlan,
  SmartCutRequest;
import yvidtrim.smartcut.runner : ExportEventQueue, ExportRunner,
  ExportSnapshot, ExportStatus;
import yvidtrim.uitree.mainview : computeCropOverlayGeometry, MainEvents;
import yvidtrim.uitree.timeline : makeTimelineScrollbarModel;
import yvidtrim.timecode_parse : parseJumpTimecode;
import yvidtrim.version_info : yvidtrimVersionBanner;
import yvidtrim.view : MainView;
import yvidtrim.zoom : effectiveScale, makeZoomGeometry, nextZoomStep,
  PanAxis, panBy, panRange, scrollLayout, withPanOffset, zoomAt,
  ZoomGeometry, ZoomState;

version (unittest) {
  import yguilib.events.keyboard : Keymod, Scancode;
  import yguilib.commands.registry : CommandDef;
  import std.algorithm : startsWith;
  import yvidtrim.commands : dispatchKeyForTest, fireForTest,
    registerYvidtrimCommands;
}

/// Interval in milliseconds for audio-only playback UI updates.
enum uint audioUiRefreshIntervalMs = 33;

/// Delay in milliseconds before showing the seek busy indicator.
enum uint busyShowDelayMs = 120;

/// Interval in milliseconds of the busy spinner animation. Slow, as it can run
/// for long and each step redraws the window.
enum uint busyAnimIntervalMs = 50;

/// How long a status bar message stays.
enum uint statusMessageMs = 4_000;

/// Largest pointer travel in pixels for a video press to still count as a tap.
enum float tapMaxMovePx = 6.0f;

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
  /// UI scale controller behind the Options field (`@nullable` for headless
  /// unit tests).
  UiScaleController uiScale;
  /// Saves the theme chosen in the options (`@nullable`: not saved).
  void delegate(ThemeKind) themeStore;
  /// Saves the control look chosen in the options (`@nullable`: not saved).
  void delegate(ControlLook) controlLookStore;
  /// Saves the mouse open action chosen in the options (`@nullable`: not
  /// saved).
  void delegate(MouseOpenAction) mouseOpenActionStore;
  /// Saves the last opened directory (`@nullable`: not saved).
  void delegate(string) lastOpenDirStore;
  /// Saves the configured output directory (`@nullable`: not saved).
  void delegate(string) outputDirStore;
  /// Saves the "always use output dir" setting (`@nullable`: not saved).
  void delegate(bool) useOutputDirStore;
  /// Initial directory for the file open dialog when no file is loaded.
  string lastOpenDir;
  /// True to force software video decode when opening new files.
  bool swDecode;
  /// True to show the open-file dialog immediately on startup.
  bool openOnStartup;

  /// Tracked main application model (must be set via `withModelTracker`).
  ref ModelTracker!MainModel getModelTracker() return {
    return fModelTracker.get;
  }

  /// Tracked scrollbar model (must be set via `withScrollbarTracker`).
  ref ModelTracker!ScrollbarModel getScrollbarTracker() return {
    return fScrollbarTracker.get;
  }

  /// True when an external `OptionsModel` tracker was provided.
  bool hasOptionsTracker() const {
    return !fOptionsTracker.isNull;
  }

  /// Tracked export options model (must be set via `withOptionsTracker`).
  ref ModelTracker!OptionsModel getOptionsTracker() return {
    return fOptionsTracker.get;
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

  /// Sets the UI scale controller (`@nullable`).
  ref MainControllerParams withUiScale(UiScaleController v) return {
    uiScale = v;
    return this;
  }

  /// Sets the callback saving the chosen theme (`@nullable`).
  ref MainControllerParams withThemeStore(
    void delegate(ThemeKind) v
  ) return {
    themeStore = v;
    return this;
  }

  /// Sets the callback saving the chosen control look (`@nullable`).
  ref MainControllerParams withControlLookStore(
    void delegate(ControlLook) v
  ) return {
    controlLookStore = v;
    return this;
  }

  /// Sets the callback saving the chosen mouse open action (`@nullable`).
  ref MainControllerParams withMouseOpenActionStore(
    void delegate(MouseOpenAction) v
  ) return {
    mouseOpenActionStore = v;
    return this;
  }

  /// Sets the callback saving the last opened directory (`@nullable`).
  ref MainControllerParams withLastOpenDirStore(
    void delegate(string) v
  ) return {
    lastOpenDirStore = v;
    return this;
  }

  /// Sets the callback saving the configured output directory (`@nullable`).
  ref MainControllerParams withOutputDirStore(
    void delegate(string) v
  ) return {
    outputDirStore = v;
    return this;
  }

  /// Sets the callback saving the "always use output dir" flag (`@nullable`).
  ref MainControllerParams withUseOutputDirStore(
    void delegate(bool) v
  ) return {
    useOutputDirStore = v;
    return this;
  }

  /// Sets the initial directory for the file open dialog.
  ref MainControllerParams withLastOpenDir(string v) return {
    lastOpenDir = v;
    return this;
  }

  /// Sets whether newly opened files use software decoding.
  ref MainControllerParams withSwDecode(bool v) return {
    swDecode = v;
    return this;
  }

  /// Sets whether to open the file dialog right away.
  ref MainControllerParams withOpenOnStartup(bool v) return {
    openOnStartup = v;
    return this;
  }

  /// Sets the export options model tracker.
  ref MainControllerParams withOptionsTracker(
    ref ModelTracker!OptionsModel v
  ) return {
    fOptionsTracker = ModelTracker!OptionsModel.from(v);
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
  Nullable!(ModelTracker!OptionsModel) fOptionsTracker;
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
    fModelTracker = ModelTracker!MainModel.from(params.getModelTracker());
    fScrollbarTracker = ModelTracker!ScrollbarModel.from(
      params.getScrollbarTracker()
    );
    fOptionsTracker = params.hasOptionsTracker()
      ? ModelTracker!OptionsModel.from(params.getOptionsTracker())
      : ModelTracker!OptionsModel(new OptionsModel());
    fEvents = params.events;
    fCommands =
      params.ui.getCommands().getEventRegistry().set!YvidtrimCommands();
    fDialogEvents = params.ui.getEvents().set!DialogLayerEvents();
    fComboEvents = params.ui.getEvents().set!ComboBoxEvents();
    fView = params.view;
    fShuttle = params.shuttle;
    fMediaInfo = params.mediaInfo;
    fKeyframes = params.keyframes;
    fSession = params.session;
    fExplicitOutput = params.explicitOutput;
    fOutputDir = params.outputDir;
    fOverwrite = params.overwrite;
    fUiScale = params.uiScale;
    fThemeTracker = ModelTracker!ThemeModel(params.ui.getTheme());
    fSettingsTracker = ModelTracker!UiSettingsModel(params.ui.getSettings());
    fThemeStore = params.themeStore;
    fControlLookStore = params.controlLookStore;
    fMouseOpenActionStore = params.mouseOpenActionStore;
    fLastOpenDirStore = params.lastOpenDirStore;
    fOutputDirStore = params.outputDirStore;
    fUseOutputDirStore = params.useOutputDirStore;
    fLastOpenDir = params.lastOpenDir;
    fSwDecode = params.swDecode;
    fExportQueue = new ExportEventQueue(&postExportWakeEvent);
    fExportRunner = new ExportRunner(fExportQueue);
    fScreenshotRunner = new ScreenshotRunner(&postScreenshotWakeEvent);
    ensureInfoTextPopulated();
    initCropOptionsFromMedia();
    syncPixelScaling();
    syncMediaStreams();
    syncFullscreenModel(getUiSystem().isFullscreen());
    syncOptionsCommandState();
    syncFromShuttle();
    if (params.openOnStartup) {
      showOpenFileDialog();
    }
  }

  invariant {
    assert(fView !is null);
    assert(fShuttle !is null);
    assert(fExportQueue !is null);
    assert(fExportRunner !is null);
    assert(fScreenshotRunner !is null);
  }

  override void onPop() {
    stopAllTimers();
    if (fExportQueue.getCurrentStatus() == ExportStatus.running) {
      fExportRunner.requestCancel();
    }
    fExportRunner.waitForCompletion();
    fScreenshotRunner.waitForCompletion();
    if (fSession !is null) {
      fSession.close();
    }
  }

  override Effects update() {
    const bool mainDirty = fModelTracker.update();
    const bool optDirty = fOptionsTracker.update();
    const bool themeDirty = fThemeTracker.update();
    const bool settingsDirty = fSettingsTracker.update();
    if (optDirty) {
      syncOptionsCommandState();
    }
    fView.syncModels();
    return (mainDirty || optDirty || themeDirty || settingsDirty)
      ? Effects.withView() : Effects();
  }

  override void updateView() {
    fView.update();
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
    if (id == fStatusTimerId) {
      fStatusTimerId = invalidTimerId;
      setStatusMessage("");
      return Effects.withUpdate() | Effects.withView();
    }
    return Effects();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.windowEnterFullscreen
        || ev.getKind() == AppEvent.Kind.windowLeaveFullscreen) {
      syncFullscreenModel(ev.getKind() == AppEvent.Kind.windowEnterFullscreen);
      return forwardWindowRedrawEvent(ev);
    }
    if (ev.getKind() == AppEvent.Kind.windowResized
        || ev.getKind() == AppEvent.Kind.windowExposed
        || ev.getKind() == AppEvent.Kind.windowDisplayScaleChanged) {
      syncPixelScaling();
      return forwardWindowRedrawEvent(ev);
    }
    if (ev.getKind() == AppEvent.Kind.keyDown
        && fModelTracker.getModel().cropSelectionActive) {
      const auto kd = ev.getKeyData();
      if (kd.key == Keycode.return_ || kd.key == Keycode.kpEnter) {
        confirmCropSelection();
        return HandleResult.consumedUpdate();
      }
      if (kd.key == Keycode.escape) {
        cancelCropSelection();
        return HandleResult.consumedUpdate();
      }
    }
    if (ev.getKind() == AppEvent.Kind.view) {
      if (isYvidtrimCommand(fCommands, ev.getView().id)) {
        return handleCommand(ev);
      }
      if (fEvents.optionsTabSwitch.matches(ev)) {
        setOptionsTab(fEvents.optionsTabSwitch.payload(ev).index);
        return HandleResult.consumedUpdate();
      }
      if (handleViewEvent(ev)) {
        return HandleResult.consumedUpdate();
      }
    }
    return super.handleEvent(ev);
  }

  /// Restores the UI scale from before the adjustment dialog and returns to
  /// Options; a no-op unless that dialog is open.
  void cancelUiScaleAdjust() {
    if (fModelTracker.getModel().activeOverlay != OverlayKind.uiScale) {
      return;
    }
    setUiScale(fUiScaleBeforeAdjust);
    finishUiScaleAdjust();
  }

  /// True when marks differ from initial defaults and were not exported.
  bool shouldDumpOnExit() const {
    return fShuttle.shouldDumpOnExit();
  }

  /// Formats the export shell command(s) for the current marks.
  string formatExitDump() const {
    return formatPlanForStdout(buildCurrentExportPlan());
  }

private:
  ModelTracker!MainModel fModelTracker;
  ModelTracker!ScrollbarModel fScrollbarTracker;
  ModelTracker!OptionsModel fOptionsTracker;
  const MainEvents fEvents;
  const YvidtrimCommands fCommands;
  const DialogLayerEvents fDialogEvents;
  const ComboBoxEvents fComboEvents;
  MainView fView;
  ShuttleController fShuttle;
  MediaInfo fMediaInfo;
  KeyframeIndex fKeyframes;
  PlayerSession fSession;
  string fExplicitOutput;
  string fOutputDir;
  bool fOverwrite;
  UiScaleController fUiScale;
  /// The view shows the theme, so its changes need a view update.
  ModelTracker!ThemeModel fThemeTracker;
  /// The view shows global UI settings, so changes need a view update.
  ModelTracker!UiSettingsModel fSettingsTracker;
  /// May be null: the theme is not saved.
  void delegate(ThemeKind) fThemeStore;
  /// May be null: the control look is not saved.
  void delegate(ControlLook) fControlLookStore;
  /// May be null: the mouse open action is not saved.
  void delegate(MouseOpenAction) fMouseOpenActionStore;
  /// May be null: directory settings are not saved.
  void delegate(string) fLastOpenDirStore;
  void delegate(string) fOutputDirStore;
  void delegate(bool) fUseOutputDirStore;
  string fLastOpenDir;
  bool fSwDecode;
  Widget fOpenErrorBox;
  /// Committed text of the jump dialog field.
  string fJumpText;
  /// UI scale to restore when the adjustment dialog is cancelled.
  int fUiScaleBeforeAdjust;
  ExportEventQueue fExportQueue;
  ExportRunner fExportRunner;
  ScreenshotRunner fScreenshotRunner;

  TimerId fShuttleTimerId = invalidTimerId;
  TimerId fDwellTimerId = invalidTimerId;
  TimerId fAudioUiTimerId = invalidTimerId;
  TimerId fBusyDelayTimerId = invalidTimerId;
  TimerId fBusyAnimTimerId = invalidTimerId;
  TimerId fStatusTimerId = invalidTimerId;
  bool fBusyVisible;
  uint fLastPresentedSeq;
  bool fCropSnapEnabled;
  CropRect fCropSnapRect;
  CropDragState fCropDrag;
  bool fPanActive;
  PointF fPanLast = PointF(0.0f, 0.0f);
  /// True while the left-button press on the video may still be a tap.
  bool fTapCandidate;
  PointF fTapStart = PointF(0.0f, 0.0f);
  /// Wheel motion not yet worth a zoom step.
  float fWheelSteps = 0.0f;
  /// Zoom to return to when the full preview ends.
  ZoomState fZoomBeforePreview;

  HandleResult forwardWindowRedrawEvent(AppEvent ev) {
    auto res = super.handleEvent(ev);
    if (res.effects == Effects()) {
      return HandleResult(Effects.withView(), res.consume);
    }
    return res;
  }

  /// Handles a command event (fired by a key binding or a button).
  HandleResult handleCommand(AppEvent ev) {
    const CommandPayload payload = ev.getView().payload.get!CommandPayload();
    const EventId id = ev.getView().id;
    if (payload.phase == CommandPhase.release) {
      handleShuttleRelease(id);
    } else if (fModelTracker.getModel().cropSelectionActive
        && id == fCommands.dumpPlan.id) {
      confirmCropSelection();
      return HandleResult.consumedUpdate();
    } else if (fModelTracker.getModel().cropSelectionActive
        && id == fCommands.escape.id) {
      cancelCropSelection();
      return HandleResult.consumedUpdate();
    } else if (isExportDumpRequest(id, payload)) {
      dumpPlanToStdout();
    } else if (id == fCommands.quit.id) {
      return HandleResult.consumedQuit();
    } else if (id == fCommands.escape.id) {
      return handleEscapeCommand();
    } else if (!handlePlaybackCommand(id, payload)
        && !handleStepCommand(id, payload)
        && !handleMarkCommand(id)
        && !handleViewCommand(id)
        && !handleZoomCommand(id)
        && !handleOverlayCommand(id)) {
      return HandleResult.nothing();
    }
    syncFromShuttle();
    return HandleResult.consumedUpdate();
  }

  /// Esc without a shown dialog (the barrier is off): leaves fullscreen.
  HandleResult handleEscapeCommand() {
    if (fModelTracker.getModel().activeOverlay == OverlayKind.none
        && getUiSystem().isFullscreen()) {
      applyFullscreen(false);
      return HandleResult.consumedUpdate();
    }
    return HandleResult.nothing();
  }

  /// Dialog cancel (Esc while an overlay is shown): closes the overlay, the
  /// Export one only once the export finished.
  void handleOverlayCancel() {
    const auto m = fModelTracker.getModel();
    if (m.activeOverlay == OverlayKind.uiScale) {
      cancelUiScaleAdjust();
    } else if (m.activeOverlay == OverlayKind.help
        || m.activeOverlay == OverlayKind.info
        || m.activeOverlay == OverlayKind.jumpTo
        || m.activeOverlay == OverlayKind.options
        || m.activeOverlay == OverlayKind.tutorial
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
    const bool neighbor = fShuttle.getState().kHeld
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

  /// The step buttons follow the step mode; the keys always step a frame.
  void stepWithMode(int dir, in CommandPayload payload) {
    const StepMode mode = payload.source == CommandSource.key
      ? StepMode.frame : fModelTracker.getModel().stepMode;
    final switch (mode) {
    case StepMode.frame:
      fShuttle.stepFrames(dir);
      break;
    case StepMode.halfSpeed:
      fShuttle.toggleHalfSpeed(dir);
      break;
    case StepMode.second:
      fShuttle.stepSeconds(dir);
      break;
    }
  }

  void cycleStepMode() {
    auto m = fModelTracker.edit();
    m.stepMode = cast(StepMode) ((m.stepMode + 1) % (StepMode.max + 1));
    fModelTracker.commit(m);
  }

  bool handleStepCommand(EventId id, in CommandPayload payload) {
    if (id == fCommands.stepFrameBack.id) {
      stepWithMode(-1, payload);
    } else if (id == fCommands.stepFrameFwd.id) {
      stepWithMode(1, payload);
    } else if (id == fCommands.cycleStepMode.id) {
      cycleStepMode();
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
    } else if (id == fCommands.resetMarks.id) {
      fShuttle.resetMarks();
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
    } else if (id == fCommands.preview.id) {
      togglePreview();
    } else if (id == fCommands.saveFrame.id) {
      saveDisplayedFrame();
    } else {
      return false;
    }
    return true;
  }

  bool handleOverlayCommand(EventId id) {
    if (id == fCommands.openFile.id) {
      requestOpenFile();
    } else if (id == fCommands.info.id) {
      openOverlay(OverlayKind.info);
    } else if (id == fCommands.options.id) {
      openOverlay(OverlayKind.options);
    } else if (id == fCommands.exportButtonDumps.id) {
      toggleExportButtonDumps();
    } else if (id == fCommands.keepAudio.id) {
      toggleKeepAudio();
    } else if (id == fCommands.reencode.id) {
      toggleReencode();
    } else if (id == fCommands.copyAudio.id) {
      toggleCopyAudio();
    } else if (id == fCommands.videoCodec.id) {
      toggleVideoCodec();
    } else if (id == fCommands.audioCodec.id) {
      toggleAudioCodec();
    } else if (id == fCommands.crop.id) {
      toggleCrop();
    } else if (id == fCommands.cropPadEven.id) {
      toggleCropPadEven();
    } else if (id == fCommands.cropSelect.id) {
      startCropSelection();
    } else if (id == fCommands.scale.id) {
      toggleScale();
    } else if (id == fCommands.scaleOptions.id) {
      openScaleOptions();
    } else if (id == fCommands.scaleKeepAspect.id) {
      toggleScaleKeepAspect();
    } else if (id == fCommands.scalePadEven.id) {
      toggleScalePadEven();
    } else if (id == fCommands.flipHorizontal.id) {
      toggleFlipHorizontal();
    } else if (id == fCommands.flipVertical.id) {
      toggleFlipVertical();
    } else if (id == fCommands.rotate.id) {
      toggleRotate();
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
    const EventId id = ev.getView().id;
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
    if (id == fEvents.screenshotDone) {
      handleScreenshotDone();
      return true;
    }
    if (id == fEvents.overlayClose || id == fEvents.overlayBackdropClick) {
      const auto ov = fModelTracker.getModel().activeOverlay;
      if (ov == OverlayKind.uiScale) {
        cancelUiScaleAdjust();
      } else if (ov == OverlayKind.help || ov == OverlayKind.info
          || ov == OverlayKind.jumpTo || ov == OverlayKind.options
          || ov == OverlayKind.tutorial) {
        closeOverlay();
      }
      return true;
    }
    if (id == fDialogEvents.cancel) {
      handleOverlayCancel();
      return true;
    }
    if (id == fEvents.tutorialStart) {
      openOverlay(OverlayKind.tutorial);
      return true;
    }
    if (id == fEvents.tutorialNext || id == fEvents.tutorialPrev) {
      stepTutorialPage(id == fEvents.tutorialNext);
      return true;
    }
    if (fEvents.rotateAngleChanged.matches(ev)) {
      setRotateAngle(fEvents.rotateAngleChanged.payload(ev).index);
      return true;
    }
    if (fEvents.videoCodecChanged.matches(ev)) {
      setVideoCodec(fEvents.videoCodecChanged.payload(ev).index);
      return true;
    }
    if (fEvents.proresProfileChanged.matches(ev)) {
      setProresProfile(fEvents.proresProfileChanged.payload(ev).index);
      return true;
    }
    if (fEvents.audioCodecChanged.matches(ev)) {
      setAudioCodec(fEvents.audioCodecChanged.payload(ev).index);
      return true;
    }
    if (fEvents.videoQualityEdited.matches(ev)) {
      handleVideoQualityEdited(fEvents.videoQualityEdited.payload(ev).text);
      return true;
    }
    if (fEvents.audioBitrateEdited.matches(ev)) {
      handleAudioBitrateEdited(fEvents.audioBitrateEdited.payload(ev).text);
      return true;
    }
    if (fEvents.themeChanged.matches(ev)) {
      setTheme(cast(ThemeKind) fEvents.themeChanged.payload(ev).index);
      return true;
    }
    if (fEvents.controlLookChanged.matches(ev)) {
      const size_t index = fEvents.controlLookChanged.payload(ev).index;
      setControlLook(cast(ControlLook) index);
      return true;
    }
    if (fEvents.mouseOpenActionChanged.matches(ev)) {
      const size_t index = fEvents.mouseOpenActionChanged.payload(ev).index;
      setMouseOpenAction(cast(MouseOpenAction) index);
      return true;
    }
    // The container combobox is the only one with the default event.
    if (id == fComboEvents.changed.id) {
      setReencodeContainer(
        ev.getView().payload.get!ComboBoxSelection().index
      );
      return true;
    }
    if (id == fEvents.jumpEdited.id) {
      handleJumpEdited(fEvents.jumpEdited.payload(ev).text);
      return true;
    }
    if (id == fEvents.jumpConfirm) {
      confirmJump();
      return true;
    }
    if (id == fEvents.exportAction) {
      handleExportActionButton();
      return true;
    }
    if (fEvents.openFileResult.matches(ev)) {
      const res = fEvents.openFileResult.payload(ev);
      if (res.accepted && res.path.length > 0) {
        openMediaFile(res.path);
      }
      return true;
    }
    if (fEvents.confirmOpenResult.matches(ev)) {
      if (fEvents.confirmOpenResult.payload(ev) == MessageBoxResult.yes) {
        showOpenFileDialog();
      }
      return true;
    }
    if (id == fEvents.useOutputDirToggle) {
      toggleUseOutputDir();
      return true;
    }
    if (fEvents.outputDirEdited.matches(ev)) {
      setSavedOutputDir(fEvents.outputDirEdited.payload(ev).text);
      return true;
    }
    if (id == fEvents.outputDirBrowse) {
      showOutputDirDialog();
      return true;
    }
    if (fEvents.outputDirResult.matches(ev)) {
      const res = fEvents.outputDirResult.payload(ev);
      if (res.accepted && res.path.length > 0) {
        setSavedOutputDir(res.path);
      }
      return true;
    }
    return handleCropViewEvent(ev) || handleScaleViewEvent(ev)
      || handleUiScaleViewEvent(ev) || handleZoomViewEvent(ev);
  }

  bool handleScaleViewEvent(AppEvent ev) {
    if (fEvents.scaleWEdited.matches(ev)) {
      handleScaleFieldEdited(
        ScaleAxis.w, fEvents.scaleWEdited.payload(ev).text
      );
    } else if (fEvents.scaleHEdited.matches(ev)) {
      handleScaleFieldEdited(
        ScaleAxis.h, fEvents.scaleHEdited.payload(ev).text
      );
    } else {
      return false;
    }
    return true;
  }

  bool handleUiScaleViewEvent(AppEvent ev) {
    if (fEvents.uiScaleEdited.matches(ev)) {
      handleUiScaleEdited(fEvents.uiScaleEdited.payload(ev).text);
    } else if (ev.getView().id == fEvents.uiScaleAdjust) {
      fUiScaleBeforeAdjust = fModelTracker.getModel().uiScalePercent;
      openOverlay(OverlayKind.uiScale);
    } else if (ev.getView().id == fEvents.uiScaleDown) {
      stepUiScale(-1);
    } else if (ev.getView().id == fEvents.uiScaleUp) {
      stepUiScale(1);
    } else if (ev.getView().id == fEvents.uiScaleCancel) {
      cancelUiScaleAdjust();
    } else if (ev.getView().id == fEvents.uiScaleConfirm) {
      finishUiScaleAdjust();
    } else {
      return false;
    }
    return true;
  }

  /// Applies the typed percent; invalid text leaves the scale unchanged.
  /// Ignored outside the Adjust dialog: hiding it commits a pending draft
  /// after Cancel restored the scale.
  void handleUiScaleEdited(string text) {
    import std.string : chomp, strip;

    if (fModelTracker.getModel().activeOverlay != OverlayKind.uiScale) {
      return;
    }
    const auto parsed = parseCropInt(text.strip.chomp("%"));
    if (!parsed.isNull) {
      setUiScale(parsed.get);
    }
  }

  void stepUiScale(int direction) {
    setUiScale(stepUiScalePercent(
      fModelTracker.getModel().uiScalePercent, direction
    ));
  }

  /// Returns from the UI scale dialog to Options, keeping the current scale.
  void finishUiScaleAdjust() {
    if (fModelTracker.getModel().activeOverlay != OverlayKind.uiScale) {
      return;
    }
    auto m = fModelTracker.edit();
    m.activeOverlay = OverlayKind.options;
    fModelTracker.commit(m);
  }

  void setUiScale(int percent) {
    if (fUiScale !is null) {
      fUiScale.setPercent(percent);
    }
  }

  void setOptionsTab(size_t index) {
    const OptionsTab nextTab = index <= cast(size_t) OptionsTab.max
      ? cast(OptionsTab) index
      : OptionsTab.basic;
    if (fModelTracker.getModel().optionsTab == nextTab) {
      return;
    }
    auto m = fModelTracker.edit();
    m.optionsTab = nextTab;
    fModelTracker.commit(m);
  }

  bool handleCropViewEvent(AppEvent ev) {
    if (fEvents.cropXEdited.matches(ev)) {
      handleCropFieldEdited(CropAxis.x, fEvents.cropXEdited.payload(ev).text);
      return true;
    }
    if (fEvents.cropYEdited.matches(ev)) {
      handleCropFieldEdited(CropAxis.y, fEvents.cropYEdited.payload(ev).text);
      return true;
    }
    if (fEvents.cropWEdited.matches(ev)) {
      handleCropFieldEdited(CropAxis.w, fEvents.cropWEdited.payload(ev).text);
      return true;
    }
    if (fEvents.cropHEdited.matches(ev)) {
      handleCropFieldEdited(CropAxis.h, fEvents.cropHEdited.payload(ev).text);
      return true;
    }
    if (fEvents.cropMouseDown.matches(ev)) {
      handleCropMouseDown(fEvents.cropMouseDown.payload(ev));
      return true;
    }
    if (fEvents.cropMouseMove.matches(ev)) {
      handleCropMouseMove(fEvents.cropMouseMove.payload(ev));
      return true;
    }
    if (fEvents.cropMouseUp.matches(ev)) {
      handleCropMouseUp(fEvents.cropMouseUp.payload(ev));
      return true;
    }
    const EventId id = ev.getView().id;
    if (id == fEvents.cropApply) {
      if (fModelTracker.getModel().cropSelectionActive) {
        confirmCropSelection();
      }
      return true;
    }
    if (id == fEvents.cropCancel) {
      if (fModelTracker.getModel().cropSelectionActive) {
        cancelCropSelection();
      }
      return true;
    }
    return false;
  }

  void handleTimelineDrag(bool active) {
    fView.setScrubDragging(active);
    if (active) {
      fShuttle.beginDrag();
    } else {
      fShuttle.endDrag();
    }
  }

  void handleTimelineSeek(long targetUs) {
    if (fShuttle.getState().dragging) {
      fShuttle.scrubTo(targetUs);
      return;
    }
    fShuttle.beginDrag();
    fShuttle.scrubTo(targetUs);
    fShuttle.endDrag();
  }

  /// Effective output directory: CLI `-d` overrides `outputDir`; otherwise
  /// any non-empty `outputDir` is used for the current session.
  string effectiveOutputDir() const {
    if (fOutputDir.length > 0) {
      return fOutputDir;
    }
    return fOptionsTracker.getModel().outputDir;
  }

  /// Plans the export of the marked range: a re-encode when the options ask
  /// for it, a smart cut otherwise.
  SmartCutPlan buildCurrentExportPlan() const {
    const auto st = fShuttle.getState();
    const auto opt = fOptionsTracker.getModel();
    const bool useReencode = opt.requiresReencode();
    MediaInfo infoCopy = cloneMediaInfo(fMediaInfo);
    const string outPath = resolveOutputPath(
      OutputPathRequest()
        .withInputPath(infoCopy.path)
        .withExplicitOutput(fExplicitOutput)
        .withOutputDir(effectiveOutputDir())
        .withOverwrite(fOverwrite)
        .withMarkInUs(st.markInUs)
        .withMarkOutUs(st.markOutUs)
        .withExtension(useReencode
          ? extensionFromContainer(opt.reencodeContainer) : "")
    );
    if (useReencode) {
      ReencodeRequest rr;
      rr.withMediaInfo(infoCopy)
        .withInputPath(infoCopy.path)
        .withOutputPath(outPath)
        .withMarkInUs(st.markInUs)
        .withMarkOutUs(st.markOutUs)
        .withKeepAudio(opt.keepAudio)
        .withCopyAudio(opt.copyAudio)
        .withCrop(opt.cropEnabled, opt.cropRect)
        .withCropPadEven(opt.cropPadEven)
        .withScale(opt.scaleEnabled, opt.outputScaleSize())
        .withScalePadEven(opt.scalePadEven)
        .withFlip(opt.flipHorizontal, opt.flipVertical)
        .withRotate(opt.rotateEnabled, opt.rotateAngle)
        .withVideoCodec(opt.videoCodecEnabled, opt.videoCodec, opt.videoCrf)
        .withProresProfile(opt.proresProfile)
        .withAudioCodec(
          opt.audioCodecEnabled, opt.audioCodec, opt.audioBitrateKbps
        );
      return buildReencodePlan(rr);
    }
    SmartCutRequest req;
    req.withMediaInfo(infoCopy)
      .withKeyframes(fKeyframes)
      .withInputPath(infoCopy.path)
      .withOutputPath(outPath)
      .withMarkInUs(st.markInUs)
      .withMarkOutUs(st.markOutUs)
      .withKeepAudio(opt.keepAudio);
    return buildSmartCutPlan(req);
  }

  void dumpPlanToStdout() {
    printPlanToStdout(buildCurrentExportPlan());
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
    if (fModelTracker.getModel().infoText.length > 0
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
    const auto m = fModelTracker.getModel();
    return m.activeOverlay == OverlayKind.exportLog && !m.exportFinished;
  }

  /// Opens the `kind` overlay; a no-op while it is already open or an
  /// export runs (overlays close via dialog cancel, Close or backdrop).
  void openOverlay(OverlayKind kind) {
    if (isExportRunning() || fModelTracker.getModel().activeOverlay == kind) {
      return;
    }
    fShuttle.pause();
    fView.resetOverlayScroll(kind);
    auto m = fModelTracker.edit();
    m.activeOverlay = kind;
    if (kind == OverlayKind.tutorial) {
      m.tutorialPage = 0;
    }
    fModelTracker.commit(m);
  }

  /// Shows the next or previous tutorial page. Next on the last page closes
  /// the tutorial, previous on the first one does nothing.
  void stepTutorialPage(bool isNext) {
    if (fModelTracker.getModel().activeOverlay != OverlayKind.tutorial) {
      return;
    }
    const size_t page = fModelTracker.getModel().tutorialPage;
    if (isNext && page + 1 >= tutorialPageCount) {
      closeOverlay();
      return;
    }
    if (!isNext && page == 0) {
      return;
    }
    auto m = fModelTracker.edit();
    m.tutorialPage = isNext ? page + 1 : page - 1;
    fModelTracker.commit(m);
  }

  /// Opens the jump-to-timecode dialog preset with the current position.
  void openJumpOverlay() {
    if (isExportRunning() || !fModelTracker.getModel().hasVideo) {
      return;
    }
    setJumpText(formatTimestampMs(fShuttle.getState().positionUs));
    setJumpError("");
    openOverlay(OverlayKind.jumpTo);
  }

  /// Keeps the committed jump field text for `confirmJump`. A commit does not
  /// jump: it also happens when the focus leaves the field, for example to
  /// Cancel. Ignored after the dialog closed.
  void handleJumpEdited(string text) {
    if (fModelTracker.getModel().activeOverlay != OverlayKind.jumpTo) {
      return;
    }
    setJumpText(text);
    setJumpError("");
  }

  /// Sets the text to jump to and shows it in the field.
  void setJumpText(string text) {
    fJumpText = text;
    fView.presetJumpText(text);
  }

  void setJumpError(string error) {
    if (fModelTracker.getModel().jumpError == error) {
      return;
    }
    auto m = fModelTracker.edit();
    m.jumpError = error;
    fModelTracker.commit(m);
  }

  /// OK of the jump dialog: a valid timecode or frame number seeks (clamped
  /// to the media) and closes the dialog; otherwise the dialog stays open
  /// with the entered text and shows the reason.
  void confirmJump() {
    if (fModelTracker.getModel().activeOverlay != OverlayKind.jumpTo) {
      return;
    }
    const parsed = parseJumpTimecode(fJumpText);
    if (!parsed.ok) {
      setJumpError(parsed.error);
      return;
    }
    const long durUs = fShuttle.getDurationUs();
    const long us = parsed.isFrame
      ? seekUsFromFrame(fMediaInfo, parsed.frame) : parsed.us;
    handleTimelineSeek(durUs > 0 && us > durUs ? durUs : us);
    syncFromShuttle();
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
    SmartCutPlan plan = buildCurrentExportPlan();
    printPlanToStdout(plan);
    fShuttle.markExported();

    fView.clearExportLog();
    if (plan.warnings.length > 0) {
      string[] warnLines;
      warnLines.reserve(plan.warnings.length);
      foreach (w; plan.warnings) {
        warnLines ~= "Warning: " ~ w;
      }
      fView.appendExportLogLines(warnLines);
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
    const auto m = fModelTracker.getModel();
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
      fView.appendExportLogLines(snap.newLines);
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
      getUiSystem().sendAppEvent(ViewAppEventBuilder(
        fEvents.exportUpdate).build());
    } catch (Throwable) {
    }
  }

  /// Time of the frame on screen; the playhead before any frame was shown.
  long displayedPtsUs() {
    if (fSession !is null && fSession.getStream().hasFrame()) {
      return fSession.getStream().getShownPtsUs();
    }
    return fShuttle.getState().positionUs;
  }

  /// Starts saving the displayed frame; ignored while one is being saved.
  void saveDisplayedFrame() {
    import std.file : exists;

    if (!fMediaInfo.hasVideo()) {
      return;
    }
    const long ptsUs = displayedPtsUs();
    const string path = resolveFramePath(
      OutputPathRequest()
        .withInputPath(fMediaInfo.path)
        .withExplicitOutput(fExplicitOutput)
        .withOutputDir(effectiveOutputDir())
        .withOverwrite(fOverwrite),
      ptsUs,
      (string p) => exists(p)
    );
    auto req = ScreenshotRequest(
      cloneMediaInfo(fMediaInfo), fMediaInfo.path, path, ptsUs, fOverwrite
    );
    fScreenshotRunner.start(
      buildScreenshotArgv(req, fOptionsTracker.getModel()), path
    );
  }

  void handleScreenshotDone() {
    import std.logger : error, info;

    const result = fScreenshotRunner.takeResult();
    if (result.error.length == 0) {
      info("Saved frame: ", result.outputPath);
      showStatusMessage("Saved " ~ baseName(result.outputPath));
    } else {
      error("Screenshot failed: ", result.outputPath, ": ", result.error);
      showStatusMessage("Screenshot failed: " ~ result.error);
    }
  }

  /// Shows `text` in the status bar for `statusMessageMs`.
  void showStatusMessage(string text) {
    stopTimer(fStatusTimerId);
    fStatusTimerId = startTimer(statusMessageMs, TimerMode.oneShot);
    setStatusMessage(text);
  }

  void setStatusMessage(string text) {
    if (fModelTracker.getModel().statusMessage == text) {
      return;
    }
    auto m = fModelTracker.edit();
    m.statusMessage = text;
    fModelTracker.commit(m);
  }

  void postScreenshotWakeEvent() nothrow {
    try {
      getUiSystem().sendAppEvent(ViewAppEventBuilder(
        fEvents.screenshotDone).build());
    } catch (Exception) {
    }
  }

  void toggleFullscreen() {
    applyFullscreen(!getUiSystem().isFullscreen());
  }

  void applyFullscreen(bool enabled) {
    getUiSystem().setFullscreen(enabled);
    syncFullscreenModel(getUiSystem().isFullscreen());
  }

  void toggleExportButtonDumps() {
    auto opt = fOptionsTracker.edit();
    opt.exportButtonDumpsPlan = !opt.exportButtonDumpsPlan;
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  /// The Export button dumps the plan instead when the option says so.
  bool isExportDumpRequest(EventId id, in CommandPayload payload) {
    return id == fCommands.exportCut.id
      && payload.source != CommandSource.key
      && fMediaInfo.hasVideo()
      && fOptionsTracker.getModel().exportButtonDumpsPlan;
  }

  void toggleKeepAudio() {
    if (!fMediaInfo.hasVideo()) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.keepAudio = !opt.keepAudio;
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void toggleCopyAudio() {
    auto opt = fOptionsTracker.edit();
    opt.copyAudio = !opt.copyAudio;
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void toggleVideoCodec() {
    auto opt = fOptionsTracker.edit();
    opt.videoCodecEnabled = !opt.videoCodecEnabled;
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void toggleAudioCodec() {
    auto opt = fOptionsTracker.edit();
    opt.audioCodecEnabled = !opt.audioCodecEnabled;
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void toggleReencode() {
    auto opt = fOptionsTracker.edit();
    opt.reencode = !opt.reencode;
    if (!opt.reencode) {
      opt.cropEnabled = false;
      opt.scaleEnabled = false;
      opt.flipHorizontal = false;
      opt.flipVertical = false;
      opt.rotateEnabled = false;
    }
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  /// True when there is a video of known size to crop or scale.
  bool hasSizedVideo() const {
    const auto opt = fOptionsTracker.getModel();
    return fMediaInfo.hasVideo() && opt.sourceWidth > 0 && opt.sourceHeight > 0;
  }

  void initCropOptionsFromMedia() {
    const auto vs = fMediaInfo.primaryVideo();
    if (vs is null || vs.width <= 0 || vs.height <= 0) {
      return;
    }
    const auto size = vs.orientedSize();
    auto opt = fOptionsTracker.edit();
    opt.sourceWidth = size.w;
    opt.sourceHeight = size.h;
    opt.sourceSar = vs.orientedSar();
    if (opt.cropRect.w <= 0 || opt.cropRect.h <= 0) {
      opt.cropRect = CropRect(0, 0, size.w, size.h);
    } else {
      opt.cropRect = opt.cropRect.clampToVideo(size.w, size.h);
    }
    fOptionsTracker.commit(opt);
  }

  void toggleCrop() {
    if (!hasSizedVideo()) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.cropEnabled = !opt.cropEnabled;
    if (opt.cropEnabled) {
      opt.reencode = true;
    }
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void toggleCropPadEven() {
    if (!hasSizedVideo()) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.cropPadEven = !opt.cropPadEven;
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void handleCropFieldEdited(CropAxis axis, string text) {
    if (!hasSizedVideo() || !fOptionsTracker.getModel().cropEnabled) {
      return;
    }
    const auto parsed = parseCropInt(text);
    if (parsed.isNull) {
      return;
    }
    const auto cur = fOptionsTracker.getModel();
    CropRect next = cur.cropRect;
    final switch (axis) {
    case CropAxis.x: next.x = parsed.get; break;
    case CropAxis.y: next.y = parsed.get; break;
    case CropAxis.w: next.w = parsed.get; break;
    case CropAxis.h: next.h = parsed.get; break;
    }
    next = next.clampToVideo(cur.sourceWidth, cur.sourceHeight);
    auto opt = fOptionsTracker.edit();
    opt.cropRect = next;
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void toggleScale() {
    if (!hasSizedVideo()) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.scaleEnabled = !opt.scaleEnabled;
    if (opt.scaleEnabled) {
      opt.reencode = true;
    }
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  /// Enables scaling and opens Options on the Scale tab, ready for typing
  /// the width.
  void openScaleOptions() {
    const m = fModelTracker.getModel();
    if (!hasSizedVideo() || isExportRunning() || m.cropSelectionActive
        || m.activeOverlay != OverlayKind.none) {
      return;
    }
    if (!fOptionsTracker.getModel().scaleEnabled) {
      toggleScale();
    }
    setOptionsTab(OptionsTab.scale);
    fView.requestScaleWidthFocus();
    openOverlay(OverlayKind.options);
  }

  void toggleScaleKeepAspect() {
    if (!hasSizedVideo()) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.setScaleKeepAspect(!opt.scaleKeepAspect);
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void toggleScalePadEven() {
    if (!hasSizedVideo()) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.scalePadEven = !opt.scalePadEven;
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void toggleFlipHorizontal() {
    if (!fMediaInfo.hasVideo()) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.flipHorizontal = !opt.flipHorizontal;
    if (opt.flipHorizontal) {
      opt.reencode = true;
    }
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void toggleFlipVertical() {
    if (!fMediaInfo.hasVideo()) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.flipVertical = !opt.flipVertical;
    if (opt.flipVertical) {
      opt.reencode = true;
    }
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void toggleRotate() {
    if (!fMediaInfo.hasVideo()) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.rotateEnabled = !opt.rotateEnabled;
    if (opt.rotateEnabled) {
      opt.reencode = true;
    }
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  /// Applies the rotation chosen by combobox item `index`.
  void setRotateAngle(size_t index) {
    const angle = cast(RotateAngle) index;
    if (fOptionsTracker.getModel().rotateAngle == angle) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.rotateAngle = angle;
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  /// Applies and saves the theme chosen in the options.
  void setTheme(ThemeKind kind) {
    auto theme = fThemeTracker.getSharedModel();
    if (theme.getKind() == kind) {
      return;
    }
    theme.setKind(kind);
    if (fThemeStore !is null) {
      fThemeStore(kind);
    }
  }

  /// Applies and saves the look of the controls chosen in the options.
  void setControlLook(ControlLook look) {
    auto theme = fThemeTracker.getSharedModel();
    if (theme.getLook() == look) {
      return;
    }
    theme.setLook(look);
    if (fControlLookStore !is null) {
      fControlLookStore(look);
    }
  }

  /// Applies and saves the mouse open action chosen in the options.
  void setMouseOpenAction(MouseOpenAction action) {
    auto settings = fSettingsTracker.getSharedModel();
    if (settings.getMouseOpenAction() == action) {
      return;
    }
    settings.setMouseOpenAction(action);
    if (fMouseOpenActionStore !is null) {
      fMouseOpenActionStore(action);
    }
  }

  /// Applies the committed text of a scale field; non-positive or
  /// non-numeric text is ignored, so the field reverts.
  void handleScaleFieldEdited(ScaleAxis axis, string text) {
    if (!hasSizedVideo() || !fOptionsTracker.getModel().scaleEnabled) {
      return;
    }
    const auto parsed = parseCropInt(text);
    if (parsed.isNull || parsed.get < 1) {
      return;
    }
    const auto cur = fOptionsTracker.getModel();
    const ScaleSize size = cur.outputScaleSize();
    const int shown = axis == ScaleAxis.w ? size.w : size.h;
    // Retyping the shown value still makes its axis lead the aspect.
    if (parsed.get == shown && cur.scaleDriver == axis) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.setScaleDimension(axis, parsed.get);
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void startCropSelection() {
    // Restarting would overwrite the snapshot that cancel restores.
    if (!hasSizedVideo() || fModelTracker.getModel().cropSelectionActive) {
      return;
    }
    // The area is selected on the source picture.
    leavePreview();
    const auto opt = fOptionsTracker.getModel();
    fCropSnapEnabled = opt.cropEnabled;
    fCropSnapRect = opt.cropRect;
    fCropDrag = CropDragState.init;
    fPanActive = false;
    auto m = fModelTracker.edit();
    m.activeOverlay = OverlayKind.none;
    m.cropSelectionActive = true;
    // Confirm and cancel reopen Options on this tab.
    m.optionsTab = OptionsTab.crop;
    fModelTracker.commit(m);
    syncPreviewCommandState();
  }

  void togglePreview() {
    if (fModelTracker.getModel().previewActive) {
      leavePreview();
    } else {
      enterPreview();
    }
  }

  /// Shows the video as exported, at 100%.
  void enterPreview() {
    if (!hasSizedVideo() || fModelTracker.getModel().cropSelectionActive) {
      return;
    }
    fPanActive = false;
    fZoomBeforePreview = fModelTracker.getModel().zoom;
    setPreviewActive(true);
    setZoom(ZoomState(false, 1.0f));
  }

  /// Shows the source again, at the zoom used before the preview.
  void leavePreview() {
    if (!fModelTracker.getModel().previewActive) {
      return;
    }
    fPanActive = false;
    setPreviewActive(false);
    setZoom(fZoomBeforePreview);
  }

  void setPreviewActive(bool active) {
    auto m = fModelTracker.edit();
    m.previewActive = active;
    fModelTracker.commit(m);
    syncPreviewCommandState();
  }

  void syncPreviewCommandState() {
    const auto m = fModelTracker.getModel();
    auto cmdState = getUiSystem().getCommands().getStateModel();
    cmdState.setEnabled(
      fCommands.preview.id, hasSizedVideo() && !m.cropSelectionActive
    );
    cmdState.setChecked(fCommands.preview.id, m.previewActive);
  }

  void confirmCropSelection() {
    fCropDrag = CropDragState.init;
    const auto cur = fOptionsTracker.getModel();
    const bool full = cur.cropRect.isFullFrame(
      cur.sourceWidth, cur.sourceHeight
    );
    auto opt = fOptionsTracker.edit();
    opt.cropEnabled = !full;
    if (!full) {
      opt.reencode = true;
    }
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
    auto m = fModelTracker.edit();
    m.cropSelectionActive = false;
    m.activeOverlay = OverlayKind.options;
    fModelTracker.commit(m);
    syncPreviewCommandState();
  }

  void cancelCropSelection() {
    fCropDrag = CropDragState.init;
    auto opt = fOptionsTracker.edit();
    opt.cropEnabled = fCropSnapEnabled;
    opt.cropRect = fCropSnapRect;
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
    auto m = fModelTracker.edit();
    m.cropSelectionActive = false;
    m.activeOverlay = OverlayKind.options;
    fModelTracker.commit(m);
    syncPreviewCommandState();
  }

  void handleCropMouseDown(in MouseEvent.AppEventViewValue val) {
    if (!fModelTracker.getModel().cropSelectionActive) {
      return;
    }
    if (val.buttons != 1) {
      startPan(val);
      return;
    }
    const auto opt = fOptionsTracker.getModel();
    if (opt.sourceWidth <= 0 || opt.sourceHeight <= 0) {
      return;
    }
    const RectF content = fView.getCropOverlay().getContentArea();
    // Widget-local, like the pointer position.
    const RectF area = RectF(0, 0, content.width, content.height);
    const auto geom = computeCropOverlayGeometry(
      area, fView.getCropOverlayState()
    );
    const PointF pos = PointF(val.localX, val.localY);
    const CropDragHandle handle = hitTestCropHandle(pos, geom);
    if (handle == CropDragHandle.none) {
      startPan(val);
      return;
    }
    fCropDrag.active = true;
    fCropDrag.handle = handle;
    fCropDrag.startPos = pos;
    fCropDrag.startRect = opt.cropRect;
    fCropDrag.videoRect = geom.videoRect;
    fCropDrag.sourceWidth = opt.sourceWidth;
    fCropDrag.sourceHeight = opt.sourceHeight;
  }

  void handleCropMouseMove(in MouseEvent.AppEventViewValue val) {
    dragPan(val);
    if (!fCropDrag.active) {
      return;
    }
    const CropRect next = applyCropDrag(
      fCropDrag, PointF(val.localX, val.localY)
    );
    if (next == fOptionsTracker.getModel().cropRect) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.cropRect = next;
    fOptionsTracker.commit(opt);
  }

  /// A tap outside the crop frame cycles the viewport UI mode like a tap
  /// on the video.
  void handleCropMouseUp(in MouseEvent.AppEventViewValue val) {
    endPan(val);
    if (!fCropDrag.active || val.buttons != 1) {
      return;
    }
    handleCropMouseMove(val);
    fCropDrag.active = false;
  }

  ZoomGeometry zoomGeometry() {
    const auto m = fModelTracker.getModel();
    const auto opt = fOptionsTracker.getModel();
    if (m.previewActive) {
      return ZoomGeometry(
        m.viewportSize, previewTransformFromOptions(opt).displaySize,
        m.pixelScaling
      );
    }
    return makeZoomGeometry(
      m.viewportSize, opt.sourceWidth, opt.sourceHeight, opt.sourceSar,
      m.pixelScaling
    );
  }

  /// Applies a zoom or pan change; a new scale ends the pointer drags.
  void setZoom(ZoomState next) {
    const ZoomState current = fModelTracker.getModel().zoom;
    if (next == current) {
      return;
    }
    if (next.fit != current.fit || next.scale != current.scale) {
      fPanActive = false;
      fCropDrag.active = false;
    }
    auto m = fModelTracker.edit();
    m.zoom = next;
    fModelTracker.commit(m);
  }

  bool handleZoomCommand(EventId id) {
    if (id == fCommands.zoomActual.id) {
      setZoom(ZoomState(false, 1.0f));
    } else if (id == fCommands.zoomFit.id) {
      setZoom(ZoomState.init);
    } else if (id == fCommands.zoomToggle.id) {
      setZoom(fModelTracker.getModel().zoom.fit
        ? ZoomState(false, 1.0f) : ZoomState.init);
    } else if (id == fCommands.zoomIn.id) {
      stepZoom(1, videoAreaCenter());
    } else if (id == fCommands.zoomOut.id) {
      stepZoom(-1, videoAreaCenter());
    } else {
      return false;
    }
    return true;
  }

  PointF videoAreaCenter() {
    const PointF area =
      scrollLayout(fModelTracker.getModel().zoom, zoomGeometry()).area;
    return PointF(area.x * 0.5f, area.y * 0.5f);
  }

  /// Zooms one ladder step in (`direction > 0`) or out around `anchor`.
  void stepZoom(int direction, PointF anchor) {
    const ZoomGeometry g = zoomGeometry();
    if (!g.isValid()) {
      return;
    }
    const ZoomState zoom = fModelTracker.getModel().zoom;
    const float scale = nextZoomStep(effectiveScale(zoom, g), direction);
    setZoom(zoomAt(zoom, g, scale, anchor));
  }

  bool handleZoomViewEvent(AppEvent ev) {
    if (fEvents.videoMouseDown.matches(ev)) {
      startPan(fEvents.videoMouseDown.payload(ev));
    } else if (fEvents.videoMouseDrag.matches(ev)) {
      dragPan(fEvents.videoMouseDrag.payload(ev));
    } else if (fEvents.videoMouseUp.matches(ev)) {
      endPan(fEvents.videoMouseUp.payload(ev));
    } else if (fEvents.videoWheel.matches(ev)) {
      handleVideoWheel(fEvents.videoWheel.payload(ev));
    } else if (fEvents.videoPinch.matches(ev)) {
      handleVideoPinch(fEvents.videoPinch.payload(ev));
    } else if (fEvents.videoScrollX.matches(ev)) {
      scrollVideo(PanAxis.x, fEvents.videoScrollX.payload(ev).offset);
    } else if (fEvents.videoScrollY.matches(ev)) {
      scrollVideo(PanAxis.y, fEvents.videoScrollY.payload(ev).offset);
    } else if (fEvents.viewportResized.matches(ev)) {
      setViewportSize(fEvents.viewportResized.payload(ev).viewportSize);
    } else {
      return false;
    }
    return true;
  }

  /// Starts a pan drag with the left or middle button.
  void startPan(in MouseEvent.AppEventViewValue val) {
    if (val.buttons != 1 && val.buttons != 2) {
      return;
    }
    fPanActive = true;
    fPanLast = PointF(val.windowX, val.windowY);
    fTapCandidate = val.buttons == 1;
    fTapStart = fPanLast;
  }

  /// Ends a pan drag; a left press released in place cycles the UI mode.
  void endPan(in MouseEvent.AppEventViewValue val) {
    const bool isTap =
      fPanActive && fTapCandidate && val.buttons == 1 && val.inside;
    fPanActive = false;
    fTapCandidate = false;
    if (isTap) {
      cycleViewportUiMode();
    }
  }

  void dragPan(in MouseEvent.AppEventViewValue val) {
    if (!fPanActive) {
      return;
    }
    const PointF pos = PointF(val.windowX, val.windowY);
    if (fTapCandidate
        && (abs(pos.x - fTapStart.x) > tapMaxMovePx
          || abs(pos.y - fTapStart.y) > tapMaxMovePx)) {
      fTapCandidate = false;
    }
    const PointF delta = PointF(pos.x - fPanLast.x, pos.y - fPanLast.y);
    fPanLast = pos;
    setZoom(panBy(fModelTracker.getModel().zoom, zoomGeometry(), delta));
  }

  /// One ladder step per wheel notch; smooth scrolling adds up to notches.
  void handleVideoWheel(in MouseEvent.AppEventViewValue val) {
    if (val.relY * fWheelSteps < 0.0f) {
      fWheelSteps = 0.0f;
    }
    fWheelSteps += val.relY;
    const PointF anchor = PointF(val.localX, val.localY);
    while (fWheelSteps >= 1.0f) {
      fWheelSteps -= 1.0f;
      stepZoom(1, anchor);
    }
    while (fWheelSteps <= -1.0f) {
      fWheelSteps += 1.0f;
      stepZoom(-1, anchor);
    }
  }

  /// Zooms continuously and follows the fingers. The first finger of a
  /// touchscreen pinch also acts as the mouse: what it dragged is undone.
  void handleVideoPinch(in MouseEvent.AppEventViewValue val) {
    cancelDragsForPinch();
    const ZoomGeometry g = zoomGeometry();
    // A starting pinch (scale 1, no motion) must not leave fit mode.
    if (!g.isValid()
        || (val.pinchScale == 1.0f && val.relX == 0.0f && val.relY == 0.0f)) {
      return;
    }
    const ZoomState zoom = fModelTracker.getModel().zoom;
    const float scale = effectiveScale(zoom, g) * val.pinchScale;
    const PointF anchor = PointF(val.localX - val.relX, val.localY - val.relY);
    setZoom(panBy(
      zoomAt(zoom, g, scale, anchor), g, PointF(val.relX, val.relY)
    ));
  }

  void cancelDragsForPinch() {
    fPanActive = false;
    if (!fCropDrag.active) {
      return;
    }
    fCropDrag.active = false;
    if (fOptionsTracker.getModel().cropRect != fCropDrag.startRect) {
      auto opt = fOptionsTracker.edit();
      opt.cropRect = fCropDrag.startRect;
      fOptionsTracker.commit(opt);
    }
  }

  void scrollVideo(PanAxis axis, long offset) {
    import std.math : lround;

    const ZoomState zoom = fModelTracker.getModel().zoom;
    const ZoomGeometry g = zoomGeometry();
    // The bar reports whole units: keep the fraction of an unmoved axis.
    if (lround(panRange(zoom, g, axis).offset) != offset) {
      setZoom(withPanOffset(zoom, g, axis, offset));
    }
  }

  void setViewportSize(PointF size) {
    syncPixelScaling();
    if (fModelTracker.getModel().viewportSize == size) {
      return;
    }
    auto m = fModelTracker.edit();
    m.viewportSize = size;
    fModelTracker.commit(m);
  }

  void syncMediaStreams() {
    if (fModelTracker.getModel().hasAudio == fMediaInfo.hasAudio()) {
      return;
    }
    auto m = fModelTracker.edit();
    m.hasAudio = fMediaInfo.hasAudio();
    fModelTracker.commit(m);
  }

  void syncPixelScaling() {
    const float scaling = getUiSystem().getPixelScaling();
    if (fModelTracker.getModel().pixelScaling == scaling) {
      return;
    }
    auto m = fModelTracker.edit();
    m.pixelScaling = scaling;
    fModelTracker.commit(m);
  }

  /// Applies the container chosen by combobox item `index`.
  void setReencodeContainer(size_t index) {
    const container = cast(ReencodeContainer) index;
    if (fOptionsTracker.getModel().reencodeContainer == container) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.reencodeContainer = container;
    opt.normalizeCodecsForContainer();
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void setVideoCodec(size_t index) {
    const auto list = videoCodecsForContainer(
      fOptionsTracker.getModel().reencodeContainer
    );
    if (index >= list.length) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.videoCodec = list[index];
    const auto q = videoQualityRange(opt.videoCodec);
    if (q.hasCrf) {
      opt.videoCrf = q.defaultCrf;
    }
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void setProresProfile(size_t index) {
    if (index > cast(size_t) ProresProfile.max) {
      return;
    }
    const profile = cast(ProresProfile) index;
    if (fOptionsTracker.getModel().proresProfile == profile) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.proresProfile = profile;
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void setAudioCodec(size_t index) {
    const auto list = audioCodecsForContainer(
      fOptionsTracker.getModel().reencodeContainer
    );
    if (index >= list.length) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.audioCodec = list[index];
    const int kbps = audioBitrateDefault(opt.audioCodec);
    if (kbps > 0) {
      opt.audioBitrateKbps = kbps;
    }
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void handleVideoQualityEdited(string text) {
    const auto parsed = parseCropInt(text);
    if (parsed.isNull) {
      fView.syncExportOptions(fOptionsTracker.getModel());
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.videoCrf = clampVideoCrf(opt.videoCodec, parsed.get);
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  void handleAudioBitrateEdited(string text) {
    const auto parsed = parseCropInt(text);
    if (parsed.isNull) {
      fView.syncExportOptions(fOptionsTracker.getModel());
      return;
    }
    auto opt = fOptionsTracker.edit();
    opt.audioBitrateKbps = clampAudioBitrate(parsed.get);
    fOptionsTracker.commit(opt);
    syncOptionsCommandState();
  }

  /// Mirrors `OptionsModel` into the command states and the view.
  void syncOptionsCommandState() {
    const auto opt = fOptionsTracker.getModel();
    const bool hasVideo = fMediaInfo.hasVideo();
    const bool hasSize = hasSizedVideo();
    auto cmdState = getUiSystem().getCommands().getStateModel();
    cmdState.setEnabled(fCommands.keepAudio.id, hasVideo);
    cmdState.setChecked(fCommands.keepAudio.id, opt.keepAudio);
    cmdState.setChecked(
      fCommands.exportButtonDumps.id, opt.exportButtonDumpsPlan
    );
    cmdState.setChecked(fCommands.reencode.id, opt.reencode);
    cmdState.setEnabled(fCommands.copyAudio.id, opt.reencode
      && opt.keepAudio && hasVideo && fMediaInfo.hasAudio());
    cmdState.setChecked(fCommands.copyAudio.id, opt.copyAudio);
    cmdState.setEnabled(fCommands.videoCodec.id, opt.reencode && hasVideo);
    cmdState.setChecked(fCommands.videoCodec.id, opt.videoCodecEnabled);
    cmdState.setEnabled(
      fCommands.audioCodec.id,
      opt.reencode && opt.keepAudio && fMediaInfo.hasAudio() && !opt.copyAudio
    );
    cmdState.setChecked(fCommands.audioCodec.id, opt.audioCodecEnabled);
    cmdState.setEnabled(fCommands.crop.id, hasSize);
    cmdState.setChecked(fCommands.crop.id, opt.cropEnabled);
    cmdState.setEnabled(fCommands.cropPadEven.id, hasSize);
    cmdState.setChecked(fCommands.cropPadEven.id, opt.cropPadEven);
    cmdState.setEnabled(fCommands.cropSelect.id, hasSize);
    cmdState.setEnabled(fCommands.scale.id, hasSize);
    cmdState.setChecked(fCommands.scale.id, opt.scaleEnabled);
    cmdState.setEnabled(fCommands.scaleKeepAspect.id, hasSize);
    cmdState.setChecked(fCommands.scaleKeepAspect.id, opt.scaleKeepAspect);
    cmdState.setEnabled(fCommands.scalePadEven.id, hasSize);
    cmdState.setChecked(fCommands.scalePadEven.id, opt.scalePadEven);
    cmdState.setEnabled(fCommands.flipHorizontal.id, hasSize);
    cmdState.setChecked(fCommands.flipHorizontal.id, opt.flipHorizontal);
    cmdState.setEnabled(fCommands.flipVertical.id, hasSize);
    cmdState.setChecked(fCommands.flipVertical.id, opt.flipVertical);
    cmdState.setEnabled(fCommands.rotate.id, hasSize);
    cmdState.setChecked(fCommands.rotate.id, opt.rotateEnabled);
    syncMediaCommandState();
    syncPreviewCommandState();
    fView.syncExportOptions(opt);
  }

  /// Disables playback, stepping, mark, zoom, info and export commands when
  /// no media file is open.
  void syncMediaCommandState() {
    const bool hasMedia = fModelTracker.getModel().hasMedia;
    const bool hasVideo = hasMedia && fMediaInfo.hasVideo();
    auto cmdState = getUiSystem().getCommands().getStateModel();
    cmdState.setEnabled(fCommands.playPause.id, hasMedia);
    cmdState.setEnabled(fCommands.shuttleK.id, hasMedia);
    cmdState.setEnabled(fCommands.shuttleJ.id, hasMedia);
    cmdState.setEnabled(fCommands.shuttleL.id, hasMedia);
    cmdState.setEnabled(fCommands.toggleLoop.id, hasMedia);
    cmdState.setEnabled(fCommands.mute.id, hasMedia);
    cmdState.setEnabled(fCommands.stepFrameBack.id, hasMedia);
    cmdState.setEnabled(fCommands.stepFrameFwd.id, hasMedia);
    cmdState.setEnabled(fCommands.cycleStepMode.id, hasMedia);
    cmdState.setEnabled(fCommands.stepSecondBack.id, hasMedia);
    cmdState.setEnabled(fCommands.stepSecondFwd.id, hasMedia);
    cmdState.setEnabled(fCommands.markIn.id, hasMedia);
    cmdState.setEnabled(fCommands.markOut.id, hasMedia);
    cmdState.setEnabled(fCommands.jumpMarkIn.id, hasMedia);
    cmdState.setEnabled(fCommands.jumpMarkOut.id, hasMedia);
    cmdState.setEnabled(fCommands.jumpStart.id, hasMedia);
    cmdState.setEnabled(fCommands.jumpEnd.id, hasMedia);
    cmdState.setEnabled(fCommands.resetMarks.id, hasMedia);
    cmdState.setEnabled(fCommands.jumpTo.id, hasMedia);
    cmdState.setEnabled(fCommands.dumpPlan.id, hasMedia);
    cmdState.setEnabled(fCommands.exportCut.id, hasMedia);
    cmdState.setEnabled(fCommands.info.id, hasMedia);
    cmdState.setEnabled(fCommands.saveFrame.id, hasVideo);
    cmdState.setEnabled(fCommands.zoomActual.id, hasVideo);
    cmdState.setEnabled(fCommands.zoomFit.id, hasVideo);
    cmdState.setEnabled(fCommands.zoomToggle.id, hasVideo);
    cmdState.setEnabled(fCommands.zoomIn.id, hasVideo);
    cmdState.setEnabled(fCommands.zoomOut.id, hasVideo);
  }

  void requestOpenFile() {
    if (isExportRunning()) {
      setStatusMessage("Cannot open another file while exporting.");
      return;
    }
    if (fModelTracker.getModel().hasMedia && fShuttle.shouldDumpOnExit()) {
      Widget box = fView.getConfirmOpenBox();
      if (box !is null) {
        showDialog(getUiSystem(), box);
        return;
      }
    }
    showOpenFileDialog();
  }

  void showOpenFileDialog() {
    Widget card = fView.getOpenFileDialog();
    if (card is null) {
      return;
    }
    const string startDir = fMediaInfo.path.length > 0
      ? dirName(fMediaInfo.path)
      : fLastOpenDir;
    showFileDialog(getUiSystem(), card, startDir, null);
  }

  void showOutputDirDialog() {
    Widget card = fView.getOutputDirDialog();
    if (card is null) {
      return;
    }
    const string startDir = fOptionsTracker.getModel().outputDir;
    showFileDialog(getUiSystem(), card, startDir, null);
  }

  void toggleUseOutputDir() {
    auto opt = fOptionsTracker.edit();
    const bool next = !opt.useOutputDir;
    const string currentDir = opt.outputDir;
    opt.useOutputDir = next;
    fOptionsTracker.commit(opt);
    if (fUseOutputDirStore !is null) {
      fUseOutputDirStore(next);
    }
    if (next && fOutputDirStore !is null) {
      fOutputDirStore(currentDir);
    }
    syncOptionsCommandState();
  }

  void setSavedOutputDir(string dir) {
    if (fOptionsTracker.getModel().outputDir == dir) {
      return;
    }
    auto opt = fOptionsTracker.edit();
    const bool persist = opt.useOutputDir;
    opt.outputDir = dir;
    fOptionsTracker.commit(opt);
    if (persist && fOutputDirStore !is null) {
      fOutputDirStore(dir);
    }
    syncOptionsCommandState();
  }

  void openMediaFile(string path) {
    const ProbeResult probed = probeMediaFile(path);
    if (!probed.ok) {
      showOpenError(path, probed.errorMessage);
      return;
    }
    stopAllTimers();
    if (fSession !is null) {
      fSession.close();
      fSession = null;
    }
    fMediaInfo = cloneMediaInfo(probed.info);
    fKeyframes = probed.keyframes;
    fLastPresentedSeq = 0;
    fBusyVisible = false;

    PlayerSessionParams sp;
    sp.withUi(getUiSystem())
      .withMediaInfo(fMediaInfo)
      .withKeyframes(fKeyframes)
      .withEosEvent(fEvents.videoEos.id)
      .withSwDecode(fSwDecode);
    fSession = new PlayerSession(sp);
    fView.setVideoStream(fMediaInfo.hasVideo() ? fSession.getStream() : null);
    if (fMediaInfo.hasVideo()) {
      fSession.setVideoWidget(fView.getVideoWidget());
      fSession.notifyClockChanged();
    }

    const long fd = fMediaInfo.frameDurationUs > 0
      ? fMediaInfo.frameDurationUs : 40_000;
    ShuttleParams shParams;
    shParams.withHost(fSession)
      .withKeyframes(fKeyframes)
      .withDurationUs(fMediaInfo.durationUs)
      .withFrameDurationUs(fd)
      .withLastPositionUs(fMediaInfo.lastPositionUs)
      .withHasVideo(fMediaInfo.hasVideo());
    fShuttle = new ShuttleController(shParams);

    auto m = fModelTracker.edit();
    m.hasMedia = true;
    m.hasVideo = fMediaInfo.hasVideo();
    m.hasAudio = fMediaInfo.hasAudio();
    m.durationUs = fMediaInfo.durationUs;
    m.frameDurationUs = fd;
    m.markInUs = 0;
    m.markOutUs = fMediaInfo.lastPositionUs;
    m.positionUs = 0;
    m.playing = false;
    m.speed = 0.0;
    m.seekBusy = false;
    m.cropSelectionActive = false;
    m.previewActive = false;
    m.zoom = ZoomState.init;
    m.filename = baseName(fMediaInfo.path);
    m.fullPath = fMediaInfo.path;
    m.infoText = formatMediaInfoText(fMediaInfo, fKeyframes)
      ~ "\n\n" ~ yvidtrimVersionBanner();
    fModelTracker.commit(m);

    auto sb = fScrollbarTracker.edit();
    const auto freshSb = makeTimelineScrollbarModel(
      fMediaInfo.durationUs, fMediaInfo.frameDurationUs
    );
    sb.min = freshSb.min;
    sb.max = freshSb.max;
    sb.value = freshSb.value;
    sb.visibleSize = freshSb.visibleSize;
    sb.stepSize = freshSb.stepSize;
    fScrollbarTracker.commit(sb);

    auto opt = fOptionsTracker.edit();
    opt.cropEnabled = false;
    opt.cropRect = CropRect.init;
    opt.scaleEnabled = false;
    opt.scaleW = 0;
    opt.scaleH = 0;
    opt.sourceWidth = 0;
    opt.sourceHeight = 0;
    opt.sourceSar = typeof(opt.sourceSar).init;
    fOptionsTracker.commit(opt);
    initCropOptionsFromMedia();

    getUiSystem().setWindowTitle("yvidtrim - " ~ baseName(fMediaInfo.path));
    const string openedDir = dirName(fMediaInfo.path);
    fLastOpenDir = openedDir;
    if (fLastOpenDirStore !is null) {
      fLastOpenDirStore(openedDir);
    }
    syncOptionsCommandState();
    syncFromShuttle();
  }

  void showOpenError(string path, string reason) {
    Widget layer = getUiSystem().getDialogLayer();
    if (layer is null) {
      setStatusMessage("Cannot open file: " ~ reason);
      return;
    }
    if (fOpenErrorBox !is null) {
      getUiSystem().releaseWidget(fOpenErrorBox);
      fOpenErrorBox = null;
    }
    MessageBoxBuilder b;
    fOpenErrorBox = b.namePrefix("openError")
      .title("Cannot Open File")
      .message("Cannot probe '" ~ baseName(path) ~ "':\n" ~ reason)
      .buttons(MessageBoxButtons.ok)
      .icon(MessageBoxIcon.error)
      .build(getUiSystem(), layer);
    showDialog(getUiSystem(), fOpenErrorBox);
  }

  void syncFullscreenModel(bool enabled) {
    getUiSystem().getCommands().getStateModel().setChecked(
      fCommands.fullscreen.id, enabled
    );
    if (fModelTracker.getModel().fullscreen == enabled) {
      return;
    }
    auto m = fModelTracker.edit();
    m.fullscreen = enabled;
    fModelTracker.commit(m);
  }

  void cycleViewportUiMode() {
    auto m = fModelTracker.edit();
    m.viewportUiMode =
      nextViewportUiMode(fModelTracker.getModel().viewportUiMode);
    fModelTracker.commit(m);
  }

  bool syncFromShuttle() {
    syncTimers();
    syncModelFromShuttle();
    return syncScrollbarFromShuttle();
  }

  bool syncScrollbarFromShuttle() {
    const ShuttleState st = fShuttle.getState();
    if (st.dragging) {
      return false;
    }
    const long durUs = fShuttle.getDurationUs();
    const long fdUs = fShuttle.getFrameDurationUs();
    const long maxMs = durUs > 0 ? durUs / 1000 : 0;
    const long rawPosMs = st.positionUs > 0 ? st.positionUs / 1000 : 0;
    const long posMs = rawPosMs > maxMs ? maxMs : rawPosMs;
    const long visMs = maxMs > 40 ? maxMs / 40 : 1;
    const long stepMs = fdUs >= 1000 ? fdUs / 1000 : 1;

    const auto sb = fScrollbarTracker.getModel();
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
    const ShuttleState st = fShuttle.getState();
    auto cmdState = getUiSystem().getCommands().getStateModel();
    cmdState.setChecked(fCommands.toggleLoop.id, st.loopEnabled);
    cmdState.setChecked(fCommands.mute.id, st.muted);
    const auto cur = fModelTracker.getModel();
    const bool hasVid = fShuttle.hasVideo();
    const long durUs = fShuttle.getDurationUs();
    const long fdUs = fShuttle.getFrameDurationUs();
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
    const ShuttleState st = fShuttle.getState();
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
    if (!fShuttle.getState().seekPending) {
      return Effects();
    }
    fBusyVisible = true;
    syncRepeatTimer(fBusyAnimTimerId, true, busyAnimIntervalMs);
    syncModelFromShuttle();
    return Effects.withUpdate() | Effects.withView();
  }

  Effects handleBusyAnimTimer(float dt) {
    if (!fBusyVisible || !fShuttle.getState().seekPending) {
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
    stopTimer(fStatusTimerId);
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
  import yguilib.controls.register : registerStandardControls;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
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
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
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
  assert(shuttle.getState().playing && shuttle.getState().speed == 1.0);
  assert(sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.space, Scancode.space, 0, false)
  ).consume);
  assert(!shuttle.getState().playing && shuttle.getState().speed == 0.0);

  // J / L shuttle and timer lifecycle.
  assert(sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.l, Scancode.l, 0, false)
  ).consume);
  assert(shuttle.getState().speed == 1.0);
  assert(ctrl.fShuttleTimerId == invalidTimerId);
  foreach (_; 0 .. 3) {
    sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.l, Scancode.l, 0, false)
    );
  }
  assert(shuttle.getState().speed == 8.0);
  assert(ctrl.fShuttleTimerId != invalidTimerId);

  // K parks immediately and stops shuttle timer.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.k, Scancode.k, 0, false)
  );
  assert(shuttle.getState().speed == 0.0);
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
  assert(shuttle.getState().positionUs == 40_000);

  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.l, Scancode.l, 0, false)
  );
  const TimerId dwellId = ctrl.fDwellTimerId;
  assert(dwellId != invalidTimerId);
  assert(ctrl.onTimer(dwellId, 0.25f).view);
  assert(shuttle.getState().speed == 0.5);
  sendKey(
    keyEv(AppEvent.Kind.keyUp, Keycode.l, Scancode.l, 0, false)
  );
  assert(shuttle.getState().speed == 0.0);
  sendKey(
    keyEv(AppEvent.Kind.keyUp, Keycode.k, Scancode.k, 0, false)
  );

  // Step brackets, Shift+arrows, Home/End, marks auto-swap, Shift+I/O.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.rightbracket, Scancode.rightbracket,
      0, false)
  );
  assert(shuttle.getState().positionUs == 80_000);
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.leftbracket, Scancode.leftbracket,
      0, false)
  );
  assert(shuttle.getState().positionUs == 40_000);

  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.right, Scancode.right,
      Keymod.shift, false)
  );
  assert(shuttle.getState().positionUs == 1_040_000);
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.o, Scancode.o, 0, false)
  );
  assert(shuttle.getState().markOutUs == 1_040_000);

  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.right, Scancode.right,
      Keymod.shift, false)
  );
  // Setting In past Out auto-swaps.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.i, Scancode.i, 0, false)
  );
  assert(shuttle.getState().markInUs == 1_040_000);
  assert(shuttle.getState().markOutUs == 2_040_000);
  assert(ctrl.shouldDumpOnExit());
  assert(ctrl.formatExitDump().indexOf("ffmpeg") >= 0);

  // Shift+I / Shift+O jump to marks; Home / End jump to bounds.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.home, Scancode.home, 0, false)
  );
  assert(shuttle.getState().positionUs == 0);
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.o, Scancode.o, Keymod.shift, false)
  );
  assert(shuttle.getState().positionUs == 2_040_000);
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.i, Scancode.i, Keymod.shift, false)
  );
  assert(shuttle.getState().positionUs == 1_040_000);
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.end, Scancode.end, 0, false)
  );
  assert(shuttle.getState().positionUs == 9_960_000);

  // Shift+L toggles loop.
  sendKey(
    keyEv(AppEvent.Kind.keyDown, Keycode.l, Scancode.l, Keymod.shift, false)
  );
  assert(shuttle.getState().loopEnabled);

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
  assert(shuttle.getState().positionUs == 3_000_000);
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
  import yguilib.controls.register : registerStandardControls;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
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
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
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
  assert(shuttle.getState().playing);
  assert(ctrl.fAudioUiTimerId != invalidTimerId);
  host.nowUs = 2_500_000;
  assert(ctrl.onTimer(ctrl.fAudioUiTimerId, 0.033f).view);
  assert(shuttle.getState().positionUs == 2_500_000);

  ctrl.handleEvent(fireForTest(cmds.playPause));
  assert(!shuttle.getState().playing);
  assert(ctrl.fAudioUiTimerId == invalidTimerId);

  ctrl.onPop();
}

unittest {
  import std.algorithm.searching : canFind;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.text_edit_comp : TextEditPayload;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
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
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  const dialogCancelEv = ui.getEvents().set!DialogLayerEvents().cancel;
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

  assert(modelTracker.getModel().infoText.canFind("overlay_sample.mp4"));
  assert(modelTracker.getModel().infoText.canFind(yvidtrimVersionBanner()));

  // Dispatches like the event loop's controller pass, modal barrier
  // included, then syncs the view (shows/hides the overlay dialogs).
  HandleResult dispatch(AppEvent ev) {
    HandleResult res;
    if (!((ev.isKeyboardEvent() || ev.isMouseEvent()) &&
        ui.hasBlockingInputContext())) {
      res = ev.isKeyboardEvent()
        ? dispatchKeyForTest(ctrl, ui, ev) : ctrl.handleEvent(ev);
    }
    view.syncForTest();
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
  assert(shuttle.getState().playing);
  dispatch(question);
  assert(!shuttle.getState().playing);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.help);
  assert(ui.hasBlockingInputContext());

  // The modal barrier blocks player keys and `?` while Help is open.
  assert(!dispatch(keyEv(Keycode.space, Scancode.space, 0)).consume);
  assert(!shuttle.getState().playing);
  assert(!dispatch(question).consume);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.help);
  // Opening Help again while it is open is a no-op.
  ctrl.handleEvent(fireForTest(cmds.help));
  assert(modelTracker.getModel().activeOverlay == OverlayKind.help);
  // Esc arrives as the dialog layer's cancel event and closes Help.
  dispatchView(dialogCancelEv);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.none);
  assert(!ui.hasBlockingInputContext());

  // Help button opens Help (a second press keeps it open), backdrop click
  // dismisses it; the backdrop event comes from the shared dialog layer.
  assert(ui.getDialogLayer().components.mouseEvent.mouseDown
    == events.overlayBackdropClick);
  dispatchCommand(cmds.help);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.help);
  ctrl.handleEvent(fireForTest(cmds.help));
  assert(modelTracker.getModel().activeOverlay == OverlayKind.help);
  dispatchView(events.overlayBackdropClick);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.none);

  // Ctrl+Alt+I opens Info and pauses playback; while open it is blocked;
  // the Close button dismisses it.
  dispatchCommand(cmds.playPause);
  assert(shuttle.getState().playing);
  AppEvent ctrlAltI = keyEv(Keycode.i, Scancode.i,
    Keymod.ctrl | Keymod.alt);
  dispatch(ctrlAltI);
  assert(!shuttle.getState().playing);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.info);
  assert(!dispatch(ctrlAltI).consume);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.info);
  dispatchView(events.overlayClose);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.none);

  // Export running -> Esc/cancel/backdrop do not dismiss -> Cancel ->
  // cancel closes.
  dispatchCommand(cmds.playPause);
  assert(shuttle.getState().playing);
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
  assert(!shuttle.getState().playing);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.exportLog);
  assert(modelTracker.getModel().exportProgress == 0.5);
  assert(!modelTracker.getModel().exportFinished);
  assert(ui.hasBlockingInputContext());

  assert(!dispatch(keyEv(Keycode.escape, Scancode.escape, 0)).consume);
  dispatchView(dialogCancelEv);
  dispatchView(events.overlayBackdropClick);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.exportLog);

  // Clicking Cancel transitions to cancelled & finished ("Close" button).
  dispatchView(events.exportAction);
  assert(modelTracker.getModel().exportStatus == ExportStatus.cancelled);
  assert(modelTracker.getModel().exportFinished);

  // Cancel (Esc) now dismisses the Export overlay (as does Close).
  dispatchView(dialogCancelEv);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.none);
  assert(!ui.hasBlockingInputContext());

  // G opens the jump dialog preset with the current time; Esc closes it.
  dispatch(keyEv(Keycode.g, Scancode.g, 0));
  assert(modelTracker.getModel().activeOverlay == OverlayKind.jumpTo);
  dispatchView(dialogCancelEv);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.none);

  // Entering a text does not jump, so Cancel after it does not either; a
  // commit after the dialog closed is ignored. OK with a rejected entry keeps
  // the dialog open with the text and a note; with a valid one it seeks
  // (clamped to the duration), clears the note and closes the dialog.
  AppEvent jumpEdit(string text) {
    return events.jumpEdited.make(null, TextEditPayload(text, 0, 0, 0));
  }
  string jumpText() {
    return view.getOverlayWidgets().getJumpEditTracker().getModel().text;
  }
  const long beforeJump = shuttle.getState().positionUs;
  dispatchCommand(cmds.jumpTo);
  dispatch(jumpEdit("1.5"));
  assert(modelTracker.getModel().activeOverlay == OverlayKind.jumpTo);
  dispatchView(events.overlayClose);
  dispatch(jumpEdit("1.5"));
  dispatchView(events.jumpConfirm);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.none);
  assert(shuttle.getState().positionUs == beforeJump);

  dispatchCommand(cmds.jumpTo);
  dispatch(jumpEdit("60:60"));
  assert(modelTracker.getModel().jumpError.length == 0);
  dispatchView(events.jumpConfirm);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.jumpTo);
  assert(modelTracker.getModel().jumpError.length > 0);
  assert(jumpText() == "60:60");
  dispatch(jumpEdit("1.5"));
  assert(modelTracker.getModel().jumpError.length == 0);
  dispatchView(events.jumpConfirm);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.none);
  const long jumped = shuttle.getState().positionUs;
  assert(jumped >= 1_460_000 && jumped <= 1_540_000);
  dispatchCommand(cmds.jumpTo);
  assert(modelTracker.getModel().jumpError.length == 0);
  // Frame 25 of the 25 fps fixture starts at 1 s.
  dispatch(jumpEdit("f25"));
  dispatchView(events.jumpConfirm);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.none);
  const long framed = shuttle.getState().positionUs;
  assert(framed >= 1_000_000 && framed < 1_040_000);
  dispatchCommand(cmds.jumpTo);
  dispatch(jumpEdit("99:"));
  dispatchView(events.jumpConfirm);
  assert(shuttle.getState().positionUs > jumped
    && shuttle.getState().positionUs <= shuttle.getDurationUs());
  assert(modelTracker.getModel().activeOverlay == OverlayKind.none);

  // Ctrl+Enter starts export, pauses playback, and marks marks exported.
  sendKey(keyEv(Keycode.right, Scancode.right, 0));
  sendKey(keyEv(Keycode.i, Scancode.i, 0));
  assert(ctrl.shouldDumpOnExit());
  sendKey(keyEv(Keycode.return_, Scancode.return_, Keymod.ctrl));
  assert(modelTracker.getModel().activeOverlay == OverlayKind.exportLog);
  assert(!ctrl.shouldDumpOnExit());

  ctrl.onPop();
}

unittest {
  import std.algorithm.searching : canFind;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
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
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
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
  import yguilib.controls.register : registerStandardControls;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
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
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  const dialogCancelEv = ui.getEvents().set!DialogLayerEvents().cancel;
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
  assert(!modelTracker.getModel().muted && !host.isMuted);
  assert(sendKey(keyEv(Keycode.m, Scancode.m, 0)).consume);
  assert(modelTracker.getModel().muted && host.isMuted);
  assert(ctrl.handleEvent(fireForTest(cmds.mute))
    .consume);
  assert(!modelTracker.getModel().muted && !host.isMuted);

  // Dispatches like the event loop's controller pass, modal barrier
  // included, then syncs the view (shows/hides the overlay dialogs).
  HandleResult dispatch(AppEvent ev) {
    HandleResult res;
    if (!((ev.isKeyboardEvent() || ev.isMouseEvent()) &&
        ui.hasBlockingInputContext())) {
      res = ev.isKeyboardEvent()
        ? dispatchKeyForTest(ctrl, ui, ev) : ctrl.handleEvent(ev);
    }
    view.syncForTest();
    return res;
  }

  // F and Full button toggle fullscreen; Esc exits fullscreen after overlays.
  assert(!ui.isFullscreen() && !modelTracker.getModel().fullscreen);
  assert(dispatch(keyEv(Keycode.f, Scancode.f, 0)).consume);
  assert(ui.isFullscreen() && modelTracker.getModel().fullscreen);

  // Esc (as dialog cancel) dismisses Help first, keeping fullscreen.
  assert(dispatch(keyEv(Keycode.question, Scancode.slash, Keymod.shift))
    .consume);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.help);
  assert(!dispatch(keyEv(Keycode.escape, Scancode.escape, 0)).consume);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.help);
  assert(dispatch(ViewAppEventBuilder(dialogCancelEv).build()).consume);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.none);
  assert(ui.isFullscreen() && modelTracker.getModel().fullscreen);

  // Esc with no overlay exits fullscreen; next Esc is unhandled.
  assert(dispatch(keyEv(Keycode.escape, Scancode.escape, 0)).consume);
  assert(!ui.isFullscreen() && !modelTracker.getModel().fullscreen);
  auto escPlain = dispatch(keyEv(Keycode.escape, Scancode.escape, 0));
  assert(escPlain == HandleResult.nothing());

  // Full button and WM fullscreen events sync model state.
  assert(
    ctrl.handleEvent(fireForTest(cmds.fullscreen))
      .consume
  );
  assert(ui.isFullscreen() && modelTracker.getModel().fullscreen);
  auto leaveRes = ctrl.handleEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowLeaveFullscreen, AppEvent.WindowData(1, 1280, 720, 1.0f)
  ));
  assert(leaveRes.effects.view);
  assert(!modelTracker.getModel().fullscreen);
  auto enterRes = ctrl.handleEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowEnterFullscreen,
    AppEvent.WindowData(1, 1920, 1080, 1.0f)
  ));
  assert(enterRes.effects.view);
  assert(modelTracker.getModel().fullscreen);

  // V cycles all 4 ViewportUiMode states while preserving playback & overlays.
  assert(modelTracker.getModel().viewportUiMode == ViewportUiMode.full);
  assert(sendKey(keyEv(Keycode.space, Scancode.space, 0)).consume);
  assert(shuttle.getState().playing);

  assert(sendKey(keyEv(Keycode.v, Scancode.v, 0)).consume);
  assert(modelTracker.getModel().viewportUiMode == ViewportUiMode.videoOnly);
  assert(shuttle.getState().playing);

  assert(sendKey(keyEv(Keycode.v, Scancode.v, 0)).consume);
  assert(modelTracker.getModel().viewportUiMode
    == ViewportUiMode.videoTimeTopLeft);

  assert(sendKey(keyEv(Keycode.v, Scancode.v, 0)).consume);
  assert(
    modelTracker.getModel().viewportUiMode
      == ViewportUiMode.videoTimeBottomRight
  );

  // Help overlay blocks V while open; closing restores V cycling back to full.
  assert(dispatch(keyEv(Keycode.question, Scancode.slash, Keymod.shift))
    .consume);
  assert(modelTracker.getModel().activeOverlay == OverlayKind.help);
  auto blockedV = dispatch(keyEv(Keycode.v, Scancode.v, 0));
  assert(blockedV == HandleResult.nothing());
  assert(
    modelTracker.getModel().viewportUiMode
      == ViewportUiMode.videoTimeBottomRight
  );
  assert(dispatch(ViewAppEventBuilder(dialogCancelEv).build()).consume);
  assert(dispatch(keyEv(Keycode.v, Scancode.v, 0)).consume);
  assert(modelTracker.getModel().viewportUiMode == ViewportUiMode.full);

  ctrl.onPop();
}

// Help/Info overlay scroll keys & wheel are kept from MainController by the
// modal barrier (no shuttle), while j/k drive shuttle once Help is closed.
unittest {
  import yguilib.widgets.widget_view : findWidgetView;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.scrollable_textbox : ScrollableTextBoxEvents,
    ScrollableTextBoxWidgetView, scrollableTextBoxWidgetViewName;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.render.render_types : PointF, RectF;
  import yguilib.uisystem : keyEventsSystem, makeHeadlessUiSystem,
    runQueuedEvents;
  import yguilib.widgets.widget : Widget;
  import yguilib.widgets.scroll_comp : ScrollableArea;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  auto stbCtrl = registerStandardControls(ui).scrollableTextBox;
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
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  const dialogCancelEv = ui.getEvents().set!DialogLayerEvents().cancel;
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
    foreach (c; w.getChildren()) {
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

  auto keySys = keyEventsSystem(ui);

  // Capture -> controllers (with modal barrier) -> bubble (keySys).
  HandleResult dispatch(AppEvent ev) {
    WidgetSystemContext ctx;
    ctx.host = ui;
    ctx.root = view.getRootWidget();
    void collect(Widget w) {
      ctx.visibleWidgets ~= VisibleWidget(w, w.rect);
      foreach (child; w.getChildren()) {
        collect(child);
      }
    }
    collect(ctx.root);
    if (keySys.handleCaptureEvent(ev, ctx).consumed) {
      runQueuedEvents(ui);
      return HandleResult.consumed();
    }
    const bool blocked = (ev.isKeyboardEvent() || ev.isMouseEvent()) &&
      ui.hasBlockingInputContext();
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
      runQueuedEvents(ui);
      return HandleResult.consumed();
    }
    return HandleResult.nothing();
  }

  Widget dialogLayer = findByName(view.getRootWidget(), "dialogLayer");
  Widget helpCard = findByName(dialogLayer, "helpCard");
  Widget helpBox = findByName(helpCard, "helpTextBox");
  assert(dialogLayer !is null && helpCard !is null && helpBox !is null);
  assert(ui.getDialogLayer() is dialogLayer);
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
      ui.getEvents().set!ScrollableTextBoxEvents().areaChanged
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
  view.syncForTest();
  assert(dialogLayer.visible && helpCard.visible);
  // As the loop does after the key: applies the pending scroll to top.
  stbv.update();
  assert(dispatch(keyEv(Keycode.j, Scancode.j, 0)).consume);
  assert(area.components.scrollableArea.offset.y == 24.0f);
  assert(shuttle.getState().speed == 0.0);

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
  import yguilib.widgets.input_comp : MouseEvent;
import yguilib.widgets.widget : Widget;

  assert(dispatch(
    ViewAppEventBuilder(ui.getEvents().set!ScrollableTextBoxEvents().mouseWheel)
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
  view.syncForTest();
  assert(!dialogLayer.visible && !helpCard.visible);
  assert(dispatch(keyEv(Keycode.j, Scancode.j, 0)).consume);
  assert(shuttle.getState().speed == -1.0);
  assert(dispatch(keyEv(Keycode.k, Scancode.k, 0)).consume);
  assert(shuttle.getState().speed == 0.0);
  assert(area.components.scrollableArea.offset.y == 40.0f);

  ctrl.onPop();
}

// Seek busy indicator debounce, animation timer, and presentation/EOS cleanup.
unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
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
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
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
  import yguilib.video.frame : VideoEos;
  import yguilib.widgets.video_comp : VideoPresented;

  AppEvent presentedEv(long ptsUs, uint gen) {
    return events.videoPresented.make(null, VideoPresented(ptsUs, gen));
  }

  AppEvent eosEv(uint gen) {
    return events.videoEos.make(null, VideoEos(gen));
  }

  // Fast seek presented before debounce delay never shows busy indicator.
  ctrl.handleEvent(events.timelineDrag.make(null, DragState(true)));
  ctrl.handleEvent(events.timelineSeek.make(null, ScrollPos(2_000)));
  assert(!modelTracker.getModel().seekBusy);
  assert(ctrl.fBusyDelayTimerId != invalidTimerId);
  assert(ctrl.fBusyAnimTimerId == invalidTimerId);
  const uint genFast = host.lastGeneration;
  ctrl.handleEvent(presentedEv(2_000_000, genFast));
  assert(!modelTracker.getModel().seekBusy);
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
  assert(modelTracker.getModel().seekBusy);
  assert(ctrl.fBusyAnimTimerId != invalidTimerId);
  assert(ctrl.onTimer(ctrl.fBusyAnimTimerId, 0.016f).view);

  // Matching presentation hides busy indicator and stops animation timer.
  const uint genSlow = host.lastGeneration;
  ctrl.handleEvent(presentedEv(5_000_000, genSlow));
  assert(!modelTracker.getModel().seekBusy);
  assert(ctrl.fBusyDelayTimerId == invalidTimerId);
  assert(ctrl.fBusyAnimTimerId == invalidTimerId);

  // EOS for pending generation also clears busy indicator.
  ctrl.handleEvent(events.timelineDrag.make(null, DragState(false)));
  const TimerId endDelayId = ctrl.fBusyDelayTimerId;
  assert(endDelayId != invalidTimerId);
  assert(ctrl.onTimer(endDelayId, 0.12f).view);
  assert(modelTracker.getModel().seekBusy);
  ctrl.handleEvent(eosEv(host.lastGeneration));
  assert(!modelTracker.getModel().seekBusy);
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
  assert(modelTracker.getModel().seekBusy);
  // Presentation hides busy and starts a fresh delay timer for catch-up seek.
  ctrl.handleEvent(presentedEv(3_940_000, rewindGen1));
  assert(!modelTracker.getModel().seekBusy);
  assert(ctrl.fBusyAnimTimerId == invalidTimerId);
  assert(ctrl.fBusyDelayTimerId != invalidTimerId);
  assert(host.lastGeneration > rewindGen1);

  ctrl.onPop();
}

// Regression: audio-only playback and long-GOP video rewind must update
// ScrollbarModel from MainController so ScrollbarWidgetViewController moves
// the thumb on every timer tick, not only on videoPresented/keyframe events.
unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  // 1. Audio-only playback advances ScrollbarModel on every audio UI tick.
  {
    auto ui = makeHeadlessUiSystem();
    auto sbCtrl = registerStandardControls(ui).scrollbars;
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
    const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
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

    assert(sbTracker.getModel().max == 10_000);
    assert(sbTracker.getModel().value == 0);
    sbCtrl.update();

    ctrl.handleEvent(fireForTest(cmds.playPause));
    assert(ctrl.fAudioUiTimerId != invalidTimerId);

    host.nowUs = 1_500_000;
    assert(ctrl.onTimer(ctrl.fAudioUiTimerId, 0.033f).view);
    assert(sbTracker.getModel().value == 1_500);
    import yguilib.controls.scrollbars : ScrollbarWidgetView,
      scrollbarWidgetViewName;
    import yguilib.widgets.widget_view : findWidgetView;
    findWidgetView!ScrollbarWidgetView(
      ui, scrollbarWidgetViewName
    ).update();

    host.nowUs = 4_250_000;
    assert(ctrl.onTimer(ctrl.fAudioUiTimerId, 0.033f).view);
    assert(sbTracker.getModel().value == 4_250);

    // While dragging, controller does not overwrite ScrollbarModel.
    import yguilib.controls.scrollbars : DragState, ScrollPos;

    ctrl.handleEvent(events.timelineDrag.make(null, DragState(true)));
    ctrl.handleEvent(events.timelineSeek.make(null, ScrollPos(6_000)));
    assert(sbTracker.getModel().value == 4_250);
    ctrl.handleEvent(events.timelineDrag.make(null, DragState(false)));
    assert(sbTracker.getModel().value == 6_000);

    ctrl.onPop();
  }

  // 2. Long-GOP video rewind updates ScrollbarModel between keyframes even
  //    when no new keyframe seek or videoPresented event occurs.
  {
    auto ui = makeHeadlessUiSystem();
    auto sbCtrl = registerStandardControls(ui).scrollbars;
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
    const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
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
    assert(shuttle.getState().speed == -2.0);
    assert(ctrl.fShuttleTimerId != invalidTimerId);
    sbCtrl.update();

    // First tick dispatches keyframe seek to 10s and moves thumb to 17.0s.
    assert(ctrl.onTimer(ctrl.fShuttleTimerId, 0.5f).view);
    const size_t seeksAfterFirst = host.seeks.length;
    assert(sbTracker.getModel().value == 17_000);

    // Subsequent ticks stay within the same 10s..20s GOP (no new seek),
    // yet ScrollbarModel still advances smoothly on every tick.
    assert(ctrl.onTimer(ctrl.fShuttleTimerId, 0.5f).view);
    assert(host.seeks.length == seeksAfterFirst);
    assert(sbTracker.getModel().value == 16_000);

    assert(ctrl.onTimer(ctrl.fShuttleTimerId, 0.5f).view);
    assert(host.seeks.length == seeksAfterFirst);
    assert(sbTracker.getModel().value == 15_000);

    ctrl.onPop();
  }

  // Options modal popup: Ctrl+, opens, Esc/backdrop/Close closes, keepAudio
  // toggles OptionsModel + CommandStateModel + -an in smart-cut plan;
  // audio-only media disables keepAudio; toggle commands sync checked state.
  {
    import std.algorithm.searching : canFind;
    import yguilib.controls.register : registerStandardControls;
    import yguilib.uisystem : makeHeadlessUiSystem;
    import yvidtrim.media.probe : StreamInfo, StreamKind;
    import yvidtrim.media.shuttle : ShuttleParams;

    auto ui = makeHeadlessUiSystem();
    registerStandardControls(ui);
    auto host = new FakeTransportHost();

    MediaInfo info;
    info.path = "/tmp/opts_test.mp4";
    info.durationUs = 10_000_000;
    info.frameDurationUs = 40_000;
    info.lastPositionUs = 9_960_000;
    StreamInfo vs;
    vs.kind = StreamKind.video;
    vs.codecName = "h264";
    info.streams ~= vs;
    info.primaryVideoIndex = 0;
    StreamInfo as;
    as.kind = StreamKind.audio;
    as.codecName = "aac";
    info.streams ~= as;
    info.primaryAudioIndex = 1;
    const kf = KeyframeIndex([0, 2_000_000, 4_000_000, 6_000_000]);

    ShuttleParams sp;
    sp.withHost(host).withKeyframes(kf).withDurationUs(info.durationUs)
      .withFrameDurationUs(info.frameDurationUs)
      .withLastPositionUs(info.lastPositionUs).withHasVideo(true);
    auto shuttle = new ShuttleController(sp);

    const cmds = registerYvidtrimCommands(ui);
    const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
    auto modelTracker = ModelTracker!MainModel(new MainModel());
    auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
    auto optTracker = ModelTracker!OptionsModel(new OptionsModel());
    MainViewParams vp;
    vp.withUi(ui).withModelTracker(modelTracker)
      .withScrollbarTracker(sbTracker).withEvents(events);
    auto view = new MainView(vp);

    MainControllerParams cp;
    cp.withUi(ui).withModelTracker(modelTracker)
      .withScrollbarTracker(sbTracker).withOptionsTracker(optTracker)
      .withEvents(events).withView(view).withShuttle(shuttle)
      .withMediaInfo(info).withKeyframes(kf);
    auto ctrl = new MainController(cp);

    auto cmdState = ui.getCommands().getStateModel();
    assert(optTracker.getModel().keepAudio);
    assert(cmdState.getEnabled(cmds.keepAudio.id));
    assert(cmdState.getChecked(cmds.keepAudio.id));

    // Ctrl+, opens Options modal.
    const ctrlComma = AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, Keycode.comma, Scancode.comma, Keymod.ctrl, false)
    );
    dispatchKeyForTest(ctrl, ui, ctrlComma);
    assert(modelTracker.getModel().activeOverlay == OverlayKind.options);
    view.syncForTest();
    assert(ui.hasBlockingInputContext());

    // Toggling keepAudio updates OptionsModel, CommandStateModel, and plan.
    ctrl.handleEvent(fireForTest(cmds.keepAudio));
    assert(!optTracker.getModel().keepAudio);
    assert(!cmdState.getChecked(cmds.keepAudio.id));
    const planNoAudio = ctrl.buildCurrentExportPlan();
    assert(canFind(planNoAudio.steps[0].argv, "-an"));

    // Dialog cancel closes Options modal.
    ctrl.handleEvent(
      ViewAppEventBuilder(ui.getEvents().set!DialogLayerEvents().cancel).build()
    );
    assert(modelTracker.getModel().activeOverlay == OverlayKind.none);
    view.syncForTest();
    assert(!ui.hasBlockingInputContext());

    // Toggle loop / mute sync CommandStateModel checked state.
    ctrl.handleEvent(fireForTest(cmds.toggleLoop));
    assert(cmdState.getChecked(cmds.toggleLoop.id));
    ctrl.handleEvent(fireForTest(cmds.mute));
    assert(cmdState.getChecked(cmds.mute.id));

    ctrl.onPop();

    // Audio-only media disables keepAudio command.
    auto uiAudio = makeHeadlessUiSystem();
    registerStandardControls(uiAudio);
    MediaInfo audioInfo;
    audioInfo.path = "/tmp/song.m4a";
    audioInfo.durationUs = 10_000_000;
    audioInfo.frameDurationUs = 40_000;
    audioInfo.lastPositionUs = 9_960_000;
    audioInfo.streams ~= as;
    audioInfo.primaryAudioIndex = 0;
    ShuttleParams spA;
    spA.withHost(host).withKeyframes(KeyframeIndex.init)
      .withDurationUs(audioInfo.durationUs)
      .withFrameDurationUs(audioInfo.frameDurationUs)
      .withLastPositionUs(audioInfo.lastPositionUs).withHasVideo(false);
    auto shuttleA = new ShuttleController(spA);
    const cmdsA = registerYvidtrimCommands(uiAudio);
    const evA = uiAudio.getEvents().registerSet!MainEvents("yvidtrim.main");
    auto mtA = ModelTracker!MainModel(new MainModel());
    auto sbA = ModelTracker!ScrollbarModel(new ScrollbarModel());
    MainViewParams vpA;
    vpA.withUi(uiAudio).withModelTracker(mtA)
      .withScrollbarTracker(sbA).withEvents(evA);
    auto viewA = new MainView(vpA);
    MainControllerParams cpA;
    cpA.withUi(uiAudio).withModelTracker(mtA).withScrollbarTracker(sbA)
      .withEvents(evA).withView(viewA).withShuttle(shuttleA)
      .withMediaInfo(audioInfo);
    auto ctrlA = new MainController(cpA);
    assert(!uiAudio.getCommands().getStateModel().getEnabled(
      cmdsA.keepAudio.id
    ));
    ctrlA.onPop();
  }
}

// Re-encode option: the checkbox command enables the container combobox, a
// container choice reaches `OptionsModel`, and the export plan follows both.
unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.view : MainViewParams;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yguilib.widgets.widget : Widget;
  import std.algorithm.searching : canFind;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);

  MediaInfo info;
  info.path = "/tmp/reencode_test.mkv";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  StreamInfo vs;
  vs.kind = StreamKind.video;
  vs.codecName = "h264";
  info.streams ~= vs;
  info.primaryVideoIndex = 0;
  StreamInfo sound;
  sound.index = 1;
  sound.kind = StreamKind.audio;
  sound.codecName = "aac";
  info.streams ~= sound;
  info.primaryAudioIndex = 1;

  ShuttleParams sp;
  sp.withHost(new FakeTransportHost()).withKeyframes(KeyframeIndex([0]))
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(9_960_000).withHasVideo(true);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  auto optTracker = ModelTracker!OptionsModel(new OptionsModel());
  MainViewParams vp;
  vp.withUi(ui).withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker).withEvents(events);
  auto view = new MainView(vp);
  MainControllerParams cp;
  cp.withUi(ui).withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker).withOptionsTracker(optTracker)
    .withEvents(events).withView(view)
    .withShuttle(new ShuttleController(sp)).withMediaInfo(info)
    .withKeyframes(KeyframeIndex([0]));
  auto ctrl = new MainController(cp);
  Widget combo = view.getContainerComboBox();
  assert(!combo.inputEnabled);
  const state = ui.getCommands().getStateModel();
  assert(!state.getEnabled(cmds.copyAudio.id));
  assert(!state.getChecked(cmds.copyAudio.id));
  const before = ctrl.buildCurrentExportPlan();
  assert(before.mode != SmartCutPlan.Mode.ffmpegDefaults);

  ctrl.handleEvent(fireForTest(cmds.reencode));
  assert(optTracker.getModel().reencode && combo.inputEnabled);
  assert(ui.getCommands().getStateModel().getChecked(cmds.reencode.id));
  auto plan = ctrl.buildCurrentExportPlan();
  assert(plan.mode == SmartCutPlan.Mode.ffmpegDefaults);
  assert(plan.steps.length == 1 && plan.outputPath[$ - 4 .. $] == ".mp4");
  assert(state.getEnabled(cmds.copyAudio.id));
  assert(!plan.steps[0].argv.canFind("copy"));
  ctrl.handleEvent(fireForTest(cmds.copyAudio));
  assert(state.getChecked(cmds.copyAudio.id));
  assert(ctrl.buildCurrentExportPlan().steps[0].argv.canFind("copy"));
  // Dropping audio disables the option but remembers it.
  ctrl.handleEvent(fireForTest(cmds.keepAudio));
  assert(!state.getEnabled(cmds.copyAudio.id));
  assert(!ctrl.buildCurrentExportPlan().steps[0].argv.canFind("copy"));
  ctrl.handleEvent(fireForTest(cmds.keepAudio));
  assert(state.getChecked(cmds.copyAudio.id));

  const comboEvents = ui.getEvents().set!ComboBoxEvents();
  ctrl.handleEvent(ViewAppEventBuilder(comboEvents.changed.id)
    .widget(combo).viewWidget(combo)
    .payload(ComboBoxSelection(1)).build());
  assert(optTracker.getModel().reencodeContainer == ReencodeContainer.webm);
  plan = ctrl.buildCurrentExportPlan();
  assert(plan.outputPath[$ - 5 .. $] == ".webm");

  // Flips and rotation force a re-encode; the angle has its own event.
  ctrl.handleEvent(fireForTest(cmds.reencode));
  assert(!optTracker.getModel().requiresReencode());
  ctrl.handleEvent(fireForTest(cmds.flipHorizontal));
  assert(optTracker.getModel().reencode);
  assert(state.getChecked(cmds.flipHorizontal.id));
  ctrl.handleEvent(fireForTest(cmds.flipVertical));
  ctrl.handleEvent(fireForTest(cmds.rotate));
  assert(state.getChecked(cmds.rotate.id));
  ctrl.handleEvent(events.rotateAngleChanged.make(
    null, ComboBoxSelection(2)
  ));
  assert(optTracker.getModel().rotateAngle == RotateAngle.ccw90);
  assert(optTracker.getModel().reencodeContainer == ReencodeContainer.webm);
  assert(ctrl.buildCurrentExportPlan().steps[0].argv
    .canFind("transpose=2,hflip,vflip"));

  ctrl.handleEvent(fireForTest(cmds.reencode));
  assert(!optTracker.getModel().requiresReencode());
  assert(!state.getChecked(cmds.rotate.id));
  assert(!combo.inputEnabled);
  const after = ctrl.buildCurrentExportPlan();
  assert(after.mode == before.mode && after.outputPath == before.outputPath);

  // Codec selection: container switches preserve valid codecs and reset
  // invalid ones; copyAudio disables audio codec selection.
  import yvidtrim.reencode : AudioCodec, VideoCodec;

  ctrl.handleEvent(fireForTest(cmds.reencode));
  ctrl.handleEvent(ViewAppEventBuilder(comboEvents.changed.id)
    .widget(combo).viewWidget(combo)
    .payload(ComboBoxSelection(cast(size_t) ReencodeContainer.mkv)).build());
  assert(optTracker.getModel().reencodeContainer == ReencodeContainer.mkv);
  assert(optTracker.getModel().videoCodec == VideoCodec.vp9);
  assert(optTracker.getModel().videoCrf == 31);
  assert(optTracker.getModel().audioCodec == AudioCodec.opus);
  assert(optTracker.getModel().audioBitrateKbps == 96);
  ctrl.handleEvent(fireForTest(cmds.videoCodec));
  ctrl.handleEvent(fireForTest(cmds.audioCodec));
  assert(state.getChecked(cmds.videoCodec.id));
  assert(!state.getEnabled(cmds.audioCodec.id)); // copyAudio is still checked
  auto mkvArgv = ctrl.buildCurrentExportPlan().steps[0].argv;
  assert(mkvArgv.canFind(["-c:v", "libvpx-vp9", "-crf", "31", "-b:v", "0"]));
  assert(mkvArgv.canFind(["-c:a", "copy"]));
  ctrl.handleEvent(fireForTest(cmds.copyAudio));
  assert(state.getEnabled(cmds.audioCodec.id));
  mkvArgv = ctrl.buildCurrentExportPlan().steps[0].argv;
  assert(mkvArgv.canFind(["-c:a", "libopus", "-b:a", "96k"]));
  // Switch to .mov: ProRes LT (default) + PCM.
  ctrl.handleEvent(ViewAppEventBuilder(comboEvents.changed.id)
    .widget(combo).viewWidget(combo)
    .payload(ComboBoxSelection(cast(size_t) ReencodeContainer.mov)).build());
  assert(optTracker.getModel().proresProfile == ProresProfile.lt);
  auto movArgv = ctrl.buildCurrentExportPlan().steps[0].argv;
  assert(movArgv.canFind(["-c:v", "prores_ks", "-profile:v", "1"]));
  assert(movArgv.canFind(["-c:a", "pcm_s16le"]));
  ctrl.handleEvent(events.proresProfileChanged.make(
    null, ComboBoxSelection(cast(size_t) ProresProfile.standard)
  ));
  assert(ctrl.buildCurrentExportPlan().steps[0].argv
    .canFind(["-profile:v", "2"]));
  // Switching to .mp4 resets both to x264 / aac defaults.
  ctrl.handleEvent(ViewAppEventBuilder(comboEvents.changed.id)
    .widget(combo).viewWidget(combo)
    .payload(ComboBoxSelection(cast(size_t) ReencodeContainer.mp4)).build());
  assert(optTracker.getModel().videoCodec == VideoCodec.x264);
  assert(optTracker.getModel().audioCodec == AudioCodec.aac);
  ctrl.onPop();
}

// Crop tool: init, toggles, field validation/auto-reset, interactive drag,
// Enter/Esc, and export plan integration.
unittest {
  import std.algorithm : canFind;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.text_edit_comp : TextEditPayload;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  // Audio-only disables crop and cropPadEven commands.
  {
    auto uiA = makeHeadlessUiSystem();
    auto checkboxesA = registerStandardControls(uiA).checkbox;
    MediaInfo audioOnly;
    audioOnly.path = "/tmp/audio.m4a";
    audioOnly.durationUs = 5_000_000;
    audioOnly.frameDurationUs = 40_000;
    StreamInfo as;
    as.kind = StreamKind.audio;
    audioOnly.streams ~= as;
    audioOnly.primaryAudioIndex = 0;

    ShuttleParams spA;
    spA.withHost(new FakeTransportHost()).withKeyframes(KeyframeIndex.init)
      .withDurationUs(audioOnly.durationUs)
      .withFrameDurationUs(audioOnly.frameDurationUs)
      .withLastPositionUs(4_960_000).withHasVideo(false);
    const cmdsA = registerYvidtrimCommands(uiA);
    const evA = uiA.getEvents().registerSet!MainEvents("yvidtrim.main");
    auto mtA = ModelTracker!MainModel(new MainModel());
    auto sbA = ModelTracker!ScrollbarModel(new ScrollbarModel());
    auto optA = ModelTracker!OptionsModel(new OptionsModel());
    MainViewParams vpA;
    vpA.withUi(uiA).withModelTracker(mtA).withScrollbarTracker(sbA)
      .withEvents(evA);
    auto viewA = new MainView(vpA);
    MainControllerParams cpA;
    cpA.withUi(uiA).withModelTracker(mtA).withScrollbarTracker(sbA)
      .withOptionsTracker(optA).withEvents(evA).withView(viewA)
      .withShuttle(new ShuttleController(spA)).withMediaInfo(audioOnly);
    auto ctrlA = new MainController(cpA);
    const stA = uiA.getCommands().getStateModel();
    assert(!stA.getEnabled(cmdsA.crop.id));
    assert(!stA.getEnabled(cmdsA.cropPadEven.id));
    import yguilib.controls.checkbox_view : CheckboxWidgetView,
      checkboxWidgetViewName;
    import yguilib.widgets.widget_view : findWidgetView;
    findWidgetView!CheckboxWidgetView(uiA, checkboxWidgetViewName).update();
    foreach (name; ["optionsCropCheckbox", "optionsCropPadCheckbox",
        "optionsScaleCheckbox", "optionsScaleAspectCheckbox",
        "optionsFlipHorizontalCheckbox", "optionsRotateCheckbox"]) {
      assert(!viewA.getRootWidget().findByName(name).inputEnabled);
    }
    assert(!stA.getEnabled(cmdsA.preview.id));
    ctrlA.handleEvent(fireForTest(cmdsA.preview));
    assert(!mtA.getModel().previewActive);
    ctrlA.onPop();
  }

  auto ui = makeHeadlessUiSystem();
  auto checkboxes = registerStandardControls(ui).checkbox;
  MediaInfo info;
  info.path = "/tmp/crop_test.mkv";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  StreamInfo vs;
  vs.kind = StreamKind.video;
  vs.codecName = "h264";
  vs.width = 400;
  vs.height = 200;
  info.streams ~= vs;
  info.primaryVideoIndex = 0;

  ShuttleParams sp;
  sp.withHost(new FakeTransportHost()).withKeyframes(KeyframeIndex([0]))
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(9_960_000).withHasVideo(true);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto mt = ModelTracker!MainModel(new MainModel());
  auto sb = ModelTracker!ScrollbarModel(new ScrollbarModel());
  auto opt = ModelTracker!OptionsModel(new OptionsModel());
  MainViewParams vp;
  vp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withEvents(events);
  auto view = new MainView(vp);
  MainControllerParams cp;
  cp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withOptionsTracker(opt).withEvents(events).withView(view)
    .withShuttle(new ShuttleController(sp)).withMediaInfo(info)
    .withKeyframes(KeyframeIndex([0]));
  auto ctrl = new MainController(cp);

  // Initialized from primaryVideo().
  assert(opt.getModel().sourceWidth == 400);
  assert(opt.getModel().sourceHeight == 200);
  assert(opt.getModel().cropRect == CropRect(0, 0, 400, 200));
  const cmdState = ui.getCommands().getStateModel();
  assert(cmdState.getEnabled(cmds.crop.id));
  assert(cmdState.getEnabled(cmds.cropPadEven.id));

  // The checkboxes show the command state after an update.
  bool isShownChecked(string name) {
    import yguilib.controls.checkbox_view : CheckboxWidgetView,
      checkboxWidgetViewName;
    import yguilib.widgets.widget_view : findWidgetView;
    findWidgetView!CheckboxWidgetView(ui, checkboxWidgetViewName).update();
    return view.getRootWidget().findByName(name ~ "Box")
      .components.icon.getIcon().stroke.length > 0;
  }
  assert(!isShownChecked("optionsCropCheckbox"));
  assert(view.getRootWidget().findByName("optionsCropCheckbox").inputEnabled);

  // Checking Crop enables Re-encode; unchecking Re-encode clears Crop.
  ctrl.handleEvent(fireForTest(cmds.crop));
  assert(opt.getModel().cropEnabled);
  assert(opt.getModel().reencode);
  assert(isShownChecked("optionsCropCheckbox"));
  assert(isShownChecked("optionsReencodeCheckbox"));
  ctrl.handleEvent(fireForTest(cmds.reencode));
  assert(!opt.getModel().reencode);
  assert(!opt.getModel().cropEnabled);
  assert(!isShownChecked("optionsCropCheckbox"));

  // Field editing: ignored while Crop is off; then invalid ignored and valid
  // clamped, keeping Crop on at full frame.
  ctrl.handleEvent(events.cropXEdited.make(
    null, TextEditPayload("50", true)
  ));
  assert(opt.getModel().cropRect == CropRect(0, 0, 400, 200));
  ctrl.handleEvent(fireForTest(cmds.crop));
  ctrl.handleEvent(events.cropXEdited.make(
    null, TextEditPayload("bad", true)
  ));
  assert(opt.getModel().cropRect == CropRect(0, 0, 400, 200));
  ctrl.handleEvent(events.cropXEdited.make(
    null, TextEditPayload("50", true)
  ));
  assert(opt.getModel().cropRect == CropRect(50, 0, 350, 200));
  assert(opt.getModel().cropEnabled);
  ctrl.handleEvent(events.cropXEdited.make(
    null, TextEditPayload("-10", true)
  ));
  ctrl.handleEvent(events.cropWEdited.make(
    null, TextEditPayload("9999", true)
  ));
  assert(opt.getModel().cropRect == CropRect(0, 0, 400, 200));
  assert(opt.getModel().cropEnabled);
  ctrl.handleEvent(fireForTest(cmds.crop));

  // Interactive selection: Esc restores snapshot and reopens Options.
  ctrl.openOverlay(OverlayKind.options);
  view.getCropOverlay().rect = RectF(0, 0, 400, 200);
  view.syncForTest();
  ctrl.handleEvent(fireForTest(cmds.cropSelect));
  view.syncForTest();
  assert(mt.getModel().cropSelectionActive);
  assert(mt.getModel().activeOverlay == OverlayKind.none);
  ctrl.handleEvent(events.cropMouseDown.make(
    null, MouseEvent.AppEventViewValue.packLocal(0.0f, 0.0f, 1, true)
  ));
  ctrl.handleEvent(events.cropMouseMove.make(
    null, MouseEvent.AppEventViewValue.packLocal(40.0f, 20.0f, 1, true)
  ));
  ctrl.handleEvent(events.cropMouseUp.make(
    null, MouseEvent.AppEventViewValue.packLocal(40.0f, 20.0f, 1, true)
  ));
  assert(opt.getModel().cropRect == CropRect(40, 20, 360, 180));
  dispatchKeyForTest(ctrl, ui, AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, 0, false)
  ));
  assert(!mt.getModel().cropSelectionActive);
  assert(mt.getModel().activeOverlay == OverlayKind.options);
  assert(opt.getModel().cropRect == CropRect(0, 0, 400, 200));
  assert(!opt.getModel().cropEnabled);

  // Interactive selection: Enter confirms crop, enables reencode, reopens Opts.
  ctrl.handleEvent(fireForTest(cmds.cropSelect));
  view.syncForTest();
  ctrl.handleEvent(events.cropMouseDown.make(
    null, MouseEvent.AppEventViewValue.packLocal(400.0f, 200.0f, 1, true)
  ));
  ctrl.handleEvent(events.cropMouseMove.make(
    null, MouseEvent.AppEventViewValue.packLocal(301.0f, 151.0f, 1, true)
  ));
  ctrl.handleEvent(events.cropMouseUp.make(
    null, MouseEvent.AppEventViewValue.packLocal(301.0f, 151.0f, 1, true)
  ));
  dispatchKeyForTest(ctrl, ui, AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.return_, Scancode.return_, 0, false)
  ));
  assert(!mt.getModel().cropSelectionActive);
  assert(mt.getModel().activeOverlay == OverlayKind.options);
  assert(opt.getModel().cropRect == CropRect(0, 0, 301, 151));
  assert(opt.getModel().cropEnabled);
  assert(opt.getModel().reencode);

  // Crop bar buttons: Cancel restores snapshot; Apply confirms; stray events
  // outside crop selection are no-ops.
  ctrl.handleEvent(fireForTest(cmds.cropSelect));
  view.syncForTest();
  assert(mt.getModel().cropSelectionActive);
  ctrl.handleEvent(events.cropMouseDown.make(
    null, MouseEvent.AppEventViewValue.packLocal(0.0f, 0.0f, 1, true)
  ));
  ctrl.handleEvent(events.cropMouseUp.make(
    null, MouseEvent.AppEventViewValue.packLocal(20.0f, 10.0f, 1, true)
  ));
  assert(opt.getModel().cropRect == CropRect(20, 10, 281, 141));
  ctrl.handleEvent(ViewAppEventBuilder(events.cropCancel).build());
  assert(!mt.getModel().cropSelectionActive);
  assert(mt.getModel().activeOverlay == OverlayKind.options);
  assert(mt.getModel().optionsTab == OptionsTab.crop);
  assert(opt.getModel().cropRect == CropRect(0, 0, 301, 151));
  assert(opt.getModel().cropEnabled);

  ctrl.handleEvent(fireForTest(cmds.cropSelect));
  view.syncForTest();
  ctrl.handleEvent(events.cropMouseDown.make(
    null, MouseEvent.AppEventViewValue.packLocal(0.0f, 0.0f, 1, true)
  ));
  ctrl.handleEvent(events.cropMouseUp.make(
    null, MouseEvent.AppEventViewValue.packLocal(10.0f, 5.0f, 1, true)
  ));
  ctrl.handleEvent(ViewAppEventBuilder(events.cropApply).build());
  assert(!mt.getModel().cropSelectionActive);
  assert(mt.getModel().activeOverlay == OverlayKind.options);
  assert(mt.getModel().optionsTab == OptionsTab.crop);
  assert(opt.getModel().cropRect == CropRect(10, 5, 291, 146));
  assert(opt.getModel().cropEnabled);
  assert(opt.getModel().reencode);

  ctrl.closeOverlay();
  ctrl.handleEvent(ViewAppEventBuilder(events.cropApply).build());
  ctrl.handleEvent(ViewAppEventBuilder(events.cropCancel).build());
  assert(!mt.getModel().cropSelectionActive);
  assert(mt.getModel().activeOverlay == OverlayKind.none);
  assert(opt.getModel().cropRect == CropRect(10, 5, 291, 146));

  // Restore cropRect(0, 0, 301, 151) for the export-plan check below.
  ctrl.handleEvent(events.cropXEdited.make(null, TextEditPayload("0", true)));
  ctrl.handleEvent(events.cropYEdited.make(null, TextEditPayload("0", true)));
  ctrl.handleEvent(events.cropWEdited.make(null, TextEditPayload("301", true)));
  ctrl.handleEvent(events.cropHEdited.make(null, TextEditPayload("151", true)));

  // cropPadEven and export plan integration.
  ctrl.handleEvent(fireForTest(cmds.cropPadEven));
  assert(opt.getModel().cropPadEven);
  const plan = ctrl.buildCurrentExportPlan();
  assert(plan.mode == SmartCutPlan.Mode.ffmpegDefaults);
  assert(plan.steps.length == 1);
  assert(plan.steps[0].argv.canFind(
    "crop=301:151:0:0,pad=ceil(iw/2)*2:ceil(ih/2)*2"
  ));

  // Scale: enabling re-encodes; a typed width keeps the crop's aspect.
  assert(cmdState.getEnabled(cmds.scale.id));
  ctrl.handleEvent(fireForTest(cmds.reencode));
  ctrl.handleEvent(events.scaleWEdited.make(
    null, TextEditPayload("200", true)
  ));
  assert(opt.getModel().scaleW == 0 && !opt.getModel().scaleEnabled);
  ctrl.handleEvent(fireForTest(cmds.scale));
  assert(opt.getModel().scaleEnabled && opt.getModel().reencode);
  ctrl.handleEvent(events.scaleWEdited.make(
    null, TextEditPayload("-5", true)
  ));
  assert(opt.getModel().scaleW == 0);
  ctrl.handleEvent(events.scaleWEdited.make(
    null, TextEditPayload("200", true)
  ));
  assert(opt.getModel().outputScaleSize() == ScaleSize(200, 100));
  assert(ctrl.buildCurrentExportPlan().steps[0].argv.canFind(
    "scale=200:100,setsar=1"
  ));
  ctrl.handleEvent(fireForTest(cmds.scaleKeepAspect));
  assert(!opt.getModel().scaleKeepAspect);
  assert(!cmdState.getChecked(cmds.scaleKeepAspect.id));
  ctrl.handleEvent(events.scaleHEdited.make(
    null, TextEditPayload("77", true)
  ));
  assert(opt.getModel().outputScaleSize() == ScaleSize(200, 77));
  ctrl.handleEvent(fireForTest(cmds.scalePadEven));
  assert(opt.getModel().scalePadEven);
  ctrl.handleEvent(fireForTest(cmds.reencode));
  assert(!opt.getModel().scaleEnabled);
  assert(ctrl.buildCurrentExportPlan().mode
    != SmartCutPlan.Mode.ffmpegDefaults);

  // `C` on the main screen starts selection; Esc and Enter both open Options
  // on the Crop tab, and a second `C` keeps the cancel snapshot.
  const cKey = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.c, Scancode.c, 0, false)
  );
  foreach (confirmKey; [Keycode.escape, Keycode.return_]) {
    ctrl.closeOverlay();
    ctrl.handleEvent(events.optionsTabSwitch.make(null, TabIndex(0)));
    view.syncForTest();
    dispatchKeyForTest(ctrl, ui, cKey);
    view.syncForTest();
    assert(mt.getModel().cropSelectionActive);
    assert(mt.getModel().activeOverlay == OverlayKind.none);
    ctrl.handleEvent(events.cropMouseDown.make(
      null, MouseEvent.AppEventViewValue.packLocal(0.0f, 0.0f, 1, true)
    ));
    ctrl.handleEvent(events.cropMouseUp.make(
      null, MouseEvent.AppEventViewValue.packLocal(40.0f, 20.0f, 1, true)
    ));
    assert(opt.getModel().cropRect == CropRect(40, 20, 261, 131));
    dispatchKeyForTest(ctrl, ui, cKey);
    dispatchKeyForTest(ctrl, ui, AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, confirmKey, Scancode.unknown, 0, false)
    ));
    view.syncForTest();
    assert(!mt.getModel().cropSelectionActive);
    assert(mt.getModel().activeOverlay == OverlayKind.options);
    assert(mt.getModel().optionsTab == OptionsTab.crop);
    assert(opt.getModel().cropRect == (confirmKey == Keycode.escape
      ? CropRect(0, 0, 301, 151)
      : CropRect(40, 20, 261, 131)));
  }
  ctrl.handleEvent(events.optionsTabSwitch.make(null, TabIndex(0)));

  // optionsTabSwitch switches MainModel.optionsTab between Basic and Crop
  // and consumes the event.
  assert(mt.getModel().optionsTab == OptionsTab.basic);
  const res1 = ctrl.handleEvent(
    events.optionsTabSwitch.make(null, TabIndex(1))
  );
  assert(res1.consume);
  assert(mt.getModel().optionsTab == OptionsTab.crop);
  const res0 = ctrl.handleEvent(
    events.optionsTabSwitch.make(null, TabIndex(0))
  );
  assert(res0.consume);
  assert(mt.getModel().optionsTab == OptionsTab.basic);

  // Ctrl+Tab / Ctrl+Shift+Tab switch export options tabs when open, and are
  // ignored once the dialog is closed.
  import yguilib.events.keyboard : Keymod;
  import yguilib.uisystem : keyEventsSystem, runQueuedEvents;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;
  import yguilib.widgets.widget : Widget;

  view.syncForTest();
  runQueuedEvents(ui);
  ui.pushController(ctrl);
  WidgetSystemContext tabCtx;
  tabCtx.root = view.getRootWidget();
  tabCtx.host = ui;
  void collect(Widget w) {
    tabCtx.visibleWidgets ~= VisibleWidget(w, w.rect);
    foreach (child; w.getChildren()) {
      collect(child);
    }
  }
  collect(tabCtx.root);
  auto keySys = keyEventsSystem(ui);
  const ctrlTab = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.tab, Scancode.tab, Keymod.lctrl, false)
  );
  const ctrlShiftTab = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(
      1, Keycode.tab, Scancode.tab, Keymod.lctrl | Keymod.lshift, false
    )
  );
  assert(keySys.handleEvent(ctrlTab, tabCtx).consumed);
  runQueuedEvents(ui);
  assert(mt.getModel().optionsTab == OptionsTab.crop);
  view.syncForTest();
  assert(keySys.handleEvent(ctrlShiftTab, tabCtx).consumed);
  runQueuedEvents(ui);
  assert(mt.getModel().optionsTab == OptionsTab.basic);
  view.syncForTest();

  // Closed options dialog does not intercept Ctrl+Tab.
  ctrl.closeOverlay();
  view.syncForTest();
  assert(!keySys.handleEvent(ctrlTab, tabCtx).consumed);
  assert(mt.getModel().optionsTab == OptionsTab.basic);
  ctrl.onPop();
}

// Zoom commands, wheel, pinch, pan and crop drags on a zoomed video.
unittest {
  import std.math : isClose;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.scrollbars : ScrollPos;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.scroll_comp : ScrollableArea;
  import yguilib.widgets.text_edit_comp : TextEditPayload;
  import yguilib.widgets.video_comp : VideoFit;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  MediaInfo info;
  info.path = "/tmp/zoom_test.mkv";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  StreamInfo vs;
  vs.kind = StreamKind.video;
  vs.codecName = "h264";
  vs.width = 1600;
  vs.height = 900;
  info.streams ~= vs;
  info.primaryVideoIndex = 0;

  ShuttleParams sp;
  sp.withHost(new FakeTransportHost()).withKeyframes(KeyframeIndex([0]))
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(9_960_000).withHasVideo(true);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto mt = ModelTracker!MainModel(new MainModel());
  auto sb = ModelTracker!ScrollbarModel(new ScrollbarModel());
  auto opt = ModelTracker!OptionsModel(new OptionsModel());
  MainViewParams vp;
  vp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withEvents(events);
  auto view = new MainView(vp);
  MainControllerParams cp;
  cp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withOptionsTracker(opt).withEvents(events).withView(view)
    .withShuttle(new ShuttleController(sp)).withMediaInfo(info)
    .withKeyframes(KeyframeIndex([0]));
  auto ctrl = new MainController(cp);
  view.syncExportOptions(opt.getModel());

  ScrollableArea.AppEventViewValue size;
  size.viewportSize = PointF(800, 450);
  ctrl.handleEvent(events.viewportResized.make(null, size));
  view.syncForTest();
  assert(mt.getModel().viewportSize == PointF(800, 450));
  assert(mt.getModel().zoom.fit);
  assert(view.getCropOverlayState().placement.fit == VideoFit.contain);

  void key(Keycode code, Scancode scan) {
    dispatchKeyForTest(ctrl, ui, AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, code, scan, 0, false)
    ));
    view.syncForTest();
  }

  MouseEvent.AppEventViewValue pointer(float x, float y, ubyte button) {
    MouseEvent.PackParams p;
    p.withLocalPos(x, y).withWindowPos(x, y).withButtons(button)
      .withInside(true);
    return MouseEvent.AppEventViewValue.pack(p);
  }

  float scale() {
    return mt.getModel().zoom.scale;
  }

  auto status = view.getStatusWidgets();
  assert(status[0].components.textLabel.caption == "50%");
  assert(status[1].components.textLabel.caption == "Smartcut");
  assert(status[2].components.tooltip.text == "The source has no audio track");
  ctrl.handleEvent(fireForTest(cmds.reencode));
  view.syncExportOptions(opt.getModel());
  assert(status[1].components.textLabel.caption == "Reencode");
  ctrl.handleEvent(fireForTest(cmds.reencode));
  view.syncExportOptions(opt.getModel());
  assert(status[1].components.textLabel.caption == "Smartcut");

  // Fit is 0.5: '=' goes to the next ladder step, '1' to 100%, '2' to fit.
  key(Keycode.equals, Scancode.equals);
  assert(isClose(scale(), 0.5f * 2.0f ^^ 0.25f));
  key(Keycode.minus, Scancode.minus);
  assert(isClose(scale(), 0.5f));
  key(cast(Keycode) '1', Scancode.unknown);
  assert(!mt.getModel().zoom.fit && scale() == 1.0f);
  assert(view.getCropOverlayState().placement.fit == VideoFit.zoom);
  key(cast(Keycode) '2', Scancode.unknown);
  assert(mt.getModel().zoom.fit);

  // Wheel: one step per notch; fractions add up.
  auto notch = pointer(400, 225, 0);
  notch.relY = 0.5f;
  ctrl.handleEvent(events.videoWheel.make(null, notch));
  assert(mt.getModel().zoom.fit);
  ctrl.handleEvent(events.videoWheel.make(null, notch));
  assert(isClose(scale(), 0.5f * 2.0f ^^ 0.25f));

  // A starting pinch keeps fit; a pinch zooms continuously.
  key(cast(Keycode) '2', Scancode.unknown);
  auto pinch = pointer(400, 225, 0);
  ctrl.handleEvent(events.videoPinch.make(null, pinch));
  assert(mt.getModel().zoom.fit);
  pinch.pinchScale = 1.5f;
  ctrl.handleEvent(events.videoPinch.make(null, pinch));
  assert(isClose(scale(), 0.75f));

  // Drag pans; the scrollbar position follows and can be set.
  key(cast(Keycode) '1', Scancode.unknown);
  ctrl.handleEvent(events.videoMouseDown.make(null, pointer(100, 100, 1)));
  ctrl.handleEvent(events.videoMouseDrag.make(null, pointer(180, 100, 1)));
  ctrl.handleEvent(events.videoMouseUp.make(null, pointer(180, 100, 1)));
  view.syncForTest();
  assert(isClose(mt.getModel().zoom.center.x, 0.45f));
  ctrl.handleEvent(events.videoMouseDrag.make(null, pointer(300, 300, 1)));
  assert(isClose(mt.getModel().zoom.center.x, 0.45f), "released");

  // A press released in place cycles the UI mode; drags, pinches and
  // other buttons do not.
  const modeBefore = mt.getModel().viewportUiMode;
  ctrl.handleEvent(events.videoMouseDown.make(null, pointer(100, 100, 1)));
  ctrl.handleEvent(events.videoMouseUp.make(null, pointer(100, 100, 1)));
  assert(mt.getModel().viewportUiMode == nextViewportUiMode(modeBefore));
  ctrl.handleEvent(events.videoMouseDown.make(null, pointer(100, 100, 1)));
  ctrl.handleEvent(events.videoMouseDrag.make(null, pointer(120, 100, 1)));
  ctrl.handleEvent(events.videoMouseUp.make(null, pointer(120, 100, 1)));
  assert(mt.getModel().viewportUiMode == nextViewportUiMode(modeBefore));
  ctrl.handleEvent(events.videoMouseDown.make(null, pointer(100, 100, 2)));
  ctrl.handleEvent(events.videoMouseUp.make(null, pointer(100, 100, 2)));
  assert(mt.getModel().viewportUiMode == nextViewportUiMode(modeBefore));
  ctrl.handleEvent(events.videoScrollX.make(null, ScrollPos(0)));
  view.syncForTest();
  assert(isClose(mt.getModel().zoom.center.x, 784.0f / 2 / 1600));
  ctrl.handleEvent(events.videoScrollX.make(null, ScrollPos(408)));
  view.syncForTest();

  // Crop selection at 100%: the video rect is (-408, -233, 1600, 900).
  view.getCropOverlay().rect = RectF(0, 0, 784, 434);
  ctrl.handleEvent(fireForTest(cmds.crop));
  ctrl.handleEvent(fireForTest(cmds.cropSelect));
  view.syncForTest();
  const center = mt.getModel().zoom.center;
  // A drag inside the full-frame crop rect moves nothing but is not a pan;
  // a middle drag pans.
  ctrl.handleEvent(events.cropMouseDown.make(null, pointer(100, 100, 2)));
  ctrl.handleEvent(events.cropMouseMove.make(null, pointer(120, 100, 2)));
  ctrl.handleEvent(events.cropMouseUp.make(null, pointer(120, 100, 2)));
  assert(mt.getModel().zoom.center.x < center.x);
  ctrl.handleEvent(events.cropWEdited.make(
    null, TextEditPayload("800", true)
  ));
  view.syncForTest();
  // Drag the right edge of the crop rect, now at about x = 812 - 408 + 20.
  const float left = -408.0f + 20.0f;
  ctrl.handleEvent(events.cropMouseDown.make(
    null, pointer(left + 800, 200, 1)
  ));
  ctrl.handleEvent(events.cropMouseMove.make(
    null, pointer(left + 700, 200, 1)
  ));
  assert(opt.getModel().cropRect == CropRect(0, 0, 700, 900));
  // A pinch undoes what the first finger dragged.
  ctrl.handleEvent(events.videoPinch.make(null, pointer(400, 225, 0)));
  assert(opt.getModel().cropRect == CropRect(0, 0, 800, 900));
  // Outside the crop rect a left drag pans.
  const beforeX = mt.getModel().zoom.center.x;
  ctrl.handleEvent(events.cropMouseDown.make(null, pointer(700, 200, 1)));
  ctrl.handleEvent(events.cropMouseMove.make(null, pointer(740, 200, 1)));
  ctrl.handleEvent(events.cropMouseUp.make(null, pointer(740, 200, 1)));
  assert(mt.getModel().zoom.center.x < beforeX);
  assert(opt.getModel().cropRect == CropRect(0, 0, 800, 900));
  ctrl.onPop();
}

// Full preview: 100% of the output, zoom restored, crop mode switches it off.
unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.scroll_comp : ScrollableArea;
  import yguilib.widgets.text_edit_comp : TextEditPayload;
  import yguilib.widgets.video_comp : VideoFit;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  MediaInfo info;
  info.path = "/tmp/preview_test.mkv";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  StreamInfo vs;
  vs.kind = StreamKind.video;
  vs.codecName = "h264";
  vs.width = 1600;
  vs.height = 900;
  info.streams ~= vs;
  info.primaryVideoIndex = 0;

  ShuttleParams sp;
  sp.withHost(new FakeTransportHost()).withKeyframes(KeyframeIndex([0]))
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(9_960_000).withHasVideo(true);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto mt = ModelTracker!MainModel(new MainModel());
  auto sb = ModelTracker!ScrollbarModel(new ScrollbarModel());
  auto opt = ModelTracker!OptionsModel(new OptionsModel());
  MainViewParams vp;
  vp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withEvents(events);
  auto view = new MainView(vp);
  MainControllerParams cp;
  cp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withOptionsTracker(opt).withEvents(events).withView(view)
    .withShuttle(new ShuttleController(sp)).withMediaInfo(info)
    .withKeyframes(KeyframeIndex([0]));
  auto ctrl = new MainController(cp);

  ScrollableArea.AppEventViewValue size;
  size.viewportSize = PointF(800, 450);
  ctrl.handleEvent(events.viewportResized.make(null, size));
  view.syncForTest();

  void key(Keycode code) {
    dispatchKeyForTest(ctrl, ui, AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, code, Scancode.unknown, 0, false)
    ));
    view.syncForTest();
  }

  auto state = ui.getCommands().getStateModel();
  auto zoomLabel = view.getStatusWidgets()[0];
  ctrl.handleEvent(fireForTest(cmds.crop));
  ctrl.handleEvent(fireForTest(cmds.cropSelect));
  ctrl.handleEvent(events.cropWEdited.make(
    null, TextEditPayload("800", true)
  ));
  ctrl.handleEvent(fireForTest(cmds.dumpPlan));
  // Confirming reopened Options, whose dialog would hold back the keys.
  void closeDialogs() {
    ctrl.handleEvent(ViewAppEventBuilder(events.overlayClose).build());
    view.syncForTest();
  }

  closeDialogs();
  assert(view.getCropOverlay().visible);
  assert(state.getEnabled(cmds.preview.id));
  assert(!state.getChecked(cmds.preview.id));

  // A zoom to return to.
  key(Keycode.equals);
  const before = mt.getModel().zoom;
  assert(!before.fit && before.scale != 1.0f);

  key(Keycode.p);
  assert(mt.getModel().previewActive);
  assert(state.getChecked(cmds.preview.id));
  assert(mt.getModel().zoom == ZoomState(false, 1.0f));
  assert(!view.getCropOverlay().visible);
  assert(view.getCropOverlayState().placement.fit == VideoFit.zoom);
  assert(zoomLabel.components.textLabel.caption == "100%");

  // The output is the 800x900 crop: fit follows it, and its changes.
  key(cast(Keycode) '2');
  assert(zoomLabel.components.textLabel.caption == "50%");
  ctrl.handleEvent(fireForTest(cmds.rotate));
  view.syncForTest();
  assert(zoomLabel.components.textLabel.caption == "56%");

  key(Keycode.p);
  assert(!mt.getModel().previewActive);
  assert(!state.getChecked(cmds.preview.id));
  assert(mt.getModel().zoom == before);
  assert(view.getCropOverlay().visible);

  // Entering crop mode switches the preview off and disables it.
  key(Keycode.p);
  ctrl.handleEvent(fireForTest(cmds.cropSelect));
  view.syncForTest();
  assert(!mt.getModel().previewActive);
  assert(mt.getModel().zoom == before);
  assert(!state.getEnabled(cmds.preview.id));
  key(Keycode.p);
  assert(!mt.getModel().previewActive);
  ctrl.handleEvent(fireForTest(cmds.escape));
  closeDialogs();
  assert(state.getEnabled(cmds.preview.id));

  // The button works like the key.
  ctrl.handleEvent(fireForTest(cmds.preview));
  assert(mt.getModel().previewActive);
  ctrl.onPop();
}

unittest {
  import std.conv : to;
  import std.file : exists, rmdirRecurse, tempDir;
  import std.path : buildPath;
  import std.process : thisProcessID;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.utils.uiscale : UiScaleControllerBuilder;
  import yguilib.widgets.text_edit_comp : TextEditPayload;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.user_config : loadUiScalePercent, saveUiScalePercent;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  MediaInfo info;
  info.path = "/tmp/sample.mp4";
  info.durationUs = 10_000_000;
  ShuttleParams sp;
  sp.withHost(new FakeTransportHost())
    .withKeyframes(KeyframeIndex.init)
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(40_000)
    .withLastPositionUs(9_960_000)
    .withHasVideo(false);

  registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events);
  auto view = new MainView(vp);

  const string dir = buildPath(
    tempDir(), "yvidtrim_scale_" ~ thisProcessID.to!string
  );
  const string path = buildPath(dir, "config.json");
  scope (exit) {
    if (exists(dir)) {
      rmdirRecurse(dir);
    }
  }
  // Stores a change as the app does.
  void storeScale(int percent) {
    auto m = modelTracker.edit();
    m.uiScalePercent = percent;
    modelTracker.commit(m);
    saveUiScalePercent(path, percent);
  }

  MainControllerParams cp;
  cp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events)
    .withView(view)
    .withShuttle(new ShuttleController(sp))
    .withMediaInfo(info)
    .withKeyframes(KeyframeIndex.init)
    .withUiScale(
      UiScaleControllerBuilder.make(ui).withChangeCallback(&storeScale).build()
    );
  auto ctrl = new MainController(cp);

  void type(string text) {
    ctrl.handleEvent(events.uiScaleEdited.make(
      null, TextEditPayload(text, 0, 0, 0)
    ));
  }

  int scale() {
    return modelTracker.getModel().uiScalePercent;
  }

  void click(EventId id) {
    ctrl.handleEvent(ViewAppEventBuilder(id).build());
    view.syncForTest();
  }

  OverlayKind overlay() {
    return modelTracker.getModel().activeOverlay;
  }

  // Typing is ignored outside the Adjust dialog.
  type("150");
  assert(scale() == 100);
  ctrl.openOverlay(OverlayKind.options);
  view.syncForTest();
  click(events.uiScaleAdjust);
  assert(overlay() == OverlayKind.uiScale);
  assert(scale() == 100);
  type(" 150% ");
  assert(scale() == 150);
  assert(loadUiScalePercent(path) == 150);
  type("big");
  assert(scale() == 150);
  type("9999");
  assert(scale() == 400);
  type("1");
  assert(scale() == 50);

  type("100");
  click(events.uiScaleUp);
  click(events.uiScaleUp);
  assert(scale() == 125);
  click(events.uiScaleDown);
  assert(scale() == 110);
  click(events.uiScaleConfirm);
  assert(overlay() == OverlayKind.options);
  assert(scale() == 110);
  assert(loadUiScalePercent(path) == 110);

  // Cancel, the backdrop and Esc restore the scale the dialog opened with.
  const dialogCancelEv = ui.getEvents().set!DialogLayerEvents().cancel;
  foreach (cancelEv; [events.uiScaleCancel, events.overlayBackdropClick,
      dialogCancelEv]) {
    click(events.uiScaleAdjust);
    click(events.uiScaleUp);
    assert(scale() == 125);
    click(cancelEv);
    assert(overlay() == OverlayKind.options);
    assert(scale() == 110);
    assert(loadUiScalePercent(path) == 110);
  }

  // A draft committed after the dialog closed does not override the restore.
  click(events.uiScaleAdjust);
  click(events.uiScaleCancel);
  type("300");
  assert(scale() == 110);

  // The steps stop at the limits.
  click(events.uiScaleAdjust);
  type("400");
  click(events.uiScaleUp);
  assert(scale() == 400);
  click(events.uiScaleConfirm);
  click(events.uiScaleAdjust);
  type("50");
  click(events.uiScaleDown);
  assert(scale() == 50);

  // Quitting with the dialog open cancels too; otherwise a no-op.
  click(events.uiScaleUp);
  ctrl.cancelUiScaleAdjust();
  assert(scale() == 400);
  ctrl.cancelUiScaleAdjust();
  assert(overlay() == OverlayKind.options);

  ctrl.onPop();
}

// Touch paths of the keyboard actions: zoom toggle, step mode, Export button
// dumping the plan, and a tap outside the crop frame.
unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.scroll_comp : ScrollableArea;
  import yguilib.widgets.text_edit_comp : TextEditPayload;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  MediaInfo info;
  info.path = "/tmp/touch_test.mkv";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  StreamInfo vs;
  vs.kind = StreamKind.video;
  vs.codecName = "h264";
  vs.width = 1600;
  vs.height = 900;
  info.streams ~= vs;
  info.primaryVideoIndex = 0;

  ShuttleParams sp;
  sp.withHost(new FakeTransportHost()).withKeyframes(KeyframeIndex([0]))
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(9_960_000).withHasVideo(true);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto mt = ModelTracker!MainModel(new MainModel());
  auto sb = ModelTracker!ScrollbarModel(new ScrollbarModel());
  auto opt = ModelTracker!OptionsModel(new OptionsModel());
  MainViewParams vp;
  vp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withEvents(events);
  auto view = new MainView(vp);
  MainControllerParams cp;
  cp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withOptionsTracker(opt).withEvents(events).withView(view)
    .withShuttle(new ShuttleController(sp)).withMediaInfo(info)
    .withKeyframes(KeyframeIndex([0]));
  auto ctrl = new MainController(cp);
  view.syncExportOptions(opt.getModel());
  ScrollableArea.AppEventViewValue size;
  size.viewportSize = PointF(800, 450);
  ctrl.handleEvent(events.viewportResized.make(null, size));
  view.syncForTest();

  // The zoom button toggles between fit and 100%.
  assert(mt.getModel().zoom.fit);
  ctrl.handleEvent(fireForTest(cmds.zoomToggle));
  assert(!mt.getModel().zoom.fit && mt.getModel().zoom.scale == 1.0f);
  ctrl.handleEvent(fireForTest(cmds.zoomToggle));
  assert(mt.getModel().zoom.fit);

  // The step buttons follow the step mode; the keys always step a frame.
  assert(mt.getModel().stepMode == StepMode.frame);
  ctrl.handleEvent(fireForTest(cmds.stepFrameFwd));
  assert(ctrl.fShuttle.getState().positionUs == 40_000);
  ctrl.handleEvent(fireForTest(cmds.cycleStepMode));
  assert(mt.getModel().stepMode == StepMode.halfSpeed);
  ctrl.handleEvent(fireForTest(cmds.stepFrameFwd));
  assert(ctrl.fShuttle.getState().speed == 0.5);
  ctrl.handleEvent(fireForTest(cmds.stepFrameFwd));
  assert(ctrl.fShuttle.getState().speed == 0.0);
  ctrl.handleEvent(fireForTest(cmds.cycleStepMode));
  assert(mt.getModel().stepMode == StepMode.second);
  const long before = ctrl.fShuttle.getState().positionUs;
  ctrl.handleEvent(fireForTest(cmds.stepFrameFwd));
  assert(ctrl.fShuttle.getState().positionUs == before + 1_000_000);
  ctrl.handleEvent(cmds.stepFrameBack.make(null, CommandPayload(
    CommandPhase.press, false, CommandSource.key
  )));
  assert(ctrl.fShuttle.getState().positionUs == before + 1_000_000 - 40_000);
  ctrl.handleEvent(fireForTest(cmds.cycleStepMode));
  assert(mt.getModel().stepMode == StepMode.frame);

  // With the option on, the Export button dumps the plan, not the dialog.
  ctrl.handleEvent(fireForTest(cmds.exportButtonDumps));
  assert(opt.getModel().exportButtonDumpsPlan);
  assert(ui.getCommands().getStateModel().getChecked(
    cmds.exportButtonDumps.id
  ));
  ctrl.handleEvent(fireForTest(cmds.exportCut));
  assert(mt.getModel().activeOverlay == OverlayKind.none);

  // A tap outside the crop frame cycles the viewport UI like the video.
  ctrl.handleEvent(fireForTest(cmds.zoomActual));
  view.getCropOverlay().rect = RectF(0, 0, 784, 434);
  ctrl.handleEvent(fireForTest(cmds.crop));
  ctrl.handleEvent(fireForTest(cmds.cropSelect));
  view.syncForTest();
  ctrl.handleEvent(events.cropWEdited.make(
    null, TextEditPayload("800", true)
  ));
  view.syncForTest();
  MouseEvent.AppEventViewValue pointer(float x, float y, ubyte button) {
    MouseEvent.PackParams p;
    p.withLocalPos(x, y).withWindowPos(x, y).withButtons(button)
      .withInside(true);
    return MouseEvent.AppEventViewValue.pack(p);
  }
  const mode = mt.getModel().viewportUiMode;
  ctrl.handleEvent(events.cropMouseDown.make(null, pointer(700, 200, 1)));
  ctrl.handleEvent(events.cropMouseUp.make(null, pointer(700, 200, 1)));
  assert(mt.getModel().viewportUiMode != mode);
  // A drag does not.
  const moved = mt.getModel().viewportUiMode;
  ctrl.handleEvent(events.cropMouseDown.make(null, pointer(700, 200, 1)));
  ctrl.handleEvent(events.cropMouseMove.make(null, pointer(740, 200, 1)));
  ctrl.handleEvent(events.cropMouseUp.make(null, pointer(740, 200, 1)));
  assert(mt.getModel().viewportUiMode == moved);
  ctrl.onPop();
}

// The theme combobox applies and saves the theme at once; the UI scale dialog
// returns to its tab.
unittest {
  import std.conv : to;
  import std.file : exists, readText, rmdirRecurse, tempDir;
  import std.json : parseJSON;
  import std.path : buildPath;
  import std.process : thisProcessID;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.user_config : loadControlLook, loadMouseOpenAction,
    loadTheme, loadUiScalePercent, saveControlLook, saveMouseOpenAction,
    saveTheme, saveUiScalePercent;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  MediaInfo info;
  info.path = "/tmp/sample.mp4";
  info.durationUs = 10_000_000;
  ShuttleParams sp;
  sp.withHost(new FakeTransportHost())
    .withKeyframes(KeyframeIndex.init)
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(40_000)
    .withLastPositionUs(9_960_000)
    .withHasVideo(false);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto mt = ModelTracker!MainModel(new MainModel());
  auto sb = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withEvents(events);
  auto view = new MainView(vp);

  const string dir = buildPath(
    tempDir(), "yvidtrim_theme_ctrl_" ~ thisProcessID.to!string
  );
  const string path = buildPath(dir, "config.json");
  scope (exit) {
    if (exists(dir)) {
      rmdirRecurse(dir);
    }
  }
  saveUiScalePercent(path, 150);
  int stores = 0;
  int lookStores = 0;
  int openActionStores = 0;
  void storeTheme(ThemeKind kind) {
    ++stores;
    saveTheme(path, kind);
  }

  MainControllerParams cp;
  cp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withEvents(events).withView(view)
    .withShuttle(new ShuttleController(sp)).withMediaInfo(info)
    .withKeyframes(KeyframeIndex.init).withThemeStore(&storeTheme)
    .withControlLookStore((ControlLook look) {
      ++lookStores;
      saveControlLook(path, look);
    })
    .withMouseOpenActionStore((MouseOpenAction action) {
      ++openActionStores;
      saveMouseOpenAction(path, action);
    });
  auto ctrl = new MainController(cp);
  ui.pushController(ctrl);
  auto ow = view.getOverlayWidgets();

  void press(Keycode kc, Scancode sc) {
    foreach (kind; [AppEvent.Kind.keyDown, AppEvent.Kind.keyUp]) {
      ui.sendAppEvent(AppEvent.keyEvent(
        kind, AppEvent.KeyData(1, kc, sc, Keymod.none, false)
      ));
    }
    runQueuedEvents(ui);
  }

  // Opens the menu of the focused combobox, moves with `kc` and chooses.
  void choose(Keycode kc, Scancode sc) {
    press(Keycode.return_, Scancode.return_);
    press(kc, sc);
    press(Keycode.return_, Scancode.return_);
  }

  void click(EventId id) {
    ui.sendAppEvent(ViewAppEventBuilder(id).build());
    runQueuedEvents(ui);
  }

  void checkShown(ThemeKind kind, string caption) {
    assert(ui.getTheme().getKind() == kind);
    assert(ow.optionsThemeCombo.components.textLabel.caption == caption);
  }

  ui.sendAppEvent(fireForTest(cmds.options));
  ui.sendAppEvent(events.optionsTabSwitch.make(
    null, TabIndex(OptionsTab.appearance)
  ));
  runQueuedEvents(ui);
  ui.focusWidget(ow.optionsThemeCombo);
  checkShown(ThemeKind.lightContrast, "Light, high contrast");

  choose(Keycode.up, Scancode.up);
  checkShown(ThemeKind.light, "Light");
  assert(stores == 1 && loadTheme(path) == ThemeKind.light);
  assert(loadUiScalePercent(path) == 150);

  // The same choice again stores nothing.
  press(Keycode.return_, Scancode.return_);
  press(Keycode.return_, Scancode.return_);
  ctrl.handleEvent(events.themeChanged.make(null, ComboBoxSelection(1)));
  assert(stores == 1);

  choose(Keycode.down, Scancode.down);
  checkShown(ThemeKind.lightContrast, "Light, high contrast");
  assert(stores == 2);
  assert(parseJSON(readText(path))["theme"].str == "lightContrast");

  // A theme changed elsewhere shows up too, without being stored.
  ui.getTheme().setKind(ThemeKind.light);
  // Any handled event lets the controls sync.
  ui.sendAppEvent(events.optionsTabSwitch.make(
    null, TabIndex(OptionsTab.appearance)
  ));
  runQueuedEvents(ui);
  checkShown(ThemeKind.light, "Light");
  assert(stores == 2);

  // The control look works the same way and leaves the theme alone.
  ui.focusWidget(ow.optionsControlLookCombo);
  const lookLabel = ow.optionsControlLookCombo.components.textLabel;
  assert(lookLabel.caption == "3D relief");
  choose(Keycode.down, Scancode.down);
  assert(ui.getTheme().getLook() == ControlLook.flat);
  assert(lookLabel.caption == "Flat");
  assert(lookStores == 1 && loadControlLook(path) == ControlLook.flat);
  ctrl.handleEvent(
    events.controlLookChanged.make(null, ComboBoxSelection(1))
  );
  assert(lookStores == 1);
  choose(Keycode.up, Scancode.up);
  assert(ui.getTheme().getLook() == ControlLook.relief);
  assert(lookStores == 2 && loadControlLook(path) == ControlLook.relief);
  assert(stores == 2 && ui.getTheme().getKind() == ThemeKind.light);

  // The mouse open action works the same way and persists to config.json.
  ui.focusWidget(ow.optionsMouseOpenActionCombo);
  const openLabel = ow.optionsMouseOpenActionCombo.components.textLabel;
  assert(openLabel.caption == "Double-click");
  choose(Keycode.down, Scancode.down);
  assert(ui.getSettings().getMouseOpenAction() == MouseOpenAction.singleClick);
  assert(openLabel.caption == "Single-click");
  assert(openActionStores == 1 &&
    loadMouseOpenAction(path) == MouseOpenAction.singleClick);
  ctrl.handleEvent(
    events.mouseOpenActionChanged.make(null, ComboBoxSelection(1))
  );
  assert(openActionStores == 1);
  choose(Keycode.up, Scancode.up);
  assert(ui.getSettings().getMouseOpenAction() == MouseOpenAction.doubleClick);
  assert(openActionStores == 2 &&
    loadMouseOpenAction(path) == MouseOpenAction.doubleClick);

  // The last item is the light theme with high contrast.
  ui.focusWidget(ow.optionsThemeCombo);
  choose(Keycode.down, Scancode.down);
  checkShown(ThemeKind.lightContrast, "Light, high contrast");
  assert(stores == 3 && loadTheme(path) == ThemeKind.lightContrast);

  foreach (closeEv; [events.uiScaleConfirm, events.uiScaleCancel]) {
    click(events.uiScaleAdjust);
    assert(mt.getModel().activeOverlay == OverlayKind.uiScale);
    click(closeEv);
    assert(mt.getModel().activeOverlay == OverlayKind.options);
    assert(mt.getModel().optionsTab == OptionsTab.appearance);
    assert(ow.optionsAppearancePage.visible && ow.optionsCard.visible);
    assert(ui.getFocusedWidget() is ow.optionsThemeCombo);
  }
  ctrl.onPop();
}

// R resets the marks; S saves a frame and reports in the status bar, which
// clears itself.
unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);

  MediaInfo info;
  info.path = "/nonexistent/clip.mp4";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  info.lastPositionUs = 9_960_000;
  info.primaryVideoIndex = 0;
  StreamInfo vst;
  vst.kind = StreamKind.video;
  vst.width = 640;
  vst.height = 360;
  info.streams = [vst];

  ShuttleParams sp;
  sp.withHost(new FakeTransportHost())
    .withKeyframes(KeyframeIndex([0]))
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(info.lastPositionUs)
    .withHasVideo(true);
  auto shuttle = new ShuttleController(sp);

  registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto mt = ModelTracker!MainModel(new MainModel());
  auto sb = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withEvents(events);
  auto view = new MainView(vp);
  MainControllerParams cp;
  cp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withEvents(events).withView(view).withShuttle(shuttle)
    .withMediaInfo(info).withKeyframes(KeyframeIndex([0]));
  auto ctrl = new MainController(cp);

  void press(Keycode key, Scancode sc) {
    dispatchKeyForTest(ctrl, ui, AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, key, sc, 0, false)
    ));
  }

  shuttle.jumpToEnd();
  shuttle.markInAtCurrent();
  assert(shuttle.getState().markInUs == 9_960_000);
  press(Keycode.r, Scancode.r);
  assert(shuttle.getState().markInUs == 0);
  assert(shuttle.getState().markOutUs == 9_960_000);
  assert(mt.getModel().markInUs == 0);

  // The input does not exist, so ffmpeg (or starting it) fails.
  dispatchKeyForTest(ctrl, ui, AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.s, Scancode.s, Keymod.ctrl, false)
  ));
  ctrl.fScreenshotRunner.waitForCompletion();
  ctrl.handleEvent(ViewAppEventBuilder(events.screenshotDone).build());
  assert(mt.getModel().statusMessage.startsWith("Screenshot failed: "));
  view.syncForTest();
  auto label = view.getRootWidget().findByName("statusMessageLabel");
  assert(label.visible);

  assert(ctrl.onTimer(ctrl.fStatusTimerId, 4.0f).view);
  assert(mt.getModel().statusMessage.length == 0);
  view.syncForTest();
  assert(!label.visible);

  // S enables scaling and opens Options on the focused width field; with
  // scaling already on it stays on.
  auto ow = view.getOverlayWidgets();
  foreach (_; 0 .. 2) {
    press(Keycode.s, Scancode.s);
    view.syncForTest();
    assert(ctrl.fOptionsTracker.getModel().scaleEnabled);
    assert(mt.getModel().activeOverlay == OverlayKind.options);
    assert(mt.getModel().optionsTab == OptionsTab.scale);
    assert(ui.getFocusedWidget() is ow.optionsScaleWEdit);
    ctrl.closeOverlay();
    view.syncForTest();
  }
  ctrl.onPop();
}

// Access keys of the jump dialog through the event loop: Alt+O commits the
// text being edited and then confirms it; Alt+C cancels without a seek.
unittest {
  import std.logger : sharedLog;
  import yguilib.app : App;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : runQueuedEvents;
  import yvidtrim.media.probe : StreamInfo, StreamKind;
  import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
  import yvidtrim.view : MainViewParams;

  // `App` replaces the logger.
  auto prevLog = sharedLog;
  scope (exit) sharedLog = prevLog;
  // The window is never created: it only gives the systems the widget tree.
  auto app = App.makeAppWithTitleWh("jump_access_keys", 1280, 720);
  auto ui = app.getUi();
  registerStandardControls(ui);
  MediaInfo info;
  info.path = "/tmp/sample.mp4";
  info.durationUs = 10_000_000;
  info.frameDurationUs = 40_000;
  info.lastPositionUs = 9_960_000;
  info.primaryVideoIndex = 0;
  StreamInfo vst;
  vst.kind = StreamKind.video;
  vst.width = 640;
  vst.height = 360;
  info.streams = [vst];
  ShuttleParams sp;
  sp.withHost(new FakeTransportHost())
    .withKeyframes(KeyframeIndex([0]))
    .withDurationUs(info.durationUs)
    .withFrameDurationUs(info.frameDurationUs)
    .withLastPositionUs(info.lastPositionUs)
    .withHasVideo(true);
  auto shuttle = new ShuttleController(sp);

  const cmds = registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto mt = ModelTracker!MainModel(new MainModel());
  auto sb = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withEvents(events);
  auto view = new MainView(vp);
  app.withRootWidget(view.getRootWidget());
  MainControllerParams cp;
  cp.withUi(ui).withModelTracker(mt).withScrollbarTracker(sb)
    .withEvents(events).withView(view).withShuttle(shuttle)
    .withMediaInfo(info).withKeyframes(KeyframeIndex([0]));
  auto ctrl = new MainController(cp);
  ui.pushController(ctrl);
  scope (exit) ctrl.onPop();
  auto ow = view.getOverlayWidgets();
  auto edit = ow.jumpEdit.components.textEdit;
  edit.measurer = (string s) => s.length * 8.0f;

  void send(AppEvent ev) {
    ui.sendAppEvent(ev);
    runQueuedEvents(ui);
  }

  void press(Keycode key, Scancode sc, ushort mod) {
    foreach (kind; [AppEvent.Kind.keyDown, AppEvent.Kind.keyUp]) {
      send(AppEvent.keyEvent(
        kind, AppEvent.KeyData(1, key, sc, mod, false)
      ));
    }
  }

  /// Opens the dialog and replaces the text without committing it.
  void openAndType(string text) {
    send(fireForTest(cmds.jumpTo));
    assert(mt.getModel().activeOverlay == OverlayKind.jumpTo);
    assert(ui.getFocusedWidget() is ow.jumpEdit);
    press(Keycode.a, Scancode.a, Keymod.lctrl);
    send(AppEvent.textEvent(
      AppEvent.Kind.textInput, AppEvent.TextData(1, text)
    ));
    assert(edit.getDisplayText() == text);
    assert(edit.tracker.getModel().text != text);
  }

  const long start = shuttle.getState().positionUs;
  openAndType("1.5");
  press(Keycode.c, Scancode.c, Keymod.lalt);
  assert(mt.getModel().activeOverlay == OverlayKind.none);
  assert(shuttle.getState().positionUs == start);

  openAndType("1.5");
  press(Keycode.o, Scancode.o, Keymod.lalt);
  assert(edit.tracker.getModel().text == "1.5");
  assert(mt.getModel().activeOverlay == OverlayKind.none);
  const long jumped = shuttle.getState().positionUs;
  assert(jumped >= 1_460_000 && jumped <= 1_540_000);
  // Alt+O is not `O`, which sets Mark Out.
  assert(shuttle.getState().markOutUs != jumped);

  // A rejected text keeps the dialog open.
  openAndType("60:60");
  press(Keycode.o, Scancode.o, Keymod.lalt);
  assert(mt.getModel().activeOverlay == OverlayKind.jumpTo);
  assert(mt.getModel().jumpError.length > 0);
  assert(shuttle.getState().positionUs == jumped);
}

unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.media.shuttle : FakeTransportHost;
  import yvidtrim.uitree.theme : TransportStyle;
  import yvidtrim.view : MainViewParams;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  const cmds = registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.test.open");

  auto model = new MainModel();
  model.hasMedia = false;
  auto mt = ModelTracker!MainModel(model);
  auto sbt = ModelTracker!ScrollbarModel(new ScrollbarModel());
  auto optModel = new OptionsModel();
  optModel.outputDir = "/saved/out";
  optModel.useOutputDir = true;
  auto ot = ModelTracker!OptionsModel(optModel);

  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(mt)
    .withScrollbarTracker(sbt)
    .withEvents(events)
    .withTransportStyle(TransportStyle.init);
  auto view = new MainView(vp);
  auto host = new FakeTransportHost();
  auto shuttle = new ShuttleController(ShuttleParams()
    .withHost(host)
    .withDurationUs(0)
    .withFrameDurationUs(40_000)
    .withLastPositionUs(0)
    .withHasVideo(false));

  string savedOutDir;
  bool savedUseOut;
  MainControllerParams cp;
  cp.withUi(ui)
    .withModelTracker(mt)
    .withScrollbarTracker(sbt)
    .withOptionsTracker(ot)
    .withEvents(events)
    .withView(view)
    .withShuttle(shuttle)
    .withOutputDirStore((string d) { savedOutDir = d; })
    .withUseOutputDirStore((bool b) { savedUseOut = b; });
  auto ctrl = new MainController(cp);

  // Without an open file, media commands are disabled and openFile stays on.
  auto cmdState = ui.getCommands().getStateModel();
  assert(cmdState.getEnabled(cmds.openFile.id));
  assert(cmdState.getEnabled(cmds.options.id));
  assert(cmdState.getEnabled(cmds.help.id));
  assert(!cmdState.getEnabled(cmds.playPause.id));
  assert(!cmdState.getEnabled(cmds.markIn.id));
  assert(!cmdState.getEnabled(cmds.markOut.id));
  assert(!cmdState.getEnabled(cmds.exportCut.id));
  assert(!cmdState.getEnabled(cmds.saveFrame.id));
  assert(!cmdState.getEnabled(cmds.info.id));

  // Output dir precedence: any non-empty value applies for the session;
  // `useOutputDir` controls persistence; CLI `-d` always wins.
  assert(ctrl.effectiveOutputDir() == "/saved/out");
  ctrl.handleEvent(
    ViewAppEventBuilder(events.useOutputDirToggle).widget(view.getRootWidget())
      .build()
  );
  assert(!savedUseOut);
  assert(ctrl.effectiveOutputDir() == "/saved/out");
  savedOutDir = "";
  ctrl.setSavedOutputDir("/session/out");
  assert(savedOutDir == "");
  assert(ctrl.effectiveOutputDir() == "/session/out");
  ctrl.toggleUseOutputDir();
  assert(savedUseOut);
  assert(savedOutDir == "/session/out");
  assert(ctrl.effectiveOutputDir() == "/session/out");
  ctrl.setSavedOutputDir("/new/out");
  assert(savedOutDir == "/new/out");
  assert(ctrl.effectiveOutputDir() == "/new/out");
  ctrl.fOutputDir = "/cli/out";
  assert(ctrl.effectiveOutputDir() == "/cli/out");
}
