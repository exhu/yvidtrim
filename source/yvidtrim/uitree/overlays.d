/**
 * Declarative modal dialog widget trees for Help (`?`), Media Info
 * (`Ctrl+Alt+I`), Jump, Options, UI scale adjustment and Export Output &
 * Progress (`Ctrl+Enter`),
 * built as dialog cards on the shared dialog layer
 * (`UiSystem.getDialogLayer()`).
 */
module yvidtrim.uitree.overlays;

import std.string : leftJustify;
import std.traits : EnumMembers;
import std.typecons : Nullable;
import yguilib.commands.registry : CommandDef;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.options : ActivationOptions, ControlOptions,
  SizeOptions;
import yguilib.controls.checkbox : CheckboxBuilder;
import yguilib.controls.checkbox_model : CheckboxStateModel;
import yguilib.controls.combobox : ComboBoxBuilder, ComboBoxModel;
import yguilib.controls.dialog : DialogCardBuilder, DialogHeaderBuilder,
  TextDialogBuilder, TextDialogWidgets;
import yguilib.controls.resize_grip : ResizeGripBuilder,
  resizeGripWidgetViewName;
import yguilib.controls.scrollable_textbox : ScrollableTextBoxBuilder,
  ScrollableTextBoxMenuLayerBuilder, ScrollableTextBoxModel;
import yguilib.controls.tabbed_panel : TabbedPanel, TabbedPanelBuilder;
import yguilib.controls.text_input : TextInputBuilder;
import yguilib.events.event_id : EventId, nullEventId;
import yguilib.model : ModelTracker;
import yguilib.render.renderer : Renderer;
import yguilib.render.canvas : Canvas;
import yguilib.render.path2d : Path2d;
import yguilib.render.canvas_types : FillStyle;
import yguilib.render.render_types : RectF, ReliefFill;
import yguilib.settings : MouseOpenAction;
import yguilib.style : DialogStyle, reliefSunken, ScrollableTextBoxStyle,
  TabbedPanelStyle;
import yguilib.theme : ColorRole, ControlLook, ThemeColor, ThemeKind,
  ThemeModel;
import yguilib.uisystem : UiSystem;
import yguilib.utils.uiscale : UiScaleCommands;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.widget_sync : updateCaption;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.input_comp : AccessKey;
import yguilib.widgets.text_edit_comp : TextEditModel;
import yguilib.widgets.layout_comp : AlignItems, Anchor, Dimension,
  FlexDirection, Insets, JustifyContent, SizingMode;
import yvidtrim.commands : YvidtrimCommands;
import yvidtrim.reencode : AudioCodec, audioCodecsForContainer,
  captionFromAudioCodec, captionFromProresProfile, captionFromVideoCodec,
  defaultAudioCodec, defaultVideoCodec, extensionFromContainer, ProresProfile,
  ReencodeContainer, RotateAngle, VideoCodec, videoCodecsForContainer;
import yvidtrim.uitree.tutorial : buildTutorial, TutorialEvents,
  TutorialWidgets;
import yvidtrim.version_info : yvidtrimAboutText;

/**
 * Complete keyboard shortcuts and mouse controls text for the Help popup.
 * The shortcut column of command lines comes from the key bindings of the
 * registered YvidtrimCommands of ui.
 */
string helpShortcutsText(UiSystem ui) {
  assert(ui !is null, "UiSystem must not be null");
  auto reg = ui.getCommands();
  const c = reg.getEventRegistry().set!YvidtrimCommands();
  const scale = reg.getEventRegistry().set!UiScaleCommands();

  string keys(CommandDef cmd) {
    return reg.shortcutText(cmd.id);
  }

  // A shortcut too long for the column puts its description on the next line.
  string row(string shortcut, string description) {
    enum size_t column = 17;
    const string head = shortcut.length < column
      ? shortcut.leftJustify(column)
      : shortcut ~ "\n" ~ "".leftJustify(column + 2);
    return "  " ~ head ~ description ~ "\n";
  }

  string line(CommandDef cmd, string description) {
    return row(keys(cmd), description);
  }

  const string k = keys(c.shuttleK);
  const string j = keys(c.shuttleJ);
  const string l = keys(c.shuttleL);
  const string shuttleCombos = k.length == 0 || j.length == 0 || l.length == 0
    ? ""
    : row(k ~ " + tap " ~ j ~ " / " ~ l, "Step backward / forward 1 frame")
      ~ row(k ~ " + hold " ~ j ~ " / " ~ l,
        "Slow reverse (-0.5x) / slow forward (+0.5x)");

  return
    "PLAYBACK & J-K-L SHUTTLE\n"
    ~ line(c.playPause, "Play / Pause (1x <-> 0x)")
    ~ line(c.shuttleJ, "Shuttle backward (-1x, -2x, -4x, -8x, -16x, -32x)")
    ~ line(c.shuttleK, "Stop / Pause shuttle (0x)")
    ~ line(c.shuttleL, "Shuttle forward (+1x, +2x, +4x, +8x, +16x, +32x)")
    ~ shuttleCombos
    ~ "\n"
    ~ "STEPPING & NAVIGATION\n"
    ~ line(c.stepFrameBack, "Step backward 1 frame")
    ~ line(c.stepFrameFwd, "Step forward 1 frame")
    ~ line(c.stepSecondBack, "Step backward 1 second")
    ~ line(c.stepSecondFwd, "Step forward 1 second")
    ~ line(c.jumpStart, "Jump to start (0)")
    ~ line(c.jumpEnd, "Jump to end of media")
    ~ line(c.jumpTo, "Jump to timecode (s, m:s, h:m:s) or frame (f25)")
    ~ "\n"
    ~ "MARKS & LOOPING\n"
    ~ line(c.markIn, "Set Mark In (auto-swaps if In > Out)")
    ~ line(c.markOut, "Set Mark Out (auto-swaps if In > Out)")
    ~ line(c.jumpMarkIn, "Jump playhead to Mark In")
    ~ line(c.jumpMarkOut, "Jump playhead to Mark Out")
    ~ line(c.toggleLoop, "Toggle Loop between Mark In and Mark Out")
    ~ line(c.resetMarks, "Reset Mark In and Out to the start and end")
    ~ "\n"
    ~ "VIEW, AUDIO & WINDOW\n"
    ~ line(c.mute, "Toggle audio mute")
    ~ line(c.fullscreen, "Toggle fullscreen window")
    ~ line(c.viewMode, "Cycle viewport UI (full / video / timecode); tap video")
    ~ line(c.preview, "Full preview of the export (crop, rotate, flip, scale)")
    ~ line(c.zoomActual, "Zoom to 100% (one video pixel per screen pixel)")
    ~ line(c.zoomFit, "Zoom to fit the window")
    ~ line(c.zoomIn, "Zoom in")
    ~ line(c.zoomOut, "Zoom out")
    ~ line(scale.up, "Enlarge the UI")
    ~ line(scale.down, "Shrink the UI")
    ~ line(scale.reset, "Reset the UI scale to 100%")
    ~ "\n"
    ~ "EXPORT, INFO & OVERLAYS\n"
    ~ line(c.dumpPlan, "Dump ffmpeg export commands to stdout")
    ~ line(c.exportCut, "Dump commands to stdout and run the export")
    ~ line(c.openFile, "Open a video file")
    ~ line(c.saveFrame, "Save the displayed frame as PNG (crop, scale)")
    ~ line(c.options, "Open Export Options popup")
    ~ line(c.scaleOptions, "Enable Scale and edit the output width")
    ~ line(c.cropSelect, "Select crop area on the video")
    ~ line(c.info, "Open Media Information popup")
    ~ line(c.help, "Open Keyboard Shortcuts Help popup")
    ~ line(c.escape, "Close popup, or exit fullscreen when none is open")
    ~ line(c.quit, "Quit (dumps unexported changed marks on exit)")
    ~ "\n"
    ~ "TUTORIAL\n"
    ~ "  Show tutorial    Button above: labels the controls of the window\n"
    ~ "  Click / Space    Next page (also Enter, Right); the last one closes\n"
    ~ "  Left             Previous page (also Backspace)\n"
    ~ "  Esc              Close the tutorial\n"
    ~ "\n"
    ~ "KEYBOARD FOCUS (popups only)\n"
    ~ "  Tab / Shift+Tab  Focus next / previous popup control\n"
    ~ "  F6 / Shift+F6    Focus next / previous popup area\n"
    ~ "  Enter / Space    Press the focused popup button\n"
    ~ "  Enter            Press the default popup button (OK, Confirm)\n"
    ~ "  Alt + letter     Press or focus a control; hold Alt to show letters\n"
    ~ "\n"
    ~ "MOUSE CONTROLS\n"
    ~ "  Video wheel      Zoom at the pointer (also two-finger pinch)\n"
    ~ "  Video drag       Pan a zoomed video (left or middle button)\n"
    ~ "  Timeline bar     Click or drag thumb to seek; arrows step 1 frame\n"
    ~ "  Transport bar    Transport, marks, loop, mute, full, Info, ? buttons\n"
    ~ "  Hover hints      Hover buttons or truncated filename for tooltips\n"
    ~ "  Popups           Scroll: j/k, Up/Down, PgUp/PgDn, Ctrl+Home/End,\n"
    ~ "                   wheel, or scrollbar; click backdrop/Close\n"
    ~ "  Popup text       Drag to select; Ctrl+A, Ctrl+C or right click"
    ~ "\n\n" ~ yvidtrimAboutText();
}

/// Mutable normalized `[0.0 .. 1.0]` export progress state for `CustomDraw`.
final class ExportProgressState {
  double progress = 0.0;
  bool active;
  bool failed;
  bool cancelled;
}

/// References to the modal dialog cards and interactive sub-widgets.
struct OverlayWidgets {
  Widget helpCard;
  Widget helpTextBox;

  Widget infoCard;
  Widget infoTextBox;

  Widget jumpCard;
  Widget jumpEdit;
  Widget jumpErrorLabel;
  Widget jumpCancelBtn;
  Widget jumpOkBtn;

  Widget optionsCard;
  Widget optionsTabControl;
  Widget optionsPageSwitcher;
  Widget optionsBasicPage;
  Widget optionsCropPage;
  Widget optionsKeepAudioCheckbox;
  Widget optionsExportDumpsCheckbox;
  Widget optionsReencodeCheckbox;
  Widget optionsUseOutputDirCheckbox;
  Widget optionsOutputDirEdit;
  Widget optionsOutputDirBrowseBtn;
  Widget optionsUiScaleLabel;
  Widget optionsUiScaleAdjustBtn;
  Widget optionsContainerCombo;
  Widget optionsCropCheckbox;
  Widget optionsCropSelectBtn;
  Widget optionsCropXEdit;
  Widget optionsCropYEdit;
  Widget optionsCropWEdit;
  Widget optionsCropHEdit;
  Widget optionsCropWarnLabel;
  Widget optionsCropPadCheckbox;
  Widget optionsScalePage;
  Widget optionsScaleCheckbox;
  Widget optionsScaleWEdit;
  Widget optionsScaleHEdit;
  Widget optionsScaleSourceLabel;
  Widget optionsScaleAspectCheckbox;
  Widget optionsScaleWarnLabel;
  Widget optionsScalePadCheckbox;
  Widget optionsRotatePage;
  Widget optionsFlipHorizontalCheckbox;
  Widget optionsFlipVerticalCheckbox;
  Widget optionsRotateCheckbox;
  Widget optionsRotateCombo;
  Widget optionsEncodePage;
  Widget optionsVideoCodecCheckbox;
  Widget optionsVideoCodecCombo;
  Widget optionsVideoQualityLabel;
  Widget optionsVideoQualityEdit;
  Widget optionsProresProfileLabel;
  Widget optionsProresProfileCombo;
  Widget optionsAudioCodecCheckbox;
  Widget optionsAudioCodecCombo;
  Widget optionsAudioBitrateLabel;
  Widget optionsAudioBitrateEdit;
  Widget optionsCopyAudioCheckbox;
  Widget optionsAppearancePage;
  Widget optionsThemeCombo;
  Widget optionsControlLookCombo;
  Widget optionsMouseOpenActionCombo;

