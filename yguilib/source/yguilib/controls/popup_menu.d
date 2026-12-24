/**
 * popup_menu.d - Reusable popup (context) menu: item types, fluent builder,
 * a row panel synchronized by `DataSystem` on the shared popup menu layer,
 * the `PopupMenu` handle and its interaction controller. `PopupMenuSystem`
 * places the open panel.
 *
 * Every menu's panel is a child of the window's shared popup menu layer
 * (`UiSystem.getPopupMenuLayer()`, built with `createPopupMenuLayer` from
 * `yguilib.controls.ui_layers` before any menu). At most one menu per layer
 * is open: opening a menu closes the open one first (sending its closed
 * event). The layer is shown while a menu is open, so it swallows every
 * press outside the panel.
 *
 * Interaction (while open the menu's controller is on top of the stack):
 * - Keys: Up/Down move the highlight over enabled items (wrapping),
 *   Home/End jump to the first/last one, Enter activates the highlighted
 *   item, Esc closes. Every key, text and wheel event is consumed.
 * - Pointer: hovering an enabled item highlights it; releasing the left or
 *   right button over it activates it when the press started inside the
 *   open menu. A press outside the panel (the layer's backdrop mouse-down
 *   event) closes the menu and is swallowed.
 * - Activation closes the menu, then sends `actionEvent` (`value[0]` = item
 *   index, `viewWidget` = the menu's panel, `PopupMenu.getRootWidget()`), then
 *   `closedEvent` (same `viewWidget`).
 * - The menu never takes keyboard focus: a focused text edit keeps its
 *   session while the menu is used.
 */
module yguilib.controls.popup_menu;

import std.typecons : Nullable;
import yguilib.commands.registry : CommandDef, CommandPayload, CommandPhase,
  CommandSource;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.controls.internal.common : checkmarkFromSide, EventChoice,
  emitViewEvent, emitViewPayloadEvent, orDefault;
import yguilib.events.event_id : EventId, EventIdMap, EventRegistry,
  nullEventId;
import yguilib.events.payload : ViewEventDef;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.internal.common : absOriginOf;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.data_comp : WidgetArrayComponent,
  WidgetArrayProvider;
import yguilib.widgets.drawing_comp : Border, TextLabel;
import yguilib.widgets.icon_comp : IconComponent, VectorIcon;
import yguilib.widgets.input_comp : MouseEvent;
import yguilib.widgets.internal.switcher_system : selectSwitcherChild;
import yguilib.widgets.layout_comp : AlignItems, Dimension, Insets,
  JustifyContent, SizingMode;
import yguilib.widgets.internal.popup_menu_system : PopupMenuSystem;
import yguilib.widgets.popup_menu_comp : PopupMenuInputSink,
  PopupMenuLayerComponent;
import yguilib.style : CheckmarkStyle, PopupMenuStyle;

/// Payload emitted when a popup menu item is activated.
struct MenuItem {
  size_t index;
}

/// Event set of the popup menu (prefix `"yguilib.popupmenu"`), registered by
/// `registerControlEvents`.
struct PopupMenuEvents {
  /// Default view event emitted when an enabled item is activated.
  ViewEventDef!MenuItem action;
  /// Default view event emitted after the menu closes.
  ViewEventDef!void closed;
  /// Internal row events: while the menu is open the panel's ViewComponent
  /// maps them to themselves (`event.view.viewWidget` is the panel) and
  /// `PopupMenuController` consumes them; while it is closed they are
  /// suppressed. The row index is the source row's position in the panel's
  /// children.
  EventId itemEnter;
  EventId itemLeave;
  EventId itemDown;
  EventId itemUp;
}

/// One menu entry: an activatable item or a separator line.
struct PopupMenuItem {
  /// Client identifier returned by `PopupMenu.itemId`.
  string id;
  /// Caption in the left column.
  string label;
  /// Shortcut hint in the right column (allowed to be empty).
  string shortcut;
  /// Disabled items are drawn dimmed and cannot be activated.
  bool enabled = true;
  /// Separator rows draw a line and are never activatable.
  bool isSeparator;
  /// True when this item shows a checkmark indicator.
  bool checkable;
  /// Current checked state (only meaningful when `checkable` is true).
  bool checked;
  /// Optional command id bound to this item (null for a plain action item).
  /// When set, `label`, `shortcut`, `checkable`, `enabled` and `checked`
  /// are synchronized from `CommandRegistry` / `CommandStateModel`, and
  /// activating the item fires the command with `CommandSource.menu`.
  EventId command;

  /// Returns an enabled item. `shortcut` is allowed to be empty.
  static PopupMenuItem item(string id, string label, string shortcut) {
    PopupMenuItem it;
    it.id = id;
    it.label = label;
    it.shortcut = shortcut;
    return it;
  }

  /// Returns a checkable enabled item. `shortcut` is allowed to be empty.
  static PopupMenuItem checkItem(
    string id,
    string label,
    string shortcut,
    bool checked
  ) {
    PopupMenuItem it;
    it.id = id;
    it.label = label;
    it.shortcut = shortcut;
    it.checkable = true;
    it.checked = checked;
    return it;
  }

  /// Returns an item bound to registered command `cmd`.
  static PopupMenuItem commandItem(EventId cmd) {
    assert(!cmd.isNull, "command is not registered");
    PopupMenuItem it;
    it.command = cmd;
    return it;
  }

  /// Returns a separator entry.
  static PopupMenuItem separator() {
    PopupMenuItem it;
    it.isSeparator = true;
    it.enabled = false;
    return it;
  }
}

/// Fluent builder creating a popup menu panel on the shared popup menu
/// layer and its `PopupMenu` handle.
struct PopupMenuBuilder {
  /// Sets the panel name (default `"popupMenu"`); rows derive names from
  /// it.
  ref PopupMenuBuilder name(string rootName) return {
    widgetName = rootName;
    return this;
  }

  /// Sets the visual style.
  ref PopupMenuBuilder style(in PopupMenuStyle menuStyle) return {
    config = menuStyle;
    return this;
  }

  /// Appends an enabled item. `shortcut` is allowed to be empty.
  ref PopupMenuBuilder item(
    string id,
    string label,
    string shortcut
  ) return {
    menuItems ~= PopupMenuItem.item(id, label, shortcut);
    return this;
  }

  /// Appends a checkable enabled item. `shortcut` is allowed to be empty.
  ref PopupMenuBuilder checkItem(
    string id,
    string label,
    string shortcut,
    bool checked
  ) return {
    menuItems ~= PopupMenuItem.checkItem(id, label, shortcut, checked);
    return this;
  }

  /// Appends an item bound to registered command `def`.
  ref PopupMenuBuilder command(in CommandDef def) return {
    assert(!def.id.isNull, "command is not registered");
    menuItems ~= PopupMenuItem.commandItem(def.id);
    return this;
  }

  /// Appends a separator.
  ref PopupMenuBuilder separator() return {
    menuItems ~= PopupMenuItem.separator();
    return this;
  }

  /// Replaces all items with a copy of `newItems` (allowed to be empty).
  ref PopupMenuBuilder items(const(PopupMenuItem)[] newItems) return {
    menuItems = newItems.dup;
    return this;
  }

  /// Sets the activation event (default `PopupMenuEvents.action`; null
  /// sends none).
  ref PopupMenuBuilder actionEvent(EventId id) return {
    actionChoice.setId(id);
    return this;
  }

  /// Sets the closed event (default `PopupMenuEvents.closed`; null sends
  /// none).
  ref PopupMenuBuilder closedEvent(EventId id) return {
    closedChoice.setId(id);
    return this;
  }

  /// Builds the hidden menu panel under the shared popup menu layer
  /// `ui.getPopupMenuLayer()`, which must exist (see `createPopupMenuLayer`).
  PopupMenu build(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    Widget layer = ui.getPopupMenuLayer();
    assert(layer !is null,
      "build the popup menu layer (createPopupMenuLayer) before menus");
    assert(layer.components.popupMenuLayer !is null,
      "popup menu layer lacks PopupMenuLayerComponent");
    assert(layer.components.switcher !is null,
      "popup menu layer lacks SwitcherComponent");
    const string rootName = orDefault(widgetName, "popupMenu");
    auto state = new MenuState();
    state.items = menuItems.dup;

    const ev = ui.getEvents().set!PopupMenuEvents();
    auto provider = new PopupMenuRowsProvider(ui, state, rootName, config);
    auto panel = buildPanel(ui, layer, rootName, provider);
    panel.components.widgetArray.itemsCount = state.items.length;

    auto menu = new PopupMenu(ui, state, panel);
    menu.style = config;
    menu.actionEvent = actionChoice.resolve(ui.getEvents(), ev.action.id);
    menu.closedEvent = closedChoice.resolve(ui.getEvents(), ev.closed.id);
    menu.syncCommandItems();
    return menu;
  }

private:
  PopupMenuStyle config;
  string widgetName = null;
  PopupMenuItem[] menuItems;
  EventChoice actionChoice;
  EventChoice closedChoice;

  Widget buildPanel(
    UiSystem ui,
    Widget layer,
    string panelName,
    PopupMenuRowsProvider provider
  ) {
    const closedMap = suppressedEventMap(ui.getEvents().set!PopupMenuEvents());
    auto b = WidgetBuilder.make(ui)
      .parent(layer)
      .name(panelName)
      .rect(RectF(0, 0, config.minWidth, config.rowHeight))
      // Shown only while the menu is open.
      .visible(false)
      .autoSize()
      .minWidth(config.minWidth)
      .anchorLeft(0.0f)
      .anchorTop(0.0f)
      .padding(config.panelPadding)
      .flexColumn()
      .gap(0.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.stretch)
      // Blocks the pointer so clicks on padding never reach the layer.
      .handleInput(true)
      // Row events are renamed here (`viewWidget` = panel); suppressed
      // while the menu is closed.
      .viewEvents(closedMap)
      .widgetArray(provider);

    if (config.cornerRadius > 0.0f) {
      b.roundBg(config.bg).bgRadius(config.cornerRadius);
    } else {
      b.bg(config.bg);
    }
    b.boxShadow(config.shadow.offset, config.shadow.blur, config.shadow.color);
    if (config.borderWidth > 0.0f) {
      b.border(config.border)
        .borderWidth(config.borderWidth)
        .borderStyle(
          config.cornerRadius > 0.0f ? Border.Style.round : Border.Style.rect
        )
        .borderRadius(config.cornerRadius);
    }
    return b.build();
  }
}

