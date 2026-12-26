/**
 * Main window view synchronizing `MainModel` state into `MainViewWidgets`.
 */
module yvidtrim.view;

import yguilib.controls.combobox : closeComboBoxMenu, ComboBoxModel;
import yguilib.controls.dialog : activeDialog, closeDialog, showDialog;
import yguilib.controls.scrollbars : ScrollbarModel;
import yguilib.controls.scrollable_textbox : ScrollableTextBoxModel;
import yguilib.model : ModelTracker;
import yguilib.settings : UiSettingsModel;
import yguilib.theme : ThemeModel;
import yguilib.uisystem : UiSystem;
import yguilib.utils.uiscale : maxUiScalePercent, minUiScalePercent;
import yguilib.widgets.icon_comp : VectorIcon;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.layout_comp : Dimension, SizingMode;
import yguilib.widgets.text_edit_comp : TextEditModel;
import yguilib.widgets.video_comp : VideoFit, VideoPlacement, VideoStream,
  VideoSurface, VideoTransform;
import yguilib.widgets.widget_sync : updateCaption, updateInputEnabled,
  updateVisibility;
import yvidtrim.media.geometry : FrameSize, squarePixelSize;
import yvidtrim.media.probe : formatTimecodeUs;
import yvidtrim.model : CropRect, MainModel, OptionsModel, OptionsTab,
  OverlayKind, ScaleSize, StepMode,
  ViewportUiMode;
import yvidtrim.preview : previewTransformFromOptions;
import yvidtrim.reencode : audioBitrateDefault, audioCodecsForContainer,
  captionFromAudioCodec, captionFromVideoCodec, ProresProfile,
  VideoCodec, videoCodecsForContainer, videoQualityRange;
import yvidtrim.smartcut.runner : ExportStatus;
import yvidtrim.uitree.busy_indicator : advanceBusyAngle;
import yvidtrim.uitree.mainview : CropOverlayState, MainEvents,
  MainViewWidgets, makeMainViewWidgets;
import yvidtrim.uitree.theme : TransportIcons, TransportStyle;
import yvidtrim.uitree.tutorial : showTutorialPage;
import yvidtrim.zoom : effectiveScale, makeZoomGeometry, PanAxis, PanRange,
  panRange, placementFromZoom, ScrollLayout, scrollLayout, zoomBarSize,
  ZoomGeometry, ZoomState;

/// Fluent parameters for constructing `MainView`.
struct MainViewParams {
  /// Active UI system (non-null).
  UiSystem ui;
  /// Optional video stream (`@nullable` for audio-only and headless tests).
  VideoStream stream;
  /// Registered main-window event ids.
  MainEvents events;
  /// Look of the transport bar.
  TransportStyle transportStyle;

  /// Tracked main application model (must be set via `withModelTracker`).
  ref ModelTracker!MainModel getModelTracker() return {
    return fModelTracker.get;
  }