  Widget exportCard;
  Widget exportTitleLabel;
  Widget exportStepLabel;
  Widget exportLogBox;
  Widget exportProgressBar;
  ExportProgressState exportProgressState;
  Widget exportProgressLabel;
  Widget exportActionButton;

  Widget uiScaleCard;
  Widget uiScaleDownBtn;
  Widget uiScaleUpBtn;
  Widget uiScaleEdit;
  Widget uiScaleCancelBtn;
  Widget uiScaleConfirmBtn;

  TutorialWidgets tutorial;

  /// Tracked Help text box model (initialized by `buildOverlays`).
  ref ModelTracker!ScrollableTextBoxModel getHelpTextBoxTracker() return {
    return fHelpTextBoxTracker.get;
  }

  /// Tracked Info text box model (initialized by `buildOverlays`).
  ref ModelTracker!ScrollableTextBoxModel getInfoTextBoxTracker() return {
    return fInfoTextBoxTracker.get;
  }

  /// Tracked jump-to-timecode edit model (initialized by `buildOverlays`).
  ref ModelTracker!TextEditModel getJumpEditTracker() return {
    return fJumpEditTracker.get;
  }

  /// Tracked Export log text model (initialized by `buildOverlays`).
  ref ModelTracker!ScrollableTextBoxModel getExportLogTracker() return {
    return fExportLogTracker.get;
  }

  /// Tracked container combobox model (initialized by `buildOverlays`);
  /// items follow the `ReencodeContainer` members.
  ref ModelTracker!ComboBoxModel getContainerTracker() return {
    return fContainerTracker.get;
  }

  /// Tracked video codec combobox model (initialized by `buildOverlays`).
  ref ModelTracker!ComboBoxModel getVideoCodecTracker() return {
    return fVideoCodecTracker.get;
  }

  /// Tracked ProRes profile combobox model (initialized by `buildOverlays`).
  ref ModelTracker!ComboBoxModel getProresProfileTracker() return {
    return fProresProfileTracker.get;
  }

  /// Tracked audio codec combobox model (initialized by `buildOverlays`).
  ref ModelTracker!ComboBoxModel getAudioCodecTracker() return {
    return fAudioCodecTracker.get;
  }

  /// Tracked video quality (CRF) edit model (initialized by `buildOverlays`).
  ref ModelTracker!TextEditModel getVideoQualityTracker() return {
    return fVideoQualityTracker.get;
  }

  /// Tracked audio bitrate edit model (initialized by `buildOverlays`).
  ref ModelTracker!TextEditModel getAudioBitrateTracker() return {
    return fAudioBitrateTracker.get;
  }

  /// Tracked rotation combobox model (initialized by `buildOverlays`);
  /// items follow the `RotateAngle` members.
  ref ModelTracker!ComboBoxModel getRotateAngleTracker() return {
    return fRotateTracker.get;
  }

  /// Tracked theme combobox model (initialized by `buildOverlays`);
  /// items follow the `ThemeKind` members.
  ref ModelTracker!ComboBoxModel getThemeTracker() return {
    return fThemeTracker.get;
  }

  /// Tracked control look combobox model (initialized by `buildOverlays`);
  /// items follow the `ControlLook` members.
  ref ModelTracker!ComboBoxModel getControlLookTracker() return {
    return fControlLookTracker.get;
  }

  /// Tracked mouse open action combobox model (initialized by
  /// `buildOverlays`); items follow the `MouseOpenAction` members.
  ref ModelTracker!ComboBoxModel getMouseOpenActionTracker() return {
    return fMouseOpenActionTracker.get;
  }

  /// Tracked crop X edit model (initialized by `buildOverlays`).
  ref ModelTracker!TextEditModel getCropLeftTracker() return {
    return fCropXEditTracker.get;
  }

  /// Tracked crop Y edit model (initialized by `buildOverlays`).
  ref ModelTracker!TextEditModel getCropTopTracker() return {
    return fCropYEditTracker.get;
  }

  /// Tracked crop W edit model (initialized by `buildOverlays`).
  ref ModelTracker!TextEditModel getCropWidthTracker() return {
    return fCropWEditTracker.get;
  }

  /// Tracked crop H edit model (initialized by `buildOverlays`).
  ref ModelTracker!TextEditModel getCropHeightTracker() return {
    return fCropHEditTracker.get;
  }

  /// Tracked scale W edit model (initialized by `buildOverlays`).
  ref ModelTracker!TextEditModel getScaleWidthTracker() return {
    return fScaleWEditTracker.get;
  }

  /// Tracked scale H edit model (initialized by `buildOverlays`).
  ref ModelTracker!TextEditModel getScaleHeightTracker() return {
    return fScaleHEditTracker.get;
  }

  /// Tracked UI scale edit model (initialized by `buildOverlays`).
  ref ModelTracker!TextEditModel getUiScaleTracker() return {
    return fUiScaleEditTracker.get;
  }

  /// Tracked output directory edit model (initialized by `buildOverlays`).
  ref ModelTracker!TextEditModel getOutputDirTracker() return {
    return fOutputDirTracker.get;
  }

  /// Model of the "Always use specified output directory" checkbox.
  CheckboxStateModel getUseOutputDirModel() {
    return fUseOutputDirModel;
  }

  /// Options dialog tabbed panel (initialized by `buildOverlays`).
  ref TabbedPanel getOptionsTabs() return {
    return fOptionsTabs.get;
  }

private:
  Nullable!TabbedPanel fOptionsTabs;
  Nullable!(ModelTracker!ComboBoxModel) fContainerTracker;
  Nullable!(ModelTracker!ComboBoxModel) fVideoCodecTracker;
  Nullable!(ModelTracker!ComboBoxModel) fProresProfileTracker;
  Nullable!(ModelTracker!ComboBoxModel) fAudioCodecTracker;
  Nullable!(ModelTracker!TextEditModel) fVideoQualityTracker;
  Nullable!(ModelTracker!TextEditModel) fAudioBitrateTracker;
  Nullable!(ModelTracker!ComboBoxModel) fRotateTracker;
  Nullable!(ModelTracker!ComboBoxModel) fThemeTracker;
  Nullable!(ModelTracker!ComboBoxModel) fControlLookTracker;
  Nullable!(ModelTracker!ComboBoxModel) fMouseOpenActionTracker;
  Nullable!(ModelTracker!ScrollableTextBoxModel) fHelpTextBoxTracker;
  Nullable!(ModelTracker!ScrollableTextBoxModel) fInfoTextBoxTracker;
  Nullable!(ModelTracker!TextEditModel) fJumpEditTracker;
  Nullable!(ModelTracker!ScrollableTextBoxModel) fExportLogTracker;
  Nullable!(ModelTracker!TextEditModel) fCropXEditTracker;
  Nullable!(ModelTracker!TextEditModel) fCropYEditTracker;
  Nullable!(ModelTracker!TextEditModel) fCropWEditTracker;
  Nullable!(ModelTracker!TextEditModel) fCropHEditTracker;
  Nullable!(ModelTracker!TextEditModel) fScaleWEditTracker;
  Nullable!(ModelTracker!TextEditModel) fScaleHEditTracker;
  Nullable!(ModelTracker!TextEditModel) fUiScaleEditTracker;
  Nullable!(ModelTracker!TextEditModel) fOutputDirTracker;
  CheckboxStateModel fUseOutputDirModel;
}

/// Event ids wired into the modal overlay cards.
struct OverlayEvents {
  EventId close;
  EventId tutorialStart;
  EventId tutorialNext;
  EventId tutorialPrev;
  EventId jumpEdited;
  EventId jumpConfirm;
  EventId exportAction;
  EventId cropXEdited;
  EventId cropYEdited;
  EventId cropWEdited;
  EventId cropHEdited;
  EventId scaleWEdited;
  EventId scaleHEdited;
  EventId uiScaleEdited;
  EventId uiScaleAdjust;
  EventId uiScaleDown;
  EventId uiScaleUp;
  EventId uiScaleCancel;
  EventId uiScaleConfirm;
  EventId optionsTabSwitch;
  EventId videoCodecChanged;
  EventId proresProfileChanged;
  EventId audioCodecChanged;
  EventId videoQualityEdited;
  EventId audioBitrateEdited;
  EventId rotateAngleChanged;
  EventId themeChanged;
  EventId controlLookChanged;
  EventId mouseOpenActionChanged;
  EventId useOutputDirToggle;
  EventId outputDirEdited;
  EventId outputDirBrowse;
}

/**
 * Builds the hidden modal dialog cards (`helpCard`, `infoCard`,
 * `jumpCard`, `optionsCard`, `exportCard`, `uiScaleCard`, `tutorial.card`)
 * under the shared dialog layer `ui.getDialogLayer()`, which must exist (see
 * `yguilib.controls.ui_layers`). Show them with `showDialog`.
 */
OverlayWidgets buildOverlays(UiSystem ui, in OverlayEvents events) {
  assert(ui !is null, "UiSystem must not be null");
  Widget layer = ui.getDialogLayer();
  assert(layer !is null, "dialog layer must exist before the overlays");

  OverlayWidgets ow;
  buildHelpOverlay(ui, layer, events, ow);
  buildInfoOverlay(ui, layer, events.close, ow);
  buildJumpOverlay(ui, layer, events, ow);
  buildOptionsOverlay(ui, layer, events, ow);
  buildExportOverlay(
    ui, layer, events.exportAction, ow
  );
  if (ui.getPopupMenuLayer() !is null) {
    ScrollableTextBoxMenuLayerBuilder().build(ui);
  }
  buildUiScaleOverlay(ui, layer, events, ow);
  ow.tutorial = buildTutorial(ui, layer, TutorialEvents(
    events.tutorialNext, events.tutorialPrev, events.close
  ));
  return ow;
}

private:

void buildHelpOverlay(
  UiSystem ui,
  Widget layer,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  auto tracker = ModelTracker!ScrollableTextBoxModel(
    ScrollableTextBoxModel.withText(helpShortcutsText(ui))
  );
  ow.fHelpTextBoxTracker = ModelTracker!ScrollableTextBoxModel.from(tracker);
  TextDialogBuilder tdb;
  TextDialogWidgets dw = tdb.namePrefix("help")
    .title("Keyboard Shortcuts")
    .size(640.0f, 480.0f)
    .closeEvent(events.close)
    .headerButton("Show tutorial", events.tutorialStart)
    .modelTracker(ow.getHelpTextBoxTracker())
    .build(ui, layer);
  ow.helpCard = dw.card;
  ow.helpTextBox = dw.textBox;
}

void buildInfoOverlay(
  UiSystem ui,
  Widget layer,
  EventId closeEvent,
  ref OverlayWidgets ow
) {
  auto tracker = ModelTracker!ScrollableTextBoxModel(
    ScrollableTextBoxModel.withText("")
  );
  ow.fInfoTextBoxTracker = ModelTracker!ScrollableTextBoxModel.from(tracker);
  TextDialogBuilder tdb;
  TextDialogWidgets dw = tdb.namePrefix("info")
    .title("Media Information")
    .size(640.0f, 460.0f)
    .closeEvent(closeEvent)
    .modelTracker(ow.getInfoTextBoxTracker())
    .build(ui, layer);
  ow.infoCard = dw.card;
  ow.infoTextBox = dw.textBox;
}

/// Height of the jump-to-timecode input field.
enum float jumpEditHeight = 32.0f;
/// Width of the jump card; its height follows the content.
enum float jumpCardWidth = 420.0f;
/// Content width of the jump card.
enum float jumpInnerWidth = jumpCardWidth -
  2.0f * DialogStyle.init.cardPadding;
/// Height of the red rejection note under the jump field.
enum float jumpErrorHeight = 18.0f;
/// Colour of the rejection note under the jump field.
enum jumpErrorColor = ThemeColor.fromRole(ColorRole.danger);
/// Initial height of the input format hint, before layout.
enum float jumpHintHeight = 18.0f;
/// Colour of the input format hint.
enum jumpHintColor = ThemeColor.fromRole(ColorRole.textMuted);
/// Size of the buttons of the jump card and the gap between them.
enum float jumpButtonWidth = 84.0f;
enum float jumpButtonHeight = 28.0f;
enum float jumpButtonGap = 8.0f;

void buildJumpOverlay(
  UiSystem ui,
  Widget layer,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  DialogCardBuilder cb;
  ow.jumpCard = cb.name("jumpCard")
    .autoSize(jumpCardWidth)
    .build(ui, layer);
  DialogHeaderBuilder hb;
  hb.name("jumpHeader")
    .title("Jump to timecode")
    .closeEvent(nullEventId)
    .build(ui, ow.jumpCard);

  auto jumpModel = new TextEditModel();
  ui.getModelStore().registerForWidget(ow.jumpCard, jumpModel);
  auto tracker = ModelTracker!TextEditModel(jumpModel);
  ow.fJumpEditTracker = ModelTracker!TextEditModel.from(tracker);
  TextInputBuilder eb;
  ow.jumpEdit = eb.name("jumpEdit")
    .tracker(ow.getJumpEditTracker())
    .editedEvent(events.jumpEdited)
    .contextMenu(false)
    .sizing(SizeOptions().withFractionWidth(1.0f))
    .build(ui, ow.jumpCard, RectF(0, 0, jumpInnerWidth, jumpEditHeight));

  WidgetBuilder.make(ui)
    .parent(ow.jumpCard)
    .name("jumpHintLabel")
    .rect(RectF(0, 0, jumpInnerWidth, jumpHintHeight))
    .fractionWidth(1.0f)
    .autoHeight()
    .text("Or enter a frame number as f25 (first frame is f0)")
    .textColor(jumpHintColor)
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .multiline(true)
    .build();

  ow.jumpErrorLabel = WidgetBuilder.make(ui)
    .parent(ow.jumpCard)
    .name("jumpErrorLabel")
    .rect(RectF(0, 0, jumpInnerWidth, jumpErrorHeight))
    .fractionWidth(1.0f)
    .fixedHeight(jumpErrorHeight)
    .text("")
    .textColor(jumpErrorColor)
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .ellipsis(true)
    .build();
  buildJumpButtons(ui, events, ow);
}

/// Builds the right-aligned `[Cancel] [OK]` row of the jump card.
void buildJumpButtons(
  UiSystem ui,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  auto row = WidgetBuilder.make(ui)
    .parent(ow.jumpCard)
    .name("jumpButtonRow")
    .rect(RectF(0, 0, jumpInnerWidth, jumpButtonHeight))
    .fractionWidth(1.0f)
    .fixedHeight(jumpButtonHeight)
    .flexRow()
    .gap(jumpButtonGap)
    .justify(JustifyContent.end)
    .alignItems(AlignItems.center)
    .build();

  Widget makeButton(
    string name, string caption, char key, EventId id, bool isDefault
  ) {
    ButtonBuilder btn;
    return btn.name(name)
      .text(caption)
      .sizing(SizeOptions.fixed(jumpButtonWidth, jumpButtonHeight))
      .radius(4.0f)
      .padding(4.0f, 10.0f)
      .fontSize(12.5f)
      .activation(ActivationOptions.fromAction(id))
      .accessKey(key)
      .defaultButton(isDefault)
      .build(ui, row, RectF(0, 0, jumpButtonWidth, jumpButtonHeight));
  }
  ow.jumpCancelBtn =
    makeButton("jumpCancelBtn", "Cancel", 'c', events.close, false);
  ow.jumpOkBtn =
    makeButton("jumpOkBtn", "OK", 'o', events.jumpConfirm, true);
}

/// Captions of the Options tabs, in the order of `OptionsTab`.
immutable string[] optionsTabNames = [
  "Basic", "Crop", "Scale", "Flip/Rotate", "Encode", "Appearance/Behaviour",
];
/// Minimum width of the Options dialog card (must fit in a window 800 wide);
/// wider content grows it, and `TabControl` scrolls horizontally when the tab
/// buttons exceed this width.
enum float optionsCardMinWidth = 682.0f;
/// Initial width of the Options dialog rows, before layout.
enum float optionsInnerWidth = optionsCardMinWidth -
  2.0f * DialogStyle.init.cardPadding;
/// Minimum width of the container combobox.
enum float containerComboWidth = 90.0f;
/// Height of an Options page row.
enum float optionsRowHeight = 30.0f;
/// Gap between the controls of an Options page row.
enum float optionsRowGap = 8.0f;

/// Height of each crop or scale input field.
enum float numberFieldHeight = 28.0f;
/// Width of each crop or scale input field.
enum float numberFieldWidth = 60.0f;
/// Colour of the odd/tiny dimensions warning labels.
enum sizeWarnColor = ThemeColor.fromRole(ColorRole.warning);

/**
 * Builds a captioned numeric input; `namePrefix` starts its widget names.
 * Alt+`accessKey` focuses it.
 */
Widget buildNumberField(
  UiSystem ui,
  Widget row,
  string namePrefix,
  string labelText,
  char accessKey,
  EventId editedEvent,
  ref Nullable!(ModelTracker!TextEditModel) trackerSlot
) {
  auto label = WidgetBuilder.make(ui)
    .parent(row)
    .name(namePrefix ~ "Label")
    .rect(RectF(0, 0, 14, 20))
    .autoSize()
    .text(labelText)
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .build();

  auto fieldModel = new TextEditModel();
  ui.getModelStore().registerForWidget(row, fieldModel);
  auto tracker = ModelTracker!TextEditModel(fieldModel);
  trackerSlot = ModelTracker!TextEditModel.from(tracker);
  TextInputBuilder eb;
  Widget edit = eb.name(namePrefix ~ "Edit")
    .tracker(trackerSlot.get())
    .editedEvent(editedEvent)
    .contextMenu(false)
    .build(ui, row, RectF(0, 0, numberFieldWidth, numberFieldHeight));
  label.components.accessKey = AccessKey.focusing(accessKey, edit);
  return edit;
}

/// Builds a horizontal row of an Options page.
Widget buildOptionsRow(UiSystem ui, Widget parent, string name) {
  return WidgetBuilder.make(ui)
    .parent(parent)
    .name(name)
    .rect(RectF(0, 0, optionsInnerWidth, optionsRowHeight))
    .autoSize()
    .minHeight(optionsRowHeight)
    .flexRow()
    .gap(optionsRowGap)
    .alignItems(AlignItems.center)
    .build();
}

/// Reduces the vertical padding of an Options combobox: the default one cuts
/// off descenders at the height of an Options row control.
void applyComboPadding(Widget combo) {
  combo.components.size.padding.top = 4.0f;
  combo.components.size.padding.bottom = 4.0f;
  combo.update(WidgetUpdateScope.layout);
}

/// Builds the hidden odd-size warning label of an Options page.
Widget buildSizeWarnLabel(UiSystem ui, Widget parent, string name) {
  return WidgetBuilder.make(ui)
    .parent(parent)
    .name(name)
    .rect(RectF(0, 0, optionsInnerWidth, 20.0f))
    .fractionWidth(1.0f)
    .autoHeight()
    .visible(false)
    .text("")
    .textColor(sizeWarnColor)
    .fontSize(12.0f)
    .textAlign(TextLabel.Alignment.left)
    .multiline(true)
    .build();
}

void buildCropSection(
  UiSystem ui,
  Widget parent,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  const cmds = ui.getCommands().getEventRegistry().set!YvidtrimCommands();

  auto cropRow = buildOptionsRow(ui, parent, "optionsCropRow");

  CheckboxBuilder cropCb;
  ow.optionsCropCheckbox = cropCb
    .name("optionsCropCheckbox")
    .text("Crop")
    .activation(ActivationOptions.fromCommand(cmds.crop))
    .accessKey('c')
    .sizing(SizeOptions.autoSize())
    .build(ui, cropRow, RectF(0, 0, 80.0f, 28.0f));

  ButtonBuilder selectBtn;
  ow.optionsCropSelectBtn = selectBtn
    .name("optionsCropSelectBtn")
    .text("Select...")
    .sizing(SizeOptions()
      .withAutoWidth()
      .withMinWidth(84.0f)
      .withFixedHeight(28.0f))
    .radius(4.0f)
    .padding(4.0f, 10.0f)
    .fontSize(12.5f)
    .activation(ActivationOptions.fromCommand(cmds.cropSelect))
    .accessKey('s')
    .build(ui, cropRow, RectF(0, 0, 84.0f, 28.0f));

  auto fieldsRow = buildOptionsRow(ui, parent, "optionsCropFieldsRow");

  ow.optionsCropXEdit = buildNumberField(
    ui, fieldsRow, "optionsCropX", "X", 'x', events.cropXEdited,
    ow.fCropXEditTracker
  );
  ow.optionsCropYEdit = buildNumberField(
    ui, fieldsRow, "optionsCropY", "Y", 'y', events.cropYEdited,
    ow.fCropYEditTracker
  );
  ow.optionsCropWEdit = buildNumberField(
    ui, fieldsRow, "optionsCropW", "W", 'w', events.cropWEdited,
    ow.fCropWEditTracker
  );
  ow.optionsCropHEdit = buildNumberField(
    ui, fieldsRow, "optionsCropH", "H", 'h', events.cropHEdited,
    ow.fCropHEditTracker
  );

  ow.optionsCropWarnLabel =
    buildSizeWarnLabel(ui, parent, "optionsCropWarnLabel");

  CheckboxBuilder padCb;
  ow.optionsCropPadCheckbox = padCb
    .name("optionsCropPadCheckbox")
    .text("Pad to even (pad filter)")
    .activation(ActivationOptions.fromCommand(cmds.cropPadEven))
    .accessKey('p')
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .options(ControlOptions().withVisible(false))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));
}

