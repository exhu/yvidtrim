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
import yguilib.controls.combobox : ComboBoxBuilder, ComboBoxModel;
import yguilib.controls.dialog : DialogCardBuilder, DialogHeaderBuilder,
  TextDialogBuilder, TextDialogWidgets;
import yguilib.controls.scrollable_textbox : ScrollableTextBoxModel;
import yguilib.controls.tabbed_panel : TabbedPanel, TabbedPanelBuilder;
import yguilib.controls.text_input : TextInputBuilder;
import yguilib.controls.virtlist : VirtListBuilder, VirtListModel;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.render.renderer : Renderer;
import yguilib.render.canvas : Canvas;
import yguilib.render.path2d : Path2d;
import yguilib.render.canvas_types : FillStyle;
import yguilib.render.render_types : RectF;
import yguilib.style : DialogStyle, TabbedPanelStyle, VirtListStyle;
import yguilib.theme : ColorRole, ThemeColor, ThemeKind, ThemeModel;
import yguilib.uisystem : UiSystem;
import yguilib.utils.uiscale : UiScaleCommands;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.widget_sync : updateCaption;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.text_edit_comp : TextEditModel;
import yguilib.widgets.layout_comp : AlignItems, Anchor, Dimension,
  FlexDirection, Insets, JustifyContent, SizingMode;
import yguilib.widgets.virtlist_comp : VirtListProvider;
import yvidtrim.commands : YvidtrimCommands;
import yvidtrim.reencode : extensionFromContainer, ReencodeContainer,
  RotateAngle;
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
    ~ line(c.options, "Open Export Options popup")
    ~ line(c.cropSelect, "Select crop area on the video")
    ~ line(c.info, "Open Media Information popup")
    ~ line(c.help, "Open Keyboard Shortcuts Help popup")
    ~ line(c.escape, "Close popup, or exit fullscreen when none is open")
    ~ line(c.quit, "Quit (dumps unexported changed marks on exit)")
    ~ "\n"
    ~ "KEYBOARD FOCUS (popups only)\n"
    ~ "  Tab / Shift+Tab  Focus next / previous popup control\n"
    ~ "  F6 / Shift+F6    Focus next / previous popup area\n"
    ~ "  Enter / Space    Press the focused popup button\n"
    ~ "\n"
    ~ "MOUSE CONTROLS\n"
    ~ "  Video wheel      Zoom at the pointer (also two-finger pinch)\n"
    ~ "  Video drag       Pan a zoomed video (left or middle button)\n"
    ~ "  Timeline bar     Click or drag thumb to seek; arrows step 1 frame\n"
    ~ "  Transport bar    Transport, marks, loop, mute, full, Info, ? buttons\n"
    ~ "  Hover hints      Hover buttons or truncated filename for tooltips\n"
    ~ "  Popups           Scroll: j/k, Up/Down, PgUp/PgDn, Ctrl+Home/End,\n"
    ~ "                   wheel, or scrollbar; click backdrop/Close"
    ~ "\n\n" ~ yvidtrimAboutText();
}

/// VirtListProvider backing the Export output log with O(1) line recycling.
final class ExportLogProvider : VirtListProvider {
public:
  @disable this();

  /// Constructs an `ExportLogProvider` creating row widgets via `ui`.
  this(UiSystem ui) {
    assert(ui !is null, "UiSystem must not be null");
    fUi = ui;
  }

  invariant {
    assert(fUi !is null);
  }

  /// Appends `lines` to the log buffer.
  void appendLines(const(string)[] lines) {
    if (lines.length == 0) {
      return;
    }
    fLines.reserve(fLines.length + lines.length);
    foreach (line; lines) {
      fLines ~= line;
    }
  }

  /// Clears all buffered log lines.
  void clear() {
    fLines = null;
  }

  /// Number of buffered log lines.
  size_t getCount() const {
    return fLines.length;
  }

