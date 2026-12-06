/**
 * dialogs_page.d - Page 15 showcase for nested modal dialogs
 * (`yguilib.controls.dialog`) on the shared dialog layer: an "Export
 * settings" dialog opens a nested file name dialog that hides it and
 * restates its context; closing the nested one shows the first again.
 *
 * ```
 * dialogLayer (backdrop)
 *  +-- dialogsExportCard  "Export settings"         (dialog A)
 *  +-- dialogsFileCard    "Export: file name"       (dialog B)
 * ```
 */
module guidemo.pages.dialogs_page;

import guidemo.legacy_events : registerLegacyEventNames;
import guidemo.common : makeSectionCard;
import guidemo.model : DialogsPageModel;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.dialog : DialogCardBuilder, DialogHeaderBuilder;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.layout_components : AlignItems, JustifyContent;

/// View event names emitted by the Page 15 widgets and dialogs.
enum dialogsOpenExportEvent = "dialogsOpenExport";
enum dialogsBackdropToggleEvent = "dialogsBackdropToggle";
enum dialogsOpenFileEvent = "dialogsOpenFile";
enum dialogsChooseFileEvent = "dialogsChooseFile";
enum dialogsCloseEvent = "dialogsClose";

/// File name picked by the nested dialog's "Use" button.
enum string dialogsSampleFileName = "clip-001.mp4";

/// Page 15 widget container showcasing nested modal dialogs.
final class DialogsPage {
  @disable this();

  /// Constructs DialogsPage with an externally created `modelTracker`.
  /// The dialogs are built on `ui.dialogLayer()`, which must exist.
  this(
    UiSystem ui,
    Widget parent,
    ref ModelTracker!DialogsPageModel modelTracker
  ) {
    registerLegacyEventNames(ui.events());
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    assert(ui.dialogLayer() !is null, "the dialog layer must exist");
    this.ui = ui;
    tracker = ModelTracker!DialogsPageModel.from(modelTracker);
    root = WidgetBuilder.make(ui)
      .parent(parent)
      .name("dialogsPage")
      .rect(RectF(0, 0, 1280, 720))
      .build();

    buildOpenSection();
    buildLogSection();
    buildExportDialog();
    buildFileDialog();
  }

  invariant {
    assert(root !is null);
    assert(exportCard !is null);
    assert(fileCard !is null);
  }

  /// Syncs the log label and the export dialog's file label from the model.
  void update() {
    if (!tracker.update()) {
      return;
    }
    syncCaption(logLabel, logText());
    syncCaption(exportFileLabel, exportFileText());
  }

  /// Returns the log text: last event, backdrop mode, chosen file name.
  string formatLog() {
    return logText();
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    import std.format : format;

    const auto m = tracker.model;
    return format(
      "Last: %s | Backdrop click: %s",
      m.lastEvent,
      backdropModeText(m.backdropCloses)
    );
  }

  /// Returns the page root widget.
  Widget rootWidget() {
    return root;
  }

  /// Returns dialog A ("Export settings").
  Widget exportDialog() {
    return exportCard;
  }

  /// Returns dialog B (the nested file name dialog).
  Widget fileDialog() {
    return fileCard;
  }

  /// Returns the label of dialog A showing the chosen file name.
  Widget exportFileLabelWidget() {
    return exportFileLabel;
  }

  /// Returns the log label.
  Widget logLabelWidget() {
    return logLabel;
  }

  /// Returns whether the page is visible.
  bool visible() const {
    return root.visible;
  }

private:
  /// `formatLog` without the invariant check (usable while building).
  string logText() {
    import std.format : format;

    const auto m = tracker.model;
    return format(
      "Last event: %s\nBackdrop click: %s\nFile name: %s",
      m.lastEvent,
      backdropModeText(m.backdropCloses),
      fileNameText(m.fileName)
    );
  }

