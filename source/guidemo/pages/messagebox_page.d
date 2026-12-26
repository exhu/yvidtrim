/**
 * messagebox_page.d - Page 17 showcase for the Win32-like message box
 * (`yguilib.controls.message_box`): the button set, icon, default button,
 * Help button and message are picked on the page, "Show" builds such a box
 * on the dialog layer, and the last result is logged.
 *
 * ```
 * dialogLayer (backdrop)
 *  +-- demoMessageBoxCard    (rebuilt by each "Show")
 * ```
 */
module guidemo.pages.messagebox_page;

import guidemo.common : bodyTextColor, hintTextColor, makeSectionCard;
import guidemo.model : MessageBoxPageModel;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.checkbox : CheckboxBuilder;
import yguilib.controls.checkbox_model : CheckboxStateModel;
import yguilib.controls.combobox : ComboBoxBuilder, ComboBoxModel;
import yguilib.controls.message_box : MessageBoxBuilder, MessageBoxButtons,
  MessageBoxIcon;
import yguilib.controls.options : ActivationOptions, SizeOptions;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_sync : updateCaption;
import yguilib.widgets.builder : WidgetBuilder;

/// Event ids emitted by the Page 17 widgets.
struct MessageBoxPageEvents {
  EventId show;
  EventId buttonsChanged;
  EventId iconChanged;
  EventId defaultChanged;
  EventId helpToggle;
  EventId longToggle;
}

/// Widget name prefix of the page's message box.
enum string messageBoxPagePrefix = "demoMessageBox";

/// Message of the box unless the long one is chosen.
enum string messageBoxShortMessage = "Save the changes to clip-001.mp4?";

/// Long, multiline message: explicit line breaks and lines that wrap.
enum string messageBoxLongMessage =
  "The export of clip-001.mp4 stopped before it was complete.\n\n" ~
  "The destination drive reported that it has no space left. The part " ~
  "written so far is kept, but most players cannot open it because the " ~
  "index at the end of the file is missing.\n\n" ~
  "You can:\n" ~
  "  - free some space and export again,\n" ~
  "  - choose another folder, for example on an external drive,\n" ~
  "  - shorten the selection between the in and out marks.\n\n" ~
  "Select any part of this text with the mouse and press Ctrl+C to copy " ~
  "it, or press Ctrl+C with nothing selected to copy the whole box.";

/// Page 17 widget container showcasing the message box.
final class MessageBoxPage {
  @disable this();

  /// Constructs MessageBoxPage with an externally created `modelTracker`.
  /// The standard controls, the popup menu layer and the dialog layer must
  /// exist.
  this(
    UiSystem ui,
    Widget parent,
    ref ModelTracker!MessageBoxPageModel modelTracker
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    assert(ui.getDialogLayer() !is null, "the dialog layer must exist");
    this.ui = ui;
    fEvents = ui.getEvents().registerSet!MessageBoxPageEvents(
      "guidemo.messagebox"
    );
    tracker = ModelTracker!MessageBoxPageModel.from(modelTracker);
    helpModel = new CheckboxStateModel();
    longModel = new CheckboxStateModel();
    // Not `syncCheckboxes()`: the invariant does not hold yet.
    helpModel.setChecked(tracker.getModel().helpButton);
    longModel.setChecked(tracker.getModel().longMessage);
    root = WidgetBuilder.make(ui)
      .parent(parent)
      .name("messageBoxPage")
      .rect(RectF(0, 0, 1280, 720))
      .build();

    buildOptionsSection();
    buildLogSection();
  }

  invariant {
    assert(root !is null);
    assert(logLabel !is null);
    assert(helpModel !is null);
    assert(longModel !is null);
  }

  /// Sets the checkbox models from the page model. Call from
  /// `Controller.update()`: the checkbox views read them in `updateView()`,
  /// which runs before the one of this page's controller.
  void syncCheckboxes() {
    helpModel.setChecked(tracker.getModel().helpButton);
    longModel.setChecked(tracker.getModel().longMessage);
  }

  /// Syncs the log label from the model.
  void update() {
    if (!tracker.update()) {
      return;
    }
    updateCaption(logLabel, getLogText());
  }

  /**
   * Releases the previous message box, if any, and builds a hidden one from
   * the model on the dialog layer. Returns it, for `showDialog`.
   */
  Widget rebuildBox() {
    if (box !is null && !box.getReleased()) {
      ui.releaseWidget(box);
    }
    const auto m = tracker.getModel();
    MessageBoxBuilder b;
    box = b.namePrefix(messageBoxPagePrefix)
      .title(m.longMessage ? "Export failed" : "guidemo")
      .message(m.longMessage
        ? messageBoxLongMessage : messageBoxShortMessage)
      .buttons(m.buttons)
      .icon(m.icon)
      .defaultButton(m.defaultButton)
      .helpButton(m.helpButton)
      .build(ui, ui.getDialogLayer());
    return box;
  }