  /// Creates one reusable log line widget attached to `parent` (`@nullable`).
  Widget createItem(Widget parent) {
    return WidgetBuilder.make(fUi)
      .parent(parent)
      .name("exportLogLine")
      .rect(RectF(0, 0, 900, 20))
      .autoWidth()
      .minWidth(100.0f)
      .fixedHeight(20.0f)
      .paddingVh(2.0f, 6.0f)
      .text("")
      .textColor(ThemeColor.fromRole(ColorRole.text))
      .fontSize(12.0f)
      .textAlign(TextLabel.Alignment.left)
      .ellipsis(false)
      .build();
  }

  /// Binds log line `index` onto reusable row widget `w` (`@nullable`).
  void bindItem(Widget w, size_t index) {
    updateCaption(w, index < fLines.length ? fLines[index] : "");
  }

  override Widget createWidget(Widget parent) {
    return createItem(parent);
  }

  override void updateWidgetAt(Widget w, size_t index) {
    bindItem(w, index);
  }

  override void onWidgetRecycled(Widget w) {
  }

private:
  UiSystem fUi;
  string[] fLines;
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

  Widget optionsCard;
  Widget optionsTabControl;
  Widget optionsPageSwitcher;
  Widget optionsBasicPage;
  Widget optionsCropPage;
  Widget optionsKeepAudioCheckbox;
  Widget optionsExportDumpsCheckbox;
  Widget optionsReencodeCheckbox;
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
  Widget optionsCopyAudioCheckbox;
  Widget optionsAppearancePage;
  Widget optionsThemeCombo;

  Widget exportCard;
  Widget exportTitleLabel;
  Widget exportStepLabel;
  Widget exportVirtList;
  ExportLogProvider exportLogProvider;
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

  /// Tracked Export log VirtList model (initialized by `buildOverlays`).
  ref ModelTracker!VirtListModel getExportListTracker() return {
    return fExportListTracker.get;
  }

