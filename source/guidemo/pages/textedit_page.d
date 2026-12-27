/**
 * textedit_page.d - Page 13 showcase for the single-line text edit control
 * (`yguilib.controls.text_input`): free text, a validated timecode field and
 * a sanitised file name field.
 */
module guidemo.pages.textedit_page;

import guidemo.common : hintTextColor, makeSectionCard;
import guidemo.model : TextEditPageModel;
import yguilib.controls.text_input : TextInputBuilder;
import yguilib.events.event_id : EventId;
import yguilib.widgets.text_edit_comp : TextEditModel;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_sync : updateCaption;
import yguilib.widgets.builder : WidgetBuilder;

/// Event ids emitted by the Page 13 text edits.
struct TextEditPageEvents {
  EventId anyEdited;
  EventId anySelection;
  EventId timecodeEdited;
  EventId timecodeSelection;
  EventId fileNameEdited;
  EventId fileNameSelection;
  EventId clipboardEdited;
  EventId clipboardSelection;
}

/// Trackers shared by the Page 13 view and controller.
struct TextEditPageTrackers {
  ModelTracker!TextEditPageModel page;
  ModelTracker!TextEditModel any;
  ModelTracker!TextEditModel timecode;
  ModelTracker!TextEditModel fileName;
  ModelTracker!TextEditModel clipboard;

  /// Creates trackers with the initial models.
  static TextEditPageTrackers make() {
    return TextEditPageTrackers(
      ModelTracker!TextEditPageModel(new TextEditPageModel()),
      ModelTracker!TextEditModel(
        editModelWithText("Hello, 日本語 한국어 Ελληνικά 😀")
      ),
      ModelTracker!TextEditModel(editModelWithText("00:01:23.500")),
      ModelTracker!TextEditModel(editModelWithText("clip-001.mp4")),
      ModelTracker!TextEditModel(
        editModelWithText("Right-click or Ctrl+C/V/X")
      )
    );
  }

  /// Copies `other` with independent per-holder versions.
  static TextEditPageTrackers from(ref TextEditPageTrackers other) {
    return TextEditPageTrackers(
      ModelTracker!TextEditPageModel.from(other.page),
      ModelTracker!TextEditModel.from(other.any),
      ModelTracker!TextEditModel.from(other.timecode),
      ModelTracker!TextEditModel.from(other.fileName),
      ModelTracker!TextEditModel.from(other.clipboard)
    );
  }
}

/// Page 13 widget container showcasing single-line text edits.
final class TextEditPage {
  @disable this();

  /// Constructs TextEditPage sharing models with `trackers`.
  this(UiSystem ui, Widget parent, ref TextEditPageTrackers trackers) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    this.ui = ui;
    fEvents = ui.getEvents().registerSet!TextEditPageEvents("guidemo.textEdit");
    this.trackers = TextEditPageTrackers.from(trackers);
    root = new Widget(ui.nextWidgetId());
    root.name = "textEditPage";
    root.rect = RectF(0, 0, 1280, 720);
    parent.addChild(root);
    import yguilib.model_store : ModelStore;

    auto store = ui.getModelStore();
    static void registerTracker(
      ModelStore s,
      Widget owner,
      ref ModelTracker!TextEditModel tr
    ) {
      if (!tr.getModel().isRegisteredInStore()) {
        auto m = tr.edit();
        s.registerForWidget(owner, m);
        tr.commit(m);
      }
    }
    registerTracker(store, root, this.trackers.any);
    registerTracker(store, root, this.trackers.timecode);
    registerTracker(store, root, this.trackers.fileName);
    registerTracker(store, root, this.trackers.clipboard);