  /// Returns the message box built last; null before the first one.
  Widget getBox() {
    return box;
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    return "Last result: " ~ tracker.getModel().lastResult;
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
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
  string getLogText() {
    return "Last result: " ~ tracker.getModel().lastResult;
  }

  void buildOptionsSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 605, 300),
      "1. Message box options",
      "messageBoxOptionsCard"
    );
    const auto m = tracker.getModel();
    buildPick(card, "messageBoxButtonsPick", "Buttons", 40.0f, [
      "OK", "OK / Cancel", "Abort / Retry / Ignore", "Yes / No / Cancel",
      "Yes / No", "Retry / Cancel", "Cancel / Try Again / Continue"
    ], m.buttons, fEvents.buttonsChanged);
    buildPick(card, "messageBoxIconPick", "Icon", 80.0f, [
      "None", "Error", "Question", "Warning", "Information"
    ], m.icon, fEvents.iconChanged);
    buildPick(card, "messageBoxDefaultPick", "Default button", 120.0f, [
      "Button 1", "Button 2", "Button 3", "Button 4"
    ], m.defaultButton - 1, fEvents.defaultChanged);

    CheckboxBuilder help;
    help.name("messageBoxHelpCb")
      .text("Help button")
      .model(helpModel)
      .activation(ActivationOptions.fromAction(fEvents.helpToggle))
      .build(ui, card, RectF(16, 166, 150, 28));
    CheckboxBuilder longText;
    longText.name("messageBoxLongCb")
      .text("Long message")
      .model(longModel)
      .activation(ActivationOptions.fromAction(fEvents.longToggle))
      .build(ui, card, RectF(180, 166, 170, 28));

    ButtonBuilder show;
    show.name("messageBoxShowBtn")
      .text("Show").sizing(SizeOptions.fixed(190.0f, 34.0f))
      .activation(ActivationOptions.fromAction(fEvents.show))
      .build(ui, card, RectF(16, 212, 190, 34));
  }

  /// Builds a captioned combobox row at `top` sending `changed`.
  void buildPick(
    Widget card,
    string pickName,
    string caption,
    float top,
    string[] items,
    size_t selected,
    EventId changed
  ) {
    makeLabel(
      card, pickName ~ "Label", RectF(16, top + 5, 120, 20), caption,
      bodyTextColor
    );
    auto model = new ComboBoxModel();
    model.items = items;
    model.selected = selected;
    auto boxTracker = ModelTracker!ComboBoxModel(model);
    ComboBoxBuilder pick;
    pick.name(pickName)
      .tracker(boxTracker)
      .changedEvent(changed)
      .build(ui, card, RectF(150, top, 260, 30));
  }

  void buildLogSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(655, 68, 605, 300),
      "Events",
      "messageBoxLogCard"
    );
    logLabel = makeLabel(
      card, "messageBoxLogLabel", RectF(16, 40, 570, 20), getLogText(),
      bodyTextColor
    );
    makeLabel(
      card,
      "messageBoxHint",
      RectF(16, 74, 570, 210),
      "- Letter keys press the buttons: Y, N, A, R, I, T, C, H.\n" ~
        "- Enter presses the default button unless another one has the\n" ~
        "  focus; Tab / Shift+Tab move the focus.\n" ~
        "- Esc and Close choose Cancel (OK in an OK-only box); without\n" ~
        "  either there is no Close button and Esc does nothing.\n" ~
        "- Help reports its result and leaves the box open.\n" ~
        "- The message text is selectable; Ctrl+C copies the selection,\n" ~
        "  or else the title, message and button captions.",
      hintTextColor
    );
  }

  Widget makeLabel(C)(
    Widget card,
    string labelName,
    RectF rect,
    string caption,
    C color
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
  const MessageBoxPageEvents fEvents;
  ModelTracker!MessageBoxPageModel tracker;
  CheckboxStateModel helpModel;
  CheckboxStateModel longModel;
  Widget root;
  Widget logLabel;
  Widget box;
}

////// TESTS /////

// The page is all named; "rebuild" replaces the hidden box on the dialog
// layer and follows the model.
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
  auto tracker = ModelTracker!MessageBoxPageModel(new MessageBoxPageModel());
  auto page = new MessageBoxPage(ui, parent, tracker);
  assert(page.getBox() is null);

  auto first = page.rebuildBox();
  assert(first.getParent() is layer && !first.visible);
  assert(first.name == "demoMessageBoxCard");

  auto m = tracker.edit();
  m.buttons = MessageBoxButtons.ok;
  m.icon = MessageBoxIcon.none;
  m.helpButton = true;
  tracker.commit(m);
  auto second = page.rebuildBox();
  assert(first.getReleased() && page.getBox() is second);
  assert(layer.getChildren().length == 1);

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(page.getRootWidget());
  verifyAllNamed(layer);
}