  /// Tracked container combobox model (initialized by `buildOverlays`);
  /// items follow the `ReencodeContainer` members.
  ref ModelTracker!ComboBoxModel getContainerTracker() return {
    return fContainerTracker.get;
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

  /// Options dialog tabbed panel (initialized by `buildOverlays`).
  ref TabbedPanel getOptionsTabs() return {
    return fOptionsTabs.get;
  }

private:
  Nullable!TabbedPanel fOptionsTabs;
  Nullable!(ModelTracker!ComboBoxModel) fContainerTracker;
  Nullable!(ModelTracker!ComboBoxModel) fRotateTracker;
  Nullable!(ModelTracker!ComboBoxModel) fThemeTracker;
  Nullable!(ModelTracker!ScrollableTextBoxModel) fHelpTextBoxTracker;
  Nullable!(ModelTracker!ScrollableTextBoxModel) fInfoTextBoxTracker;
  Nullable!(ModelTracker!TextEditModel) fJumpEditTracker;
  Nullable!(ModelTracker!VirtListModel) fExportListTracker;
  Nullable!(ModelTracker!TextEditModel) fCropXEditTracker;
  Nullable!(ModelTracker!TextEditModel) fCropYEditTracker;
  Nullable!(ModelTracker!TextEditModel) fCropWEditTracker;
  Nullable!(ModelTracker!TextEditModel) fCropHEditTracker;
  Nullable!(ModelTracker!TextEditModel) fScaleWEditTracker;
  Nullable!(ModelTracker!TextEditModel) fScaleHEditTracker;
  Nullable!(ModelTracker!TextEditModel) fUiScaleEditTracker;
}

/// Event ids wired into the modal overlay cards.
struct OverlayEvents {
  EventId close;
  EventId jumpEdited;
  EventId exportLogChanged;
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
  EventId rotateAngleChanged;
  EventId themeChanged;
}

/**
 * Builds the hidden modal dialog cards (`helpCard`, `infoCard`,
 * `jumpCard`, `optionsCard`, `exportCard`, `uiScaleCard`) under the shared
 * dialog layer `ui.getDialogLayer()`, which must exist (see
 * `yguilib.controls.ui_layers`). Show them with `showDialog`.
 */
OverlayWidgets buildOverlays(UiSystem ui, in OverlayEvents events) {
  assert(ui !is null, "UiSystem must not be null");
  Widget layer = ui.getDialogLayer();
  assert(layer !is null, "dialog layer must exist before the overlays");

  OverlayWidgets ow;
  buildHelpOverlay(ui, layer, events.close, ow);
  buildInfoOverlay(ui, layer, events.close, ow);
  buildJumpOverlay(ui, layer, events.close, events.jumpEdited, ow);
  buildOptionsOverlay(ui, layer, events, ow);
  buildExportOverlay(
    ui, layer, events.exportLogChanged, events.exportAction, ow
  );
  buildUiScaleOverlay(ui, layer, events, ow);
  return ow;
}

private:

void buildHelpOverlay(
  UiSystem ui,
  Widget layer,
  EventId closeEvent,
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
    .closeEvent(closeEvent)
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

void buildJumpOverlay(
  UiSystem ui,
  Widget layer,
  EventId closeEvent,
  EventId jumpEditedEvent,
  ref OverlayWidgets ow
) {
  DialogCardBuilder cb;
  ow.jumpCard = cb.name("jumpCard")
    .autoSize(jumpCardWidth)
    .build(ui, layer);
  DialogHeaderBuilder hb;
  hb.name("jumpHeader")
    .title("Jump to timecode")
    .closeButtonName("jumpCloseBtn")
    .closeEvent(closeEvent)
    .build(ui, ow.jumpCard);

  auto tracker = ModelTracker!TextEditModel(new TextEditModel());
  ow.fJumpEditTracker = ModelTracker!TextEditModel.from(tracker);
  TextInputBuilder eb;
  ow.jumpEdit = eb.name("jumpEdit")
    .tracker(ow.getJumpEditTracker())
    .editedEvent(jumpEditedEvent)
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
}

/// Captions of the Options tabs, in the order of `OptionsTab`.
immutable string[] optionsTabNames = [
  "Basic", "Crop", "Scale", "Flip/Rotate", "Encode", "Appearance",
];
/// Width of an Options tab button; fits the longest caption.
enum float optionsTabWidth = 106.0f;
/// Minimum width of the Options dialog card, which holds all tab buttons (and
/// must fit in a window 800 wide); wider content grows it.
enum float optionsCardMinWidth = optionsTabNames.length * optionsTabWidth
  + (optionsTabNames.length - 1) * TabbedPanelStyle.init.tabGap
  + 2.0f * (DialogStyle.init.cardPadding + DialogStyle.init.cardBorderWidth);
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

/// Builds a captioned numeric input; `namePrefix` starts its widget names.
Widget buildNumberField(
  UiSystem ui,
  Widget row,
  string namePrefix,
  string labelText,
  EventId editedEvent,
  ref Nullable!(ModelTracker!TextEditModel) trackerSlot
) {
  WidgetBuilder.make(ui)
    .parent(row)
    .name(namePrefix ~ "Label")
    .rect(RectF(0, 0, 14, 20))
    .autoSize()
    .text(labelText)
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .build();

  auto tracker = ModelTracker!TextEditModel(new TextEditModel());
  trackerSlot = ModelTracker!TextEditModel.from(tracker);
  TextInputBuilder eb;
  return eb.name(namePrefix ~ "Edit")
    .tracker(trackerSlot.get())
    .editedEvent(editedEvent)
    .contextMenu(false)
    .build(ui, row, RectF(0, 0, numberFieldWidth, numberFieldHeight));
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
    .build(ui, cropRow, RectF(0, 0, 84.0f, 28.0f));

  auto fieldsRow = buildOptionsRow(ui, parent, "optionsCropFieldsRow");

  ow.optionsCropXEdit = buildNumberField(
    ui, fieldsRow, "optionsCropX", "X", events.cropXEdited,
    ow.fCropXEditTracker
  );
  ow.optionsCropYEdit = buildNumberField(
    ui, fieldsRow, "optionsCropY", "Y", events.cropYEdited,
    ow.fCropYEditTracker
  );
  ow.optionsCropWEdit = buildNumberField(
    ui, fieldsRow, "optionsCropW", "W", events.cropWEdited,
    ow.fCropWEditTracker
  );
  ow.optionsCropHEdit = buildNumberField(
    ui, fieldsRow, "optionsCropH", "H", events.cropHEdited,
    ow.fCropHEditTracker
  );

  ow.optionsCropWarnLabel =
    buildSizeWarnLabel(ui, parent, "optionsCropWarnLabel");

  CheckboxBuilder padCb;
  ow.optionsCropPadCheckbox = padCb
    .name("optionsCropPadCheckbox")
    .text("Pad to even (pad filter)")
    .activation(ActivationOptions.fromCommand(cmds.cropPadEven))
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
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));