void buildScaleSection(
  UiSystem ui,
  Widget parent,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  const cmds = ui.getCommands().getEventRegistry().set!YvidtrimCommands();

  CheckboxBuilder scaleCb;
  ow.optionsScaleCheckbox = scaleCb
    .name("optionsScaleCheckbox")
    .text("Scale")
    .activation(ActivationOptions.fromCommand(cmds.scale))
    .accessKey('s')
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));

  auto fieldsRow = buildOptionsRow(ui, parent, "optionsScaleFieldsRow");
  ow.optionsScaleWEdit = buildNumberField(
    ui, fieldsRow, "optionsScaleW", "W", 'w', events.scaleWEdited,
    ow.fScaleWEditTracker
  );
  ow.optionsScaleHEdit = buildNumberField(
    ui, fieldsRow, "optionsScaleH", "H", 'h', events.scaleHEdited,
    ow.fScaleHEditTracker
  );
  ow.optionsScaleSourceLabel = WidgetBuilder.make(ui)
    .parent(fieldsRow)
    .name("optionsScaleSourceLabel")
    .rect(RectF(0, 0, 100.0f, 20.0f))
    .autoSize()
    .text("")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.0f)
    .textAlign(TextLabel.Alignment.left)
    .build();

  CheckboxBuilder aspectCb;
  ow.optionsScaleAspectCheckbox = aspectCb
    .name("optionsScaleAspectCheckbox")
    .text("Keep aspect")
    .activation(ActivationOptions.fromCommand(cmds.scaleKeepAspect))
    .accessKey('k')
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));

  ow.optionsScaleWarnLabel =
    buildSizeWarnLabel(ui, parent, "optionsScaleWarnLabel");

  CheckboxBuilder padCb;
  ow.optionsScalePadCheckbox = padCb
    .name("optionsScalePadCheckbox")
    .text("Pad to even (pad filter)")
    .activation(ActivationOptions.fromCommand(cmds.scalePadEven))
    .accessKey('p')
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .options(ControlOptions().withVisible(false))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));
}

/// Caption of `angle` in the rotation combobox.
string captionFromRotateAngle(RotateAngle angle) {
  final switch (angle) {
    case RotateAngle.cw90:
      return "90° clockwise";
    case RotateAngle.half180:
      return "180°";
    case RotateAngle.ccw90:
      return "90° counter-clockwise";
  }
}

/// Builds the Flip/Rotate page. The angle combobox starts disabled (rotation
/// is off by default).
void buildRotateSection(
  UiSystem ui,
  Widget parent,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  const cmds = ui.getCommands().getEventRegistry().set!YvidtrimCommands();

  CheckboxBuilder flipHCb;
  ow.optionsFlipHorizontalCheckbox = flipHCb
    .name("optionsFlipHorizontalCheckbox")
    .text("Flip horizontally (mirror)")
    .activation(ActivationOptions.fromCommand(cmds.flipHorizontal))
    .accessKey('h')
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));

  CheckboxBuilder flipVCb;
  ow.optionsFlipVerticalCheckbox = flipVCb
    .name("optionsFlipVerticalCheckbox")
    .text("Flip vertically")
    .activation(ActivationOptions.fromCommand(cmds.flipVertical))
    .accessKey('v')
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));

  auto row = buildOptionsRow(ui, parent, "optionsRotateRow");
  CheckboxBuilder rotateCb;
  ow.optionsRotateCheckbox = rotateCb
    .name("optionsRotateCheckbox")
    .text("Rotate")
    .activation(ActivationOptions.fromCommand(cmds.rotate))
    .accessKey('r')
    .sizing(SizeOptions.autoSize())
    .build(ui, row, RectF(0, 0, 90.0f, 28.0f));

  auto model = new ComboBoxModel();
  foreach (angle; EnumMembers!RotateAngle) {
    model.items ~= captionFromRotateAngle(angle);
  }
  auto tracker = ModelTracker!ComboBoxModel(model);
  ow.fRotateTracker = ModelTracker!ComboBoxModel.from(tracker);
  ComboBoxBuilder combo;
  ow.optionsRotateCombo = combo
    .name("optionsRotateCombo")
    .tracker(ow.getRotateAngleTracker())
    .changedEvent(events.rotateAngleChanged)
    .sizing(SizeOptions().withAutoWidth())
    .build(ui, row, RectF(0, 0, containerComboWidth, 28.0f));
  applyComboPadding(ow.optionsRotateCombo);
  ow.optionsRotateCombo.inputEnabled = false;
  ow.optionsRotateCombo.update(WidgetUpdateScope.visuals);
}

/// Builds the Encode page: the container combobox, optional video/audio codec
/// and quality/profile/bitrate controls (disabled while re-encoding is off),
/// and the audio copy checkbox.
void buildEncodeSection(
  UiSystem ui,
  Widget parent,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  const cmds = ui.getCommands().getEventRegistry().set!YvidtrimCommands();
  auto row = buildOptionsRow(ui, parent, "optionsContainerRow");

  auto label = WidgetBuilder.make(ui)
    .parent(row)
    .name("optionsContainerLabel")
    .rect(RectF(0, 0, 200.0f, 20.0f))
    .autoSize()
    .text("ffmpeg defaults for container:")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .build();

  auto model = new ComboBoxModel();
  foreach (container; EnumMembers!ReencodeContainer) {
    model.items ~= extensionFromContainer(container);
  }
  auto tracker = ModelTracker!ComboBoxModel(model);
  ow.fContainerTracker = ModelTracker!ComboBoxModel.from(tracker);
  ComboBoxBuilder combo;
  ow.optionsContainerCombo = combo
    .name("optionsContainerCombo")
    .tracker(ow.getContainerTracker())
    .sizing(SizeOptions().withAutoWidth())
    .build(ui, row, RectF(0, 0, containerComboWidth, 28.0f));
  applyComboPadding(ow.optionsContainerCombo);
  label.components.accessKey =
    AccessKey.focusing('f', ow.optionsContainerCombo);
  ow.optionsContainerCombo.inputEnabled = false;
  ow.optionsContainerCombo.update(WidgetUpdateScope.visuals);

  buildVideoCodecRow(ui, parent, cmds, events, ow);
  buildAudioCodecRow(ui, parent, cmds, events, ow);

  CheckboxBuilder cb;
  ow.optionsCopyAudioCheckbox = cb
    .name("optionsCopyAudioCheckbox")
    .text("Copy original audio stream")
    .activation(ActivationOptions.fromCommand(cmds.copyAudio))
    .accessKey('c')
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));
}

void buildVideoCodecRow(
  UiSystem ui,
  Widget parent,
  in YvidtrimCommands cmds,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  auto row = buildOptionsRow(ui, parent, "optionsVideoCodecRow");
  CheckboxBuilder cb;
  ow.optionsVideoCodecCheckbox = cb
    .name("optionsVideoCodecCheckbox")
    .text("Video codec:")
    .activation(ActivationOptions.fromCommand(cmds.videoCodec))
    .accessKey('v')
    .sizing(SizeOptions().withAutoWidth().withFixedHeight(28.0f))
    .build(ui, row, RectF(0, 0, 120.0f, 28.0f));

  auto codecModel = new ComboBoxModel();
  foreach (codec; videoCodecsForContainer(ReencodeContainer.mp4)) {
    codecModel.items ~= captionFromVideoCodec(codec);
  }
  auto codecTracker = ModelTracker!ComboBoxModel(codecModel);
  ow.fVideoCodecTracker = ModelTracker!ComboBoxModel.from(codecTracker);
  ComboBoxBuilder combo;
  ow.optionsVideoCodecCombo = combo
    .name("optionsVideoCodecCombo")
    .tracker(ow.getVideoCodecTracker())
    .changedEvent(events.videoCodecChanged)
    .sizing(SizeOptions().withAutoWidth())
    .build(ui, row, RectF(0, 0, containerComboWidth, 28.0f));
  applyComboPadding(ow.optionsVideoCodecCombo);
  ow.optionsVideoCodecCombo.inputEnabled = false;
  ow.optionsVideoCodecCombo.update(WidgetUpdateScope.visuals);

  ow.optionsVideoQualityEdit = buildNumberField(
    ui, row, "optionsVideoQuality", "CRF:", 'q', events.videoQualityEdited,
    ow.fVideoQualityTracker
  );
  ow.optionsVideoQualityLabel = row.getChildren()[$ - 2];
  ow.optionsVideoQualityEdit.inputEnabled = false;
  ow.optionsVideoQualityEdit.update(WidgetUpdateScope.visuals);

  ow.optionsProresProfileLabel = WidgetBuilder.make(ui)
    .parent(row)
    .name("optionsProresProfileLabel")
    .rect(RectF(0, 0, 48.0f, 20.0f))
    .autoSize()
    .visible(false)
    .text("Profile:")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .build();

  auto profModel = new ComboBoxModel();
  foreach (prof; EnumMembers!ProresProfile) {
    profModel.items ~= captionFromProresProfile(prof);
  }
  auto profTracker = ModelTracker!ComboBoxModel(profModel);
  ow.fProresProfileTracker = ModelTracker!ComboBoxModel.from(profTracker);
  ComboBoxBuilder profCombo;
  ow.optionsProresProfileCombo = profCombo
    .name("optionsProresProfileCombo")
    .tracker(ow.getProresProfileTracker())
    .changedEvent(events.proresProfileChanged)
    .sizing(SizeOptions().withAutoWidth())
    .options(ControlOptions().withVisible(false))
    .build(ui, row, RectF(0, 0, containerComboWidth, 28.0f));
  applyComboPadding(ow.optionsProresProfileCombo);
  ow.optionsProresProfileLabel.components.accessKey =
    AccessKey.focusing('p', ow.optionsProresProfileCombo);
  ow.optionsProresProfileCombo.inputEnabled = false;
  ow.optionsProresProfileCombo.update(WidgetUpdateScope.visuals);
}