/// Handle of a built popup menu. Owns the item list, enabled flags and
/// highlight; row widgets are resynced by `DataSystem` in preLayout.
/// While open it receives the keys, text and wheel events that
/// `PopupMenuSystem` captures (`PopupMenuInputSink`).
final class PopupMenu : PopupMenuInputSink {
  /**
   * Shows the menu at window position `windowPos` with no highlight and
   * pushes its controller. Another open menu on the same layer is closed
   * first (sending its closed event; its controller must be on top of the
   * stack). Opening an open menu only moves it (no second push, no closed
   * event).
   */
  void open(PointF windowPos) {
    import std.algorithm.comparison : max;

    auto comp = getLayerComponent();
    if (comp.activeOwner !is null && comp.activeOwner !is this) {
      auto other = cast(PopupMenu) comp.activeOwner;
      assert(other !is null, "layer owner must be a PopupMenu");
      other.close();
    }
    comp.activeOwner = this;
    comp.style = style;
    comp.openPos = windowPos;
    ensureLayerSize();
    // First guess of the panel position; PopupMenuSystem flips and clamps
    // it after LayoutSystem has measured the panel.
    const PointF origin = absOriginOf(layer);
    const float x = max(0.0f, windowPos.x - origin.x + style.cursorOffset.x);
    const float y = max(0.0f, windowPos.y - origin.y + style.cursorOffset.y);
    panel.components.anchor.left = x;
    panel.components.anchor.top = y;
    panel.rect.x = x;
    panel.rect.y = y;
    syncCommandItems();
    state.highlighted.nullify();
    markRowsChanged();
    selectSwitcherChild(layer, panel, null);
    layer.update(WidgetUpdateScope.layout);
    panel.update(WidgetUpdateScope.layout);
    panel.components.view.setRenames(openEventMap);
    menuController.forgetPress();
    if (!controllerPushed) {
      // Safe during dispatch: the dispatcher iterates a snapshot of the
      // stack, so the menu sees events from the next one on.
      ui.pushController(menuController);
      controllerPushed = true;
      if (auto sys = ui.findWidgetSystem!PopupMenuSystem()) {
        sys.menuOpened(this);
      }
    }
  }

  /// Captured keyboard, text and wheel input of the open menu: handled by
  /// its controller (keys navigate/activate/close, the rest is eaten).
  override void handleCapturedInput(in AppEvent ev) {
    menuController.handleInputEvent(ev);
  }

  /// Hides the menu's panel, then the shared layer, pops its controller
  /// (which must be on top of the controller stack) and sends the closed
  /// event. No-op when it is already closed.
  void close() {
    closeWithAction(Nullable!size_t.init);
  }

  /// True while the menu's panel is shown.
  bool isOpen() const {
    return !panel.getReleased() && panel.visible;
  }

  /// Replaces the items with a copy of `newItems` (allowed to be empty).
  /// Existing rows are reused and surplus rows hidden on the next frame.
  void items(const(PopupMenuItem)[] newItems) {
    state.items = newItems.dup;
    syncCommandItems();
    state.highlighted.nullify();
    menuController.forgetPress();
    markRowsChanged();
    panel.update(WidgetUpdateScope.layout);
  }

  /// Returns whether item `index` is enabled (separators are disabled).
  bool getItemEnabled(size_t index) const {
    assert(index < state.items.length, "item index out of bounds");
    return state.items[index].enabled;
  }

  /// Enables or disables item `index`; disabling the highlighted item
  /// clears the highlight.
  void setItemEnabled(size_t index, bool newValue) {
    assert(index < state.items.length, "item index out of bounds");
    if (state.items[index].enabled == newValue) {
      return;
    }
    state.items[index].enabled = newValue;
    if (!newValue && isHighlighted(index)) {
      state.highlighted.nullify();
    }
    markRowsChanged();
  }

  /// Returns whether checkable item `index` is checked.
  bool getItemChecked(size_t index) const {
    assert(index < state.items.length, "item index out of bounds");
    return state.items[index].checked;
  }

  /// Sets the checked state of checkable item `index`.
  void setItemChecked(size_t index, bool newValue) {
    assert(index < state.items.length, "item index out of bounds");
    assert(state.items[index].checkable, "menu item is not checkable");
    if (state.items[index].checked == newValue) {
      return;
    }
    state.items[index].checked = newValue;
    markRowsChanged();
  }

  /// Returns the client identifier of item `index`.
  string itemId(size_t index) const {
    assert(index < state.items.length, "item index out of bounds");
    return state.items[index].id;
  }

  /// Number of entries, separators included.
  size_t getItemCount() const {
    return state.items.length;
  }

  /// Highlighted item index, or null when none.
  Nullable!size_t getHighlighted() const {
    return state.highlighted;
  }

  /// Highlights item `newValue`, or clears the highlight when null.
  void setHighlighted(Nullable!size_t newValue) {
    if (newValue == state.highlighted) {
      return;
    }
    state.highlighted = newValue;
    markRowsChanged();
  }

  /// The menu's panel widget (root of the menu tree, a child of the shared
  /// popup menu layer); the `viewWidget` of its action and closed events.
  Widget getRootWidget() {
    return panel;
  }

private:
  @disable this();

  this(UiSystem ui, MenuState state, Widget panel) {
    assert(ui !is null, "ui must not be null");
    assert(state !is null, "state must not be null");
    assert(panel !is null, "panel must not be null");
    assert(panel.getParent() !is null, "panel must be on the popup menu layer");
    this.ui = ui;
    this.state = state;
    this.panel = panel;
    this.layer = panel.getParent();
    events = ui.getEvents().set!PopupMenuEvents();
    openEventMap = internalEventMap(events);
    closedEventMap = suppressedEventMap(events);
    actionEvent = events.action.id;
    closedEvent = events.closed.id;
    menuController = new PopupMenuController(ui, this);
  }

  invariant {
    assert(ui !is null);
    assert(state !is null);
    assert(panel !is null);
    assert(layer !is null);
    assert(menuController !is null);
  }

  /// True when item `index` exists, is enabled and is not a separator.
  bool isActivatable(size_t index) const {
    return index < state.items.length &&
      state.items[index].enabled && !state.items[index].isSeparator;
  }

  /// True when item `index` is highlighted.
  bool isHighlighted(size_t index) const {
    return !state.highlighted.isNull && state.highlighted.get == index;
  }

  /**
   * Returns the next activatable item after `from` (before it when
   * `forward` is false), wrapping around; from a null (or stale) `from` the
   * first (last) activatable item. Null when no item is activatable.
   */
  Nullable!size_t stepActivatable(Nullable!size_t from, bool forward) const {
    const size_t n = state.items.length;
    if (n == 0) {
      return Nullable!size_t.init;
    }
    const bool fromNone = from.isNull || from.get >= n;
    // Starting "before" the first (after the last) item lands on it first.
    const size_t start = fromNone ? (forward ? n - 1 : 0) : from.get;
    foreach (step; 1 .. n + 1) {
      const size_t i = forward ? (start + step) % n : (start + n - step) % n;
      if (isActivatable(i)) {
        return Nullable!size_t(i);
      }
    }
    return Nullable!size_t.init;
  }

  /// Returns the item index of row widget `row`, or null when `row` is not
  /// a row of this menu or is a hidden surplus row. `row` is allowed to be
  /// null.
  Nullable!size_t rowIndexOf(Widget row) {
    if (row is null) {
      return Nullable!size_t.init;
    }
    foreach (i, child; panel.getChildren()) {
      if (child is row) {
        if (i < state.items.length && child.visible) {
          return Nullable!size_t(i);
        }
        break;
      }
    }
    return Nullable!size_t.init;
  }

  /// Closes the menu, then sends the action event for activatable item
  /// `index`, then the closed event.
  void activate(size_t index) {
    assert(isActivatable(index), "item is not activatable");
    closeWithAction(Nullable!size_t(index));
  }

  /// Closes the menu; sends the action event for `action` (if not null),
  /// then the closed event. No-op when already closed.
  void closeWithAction(Nullable!size_t action) {
    if (panel.getReleased()) {
      // Released with its layer: nothing to hide, no events.
      popMenuController();
      return;
    }
    if (!panel.visible && !controllerPushed) {
      return;
    }
    auto comp = getLayerComponent();
    if (comp.activeOwner is this) {
      comp.clearActive();
      selectSwitcherChild(layer, null, null);
    } else if (panel.visible) {
      panel.visible = false;
      panel.update(WidgetUpdateScope.layout);
    }
    // Hover leave events of the hidden rows arrive after the controller is
    // gone; suppress the internal events at the source while closed.
    panel.components.view.setRenames(closedEventMap);
    if (!state.highlighted.isNull) {
      state.highlighted.nullify();
      markRowsChanged();
    }
    menuController.resetPointer();
    popMenuController();
    if (!action.isNull) {
      const EventId cmd = state.items[action.get].command;
      if (!cmd.isNull) {
        ui.getCommands().fire(
          cmd, CommandPayload(CommandPhase.press, false, CommandSource.menu)
        );
      } else {
        emitViewPayloadEvent(ui, actionEvent, panel, MenuItem(action.get));
      }
    }
    emitViewEvent(ui, closedEvent, panel);
  }

  /// Syncs label, shortcut, checkable, enabled and checked from
  /// `CommandRegistry` for all command-bound items.
  void syncCommandItems() {
    auto reg = ui.getCommands();
    auto model = reg.getStateModel();
    foreach (ref it; state.items) {
      if (it.command.isNull) {
        continue;
      }
      it.id = reg.getEventRegistry().name(it.command);
      it.label = reg.label(it.command);
      it.shortcut = reg.shortcutText(it.command);
      it.checkable = reg.isCheckable(it.command);
      it.enabled = model.getEnabled(it.command);
      it.checked = it.checkable && model.getChecked(it.command);
    }
  }

  /// Pops the menu controller when it is on the stack. Safe during
  /// dispatch (the dispatcher iterates a snapshot of the stack).
  void popMenuController() {
    if (!controllerPushed) {
      return;
    }
    assert(isMenuControllerOnTop(),
      "popup menu controller must be on top of the controller stack");
    controllerPushed = false;
    if (auto sys = ui.findWidgetSystem!PopupMenuSystem()) {
      sys.menuClosed(this);
    }
    ui.popController();
  }

  /// True when the menu controller is the top controller (always true when
  /// `ui` cannot report its top controller).
  bool isMenuControllerOnTop() {
    import yguilib.internal.uisystem_impl : UiSystemImpl;

    auto impl = cast(UiSystemImpl) ui;
    return impl is null || impl.getActiveControllerOrNull() is menuController;
  }

  /// Called when the panel widget is released (also first when its layer
  /// is): pops the controller and, when this menu was open, forgets it and
  /// hides the layer. Sends no events.
  void onPanelReleased() {
    auto comp = layer.components.popupMenuLayer;
    if (!layer.getReleased() && comp !is null && comp.activeOwner is this) {
      comp.clearActive();
      selectSwitcherChild(layer, null, panel);
    }
    popMenuController();
  }

  /// True when `ev` is the shared layer's backdrop mouse-down event (a
  /// press outside the panel). A layer without a mouse-down event emits
  /// none, so outside presses are swallowed without closing.
  bool isBackdropEvent(in AppEvent ev) {
    if (ev.getView().widget !is layer) {
      return false;
    }
    auto mouse = layer.components.mouseEvent;
    return mouse !is null && !mouse.mouseDown.isNull &&
      ev.getView().id == mouse.mouseDown;
  }