  /// Tracked scrollbar model (must be set via `withScrollbarTracker`).
  ref ModelTracker!ScrollbarModel getScrollbarTracker() return {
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

  /// Sets the registered main-window event ids.
  ref MainViewParams withEvents(in MainEvents v) return {
    events = v;
    return this;
  }

  /// Sets the look of the transport bar.
  ref MainViewParams withTransportStyle(in TransportStyle v) return {
    transportStyle = v;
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
    fTracker = ModelTracker!MainModel.from(params.getModelTracker());
    fModelsTracker = ModelTracker!MainModel.from(params.getModelTracker());
    auto sbTracker = ModelTracker!ScrollbarModel.from(
      params.getScrollbarTracker()
    );
    fThemeTracker = ModelTracker!ThemeModel(fUi.getTheme());
    fSettingsTracker = ModelTracker!UiSettingsModel(fUi.getSettings());
    fIcons = params.transportStyle.icons;
    fVideoPresentedEvent = params.events.videoPresented.id;
    fWidgets = makeMainViewWidgets(
      fUi, params.stream, sbTracker, params.events, params.transportStyle
    );
    syncModels();
    syncWidgets();
    fTracker.update();
  }

  invariant {
    assert(fUi !is null);
    assert(fWidgets.root !is null);
    assert(fWidgets.content !is null);
    assert(fWidgets.videoSurface !is null);
    assert(fWidgets.noVideoLabel !is null);
    assert(fWidgets.cropOverlay !is null);
    assert(fWidgets.cropOverlayState !is null);
    assert(fWidgets.hudBadge !is null);
    assert(fWidgets.busyIndicator.root !is null);
    assert(fWidgets.busyIndicator.state !is null);
    assert(fWidgets.videoTimecodeOverlay !is null);
    assert(fWidgets.timeline.root !is null);
    assert(fWidgets.timeline.markerOverlay !is null);
    assert(fWidgets.timeline.state !is null);
    assert(fWidgets.infoStrip !is null);
    assert(fWidgets.timecodeLabel !is null);
    assert(fWidgets.marksLabel !is null);
    assert(fWidgets.filenameLabel !is null);
    assert(fWidgets.transportBar !is null);
    assert(fWidgets.cropHintPopup !is null);
    assert(fWidgets.cropApplyButton !is null);
    assert(fWidgets.cropCancelButton !is null);
    assert(fWidgets.playButton !is null);
    assert(fWidgets.loopButton !is null);
    assert(fWidgets.muteButton !is null);
    assert(fWidgets.fullscreenButton !is null);
    assert(fWidgets.dialogLayer !is null);
    assert(fWidgets.overlays.helpCard !is null);
    assert(fWidgets.overlays.infoCard !is null);
    assert(fWidgets.overlays.jumpCard !is null);
    assert(fWidgets.overlays.jumpEdit !is null);
    assert(fWidgets.overlays.jumpErrorLabel !is null);
    assert(fWidgets.overlays.optionsCard !is null);
    assert(fWidgets.overlays.optionsTabControl !is null);
    assert(fWidgets.overlays.optionsPageSwitcher !is null);
    assert(fWidgets.overlays.optionsBasicPage !is null);
    assert(fWidgets.overlays.optionsCropPage !is null);
    assert(fWidgets.overlays.optionsKeepAudioCheckbox !is null);
    assert(fWidgets.overlays.optionsCropCheckbox !is null);
    assert(fWidgets.overlays.optionsCropSelectBtn !is null);
    assert(fWidgets.overlays.optionsCropXEdit !is null);
    assert(fWidgets.overlays.optionsCropYEdit !is null);
    assert(fWidgets.overlays.optionsCropWEdit !is null);
    assert(fWidgets.overlays.optionsCropHEdit !is null);
    assert(fWidgets.overlays.optionsCropWarnLabel !is null);
    assert(fWidgets.overlays.optionsCropPadCheckbox !is null);
    assert(fWidgets.overlays.optionsScalePage !is null);
    assert(fWidgets.overlays.optionsScaleCheckbox !is null);
    assert(fWidgets.overlays.optionsScaleWEdit !is null);
    assert(fWidgets.overlays.optionsScaleHEdit !is null);
    assert(fWidgets.overlays.optionsScaleSourceLabel !is null);
    assert(fWidgets.overlays.optionsScaleAspectCheckbox !is null);
    assert(fWidgets.overlays.optionsScaleWarnLabel !is null);
    assert(fWidgets.overlays.optionsScalePadCheckbox !is null);
    assert(fWidgets.overlays.optionsRotatePage !is null);
    assert(fWidgets.overlays.optionsFlipHorizontalCheckbox !is null);
    assert(fWidgets.overlays.optionsFlipVerticalCheckbox !is null);
    assert(fWidgets.overlays.optionsRotateCheckbox !is null);
    assert(fWidgets.overlays.optionsRotateCombo !is null);
    assert(fWidgets.overlays.optionsEncodePage !is null);
    assert(fWidgets.overlays.optionsCopyAudioCheckbox !is null);
    assert(fWidgets.overlays.optionsAppearancePage !is null);
    assert(fWidgets.overlays.optionsThemeCombo !is null);
    assert(fWidgets.overlays.optionsControlLookCombo !is null);
    assert(fWidgets.overlays.optionsMouseOpenActionCombo !is null);
    assert(fWidgets.overlays.exportCard !is null);
    assert(fWidgets.overlays.helpTextBox !is null);
    assert(fWidgets.overlays.infoTextBox !is null);
    assert(fWidgets.overlays.exportLogBox !is null);
    assert(fWidgets.overlays.exportActionButton !is null);
    assert(fWidgets.overlays.exportProgressState !is null);
    assert(fWidgets.overlays.tutorial.card !is null);
    assert(fWidgets.overlays.tutorial.header !is null);
  }

  /// Copies `MainModel` and `ThemeModel` state into the models of the
  /// controls: pages, dialogs, tabs, scrollbars, texts and comboboxes. Call
  /// from `Controller.update()`, never from `updateView()`.
  void syncModels() {
    if (fModelsTracker.update()) {
      const m = fModelsTracker.getModel();
      syncVideoVisibility(m);
      syncZoom(m);
      syncUiScaleDialog(m.uiScalePercent);
      syncTextBoxes(m);
      syncOptionsTab(m.optionsTab);
      syncDialogs(m.activeOverlay);
    }
    if (fThemeTracker.update()) {
      syncThemeCombos();
    }
    if (fSettingsTracker.update()) {
      syncSettingsCombos();
    }
  }

  /// Syncs widget state from `MainModel` and clamps overlay card sizes.
  void update() {
    if (fTracker.update()) {
      syncWidgets();
    }
    syncOverlaySizes();
  }

  /// Marks whether the timeline thumb is currently being dragged by the user.
  void setScrubDragging(bool active) {
    fScrubDragging = active;
  }

  /// True while the timeline thumb is being dragged.
  bool isScrubDragging() const {
    return fScrubDragging;
  }

  /// Advances the top-right busy spinner animation by `dtSec` seconds.
  void advanceBusyIndicator(float dtSec) {
    advanceBusyAngle(fWidgets.busyIndicator.state, dtSec);
    fWidgets.busyIndicator.root.update(WidgetUpdateScope.visuals);
  }

  /// Root widget of the main window.
  Widget getRootWidget() {
    return fWidgets.root;
  }

  version (unittest) {
    import yvidtrim.uitree.overlays : OverlayWidgets;

    /// Syncs as one pass of the event loop does.
    void syncForTest() {
      syncModels();
      update();
    }

    /// Zoom label, mode label and audio icon of the status bar.
    Widget[3] getStatusWidgets() {
      return [
        fWidgets.statusZoomLabel, fWidgets.statusModeLabel,
        fWidgets.statusAudioIcon
      ];
    }

    /// Widgets and models of the dialogs.
    ref OverlayWidgets getOverlayWidgets() return {
      return fWidgets.overlays;
    }
  }

  /// Main video surface widget.
  Widget getVideoWidget() {
    return fWidgets.videoSurface;
  }

  /// Replaces the video stream attached to `videoSurface` (may be null).
  void setVideoStream(VideoStream stream) {
    if (stream !is null) {
      auto surf = new VideoSurface(stream);
      surf.fit = VideoFit.contain;
      surf.presentedEvent = fVideoPresentedEvent;
      fWidgets.videoSurface.components.videoSurface = surf;
    } else {
      fWidgets.videoSurface.components.videoSurface = null;
    }
    fWidgets.videoSurface.update(
      WidgetUpdateScope.layout | WidgetUpdateScope.visuals
    );
  }

  /// Hidden open-file dialog card built under the dialog layer.
  Widget getOpenFileDialog() {
    return fWidgets.openFileCard;
  }

  /// Hidden output-directory dialog card built under the dialog layer.
  Widget getOutputDirDialog() {
    return fWidgets.outputDirCard;
  }

  /// Hidden unsaved-marks confirmation message box.
  Widget getConfirmOpenBox() {
    return fWidgets.confirmOpenBox;
  }

  /// Crop overlay widget on the video viewport.
  Widget getCropOverlay() {
    return fWidgets.cropOverlay;
  }

  /// Current crop overlay state drawn on the video viewport.
  const(CropOverlayState) getCropOverlayState() const {
    return fWidgets.cropOverlayState;
  }

  /// Clears the Export log.
  void clearExportLog() {
    updateTextBoxContent(fWidgets.overlays.getExportLogTracker(), "");
  }

  /// Appends `lines` to the Export log, which follows its end.
  void appendExportLogLines(const(string)[] lines) {
    import std.array : join;

    if (lines.length == 0) {
      return;
    }
    const string old = fWidgets.overlays.getExportLogTracker().getModel().text;
    const string added = lines.join("\n");
    updateTextBoxContent(
      fWidgets.overlays.getExportLogTracker(),
      old.length == 0 ? added : old ~ "\n" ~ added
    );
  }

  /// Resets the vertical scroll position of the Help or Info popup to top.
  void resetOverlayScroll(OverlayKind kind) {
    if (kind == OverlayKind.help) {
      auto ed = fWidgets.overlays.getHelpTextBoxTracker().edit();
      ed.requestScrollToTop();
      fWidgets.overlays.getHelpTextBoxTracker().commit(ed);
    } else if (kind == OverlayKind.info) {
      auto ed = fWidgets.overlays.getInfoTextBoxTracker().edit();
      ed.requestScrollToTop();
      fWidgets.overlays.getInfoTextBoxTracker().commit(ed);
    }
  }

  /// The export container combobox of the Options dialog.
  Widget getContainerComboBox() {
    return fWidgets.overlays.optionsContainerCombo;
  }

  /// Syncs the export options dialog controls from `opt`.
  void syncExportOptions(const OptionsModel opt) {
    assert(opt !is null, "OptionsModel must not be null");
    const VideoTransform preview = previewTransformFromOptions(opt);
    const bool previewChanged = preview != fPreview;
    fPreview = preview;
    syncContainerCombo(opt);
    syncCodecOptions(opt);
    syncCropOptions(opt);
    syncExportStatusBar(opt);
    syncScaleOptions(opt);
    syncRotateOptions(opt);
    syncOutputDirOptions(opt);
    if (previewChanged && fTracker.getModel().previewActive) {
      syncZoom(fTracker.getModel());
    }
  }

  /// Presets the jump-to-timecode field with text (also drops a pending
  /// edit draft, so the field shows text).
  void presetJumpText(string text) {
    auto ed = fWidgets.overlays.getJumpEditTracker().edit();
    ed.text = text;
    ed.cursor = text.length;
    ed.selStart = 0;
    ed.selEnd = 0;
    fWidgets.overlays.getJumpEditTracker().commit(ed);
  }

  /// Makes the next opening of Options focus the Scale width field, with
  /// its text selected, instead of the first control of the tab.
  void requestScaleWidthFocus() {
    fScaleWidthFocusRequested = true;
  }

private:
  UiSystem fUi;
  import yguilib.events.event_id : EventId;

  EventId fVideoPresentedEvent;
  /// `MainModel` as shown by `update()` and by `syncModels()`.
  ModelTracker!MainModel fTracker;
  ModelTracker!MainModel fModelsTracker;
  ModelTracker!ThemeModel fThemeTracker;
  ModelTracker!UiSettingsModel fSettingsTracker;
  TransportIcons fIcons;
  MainViewWidgets fWidgets;
  bool fScrubDragging;
  bool fScaleWidthFocusRequested;
  /// Video transform of the full preview for the current export options.
  VideoTransform fPreview;

  void syncOutputDirOptions(const OptionsModel opt) {
    if (auto cbModel = fWidgets.overlays.getUseOutputDirModel()) {
      cbModel.setChecked(opt.useOutputDir);
    }
    updateTextEditText(fWidgets.overlays.getOutputDirTracker(), opt.outputDir);
  }

  void syncWidgets() {
    const auto m = fTracker.getModel();
    syncCropOverlay(m);
    syncViewportUiMode(m);
    syncHudBadge(m);
    syncBusyIndicator(m);
    syncInfoStrip(m);
    syncButtons(m);
    syncTimeline(m);
    syncOverlays(m);
  }

  void syncOverlays(const MainModel m) {
    showTutorialPage(fWidgets.overlays.tutorial, m.tutorialPage);
    updateCaption(fWidgets.overlays.jumpErrorLabel, m.jumpError);
    updateCaption(fWidgets.overlays.exportTitleLabel, m.exportTitle);
    updateCaption(fWidgets.overlays.exportStepLabel, m.exportStepTitle);
    updateCaption(fWidgets.overlays.exportProgressLabel, m.exportProgressText);
    updateCaption(
      fWidgets.overlays.exportActionButton,
      m.exportFinished ? "Close" : "Cancel"
    );
    syncExportProgress(m);
  }

  void syncTextBoxes(const MainModel m) {
    if (m.helpText.length > 0) {
      updateTextBoxContent(fWidgets.overlays.getHelpTextBoxTracker(),
        m.helpText);
    }
    updateTextBoxContent(fWidgets.overlays.getInfoTextBoxTracker(), m.infoText);
  }

  void syncUiScaleDialog(int percent) {
    import std.conv : to;

    const string text = percent.to!string ~ "%";
    updateTextEditText(fWidgets.overlays.getUiScaleTracker(), text);
    updateCaption(
      fWidgets.overlays.optionsUiScaleLabel, "UI scale: " ~ text
    );
    updateInputEnabled(
      fWidgets.overlays.uiScaleDownBtn, percent > minUiScalePercent
    );
    updateInputEnabled(
      fWidgets.overlays.uiScaleUpBtn, percent < maxUiScalePercent
    );
  }

  void syncOptionsTab(OptionsTab tab) {
    const size_t idx = cast(size_t) tab;
    if (tab != OptionsTab.encode) {
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsContainerCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsVideoCodecCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsProresProfileCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsAudioCodecCombo);
    }
    if (tab != OptionsTab.rotate) {
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsRotateCombo);
    }
    if (tab != OptionsTab.appearance) {
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsThemeCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsControlLookCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsMouseOpenActionCombo);
    }
    fWidgets.overlays.getOptionsTabs().selectTab(idx);
  }

  /// Shows the dialog card of `kind` on the shared dialog layer and closes
  /// the other overlay cards; `OverlayKind.none` closes them all. The model
  /// stays the source of truth for which overlay is open.
  void syncDialogs(OverlayKind kind) {
    Widget target = cardForOverlay(kind);
    if (kind != OverlayKind.options) {
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsContainerCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsVideoCodecCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsProresProfileCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsAudioCodecCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsRotateCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsThemeCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsControlLookCombo);
      closeComboBoxMenu(fUi, fWidgets.overlays.optionsMouseOpenActionCombo);
    }
    foreach (card; [fWidgets.overlays.helpCard, fWidgets.overlays.infoCard,
        fWidgets.overlays.jumpCard, fWidgets.overlays.optionsCard,
        fWidgets.overlays.exportCard, fWidgets.overlays.uiScaleCard,
        fWidgets.overlays.tutorial.card]) {
      if (card !is target) {
        closeDialog(fUi, card);
      }
    }
    if (target !is null && activeDialog(fUi) !is target) {
      showDialog(fUi, target);
      if (kind == OverlayKind.jumpTo) {
        fUi.focusWidget(fWidgets.overlays.jumpEdit);
      } else if (kind == OverlayKind.options) {
        if (fScaleWidthFocusRequested) {
          fScaleWidthFocusRequested = false;
          focusScaleWidth();
        } else {
          fUi.focusWidget(firstWidgetOfTab(fTracker.getModel().optionsTab));
        }
      } else if (kind == OverlayKind.tutorial) {
        fUi.focusWidget(fWidgets.overlays.tutorial.header);
      }
    }
  }

  /// Focuses the Scale width field with all of it selected, so that typing
  /// replaces the width.
  void focusScaleWidth() {
    Widget field = fWidgets.overlays.optionsScaleWEdit;
    auto tracker = &field.components.textEdit.tracker;
    auto ed = tracker.edit();
    ed.selStart = 0;
    ed.selEnd = ed.text.length;
    ed.cursor = ed.text.length;
    tracker.commit(ed);
    fUi.focusWidget(field);
  }

  /// The control focused when the Options dialog opens on `tab`.
  Widget firstWidgetOfTab(OptionsTab tab) {
    final switch (tab) {
      case OptionsTab.basic:
        return fWidgets.overlays.optionsKeepAudioCheckbox;
      case OptionsTab.crop:
        return fWidgets.overlays.optionsCropCheckbox;
      case OptionsTab.scale:
        return fWidgets.overlays.optionsScaleCheckbox;
      case OptionsTab.rotate:
        return fWidgets.overlays.optionsFlipHorizontalCheckbox;
      case OptionsTab.encode:
        // Stays unfocused while disabled.
        return fWidgets.overlays.optionsCopyAudioCheckbox;
      case OptionsTab.appearance:
        return fWidgets.overlays.optionsThemeCombo;
    }
  }

  /// Returns the dialog card for `kind`, or null for `OverlayKind.none`.
  Widget cardForOverlay(OverlayKind kind) {
    final switch (kind) {
      case OverlayKind.none:
        return null;
      case OverlayKind.help:
        return fWidgets.overlays.helpCard;
      case OverlayKind.info:
        return fWidgets.overlays.infoCard;
      case OverlayKind.jumpTo:
        return fWidgets.overlays.jumpCard;
      case OverlayKind.options:
        return fWidgets.overlays.optionsCard;
      case OverlayKind.exportLog:
        return fWidgets.overlays.exportCard;
      case OverlayKind.uiScale:
        return fWidgets.overlays.uiScaleCard;
      case OverlayKind.tutorial:
        return fWidgets.overlays.tutorial.card;
    }
  }

  void syncExportProgress(const MainModel m) {
    import std.algorithm.comparison : clamp;

    auto st = fWidgets.overlays.exportProgressState;
    const double prog = clamp(m.exportProgress, 0.0, 1.0);
    const bool active = m.exportStatus == ExportStatus.running;
    const bool failed = m.exportStatus == ExportStatus.failed;
    const bool cancelled = m.exportStatus == ExportStatus.cancelled;
    if (st.progress == prog && st.active == active
        && st.failed == failed && st.cancelled == cancelled) {
      return;
    }
    st.progress = prog;
    st.active = active;
    st.failed = failed;
    st.cancelled = cancelled;
    fWidgets.overlays.exportProgressBar.update(WidgetUpdateScope.visuals);
  }

  void syncOverlaySizes() {
    const float winW = fWidgets.root.rect.width;
    const float winH = fWidgets.root.rect.height;
    if (winW <= 0.0f || winH <= 0.0f) {
      return;
    }
    const float helpW = clampCardDim(640.0f, winW - 32.0f, 220.0f);
    const float helpH = clampCardDim(480.0f, winH - 32.0f, 180.0f);
    applyCardSize(fWidgets.overlays.helpCard, helpW, helpH);
    const float infoW = clampCardDim(640.0f, winW - 32.0f, 220.0f);
    const float infoH = clampCardDim(460.0f, winH - 32.0f, 180.0f);
    applyCardSize(fWidgets.overlays.infoCard, infoW, infoH);
    // Fixed width; the height is sized by its content.
    applyCardWidth(
      fWidgets.overlays.jumpCard,
      clampCardDim(420.0f, winW - 32.0f, 220.0f),
      clampCardDim(winH, winH - 32.0f, 150.0f)
    );
    // Sized by its content; only kept inside the window.
    applyCardMaxSize(
      fWidgets.overlays.optionsCard,
      clampCardDim(winW, winW - 32.0f, 220.0f),
      clampCardDim(winH, winH - 32.0f, 180.0f)
    );
    const float expW = clampCardDim(winW * 0.85f, winW - 24.0f, 280.0f);
    const float expH = clampCardDim(winH * 0.80f, winH - 24.0f, 220.0f);
    applyCardSize(fWidgets.overlays.exportCard, expW, expH);
  }

  void syncVideoVisibility(const MainModel m) {
    auto sw = fWidgets.videoContentSwitcher.components.switcher;
    assert(sw !is null, "videoContentSwitcher lacks SwitcherComponent");
    const bool showVideo =
      m.hasMedia && m.hasVideo &&
      fWidgets.videoSurface.components.videoSurface !is null;
    const string targetName = showVideo
      ? "videoSurface"
      : (!m.hasMedia || !m.hasVideo ? "noVideoLabel" : null);
    if (!m.hasMedia) {
      updateCaption(
        fWidgets.noVideoLabel,
        "No file opened — press Ctrl+O or click Open"
      );
    } else if (!m.hasVideo) {
      updateCaption(fWidgets.noVideoLabel, "No video");
    }
    const bool wantNone = (targetName.length == 0);
    if (sw.tracker.getModel().selectNone != wantNone ||
        sw.tracker.getModel().activeName != targetName) {
      auto sm = sw.tracker.edit();
      if (wantNone) {
        sm.clearSelection();
      } else {
        sm.selectName(targetName);
      }
      sw.tracker.commit(sm);
    }
  }

  void syncViewportUiMode(const MainModel m) {
    // The tutorial labels the bars, so it shows them in every mode.
    const bool isTutorial = m.activeOverlay == OverlayKind.tutorial;
    const bool showChrome =
      m.viewportUiMode == ViewportUiMode.full || isTutorial;
    updateVisibility(fWidgets.timeline.root, showChrome);
    updateVisibility(fWidgets.infoStrip, showChrome);
    updateVisibility(fWidgets.transportBar, showChrome);
    updateVisibility(fWidgets.statusBar, showChrome);

    const bool showTc = !isTutorial
      && (m.viewportUiMode == ViewportUiMode.videoTimeTopLeft
      || m.viewportUiMode == ViewportUiMode.videoTimeBottomRight);
    updateVisibility(fWidgets.videoTimecodeOverlay, showTc);
    if (!showTc) {
      return;
    }
    const long fd = m.frameDurationUs > 0 ? m.frameDurationUs : 40_000;
    const long posClamped = m.positionUs > 0 ? m.positionUs : 0;
    updateCaption(
      fWidgets.videoTimecodeOverlay,
      formatVideoOverlayTimecode(posClamped, fd, m.playing)
    );
    syncTimecodeCorner(fWidgets.videoTimecodeOverlay, m.viewportUiMode);
  }

  void syncHudBadge(const MainModel m) {
    const bool showSpeed = m.speed != 0.0 && m.speed != 1.0;
    const bool showHud = m.viewportUiMode == ViewportUiMode.full
      && (showSpeed || m.loopEnabled || m.muted);
    const string text = formatHudText(
      m.speed, showSpeed, m.loopEnabled, m.muted
    );
    updateCaption(fWidgets.hudBadge, text);
    updateVisibility(fWidgets.hudBadge, showHud);
  }

  void syncBusyIndicator(const MainModel m) {
    updateVisibility(fWidgets.busyIndicator.root, m.hasVideo && m.seekBusy);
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
    updateVisibility(
      fWidgets.statusMessageLabel, m.statusMessage.length > 0
    );
    updateCaption(fWidgets.statusMessageLabel, m.statusMessage);
  }

  // The loop button keeps one icon: its checked colours show the state.
  void syncButtons(const MainModel m) {
    updateIcon(fWidgets.stepModeButton, stepModeIcon(m.stepMode));
    updateIcon(fWidgets.playButton, m.playing ? fIcons.pause : fIcons.play);
    updateIcon(
      fWidgets.muteButton, m.muted ? fIcons.volumeMuted : fIcons.volume
    );
    updateIcon(
      fWidgets.fullscreenButton,
      m.fullscreen ? fIcons.fullscreenExit : fIcons.fullscreenEnter
    );
  }

  VectorIcon stepModeIcon(StepMode mode) const {
    final switch (mode) {
    case StepMode.frame:
      return fIcons.stepModeFrame;
    case StepMode.halfSpeed:
      return fIcons.stepModeHalf;
    case StepMode.second:
      return fIcons.stepModeSecond;
    }
  }

  void syncContainerCombo(const OptionsModel opt) {
    Widget combo = fWidgets.overlays.optionsContainerCombo;
    updateInputEnabled(combo, opt.reencode);
    const size_t index = cast(size_t) opt.reencodeContainer;
    if (fWidgets.overlays.getContainerTracker().getModel().selected == index) {
      return;
    }
    auto ed = fWidgets.overlays.getContainerTracker().edit();
    ed.selected = index;
    fWidgets.overlays.getContainerTracker().commit(ed);
  }

  void syncCodecOptions(const OptionsModel opt) {
    const auto m = fTracker.getModel();
    const bool videoOn = opt.reencode && m.hasVideo && opt.videoCodecEnabled;
    const auto vList = videoCodecsForContainer(opt.reencodeContainer);
    string[] vItems;
    size_t vSel = 0;
    foreach (i, c; vList) {
      vItems ~= captionFromVideoCodec(c);
      if (c == opt.videoCodec) {
        vSel = i;
      }
    }
    syncComboItemsAndSelection(
      fWidgets.overlays.getVideoCodecTracker(), vItems, vSel
    );
    updateInputEnabled(fWidgets.overlays.optionsVideoCodecCombo, videoOn);

    const bool isProres = opt.videoCodec == VideoCodec.prores;
    const bool hasCrf = videoQualityRange(opt.videoCodec).hasCrf;
    updateVisibility(fWidgets.overlays.optionsVideoQualityLabel, !isProres);
    updateVisibility(fWidgets.overlays.optionsVideoQualityEdit, !isProres);
    updateVisibility(fWidgets.overlays.optionsProresProfileLabel, isProres);
    updateVisibility(fWidgets.overlays.optionsProresProfileCombo, isProres);
    updateInputEnabled(
      fWidgets.overlays.optionsVideoQualityEdit, videoOn && hasCrf
    );
    updateInputEnabled(
      fWidgets.overlays.optionsProresProfileCombo, videoOn && isProres
    );
    updateTextEditInt(fWidgets.overlays.getVideoQualityTracker(), opt.videoCrf);
    selectComboItem(
      fWidgets.overlays.getProresProfileTracker(),
      cast(size_t) opt.proresProfile
    );

    const bool audioOn = opt.reencode && opt.keepAudio && m.hasAudio
      && !opt.copyAudio && opt.audioCodecEnabled;
    const auto aList = audioCodecsForContainer(opt.reencodeContainer);
    string[] aItems;
    size_t aSel = 0;
    foreach (i, c; aList) {
      aItems ~= captionFromAudioCodec(c);
      if (c == opt.audioCodec) {
        aSel = i;
      }
    }
    syncComboItemsAndSelection(
      fWidgets.overlays.getAudioCodecTracker(), aItems, aSel
    );
    updateInputEnabled(fWidgets.overlays.optionsAudioCodecCombo, audioOn);
    const bool hasBitrate = audioBitrateDefault(opt.audioCodec) > 0;
    updateInputEnabled(
      fWidgets.overlays.optionsAudioBitrateEdit, audioOn && hasBitrate
    );
    updateTextEditInt(
      fWidgets.overlays.getAudioBitrateTracker(), opt.audioBitrateKbps
    );
  }

  static void syncComboItemsAndSelection(
    ref ModelTracker!ComboBoxModel tracker,
    const string[] items,
    size_t selected
  ) {
    const auto cur = tracker.getModel();
    if (cur.items == items && cur.selected == selected) {
      return;
    }
    auto ed = tracker.edit();
    ed.items = items.dup;
    ed.selected = selected;
    tracker.commit(ed);
  }

  void syncRotateOptions(const OptionsModel opt) {
    updateInputEnabled(
      fWidgets.overlays.optionsRotateCombo, opt.rotateEnabled
    );
    const size_t index = cast(size_t) opt.rotateAngle;
    auto tracker = &fWidgets.overlays.getRotateAngleTracker();
    if (tracker.getModel().selected == index) {
      return;
    }
    auto ed = tracker.edit();
    ed.selected = index;
    tracker.commit(ed);
  }

  void syncThemeCombos() {
    const ThemeModel theme = fThemeTracker.getModel();
    selectComboItem(
      fWidgets.overlays.getThemeTracker(), cast(size_t) theme.getKind()
    );
    selectComboItem(
      fWidgets.overlays.getControlLookTracker(),
      cast(size_t) theme.getLook()
    );
  }

  void syncSettingsCombos() {
    const UiSettingsModel settings = fSettingsTracker.getModel();
    selectComboItem(
      fWidgets.overlays.getMouseOpenActionTracker(),
      cast(size_t) settings.getMouseOpenAction()
    );
  }

  static void selectComboItem(
    ref ModelTracker!ComboBoxModel tracker, size_t index
  ) {
    if (tracker.getModel().selected == index) {
      return;
    }
    auto ed = tracker.edit();
    ed.selected = index;
    tracker.commit(ed);
  }

  void syncCropOptions(const OptionsModel opt) {
    const bool hasVideo = opt.sourceWidth > 0 && opt.sourceHeight > 0;
    foreach (w; [
      fWidgets.overlays.optionsCropSelectBtn,
      fWidgets.overlays.optionsCropXEdit,
      fWidgets.overlays.optionsCropYEdit,
      fWidgets.overlays.optionsCropWEdit,
      fWidgets.overlays.optionsCropHEdit,
    ]) {
      updateInputEnabled(w, hasVideo);
    }
    foreach (w; [
      fWidgets.overlays.optionsCropXEdit,
      fWidgets.overlays.optionsCropYEdit,
      fWidgets.overlays.optionsCropWEdit,
      fWidgets.overlays.optionsCropHEdit,
    ]) {
      updateReadOnly(w, !opt.cropEnabled);
    }

    updateTextEditInt(fWidgets.overlays.getCropLeftTracker(), opt.cropRect.x);
    updateTextEditInt(fWidgets.overlays.getCropTopTracker(), opt.cropRect.y);
    updateTextEditInt(fWidgets.overlays.getCropWidthTracker(), opt.cropRect.w);
    updateTextEditInt(
      fWidgets.overlays.getCropHeightTracker(), opt.cropRect.h
    );

    // While scaling, the output size is checked on the Scale tab instead.
    const bool oddOrTiny = hasVideo && !opt.scaleEnabled
      && (opt.cropRect.hasOddDimensions()
        || opt.cropRect.w < 2 || opt.cropRect.h < 2);
    updateVisibility(fWidgets.overlays.optionsCropWarnLabel, oddOrTiny);
    updateCaption(
      fWidgets.overlays.optionsCropWarnLabel,
      oddOrTiny ? formatSizeWarning(ScaleSize(
        opt.cropRect.w, opt.cropRect.h
      )) : ""
    );
    updateVisibility(fWidgets.overlays.optionsCropPadCheckbox, oddOrTiny);
    syncCropOverlayState(opt);
  }

  /// Locks the text edit `w` while its filter is off; it stays selectable.
  static void updateReadOnly(Widget w, bool readOnly) {
    auto edit = w.components.textEdit;
    if (edit.readOnly == readOnly) {
      return;
    }
    edit.readOnly = readOnly;
    w.update(WidgetUpdateScope.visuals);
  }

  void syncScaleOptions(const OptionsModel opt) {
    const bool hasVideo = opt.sourceWidth > 0 && opt.sourceHeight > 0;
    foreach (w; [
      fWidgets.overlays.optionsScaleWEdit,
      fWidgets.overlays.optionsScaleHEdit,
    ]) {
      updateInputEnabled(w, hasVideo);
      updateReadOnly(w, !opt.scaleEnabled);
    }

    const ScaleSize size = opt.outputScaleSize();
    updateTextEditInt(fWidgets.overlays.getScaleWidthTracker(), size.w);
    updateTextEditInt(fWidgets.overlays.getScaleHeightTracker(), size.h);
    updateCaption(
      fWidgets.overlays.optionsScaleSourceLabel,
      hasVideo ? formatScaleSource(opt) : ""
    );

    const bool oddOrTiny = hasVideo
      && (size.hasOddDimensions() || size.w < 2 || size.h < 2);
    updateVisibility(fWidgets.overlays.optionsScaleWarnLabel, oddOrTiny);
    updateCaption(
      fWidgets.overlays.optionsScaleWarnLabel,
      oddOrTiny ? formatSizeWarning(size) : ""
    );
    updateVisibility(fWidgets.overlays.optionsScalePadCheckbox, oddOrTiny);
  }

  void syncCropOverlayState(const OptionsModel opt) {
    auto st = fWidgets.cropOverlayState;
    const bool overlayChanged = st.cropEnabled != opt.cropEnabled
      || st.cropRect != opt.cropRect
      || st.sourceWidth != opt.sourceWidth
      || st.sourceHeight != opt.sourceHeight
      || st.sourceSar != opt.sourceSar;
    if (!overlayChanged) {
      return;
    }
    st.cropEnabled = opt.cropEnabled;
    st.cropRect = opt.cropRect;
    st.sourceWidth = opt.sourceWidth;
    st.sourceHeight = opt.sourceHeight;
    st.sourceSar = opt.sourceSar;
    syncCropOverlay(fTracker.getModel());
    syncZoom(fTracker.getModel());
    fWidgets.cropOverlay.update(WidgetUpdateScope.visuals);
  }

  /// Pushes zoom and pan to the video, the crop overlay and the scrollbars.
  void syncZoom(const MainModel m) {
    auto st = fWidgets.cropOverlayState;
    const VideoTransform transform =
      m.previewActive ? fPreview : VideoTransform.init;
    const ZoomGeometry g = m.previewActive
      ? ZoomGeometry(m.viewportSize, transform.displaySize, m.pixelScaling)
      : makeZoomGeometry(
        m.viewportSize, st.sourceWidth, st.sourceHeight, st.sourceSar,
        m.pixelScaling
      );
    const VideoPlacement p = placementFromZoom(m.zoom, g);
    if (st.placement != p) {
      st.placement = p;
      fWidgets.cropOverlay.update(WidgetUpdateScope.visuals);
    }
    if (auto vs = fWidgets.videoSurface.components.videoSurface) {
      if (vs.getPlacement() != p || vs.transform != transform) {
        vs.transform = transform;
        vs.fit = p.fit;
        vs.zoom = p.zoom;
        vs.center = p.center;
        fWidgets.videoSurface.update(WidgetUpdateScope.visuals);
      }
    }
    syncScrollbars(m.zoom, g);
    syncZoomLabel(m.zoom, g);
  }

  void syncZoomLabel(in ZoomState zoom, in ZoomGeometry g) {
    updateVisibility(fWidgets.statusZoomLabel, g.isValid());
    if (g.isValid()) {
      updateCaption(
        fWidgets.statusZoomLabel, formatZoomScale(effectiveScale(zoom, g))
      );
    }
  }

  /// Export mode and audio state of the status bar.
  void syncExportStatusBar(const OptionsModel opt) {
    updateCaption(
      fWidgets.statusModeLabel,
      opt.requiresReencode() ? "Reencode" : "Smartcut"
    );
    const bool hasAudio = fTracker.getModel().hasAudio;
    const bool kept = hasAudio && opt.keepAudio;
    updateIcon(
      fWidgets.statusAudioIcon,
      kept ? fIcons.audioKept : fIcons.audioRemoved
    );
    fWidgets.statusAudioIcon.components.tooltip.text = !hasAudio
      ? "The source has no audio track"
      : (kept ? "Audio is kept in the export"
        : "Audio is removed from the export");
  }
  void syncScrollbars(in ZoomState zoom, in ZoomGeometry g) {
    const ScrollLayout layout = scrollLayout(zoom, g);
    const float right = layout.barY ? zoomBarSize : 0.0f;
    const float bottom = layout.barX ? zoomBarSize : 0.0f;
    updateInsets(fWidgets.videoContentSwitcher, right, bottom);
    updateInsets(fWidgets.cropOverlay, right, bottom);
    updateInsets(fWidgets.videoScrollbarX, right, 0.0f);
    updateInsets(fWidgets.videoScrollbarY, 0.0f, bottom);
    updateVisibility(fWidgets.videoScrollbarX, layout.barX);
    updateVisibility(fWidgets.videoScrollbarY, layout.barY);
    updateScrollModel(
      fWidgets.videoScrollModelX, panRange(zoom, g, PanAxis.x)
    );
    updateScrollModel(
      fWidgets.videoScrollModelY, panRange(zoom, g, PanAxis.y)
    );
  }

  void syncCropOverlay(const MainModel m) {
    auto st = fWidgets.cropOverlayState;
    const bool active = m.cropSelectionActive;
    const bool showOverlay = !m.previewActive && (st.cropEnabled || active);
    updateVisibility(fWidgets.cropOverlay, showOverlay);
    updateVisibility(fWidgets.cropHintPopup, active);
    if (fWidgets.cropOverlay.handleInput != active) {
      fWidgets.cropOverlay.handleInput = active;
    }
    if (st.selectionActive != active) {
      st.selectionActive = active;
      fWidgets.cropOverlay.update(WidgetUpdateScope.visuals);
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
}

private:

void syncTimecodeCorner(Widget overlay, ViewportUiMode mode) {
  auto anchor = overlay.components.anchor;
  if (anchor is null) {
    return;
  }
  const bool bottomRight = (mode == ViewportUiMode.videoTimeBottomRight);
  const bool matches = bottomRight
    ? (anchor.left.isNull && anchor.top.isNull
      && !anchor.right.isNull && anchor.right.get == 12.0f
      && !anchor.bottom.isNull && anchor.bottom.get == 12.0f)
    : (!anchor.left.isNull && anchor.left.get == 12.0f
      && !anchor.top.isNull && anchor.top.get == 12.0f
      && anchor.right.isNull && anchor.bottom.isNull);
  if (matches) {
    return;
  }
  if (bottomRight) {
    anchor.left.nullify();
    anchor.top.nullify();
    anchor.right = 12.0f;
    anchor.bottom = 12.0f;
  } else {
    anchor.left = 12.0f;
    anchor.top = 12.0f;
    anchor.right.nullify();
    anchor.bottom.nullify();
  }
  overlay.update(WidgetUpdateScope.layout);
}

string formatZoomScale(float scale) {
  import std.format : format;

  return format!"%.0f%%"(scale * 100.0f);
}

/// Sets the right and bottom anchor insets of `w`.
void updateInsets(Widget w, float right, float bottom) {
  auto anchor = w.components.anchor;
  assert(anchor !is null, "widget must be anchored");
  if (anchor.right != right || anchor.bottom != bottom) {
    anchor.right = right;
    anchor.bottom = bottom;
    w.update(WidgetUpdateScope.layout);
  }
}

void updateScrollModel(ScrollbarModel model, in PanRange range) {
  import std.math : lround;

  const long maxOffset = lround(range.maxOffset);
  const long visible = range.visible > 1.0f ? lround(range.visible) : 1;
  const long step = visible > 10 ? visible / 10 : 1;
  const long offset = lround(range.offset);
  if (model.max == maxOffset && model.visibleSize == visible
      && model.stepSize == step && model.value == offset) {
    return;
  }
  auto tracker = ModelTracker!ScrollbarModel(model);
  auto edit = tracker.edit();
  edit.updateMetrics(0, maxOffset, visible, step, offset);
  tracker.commit(edit);
}

void updateTextEditInt(
  ref ModelTracker!TextEditModel tracker,
  int value
) {
  import std.conv : to;

  updateTextEditText(tracker, to!string(value));
}

/// Shows `text` in the edit of `tracker` with the caret at its end; a no-op
/// when it already shows `text`.
void updateTextEditText(
  ref ModelTracker!TextEditModel tracker,
  string text
) {
  if (tracker.getModel().text == text) {
    return;
  }
  auto ed = tracker.edit();
  ed.text = text;
  ed.cursor = text.length;
  ed.selStart = 0;
  ed.selEnd = 0;
  tracker.commit(ed);
}

string formatSizeWarning(in ScaleSize size) {
  import std.format : format;

  const ScaleSize even = size.proposedEvenSize();
  return format!(
    "Odd/tiny size (%dx%d) may fail in some encoders; try %dx%d or pad."
  )(size.w, size.h, even.w, even.h);
}

/// Source dimensions shown next to the scale fields, with the crop size that
/// is scaled instead while Crop is on.
string formatScaleSource(const OptionsModel opt) {
  import std.format : format;

  string source = format!"Source: %dx%d"(opt.sourceWidth, opt.sourceHeight);
  if (!opt.sourceSar.isSquare()) {
    const FrameSize shown = squarePixelSize(
      FrameSize(opt.sourceWidth, opt.sourceHeight), opt.sourceSar
    );
    source ~= format!" (display %dx%d)"(shown.w, shown.h);
  }
  if (opt.cropEnabled) {
    source ~= format!", crop %dx%d"(opt.cropRect.w, opt.cropRect.h);
  }
  if (opt.isTurnedSideways()) {
    const ScaleSize turned = opt.inputScaleSize();
    source ~= format!", rotated %dx%d"(turned.w, turned.h);
  }
  return source;
}

/// `w` must carry an `IconComponent`.
void updateIcon(Widget w, in VectorIcon icon) {
  assert(w.components.icon !is null, "w must have an icon");
  if (w.components.icon.setIcon(icon)) {
    w.update(WidgetUpdateScope.visuals);
  }
}

void updateTextBoxContent(
  ref ModelTracker!ScrollableTextBoxModel tracker,
  string text
) {
  if (tracker.getModel().text != text) {
    auto edit = tracker.edit();
    edit.text = text;
    tracker.commit(edit);
  }
}

float clampCardDim(float desired, float avail, float minPref) {
  const float maxAvail = avail > 0.0f ? avail : 1.0f;
  float target = desired > maxAvail ? maxAvail : desired;
  if (target < minPref && maxAvail >= minPref) {
    target = minPref;
  }
  return target;
}

void applyCardMaxSize(Widget card, float w, float h) {
  if (card is null || card.components.size is null) {
    return;
  }
  auto sz = card.components.size;
  if (sz.maxWidth == w && sz.maxHeight == h) {
    return;
  }
  sz.maxWidth = w;
  sz.maxHeight = h;
  card.update(WidgetUpdateScope.layout);
}

void applyCardWidth(Widget card, float w, float maxH) {
  if (card is null || card.components.size is null) {
    return;
  }
  auto sz = card.components.size;
  if (sz.minWidth == w && sz.maxWidth == w && sz.maxHeight == maxH) {
    return;
  }
  sz.minWidth = w;
  sz.maxWidth = w;
  sz.maxHeight = maxH;
  card.update(WidgetUpdateScope.layout);
}

bool applyCardSize(Widget card, float w, float h) {
  if (card is null || card.components.size is null) {
    return false;
  }
  auto sz = card.components.size;
  if (sz.width.mode == SizingMode.fixed && sz.height.mode == SizingMode.fixed
      && sz.width.value == w && sz.height.value == h
      && card.rect.width == w && card.rect.height == h) {
    return false;
  }
  sz.width = Dimension(w, SizingMode.fixed);
  sz.height = Dimension(h, SizingMode.fixed);
  card.rect.width = w;
  card.rect.height = h;
  card.update(WidgetUpdateScope.layout);
  return true;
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

string formatVideoOverlayTimecode(long posUs, long fd, bool playing) {
  const string tc = formatTimecodeUs(posUs, fd);
  return playing ? tc : tc ~ " stopped";
}

string formatHudText(
  double speed,
  bool showSpeed,
  bool loopEnabled,
  bool muted
) {
  string text;
  if (showSpeed) {
    text = formatSpeedTag(speed);
  }
  if (loopEnabled) {
    text = text.length > 0 ? text ~ "  LOOP" : "LOOP";
  }
  if (muted) {
    text = text.length > 0 ? text ~ "  MUTED" : "MUTED";
  }
  return text;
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
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.tabcontrol : TabIndex;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  import yvidtrim.commands : registerYvidtrimCommands;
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

  assert(view.getRootWidget() !is null);
  auto videoSw = view.fWidgets.videoContentSwitcher.components.switcher;
  assert(videoSw !is null);
  assert(videoSw.activeChild(view.fWidgets.videoContentSwitcher) is
    view.fWidgets.noVideoLabel);
  assert(!view.fWidgets.hudBadge.visible);
  const TransportStyle style;
  assert(view.fWidgets.playButton.components.icon.getIcon() ==
    style.icons.play);

  auto loopComp = view.fWidgets.loopButton.components.stateLook;
  assert(loopComp !is null);
  assert(view.fWidgets.loopButton.components.pressAction.isCheckable);
  assert(loopComp.style.normal == style.button.normal);
  assert(loopComp.style.checked == style.loopOn);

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

  view.syncForTest();

  assert(videoSw.activeChild(view.fWidgets.videoContentSwitcher) is
    view.fWidgets.noVideoLabel);
  assert(view.fWidgets.hudBadge.visible);
  assert(view.fWidgets.hudBadge.components.textLabel.caption == "2x  LOOP");
  assert(view.fWidgets.playButton.components.icon.getIcon() ==
    style.icons.pause);
  assert(view.fWidgets.filenameLabel.components.textLabel.caption ==
    "clip.mp4");
  assert(view.fWidgets.timecodeLabel.components.textLabel.caption ==
    "00:00:01:01 / 00:00:10:00  frame 26  [2x]");
  assert(view.fWidgets.marksLabel.components.textLabel.caption ==
    "In 00:00:01:00  Out 00:00:06:00  (Dur 00:00:05:00)");
  assert(view.fWidgets.timeline.state.markInUs == 1_000_000);
  assert(view.fWidgets.timeline.state.markOutUs == 6_000_000);
  assert(!view.isScrubDragging());
  view.setScrubDragging(true);
  assert(view.isScrubDragging());
  view.setScrubDragging(false);
  assert(!view.isScrubDragging());
}

unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.tabcontrol : TabIndex;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.video.clock : SystemClock;
  import yguilib.video.frame_queue : VideoFrameQueue;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  import yvidtrim.commands : registerYvidtrimCommands;
  registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto stream = new VideoStream(new VideoFrameQueue(2), new SystemClock());
  auto initModel = new MainModel();
  initModel.hasVideo = true;
  auto modelTracker = ModelTracker!MainModel(initModel);
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());

  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events)
    .withStream(stream);
  auto view = new MainView(vp);

  auto videoSw = view.fWidgets.videoContentSwitcher.components.switcher;
  assert(videoSw !is null);
  assert(videoSw.activeChild(view.fWidgets.videoContentSwitcher) is
    view.getVideoWidget());

  auto m = modelTracker.edit();
  m.hasVideo = false;
  modelTracker.commit(m);
  view.syncForTest();
  assert(videoSw.activeChild(view.fWidgets.videoContentSwitcher) is
    view.fWidgets.noVideoLabel);
}