void buildAudioCodecRow(
  UiSystem ui,
  Widget parent,
  in YvidtrimCommands cmds,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  auto row = buildOptionsRow(ui, parent, "optionsAudioCodecRow");
  CheckboxBuilder cb;
  ow.optionsAudioCodecCheckbox = cb
    .name("optionsAudioCodecCheckbox")
    .text("Audio codec:")
    .activation(ActivationOptions.fromCommand(cmds.audioCodec))
    .accessKey('a')
    .sizing(SizeOptions().withAutoWidth().withFixedHeight(28.0f))
    .build(ui, row, RectF(0, 0, 120.0f, 28.0f));

  auto codecModel = new ComboBoxModel();
  foreach (codec; audioCodecsForContainer(ReencodeContainer.mp4)) {
    codecModel.items ~= captionFromAudioCodec(codec);
  }
  auto codecTracker = ModelTracker!ComboBoxModel(codecModel);
  ow.fAudioCodecTracker = ModelTracker!ComboBoxModel.from(codecTracker);
  ComboBoxBuilder combo;
  ow.optionsAudioCodecCombo = combo
    .name("optionsAudioCodecCombo")
    .tracker(ow.getAudioCodecTracker())
    .changedEvent(events.audioCodecChanged)
    .sizing(SizeOptions().withAutoWidth())
    .build(ui, row, RectF(0, 0, containerComboWidth, 28.0f));
  applyComboPadding(ow.optionsAudioCodecCombo);
  ow.optionsAudioCodecCombo.inputEnabled = false;
  ow.optionsAudioCodecCombo.update(WidgetUpdateScope.visuals);

  ow.optionsAudioBitrateEdit = buildNumberField(
    ui, row, "optionsAudioBitrate", "Bitrate (k):", 'b',
    events.audioBitrateEdited, ow.fAudioBitrateTracker
  );
  ow.optionsAudioBitrateLabel = row.getChildren()[$ - 2];
  ow.optionsAudioBitrateEdit.inputEnabled = false;
  ow.optionsAudioBitrateEdit.update(WidgetUpdateScope.visuals);
}

/// Builds the column holding the controls of one Options tab.
Widget buildOptionsPage(UiSystem ui, Widget switcher, string name) {
  return WidgetBuilder.make(ui)
    .parent(switcher)
    .name(name)
    .rect(RectF(0, 0, optionsInnerWidth, 28.0f))
    .autoSize()
    .flexDirection(FlexDirection.column)
    .gap(DialogStyle.init.cardGap)
    .alignItems(AlignItems.stretch)
    .build();
}

/// Caption of `kind` in the theme combobox.
string captionFromThemeKind(ThemeKind kind) {
  final switch (kind) {
    case ThemeKind.dark:
      return "Dark";
    case ThemeKind.light:
      return "Light";
    case ThemeKind.lightContrast:
      return "Light, high contrast";
  }
}

/// Caption of `look` in the "Controls" combobox.
string captionFromControlLook(ControlLook look) {
  final switch (look) {
    case ControlLook.relief:
      return "3D relief";
    case ControlLook.flat:
      return "Flat";
  }
}

/// Caption of `action` in the "Open in file dialogs" combobox.
string captionFromMouseOpenAction(MouseOpenAction action) {
  final switch (action) {
    case MouseOpenAction.doubleClick:
      return "Double-click";
    case MouseOpenAction.singleClick:
      return "Single-click";
  }
}

/// A row of the Appearance tab with a label and a combobox.
struct AppearanceComboSpec {
  /// The label is named `name` ~ "Label", and so on.
  string name;
  string label;
  /// Alt+key that focuses the combobox.
  char accessKey;
  EventId changedEvent;
}

/// Builds the row of `spec`; `tracker` holds the items.
Widget buildAppearanceCombo(
  UiSystem ui,
  Widget parent,
  in AppearanceComboSpec spec,
  ref ModelTracker!ComboBoxModel tracker
) {
  auto row = buildOptionsRow(ui, parent, spec.name ~ "Row");
  auto label = WidgetBuilder.make(ui)
    .parent(row)
    .name(spec.name ~ "Label")
    .rect(RectF(0, 0, 60.0f, 20.0f))
    .autoSize()
    .text(spec.label)
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .build();

  ComboBoxBuilder builder;
  Widget combo = builder
    .name(spec.name ~ "Combo")
    .tracker(tracker)
    .changedEvent(spec.changedEvent)
    .sizing(SizeOptions().withAutoWidth())
    .build(ui, row, RectF(0, 0, containerComboWidth, 28.0f));
  applyComboPadding(combo);
  label.components.accessKey = AccessKey.focusing(spec.accessKey, combo);
  return combo;
}

/// Builds the "Theme:" and "Controls:" labels and comboboxes.
void buildThemeSection(
  UiSystem ui,
  Widget parent,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  auto themes = new ComboBoxModel();
  foreach (kind; EnumMembers!ThemeKind) {
    themes.items ~= captionFromThemeKind(kind);
  }
  ow.fThemeTracker = ModelTracker!ComboBoxModel(themes);
  ow.optionsThemeCombo = buildAppearanceCombo(
    ui, parent,
    AppearanceComboSpec(
      "optionsTheme", "Theme:", 't', events.themeChanged
    ),
    ow.getThemeTracker()
  );

  auto looks = new ComboBoxModel();
  foreach (look; EnumMembers!ControlLook) {
    looks.items ~= captionFromControlLook(look);
  }
  ow.fControlLookTracker = ModelTracker!ComboBoxModel(looks);
  ow.optionsControlLookCombo = buildAppearanceCombo(
    ui, parent,
    AppearanceComboSpec(
      "optionsControlLook", "Controls:", 'c', events.controlLookChanged
    ),
    ow.getControlLookTracker()
  );

  auto openActions = new ComboBoxModel();
  foreach (action; EnumMembers!MouseOpenAction) {
    openActions.items ~= captionFromMouseOpenAction(action);
  }
  ow.fMouseOpenActionTracker = ModelTracker!ComboBoxModel(openActions);
  ow.optionsMouseOpenActionCombo = buildAppearanceCombo(
    ui, parent,
    AppearanceComboSpec(
      "optionsMouseOpenAction", "Open in file dialogs:", 'o',
      events.mouseOpenActionChanged
    ),
    ow.getMouseOpenActionTracker()
  );
}

/// Builds the UI scale label, its "Adjust..." button and the reset hint.
void buildUiScaleSection(
  UiSystem ui,
  Widget parent,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  const cmds = ui.getCommands().getEventRegistry().set!UiScaleCommands();
  auto row = buildOptionsRow(ui, parent, "optionsUiScaleRow");
  ow.optionsUiScaleLabel = WidgetBuilder.make(ui)
    .parent(row)
    .name("optionsUiScaleLabel")
    .rect(RectF(0, 0, 100, 20))
    .autoSize()
    .text("UI scale")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .build();

  ButtonBuilder adjustBtn;
  ow.optionsUiScaleAdjustBtn = adjustBtn
    .name("optionsUiScaleAdjustBtn")
    .text("Adjust...")
    .sizing(SizeOptions()
      .withAutoWidth()
      .withMinWidth(84.0f)
      .withFixedHeight(numberFieldHeight))
    .radius(4.0f)
    .padding(4.0f, 10.0f)
    .fontSize(12.5f)
    .activation(ActivationOptions.fromAction(events.uiScaleAdjust))
    .accessKey('a')
    .build(ui, row, RectF(0, 0, 84.0f, numberFieldHeight));

  const string keys = ui.getCommands().shortcutText(cmds.reset.id);
  WidgetBuilder.make(ui)
    .parent(parent)
    .name("optionsUiScaleHint")
    .rect(RectF(0, 0, optionsInnerWidth, 20.0f))
    .fractionWidth(1.0f)
    .autoHeight()
    .visible(keys.length > 0)
    .text(keys ~ " resets the UI scale to 100%.")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.0f)
    .textAlign(TextLabel.Alignment.left)
    .multiline(true)
    .build();
}

void buildOptionsOverlay(
  UiSystem ui,
  Widget layer,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  const cmds = ui.getCommands().getEventRegistry().set!YvidtrimCommands();

  DialogCardBuilder cb;
  ow.optionsCard = cb.name("optionsCard")
    .autoSize(optionsCardMinWidth)
    .build(ui, layer);
  DialogHeaderBuilder hb;
  hb.name("optionsHeader")
    .title("Options")
    .closeButtonName("optionsCloseBtn")
    .closeEvent(events.close)
    .build(ui, ow.optionsCard);

  TabbedPanelBuilder tb;
  auto panel = tb
    .name("optionsTabs")
    .tabs(optionsTabNames.dup)
    .event(events.optionsTabSwitch)
    .ctrlTabSwitch(true)
    .buttonAutoWidth(0.0f, 28.0f)
    .sizeToLargestPage(true)
    .build(ui, ow.optionsCard, RectF(0, 0, optionsInnerWidth, 28.0f));
  ow.fOptionsTabs = panel;
  ow.optionsTabControl = panel.tabControl;
  ow.optionsPageSwitcher = panel.content;

  ow.optionsBasicPage =
    buildOptionsPage(ui, ow.optionsPageSwitcher, "optionsBasicPage");

  CheckboxBuilder keepCb;
  ow.optionsKeepAudioCheckbox = keepCb
    .name("optionsKeepAudioCheckbox")
    .text("Keep audio")
    .activation(ActivationOptions.fromCommand(cmds.keepAudio))
    .accessKey('k')
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, ow.optionsBasicPage, RectF(0, 0, optionsInnerWidth, 28.0f));

  WidgetBuilder.make(ui)
    .parent(ow.optionsBasicPage)
    .name("optionsKeepAudioHint")
    .rect(RectF(0, 0, optionsInnerWidth, 20.0f))
    .autoSize()
    .minHeight(20.0f)
    .text("When off, exported video omits audio tracks (-an).")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.0f)
    .textAlign(TextLabel.Alignment.left)
    .ellipsis(true)
    .build();

  CheckboxBuilder reencodeCb;
  ow.optionsReencodeCheckbox = reencodeCb
    .name("optionsReencodeCheckbox")
    .text("Reencode")
    .activation(ActivationOptions.fromCommand(cmds.reencode))
    .accessKey('r')
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, ow.optionsBasicPage, RectF(0, 0, optionsInnerWidth, 28.0f));

  CheckboxBuilder dumpCb;
  ow.optionsExportDumpsCheckbox = dumpCb
    .name("optionsExportDumpsCheckbox")
    .text("Export button dumps plan to stdout")
    .activation(ActivationOptions.fromCommand(cmds.exportButtonDumps))
    .accessKey('d')
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, ow.optionsBasicPage, RectF(0, 0, optionsInnerWidth, 28.0f));

  buildOutputDirSection(ui, ow.optionsBasicPage, events, ow);

  ow.optionsCropPage =
    buildOptionsPage(ui, ow.optionsPageSwitcher, "optionsCropPage");
  buildCropSection(ui, ow.optionsCropPage, events, ow);

  ow.optionsScalePage =
    buildOptionsPage(ui, ow.optionsPageSwitcher, "optionsScalePage");
  buildScaleSection(ui, ow.optionsScalePage, events, ow);

  ow.optionsRotatePage =
    buildOptionsPage(ui, ow.optionsPageSwitcher, "optionsRotatePage");
  buildRotateSection(ui, ow.optionsRotatePage, events, ow);

  ow.optionsEncodePage =
    buildOptionsPage(ui, ow.optionsPageSwitcher, "optionsEncodePage");
  buildEncodeSection(ui, ow.optionsEncodePage, events, ow);

  ow.optionsAppearancePage =
    buildOptionsPage(ui, ow.optionsPageSwitcher, "optionsAppearancePage");
  buildThemeSection(ui, ow.optionsAppearancePage, events, ow);
  buildUiScaleSection(ui, ow.optionsAppearancePage, events, ow);

  if (ui.getWidgetViews().findByName(resizeGripWidgetViewName) !is null) {
    ResizeGripBuilder grip;
    grip.name("optionsResizeGrip")
      .minFromInitialSize(true)
      .stretchHeightOnResize(panel.root)
      .stretchHeightOnResize(ow.optionsPageSwitcher)
      .build(ui, ow.optionsCard);
  }
}

