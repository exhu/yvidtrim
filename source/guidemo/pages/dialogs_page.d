/**
 * dialogs_page.d - Page 15 showcase for nested modal dialogs
 * (`yguilib.controls.dialog`) on the shared dialog layer: an "Export
 * settings" dialog opens a nested file name dialog that hides it and
 * restates its context; closing the nested one shows the first again. The
 * controls of both dialogs have access keys (Alt+letter, `AccessKey`).
 *
 * ```
 * dialogLayer (backdrop)
 *  +-- dialogsExportCard  "Export settings"         (dialog A)
 *  +-- dialogsFileCard    "Export: file name"       (dialog B)
 * ```
 */
module guidemo.pages.dialogs_page;

import guidemo.common : bodyTextColor, hintTextColor, makeSectionCard;
import guidemo.model : DialogsPageModel;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.checkbox : CheckboxBuilder;
import yguilib.controls.checkbox_model : CheckboxStateModel;
import yguilib.controls.options : ActivationOptions, SizeOptions;
import yguilib.controls.dialog : DialogCardBuilder, DialogHeaderBuilder;
import yguilib.controls.resize_grip : ResizeGripBuilder,
  resizeGripWidgetViewName;
import yguilib.controls.text_input : TextInputBuilder;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle, ModelReader;
import yguilib.render.render_types : RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_sync : updateCaption;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.input_comp : AccessKey;
import yguilib.widgets.layout_comp : AlignItems, JustifyContent;
import yguilib.widgets.text_edit_comp : TextEditModel;

/// Event ids emitted by the Page 15 widgets and dialogs.
struct DialogsPageEvents {
  EventId openExport;
  EventId backdropToggle;
  EventId openFile;
  EventId chooseFile;
  EventId close;
  /// The title field of dialog A was edited (`TextEditPayload`).
  EventId titleEdited;
  EventId keepToggle;
  EventId checkAudio;
  EventId checkVideo;
}

/// File name picked by the nested dialog's "Use" button.
enum string dialogsSampleFileName = "clip-001.mp4";

/// Page 15 widget container showcasing nested modal dialogs.
final class DialogsPage {
  @disable this();

  /// Constructs DialogsPage with a read-only model `reader`.
  /// The dialogs are built on `ui.getDialogLayer()`, which must exist, as
  /// must the standard controls.
  this(
    UiSystem ui,
    Widget parent,
    ModelReader!DialogsPageModel reader
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    assert(ui.getDialogLayer() !is null, "the dialog layer must exist");
    this.ui = ui;
    fEvents = ui.getEvents().registerSet!DialogsPageEvents("guidemo.dialogs");
    fReader = reader;
    auto titleModel = new TextEditModel();
    keepModel = new CheckboxStateModel();
    root = WidgetBuilder.make(ui)
      .parent(parent)
      .name("dialogsPage")
      .rect(RectF(0, 0, 1280, 720))
      .build();
    fTitleHandle = ui.getModelStore().registerForWidget(root, titleModel);
    copyToControlModels(fReader.get(), fTitleHandle, keepModel);

    buildOpenSection();
    buildLogSection();
    buildExportDialog();
    buildFileDialog();
    if (!fReader.getSlotId().isNull) {
      ui.getModelStore().watchWidgetView(fReader.getSlotId(), root, &update);
    }
  }

  invariant {
    assert(root !is null);
    assert(exportCard !is null);
    assert(fileCard !is null);
    assert(keepModel !is null);
  }

  /// Sets the models of the title field and the checkbox from the page model.
  /// Call from `Controller.onModelsChanged()`, never from view `update()`.
  void syncControlModels() {
    copyToControlModels(fReader.get(), fTitleHandle, keepModel);
  }

  /// Syncs the log label and the export dialog's file label from the model.
  void update() {
    if (!fReader.changed()) {
      return;
    }
    updateCaption(logLabel, getLogText());
    updateCaption(exportFileLabel, getExportFileText());
  }

