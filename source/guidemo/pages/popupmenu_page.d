/**
 * popupmenu_page.d - Page 14 showcase for the popup (context) menu control
 * (`yguilib.controls.popup_menu`): an Edit menu whose Paste item follows a
 * simulated clipboard state and a longer File menu that shows clamping near
 * the window edges.
 */
module guidemo.pages.popupmenu_page;

import guidemo.common : makeSectionCard;
import guidemo.model : PopupMenuPageModel;
import yguilib.commands.registry : CommandDef, CommandInfo;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.options : ActivationOptions, SizeOptions;
import yguilib.controls.checkbox : CheckboxBuilder;
import yguilib.controls.combobox : ComboBoxBuilder, ComboBoxModel;
import yguilib.controls.popup_menu : PopupMenu, PopupMenuBuilder,
  PopupMenuItem;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : Border;
import yguilib.widgets.layout_comp : AlignItems, JustifyContent;

/// Checkable demo commands shared by the checkbox, toggle button and menu.
struct PopupMenuDemoCommands {
  CommandDef wordWrap;
}

/// Event ids emitted by the Page 14 widgets and menus.
struct PopupMenuPageEvents {
  EventId editAreaDown;
  EventId fileAreaDown;
  EventId clipboardToggle;
  EventId editAction;
  EventId editClosed;
  EventId fileAction;
  EventId fileClosed;
}

/// Index of the Paste item in the Edit menu.
enum size_t editMenuPasteIndex = 2;

/// Page 14 widget container showcasing popup menus.
final class PopupMenuPage {
  @disable this();

  /// Constructs PopupMenuPage with an externally created `modelTracker`.
  /// The menus are built on `ui.getPopupMenuLayer()`, which must exist.
  this(
    UiSystem ui,
    Widget parent,
    ref ModelTracker!PopupMenuPageModel modelTracker
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    this.ui = ui;
    fEvents =
      ui.getEvents().registerSet!PopupMenuPageEvents("guidemo.popupMenu");
    fCommands = ui.getCommands().registerSet!PopupMenuDemoCommands(
      "guidemo.popupMenuCmd", [CommandInfo("wordWrap", "Word wrap", true)]
    );
    tracker = ModelTracker!PopupMenuPageModel.from(modelTracker);
    root = WidgetBuilder.make(ui)
      .parent(parent)
      .name("popupMenuPage")
      .rect(RectF(0, 0, 1280, 720))
      .build();

    buildEditSection();
    buildFileSection();
    buildLogSection();
    // The menus' panels live on the shared popup menu layer, which must
    // exist before the page is built.
    buildMenus();
    buildComboBox();
    syncPasteEnabled();
  }

  invariant {
    assert(root !is null);
    assert(editPopup !is null);
    assert(filePopup !is null);
  }

  /// Syncs the log label and the Paste item enabled state from the model.
  void update() {
    if (!tracker.update()) {
      return;
    }
    const string log = formatLog();
    if (logLabel.components.textLabel !is null &&
        logLabel.components.textLabel.caption != log) {
      logLabel.components.textLabel.caption = log;
      logLabel.update(WidgetUpdateScope.content);
    }
    syncPasteEnabled();
  }

  /// Returns the log text: last event, activation count, clipboard state.
  string formatLog() {
    return getLogText();
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    import std.format : format;

    const auto m = tracker.getModel();
    return format(
      "Activations: %d | Last: %s",
      m.activations,
      m.lastEvent
    );
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Returns the Edit context menu.
  PopupMenu getEditMenu() {
    return editPopup;
  }

  /// Returns the File context menu.
  PopupMenu getFileMenu() {
    return filePopup;
  }

  /// Returns the right-clickable area opening the Edit menu.
  Widget getEditArea() {
    return editAreaW;
  }

  /// Returns the right-clickable area opening the File menu.
  Widget getFileArea() {
    return fileAreaW;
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
  /// `formatLog` without the invariant check (usable while building).
  string getLogText() {
    import std.format : format;

    const auto m = tracker.getModel();
    return format(
      "Last event: %s\nActivations: %d\nClipboard: %s",
      m.lastEvent,
      m.activations,
      m.clipboardHasText ? "has text (Paste enabled)" : "empty (Paste disabled)"
    );
  }

  void buildEditSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 605, 260),
      "1. Edit menu (Paste follows the clipboard)",
      "popupMenuEditCard"
    );
    editAreaW = makeArea(
      card,
      "popupMenuEditArea",
      RectF(16, 40, 570, 150),
      "Right-click here for the Edit menu",
      fEvents.editAreaDown
    );
    ButtonBuilder toggle;
    toggle.name("popupMenuClipboardBtn")
      .text("Toggle clipboard").sizing(SizeOptions.fixed(170.0f, 34.0f))
      .activation(ActivationOptions.fromAction(fEvents.clipboardToggle))
      .build(ui, card, RectF(16, 206, 170, 34));