void buildOutputDirSection(
  UiSystem ui,
  Widget parent,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  ow.fUseOutputDirModel = new CheckboxStateModel();
  CheckboxBuilder useCb;
  ow.optionsUseOutputDirCheckbox = useCb
    .name("optionsUseOutputDirCheckbox")
    .text("Always use specified output directory")
    .model(ow.fUseOutputDirModel)
    .activation(ActivationOptions.fromAction(events.useOutputDirToggle))
    .accessKey('a')
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));

  auto row = buildOptionsRow(ui, parent, "optionsOutputDirRow");
  auto label = WidgetBuilder.make(ui)
    .parent(row)
    .name("optionsOutputDirLabel")
    .rect(RectF(0, 0, 74.0f, 20.0f))
    .autoSize()
    .text("Output dir:")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .build();

  auto outDirModel = new TextEditModel();
  ui.getModelStore().registerForWidget(row, outDirModel);
  auto tracker = ModelTracker!TextEditModel(outDirModel);
  ow.fOutputDirTracker = ModelTracker!TextEditModel.from(tracker);
  TextInputBuilder eb;
  ow.optionsOutputDirEdit = eb
    .name("optionsOutputDirEdit")
    .tracker(ow.getOutputDirTracker())
    .editedEvent(events.outputDirEdited)
    .contextMenu(false)
    .sizing(SizeOptions().withFractionWidth(1.0f))
    .build(ui, row, RectF(0, 0, 260.0f, numberFieldHeight));
  label.components.accessKey =
    AccessKey.focusing('o', ow.optionsOutputDirEdit);

  ButtonBuilder browseBtn;
  ow.optionsOutputDirBrowseBtn = browseBtn
    .name("optionsOutputDirBrowseBtn")
    .text("Browse...")
    .sizing(SizeOptions()
      .withAutoWidth()
      .withMinWidth(84.0f)
      .withFixedHeight(numberFieldHeight))
    .radius(4.0f)
    .padding(4.0f, 10.0f)
    .fontSize(12.5f)
    .activation(ActivationOptions.fromAction(events.outputDirBrowse))
    .accessKey('b')
    .build(ui, row, RectF(0, 0, 84.0f, numberFieldHeight));

  WidgetBuilder.make(ui)
    .parent(parent)
    .name("optionsOutputDirHint")
    .rect(RectF(0, 0, optionsInnerWidth, 20.0f))
    .fractionWidth(1.0f)
    .autoHeight()
    .text("Overridden by CLI -o / -d options when provided.")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.0f)
    .textAlign(TextLabel.Alignment.left)
    .multiline(true)
    .build();
}

// The UI scale dialog is compact: at 400% an 800x480 window is only 200x120.

/// Padding of the UI scale dialog card, and the gap between its rows.
enum float uiScalePadding = 8.0f;
/// Gap between the controls of a UI scale dialog row.
enum float uiScaleGap = 6.0f;
/// Size of the "-" and "+" buttons.
enum float uiScaleStepWidth = 52.0f;
/// ditto
enum float uiScaleStepHeight = 44.0f;
/// Width of the percentage between the step buttons.
enum float uiScaleValueWidth = 64.0f;
/// Width of the rows of the UI scale dialog.
enum float uiScaleRowWidth = 2.0f * uiScaleStepWidth + uiScaleValueWidth
  + 2.0f * uiScaleGap;
/// Size of the Cancel and Confirm buttons.
enum float uiScaleEndWidth = (uiScaleRowWidth - uiScaleGap) / 2.0f;
/// ditto
enum float uiScaleEndHeight = 40.0f;

Widget buildUiScaleRow(
  UiSystem ui,
  Widget card,
  string name,
  float height
) {
  return WidgetBuilder.make(ui)
    .parent(card)
    .name(name)
    .rect(RectF(0, 0, uiScaleRowWidth, height))
    .fixedSize(uiScaleRowWidth, height)
    .flexRow()
    .gap(uiScaleGap)
    .alignItems(AlignItems.center)
    .build();
}

/// Look and event of a button of the UI scale dialog.
struct UiScaleButtonSpec {
  string name;
  string caption;
  EventId event;
  float width;
  float height;
  float fontSize;
  /// Caption is drawn at the top of the padded area, so this centers it.
  float verticalPadding;
  /// Alt+key that presses it; '\0' for none.
  char accessKey = '\0';
  /// Pressed by Enter.
  bool isDefault;
}

Widget buildUiScaleButton(
  UiSystem ui,
  Widget row,
  in UiScaleButtonSpec spec
) {
  ButtonBuilder btn;
  btn.name(spec.name)
    .text(spec.caption)
    .sizing(SizeOptions.fixed(spec.width, spec.height))
    .radius(4.0f)
    .padding(spec.verticalPadding, 4.0f)
    .fontSize(spec.fontSize)
    .activation(ActivationOptions.fromAction(spec.event))
    .defaultButton(spec.isDefault);
  if (spec.accessKey != '\0') {
    btn.accessKey(spec.accessKey);
  }
  return btn.build(ui, row, RectF(0, 0, spec.width, spec.height));
}

/**
 * Builds the UI scale adjustment card, anchored to the top-left corner of the
 * window so that it stays reachable while the scale grows:
 * `[-] 100% [+]` above `[Cancel] [Confirm]`.
 */
void buildUiScaleOverlay(
  UiSystem ui,
  Widget layer,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  DialogCardBuilder cb;
  ow.uiScaleCard = cb.name("uiScaleCard")
    .autoSize(uiScaleRowWidth + 2.0f * uiScalePadding)
    .build(ui, layer);
  ow.uiScaleCard.components.size.padding = Insets.all(uiScalePadding);
  ow.uiScaleCard.components.flexContainer.gap = uiScalePadding;
  auto anchor = new Anchor();
  anchor.left = 0.0f;
  anchor.top = 0.0f;
  ow.uiScaleCard.components.anchor = anchor;

  auto steps = buildUiScaleRow(
    ui, ow.uiScaleCard, "uiScaleStepRow", uiScaleStepHeight
  );
  ow.uiScaleDownBtn = buildUiScaleButton(ui, steps, UiScaleButtonSpec(
    "uiScaleDownBtn", "-", events.uiScaleDown,
    uiScaleStepWidth, uiScaleStepHeight, 22.0f, 6.0f
  ));
  auto uiScaleModel = new TextEditModel();
  ui.getModelStore().registerForWidget(ow.uiScaleCard, uiScaleModel);
  auto tracker = ModelTracker!TextEditModel(uiScaleModel);
  ow.fUiScaleEditTracker = ModelTracker!TextEditModel.from(tracker);
  TextInputBuilder eb;
  ow.uiScaleEdit = eb.name("uiScaleEdit")
    .tracker(ow.fUiScaleEditTracker.get())
    .editedEvent(events.uiScaleEdited)
    .contextMenu(false)
    .build(ui, steps, RectF(0, 0, uiScaleValueWidth, numberFieldHeight));
  ow.uiScaleUpBtn = buildUiScaleButton(ui, steps, UiScaleButtonSpec(
    "uiScaleUpBtn", "+", events.uiScaleUp,
    uiScaleStepWidth, uiScaleStepHeight, 22.0f, 6.0f
  ));

  auto ends = buildUiScaleRow(
    ui, ow.uiScaleCard, "uiScaleEndRow", uiScaleEndHeight
  );
  ow.uiScaleCancelBtn = buildUiScaleButton(ui, ends, UiScaleButtonSpec(
    "uiScaleCancelBtn", "Cancel", events.uiScaleCancel,
    uiScaleEndWidth, uiScaleEndHeight, 14.0f, 10.0f, 'c'
  ));
  ow.uiScaleConfirmBtn = buildUiScaleButton(ui, ends, UiScaleButtonSpec(
    "uiScaleConfirmBtn", "Confirm", events.uiScaleConfirm,
    uiScaleEndWidth, uiScaleEndHeight, 14.0f, 10.0f, 'o', true
  ));
}

void buildExportOverlay(
  UiSystem ui,
  Widget layer,
  EventId exportActionEvent,
  ref OverlayWidgets ow
) {
  DialogCardBuilder cb;
  ow.exportCard = cb.name("exportCard")
    .size(1088.0f, 576.0f)
    .build(ui, layer);
  buildExportHeader(ui, ow);
  buildExportLog(ui, ow);
  buildExportFooter(ui, exportActionEvent, ow);
}

void buildExportHeader(UiSystem ui, ref OverlayWidgets ow) {
  auto header = WidgetBuilder.make(ui)
    .parent(ow.exportCard)
    .name("exportHeader")
    .rect(RectF(0, 0, 1056, 44))
    .fractionWidth(1.0f)
    .fixedHeight(44.0f)
    .flexColumn()
    .gap(4.0f)
    .justify(JustifyContent.center)
    .alignItems(AlignItems.stretch)
    .build();

  ow.exportTitleLabel = WidgetBuilder.make(ui)
    .parent(header)
    .name("exportTitleLabel")
    .rect(RectF(0, 0, 1056, 22))
    .fractionWidth(1.0f)
    .fixedHeight(22.0f)
    .text("Export")
    .textColor(ThemeColor.fromRole(ColorRole.text))
    .fontSize(15.0f)
    .textAlign(TextLabel.Alignment.left)
    .ellipsis(true)
    .build();

  ow.exportStepLabel = WidgetBuilder.make(ui)
    .parent(header)
    .name("exportStepLabel")
    .rect(RectF(0, 0, 1056, 18))
    .fractionWidth(1.0f)
    .fixedHeight(18.0f)
    .text("Idle")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .ellipsis(true)
    .build();
}

void buildExportLog(UiSystem ui, ref OverlayWidgets ow) {
  auto tracker = ModelTracker!ScrollableTextBoxModel(
    ScrollableTextBoxModel.withText("")
  );
  ow.fExportLogTracker = ModelTracker!ScrollableTextBoxModel.from(tracker);

  ScrollableTextBoxStyle style;
  style.scrollbarThickness = 16.0f;
  style.scrollbarGap = 4.0f;
  style.fontSize = 12.0f;

  ow.exportLogBox = ScrollableTextBoxBuilder()
    .name("exportLogBox")
    .modelTracker(ow.getExportLogTracker())
    .style(style)
    .followTail(true)
    .event(nullEventId)
    .sizing(SizeOptions()
      .withFractionWidth(1.0f)
      .withFractionHeight(1.0f)
      .withMinWidth(1.0f)
      .withMinHeight(1.0f))
    .build(ui, ow.exportCard, RectF(0, 0, 1056, 440));
}