  string exportFileText() {
    return "Output file: " ~ fileNameText(tracker.model.fileName);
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
      RectF(20, 68, 605, 300),
      "1. Nested dialogs (one visible at a time)",
      "dialogsOpenCard"
    );
    ButtonBuilder open;
    open.name("dialogsOpenExportBtn")
      .text("Export settings...").fixedSize(190.0f, 34.0f)
      .action(dialogsOpenExportEvent)
      .build(ui, card, RectF(16, 40, 190, 34));
    ButtonBuilder toggle;
    toggle.name("dialogsBackdropToggleBtn")
      .text("Toggle backdrop click").fixedSize(190.0f, 34.0f)
      .action(dialogsBackdropToggleEvent)
      .build(ui, card, RectF(222, 40, 190, 34));
    makeInfoLabel(
      card,
      "dialogsHint",
      RectF(16, 90, 570, 196),
      "- \"Export settings...\" opens dialog A; its \"Choose file name...\"\n" ~
        "  opens dialog B, which hides A and restates the context.\n" ~
        "- Closing B (Close, Esc, \"Use\" or the backdrop) shows A again.\n" ~
        "- Esc or Close closes the top dialog only.\n" ~
        "- A backdrop click closes the top dialog or is ignored\n" ~
        "  (\"Toggle backdrop click\"); it never reaches the page.\n" ~
        "- Tab / Shift+Tab move focus inside the visible dialog."
    );
  }

  void buildLogSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(655, 68, 605, 300),
      "Events",
      "dialogsLogCard"
    );
    logLabel = makeInfoLabel(
      card,
      "dialogsLogLabel",
      RectF(16, 38, 570, 80),
      logText()
    );
  }

  /// Builds dialog A: header, explanation, file label, button row.
  void buildExportDialog() {
    DialogCardBuilder cb;
    exportCard = cb.name("dialogsExportCard")
      .size(520.0f, 230.0f)
      .build(ui, ui.dialogLayer());
    DialogHeaderBuilder hb;
    hb.name("dialogsExportHeader")
      .title("Export settings")
      .closeEvent(dialogsCloseEvent)
      .build(ui, exportCard);
    makeBodyLabel(
      exportCard,
      "dialogsExportText",
      "Export the trimmed clip with the current settings."
    );
    exportFileLabel = makeBodyLabel(
      exportCard,
      "dialogsExportFile",
      exportFileText()
    );
    auto row = makeButtonRow(exportCard, "dialogsExportButtons");
    ButtonBuilder choose;
    choose.name("dialogsChooseFileBtn")
      .text("Choose file name...").fixedSize(190.0f, 34.0f)
      .action(dialogsOpenFileEvent)
      .build(ui, row, RectF(0, 0, 190, 34));
  }

  /// Builds dialog B, whose text restates the context of dialog A.
  void buildFileDialog() {
    DialogCardBuilder cb;
    fileCard = cb.name("dialogsFileCard")
      .size(520.0f, 200.0f)
      .build(ui, ui.dialogLayer());
    DialogHeaderBuilder hb;
    hb.name("dialogsFileHeader")
      .title("Export: file name")
      .closeEvent(dialogsCloseEvent)
      .build(ui, fileCard);
    makeBodyLabel(
      fileCard,
      "dialogsFileText",
      "Select file name to store the exported video as..."
    );
    auto row = makeButtonRow(fileCard, "dialogsFileButtons");
    ButtonBuilder use;
    use.name("dialogsUseFileBtn")
      .text("Use " ~ dialogsSampleFileName).fixedSize(190.0f, 34.0f)
      .action(dialogsChooseFileEvent)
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
      .textColor(ColorF(0.80f, 0.85f, 0.92f, 1.0f))
      .fontSize(14.0f)
      .multiline(true)
      .build();
  }

  /// Builds a right-aligned, full-width button row in a dialog card.
  Widget makeButtonRow(Widget card, string rowName) {
    return WidgetBuilder.make(ui)
      .parent(card)
      .name(rowName)
      .rect(RectF(0, 0, card.rect.width - 32.0f, 34.0f))
      .fractionWidth(1.0f)
      .fixedHeight(34.0f)
      .flexRow()
      .gap(10.0f)
      .justify(JustifyContent.end)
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
      .textColor(ColorF(0.74f, 0.80f, 0.88f, 1.0f))
      .fontSize(13.0f)
      .multiline(true)
      .build();
  }

  /// Sets the caption of `label` (with a text label) when it differs.
  static void syncCaption(Widget label, string caption) {
    auto tl = label.components.textLabel;
    if (tl !is null && tl.caption != caption) {
      tl.caption = caption;
      label.update(WidgetUpdateScope.content);
    }
  }

  UiSystem ui;
  ModelTracker!DialogsPageModel tracker;
  Widget root;
  Widget logLabel;
  Widget exportCard;
  Widget exportFileLabel;
  Widget fileCard;
}

////// TESTS /////

// The page builds both hidden dialogs on the dialog layer, all named.
unittest {
  import yguilib.controls.ui_layers : createDialogLayer;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto parent = WidgetBuilder.make(ui)
    .name("testRoot")
    .rect(RectF(0, 0, 1280, 720))
    .build();
  auto layer = createDialogLayer(ui, parent);
  auto tracker = ModelTracker!DialogsPageModel(new DialogsPageModel());
  auto page = new DialogsPage(ui, parent, tracker);
  assert(page.exportDialog().parent is layer);
  assert(page.fileDialog().parent is layer);
  assert(!page.exportDialog().visible && !page.fileDialog().visible);
  assert(page.exportFileLabelWidget().components.textLabel.caption ==
    "Output file: (not selected)");

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.children) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(page.rootWidget());
  verifyAllNamed(layer);
}