  PopupMenuLayerComponent getLayerComponent() {
    auto comp = layer.components.popupMenuLayer;
    assert(comp !is null, "layer lacks PopupMenuLayerComponent");
    return comp;
  }

  /// Sizes a never-laid-out (zero-size) shared layer to its parent.
  void ensureLayerSize() {
    if (layer.getParent() is null ||
        (layer.rect.width > 0.0f && layer.rect.height > 0.0f)) {
      return;
    }
    // A zero-size layer would be culled before LayoutSystem stretches it,
    // delaying row creation by one frame.
    layer.rect.width = layer.getParent().rect.width;
    layer.rect.height = layer.getParent().rect.height;
  }

  void markRowsChanged() {
    WidgetArrayComponent arr = panel.components.widgetArray;
    arr.itemsCount = state.items.length;
    arr.modelChanged = true;
    panel.update(WidgetUpdateScope.visuals);
  }

  UiSystem ui;
  MenuState state;
  /// The menu's row panel (root of the menu tree).
  Widget panel;
  /// The shared popup menu layer, parent of `panel`.
  Widget layer;
  PopupMenuStyle style;
  PopupMenuController menuController;
  /// True while `menuController` is on the controller stack.
  bool controllerPushed;
  /// Panel rename maps: identity while open, suppressing while closed.
  EventIdMap openEventMap;
  EventIdMap closedEventMap;
  /// Events sent on activation and after closing (null = none).
  EventId actionEvent;
  EventId closedEvent;
  /// The popup menu event set of `ui`.
  PopupMenuEvents events;
}

private:

/// Mouse buttons that activate items: left (1) and right (3).
enum ubyte leftMouseButton = 1;
enum ubyte rightMouseButton = 3;

/// Panel rename map of an open menu: internal events pass, renamed to
/// themselves.
EventIdMap internalEventMap(in PopupMenuEvents ev) {
  EventIdMap map;
  map.set(ev.itemEnter, ev.itemEnter);
  map.set(ev.itemLeave, ev.itemLeave);
  map.set(ev.itemDown, ev.itemDown);
  map.set(ev.itemUp, ev.itemUp);
  return map;
}

/// Panel rename map of a closed menu: internal events are suppressed.
EventIdMap suppressedEventMap(in PopupMenuEvents ev) {
  EventIdMap map;
  map.set(ev.itemEnter, nullEventId);
  map.set(ev.itemLeave, nullEventId);
  map.set(ev.itemDown, nullEventId);
  map.set(ev.itemUp, nullEventId);
  return map;
}

/**
 * Interaction controller of one `PopupMenu`. It is on the controller stack
 * only while the menu is open, relying on `PopupMenuSystem` (capture pass
 * via `handleInputEvent`) plus internal `AppEvent.Kind.view` events: it
 * consumes keyboard, text and wheel events and the menu's internal view
 * events; raw mouse events pass on to `InputSystem`.
 */
final class PopupMenuController : DefaultController {
  this(UiSystem ui, PopupMenu menu) {
    assert(ui !is null, "ui must not be null");
    assert(menu !is null, "menu must not be null");
    super(ui);
    this.menu = menu;
  }

  invariant {
    assert(menu !is null);
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (handleInputEvent(ev)) {
      return consumedResult();
    }
    if (ev.getKind() == AppEvent.Kind.view && isOwnEvent(ev)) {
      handleOwnEvent(ev);
      return consumedResult();
    }
    return super.handleEvent(ev);
  }

  /**
   * Handles keyboard, text and wheel input of the open menu (normally from
   * `PopupMenuSystem`'s capture pass): keys navigate, activate or close,
   * the rest is eaten. Returns true for those event kinds (consumed).
   */
  bool handleInputEvent(in AppEvent ev) {
    switch (ev.getKind()) {
    case AppEvent.Kind.keyDown:
      handleKeyDown(ev.getKeyData());
      return true;
    case AppEvent.Kind.keyUp:
    case AppEvent.Kind.textInput:
    case AppEvent.Kind.textEditing:
    case AppEvent.Kind.mouseWheel:
    case AppEvent.Kind.pinch:
      return true;
    default:
      return false;
    }
  }

  override void onWidgetReleased(Widget w) {
    if (w is menu.panel) {
      menu.onPanelReleased();
    }
  }

  /// Forgets a press inside the menu, so a release that follows (open,
  /// move or item change) never activates. Hover stays: `InputSystem`
  /// keeps sending enter/leave for rows that remain visible.
  void forgetPress() {
    pressInside = false;
  }

  /// Forgets the hovered row and a press (on close: the leave events of
  /// the hidden rows are suppressed).
  void resetPointer() {
    hoveredRow.nullify();
    pressInside = false;
  }

private:
  static HandleResult consumedResult() {
    return HandleResult.consumed();
  }

  /// True for the menu's row events and the layer's backdrop event.
  bool isOwnEvent(in AppEvent ev) {
    if (menu.isBackdropEvent(ev)) {
      return true;
    }
    if (ev.getView().viewWidget !is menu.panel) {
      return false;
    }
    const id = ev.getView().id;
    const e = menu.events;
    return id == e.itemEnter || id == e.itemLeave || id == e.itemDown ||
      id == e.itemUp;
  }

  void handleKeyDown(in AppEvent.KeyData k) {
    if (isKey(k, Keycode.down, Scancode.down)) {
      menu.setHighlighted(menu.stepActivatable(menu.getHighlighted(), true));
    } else if (isKey(k, Keycode.up, Scancode.up)) {
      menu.setHighlighted(menu.stepActivatable(menu.getHighlighted(), false));
    } else if (isKey(k, Keycode.home, Scancode.home)) {
      menu.setHighlighted(menu.stepActivatable(Nullable!size_t.init, true));
    } else if (isKey(k, Keycode.end, Scancode.end)) {
      menu.setHighlighted(menu.stepActivatable(Nullable!size_t.init, false));
    } else if (isKey(k, Keycode.return_, Scancode.return_) ||
        isKey(k, Keycode.kpEnter, Scancode.kpEnter)) {
      const Nullable!size_t h = menu.getHighlighted();
      if (!h.isNull && menu.isActivatable(h.get)) {
        menu.activate(h.get);
      }
    } else if (isKey(k, Keycode.escape, Scancode.escape)) {
      menu.close();
    }
  }

  static bool isKey(in AppEvent.KeyData k, Keycode key, Scancode scancode) {
    return k.key == key || k.scancode == scancode;
  }

  void handleOwnEvent(AppEvent ev) {
    if (menu.isBackdropEvent(ev)) {
      menu.close();
      return;
    }
    const id = ev.getView().id;
    const e = menu.events;
    const Nullable!size_t row = menu.rowIndexOf(ev.getView().widget);
    if (row.isNull) {
      return;
    }
    const auto val = ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
    if (id == e.itemEnter) {
      hoveredRow = row;
      // Disabled items and separators show no highlight.
      menu.setHighlighted(menu.isActivatable(row.get)
        ? row : Nullable!size_t.init);
    } else if (id == e.itemLeave) {
      if (hoveredRow == row) {
        hoveredRow.nullify();
      }
      if (menu.isHighlighted(row.get)) {
        menu.setHighlighted(Nullable!size_t.init);
      }
    } else if (id == e.itemDown) {
      if (isActivationButton(val.buttons)) {
        pressInside = true;
      }
    } else if (id == e.itemUp) {
      releaseOverRow(val.buttons);
    }
  }

  /// Activates the hovered row on a release when the press started inside
  /// the open menu (the release of the click that opened it never does).
  /// The release goes to the pressed row; the hovered row decides.
  void releaseOverRow(ubyte button) {
    const bool started = pressInside;
    pressInside = false;
    if (!started || !isActivationButton(button) || hoveredRow.isNull) {
      return;
    }
    const size_t index = hoveredRow.get;
    if (menu.isActivatable(index)) {
      menu.activate(index);
    }
  }

  static bool isActivationButton(ubyte button) {
    return button == leftMouseButton || button == rightMouseButton;
  }

  PopupMenu menu;
  /// Row under the pointer (from enter/leave), or null.
  Nullable!size_t hoveredRow;
  /// True after a left/right press on a row of the open menu.
  bool pressInside;
}

/// Item list and highlight shared by the handle and the rows provider.
final class MenuState {
  PopupMenuItem[] items;
  Nullable!size_t highlighted;
}

/// Names of one row and its children, cached per row index.
struct RowNames {
  string row;
  string label;
  string shortcut;
  string sep;
  /// Child of the label.
  string check;
}

/// Creates generic rows (label | shortcut | separator line) and configures
/// them from the shared `MenuState`. The check mark is a child of the label,
/// in its left padding.
final class PopupMenuRowsProvider : WidgetArrayProvider {
  this(
    UiSystem ui,
    MenuState state,
    string rootName,
    in PopupMenuStyle style
  ) {
    assert(ui !is null, "ui must not be null");
    assert(state !is null, "state must not be null");
    this.ui = ui;
    this.state = state;
    this.rootName = rootName;
    this.style = style;
    events = ui.getEvents().set!PopupMenuEvents();
    mark = checkmarkFromSide(
      style.checkColumnWidth, 0.0f, CheckmarkStyle.init
    );
  }

  invariant {
    assert(ui !is null);
    assert(state !is null);
  }

  override void addWidget(Widget parent) {
    assert(parent !is null, "parent must not be null");
    const string rowName = rootName ~ "Row";
    auto row = WidgetBuilder.make(ui)
      .parent(parent)
      .name(rowName)
      .autoWidth()
      .fixedHeight(style.rowHeight)
      .padding(style.rowPadding)
      .flexRow()
      .gap(style.shortcutGap)
      .justify(JustifyContent.spaceBetween)
      .alignItems(AlignItems.center)
      .roundBg(ColorF(0, 0, 0, 0))
      .bgRadius(style.highlightRadius)
      .onMouseEnter(events.itemEnter)
      .onMouseLeave(events.itemLeave)
      .onMouseDown(events.itemDown)
      .onMouseUp(events.itemUp)
      .build();
    buildRowLabel(row, rowName ~ "Label", style.text);
    buildRowText(row, rowName ~ "Shortcut", style.shortcutText);
    WidgetBuilder.make(ui)
      .parent(row)
      .name(rowName ~ "Sep")
      .visible(false)
      .fractionWidth(1.0f)
      .fixedHeight(style.separatorThickness)
      .bg(style.separator)
      .build();
  }