void buildExportFooter(
  UiSystem ui,
  EventId exportActionEvent,
  ref OverlayWidgets ow
) {
  auto footer = WidgetBuilder.make(ui)
    .parent(ow.exportCard)
    .name("exportFooter")
    .rect(RectF(0, 0, 1056, 48))
    .fractionWidth(1.0f)
    .fixedHeight(48.0f)
    .flexColumn()
    .gap(6.0f)
    .justify(JustifyContent.center)
    .alignItems(AlignItems.stretch)
    .build();

  auto pState = new ExportProgressState();
  auto drawPath = new Path2d();
  auto theme = ui.getTheme();
  ow.exportProgressState = pState;

  ow.exportProgressBar = WidgetBuilder.make(ui)
    .parent(footer)
    .name("exportProgressBar")
    .rect(RectF(0, 0, 1056, 12))
    .fractionWidth(1.0f)
    .fixedHeight(12.0f)
    .roundBg(ThemeColor.fromRole(ColorRole.surfaceSunken))
    .bgRadius(4.0f)
    .relief(reliefSunken, ReliefFill.vertical)
    .border(ThemeColor.fromRole(ColorRole.border))
    .borderWidth(1.0f)
    .onDraw((Renderer r, in Widget w) {
      drawExportProgressBar(r, w, pState, drawPath, theme);
    })
    .build();

  buildExportStatusRow(ui, footer, exportActionEvent, ow);
}

void buildExportStatusRow(
  UiSystem ui,
  Widget footer,
  EventId exportActionEvent,
  ref OverlayWidgets ow
) {
  auto row = WidgetBuilder.make(ui)
    .parent(footer)
    .name("exportStatusRow")
    .rect(RectF(0, 0, 1056, 28))
    .fractionWidth(1.0f)
    .fixedHeight(28.0f)
    .flexRow()
    .gap(12.0f)
    .justify(JustifyContent.spaceBetween)
    .alignItems(AlignItems.center)
    .build();

  ow.exportProgressLabel = WidgetBuilder.make(ui)
    .parent(row)
    .name("exportProgressLabel")
    .rect(RectF(0, 0, 940, 20))
    .fractionWidth(1.0f)
    .minWidth(1.0f)
    .autoHeight()
    .text("0%")
    .textColor(ThemeColor.fromRole(ColorRole.text))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .ellipsis(true)
    .build();

  ButtonBuilder btn;
  ow.exportActionButton = btn
    .name("exportActionBtn")
    .text("Cancel")
    .sizing(SizeOptions.fixed(84.0f, 28.0f))
    .radius(4.0f)
    .padding(4.0f, 12.0f)
    .fontSize(12.5f)
    .activation(ActivationOptions.fromAction(exportActionEvent))
    .accessKey('c')
    .build(ui, row, RectF(0, 0, 84, 28));
}

void drawExportProgressBar(
  Renderer r,
  in Widget w,
  const ExportProgressState state,
  Path2d drawPath,
  const ThemeModel theme
) {
  import std.algorithm.comparison : clamp;

  if (r is null || state is null || drawPath is null) {
    return;
  }
  Canvas c = r.getCanvas();
  if (c is null) {
    return;
  }
  const RectF area = w.getContentArea();
  if (area.width <= 0.0f || area.height <= 0.0f) {
    return;
  }
  const double ratio = clamp(state.progress, 0.0, 1.0);
  const float fillW = cast(float)(area.width * ratio);
  if (fillW <= 0.0f) {
    return;
  }
  drawPath.clear();
  drawPath.rect(RectF(area.x, area.y, fillW, area.height));
  c.setFillStyle(FillStyle.solid(theme.colorFrom(progressFillColor(state))));
  c.fill(drawPath);
}

ThemeColor progressFillColor(const ExportProgressState state) {
  if (state.failed) {
    return ThemeColor.fromRole(ColorRole.danger);
  }
  if (state.cancelled) {
    return ThemeColor.fromRole(ColorRole.warning);
  }
  if (!state.active && state.progress >= 1.0) {
    return ThemeColor.fromRole(ColorRole.success);
  }
  return ThemeColor.fromRole(ColorRole.accent);
}

unittest {
  import std.algorithm.searching : canFind;
  import yguilib.widgets.widget_view : findWidgetView;
  import yguilib.controls.dialog : closeAllDialogs, showDialog;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.scrollable_textbox : ScrollableTextBoxWidgetView,
    scrollableTextBoxWidgetViewName;
  import yguilib.controls.ui_layers : createDialogLayer,
    createPopupMenuLayer;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.test_fixture : fixedColorWidgets;
  import yvidtrim.commands : registerYvidtrimCommands;
  import yvidtrim.version_info : yvidtrimRepoUrl, yvidtrimVersionBanner;

  auto ui = makeHeadlessUiSystem();
  registerYvidtrimCommands(ui);
  const string help = helpShortcutsText(ui);
  assert(help.canFind("  Space            Play / Pause"));
  assert(help.canFind("  [ / Left         Step backward 1 frame"));
  assert(help.canFind("  ? / Shift+/      Open Keyboard Shortcuts"));
  assert(help.canFind("Space"));
  assert(help.canFind("  K + tap J / L    Step backward"));
  assert(help.canFind("  Ctrl+Return / Ctrl+Keypad Enter\n" ~
    "                   Dump commands"));
  assert(help.canFind("Ctrl+Alt+I"));
  assert(help.canFind("Shift+L"));
  assert(help.canFind("Toggle audio mute"));
  assert(help.canFind("Toggle fullscreen window"));
  assert(help.canFind("Cycle viewport UI"));
  assert(help.canFind("exit fullscreen"));
  assert(help.canFind(yvidtrimVersionBanner()));
  assert(help.canFind(yvidtrimAboutText()));
  assert(help.canFind(yvidtrimRepoUrl));

  registerStandardControls(ui);

  auto root = WidgetBuilder.make(ui)
    .name("testRoot")
    .rect(RectF(0, 0, 1280, 720))
    .flexColumn()
    .build();
  auto layer = createDialogLayer(ui, root);
  createPopupMenuLayer(ui, root);

  OverlayEvents ev;
  ev.close = ui.getEvents().register("test.overlays.close");
  ev.tutorialStart = ui.getEvents().register("test.overlays.tutorial");
  ev.tutorialNext = ui.getEvents().register("test.overlays.tutorialNext");
  ev.tutorialPrev = ui.getEvents().register("test.overlays.tutorialPrev");
  ev.exportAction = ui.getEvents().register("test.overlays.exportAction");
  ev.jumpEdited = ui.getEvents().register("test.overlays.jumpEdited");
  ev.jumpConfirm = ui.getEvents().register("test.overlays.jumpConfirm");
  ev.cropXEdited = ui.getEvents().register("test.overlays.cropXEdited");
  ev.cropYEdited = ui.getEvents().register("test.overlays.cropYEdited");
  ev.cropWEdited = ui.getEvents().register("test.overlays.cropWEdited");
  ev.cropHEdited = ui.getEvents().register("test.overlays.cropHEdited");
  ev.scaleWEdited = ui.getEvents().register("test.overlays.scaleWEdited");
  ev.scaleHEdited = ui.getEvents().register("test.overlays.scaleHEdited");
  ev.uiScaleEdited = ui.getEvents().register("test.overlays.uiScaleEdited");
  ev.uiScaleAdjust = ui.getEvents().register("test.overlays.uiScaleAdjust");
  ev.uiScaleDown = ui.getEvents().register("test.overlays.uiScaleDown");
  ev.uiScaleUp = ui.getEvents().register("test.overlays.uiScaleUp");
  ev.uiScaleCancel = ui.getEvents().register("test.overlays.uiScaleCancel");
  ev.uiScaleConfirm = ui.getEvents().register("test.overlays.uiScaleConfirm");
  ev.optionsTabSwitch = ui.getEvents().register(
    "test.overlays.optionsTabSwitch"
  );
  ev.rotateAngleChanged = ui.getEvents().register(
    "test.overlays.rotateAngleChanged"
  );
  ev.themeChanged = ui.getEvents().register("test.overlays.themeChanged");
  ev.controlLookChanged = ui.getEvents().register(
    "test.overlays.controlLookChanged"
  );
  ev.mouseOpenActionChanged = ui.getEvents().register(
    "test.overlays.mouseOpenActionChanged"
  );
  auto ow = buildOverlays(ui, ev);
  assert(layer.getChildren().length == 7);
  assert(layer.getChildren()[0] is ow.helpCard);
  assert(layer.getChildren()[1] is ow.infoCard);
  assert(layer.getChildren()[2] is ow.jumpCard);
  assert(layer.getChildren()[3] is ow.optionsCard);
  assert(layer.getChildren()[4] is ow.exportCard);
  assert(layer.getChildren()[5] is ow.uiScaleCard);
  assert(layer.getChildren()[6] is ow.tutorial.card);
  assert(ow.uiScaleDownBtn.components.pressAction.event == ev.uiScaleDown);
  assert(ow.uiScaleUpBtn.components.pressAction.event == ev.uiScaleUp);
  assert(ow.uiScaleCancelBtn.components.pressAction.event
    == ev.uiScaleCancel);
  assert(ow.uiScaleConfirmBtn.components.pressAction.event
    == ev.uiScaleConfirm);
  assert(ow.jumpCard.name == "jumpCard");
  assert(ow.jumpEdit.name == "jumpEdit");
  assert(ow.jumpCancelBtn.components.pressAction.event == ev.close);
  assert(ow.jumpOkBtn.components.pressAction.event == ev.jumpConfirm);
  assert(ow.jumpOkBtn.components.defaultButton !is null);
  assert(ow.uiScaleConfirmBtn.components.defaultButton !is null);
  assert(ow.optionsCard.name == "optionsCard");
  assert(ow.getOptionsTabs().root.name == "optionsTabs");
  assert(ow.optionsTabControl.name == "optionsTabsTabControl");
  assert(ow.optionsPageSwitcher.name == "optionsTabsContent");
  assert(ow.optionsBasicPage.name == "optionsBasicPage");
  assert(ow.optionsCropPage.name == "optionsCropPage");
  assert(ow.optionsKeepAudioCheckbox.name == "optionsKeepAudioCheckbox");
  assert(ow.optionsKeepAudioCheckbox.getParent() is ow.optionsBasicPage);
  assert(ow.optionsCropCheckbox.getParent().getParent() is ow.optionsCropPage);
  assert(ow.helpCard.name == "helpCard");
  assert(ow.infoCard.name == "infoCard");
  assert(ow.helpTextBox.name == "helpTextBox");
  assert(ow.infoTextBox.name == "infoTextBox");
  foreach (card; [ow.helpCard, ow.infoCard, ow.jumpCard, ow.optionsCard,
      ow.exportCard, ow.uiScaleCard, ow.tutorial.card]) {
    assert(!card.visible);
    assert(card.handleInput);
  }
  Widget helpCloseBtn = ow.helpCard.getChildren()[0].getChildren()[$ - 1];
  assert(helpCloseBtn.name == "helpCloseBtn");
  assert(helpCloseBtn.components.pressAction.event == ev.close);
  Widget tutorialBtn = ow.helpCard.getChildren()[0].getChildren()[$ - 2];
  assert(tutorialBtn.name == "helpHeaderExtraBtn");
  assert(tutorialBtn.components.pressAction.event == ev.tutorialStart);
  assert(ow.optionsCropCheckbox.name == "optionsCropCheckbox");
  assert(ow.optionsCropSelectBtn.name == "optionsCropSelectBtn");
  assert(ow.optionsCropXEdit.name == "optionsCropXEdit");
  assert(ow.optionsCropYEdit.name == "optionsCropYEdit");
  assert(ow.optionsCropWEdit.name == "optionsCropWEdit");
  assert(ow.optionsCropHEdit.name == "optionsCropHEdit");
  assert(ow.optionsCropWarnLabel.name == "optionsCropWarnLabel");
  assert(!ow.optionsCropWarnLabel.visible);
  assert(ow.optionsCropPadCheckbox.name == "optionsCropPadCheckbox");
  assert(!ow.optionsCropPadCheckbox.visible);
  assert(ow.optionsCropXEdit.components.textEdit.editedEvent == ev.cropXEdited);
  assert(ow.optionsCropYEdit.components.textEdit.editedEvent == ev.cropYEdited);
  assert(ow.optionsCropWEdit.components.textEdit.editedEvent == ev.cropWEdited);
  assert(ow.optionsCropHEdit.components.textEdit.editedEvent == ev.cropHEdited);
  assert(ow.optionsScalePage.name == "optionsScalePage");
  assert(ow.optionsScaleCheckbox.getParent() is ow.optionsScalePage);
  assert(ow.optionsScaleWEdit.components.textEdit.editedEvent
    == ev.scaleWEdited);
  assert(ow.optionsScaleHEdit.components.textEdit.editedEvent
    == ev.scaleHEdited);
  assert(!ow.optionsScaleWarnLabel.visible);
  assert(!ow.optionsScalePadCheckbox.visible);
  assert(ow.optionsReencodeCheckbox.getParent() is ow.optionsBasicPage);
  assert(ow.uiScaleEdit.components.textEdit.editedEvent == ev.uiScaleEdited);
  assert(ow.uiScaleEdit.getParent().getParent() is ow.uiScaleCard);
  assert(ow.optionsUiScaleLabel.name == "optionsUiScaleLabel");
  assert(ow.optionsUiScaleLabel.getParent().getParent()
    is ow.optionsAppearancePage);
  assert(ow.optionsAppearancePage.name == "optionsAppearancePage");
  assert(ow.optionsThemeCombo.getParent().getParent()
    is ow.optionsAppearancePage);
  assert(ow.getThemeTracker().getModel().items
    == ["Dark", "Light", "Light, high contrast"]);
  assert(ow.optionsControlLookCombo.getParent().getParent()
    is ow.optionsAppearancePage);
  assert(ow.getControlLookTracker().getModel().items
    == ["3D relief", "Flat"]);
  assert(ow.optionsMouseOpenActionCombo.getParent().getParent()
    is ow.optionsAppearancePage);
  assert(ow.getMouseOpenActionTracker().getModel().items
    == ["Double-click", "Single-click"]);
  assert(ow.optionsUiScaleAdjustBtn.name == "optionsUiScaleAdjustBtn");
  assert(ow.optionsUiScaleAdjustBtn.components.pressAction.event
    == ev.uiScaleAdjust);
  assert(ow.optionsEncodePage.name == "optionsEncodePage");
  assert(ow.optionsRotatePage.name == "optionsRotatePage");
  assert(ow.optionsFlipHorizontalCheckbox.getParent() is ow.optionsRotatePage);
  assert(ow.optionsFlipVerticalCheckbox.getParent() is ow.optionsRotatePage);
  assert(ow.optionsRotateCheckbox.getParent().getParent()
    is ow.optionsRotatePage);
  assert(ow.optionsRotateCombo.getParent() is
    ow.optionsRotateCheckbox.getParent());
  assert(!ow.optionsRotateCombo.inputEnabled);
  assert(ow.optionsCopyAudioCheckbox.getParent() is ow.optionsEncodePage);
  assert(ow.optionsContainerCombo.getParent().getParent()
    is ow.optionsEncodePage);
  assert(ow.optionsVideoCodecCombo.getParent().getParent()
    is ow.optionsEncodePage);
  assert(ow.optionsAudioCodecCombo.getParent().getParent()
    is ow.optionsEncodePage);
  assert(ow.getContainerTracker().getModel().items
    == [".mp4", ".webm", ".mkv", ".mov"]);
  assert(ow.getProresProfileTracker().getModel().items
    == ["LT", "Proxy", "Standard"]);
  assert(!ow.optionsProresProfileCombo.visible);

  // The shown dialog scopes focus to its Close button and text box.
  showDialog(ui, ow.helpCard);
  assert(layer.visible && ow.helpCard.visible);
  ui.focusWidget(ow.helpTextBox);
  assert(ui.getFocusedWidget() is ow.helpTextBox);
  assert(ui.focusGroupWithName("dialogLayer"));
  assert(ui.getFocusedWidget() is ow.helpTextBox); // remembered member
  // The info card is hidden, so it is not in the focus scope.
  ui.focusWidget(ow.infoTextBox);
  assert(ui.getFocusedWidget() is ow.helpTextBox);
  ui.clearFocus();
  closeAllDialogs(ui);
  assert(!layer.visible && !ow.helpCard.visible);
  assert(ow.helpTextBox.components.size.width.mode == SizingMode.fraction);
  assert(ow.helpTextBox.components.size.height.mode == SizingMode.fraction);
  assert(ow.infoTextBox.components.size.width.mode == SizingMode.fraction);
  assert(ow.infoTextBox.components.size.height.mode == SizingMode.fraction);

  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );
  assert(stbv !is null);
  assert(stbv.scrollArea(ow.helpTextBox).components.scrollableArea !is null);
  assert(stbv.scrollArea(ow.infoTextBox).components.scrollableArea !is null);
  assert(stbv.textView(ow.helpTextBox).components.textView !is null);
  assert(stbv.textView(ow.infoTextBox).components.textView !is null);
  assert(ow.exportLogBox.components.size.width.mode == SizingMode.fraction);
  assert(ow.exportLogBox.components.size.height.mode == SizingMode.fraction);
  assert(ow.exportProgressBar.components.customDraw !is null);
  // Controls in resizable cards keep their height but not their width.
  foreach (control; [ow.jumpEdit, ow.optionsKeepAudioCheckbox,
      ow.optionsCropPadCheckbox]) {
    assert(control.components.size.width.mode == SizingMode.fraction);
    assert(control.components.size.height.mode == SizingMode.fixed);
  }
  assert(ow.exportActionButton.components.textLabel.caption == "Cancel");

  assert(stbv.textView(ow.exportLogBox).components.textView !is null);

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(root);
}