  auto fieldsRow = buildOptionsRow(ui, parent, "optionsScaleFieldsRow");
  ow.optionsScaleWEdit = buildNumberField(
    ui, fieldsRow, "optionsScaleW", "W", events.scaleWEdited,
    ow.fScaleWEditTracker
  );
  ow.optionsScaleHEdit = buildNumberField(
    ui, fieldsRow, "optionsScaleH", "H", events.scaleHEdited,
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
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));

  ow.optionsScaleWarnLabel =
    buildSizeWarnLabel(ui, parent, "optionsScaleWarnLabel");

  CheckboxBuilder padCb;
  ow.optionsScalePadCheckbox = padCb
    .name("optionsScalePadCheckbox")
    .text("Pad to even (pad filter)")
    .activation(ActivationOptions.fromCommand(cmds.scalePadEven))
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
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));

  CheckboxBuilder flipVCb;
  ow.optionsFlipVerticalCheckbox = flipVCb
    .name("optionsFlipVerticalCheckbox")
    .text("Flip vertically")
    .activation(ActivationOptions.fromCommand(cmds.flipVertical))
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));

  auto row = buildOptionsRow(ui, parent, "optionsRotateRow");
  CheckboxBuilder rotateCb;
  ow.optionsRotateCheckbox = rotateCb
    .name("optionsRotateCheckbox")
    .text("Rotate")
    .activation(ActivationOptions.fromCommand(cmds.rotate))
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

/// Builds the Encode page: the container combobox, which starts disabled
/// (re-encoding is off by default), and the audio copy checkbox.
void buildEncodeSection(UiSystem ui, Widget parent, ref OverlayWidgets ow) {
  const cmds = ui.getCommands().getEventRegistry().set!YvidtrimCommands();
  auto row = buildOptionsRow(ui, parent, "optionsContainerRow");

  WidgetBuilder.make(ui)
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
  ow.optionsContainerCombo.inputEnabled = false;
  ow.optionsContainerCombo.update(WidgetUpdateScope.visuals);

  CheckboxBuilder cb;
  ow.optionsCopyAudioCheckbox = cb
    .name("optionsCopyAudioCheckbox")
    .text("Copy original audio stream")
    .activation(ActivationOptions.fromCommand(cmds.copyAudio))
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, parent, RectF(0, 0, optionsInnerWidth, 28.0f));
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
  }
}