  override void updateWidgetAt(Widget w, size_t index) {
    assert(w !is null, "w must not be null");
    assert(index < state.items.length, "row index out of bounds");
    assert(w.getChildren().length == 3, "row must have 3 children");
    applyNames(w, index);
    const PopupMenuItem it = state.items[index];
    Widget label = w.getChildren()[0];
    Widget shortcut = w.getChildren()[1];
    Widget sep = w.getChildren()[2];
    applyVisible(label, !it.isSeparator);
    applyVisible(shortcut, !it.isSeparator && it.shortcut.length > 0);
    applyVisible(sep, it.isSeparator);
    applyHeight(w, it.isSeparator ? style.separatorHeight : style.rowHeight);

    const bool lit = !it.isSeparator && !state.highlighted.isNull &&
      state.highlighted.get == index;
    applyRowBg(w, lit ? style.highlightBg : ColorF(0, 0, 0, 0));
    if (it.isSeparator) {
      return;
    }
    const ColorF labelColor = !it.enabled ? style.disabledText
      : (lit ? style.highlightText : style.text);
    const ColorF shortcutColor = !it.enabled ? style.disabledText
      : (lit ? style.highlightText : style.shortcutText);
    applyText(label, it.label, labelColor);
    applyCheck(label, it.checkable && it.checked, labelColor);
    applyText(shortcut, it.shortcut, shortcutColor);
  }

private:
  void buildRowLabel(Widget row, string textName, ColorF color) {
    Widget label = WidgetBuilder.make(ui)
      .parent(row)
      .name(textName)
      .autoSize()
      .text("")
      .textColor(color)
      .fontSize(style.fontSize)
      .textAlign(TextLabel.Alignment.left)
      .ellipsis(false)
      .build();
    buildRowCheck(label, textName ~ "Check", color);
  }

  /// Builds the hidden check mark widget of `label`. It is as tall as the
  /// label, so that the mark is centered in it.
  void buildRowCheck(Widget label, string checkName, ColorF color) {
    auto icon = new IconComponent();
    icon.style.size = style.checkColumnWidth;
    icon.style.strokeWidth =
      style.checkColumnWidth * CheckmarkStyle.init.strokeWidth;
    WidgetBuilder.make(ui)
      .parent(label)
      .name(checkName)
      .visible(false)
      .fixedWidth(style.checkColumnWidth)
      .anchorLeft(-getCheckColumnExtent())
      .anchorTop(0.0f)
      .anchorBottom(0.0f)
      .text("")
      .textColor(color)
      .component(icon)
      .build();
  }

  /// Width of the check column and its gap.
  float getCheckColumnExtent() const {
    return style.checkColumnWidth + style.checkGap;
  }

  void buildRowText(Widget row, string textName, ColorF color) {
    WidgetBuilder.make(ui)
      .parent(row)
      .name(textName)
      .autoSize()
      .text("")
      .textColor(color)
      .fontSize(style.fontSize)
      .textAlign(TextLabel.Alignment.left)
      .ellipsis(false)
      .build();
  }

  void applyNames(Widget row, size_t index) {
    import std.format : format;

    while (names.length <= index) {
      const string base = format("%sRow_%d", rootName, names.length);
      names ~= RowNames(
        base, base ~ "Label", base ~ "Shortcut", base ~ "Sep",
        base ~ "LabelCheck"
      );
    }
    const RowNames n = names[index];
    if (row.name == n.row) {
      return;
    }
    row.name = n.row;
    row.getChildren()[0].name = n.label;
    row.getChildren()[1].name = n.shortcut;
    row.getChildren()[2].name = n.sep;
    row.getChildren()[0].getChildren()[0].name = n.check;
  }

  static void applyVisible(Widget w, bool v) {
    if (w.visible != v) {
      w.visible = v;
      w.update(WidgetUpdateScope.layout);
    }
  }

  static void applyHeight(Widget w, float h) {
    if (w.components.size.height.value != h ||
        w.components.size.height.mode != SizingMode.fixed) {
      w.components.size.height = Dimension(h, SizingMode.fixed);
      w.rect.height = h;
      w.update(WidgetUpdateScope.layout);
    }
  }

  static void applyRowBg(Widget w, ColorF c) {
    if (w.components.background.color != c) {
      w.components.background.color = c;
      w.update(WidgetUpdateScope.visuals);
    }
  }

  bool hasAnyCheckable() const {
    foreach (const it; state.items) {
      if (!it.isSeparator && it.checkable) {
        return true;
      }
    }
    return false;
  }

  /// Reserves the check column of `label` when the menu has a checkable item,
  /// and shows the mark in it when `checked`.
  void applyCheck(Widget label, bool checked, ColorF color) {
    const bool column = hasAnyCheckable();
    applyCheckColumn(label, column);
    Widget check = label.getChildren()[0];
    applyVisible(check, column);
    if (check.components.icon.setIcon(checked ? mark : VectorIcon.init)) {
      check.update(WidgetUpdateScope.visuals);
    }
    TextLabel tl = check.components.textLabel;
    if (tl.color != color) {
      tl.color = color;
      check.update(WidgetUpdateScope.visuals);
    }
  }

  /// The column is left padding, so that the auto size of `label` includes
  /// it; the minimum height keeps room for the mark.
  void applyCheckColumn(Widget label, bool column) {
    const float left = column ? getCheckColumnExtent() : 0.0f;
    const float minHeight = column ? style.checkColumnWidth : 0.0f;
    auto size = label.components.size;
    if (size.padding.left == left && size.minHeight == minHeight) {
      return;
    }
    size.padding.left = left;
    size.minHeight = minHeight;
    label.update(WidgetUpdateScope.layout);
  }

  static void applyText(Widget w, string caption, ColorF color) {
    TextLabel tl = w.components.textLabel;
    if (tl.caption != caption) {
      tl.caption = caption;
      w.update(WidgetUpdateScope.content);
    }
    if (tl.color != color) {
      tl.color = color;
      w.update(WidgetUpdateScope.visuals);
    }
  }

  UiSystem ui;
  MenuState state;
  string rootName;
  PopupMenuEvents events;
  PopupMenuStyle style;
  VectorIcon mark;
  RowNames[] names;
}

version (unittest) {
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.internal.data_system : DataSystem;
  import yguilib.widgets.internal.layout_system : LayoutSystem;
  import yguilib.widgets.internal.popup_menu_system : PopupMenuSystem;
  import yguilib.widgets.system : WidgetSystem, WidgetSystemContext;

  /// Headless stand-in for one pipeline frame: collect, DataSystem
  /// preLayout, LayoutSystem and PopupMenuSystem layout.
  final class TestFrame {
    this(Widget root) {
      assert(root !is null);
      this.root = root;
      collector = new VisibleWidgetsCollector();
      dataSys = new DataSystem();
      layoutSys = new LayoutSystem();
      menuSys = new PopupMenuSystem();
    }

    void run() {
      WidgetSystemContext ctx;
      ctx.root = root;
      ctx.visibleWidgets = collector.collectVisibleWithViewport(
        root, root.rect.width, root.rect.height, false
      );
      dataSys.preLayout(ctx);
      ctx.unclippedWidgets = collector.collectVisibleWithViewport(
        root, root.rect.width, root.rect.height, true
      );
      layoutSys.layout(ctx);
      menuSys.layout(ctx);
    }

    Widget root;
    VisibleWidgetsCollector collector;
    DataSystem dataSys;
    LayoutSystem layoutSys;
    PopupMenuSystem menuSys;
  }

  Widget makeTestRoot(UiSystem ui) {
    return WidgetBuilder.make(ui)
      .name("root")
      .rect(RectF(0, 0, 400, 300))
      .build();
  }

  /// Builds the shared popup menu layer under `root` when `ui` has none,
  /// then the test menu on it.
  PopupMenu makeTestMenu(UiSystem ui, Widget root) {
    import yguilib.controls.ui_layers : createPopupMenuLayer;

    if (ui.getPopupMenuLayer() is null) {
      createPopupMenuLayer(ui, root);
    }
    PopupMenuBuilder b;
    return b.name("menu")
      .item("cut", "Cut", "Ctrl+X")
      .item("copy", "Copy", "Ctrl+C")
      .separator()
      .item("paste", "Paste", "")
      .build(ui);
  }
}

// Tree shape, names and row creation on the first frame after open.
unittest {
  import yguilib.widgets.test_fixture : verifyAllNamed;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  auto menu = makeTestMenu(ui, root);
  Widget layer = ui.getPopupMenuLayer();
  Widget panel = menu.getRootWidget();
  assert(layer.getParent() is root && panel.getParent() is layer);
  assert(panel.name == "menu");
  // Default right-bottom drop shadow from the style.
  assert(panel.components.background.shadow == PopupMenuStyle.init.shadow);
  assert(panel.components.background.shadow.isVisible());
  assert(!layer.visible && !panel.visible && !menu.isOpen());
  assert(layer.handleInput && panel.handleInput);
  assert(panel.components.view !is null);
  // Internal events are suppressed while closed.
  const pev = ui.getEvents().set!PopupMenuEvents();
  assert(panel.components.view.renameIds.lookup(pev.itemDown).isNull);
  auto comp = layer.components.popupMenuLayer;
  auto sw = layer.components.switcher;
  assert(comp !is null && sw !is null && sw.activeChild(layer) is null);
  assert(panel.components.widgetArray.itemsCount == 4);
  assert(menu.getItemCount() == 4);
  assert(menu.itemId(2) == "" && menu.itemId(3) == "paste");

  auto frame = new TestFrame(root);
  frame.run();
  assert(panel.getChildren().length == 0, "closed menu must not build rows");

  menu.open(PointF(50, 60));
  assert(menu.isOpen() && layer.visible && panel.visible);
  assert(sw.activeChild(layer) is panel && comp.activeOwner is menu);
  assert(menu.getHighlighted().isNull);
  assert(*panel.components.view.renameIds.lookup(pev.itemDown) ==
    pev.itemDown);
  frame.run();
  assert(panel.getChildren().length == 4);
  assert(layer.rect.width == 400.0f && layer.rect.height == 300.0f);
  Widget row0 = panel.getChildren()[0];
  assert(row0.name == "menuRow_0");
  assert(row0.getChildren()[0].name == "menuRow_0Label");
  assert(row0.getChildren()[1].name == "menuRow_0Shortcut");
  assert(row0.getChildren()[2].name == "menuRow_0Sep");
  Widget check0 = row0.getChildren()[0].getChildren()[0];
  assert(check0.name == "menuRow_0LabelCheck");
  // No checkable item: no check column; neither widget takes the pointer.
  assert(!check0.visible && row0.getChildren()[0].rect.width == 0.0f);
  assert(!row0.getChildren()[0].handleInput && !check0.handleInput);
  assert(row0.getChildren()[0].components.textLabel.caption == "Cut");
  assert(row0.getChildren()[1].components.textLabel.caption == "Ctrl+X");
  assert(row0.handleInput && row0.inputEnabled);
  assert(row0.components.mouseEvent.mouseEnter == pev.itemEnter);

  Widget sepRow = panel.getChildren()[2];
  assert(!sepRow.getChildren()[0].visible && !sepRow.getChildren()[1].visible);
  assert(sepRow.getChildren()[2].visible);
  assert(sepRow.rect.height == PopupMenuStyle.init.separatorHeight);
  // Item without a shortcut hides the shortcut column.
  assert(!panel.getChildren()[3].getChildren()[1].visible);
  verifyAllNamed(layer);

  // Panel placed at the open point plus the cursor offset.
  assert(panel.rect.x == 51.0f && panel.rect.y == 61.0f);

  menu.close();
  assert(!menu.isOpen() && !layer.visible && !panel.visible);
  assert(sw.activeChild(layer) is null && comp.activeOwner is null);
  menu.close();
  assert(!menu.isOpen());
}

