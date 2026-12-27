/**
 * filedialog_page.d - Page 18 showcase for the file dialogs
 * (`yguilib.controls.file_dialog`): three buttons build a dialog that opens a
 * file, saves a file or selects a directory, and the last result is logged.
 * The page itself writes no files.
 *
 * ```
 * dialogLayer (backdrop)
 *  +-- demoFileDialogCard         (rebuilt by each button)
 *  +-- demoFileDialogFolderCard   (with "New folder button")
 * ```
 */
module guidemo.pages.filedialog_page;

import guidemo.common : bodyTextColor, hintTextColor, makeSectionCard;
import guidemo.model : FileDialogsPageModel;
import guidemo.pages.filedialog_preview : DemoFilePreview;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.checkbox : CheckboxBuilder;
import yguilib.controls.checkbox_model : CheckboxStateModel;
import yguilib.controls.file_dialog : FileDialogBuilder, FileDialogMode,
  FileFilter, FileTypeIcon, videoFileIcon;
import yguilib.controls.options : ActivationOptions, SizeOptions;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelReader;
import yguilib.render.render_types : RectF;
import yguilib.theme : ThemeColor;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_sync : updateCaption;

/// Event ids emitted by the Page 18 widgets.
struct FileDialogsPageEvents {
  EventId openFile;
  EventId saveFile;
  EventId selectDirectory;
  EventId newFolderToggle;
  EventId previewToggle;
}

/// Widget name prefix of the page's file dialog.
enum string fileDialogsPagePrefix = "demoFileDialog";

/// Page 18 widget container showcasing the file dialogs.
final class FileDialogsPage {
  @disable this();

  /// Constructs FileDialogsPage with a read-only model `reader`.
  /// The standard controls, the popup menu layer and the dialog layer must
  /// exist.
  this(
    UiSystem ui,
    Widget parent,
    ModelReader!FileDialogsPageModel reader
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    assert(ui.getDialogLayer() !is null, "the dialog layer must exist");
    this.ui = ui;
    fEvents = ui.getEvents().registerSet!FileDialogsPageEvents(
      "guidemo.filedialogs"
    );
    fReader = reader;
    newFolderModel = new CheckboxStateModel();
    previewModel = new CheckboxStateModel();
    // Not `syncControlModels()`: the invariant does not hold yet.
    newFolderModel.setChecked(fReader.get().newFolderButton);
    previewModel.setChecked(fReader.get().previewPane);
    root = WidgetBuilder.make(ui)
      .parent(parent)
      .name("fileDialogsPage")
      .rect(RectF(0, 0, 1280, 720))
      .build();

    buildOptionsSection();
    buildLogSection();
    buildKeysSection();
    if (!fReader.getSlotId().isNull) {
      ui.getModelStore().watchWidgetView(fReader.getSlotId(), root, &update);
    }
  }

  invariant {
    assert(root !is null);
    assert(logLabel !is null);
    assert(newFolderModel !is null);
    assert(previewModel !is null);
  }

  /// Sets the checkbox models from the page model. Call from
  /// `Controller.onModelsChanged()`, never from view `update()`.
  void syncControlModels() {
    newFolderModel.setChecked(fReader.get().newFolderButton);
    previewModel.setChecked(fReader.get().previewPane);
  }

  /// Syncs the log label from the model.
  void update() {
    if (!fReader.changed()) {
      return;
    }
    updateCaption(logLabel, fReader.get().lastResult);
  }

  /**
   * Releases the previous dialog, if any, and builds a hidden one for `mode`
   * from the model on the dialog layer. Returns it, for `showFileDialog`.
   */
  Widget rebuildDialog(FileDialogMode mode) {
    releaseDialog();
    const auto m = fReader.get();
    FileDialogBuilder b;
    dialog = b.namePrefix(fileDialogsPagePrefix)
      .mode(mode)
      .filters(filtersFromMode(mode))
      .typeIcons([FileTypeIcon(videoSuffixes, videoFileIcon)])
      .newFolderButton(m.newFolderButton)
      .preview(m.previewPane ? new DemoFilePreview() : null)
      .build(ui, ui.getDialogLayer());
    dialogMode = mode;
    return dialog;
  }

  /// Closes and releases the dialog and those nested in it, if any.
  void releaseDialog() {
    if (dialog !is null && !dialog.getReleased()) {
      ui.releaseWidget(dialog);
    }
    dialog = null;
  }

  /// Returns the dialog built last; null if there is none.
  Widget getDialog() {
    return dialog;
  }

  /// Returns the mode of the dialog built last.
  FileDialogMode getDialogMode() const {
    return dialogMode;
  }