/// Builds the "Theme:" label and combobox.
void buildThemeSection(
  UiSystem ui,
  Widget parent,
  in OverlayEvents events,
  ref OverlayWidgets ow
) {
  auto row = buildOptionsRow(ui, parent, "optionsThemeRow");
  WidgetBuilder.make(ui)
    .parent(row)
    .name("optionsThemeLabel")
    .rect(RectF(0, 0, 60.0f, 20.0f))
    .autoSize()
    .text("Theme:")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .build();

  auto model = new ComboBoxModel();
  foreach (kind; EnumMembers!ThemeKind) {
    model.items ~= captionFromThemeKind(kind);
  }
  auto tracker = ModelTracker!ComboBoxModel(model);
  ow.fThemeTracker = ModelTracker!ComboBoxModel.from(tracker);
  ComboBoxBuilder combo;
  ow.optionsThemeCombo = combo
    .name("optionsThemeCombo")
    .tracker(ow.getThemeTracker())
    .changedEvent(events.themeChanged)
    .sizing(SizeOptions().withAutoWidth())
    .build(ui, row, RectF(0, 0, containerComboWidth, 28.0f));
  applyComboPadding(ow.optionsThemeCombo);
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
    .buttonSize(optionsTabWidth, 28.0f)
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
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, ow.optionsBasicPage, RectF(0, 0, optionsInnerWidth, 28.0f));

  CheckboxBuilder dumpCb;
  ow.optionsExportDumpsCheckbox = dumpCb
    .name("optionsExportDumpsCheckbox")
    .text("Export button dumps plan to stdout")
    .activation(ActivationOptions.fromCommand(cmds.exportButtonDumps))
    .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(28.0f))
    .build(ui, ow.optionsBasicPage, RectF(0, 0, optionsInnerWidth, 28.0f));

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
  buildEncodeSection(ui, ow.optionsEncodePage, ow);

  ow.optionsAppearancePage =
    buildOptionsPage(ui, ow.optionsPageSwitcher, "optionsAppearancePage");
  buildThemeSection(ui, ow.optionsAppearancePage, events, ow);
  buildUiScaleSection(ui, ow.optionsAppearancePage, events, ow);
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
}

Widget buildUiScaleButton(
  UiSystem ui,
  Widget row,
  in UiScaleButtonSpec spec
) {
  ButtonBuilder btn;
  return btn.name(spec.name)
    .text(spec.caption)
    .sizing(SizeOptions.fixed(spec.width, spec.height))
    .radius(4.0f)
    .padding(spec.verticalPadding, 4.0f)
    .fontSize(spec.fontSize)
    .activation(ActivationOptions.fromAction(spec.event))
    .build(ui, row, RectF(0, 0, spec.width, spec.height));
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
  auto tracker = ModelTracker!TextEditModel(new TextEditModel());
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
    uiScaleEndWidth, uiScaleEndHeight, 14.0f, 10.0f
  ));
  ow.uiScaleConfirmBtn = buildUiScaleButton(ui, ends, UiScaleButtonSpec(
    "uiScaleConfirmBtn", "Confirm", events.uiScaleConfirm,
    uiScaleEndWidth, uiScaleEndHeight, 14.0f, 10.0f
  ));
}