    auto anyW = buildEditSection(
      EditSection(
        RectF(20, 68, 605, 170), "1. Any text", "textEditAny",
        "Accepts any text; Enter or focus loss commits it to the model."
      ),
      this.trackers.any,
      fEvents.anyEdited,
      fEvents.anySelection
    );
    anyEdit = anyW.edit;
    anyValue = anyW.value;
    auto timecodeW = buildEditSection(
      EditSection(
        RectF(20, 252, 605, 170), "2. Timecode", "textEditTimecode",
        "Only digits, ':' and '.' (e.g. 00:01:23.500); else rejected."
      ),
      this.trackers.timecode,
      fEvents.timecodeEdited,
      fEvents.timecodeSelection
    );
    timecodeEdit = timecodeW.edit;
    timecodeValue = timecodeW.value;
    auto fileNameW = buildEditSection(
      EditSection(
        RectF(20, 436, 605, 170), "3. File name", "textEditFileName",
        "The characters / \\ : * ? \" < > | are stripped on commit."
      ),
      this.trackers.fileName,
      fEvents.fileNameEdited,
      fEvents.fileNameSelection
    );
    fileNameEdit = fileNameW.edit;
    fileNameValue = fileNameW.value;
    auto clipboardW = buildInputSection(
      EditSection(
        RectF(655, 68, 605, 170), "4. TextInput (clipboard + menu)",
        "textInputClipboard",
        "Composite TextInput: right-click menu + Ctrl+C/V/X/Ins, Shift+Ins/Del."
      ),
      this.trackers.clipboard,
      fEvents.clipboardEdited,
      fEvents.clipboardSelection
    );
    clipboardEdit = clipboardW.edit;
    clipboardValue = clipboardW.value;
    buildLogSection();
  }

  invariant {
    assert(root !is null);
  }

  /// Syncs value and log labels from the models.
  void update() {
    bool changed = trackers.page.update();
    changed = trackers.any.update() || changed;
    changed = trackers.timecode.update() || changed;
    changed = trackers.fileName.update() || changed;
    changed = trackers.clipboard.update() || changed;
    if (!changed) {
      return;
    }
    updateCaption(anyValue, formatValue(trackers.any.getModel()));
    updateCaption(timecodeValue, formatValue(trackers.timecode.getModel()));
    updateCaption(fileNameValue, formatValue(trackers.fileName.getModel()));
    updateCaption(clipboardValue, formatValue(trackers.clipboard.getModel()));
    updateCaption(logLabel, formatLog());
  }

  /// Returns the log text: last event and accepted/rejected counts.
  string formatLog() {
    import std.format : format;

    const auto m = trackers.page.getModel();
    return format(
      "Last event: %s\nAccepted: %d | Rejected: %d",
      m.lastEvent,
      m.accepted,
      m.rejected
    );
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    import std.format : format;

    const auto m = trackers.page.getModel();
    return format(
      "Accepted: %d | Rejected: %d | Last: %s",
      m.accepted,
      m.rejected,
      m.lastEvent
    );
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Returns the "any text" edit.
  Widget getAnyTextEdit() {
    return anyEdit;
  }

  /// Returns the timecode edit.
  Widget getTimecodeTextEdit() {
    return timecodeEdit;
  }

  /// Returns the file name edit.
  Widget getFileNameTextEdit() {
    return fileNameEdit;
  }

  /// Returns the composite clipboard TextInput.
  Widget getClipboardTextInput() {
    return clipboardEdit;
  }

  /// Returns the value label of the "any text" edit.
  Widget getAnyValueLabel() {
    return anyValue;
  }

  /// Returns whether the page is visible.
  bool getVisible() const {
    return root.visible;
  }

private:
  /// Geometry and texts of one edit section card.
  static struct EditSection {
    RectF rect;
    string title;
    /// Base name of the card's widgets.
    string baseName;
    string caption;
  }

  /// The text edit and value label of one edit section.
  static struct EditWidgets {
    Widget edit;
    Widget value;
  }

  /// Builds a card with a caption, a text edit and a value label.
  EditWidgets buildEditSection(
    in EditSection s,
    ref ModelTracker!TextEditModel editTracker,
    EventId editedEvent,
    EventId selectionEvent
  ) {
    auto card = makeSectionCard(
      ui, root, s.rect, s.title, s.baseName ~ "Card"
    );
    makeInfoLabel(
      card, s.baseName ~ "Caption", RectF(16, 38, 570, 20), s.caption
    );
    TextInputBuilder b;
    EditWidgets res;
    res.edit = b.name(s.baseName ~ "Edit")
      .tracker(editTracker)
      .editedEvent(editedEvent)
      .selectionEvent(selectionEvent)
      .contextMenu(false)
      .build(ui, card, RectF(16, 68, 420, 32));
    res.value = makeInfoLabel(
      card,
      s.baseName ~ "Value",
      RectF(16, 112, 570, 40),
      formatValue(editTracker.getModel())
    );
    return res;
  }

  /// Builds a card with a caption, a composite `TextInput` and a value label.
  EditWidgets buildInputSection(
    in EditSection s,
    ref ModelTracker!TextEditModel editTracker,
    EventId editedEvent,
    EventId selectionEvent
  ) {
    auto card = makeSectionCard(
      ui, root, s.rect, s.title, s.baseName ~ "Card"
    );
    makeInfoLabel(
      card, s.baseName ~ "Caption", RectF(16, 38, 570, 20), s.caption
    );
    TextInputBuilder b;
    EditWidgets res;
    res.edit = b.name(s.baseName ~ "Edit")
      .tracker(editTracker)
      .editedEvent(editedEvent)
      .selectionEvent(selectionEvent)
      .build(ui, card, RectF(16, 68, 420, 32));
    res.value = makeInfoLabel(
      card,
      s.baseName ~ "Value",
      RectF(16, 112, 570, 40),
      formatValue(editTracker.getModel())
    );
    return res;
  }

  void buildLogSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(655, 252, 605, 354),
      "Events and validation",
      "textEditLogCard"
    );
    logLabel = makeInfoLabel(
      card,
      "textEditLogLabel",
      RectF(16, 38, 570, 52),
      formatLog()
    );
    makeInfoLabel(
      card,
      "textEditHint",
      RectF(16, 98, 570, 240),
      "- Click or Tab into a field to edit a draft; Enter or focus loss\n" ~
        "  commits via the controller, Esc cancels.\n" ~
        "- Timecode: only 0-9 : . allowed; File name: strips /\\:*?\"<>|.\n" ~
        "- Card 4 (TextInput): right-click opens Cut/Copy/Paste menu;\n" ~
        "  shortcuts Ctrl+C/V/X, Ctrl+Insert, Shift+Insert, Shift+Delete.\n" ~
        "- While focused, Q/Esc/digits type text; Ctrl+Tab switches pages."
    );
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
  const TextEditPageEvents fEvents;
  TextEditPageTrackers trackers;
  Widget root;
  Widget anyEdit;
  Widget timecodeEdit;
  Widget fileNameEdit;
  Widget clipboardEdit;
  Widget anyValue;
  Widget timecodeValue;
  Widget fileNameValue;
  Widget clipboardValue;
  Widget logLabel;
}

/// Returns the value label text of `m`: text, cursor and selection.
string formatValue(const TextEditModel m) {
  import std.format : format;

  return format(
    "Model text: \"%s\"\ncursor %d | sel %d..%d",
    m.text,
    m.cursor,
    m.selStart,
    m.selEnd
  );
}

private:

TextEditModel editModelWithText(string text) {
  auto m = new TextEditModel();
  m.text = text;
  m.cursor = text.length;
  m.selStart = text.length;
  m.selEnd = text.length;
  return m;
}