  /// Returns the file types offered in `mode`. Saving starts with the video
  /// ones, whose first suffix completes a typed name.
  static const(FileFilter)[] filtersFromMode(FileDialogMode mode) {
    static immutable all = FileFilter("All", ["*"]);
    static immutable video =
      FileFilter("Video containers", ["*.mov", "*.webm", "*.mkv"]);
    final switch (mode) {
    case FileDialogMode.openFile:
      return [all, video];
    case FileDialogMode.saveFile:
      return [video, all];
    case FileDialogMode.selectDirectory:
      return null;
    }
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    return "Last result: " ~ fReader.get().lastResult;
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Returns the log label.
  Widget getLogLabelWidget() {
    return logLabel;
  }

private:
  static immutable string[] videoSuffixes = [".mov", ".webm", ".mkv", ".mp4"];

  void buildOptionsSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 605, 180),
      "1. File dialogs",
      "fileDialogsOptionsCard"
    );
    auto row = WidgetBuilder.make(ui)
      .parent(card)
      .name("fileDialogsButtons")
      .rect(RectF(16, 44, 573, 34))
      .flexRow()
      .gap(12.0f)
      .build();
    buildButton(row, "fileDialogsOpenBtn", "Open file...",
      fEvents.openFile);
    buildButton(row, "fileDialogsSaveBtn", "Save file...",
      fEvents.saveFile);
    buildButton(row, "fileDialogsDirectoryBtn", "Select directory...",
      fEvents.selectDirectory);

    CheckboxBuilder newFolder;
    newFolder.name("fileDialogsNewFolderCb")
      .text("New folder button")
      .model(newFolderModel)
      .activation(ActivationOptions.fromAction(fEvents.newFolderToggle))
      .build(ui, card, RectF(16, 92, 180, 28));
    CheckboxBuilder preview;
    preview.name("fileDialogsPreviewCb")
      .text("Preview pane")
      .model(previewModel)
      .activation(ActivationOptions.fromAction(fEvents.previewToggle))
      .build(ui, card, RectF(204, 92, 180, 28));
    makeLabel(card, "fileDialogsNote", RectF(16, 134, 573, 36),
      "Saving only logs the chosen path: this page writes no files. " ~
        "\"New folder\" in a dialog does create a folder.",
      hintTextColor);
  }

  void buildButton(Widget row, string name, string caption, EventId event) {
    ButtonBuilder b;
    b.name(name)
      .text(caption)
      .sizing(SizeOptions()
        .withAutoWidth()
        .withMinWidth(150.0f)
        .withFixedHeight(34.0f))
      .activation(ActivationOptions.fromAction(event))
      .build(ui, row, RectF(0, 0, 150, 34));
  }

  void buildLogSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(655, 68, 605, 180),
      "Last result",
      "fileDialogsLogCard"
    );
    logLabel = makeLabel(card, "fileDialogsLogLabel",
      RectF(16, 40, 573, 126), fReader.get().lastResult, bodyTextColor);
  }

  void buildKeysSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 268, 1240, 180),
      "Keys in the dialogs",
      "fileDialogsKeysCard"
    );
    makeLabel(card, "fileDialogsHint", RectF(16, 40, 1208, 130),
      "- Arrows, PgUp / PgDn and Home / End move the selection; letters " ~
        "jump to a name.\n" ~
        "- Enter opens a directory or accepts a file, like a double click; " ~
        "Backspace goes to the parent directory.\n" ~
        "- Enter in the path field goes to that directory and leaves the " ~
        "dialog open.\n" ~
        "- Ctrl+H shows or hides hidden files; a click on a column header " ~
        "sorts, a second one reverses.\n" ~
        "- Hold Alt to underline the letters that press or focus the " ~
        "controls; Tab / Shift+Tab move the focus.\n" ~
        "- Saving adds the first suffix of the file type if the name has " ~
        "none of them, and asks before an existing file is replaced.\n" ~
        "- Esc cancels.",
      hintTextColor);
  }

  Widget makeLabel(
    Widget card,
    string labelName,
    RectF rect,
    string caption,
    ThemeColor color
  ) {
    return WidgetBuilder.make(ui)
      .parent(card)
      .name(labelName)
      .rect(rect)
      .text(caption)
      .textColor(color)
      .fontSize(13.0f)
      .multiline(true)
      .build();
  }

  UiSystem ui;
  const FileDialogsPageEvents fEvents;
  ModelReader!FileDialogsPageModel fReader;
  CheckboxStateModel newFolderModel;
  CheckboxStateModel previewModel;
  Widget root;
  Widget logLabel;
  Widget dialog;
  FileDialogMode dialogMode;
}

////// TESTS /////

// The page and its dialogs are all named; a rebuild replaces the hidden dialog
// on the dialog layer and follows the model.
unittest {
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.ui_layers : createDialogLayer,
    createPopupMenuLayer;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  auto parent = WidgetBuilder.make(ui)
    .name("testRoot")
    .rect(RectF(0, 0, 1280, 720))
    .build();
  auto layer = createDialogLayer(ui, parent);
  createPopupMenuLayer(ui, parent);
  auto handle = ui.getModelStore().createShared!FileDialogsPageModel();
  auto page = new FileDialogsPage(ui, parent, handle.reader());
  assert(page.getDialog() is null);

  static bool hasNamed(Widget w, string name) {
    if (w.name == name) {
      return true;
    }
    foreach (child; w.getChildren()) {
      if (hasNamed(child, name)) {
        return true;
      }
    }
    return false;
  }

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }

  auto first = page.rebuildDialog(FileDialogMode.openFile);
  assert(first.getParent() is layer && !first.visible);
  assert(first.name == "demoFileDialogCard");
  assert(hasNamed(first, "filePreviewText"));
  assert(hasNamed(first, "demoFileDialogNewFolderBtn"));
  verifyAllNamed(page.getRootWidget());
  verifyAllNamed(layer);

  handle.mutate((m) {
    m.newFolderButton = false;
    m.previewPane = false;
  });
  auto second = page.rebuildDialog(FileDialogMode.saveFile);
  assert(first.getReleased() && page.getDialog() is second);
  assert(layer.getChildren().length == 1);
  assert(!hasNamed(second, "filePreviewText"));
  assert(!hasNamed(second, "demoFileDialogNewFolderBtn"));

  page.releaseDialog();
  assert(second.getReleased() && layer.getChildren().length == 0);
}