void buildExportOverlay(
  UiSystem ui,
  Widget layer,
  EventId exportLogChangedEvent,
  EventId exportActionEvent,
  ref OverlayWidgets ow
) {
  DialogCardBuilder cb;
  ow.exportCard = cb.name("exportCard")
    .size(1088.0f, 576.0f)
    .build(ui, layer);
  buildExportHeader(ui, ow);
  buildExportLogList(ui, exportLogChangedEvent, ow);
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

void buildExportLogList(
  UiSystem ui,
  EventId exportLogChangedEvent,
  ref OverlayWidgets ow
) {
  auto listTracker = ModelTracker!VirtListModel(new VirtListModel());
  ow.fExportListTracker = ModelTracker!VirtListModel.from(listTracker);
  ow.exportLogProvider = new ExportLogProvider(ui);

  VirtListStyle listStyle;
  listStyle.scrollbarThickness = 16.0f;
  listStyle.scrollbarGap = 4.0f;
  listStyle.itemGap = 1.0f;
  listStyle.defaultItemMainSize = 20.0f;
  listStyle.cornerRadius = 6.0f;

  VirtListBuilder vb;
  ow.exportVirtList = vb
    .name("exportLogList")
    .modelTracker(ow.getExportListTracker())
    .provider(ow.exportLogProvider)
    .event(exportLogChangedEvent)
    .direction(FlexDirection.column)
    .gap(1.0f)
    .defaultItemSize(20.0f)
    .stretchCrossAxis(false)
    .style(listStyle)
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
  ev.exportLogChanged = ui.getEvents().register(
    "test.overlays.exportLogChanged"
  );
  ev.exportAction = ui.getEvents().register("test.overlays.exportAction");
  ev.jumpEdited = ui.getEvents().register("test.overlays.jumpEdited");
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
  auto ow = buildOverlays(ui, ev);
  assert(layer.getChildren().length == 6);
  assert(layer.getChildren()[0] is ow.helpCard);
  assert(layer.getChildren()[1] is ow.infoCard);
  assert(layer.getChildren()[2] is ow.jumpCard);
  assert(layer.getChildren()[3] is ow.optionsCard);
  assert(layer.getChildren()[4] is ow.exportCard);
  assert(layer.getChildren()[5] is ow.uiScaleCard);
  assert(ow.uiScaleDownBtn.components.pressAction.event == ev.uiScaleDown);
  assert(ow.uiScaleUpBtn.components.pressAction.event == ev.uiScaleUp);
  assert(ow.uiScaleCancelBtn.components.pressAction.event
    == ev.uiScaleCancel);
  assert(ow.uiScaleConfirmBtn.components.pressAction.event
    == ev.uiScaleConfirm);
  assert(ow.jumpCard.name == "jumpCard");
  assert(ow.jumpEdit.name == "jumpEdit");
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
      ow.exportCard, ow.uiScaleCard]) {
    assert(!card.visible);
    assert(card.handleInput);
  }
  Widget helpCloseBtn = ow.helpCard.getChildren()[0].getChildren()[$ - 1];
  assert(helpCloseBtn.name == "helpCloseBtn");
  assert(helpCloseBtn.components.pressAction.event == ev.close);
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
  assert(ow.getThemeTracker().getModel().items == ["Dark", "Light"]);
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
  assert(stbv.textLabel(ow.helpTextBox).components.textLabel.multiline);
  assert(stbv.textLabel(ow.infoTextBox).components.textLabel.multiline);
  assert(ow.exportVirtList.components.size.width.mode == SizingMode.fraction);
  assert(ow.exportVirtList.components.size.height.mode == SizingMode.fraction);
  assert(ow.exportProgressBar.components.customDraw !is null);
  // Controls in resizable cards keep their height but not their width.
  foreach (control; [ow.jumpEdit, ow.optionsKeepAudioCheckbox,
      ow.optionsCropPadCheckbox]) {
    assert(control.components.size.width.mode == SizingMode.fraction);
    assert(control.components.size.height.mode == SizingMode.fixed);
  }
  assert(ow.exportActionButton.components.textLabel.caption == "Cancel");

  ow.exportLogProvider.appendLines(["line 1", "line 2"]);
  assert(ow.exportLogProvider.getCount() == 2);
  auto item = ow.exportLogProvider.createItem(null);
  ow.exportLogProvider.bindItem(item, 1);
  // The list creates its rows during layout, so the test of the whole main
  // view does not see them.
  assert(fixedColorWidgets(item).length == 0);
  assert(item.components.textLabel.caption == "line 2");
  ow.exportLogProvider.clear();
  assert(ow.exportLogProvider.getCount() == 0);

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(root);
}

// Each caption of the Options tabs fits in its button without an ellipsis.
unittest {
  import std.format : format;
  import yguilib.render.font : Font;
  import yguilib.style : TabButtonStyle;
  import yvidtrim.model : OptionsTab;

  enum fontData = import("yguilib/fonts/GoogleSansCode-Regular.ttf");
  const TabButtonStyle style;
  Font font = Font.fromMemory(
    cast(const(void)[]) fontData, style.fontSize, 1.0f
  );
  scope(exit) font.destroy();
  assert(optionsTabNames.length == OptionsTab.max + 1);
  foreach (name; optionsTabNames) {
    const float needed = font.measureText(name).x + style.padding.left
      + style.padding.right + 2.0f * style.borderWidth;
    assert(needed <= optionsTabWidth, format("%s needs %s", name, needed));
  }
}