  /// Returns the log text: last event, backdrop mode, chosen file name.
  string formatLog() {
    return getLogText();
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    import std.format : format;

    const auto m = fReader.get();
    return format(
      "Last: %s | Backdrop click: %s",
      m.lastEvent,
      backdropModeText(m.backdropCloses)
    );
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Returns dialog A ("Export settings").
  Widget getExportDialog() {
    return exportCard;
  }

  /// Returns dialog B (the nested file name dialog).
  Widget getFileDialog() {
    return fileCard;
  }

  /// Returns the label of dialog A showing the chosen file name.
  Widget getExportFileLabelWidget() {
    return exportFileLabel;
  }

  /// Returns the log label.
  Widget getLogLabelWidget() {
    return logLabel;
  }

  /// Returns whether the page is visible.
  bool getVisible() const {
    return root.visible;
  }

private:
  /// Static, as the constructor calls it before the invariant holds.
  static void copyToControlModels(
    const DialogsPageModel m,
    ref ModelHandle!TextEditModel titleHandle,
    CheckboxStateModel keepModel
  ) {
    keepModel.setChecked(m.keepSubtitles);
    if (titleHandle.get().text == m.title) {
      return;
    }
    titleHandle.mutate((edit) {
      edit.text = m.title;
      edit.cursor = m.title.length;
      edit.selStart = m.title.length;
      edit.selEnd = m.title.length;
    });
  }

  /// `formatLog` without the invariant check (usable while building).
  string getLogText() {
    import std.format : format;

    const auto m = fReader.get();
    return format(
      "Last event: %s\nBackdrop click: %s\nFile name: %s",
      m.lastEvent,
      backdropModeText(m.backdropCloses),
      fileNameText(m.fileName)
    );
  }

  string getExportFileText() {
    return "Output file: " ~ fileNameText(fReader.get().fileName);
  }

  static string fileNameText(string fileName) {
    return fileName.length > 0 ? fileName : "(not selected)";
  }

  static string backdropModeText(bool closes) {
    return closes ? "closes the top dialog" : "ignored";
  }

  void buildOpenSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 605, 360),
      "1. Nested dialogs (one visible at a time)",
      "dialogsOpenCard"
    );
    ButtonBuilder open;
    open.name("dialogsOpenExportBtn")
      .text("Export settings...").sizing(SizeOptions.fixed(190.0f, 34.0f))
      .activation(ActivationOptions.fromAction(fEvents.openExport))
      .build(ui, card, RectF(16, 40, 190, 34));
    ButtonBuilder toggle;
    toggle.name("dialogsBackdropToggleBtn")
      .text("Toggle backdrop click").sizing(SizeOptions.fixed(190.0f, 34.0f))
      .activation(ActivationOptions.fromAction(fEvents.backdropToggle))
      .build(ui, card, RectF(222, 40, 190, 34));
    makeInfoLabel(
      card,
      "dialogsHint",
      RectF(16, 90, 570, 256),
      "- \"Export settings...\" opens dialog A; its \"Choose file name...\"\n" ~
        "  opens dialog B, which hides A and restates the context.\n" ~
        "- Closing B (Close, Esc, \"Use\" or the backdrop) shows A again.\n" ~
        "- Esc or Close closes the top dialog only.\n" ~
        "- A backdrop click closes the top dialog or is ignored\n" ~
        "  (\"Toggle backdrop click\"); it never reaches the page.\n" ~
        "- Tab / Shift+Tab move focus inside the visible dialog.\n" ~
        "- Enter presses the default button \"Use\" of dialog B.\n" ~
        "- Hold Alt in a dialog to underline the access keys. In A, Alt+T\n" ~
        "  focuses the title, Alt+K toggles the checkbox, Alt+F presses\n" ~
        "  \"Choose file name...\"; Alt+C moves between the two \"Check\"\n" ~
        "  buttons that share it. In B, Alt+U presses \"Use\"."
    );
  }

  void buildLogSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(655, 68, 605, 360),
      "Events",
      "dialogsLogCard"
    );
    logLabel = makeInfoLabel(
      card,
      "dialogsLogLabel",
      RectF(16, 38, 570, 80),
      getLogText()
    );
  }

  /// Builds dialog A: header, explanation, file label, title field, checkbox,
  /// button row.
  void buildExportDialog() {
    DialogCardBuilder cb;
    exportCard = cb.name("dialogsExportCard")
      .size(520.0f, 270.0f)
      .build(ui, ui.getDialogLayer());
    DialogHeaderBuilder hb;
    hb.name("dialogsExportHeader")
      .title("Export settings")
      .closeEvent(fEvents.close)
      .build(ui, exportCard);
    makeBodyLabel(
      exportCard,
      "dialogsExportText",
      "Export the trimmed clip with the current settings."
    );
    exportFileLabel = makeBodyLabel(
      exportCard,
      "dialogsExportFile",
      getExportFileText()
    );
    buildTitleRow();
    buildKeepRow();
    auto row = makeButtonRow(exportCard, "dialogsExportButtons");
    buildCheckButton(
      row, "dialogsCheckAudioBtn", "Check audio", fEvents.checkAudio
    );
    buildCheckButton(
      row, "dialogsCheckVideoBtn", "Check video", fEvents.checkVideo
    );
    ButtonBuilder choose;
    choose.name("dialogsChooseFileBtn")
      .text("Choose file name...").sizing(SizeOptions.fixed(190.0f, 34.0f))
      .activation(ActivationOptions.fromAction(fEvents.openFile))
      .accessKey('f')
      .build(ui, row, RectF(0, 0, 190, 34));
    if (ui.getWidgetViews().findByName(resizeGripWidgetViewName) !is null) {
      ResizeGripBuilder grip;
      grip.name("dialogsExportResizeGrip")
        .minSize(420.0f, 240.0f)
        .build(ui, exportCard);
    }
  }

  /// Builds the title field of dialog A; its label has the access key.
  void buildTitleRow() {
    auto row = makeRow(
      exportCard, "dialogsTitleRow", 32.0f, JustifyContent.start
    );
    auto label = WidgetBuilder.make(ui)
      .parent(row)
      .name("dialogsTitleLabel")
      .autoSize()
      .text("Title")
      .textColor(bodyTextColor)
      .fontSize(14.0f)
      .build();
    TextInputBuilder b;
    auto field = b.name("dialogsTitleEdit")
      .modelHandle(fTitleHandle)
      .editedEvent(fEvents.titleEdited)
      .contextMenu(false)
      .sizing(SizeOptions().withFractionWidth(1.0f).withFixedHeight(32.0f))
      .build(ui, row, RectF(0, 0, 420, 32));
    label.components.accessKey = AccessKey.focusing('t', field);
  }

  void buildKeepRow() {
    auto row = makeRow(
      exportCard, "dialogsKeepRow", 28.0f, JustifyContent.start
    );
    CheckboxBuilder b;
    b.name("dialogsKeepCb")
      .text("Keep subtitles")
      .model(keepModel)
      .activation(ActivationOptions.fromAction(fEvents.keepToggle))
      .accessKey('k')
      .build(ui, row, RectF(0, 0, 150, 28));
  }

  /// Builds one of the buttons of dialog A that share the access key C.
  void buildCheckButton(
    Widget row, string btnName, string caption, EventId event
  ) {
    ButtonBuilder b;
    b.name(btnName)
      .text(caption)
      .sizing(SizeOptions()
        .withAutoWidth().withMinWidth(110.0f).withFixedHeight(34.0f))
      .activation(ActivationOptions.fromAction(event))
      .accessKey('c')
      .build(ui, row, RectF(0, 0, 110, 34));
  }

  /// Builds dialog B, whose text restates the context of dialog A.
  void buildFileDialog() {
    DialogCardBuilder cb;
    fileCard = cb.name("dialogsFileCard")
      .size(520.0f, 200.0f)
      .build(ui, ui.getDialogLayer());
    DialogHeaderBuilder hb;
    hb.name("dialogsFileHeader")
      .title("Export: file name")
      .closeEvent(fEvents.close)
      .build(ui, fileCard);
    makeBodyLabel(
      fileCard,
      "dialogsFileText",
      "Select file name to store the exported video as..."
    );
    auto row = makeButtonRow(fileCard, "dialogsFileButtons");
    ButtonBuilder use;
    use.name("dialogsUseFileBtn")
      .text("Use " ~ dialogsSampleFileName)
      .sizing(SizeOptions.fixed(190.0f, 34.0f))
      .activation(ActivationOptions.fromAction(fEvents.chooseFile))
      .defaultButton(true)
      .accessKey('u')
      .build(ui, row, RectF(0, 0, 190, 34));
  }

  /// Builds a full-width, auto-height multiline label in a dialog card.
  Widget makeBodyLabel(Widget card, string labelName, string caption) {
    return WidgetBuilder.make(ui)
      .parent(card)
      .name(labelName)
      .rect(RectF(0, 0, card.rect.width - 32.0f, 20.0f))
      .fractionWidth(1.0f)
      .minWidth(1.0f)
      .autoHeight()
      .text(caption)
      .textColor(bodyTextColor)
      .fontSize(14.0f)
      .multiline(true)
      .build();
  }

  /// Builds a right-aligned, full-width button row in a dialog card.
  Widget makeButtonRow(Widget card, string rowName) {
    return makeRow(card, rowName, 34.0f, JustifyContent.end);
  }

  /// Builds a full-width row in a dialog card.
  Widget makeRow(
    Widget card, string rowName, float height, JustifyContent justify
  ) {
    return WidgetBuilder.make(ui)
      .parent(card)
      .name(rowName)
      .rect(RectF(0, 0, card.rect.width - 32.0f, height))
      .fractionWidth(1.0f)
      .fixedHeight(height)
      .flexRow()
      .gap(10.0f)
      .justify(justify)
      .alignItems(AlignItems.center)
      .build();
  }

  Widget makeInfoLabel(
    Widget card,
    string labelName,
    RectF rect,
    string caption
  ) {
    return WidgetBuilder.make(ui)
      .parent(card)
      .name(labelName)
      .rect(rect)
      .text(caption)
      .textColor(hintTextColor)
      .fontSize(13.0f)
      .multiline(true)
      .build();
  }

  UiSystem ui;
  const DialogsPageEvents fEvents;
  ModelReader!DialogsPageModel fReader;
  ModelHandle!TextEditModel fTitleHandle;
  CheckboxStateModel keepModel;
  Widget root;
  Widget logLabel;
  Widget exportCard;
  Widget exportFileLabel;
  Widget fileCard;
}

////// TESTS /////

// The page builds both hidden dialogs on the dialog layer, all named.
unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.ui_layers : createDialogLayer;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  auto parent = WidgetBuilder.make(ui)
    .name("testRoot")
    .rect(RectF(0, 0, 1280, 720))
    .build();
  auto layer = createDialogLayer(ui, parent);
  auto handle = ui.getModelStore().createShared!DialogsPageModel();
  auto page = new DialogsPage(ui, parent, handle.reader());
  assert(page.getExportDialog().getParent() is layer);
  assert(page.getFileDialog().getParent() is layer);
  assert(!page.getExportDialog().visible && !page.getFileDialog().visible);
  assert(page.getExportFileLabelWidget().components.textLabel.caption ==
    "Output file: (not selected)");

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(page.getRootWidget());
  verifyAllNamed(layer);
}