unittest {
  import yguilib.widgets.widget_view : findWidgetView;
  import yguilib.controls.dialog : isDialogOpen;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.tabcontrol : TabIndex;
  import yguilib.controls.scrollable_textbox : ScrollableTextBoxWidgetView,
    scrollableTextBoxWidgetViewName;
  import yguilib.render.render_types : RectF;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto stbCtrl = registerStandardControls(ui).scrollableTextBox;
  import yvidtrim.commands : registerYvidtrimCommands;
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

  auto m = modelTracker.edit();
  m.activeOverlay = OverlayKind.info;
  m.infoText = "Stream #0: h264";
  modelTracker.commit(m);
  view.syncForTest();
  stbCtrl.updateView();
  assert(view.fWidgets.dialogLayer.visible);
  assert(!view.fWidgets.overlays.helpCard.visible);
  assert(view.fWidgets.overlays.infoCard.visible);
  assert(!view.fWidgets.overlays.exportCard.visible);
  assert(activeDialog(ui) is view.fWidgets.overlays.infoCard);
  assert(view.fWidgets.overlays.getInfoTextBoxTracker().getModel().text
    == "Stream #0: h264");
  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );
  assert(stbv.textView(view.fWidgets.overlays.infoTextBox)
    .components.textView.getText() == "Stream #0: h264");

  auto mExp = modelTracker.edit();
  mExp.activeOverlay = OverlayKind.exportLog;
  mExp.exportStatus = ExportStatus.running;
  mExp.exportTitle = "Export: out.mp4";
  mExp.exportStepTitle = "Step 1/1: Stream copy";
  mExp.exportProgress = 0.45;
  mExp.exportProgressText = "45%  00:00:04.500 / 00:00:10.000";
  mExp.exportFinished = false;
  modelTracker.commit(mExp);
  view.syncForTest();

  // The log appends lines and clears.
  view.appendExportLogLines(["first", "second"]);
  view.appendExportLogLines(["third"]);
  assert(view.fWidgets.overlays.getExportLogTracker().getModel().text
    == "first\nsecond\nthird");
  view.clearExportLog();
  assert(view.fWidgets.overlays.getExportLogTracker().getModel().text == "");

  // Switching overlays replaces the dialog instead of stacking it.
  assert(view.fWidgets.overlays.exportCard.visible);
  assert(!view.fWidgets.overlays.infoCard.visible);
  assert(!isDialogOpen(ui, view.fWidgets.overlays.infoCard));
  assert(activeDialog(ui) is view.fWidgets.overlays.exportCard);
  assert(view.fWidgets.overlays.exportActionButton.components.textLabel.caption
    == "Cancel");
  assert(view.fWidgets.overlays.exportProgressState.progress == 0.45);
  assert(view.fWidgets.overlays.exportProgressState.active);

  auto mDone = modelTracker.edit();
  mDone.exportStatus = ExportStatus.succeeded;
  mDone.exportProgress = 1.0;
  mDone.exportProgressText = "Done: out.mp4";
  mDone.exportFinished = true;
  modelTracker.commit(mDone);
  view.syncForTest();
  assert(view.fWidgets.overlays.exportActionButton.components.textLabel.caption
    == "Close");
  assert(!view.fWidgets.overlays.exportProgressState.active);

  // Closing the overlay in the model closes the dialog and hides the layer.
  auto mNone = modelTracker.edit();
  mNone.activeOverlay = OverlayKind.none;
  modelTracker.commit(mNone);
  view.syncForTest();
  assert(activeDialog(ui) is null);
  assert(!view.fWidgets.dialogLayer.visible);
  assert(!view.fWidgets.overlays.exportCard.visible);

  // Small window clamps centered overlay cards safely within bounds.
  view.getRootWidget().rect = RectF(0, 0, 420, 300);
  view.syncForTest();
  assert(view.fWidgets.overlays.helpCard.rect.width <= 388.0f);
  assert(view.fWidgets.overlays.helpCard.rect.height <= 268.0f);
  assert(view.fWidgets.overlays.exportCard.rect.width <= 396.0f);
  assert(view.fWidgets.overlays.exportCard.rect.height <= 276.0f);
}

unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.tabcontrol : TabIndex;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  import yvidtrim.commands : registerYvidtrimCommands;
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

  auto muteComp = view.fWidgets.muteButton.components.stateLook;
  auto fullComp =
    view.fWidgets.fullscreenButton.components.stateLook;
  assert(muteComp !is null && fullComp !is null);
  assert(view.fWidgets.muteButton.components.pressAction.isCheckable);
  assert(view.fWidgets.fullscreenButton.components.pressAction.isCheckable);
  const TransportStyle style;
  auto muteIcon = view.fWidgets.muteButton.components.icon;
  auto fullIcon = view.fWidgets.fullscreenButton.components.icon;
  assert(muteIcon.getIcon() == style.icons.volume);
  assert(fullIcon.getIcon() == style.icons.fullscreenEnter);
  assert(muteComp.style.normal == style.button.normal);
  assert(muteComp.style.checked == style.muteOn);
  assert(fullComp.style.normal == style.button.normal);
  assert(fullComp.style.checked == style.fullscreenOn);

  // MUTED badge alone and combined with speed + loop, plus button toggles.
  auto m = modelTracker.edit();
  m.muted = true;
  m.fullscreen = true;
  modelTracker.commit(m);
  view.syncForTest();
  assert(view.fWidgets.hudBadge.visible);
  assert(view.fWidgets.hudBadge.components.textLabel.caption == "MUTED");
  assert(muteIcon.getIcon() == style.icons.volumeMuted);
  assert(fullIcon.getIcon() == style.icons.fullscreenExit);

  auto m2 = modelTracker.edit();
  m2.speed = 2.0;
  m2.loopEnabled = true;
  m2.positionUs = 1_040_000;
  m2.frameDurationUs = 40_000;
  modelTracker.commit(m2);
  view.syncForTest();
  assert(
    view.fWidgets.hudBadge.components.textLabel.caption == "2x  LOOP  MUTED"
  );

  // ViewportUiMode.videoOnly hides chrome, hudBadge, and timecode overlay.
  auto mVo = modelTracker.edit();
  mVo.viewportUiMode = ViewportUiMode.videoOnly;
  mVo.activeOverlay = OverlayKind.help;
  modelTracker.commit(mVo);
  view.syncForTest();
  assert(!view.fWidgets.timeline.root.visible);
  assert(!view.fWidgets.infoStrip.visible);
  assert(!view.fWidgets.transportBar.visible);
  assert(!view.fWidgets.hudBadge.visible);
  assert(!view.fWidgets.videoTimecodeOverlay.visible);
  assert(view.fWidgets.overlays.helpCard.visible);

  // ViewportUiMode.videoTimeTopLeft shows stopped timecode at top-left.
  auto mTl = modelTracker.edit();
  mTl.viewportUiMode = ViewportUiMode.videoTimeTopLeft;
  mTl.playing = false;
  modelTracker.commit(mTl);
  view.syncForTest();
  auto tc = view.fWidgets.videoTimecodeOverlay;
  assert(tc.visible);
  assert(tc.components.textLabel.caption == "00:00:01:01 stopped");
  assert(!tc.components.anchor.left.isNull);
  assert(tc.components.anchor.left.get == 12.0f);
  assert(!tc.components.anchor.top.isNull);
  assert(tc.components.anchor.top.get == 12.0f);
  assert(tc.components.anchor.right.isNull);
  assert(tc.components.anchor.bottom.isNull);

  // ViewportUiMode.videoTimeBottomRight + playing swaps corner & omits suffix.
  auto mBr = modelTracker.edit();
  mBr.viewportUiMode = ViewportUiMode.videoTimeBottomRight;
  mBr.playing = true;
  modelTracker.commit(mBr);
  view.syncForTest();
  assert(tc.visible);
  assert(tc.components.textLabel.caption == "00:00:01:01");
  assert(tc.components.anchor.left.isNull);
  assert(tc.components.anchor.top.isNull);
  assert(!tc.components.anchor.right.isNull);
  assert(tc.components.anchor.right.get == 12.0f);
  assert(!tc.components.anchor.bottom.isNull);
  assert(tc.components.anchor.bottom.get == 12.0f);
  assert(view.fWidgets.overlays.helpCard.visible);

  // Back to full restores chrome and hudBadge.
  auto mFull = modelTracker.edit();
  mFull.viewportUiMode = ViewportUiMode.full;
  mFull.activeOverlay = OverlayKind.none;
  modelTracker.commit(mFull);
  view.syncForTest();
  assert(view.fWidgets.timeline.root.visible);
  assert(view.fWidgets.infoStrip.visible);
  assert(view.fWidgets.transportBar.visible);
  assert(view.fWidgets.hudBadge.visible);
  assert(!tc.visible);

  // Busy indicator shows only when both hasVideo and seekBusy are true,
  // stays visible across ViewportUiMode changes, and advances its angle.
  assert(!view.fWidgets.busyIndicator.root.visible);
  auto mBusyAudio = modelTracker.edit();
  mBusyAudio.hasVideo = false;
  mBusyAudio.seekBusy = true;
  modelTracker.commit(mBusyAudio);
  view.syncForTest();
  assert(!view.fWidgets.busyIndicator.root.visible);

  auto mBusyVid = modelTracker.edit();
  mBusyVid.hasVideo = true;
  mBusyVid.seekBusy = true;
  mBusyVid.viewportUiMode = ViewportUiMode.videoOnly;
  modelTracker.commit(mBusyVid);
  view.syncForTest();
  assert(view.fWidgets.busyIndicator.root.visible);

  const float angleBefore = view.fWidgets.busyIndicator.state.angleRad;
  view.advanceBusyIndicator(0.05f);
  assert(view.fWidgets.busyIndicator.state.angleRad > angleBefore);

  auto mBusyOff = modelTracker.edit();
  mBusyOff.seekBusy = false;
  modelTracker.commit(mBusyOff);
  view.syncForTest();
  assert(!view.fWidgets.busyIndicator.root.visible);

  // syncExportOptions: audio-only (!hasVideo) disables all crop controls.
  auto opt = new OptionsModel();
  view.syncExportOptions(opt);
  assert(!view.fWidgets.overlays.optionsCropSelectBtn.inputEnabled);
  assert(!view.fWidgets.overlays.optionsCropXEdit.inputEnabled);
  assert(!view.fWidgets.overlays.optionsCropYEdit.inputEnabled);
  assert(!view.fWidgets.overlays.optionsCropWEdit.inputEnabled);
  assert(!view.fWidgets.overlays.optionsCropHEdit.inputEnabled);
  assert(!view.fWidgets.overlays.optionsCropWarnLabel.visible);
  assert(!view.fWidgets.overlays.optionsCropPadCheckbox.visible);

  // With video and even crop (even if cropEnabled=false), fields stay enabled.
  opt.sourceWidth = 1920;
  opt.sourceHeight = 1080;
  opt.cropRect = CropRect(10, 20, 640, 480);
  view.syncExportOptions(opt);
  assert(view.fWidgets.overlays.optionsCropSelectBtn.inputEnabled);
  assert(view.fWidgets.overlays.optionsCropXEdit.inputEnabled);
  assert(view.fWidgets.overlays.optionsCropYEdit.inputEnabled);
  assert(view.fWidgets.overlays.optionsCropWEdit.inputEnabled);
  assert(view.fWidgets.overlays.optionsCropHEdit.inputEnabled);
  assert(view.fWidgets.overlays.getCropLeftTracker().getModel().text == "10");
  assert(view.fWidgets.overlays.getCropTopTracker().getModel().text == "20");
  assert(view.fWidgets.overlays.getCropWidthTracker().getModel().text == "640");
  assert(
    view.fWidgets.overlays.getCropHeightTracker().getModel().text == "480"
  );
  assert(!view.fWidgets.overlays.optionsCropWarnLabel.visible);
  assert(!view.fWidgets.overlays.optionsCropPadCheckbox.visible);

  // The fields are read-only while Crop is off.
  auto cropX = view.fWidgets.overlays.optionsCropXEdit;
  assert(cropX.components.textEdit.readOnly);

  // Odd or tiny dimensions show the warning and pad checkbox.
  opt.cropEnabled = true;
  opt.cropRect = CropRect(10, 20, 641, 480);
  opt.cropPadEven = true;
  view.syncExportOptions(opt);
  assert(view.fWidgets.overlays.optionsCropWarnLabel.visible);
  assert(view.fWidgets.overlays.optionsCropPadCheckbox.visible);

  // Crop overlay & hint popup sync from OptionsModel and MainModel.
  assert(view.fWidgets.cropOverlay.visible);
  assert(!view.fWidgets.cropOverlay.handleInput);
  assert(!view.fWidgets.cropHintPopup.visible);
  assert(view.fWidgets.cropOverlayState.cropEnabled);
  assert(view.fWidgets.cropOverlayState.cropRect == CropRect(10, 20, 641, 480));
  assert(view.fWidgets.cropOverlayState.sourceWidth == 1920);
  assert(view.fWidgets.cropOverlayState.sourceHeight == 1080);

  opt.cropEnabled = false;
  view.syncExportOptions(opt);
  assert(!view.fWidgets.cropOverlay.visible);

  {
    auto mc = modelTracker.edit();
    mc.cropSelectionActive = true;
    modelTracker.commit(mc);
  }
  view.syncForTest();
  assert(view.fWidgets.cropOverlay.visible);
  assert(view.fWidgets.cropOverlay.handleInput);
  assert(view.fWidgets.cropHintPopup.visible);
  assert(view.fWidgets.cropOverlayState.selectionActive);

  {
    auto mc = modelTracker.edit();
    mc.cropSelectionActive = false;
    modelTracker.commit(mc);
  }
  view.syncForTest();
  assert(!view.fWidgets.cropOverlay.visible);
  assert(!view.fWidgets.cropOverlay.handleInput);
  assert(!view.fWidgets.cropHintPopup.visible);
  assert(!view.fWidgets.cropOverlayState.selectionActive);

  // Options dialog tab syncs TabsModel, SwitcherModel, page visibility, and
  // initial focus.
  {
    auto mc = modelTracker.edit();
    mc.activeOverlay = OverlayKind.options;
    mc.optionsTab = OptionsTab.basic;
    modelTracker.commit(mc);
  }
  view.syncForTest();
  assert(view.fWidgets.overlays.getOptionsTabs().tabsTracker.getModel()
    .activeTab == 0);
  assert(
    view.fWidgets.overlays.getOptionsTabs().switcherTracker.getModel()
      .activeIndex == 0
  );
  assert(view.fWidgets.overlays.optionsBasicPage.visible);
  assert(!view.fWidgets.overlays.optionsCropPage.visible);
  assert(ui.getFocusedWidget()
    is view.fWidgets.overlays.optionsKeepAudioCheckbox);

  {
    auto mc = modelTracker.edit();
    mc.optionsTab = OptionsTab.crop;
    modelTracker.commit(mc);
  }
  view.syncForTest();
  assert(view.fWidgets.overlays.getOptionsTabs().tabsTracker.getModel()
    .activeTab == 1);
  assert(
    view.fWidgets.overlays.getOptionsTabs().switcherTracker.getModel()
      .activeIndex == 1
  );
  assert(!view.fWidgets.overlays.optionsBasicPage.visible);
  assert(view.fWidgets.overlays.optionsCropPage.visible);

  // Reopening options on the Crop tab focuses the crop checkbox.
  {
    auto mc = modelTracker.edit();
    mc.activeOverlay = OverlayKind.none;
    modelTracker.commit(mc);
  }
  view.syncForTest();
  {
    auto mc = modelTracker.edit();
    mc.activeOverlay = OverlayKind.options;
    modelTracker.commit(mc);
  }
  view.syncForTest();
  assert(ui.getFocusedWidget() is view.fWidgets.overlays.optionsCropCheckbox);

  // Scale tab: fields show the derived size; odd output offers the pad.
  import yvidtrim.model : ScaleAxis;
  auto ow = view.fWidgets.overlays;
  auto scaleOpt = new OptionsModel();
  view.syncExportOptions(scaleOpt);
  assert(!ow.optionsScaleWEdit.inputEnabled);
  assert(!ow.optionsScaleWarnLabel.visible);

  scaleOpt.sourceWidth = 1920;
  scaleOpt.sourceHeight = 1080;
  view.syncExportOptions(scaleOpt);
  assert(ow.getScaleWidthTracker().getModel().text == "1920");
  assert(ow.getScaleHeightTracker().getModel().text == "1080");
  assert(ow.optionsScaleSourceLabel.components.textLabel.caption
    == "Source: 1920x1080");
  assert(!ow.optionsScalePadCheckbox.visible);

  assert(ow.optionsScaleWEdit.components.textEdit.readOnly);

  scaleOpt.scaleEnabled = true;
  scaleOpt.cropEnabled = true;
  scaleOpt.cropRect = CropRect(0, 0, 301, 151);
  view.syncExportOptions(scaleOpt);
  assert(!ow.optionsScaleWEdit.components.textEdit.readOnly);
  assert(!cropX.components.textEdit.readOnly);
  scaleOpt.setScaleDimension(ScaleAxis.w, 301);
  view.syncExportOptions(scaleOpt);
  assert(ow.optionsScaleSourceLabel.components.textLabel.caption
    == "Source: 1920x1080, crop 301x151");
  assert(ow.getScaleHeightTracker().getModel().text == "151");
  assert(ow.optionsScaleWarnLabel.visible);
  assert(ow.optionsScalePadCheckbox.visible);
  assert(!ow.optionsCropWarnLabel.visible);
  assert(!ow.optionsCropPadCheckbox.visible);

  {
    auto mc = modelTracker.edit();
    mc.optionsTab = OptionsTab.scale;
    mc.activeOverlay = OverlayKind.none;
    modelTracker.commit(mc);
  }
  view.syncForTest();
  {
    auto mc = modelTracker.edit();
    mc.activeOverlay = OverlayKind.options;
    modelTracker.commit(mc);
  }
  view.syncForTest();
  assert(ow.optionsScalePage.visible && !ow.optionsCropPage.visible);
  assert(ui.getFocusedWidget() is ow.optionsScaleCheckbox);
}