// Separators and disabled items are not activatable; toggling enabled
// updates the row colors; highlight paints the row.
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  auto menu = makeTestMenu(ui, root);
  Widget panel = menu.getRootWidget();
  auto frame = new TestFrame(root);
  menu.open(PointF(10, 10));
  frame.run();

  const PopupMenuStyle st;
  assert(menu.isActivatable(0) && menu.isActivatable(3));
  assert(!menu.isActivatable(2), "separator must not be activatable");
  assert(!menu.getItemEnabled(2));
  assert(!menu.isActivatable(4));

  Widget label1 = panel.getChildren()[1].getChildren()[0];
  Widget short1 = panel.getChildren()[1].getChildren()[1];
  assert(label1.components.textLabel.color == st.text);
  assert(short1.components.textLabel.color == st.shortcutText);
  menu.setItemEnabled(1, false);
  assert(!menu.getItemEnabled(1) && !menu.isActivatable(1));
  assert(panel.components.widgetArray.modelChanged);
  frame.run();
  assert(!panel.components.widgetArray.modelChanged);
  assert(label1.components.textLabel.color == st.disabledText);
  assert(short1.components.textLabel.color == st.disabledText);
  menu.setItemEnabled(1, true);
  frame.run();
  assert(label1.components.textLabel.color == st.text);

  Widget row0 = panel.getChildren()[0];
  menu.setHighlighted(Nullable!size_t(0));
  assert(menu.getHighlighted().get == 0);
  frame.run();
  assert(row0.components.background.color == st.highlightBg);
  assert(row0.getChildren()[0].components.textLabel.color == st.highlightText);
  menu.setHighlighted(Nullable!size_t.init);
  frame.run();
  assert(row0.components.background.color == ColorF(0, 0, 0, 0));
  assert(row0.getChildren()[0].components.textLabel.color == st.text);

  // Reopening clears the highlight.
  menu.setHighlighted(Nullable!size_t(3));
  menu.close();
  menu.open(PointF(10, 10));
  assert(menu.getHighlighted().isNull);
}

// items(...) shrinks and grows: rows are reused, surplus rows hidden.
unittest {
  import yguilib.widgets.test_fixture : verifyAllNamed;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  auto menu = makeTestMenu(ui, root);
  Widget panel = menu.getRootWidget();
  auto frame = new TestFrame(root);
  menu.open(PointF(10, 10));
  frame.run();
  assert(panel.getChildren().length == 4);
  Widget[] rows = panel.getChildren().dup;

  // Row 2 was a separator; it becomes an item row again later.
  menu.items([
    PopupMenuItem.item("a", "Alpha", ""),
    PopupMenuItem.separator(),
  ]);
  assert(menu.getItemCount() == 2);
  frame.run();
  assert(panel.getChildren().length == 4);
  assert(panel.getChildren()[0].visible && panel.getChildren()[1].visible);
  assert(!panel.getChildren()[2].visible && !panel.getChildren()[3].visible);
  assert(panel.getChildren()[0].getChildren()[0].components.textLabel.caption ==
    "Alpha");
  assert(panel.getChildren()[1].getChildren()[2].visible);

  PopupMenuItem disabled = PopupMenuItem.item("e", "Echo", "F5");
  disabled.enabled = false;
  menu.items([
    PopupMenuItem.item("b", "Bravo", "F1"),
    PopupMenuItem.item("c", "Charlie", "F2"),
    PopupMenuItem.item("d", "Delta", "F3"),
    disabled,
    PopupMenuItem.item("f", "Foxtrot", "F6"),
  ]);
  frame.run();
  assert(panel.getChildren().length == 5);
  foreach (i, row; rows) {
    assert(panel.getChildren()[i] is row, "rows must be reused");
    assert(row.visible);
  }
  Widget row1 = panel.getChildren()[1];
  assert(!row1.getChildren()[2].visible && row1.getChildren()[0].visible);
  assert(row1.rect.height == PopupMenuStyle.init.rowHeight);
  assert(row1.getChildren()[0].components.textLabel.caption == "Charlie");
  assert(panel.getChildren()[3].getChildren()[0].components.textLabel.color ==
    PopupMenuStyle.init.disabledText);
  assert(!menu.isActivatable(3) && menu.isActivatable(4));
  assert(menu.itemId(4) == "f");
  assert(panel.getChildren()[4].name == "menuRow_4");
  verifyAllNamed(menu.getRootWidget());
}

// PopupMenuSystem flips/clamps the measured panel near the corner and uses
// the layer's absolute origin.
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  auto menu = makeTestMenu(ui, root);
  Widget panel = menu.getRootWidget();
  auto frame = new TestFrame(root);
  menu.open(PointF(395, 295));
  frame.run();
  const PopupMenuStyle st;
  assert(panel.rect.width >= st.minWidth);
  assert(panel.rect.height > 0.0f);
  assert(panel.rect.x + panel.rect.width <= 400.0f - st.edgeMargin);
  assert(panel.rect.y + panel.rect.height <= 300.0f - st.edgeMargin);
  assert(panel.rect.x == 395.0f - 1.0f - panel.rect.width);
  assert(panel.rect.y == 295.0f - 1.0f - panel.rect.height);

  // Re-open in the middle: placed right/below again.
  menu.close();
  menu.open(PointF(20, 30));
  frame.run();
  assert(panel.rect.x == 21.0f && panel.rect.y == 31.0f);
}

version (unittest) {
  import yguilib.controller : Controller;
  import yguilib.controls.text_input : TextInputBuilder;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.internal.focus_system : FocusSystem;
  import yguilib.widgets.internal.input_system : InputSystem;
  import yguilib.widgets.internal.text_edit_system : TextEditSystem;
  import yguilib.widgets.text_edit_comp : TextEditComponent, TextEditModel;
  import yguilib.widgets.visible : VisibleWidget;

  /// Headless UiSystem queueing sent events, mirroring the controller stack
  /// and focusing through its own `FocusSystem`.
  final class HarnessUi : UiSystemImpl {
    AppEvent[] queue;
    Controller[] stack;
    FocusSystem focusSys;

    this() {
      super(null);
      focusSys = new FocusSystem();
      focusSys.onRegister(this);
    }

    override void sendAppEvent(AppEvent ev) {
      queue ~= ev;
    }

    override void pushController(Controller c) {
      super.pushController(c);
      stack ~= c;
    }

    override void popController() {
      super.popController();
      if (stack.length > 0) {
        stack = stack[0 .. $ - 1];
      }
    }

    override void focusWidget(Widget w) {
      focusSys.focusWidget(w);
    }

    override Widget getFocusedWidget() {
      return focusSys.getFocusedWidget();
    }

    override bool getFocusVisible() {
      return focusSys.getFocusVisible();
    }

    override void clearFocus() {
      focusSys.clearFocus();
    }
  }

  /// Client controller below the menu: records every event and opens the
  /// menu on a right press on the `target` widget.
  final class BelowController : DefaultController {
    AppEvent[] seen;
    PopupMenu menu;
    EventRegistry reg;

    this(UiSystem ui) {
      assert(ui !is null);
      super(ui);
      reg = ui.getEvents();
    }

    override HandleResult handleEvent(AppEvent ev) {
      seen ~= ev;
      if (ev.getKind() == AppEvent.Kind.view &&
          ev.getView().id == reg.find("targetDown") && menu !is null) {
        const auto val =
          ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
        if (val.buttons == rightMouseButton) {
          menu.open(PointF(val.windowX, val.windowY));
        }
      }
      return super.handleEvent(ev);
    }

    /// Names of the recorded view events, in order.
    string[] getViewNames() {
      string[] names;
      foreach (ref ev; seen) {
        if (ev.getKind() == AppEvent.Kind.view) {
          names ~= reg.name(ev.getView().id);
        }
      }
      return names;
    }

    /// Recorded view events named `name`.
    AppEvent[] viewEventsNamed(string name) {
      AppEvent[] res;
      foreach (ref ev; seen) {
        if (ev.getKind() == AppEvent.Kind.view
            && ev.getView().id == reg.find(name)) {
          res ~= ev;
        }
      }
      return res;
    }

    /// Number of recorded events of `kind`.
    size_t countKind(AppEvent.Kind kind) {
      size_t n = 0;
      foreach (ref ev; seen) {
        if (ev.getKind() == kind) {
          n++;
        }
      }
      return n;
    }
  }

  /**
   * Root (400x300) with a full-size `target` (opens the menu on a right
   * press, top 240 px), a text edit below it and the shared popup menu
   * layer with the test menu on top.
   * Dispatches like `UiSystemImpl`: capture (open menu, focus keys, text
   * edit), controllers newest first, then the Focus/Input/TextEdit bubble
   * pass; `frame` runs preLayout, layout and
   * postLayout (hover refresh).
   */
  final class MenuHarness {
    HarnessUi ui;
    Widget root;
    Widget target;
    Widget edit;
    TextEditComponent editComp;
    PopupMenu menu;
    Widget layer;
    Widget panel;
    BelowController below;
    InputSystem input;
    TextEditSystem textSys;
    DataSystem dataSys;
    LayoutSystem layoutSys;
    PopupMenuSystem menuSys;
    VisibleWidgetsCollector clipped;
    VisibleWidgetsCollector unclipped;
    VisibleWidget[] visible;

    this() {
      ui = new HarnessUi();
      root = makeTestRoot(ui);
      target = WidgetBuilder.make(ui)
        .parent(root)
        .name("target")
        .rect(RectF(0, 0, 400, 240))
        .handleInput(true)
        .onMouseDown(ui.getEvents().register("targetDown"))
        .onMouseUp(ui.getEvents().register("targetUp"))
        .build();
      buildEdit();
      // The shared layer is the last root child (built by makeTestMenu).
      menu = makeTestMenu(ui, root);
      layer = ui.getPopupMenuLayer();
      panel = menu.getRootWidget();
      below = new BelowController(ui);
      below.menu = menu;
      ui.pushController(below);
      input = new InputSystem(ui);
      textSys = new TextEditSystem(ui.getEvents());
      textSys.onRegister(ui);
      dataSys = new DataSystem();
      layoutSys = new LayoutSystem();
      menuSys = new PopupMenuSystem();
      clipped = new VisibleWidgetsCollector();
      unclipped = new VisibleWidgetsCollector();
      frame();
    }

    void buildEdit() {
      import yguilib.model : ModelTracker;

      auto model = new TextEditModel();
      model.text = "hello";
      model.cursor = 5;
      model.selStart = 5;
      model.selEnd = 5;
      auto tracker = ModelTracker!TextEditModel(model);
      TextInputBuilder b;
      edit = b.name("edit")
        .tracker(tracker)
        .contextMenu(false)
        .build(ui, root, RectF(20, 250, 120, 28));
      editComp = edit.components.textEdit;
      editComp.measurer = (string s) => 10.0f * s.length;
    }

    WidgetSystemContext getContext() {
      WidgetSystemContext ctx;
      ctx.host = ui;
      ctx.root = root;
      ctx.visibleWidgets = visible;
      return ctx;
    }

    void dispatch(AppEvent ev) {
      WidgetSystemContext ctx = getContext();
      WidgetSystem[3] capture = [
        ui.findWidgetSystem!PopupMenuSystem(), ui.focusSys, textSys
      ];
      foreach (s; capture) {
        if (s.handleCaptureEvent(ev, ctx).consumed) {
          return;
        }
      }
      const bool inputBlocked = (ev.isKeyboardEvent() ||
        ev.isMouseEvent()) && ui.hasBlockingInputContext();
      if (!inputBlocked) {
        foreach_reverse (c; ui.stack.dup) {
          if (c.handleEvent(ev).consume) {
            return;
          }
        }
      }
      WidgetSystem[3] systems = [ui.focusSys, input, textSys];
      foreach (s; systems) {
        if (s.handleEvent(ev, ctx).consumed) {
          return;
        }
      }
    }

    void pump() {
      size_t guard = 0;
      while (ui.queue.length > 0) {
        assert(++guard < 10_000, "event storm");
        AppEvent ev = ui.queue[0];
        ui.queue = ui.queue[1 .. $];
        dispatch(ev);
      }
    }

    void frame() {
      const float w = root.rect.width;
      const float h = root.rect.height;
      WidgetSystemContext ctx = getContext();
      ctx.visibleWidgets = clipped.collectVisibleWithViewport(
        root, w, h, false
      ).dup;
      ui.focusSys.preLayout(ctx);
      dataSys.preLayout(ctx);
      textSys.preLayout(ctx);
      ctx.unclippedWidgets = unclipped.collectVisibleWithViewport(
        root, w, h, true
      );
      layoutSys.layout(ctx);
      menuSys.layout(ctx);
      visible = clipped.collectVisibleWithViewport(root, w, h, false).dup;
      ctx.visibleWidgets = visible;
      input.postLayout(ctx);
    }

    /// Delivers queued events, runs a frame, delivers what it produced.
    void step() {
      pump();
      frame();
      pump();
    }

    void send(AppEvent ev) {
      ui.queue ~= ev;
      step();
    }

    void motion(PointF p) {
      AppEvent.MouseData m;
      m.x = p.x;
      m.y = p.y;
      send(AppEvent.mouseEvent(AppEvent.Kind.mouseMotion, m));
    }

    void button(PointF p, ubyte btn, bool down) {
      AppEvent.MouseData m;
      m.x = p.x;
      m.y = p.y;
      m.button = btn;
      m.down = down;
      m.clicks = 1;
      send(AppEvent.mouseEvent(
        down ? AppEvent.Kind.mouseButtonDown : AppEvent.Kind.mouseButtonUp, m
      ));
    }

    /// Moves to `p`, then presses and releases `btn` there.
    void click(PointF p, ubyte btn) {
      motion(p);
      button(p, btn, true);
      button(p, btn, false);
    }

    void key(Keycode kc, Scancode sc) {
      send(AppEvent.keyEvent(
        AppEvent.Kind.keyDown, AppEvent.KeyData(1, kc, sc, 0, false)
      ));
      send(AppEvent.keyEvent(
        AppEvent.Kind.keyUp, AppEvent.KeyData(1, kc, sc, 0, false)
      ));
    }

    void text(string s) {
      send(AppEvent.textEvent(
        AppEvent.Kind.textInput, AppEvent.TextData(1, s)
      ));
    }

    /// Opens the menu at `p` and runs a frame (rows exist afterwards).
    void open(PointF p) {
      menu.open(p);
      step();
    }

    /// Window-space center of row `i`.
    PointF rowCenter(size_t i) {
      import yguilib.widgets.test_fixture : calcAbsRect;

      const RectF r = calcAbsRect(panel.getChildren()[i]);
      return PointF(r.x + r.width / 2, r.y + r.height / 2);
    }

    bool menuControllerOnStack() {
      foreach (c; ui.stack) {
        if (c is menu.menuController) {
          return true;
        }
      }
      return false;
    }

    /// Clears the recorded events of the controller below.
    void clearSeen() {
      below.seen = null;
    }
  }

  /// Highlighted index, or -1 when none.
  ptrdiff_t litIndex(PopupMenu menu) {
    const Nullable!size_t h = menu.getHighlighted();
    return h.isNull ? -1 : cast(ptrdiff_t) h.get;
  }
}