// Options tab buttons size their width to their captions.
unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.tabcontrol : TabControlWidgetView,
    tabControlWidgetViewName;
  import yguilib.controls.ui_layers : createDialogLayer,
    createPopupMenuLayer;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget_view : findWidgetView;
  import yvidtrim.commands : registerYvidtrimCommands;
  import yvidtrim.model : OptionsTab;

  assert(optionsTabNames.length == OptionsTab.max + 1);
  auto ui = makeHeadlessUiSystem();
  registerYvidtrimCommands(ui);
  registerStandardControls(ui);
  auto root = WidgetBuilder.make(ui)
    .name("testRoot")
    .rect(RectF(0, 0, 1280, 720))
    .build();
  createDialogLayer(ui, root);
  createPopupMenuLayer(ui, root);
  auto ow = buildOverlays(ui, OverlayEvents.init);

  auto tcv = findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName);
  assert(tcv !is null);
  Widget tabs = tcv.tabsContainer(ow.optionsTabControl);
  auto provider = tabs.components.widgetArray.provider;
  foreach (i; 0 .. optionsTabNames.length) {
    provider.addWidget(tabs);
    provider.updateWidgetAt(tabs.getChildren()[i], i);
    assert(tabs.getChildren()[i].components.size.width.mode
      == SizingMode.auto_);
  }
}

// Access keys: the letters of each dialog and Options page, none of which is
// used twice there.
unittest {
  import std.algorithm.searching : canFind;
  import std.format : format;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.ui_layers : createDialogLayer,
    createPopupMenuLayer;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.commands : registerYvidtrimCommands;

  auto ui = makeHeadlessUiSystem();
  registerYvidtrimCommands(ui);
  registerStandardControls(ui);
  auto root = WidgetBuilder.make(ui)
    .name("testRoot")
    .rect(RectF(0, 0, 1280, 720))
    .build();
  createDialogLayer(ui, root);
  createPopupMenuLayer(ui, root);
  auto ow = buildOverlays(ui, OverlayEvents.init);

  // Keys in tree order; those of hidden controls count too.
  string keysOf(Widget w) {
    string keys;
    if (const comp = w.components.accessKey) {
      keys ~= comp.key;
    }
    foreach (child; w.getChildren()) {
      keys ~= keysOf(child);
    }
    return keys;
  }

  void check(Widget page, string expected) {
    const string keys = keysOf(page);
    assert(keys == expected, format("%s: %s", page.name, keys));
    foreach (i, key; keys) {
      assert(!keys[i + 1 .. $].canFind(key),
        format("%s: %s is used twice", page.name, key));
    }
  }

  check(ow.jumpCard, "co");
  check(ow.optionsBasicPage, "krdaob");
  check(ow.optionsCropPage, "csxywhp");
  check(ow.optionsScalePage, "swhkp");
  check(ow.optionsRotatePage, "hvr");
  check(ow.optionsEncodePage, "fvqpabc");
  check(ow.optionsAppearancePage, "tcoa");
  check(ow.uiScaleCard, "co");
  check(ow.exportCard, "c");
  // Keys outside the pages would clash with those of a page.
  check(ow.optionsCard.getChildren()[0], "");
  check(ow.optionsTabControl, "");

  void checkFocuses(Widget field, string labelName) {
    Widget label;
    foreach (w; field.getParent().getChildren()) {
      if (w.name == labelName) {
        label = w;
      }
    }
    assert(label !is null, labelName);
    const comp = label.components.accessKey;
    assert(comp.action == AccessKey.Action.focus && comp.target is field);
  }
  checkFocuses(ow.optionsCropXEdit, "optionsCropXLabel");
  checkFocuses(ow.optionsCropHEdit, "optionsCropHLabel");
  checkFocuses(ow.optionsScaleWEdit, "optionsScaleWLabel");
  checkFocuses(ow.optionsContainerCombo, "optionsContainerLabel");
  checkFocuses(ow.optionsVideoQualityEdit, "optionsVideoQualityLabel");
  checkFocuses(ow.optionsProresProfileCombo, "optionsProresProfileLabel");
  checkFocuses(ow.optionsAudioBitrateEdit, "optionsAudioBitrateLabel");
  checkFocuses(ow.optionsThemeCombo, "optionsThemeLabel");
  checkFocuses(ow.optionsControlLookCombo, "optionsControlLookLabel");
  checkFocuses(ow.optionsMouseOpenActionCombo, "optionsMouseOpenActionLabel");
}