version (unittest) {
  import yvidtrim.uitree.overlays : OverlayWidgets;

  /// The parent of the tab buttons of the Options dialog.
  Widget optionsTabsContainer(UiSystem ui, ref OverlayWidgets ow) {
    import yguilib.controls.tabcontrol : TabControlWidgetView,
      tabControlWidgetViewName;
    import yguilib.widgets.widget_view : findWidgetView;

    auto tcv = findWidgetView!TabControlWidgetView(
      ui, tabControlWidgetViewName
    );
    assert(tcv !is null);
    return tcv.tabsContainer(ow.optionsTabControl);
  }
}

// Live App layout & DataSystem test for tabbed Options dialog, in the smallest
// supported window.
unittest {
  import yguilib.app : App;
  import yguilib.render.render_types : RectF;
  import yguilib.controller : DefaultController, Effects;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.tabcontrol : TabControlEvents, TabIndex;
  import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
  import yguilib.timers : invalidTimerId, TimerId, TimerMode;
  import yvidtrim.commands : registerYvidtrimCommands;

  auto app = App.makeAppWithTitleWh("opt_layout_test", 800, 480);
  auto ui = app.getUi();
  registerStandardControls(ui);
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
  app.withRootWidget(view.getRootWidget());
  view.syncForTest();

  final class CheckCtrl : DefaultController {
    this(UiSystem u) {
      assert(u !is null, "u must not be null");
      super(u);
    }
    TimerId openTid = invalidTimerId;
    TimerId switchTid = invalidTimerId;
    TimerId quitTid = invalidTimerId;
    bool tabsReadyOnFirstFrame = false;
    bool basicVisibleBeforeSwitch = false;
    RectF basicCardRect;
    RectF basicTabsRect;
    bool sizeKeptAcrossTabs = false;
    float basicCardWidth = 0.0f;
    bool encodeComboFits = false;
    bool tabStripFits = false;
    bool shortTabsNarrower = false;
    override void onPush() {
      openTid = startTimer(20, TimerMode.oneShot);
    }
    override Effects onTimer(TimerId id, float dt) {
      if (id == openTid) {
        auto m = modelTracker.edit();
        m.activeOverlay = OverlayKind.options;
        modelTracker.commit(m);
        view.syncForTest();
        switchTid = startTimer(25, TimerMode.oneShot);
      } else if (id == switchTid) {
        auto ow = view.fWidgets.overlays;
        auto tabs = optionsTabsContainer(ui, ow);
        tabsReadyOnFirstFrame = (tabs.getChildren().length == 6);
        basicVisibleBeforeSwitch =
          ow.optionsBasicPage.visible && !ow.optionsCropPage.visible;
        basicCardWidth = ow.optionsCard.rect.width;
        basicCardRect = ow.optionsCard.rect;
        basicTabsRect = tabs.rect;
        const tcEv = ui.getEvents().set!TabControlEvents();
        sendAppEvent(
          ViewAppEventBuilder(tcEv.buttonPress)
            .viewWidget(ow.optionsTabControl)
            .payload(TabIndex(4))
            .build()
        );
        quitTid = startTimer(25, TimerMode.oneShot);
      } else if (id == quitTid) {
        auto ow = view.fWidgets.overlays;
        const row = ow.optionsContainerCombo.getParent();
        const float pageW = ow.optionsEncodePage.rect.width + 0.5f;
        const vRow = ow.optionsVideoCodecCombo.getParent();
        const aRow = ow.optionsAudioCodecCombo.getParent();
        encodeComboFits = ow.optionsContainerCombo.rect.x
          + ow.optionsContainerCombo.rect.width - row.rect.x <= pageW
          && ow.optionsVideoQualityEdit.rect.x
          + ow.optionsVideoQualityEdit.rect.width - vRow.rect.x <= pageW
          && ow.optionsAudioBitrateEdit.rect.x
          + ow.optionsAudioBitrateEdit.rect.width - aRow.rect.x <= pageW;
        auto tabs = optionsTabsContainer(ui, ow);
        const vp = tabs.getParent();
        const children = tabs.getChildren();
        tabStripFits = vp.components.scrollableArea !is null
          && tabs.rect.width <= vp.rect.width + 0.5f;
        const float longestW = children[5].rect.width;
        shortTabsNarrower = children.length == 6
          && children[0].rect.width < longestW
          && children[1].rect.width < longestW
          && children[2].rect.width < longestW
          && children[4].rect.width < longestW;
        sizeKeptAcrossTabs = ow.optionsCard.rect == basicCardRect
          && tabs.rect.width == basicTabsRect.width
          && tabs.rect.height == basicTabsRect.height;
        sendAppEvent(AppEvent(AppEvent.Kind.appQuit));
      }
      return Effects();
    }
  }
  import yguilib.widgets.system : SystemPhase, WidgetSystem,
    WidgetSystemContext;

  final class FirstOpenFrameProbe : WidgetSystem {
    Widget layer;
    Widget tabs;
    bool observed = false;
    size_t firstFrameTabCount = 0;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.postLayout;
    }

    override void postLayout(ref WidgetSystemContext ctx) {
      if (!observed && layer.visible) {
        observed = true;
        firstFrameTabCount = tabs.getChildren().length;
      }
    }
  }

  auto probe = new FirstOpenFrameProbe();
  probe.layer = view.fWidgets.dialogLayer;
  probe.tabs = optionsTabsContainer(ui, view.fWidgets.overlays);
  ui.registerWidgetSystem(probe);

  auto checkCtrl = new CheckCtrl(ui);
  ui.pushController(checkCtrl);
  app.run();

  import yguilib.style : TabbedPanelStyle;

  assert(probe.observed);
  assert(probe.firstFrameTabCount == 6);
  assert(checkCtrl.tabsReadyOnFirstFrame);
  assert(checkCtrl.basicVisibleBeforeSwitch);
  const card = checkCtrl.basicCardRect;
  assert(checkCtrl.basicCardWidth >= 630.0f);
  assert(card.x >= 0.0f && card.x + card.width <= 800.0f);
  assert(card.y >= 0.0f && card.y + card.height <= 480.0f);
  assert(checkCtrl.encodeComboFits);
  assert(checkCtrl.tabStripFits);
  assert(checkCtrl.shortTabsNarrower);
  assert(checkCtrl.sizeKeptAcrossTabs);
  auto ow = view.fWidgets.overlays;
  auto tabs = optionsTabsContainer(ui, ow);
  assert(tabs.getChildren().length == 6);
  assert(tabs.getChildren()[0].components.textLabel.caption == "Basic");
  assert(tabs.getChildren()[1].components.textLabel.caption == "Crop");
  assert(tabs.getChildren()[2].components.textLabel.caption == "Scale");
  assert(tabs.getChildren()[3].components.textLabel.caption
    == "Flip/Rotate");
  assert(tabs.getChildren()[4].components.textLabel.caption == "Encode");
  assert(tabs.getChildren()[5].components.textLabel.caption
    == "Appearance/Behaviour");
  assert(tabs.getChildren()[0].components.stateLook.style.normal.bg
    == TabbedPanelStyle.init.joinedInactive.bg);
  assert(tabs.getChildren()[4].components.stateLook.style.normal.bg
    == TabbedPanelStyle.init.contentBg);
  assert(!ow.optionsBasicPage.visible);
  assert(ow.optionsEncodePage.visible);
  assert(ow.getOptionsTabs().switcherTracker.getModel().activeIndex == 4);
}