// Keyboard: Up/Down skip separators and disabled items and wrap,
// Home/End, Esc; keys never reach the controller below while open.
unittest {
  auto h = new MenuHarness();
  h.open(PointF(50, 60));
  assert(h.menuControllerOnStack());
  assert(h.ui.stack[$ - 1] is h.menu.menuController);
  h.clearSeen();

  assert(litIndex(h.menu) == -1);
  h.key(Keycode.down, Scancode.down);
  assert(litIndex(h.menu) == 0);
  h.key(Keycode.down, Scancode.down);
  assert(litIndex(h.menu) == 1);
  h.key(Keycode.down, Scancode.down);
  assert(litIndex(h.menu) == 3, "separator must be skipped");
  h.key(Keycode.down, Scancode.down);
  assert(litIndex(h.menu) == 0, "Down must wrap");
  h.key(Keycode.up, Scancode.up);
  assert(litIndex(h.menu) == 3, "Up must wrap");
  h.key(Keycode.home, Scancode.home);
  assert(litIndex(h.menu) == 0);
  h.key(Keycode.end, Scancode.end);
  assert(litIndex(h.menu) == 3);
  // Highlight paints the row on the next frame.
  assert(h.panel.getChildren()[3].components.background.color ==
    PopupMenuStyle.init.highlightBg);

  // Disabled items are skipped; disabling the highlighted one clears it.
  h.menu.setItemEnabled(1, false);
  h.key(Keycode.home, Scancode.home);
  h.key(Keycode.down, Scancode.down);
  assert(litIndex(h.menu) == 3);
  h.menu.setItemEnabled(3, false);
  assert(litIndex(h.menu) == -1);
  h.key(Keycode.up, Scancode.up);
  assert(litIndex(h.menu) == 0);

  // Text input is swallowed too; nothing reached the controller below.
  h.text("x");
  assert(h.below.countKind(AppEvent.Kind.keyDown) == 0);
  assert(h.below.countKind(AppEvent.Kind.keyUp) == 0);
  assert(h.below.countKind(AppEvent.Kind.textInput) == 0);
  assert(h.menu.isOpen());

  // Esc closes without an action; keys reach the controller below again.
  h.key(Keycode.escape, Scancode.escape);
  assert(!h.menu.isOpen() && !h.menuControllerOnStack());
  assert(h.below.getViewNames() == ["yguilib.popupmenu.closed"]);
  assert(h.below.countKind(AppEvent.Kind.keyDown) == 0);
  // The Esc release arrives after the close and passes through.
  assert(h.below.countKind(AppEvent.Kind.keyUp) == 1);
  h.key(Keycode.down, Scancode.down);
  assert(h.below.countKind(AppEvent.Kind.keyDown) == 1);
  assert(h.below.countKind(AppEvent.Kind.keyUp) == 2);
}

// All-disabled menu: no highlight, Enter does nothing, menu stays open.
unittest {
  auto h = new MenuHarness();
  PopupMenuItem off = PopupMenuItem.item("a", "Alpha", "");
  off.enabled = false;
  h.menu.items([off, PopupMenuItem.separator(), off]);
  h.open(PointF(50, 60));
  h.clearSeen();
  h.key(Keycode.down, Scancode.down);
  h.key(Keycode.up, Scancode.up);
  h.key(Keycode.home, Scancode.home);
  h.key(Keycode.end, Scancode.end);
  assert(litIndex(h.menu) == -1);
  h.key(Keycode.return_, Scancode.return_);
  assert(h.menu.isOpen());
  assert(h.below.getViewNames().length == 0);
  h.menu.close();
  h.step();
  assert(h.below.getViewNames() == ["yguilib.popupmenu.closed"]);
}

// Enter activates the highlighted item: close, then action, then closed.
unittest {
  auto h = new MenuHarness();
  h.open(PointF(50, 60));
  h.clearSeen();
  // Enter without a highlight does nothing.
  h.key(Keycode.return_, Scancode.return_);
  assert(h.menu.isOpen());
  h.key(Keycode.down, Scancode.down);
  h.key(Keycode.down, Scancode.down);
  h.key(Keycode.kpEnter, Scancode.kpEnter);
  assert(!h.menu.isOpen() && !h.menuControllerOnStack());
  assert(h.below.getViewNames() ==
    ["yguilib.popupmenu.action", "yguilib.popupmenu.closed"]);
  AppEvent act = h.below.viewEventsNamed("yguilib.popupmenu.action")[0];
  assert(act.getView().payload.get!MenuItem().index == 1);
  assert(act.getView().viewWidget is h.menu.getRootWidget());
  assert(h.menu.itemId(act.getView().payload.get!MenuItem().index) == "copy");
  assert(h.menu.getHighlighted().isNull);
}

// Hover highlights; left or right click activates the hovered item;
// moving away clears the highlight; no internal events leak after close.
unittest {
  auto h = new MenuHarness();
  h.open(PointF(50, 60));
  h.motion(h.rowCenter(3));
  assert(litIndex(h.menu) == 3);
  h.motion(h.rowCenter(0));
  assert(litIndex(h.menu) == 0);
  // Hovering the separator shows no highlight.
  h.motion(h.rowCenter(2));
  assert(litIndex(h.menu) == -1);
  // Leaving the panel clears the highlight.
  h.motion(h.rowCenter(3));
  h.motion(PointF(10, 10));
  assert(litIndex(h.menu) == -1);
  assert(h.menu.isOpen());

  h.clearSeen();
  h.click(h.rowCenter(3), leftMouseButton);
  assert(!h.menu.isOpen());
  assert(h.below.getViewNames() ==
    ["yguilib.popupmenu.action", "yguilib.popupmenu.closed"]);
  assert(h.below.viewEventsNamed("yguilib.popupmenu.action")[0]
    .getView().payload.get!MenuItem().index == 3);
  // The hover leave after hiding is suppressed at the source.
  h.motion(PointF(300, 280));
  foreach (name; h.below.getViewNames()) {
    assert(name == "yguilib.popupmenu.action" ||
      name == "yguilib.popupmenu.closed", name);
  }

  // Right button activates as well.
  h.open(PointF(50, 60));
  h.clearSeen();
  h.click(h.rowCenter(0), rightMouseButton);
  assert(h.below.getViewNames() ==
    ["yguilib.popupmenu.action", "yguilib.popupmenu.closed"]);
  assert(h.below.viewEventsNamed("yguilib.popupmenu.action")[0]
    .getView().payload.get!MenuItem().index == 0);

  // Press on one row, release over another: the hovered one activates.
  h.open(PointF(50, 60));
  h.clearSeen();
  h.motion(h.rowCenter(0));
  h.button(h.rowCenter(0), leftMouseButton, true);
  h.motion(h.rowCenter(1));
  h.button(h.rowCenter(1), leftMouseButton, false);
  assert(h.below.viewEventsNamed("yguilib.popupmenu.action")[0]
    .getView().payload.get!MenuItem().index == 1);
}