    CheckboxBuilder wrapCb;
    wrapCb.name("popupMenuWordWrapCb")
      .activation(ActivationOptions.fromCommand(fCommands.wordWrap))
      .sizing(SizeOptions.fixed(130.0f, 28.0f))
      .build(ui, card, RectF(204, 209, 130, 28));

    ButtonBuilder wrapBtn;
    wrapBtn.name("popupMenuWordWrapBtn")
      .text("Word wrap")
      .activation(ActivationOptions.fromCommand(fCommands.wordWrap))
      .sizing(SizeOptions.fixed(120.0f, 34.0f))
      .build(ui, card, RectF(350, 206, 120, 34));
    editCard = card;
  }

  /// The selection only lives in the box's model; nothing observes it.
  void buildComboBox() {
    auto model = new ComboBoxModel();
    model.items = ["Small", "Medium", "Large"];
    auto boxTracker = ModelTracker!ComboBoxModel(model);
    ComboBoxBuilder box;
    box.name("popupMenuComboBox")
      .tracker(boxTracker)
      .build(ui, editCard, RectF(485, 208, 100, 30));
  }

  void buildFileSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(655, 68, 605, 538),
      "2. File menu (clamped near the window edges)",
      "popupMenuFileCard"
    );
    fileAreaW = makeArea(
      card,
      "popupMenuFileArea",
      RectF(16, 40, 570, 480),
      "Right-click here for the File menu (try the corners)",
      fEvents.fileAreaDown
    );
  }

  void buildLogSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 342, 605, 264),
      "Events",
      "popupMenuLogCard"
    );
    logLabel = makeInfoLabel(
      card,
      "popupMenuLogLabel",
      RectF(16, 38, 570, 60),
      getLogText()
    );
    makeInfoLabel(
      card,
      "popupMenuHint",
      RectF(16, 110, 570, 140),
      "- Right-click an area to open its menu at the cursor.\n" ~
        "- Up/Down move over enabled items (wrapping), Home/End jump to\n" ~
        "  the first/last one, Enter activates, Esc closes.\n" ~
        "- Click an item to activate it; click outside to close.\n" ~
        "- While a menu is open it takes every key (Esc does not quit)."
    );
  }

  void buildMenus() {
    PopupMenuBuilder edit;
    editPopup = edit.name("popupMenuEditMenu")
      .item("cut", "Cut", "Ctrl+X")
      .item("copy", "Copy", "Ctrl+C")
      .item("paste", "Paste", "Ctrl+V")
      .separator()
      .item("selectAll", "Select All", "Ctrl+A")
      .separator()
      .command(fCommands.wordWrap)
      .actionEvent(fEvents.editAction)
      .closedEvent(fEvents.editClosed)
      .build(ui);

    PopupMenuItem save = PopupMenuItem.item("save", "Save", "Ctrl+S");
    save.enabled = false;
    PopupMenuBuilder file;
    filePopup = file.name("popupMenuFileMenu")
      .items([
        PopupMenuItem.item("new", "New", "Ctrl+N"),
        PopupMenuItem.item("open", "Open...", "Ctrl+O"),
        save,
        PopupMenuItem.item("saveAs", "Save As...", "Ctrl+Shift+S"),
        PopupMenuItem.separator(),
        PopupMenuItem.item("close", "Close", "Ctrl+W"),
      ])
      .actionEvent(fEvents.fileAction)
      .closedEvent(fEvents.fileClosed)
      .build(ui);
  }

  void syncPasteEnabled() {
    editPopup.setItemEnabled(editMenuPasteIndex,
      tracker.getModel().clipboardHasText);
  }

  /// Builds a right-clickable area sending `downEvent` on mouse presses.
  Widget makeArea(
    Widget card,
    string areaName,
    RectF rect,
    string caption,
    EventId downEvent
  ) {
    auto area = WidgetBuilder.make(ui)
      .parent(card)
      .name(areaName)
      .rect(rect)
      .flexColumn()
      .justify(JustifyContent.center)
      .alignItems(AlignItems.center)
      .roundBg(ColorF(0.10f, 0.12f, 0.15f, 1.0f))
      .bgRadius(6.0f)
      .border(ColorF(0.35f, 0.40f, 0.50f, 1.0f))
      .borderWidth(1.0f)
      .borderStyle(Border.Style.roundDashed)
      .borderRadius(6.0f)
      .onMouseDown(downEvent)
      .build();
    WidgetBuilder.make(ui)
      .parent(area)
      .name(areaName ~ "Caption")
      .autoSize()
      .text(caption)
      .textColor(ColorF(0.62f, 0.67f, 0.76f, 1.0f))
      .fontSize(14.0f)
      .build();
    return area;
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

  UiSystem ui;
  const PopupMenuPageEvents fEvents;
  const PopupMenuDemoCommands fCommands;
  ModelTracker!PopupMenuPageModel tracker;
  Widget root;
  Widget editCard;
  Widget editAreaW;
  Widget fileAreaW;
  Widget logLabel;
  PopupMenu editPopup;
  PopupMenu filePopup;
}