// The theme combobox follows the ThemeModel; its menu closes with its tab and
// with the dialog.
unittest {
  import yguilib.controls.combobox : ComboBoxWidgetView,
    comboBoxWidgetViewName;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.render.render_types : PointF;
  import yguilib.settings : MouseOpenAction;
  import yguilib.theme : ControlLook, ThemeKind;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget_view : findWidgetView;
  import yvidtrim.commands : registerYvidtrimCommands;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  registerYvidtrimCommands(ui);
  // The theme loaded at startup.
  ui.getTheme().setKind(ThemeKind.light);
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(ui.getEvents().registerSet!MainEvents("yvidtrim.main"));
  auto view = new MainView(vp);
  auto ow = view.fWidgets.overlays;
  auto comboView = findWidgetView!ComboBoxWidgetView(
    ui, comboBoxWidgetViewName
  );

  string shown() {
    comboView.update();
    return ow.optionsThemeCombo.components.textLabel.caption;
  }

  assert(shown() == "Light");
  ui.getTheme().setKind(ThemeKind.dark);
  view.syncForTest();
  assert(shown() == "Dark");

  string shownLook() {
    comboView.update();
    return ow.optionsControlLookCombo.components.textLabel.caption;
  }

  assert(shownLook() == "3D relief");
  ui.getTheme().setLook(ControlLook.flat);
  view.syncForTest();
  assert(shownLook() == "Flat" && shown() == "Dark");

  string shownOpenAction() {
    comboView.update();
    return ow.optionsMouseOpenActionCombo.components.textLabel.caption;
  }

  assert(shownOpenAction() == "Double-click");
  ui.getSettings().setMouseOpenAction(MouseOpenAction.singleClick);
  view.syncForTest();
  assert(shownOpenAction() == "Single-click");

  void show(OverlayKind overlay, OptionsTab tab) {
    auto m = modelTracker.edit();
    m.activeOverlay = overlay;
    m.optionsTab = tab;
    modelTracker.commit(m);
    view.syncForTest();
  }

  auto menu = comboView.findMenu(ow.optionsThemeCombo);
  void openMenu() {
    show(OverlayKind.options, OptionsTab.appearance);
    menu.open(PointF(10.0f, 10.0f));
    assert(menu.isOpen());
    // Other changes keep it open.
    show(OverlayKind.options, OptionsTab.appearance);
    assert(menu.isOpen());
  }

  openMenu();
  assert(ow.optionsAppearancePage.visible);
  assert(ui.getFocusedWidget() is ow.optionsThemeCombo);
  show(OverlayKind.options, OptionsTab.basic);
  assert(!menu.isOpen() && !ow.optionsAppearancePage.visible);
  openMenu();
  show(OverlayKind.none, OptionsTab.appearance);
  assert(!menu.isOpen());
  openMenu();
  show(OverlayKind.uiScale, OptionsTab.appearance);
  assert(!menu.isOpen());

  auto lookMenu = comboView.findMenu(ow.optionsControlLookCombo);
  auto openActionMenu = comboView.findMenu(ow.optionsMouseOpenActionCombo);
  foreach (m; [lookMenu, openActionMenu]) {
    foreach (tab; [OptionsTab.basic, OptionsTab.appearance]) {
      show(OverlayKind.options, OptionsTab.appearance);
      m.open(PointF(10.0f, 10.0f));
      assert(m.isOpen());
      show(
        tab == OptionsTab.basic ? OverlayKind.options : OverlayKind.none, tab
      );
      assert(!m.isOpen());
    }
  }
}