// The release of the right click that opened the menu never activates,
// even over an item; the middle button never activates.
unittest {
  auto h = new MenuHarness();
  h.motion(PointF(60, 70));
  h.button(PointF(60, 70), rightMouseButton, true);
  assert(h.menu.isOpen(), "target press must open the menu");
  // Still holding: drag onto an item and release there.
  h.motion(h.rowCenter(0));
  assert(litIndex(h.menu) == 0);
  h.button(h.rowCenter(0), rightMouseButton, false);
  assert(h.menu.isOpen());
  assert(h.below.viewEventsNamed("yguilib.popupmenu.action").length == 0);
  assert(h.below.viewEventsNamed("targetUp").length == 1);

  h.click(h.rowCenter(0), 2);
  assert(h.menu.isOpen());
  assert(h.below.viewEventsNamed("yguilib.popupmenu.action").length == 0);

  // Press on an item, menu closed and reopened in the same frame while
  // the button is held: that release belongs to the old menu session.
  h.motion(h.rowCenter(0));
  h.button(h.rowCenter(0), leftMouseButton, true);
  h.ui.queue ~= AppEvent.keyEvent(AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, 0, false));
  h.pump();
  assert(!h.menu.isOpen());
  h.menu.open(PointF(60, 70));
  h.step();
  h.motion(h.rowCenter(1));
  assert(litIndex(h.menu) == 1);
  h.button(h.rowCenter(1), leftMouseButton, false);
  assert(h.menu.isOpen());
  assert(h.below.viewEventsNamed("yguilib.popupmenu.action").length == 0);
}

// A press outside the panel closes without activation and is swallowed;
// a press on the panel padding does nothing; disabled items ignore clicks.
unittest {
  auto h = new MenuHarness();
  h.open(PointF(50, 60));
  h.menu.setItemEnabled(1, false);
  h.step();
  h.clearSeen();

  // Disabled item: no highlight, click ignored, menu stays open.
  h.motion(h.rowCenter(1));
  assert(litIndex(h.menu) == -1);
  h.click(h.rowCenter(1), leftMouseButton);
  // Separator: same.
  h.click(h.rowCenter(2), leftMouseButton);
  // Panel padding (top edge): swallowed, menu stays open.
  import yguilib.widgets.test_fixture : calcAbsRect;

  const RectF pr = calcAbsRect(h.panel);
  h.click(PointF(pr.x + pr.width / 2, pr.y + 1), leftMouseButton);
  assert(h.menu.isOpen());
  assert(h.below.getViewNames().length == 0);

  // Outside: closes, no action, the target under it gets nothing.
  h.click(PointF(300, 200), leftMouseButton);
  assert(!h.menu.isOpen() && !h.menuControllerOnStack());
  assert(h.below.getViewNames() == ["yguilib.popupmenu.closed"]);
  // Raw mouse events still reached the controller below.
  assert(h.below.countKind(AppEvent.Kind.mouseButtonDown) > 0);

  // Closed: the same press reaches the target.
  h.click(PointF(300, 200), leftMouseButton);
  assert(h.below.viewEventsNamed("targetDown").length == 1);
}

// Opening an open menu only moves it; window resize keeps it clamped;
// releasing the layer pops the controller.
unittest {
  auto h = new MenuHarness();
  h.open(PointF(50, 60));
  h.clearSeen();
  h.open(PointF(200, 100));
  assert(h.menu.isOpen());
  assert(h.ui.stack.length == 2 && h.menuControllerOnStack());
  assert(h.below.getViewNames().length == 0);
  assert(h.panel.rect.x == 201.0f && h.panel.rect.y == 101.0f);

  h.open(PointF(395, 295));
  // Shrink the window: the layer follows and the panel stays inside.
  h.root.rect.width = 260.0f;
  h.root.rect.height = 180.0f;
  h.root.update(WidgetUpdateScope.layout);
  h.step();
  const PopupMenuStyle st;
  Widget layer = h.layer;
  assert(layer.rect.width == 260.0f && layer.rect.height == 180.0f);
  assert(h.panel.rect.x >= st.edgeMargin && h.panel.rect.y >= st.edgeMargin);
  assert(h.panel.rect.x + h.panel.rect.width <= 260.0f - st.edgeMargin);
  assert(h.panel.rect.y + h.panel.rect.height <= 180.0f - st.edgeMargin);

  // Releasing the shared layer releases the panel and pops the controller.
  h.ui.releaseWidget(layer);
  assert(h.panel.getReleased());
  assert(!h.menuControllerOnStack());
  assert(h.ui.stack.length == 1);
  assert(!h.menu.isOpen());
  h.menu.close();
  assert(h.ui.queue.length == 0, "a released menu sends no events");
}

// Releasing only the open menu's panel pops its controller and frees the
// shared layer for another menu.
unittest {
  auto h = new MenuHarness();
  h.open(PointF(50, 60));
  auto comp = h.layer.components.popupMenuLayer;
  assert(comp.activeOwner is h.menu);
  h.ui.releaseWidget(h.panel);
  assert(!h.menuControllerOnStack() && h.ui.stack.length == 1);
  assert(h.layer.components.switcher.activeChild(h.layer) is null &&
    comp.activeOwner is null);
  assert(!h.layer.getReleased() && !h.layer.visible);
  assert(h.ui.queue.length == 0, "a released menu sends no events");
}

// The menu never takes focus: a focused text edit keeps focus and its
// draft while the menu is opened, used by keys and mouse, and closed.
unittest {
  auto h = new MenuHarness();
  h.ui.focusWidget(h.edit);
  h.step();
  assert(h.editComp.isEditing());
  h.text("X");
  assert(h.editComp.getDisplayText() == "helloX");

  h.motion(PointF(60, 70));
  h.button(PointF(60, 70), rightMouseButton, true);
  h.button(PointF(60, 70), rightMouseButton, false);
  assert(h.menu.isOpen());
  assert(h.ui.getFocusedWidget() is h.edit && h.editComp.isEditing());

  // Keys and text go to the menu, not the edit (Esc would cancel it).
  h.text("Z");
  h.key(Keycode.backspace, Scancode.backspace);
  h.key(Keycode.down, Scancode.down);
  assert(h.editComp.getDisplayText() == "helloX");
  // A press on the panel padding and hovering keep the focus.
  import yguilib.widgets.test_fixture : calcAbsRect;

  const RectF pr = calcAbsRect(h.panel);
  h.click(PointF(pr.x + pr.width / 2, pr.y + 1), leftMouseButton);
  h.motion(h.rowCenter(1));
  assert(h.ui.getFocusedWidget() is h.edit && h.editComp.isEditing());
  // Activate by mouse.
  h.click(h.rowCenter(1), leftMouseButton);
  assert(!h.menu.isOpen());
  assert(h.ui.getFocusedWidget() is h.edit && h.editComp.isEditing());
  assert(h.editComp.getDisplayText() == "helloX");

  // Outside close (over the text edit itself) keeps the session too.
  h.open(PointF(60, 70));
  h.click(PointF(30, 260), leftMouseButton);
  assert(!h.menu.isOpen());
  assert(h.ui.getFocusedWidget() is h.edit && h.editComp.isEditing());
  assert(h.editComp.getDisplayText() == "helloX");

  // Esc closes the menu only; typing continues the same draft.
  h.open(PointF(60, 70));
  h.key(Keycode.escape, Scancode.escape);
  assert(!h.menu.isOpen() && h.editComp.isEditing());
  h.text("Y");
  assert(h.editComp.getDisplayText() == "helloXY");
}

// One open menu per layer: opening menu B closes menu A first (A's closed
// event, A's controller popped), keys go to B, and an outside press on the
// shared layer closes B and hides the layer.
unittest {
  auto h = new MenuHarness();
  PopupMenuBuilder b;
  PopupMenu other = b.name("other")
    .item("one", "One", "")
    .item("two", "Two", "")
    .actionEvent(h.ui.getEvents().register("otherAction"))
    .closedEvent(h.ui.getEvents().register("otherClosed"))
    .build(h.ui);
  Widget otherPanel = other.getRootWidget();
  assert(otherPanel.getParent() is h.layer && !otherPanel.visible);
  auto comp = h.layer.components.popupMenuLayer;

  h.open(PointF(50, 60));
  h.clearSeen();
  other.open(PointF(200, 100));
  h.step();
  assert(!h.menu.isOpen() && !h.panel.visible);
  assert(other.isOpen() && otherPanel.visible && h.layer.visible);
  assert(h.layer.components.switcher.activeChild(h.layer) is otherPanel &&
    comp.activeOwner is other);
  assert(!h.menuControllerOnStack());
  assert(h.ui.stack.length == 2 && h.ui.stack[$ - 1] is other.menuController);
  assert(h.below.getViewNames() == ["yguilib.popupmenu.closed"]);
  assert(h.below.viewEventsNamed("yguilib.popupmenu.closed")[0]
    .getView().viewWidget is h.panel);
  // PopupMenuSystem places the open panel only.
  assert(otherPanel.rect.x == 201.0f && otherPanel.rect.y == 101.0f);

  // Keys go to B.
  h.key(Keycode.down, Scancode.down);
  assert(litIndex(other) == 0 && litIndex(h.menu) == -1);

  // Outside press: B closes, the layer hides, the target gets nothing.
  h.clearSeen();
  h.click(PointF(300, 200), leftMouseButton);
  assert(!other.isOpen() && !h.layer.visible);
  assert(h.layer.components.switcher.activeChild(h.layer) is null &&
    comp.activeOwner is null);
  assert(h.ui.stack.length == 1);
  assert(h.below.getViewNames() == ["otherClosed"]);
  assert(h.below.viewEventsNamed("otherClosed")[0].getView().viewWidget is
    otherPanel);

  // Reopening A (via the target) after B works as before.
  h.motion(PointF(60, 70));
  h.button(PointF(60, 70), rightMouseButton, true);
  h.button(PointF(60, 70), rightMouseButton, false);
  assert(h.menu.isOpen() && !other.isOpen());
  assert(comp.activeOwner is h.menu);
}