// The jump card is sized by its content, so nothing is cut off.
unittest {
  import yguilib.app : App;
  import yguilib.controller : DefaultController, Effects;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.events.app_event : AppEvent;
  import yguilib.timers : invalidTimerId, TimerId, TimerMode;
  import yvidtrim.commands : registerYvidtrimCommands;

  auto app = App.makeAppWithTitleWh("jump_layout_test", 800, 480);
  auto ui = app.getUi();
  registerStandardControls(ui);
  registerYvidtrimCommands(ui);
  auto modelTracker = ModelTracker!MainModel(new MainModel());
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(ui.getEvents().registerSet!MainEvents("yvidtrim.main"));
  auto view = new MainView(vp);
  app.withRootWidget(view.getRootWidget());
  view.syncForTest();

  final class CheckCtrl : DefaultController {
    this(UiSystem u) {
      assert(u !is null, "u must not be null");
      super(u);
    }
    TimerId openTid = invalidTimerId;
    TimerId checkTid = invalidTimerId;
    bool contentFits = false;
    override void onPush() {
      openTid = startTimer(20, TimerMode.oneShot);
    }
    override Effects onTimer(TimerId id, float dt) {
      if (id == openTid) {
        auto m = modelTracker.edit();
        m.activeOverlay = OverlayKind.jumpTo;
        modelTracker.commit(m);
        view.syncForTest();
        checkTid = startTimer(25, TimerMode.oneShot);
      } else if (id == checkTid) {
        auto card = view.fWidgets.overlays.jumpCard;
        const last = card.getChildren()[$ - 1];
        contentFits = last.rect.height > 0.0f && last.rect.y
          + last.rect.height <= card.rect.y + card.rect.height + 0.5f;
        sendAppEvent(AppEvent(AppEvent.Kind.appQuit));
      }
      return Effects();
    }
  }

  auto checkCtrl = new CheckCtrl(ui);
  ui.pushController(checkCtrl);
  app.run();
  assert(checkCtrl.contentFits);
}

// The timecode button's fixed width holds its widest usual texts.
unittest {
  import std.array : replace;
  import std.format : format;
  import yguilib.render.font : Font;
  import yvidtrim.uitree.theme : TransportStyle;

  enum fontData = import("yguilib/fonts/GoogleSansCode-Regular.ttf");
  const TransportStyle style = TransportStyle.init;
  Font font = Font.fromMemory(
    cast(const(void)[]) fontData, style.timecodeFontSize, 1.0f
  );
  scope(exit) font.destroy();

  void checkFits(string frame, double speed) {
    const string text = formatTimecodeLine(0, 0, 33_333, 0, speed)
      .replace("frame 0 ", "frame " ~ frame ~ " ");
    const float needed =
      font.measureText(text).x + 2.0f * style.timecodePaddingX;
    assert(
      style.timecodeWidth >= needed,
      format("'%s' needs %s px", text, needed)
    );
  }
  checkFits("000000", -0.5);
  checkFits("0000000", -32.0);
}

// The UI scale dialog sits in the top-left corner and fits an 800x480 window
// at 400% scale (200x120 logical units).
unittest {
  import yguilib.app : App;
  import yguilib.controller : DefaultController, Effects;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.events.app_event : AppEvent;
  import yguilib.timers : TimerId, TimerMode;
  import yguilib.utils.uiscale : UiScaleControllerBuilder;
  import yvidtrim.commands : registerYvidtrimCommands;

  auto app = App.makeAppWithTitleWh("uiscale_test", 800, 480);
  scope (exit) destroy(app);
  auto ui = app.getUi();
  registerStandardControls(ui);
  registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto model = new MainModel();
  model.activeOverlay = OverlayKind.uiScale;
  auto modelTracker = ModelTracker!MainModel(model);
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  MainViewParams vp;
  vp.withUi(ui)
    .withModelTracker(modelTracker)
    .withScrollbarTracker(sbTracker)
    .withEvents(events);
  auto view = new MainView(vp);
  app.withRootWidget(view.getRootWidget());
  auto scale = UiScaleControllerBuilder.make(ui)
    .withInitialPercent(400)
    .build();

  final class QuitCtrl : DefaultController {
    this(UiSystem u) {
      assert(u !is null, "u must not be null");
      super(u);
    }
    override void onPush() {
      startTimer(30, TimerMode.oneShot);
    }
    override Effects onTimer(TimerId id, float dt) {
      sendAppEvent(AppEvent(AppEvent.Kind.appQuit));
      return Effects();
    }
  }
  ui.pushController(new QuitCtrl(ui));
  ui.pushController(scale);
  view.syncForTest();
  app.run();

  const ow = view.fWidgets.overlays;
  const card = ow.uiScaleCard.rect;
  assert(card.x == 0 && card.y == 0);
  assert(card.width <= 200 && card.height <= 120);
  foreach (btn; [ow.uiScaleDownBtn, ow.uiScaleUpBtn, ow.uiScaleCancelBtn,
      ow.uiScaleConfirmBtn, ow.uiScaleEdit]) {
    assert(btn.rect.width > 0 && btn.rect.height > 0);
    assert(btn.rect.x >= 0 && btn.rect.x + btn.rect.width <= card.width);
    assert(btn.rect.y >= 0 && btn.rect.y + btn.rect.height <= card.height);
  }
}

// Every widget change made by update() is marked with Widget.update.
unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.update_checker : UpdateChecker;
  import yvidtrim.commands : registerYvidtrimCommands;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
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
  view.syncForTest();

  auto checker = new UpdateChecker();
  void checkEdit(void delegate(MainModel) change) {
    checker.settle(view.getRootWidget());
    auto m = modelTracker.edit();
    change(m);
    modelTracker.commit(m);
    view.syncForTest();
    checker.assertNoneMissed(view.getRootWidget());
  }

  checkEdit((MainModel m) {
    m.hasVideo = true;
    m.filename = "clip.mp4";
    m.durationUs = 10_000_000;
    m.frameDurationUs = 40_000;
  });
  checkEdit((MainModel m) {
    m.playing = true;
    m.speed = 2.0;
    m.loopEnabled = true;
    m.muted = true;
    m.fullscreen = true;
    m.positionUs = 1_040_000;
    m.markInUs = 1_000_000;
    m.markOutUs = 6_000_000;
  });
  checkEdit((MainModel m) {
    m.seekBusy = true;
  });
  foreach (mode; [ViewportUiMode.videoOnly, ViewportUiMode.videoTimeTopLeft,
      ViewportUiMode.videoTimeBottomRight, ViewportUiMode.full]) {
    checkEdit((MainModel m) {
      m.viewportUiMode = mode;
    });
  }
  foreach (kind; [OverlayKind.tutorial, OverlayKind.none]) {
    checkEdit((MainModel m) {
      m.viewportUiMode = ViewportUiMode.videoOnly;
      m.activeOverlay = kind;
    });
  }
  foreach (page; [1, 2, 0]) {
    checkEdit((MainModel m) {
      m.activeOverlay = OverlayKind.tutorial;
      m.tutorialPage = page;
    });
  }
}

// Every widget of the main window follows the theme, except those over the
// video, which stay dark. (Export log rows: see the test in overlays.d.)
unittest {
  import std.algorithm.iteration : map;
  import std.algorithm.sorting : sort;
  import std.array : array, join;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.test_fixture : fixedColorWidgets;
  import yvidtrim.commands : registerYvidtrimCommands;

  static immutable string[] allowed = [
    "busyIndicator", "cropApplyButton", "cropCancelButton", "cropHintLabel",
    "cropHintPopup", "hudBadge", "noVideoLabel", "videoTimecodeOverlay",
    "videoViewport",
  ];
  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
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

  void check() {
    view.syncForTest();
    auto names = fixedColorWidgets(view.getRootWidget())
      .map!(w => w.name).array;
    names.sort();
    assert(names == allowed, names.join(", "));
  }

  check();
  // The states in which the view changes the look of its widgets.
  auto m = modelTracker.edit();
  m.hasVideo = true;
  m.playing = true;
  m.muted = true;
  m.loopEnabled = true;
  m.seekBusy = true;
  m.cropSelectionActive = true;
  m.jumpError = "bad";
  modelTracker.commit(m);
  check();
}