// The outside press is the layer's backdrop mouse-down event: a custom
// event name closes the open menu, other layer events do not, and a layer
// without a backdrop event swallows presses without closing.
unittest {
  import yguilib.controls.ui_layers : PopupMenuLayerBuilder;
  import yguilib.events.app_event : ViewAppEventBuilder;

  auto ui = new HarnessUi();
  AppEvent layerEvent(Widget layer, string name) {
    if (name.length == 0) {
      return ViewAppEventBuilder().widget(layer).build();
    }
    return ViewAppEventBuilder(ui.getEvents().register(name))
      .widget(layer).build();
  }

  auto root = makeTestRoot(ui);
  PopupMenuLayerBuilder lb;
  Widget layer = lb.backdropMouseDownEvent(
    ui.getEvents().register("menuBackdrop")
  ).build(ui, root);
  auto menu = makeTestMenu(ui, root);
  assert(ui.getPopupMenuLayer() is layer);

  menu.open(PointF(20, 20));
  auto ctrl = menu.menuController;
  assert(!ctrl.handleEvent(layerEvent(layer, "somethingElse")).consume);
  assert(!ctrl.handleEvent(layerEvent(menu.getRootWidget(), "menuBackdrop"))
    .consume);
  assert(menu.isOpen());
  assert(ctrl.handleEvent(layerEvent(layer, "menuBackdrop")).consume);
  assert(!menu.isOpen() && !layer.visible);
  assert(ui.queue.length == 1 &&
    ui.queue[0].getView().id == ui.getEvents().set!PopupMenuEvents().closed.id);

  // No backdrop event: the layer emits nothing, the menu stays open.
  ui.releaseWidget(layer);
  PopupMenuLayerBuilder silent;
  Widget quiet = silent.backdropMouseDownEvent(nullEventId).build(ui, root);
  auto menu2 = makeTestMenu(ui, root);
  assert(menu2.getRootWidget().getParent() is quiet);
  menu2.open(PointF(20, 20));
  assert(quiet.components.mouseEvent is null);
  assert(!menu2.menuController.handleEvent(layerEvent(quiet, "")).consume);
  assert(menu2.isOpen());
  menu2.close();
}

// Modal safety: showDialog closes any open PopupMenu so it cannot swallow
// input behind the dialog; a PopupMenu opened inside an active modal dialog
// still works via capture + view events.
unittest {
  import yguilib.controls.dialog : DialogCardBuilder, closeDialog, showDialog;
  import yguilib.controls.ui_layers : createDialogLayer;

  auto h = new MenuHarness();
  auto dialogLayer = createDialogLayer(h.ui, h.root);
  // Keep popupMenuLayer above dialogLayer, matching createDefaultLayers.
  h.root.removeChild(h.layer);
  h.root.addChild(h.layer);
  DialogCardBuilder cb;
  auto card = cb.name("modalCard")
    .size(240.0f, 160.0f)
    .build(h.ui, dialogLayer);
  h.step();

  // 1. Open menu, then show a modal dialog: menu closes and stops capturing.
  h.open(PointF(20, 20));
  assert(h.menu.isOpen());
  assert(h.ui.findWidgetSystem!PopupMenuSystem().getOpenMenu() is h.menu);

  showDialog(h.ui, card);
  h.step();
  assert(h.ui.hasBlockingInputContext());
  assert(!h.menu.isOpen());
  assert(!h.menuControllerOnStack());
  assert(h.ui.findWidgetSystem!PopupMenuSystem().getOpenMenu() is null);
  assert(h.below.viewEventsNamed("yguilib.popupmenu.closed").length == 1);

  h.clearSeen();
  h.send(AppEvent(AppEvent.Kind.mouseWheel));
  assert(h.below.viewEventsNamed("yguilib.popupmenu.action").length == 0);

  // 2. Open menu from inside the active modal dialog: keys and clicks work.
  h.open(PointF(40, 40));
  assert(h.menu.isOpen());
  assert(h.menuControllerOnStack());
  h.key(Keycode.down, Scancode.down);
  h.key(Keycode.return_, Scancode.return_);
  assert(!h.menu.isOpen());
  auto actions = h.below.viewEventsNamed("yguilib.popupmenu.action");
  assert(actions.length == 1);
  assert(actions[0].getView().payload.get!MenuItem().index == 0);
  assert(h.below.viewEventsNamed("yguilib.popupmenu.closed").length == 1);

  h.clearSeen();
  h.open(PointF(40, 40));
  h.click(h.rowCenter(3), 1);
  assert(!h.menu.isOpen());
  actions = h.below.viewEventsNamed("yguilib.popupmenu.action");
  assert(actions.length == 1);
  assert(actions[0].getView().payload.get!MenuItem().index == 3);
  assert(h.below.viewEventsNamed("yguilib.popupmenu.closed").length == 1);

  closeDialog(h.ui, card);
  assert(!h.ui.hasBlockingInputContext());
}

// Checkable and command-bound popup menu items: state sync, checkmark column,
// and CommandSource.menu activation.
unittest {
  import yguilib.commands.registry : CommandInfo, KeyBinding;
  import yguilib.events.keyboard : KeyChord;

  struct MenuCmds {
    CommandDef loop;
    CommandDef reset;
  }

  auto h = new MenuHarness();
  auto reg = h.ui.getCommands();
  const cmds = reg.registerSet!MenuCmds("test.mcmd", [
    CommandInfo("loop", "Loop playback", true),
    CommandInfo("reset", "Reset view"),
  ]);
  KeyBinding kb;
  kb.chord = KeyChord(Keycode.l, Scancode.l, 0);
  kb.command = cmds.loop.id;
  reg.bindKey(kb);
  auto state = reg.getStateModel();
  state.setChecked(cmds.loop.id, true);

  PopupMenuBuilder mb;
  h.menu = mb.name("cmdMenu")
    .command(cmds.loop)
    .command(cmds.reset)
    .checkItem("local", "Local flag", "", false)
    .build(h.ui);
  h.panel = h.menu.getRootWidget();

  assert(h.menu.getItemChecked(0));
  assert(!h.menu.getItemChecked(1));
  assert(!h.menu.getItemChecked(2));

  // Open syncs rows and reserves the checkmark column for all rows.
  h.open(PointF(20, 20));
  assert(h.panel.getChildren().length == 3);
  auto lbl0 = h.panel.getChildren()[0].getChildren()[0];
  auto sh0 = h.panel.getChildren()[0].getChildren()[1];
  auto lbl1 = h.panel.getChildren()[1].getChildren()[0];
  assert(lbl0.components.textLabel.caption == "Loop playback");
  assert(sh0.components.textLabel.caption == "L");
  auto check0 = lbl0.getChildren()[0];
  auto check1 = lbl1.getChildren()[0];
  const PopupMenuStyle st;
  assert(check0.visible && check1.visible);
  assert(check0.components.icon.getStrokePath() !is null);
  assert(check1.components.icon.getStrokePath() is null);
  assert(check0.components.textLabel.color == st.text);
  // Without a renderer the text is empty: only the column is measured.
  assert(lbl1.rect.width == st.checkColumnWidth + st.checkGap);
  assert(lbl1.rect.height == st.checkColumnWidth);
  assert(check0.rect == RectF(0, 0, st.checkColumnWidth, lbl0.rect.height));
  h.motion(h.rowCenter(0));
  assert(check0.components.textLabel.color == st.highlightText);

  // Activating a command item fires the command with CommandSource.menu.
  h.clearSeen();
  h.click(h.rowCenter(0), 1);
  assert(!h.menu.isOpen());
  auto fired = h.below.viewEventsNamed("test.mcmd.loop");
  assert(fired.length == 1);
  const payload = cmds.loop.payload(fired[0]);
  assert(payload.source == CommandSource.menu);
  assert(payload.phase == CommandPhase.press);
  assert(h.below.viewEventsNamed("yguilib.popupmenu.action").length == 0);
  assert(h.below.viewEventsNamed("yguilib.popupmenu.closed").length == 1);

  // Changing CommandStateModel updates the menu on next open.
  state.setChecked(cmds.loop.id, false);
  state.setEnabled(cmds.reset.id, false);
  h.open(PointF(20, 20));
  assert(!h.menu.getItemChecked(0));
  assert(!h.menu.getItemEnabled(1));
  assert(check0.components.icon.getStrokePath() is null);

  // Standalone setItemChecked updates checkable non-command item.
  h.menu.setItemChecked(2, true);
  assert(h.menu.getItemChecked(2));
  h.step();
  auto check2 = h.panel.getChildren()[2].getChildren()[0].getChildren()[0];
  assert(check2.components.icon.getStrokePath() !is null);

  // A row reused for another item drops the mark, and the column goes with
  // the last checkable item.
  h.menu.items([
    PopupMenuItem.checkItem("a", "Alpha", "", false),
    PopupMenuItem.item("b", "Bravo", ""),
    PopupMenuItem.item("c", "Charlie", ""),
  ]);
  h.step();
  assert(check2.visible && check2.components.icon.getStrokePath() is null);
  h.menu.items([PopupMenuItem.item("a", "Alpha", "")]);
  h.step();
  assert(!check0.visible && lbl0.rect.width == 0.0f);
  h.menu.close();
}

// With text measured, the column widens the label by its width and gap, and
// the mark is painted in it in the colour of the label.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, readAt;
  import yguilib.widgets.internal.widget_painter : WidgetPainterSystem;
  import yguilib.widgets.test_fixture : calcAbsRect;

  auto gw = GlTestWindow("test_popup_menu_check");
  scope(exit) gw.destroy();
  scope(exit) gw.endTargets();
  auto r = gw.getRenderer();

  auto h = new MenuHarness();
  h.open(PointF(20, 20));
  auto label = h.panel.getChildren()[0].getChildren()[0];
  auto check = label.getChildren()[0];

  void layoutWithText() {
    h.layoutSys.layoutTree(
      h.root, r,
      h.unclipped.collectVisibleWithViewport(h.root, 400, 300, true)
    );
  }

  layoutWithText();
  const float textWidth = label.rect.width;
  assert(textWidth > 0.0f);

  h.menu.items([PopupMenuItem.checkItem("cut", "Cut", "", true)]);
  h.step();
  layoutWithText();
  const PopupMenuStyle st;
  assert(label.rect.width == textWidth + st.checkColumnWidth + st.checkGap);

  r.clearFrame(ColorF(0, 0, 0, 1));
  auto painter = new WidgetPainterSystem();
  painter.drawTree(
    h.unclipped.collectVisibleWithViewport(check, 320, 240, false), r
  );
  r.flush();
  // `check` is painted at its own rect; the corner of the mark is in it.
  enum corner = CheckmarkStyle.init.corner;
  const int x = cast(int)(check.rect.x + corner.x * check.rect.width);
  const int y = cast(int)(
    check.rect.y + (check.rect.height - st.checkColumnWidth) * 0.5f +
    corner.y * st.checkColumnWidth
  );
  assert(readAt(x, y)[0] > 128);
}
