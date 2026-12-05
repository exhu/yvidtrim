/**
 * popup_menu.d - Reusable popup (context) menu: item types, fluent builder,
 * full-window overlay layer with a row panel synchronized by `DataSystem`,
 * the `PopupMenu` handle, its interaction controller, and the
 * `PopupMenuSystem` placement system.
 *
 * Interaction (while open the menu's controller is on top of the stack):
 * - Keys: Up/Down move the highlight over enabled items (wrapping),
 *   Home/End jump to the first/last one, Enter activates the highlighted
 *   item, Esc closes. Every key, text and wheel event is consumed.
 * - Pointer: hovering an enabled item highlights it; releasing the left or
 *   right button over it activates it when the press started inside the
 *   open menu. A press outside the panel closes the menu and is swallowed.
 * - Activation closes the menu, then sends `actionEvent` (`value[0]` = item
 *   index, `viewWidget` = layer), then `closedEvent`.
 * - The menu never takes keyboard focus: a focused text edit keeps its
 *   session while the menu is used.
 */
module yguilib.controls.popup_menu;

import std.typecons : Nullable;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.controls.common : emitViewValueEvent, orDefault;
import yguilib.events : AppEvent;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.component : WidgetComponent;
import yguilib.widget.data_components : WidgetArrayComponent,
  WidgetArrayProvider;
import yguilib.widget.drawing_components : Border, TextLabel;
import yguilib.widget.input_components : MouseEvent;
import yguilib.widget.layout_components : AlignItems, Dimension, Insets,
  JustifyContent, SizingMode;
import yguilib.widget.system : SystemPhase, WidgetSystem, WidgetSystemContext;

/// Default view event emitted when an enabled item is activated.
enum defaultPopupMenuActionEvent = "popupMenuAction";

/// Default view event emitted after the menu closes.
enum defaultPopupMenuClosedEvent = "popupMenuClosed";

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

  /// Returns an enabled item. `shortcut` is allowed to be empty.
  static PopupMenuItem item(string id, string label, string shortcut) {
    PopupMenuItem it;
    it.id = id;
    it.label = label;
    it.shortcut = shortcut;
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

/// Visual styling and placement options of a popup menu.
struct PopupMenuStyle {
  ColorF bg = ColorF(0.12f, 0.14f, 0.18f, 0.98f);
  ColorF border = ColorF(0.32f, 0.37f, 0.47f, 1.0f);
  ColorF text = ColorF(0.92f, 0.94f, 0.98f, 1.0f);
  ColorF disabledText = ColorF(0.45f, 0.48f, 0.55f, 1.0f);
  ColorF shortcutText = ColorF(0.62f, 0.67f, 0.76f, 1.0f);
  ColorF highlightBg = ColorF(0.20f, 0.45f, 0.85f, 1.0f);
  ColorF highlightText = ColorF(1.0f, 1.0f, 1.0f, 1.0f);
  ColorF separator = ColorF(0.28f, 0.32f, 0.40f, 1.0f);
  float fontSize = 13.0f;
  float rowHeight = 26.0f;
  Insets panelPadding = Insets.vh(4.0f, 4.0f);
  Insets rowPadding = Insets.vh(0.0f, 10.0f);
  /// Minimum gap between the label and the shortcut columns.
  float shortcutGap = 24.0f;
  float separatorHeight = 9.0f;
  float separatorThickness = 1.0f;
  float minWidth = 160.0f;
  float cornerRadius = 6.0f;
  float highlightRadius = 4.0f;
  float borderWidth = 1.0f;
  /// Minimum distance between the panel and the layer edges.
  float edgeMargin = 4.0f;
  /// Offset of the panel's top-left corner from the open point.
  PointF cursorOffset = PointF(1.0f, 1.0f);
}

/// Marker component on the full-window menu layer widget.
final class PopupMenuLayerComponent : WidgetComponent {
  /// The row panel child of the layer.
  Widget panel;
  /// Style used for placement.
  PopupMenuStyle style;
  /// Window position passed to the last `PopupMenu.open`.
  PointF openPos;

  @disable this();

  /// Constructs the marker bound to `panel`.
  this(Widget panel) {
    assert(panel !is null, "panel must not be null");
    this.panel = panel;
  }

  invariant {
    assert(panel !is null);
  }
}

/// Fluent builder creating a popup menu layer and its `PopupMenu` handle.
struct PopupMenuBuilder {
  /// Sets the layer name; children derive names from it.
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

  /// Sets the activation event name.
  ref PopupMenuBuilder actionEvent(string eventName) return {
    actionEventName = eventName;
    return this;
  }

  /// Sets the closed event name.
  ref PopupMenuBuilder closedEvent(string eventName) return {
    closedEventName = eventName;
    return this;
  }

  /// Builds the hidden menu layer under `parent` (a full-window widget,
  /// allowed to be null in headless tests). Build it as the last child so
  /// it draws and hit-tests on top.
  PopupMenu build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    const string rootName = orDefault(widgetName, "popupMenu");
    auto state = new MenuState();
    state.items = menuItems.dup;

    auto layer = WidgetBuilder.make(ui)
      .parent(parent)
      .name(rootName)
      .rect(RectF(0, 0, 0, 0))
      .visible(false)
      .autoSize()
      .anchorLeft(0.0f)
      .anchorTop(0.0f)
      .anchorRight(0.0f)
      .anchorBottom(0.0f)
      .onMouseDown(popupMenuOutsideEvent)
      .viewEvents(suppressedEventMap())
      .build();

    auto provider = new PopupMenuRowsProvider(ui, state, rootName, config);
    auto panel = buildPanel(ui, layer, rootName ~ "Panel", provider);
    panel.components.widgetArray.itemsCount = state.items.length;

    auto layerComp = new PopupMenuLayerComponent(panel);
    layerComp.style = config;
    layer.components.set(layerComp);

    auto menu = new PopupMenu(ui, state, layer);
    menu.actionEventName = actionEventName;
    menu.closedEventName = closedEventName;
    return menu;
  }

private:
  PopupMenuStyle config;
  string widgetName = null;
  PopupMenuItem[] menuItems;
  string actionEventName = defaultPopupMenuActionEvent;
  string closedEventName = defaultPopupMenuClosedEvent;

  Widget buildPanel(
    UiSystem ui,
    Widget layer,
    string panelName,
    PopupMenuRowsProvider provider
  ) {
    auto b = WidgetBuilder.make(ui)
      .parent(layer)
      .name(panelName)
      .rect(RectF(0, 0, config.minWidth, config.rowHeight))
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
      .widgetArray(provider);

    if (config.cornerRadius > 0.0f) {
      b.roundBg(config.bg).bgRadius(config.cornerRadius);
    } else {
      b.bg(config.bg);
    }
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
final class PopupMenu {
  /// Shows the menu at window position `windowPos` with no highlight and
  /// pushes its controller. Opening an open menu only moves it (no second
  /// push, no closed event).
  void open(PointF windowPos) {
    import std.algorithm.comparison : max;

    auto comp = layerComponent();
    comp.openPos = windowPos;
    ensureLayerSize();
    // First guess of the panel position; PopupMenuSystem flips and clamps
    // it after LayoutSystem has measured the panel.
    const PointF origin = absOriginOf(layer);
    const float x = max(
      0.0f, windowPos.x - origin.x + comp.style.cursorOffset.x
    );
    const float y = max(
      0.0f, windowPos.y - origin.y + comp.style.cursorOffset.y
    );
    Widget panel = comp.panel;
    panel.components.anchor.left = x;
    panel.components.anchor.top = y;
    panel.rect.x = x;
    panel.rect.y = y;
    state.highlighted.nullify();
    markRowsChanged();
    if (!layer.visible) {
      layer.visible = true;
    }
    layer.update(WidgetUpdateScope.layout);
    panel.update(WidgetUpdateScope.layout);
    layer.components.view.renameEvents = openEventMap;
    menuController.forgetPress();
    if (!controllerPushed) {
      // Safe during dispatch: the dispatcher iterates a snapshot of the
      // stack, so the menu sees events from the next one on.
      ui.pushController(menuController);
      controllerPushed = true;
    }
  }

  /// Hides the menu, pops its controller (which must be on top of the
  /// controller stack) and sends the closed event. No-op when it is
  /// already closed.
  void close() {
    closeWithAction(Nullable!size_t.init);
  }

  /// True while the menu layer is visible.
  bool isOpen() const {
    return layer.visible;
  }

  /// Replaces the items with a copy of `newItems` (allowed to be empty).
  /// Existing rows are reused and surplus rows hidden on the next frame.
  void items(const(PopupMenuItem)[] newItems) {
    state.items = newItems.dup;
    state.highlighted.nullify();
    menuController.forgetPress();
    markRowsChanged();
    layerComponent().panel.update(WidgetUpdateScope.layout);
  }

  /// Returns whether item `index` is enabled (separators are disabled).
  bool itemEnabled(size_t index) const {
    assert(index < state.items.length, "item index out of bounds");
    return state.items[index].enabled;
  }

  /// Enables or disables item `index`; disabling the highlighted item
  /// clears the highlight.
  void itemEnabled(size_t index, bool newValue) {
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

  /// Returns the client identifier of item `index`.
  string itemId(size_t index) const {
    assert(index < state.items.length, "item index out of bounds");
    return state.items[index].id;
  }

  /// Number of entries, separators included.
  size_t itemCount() const {
    return state.items.length;
  }

  /// Highlighted item index, or null when none.
  Nullable!size_t highlighted() const {
    return state.highlighted;
  }

  /// The layer widget (root of the menu tree).
  Widget rootWidget() {
    return layer;
  }

private:
  @disable this();

  this(UiSystem ui, MenuState state, Widget layer) {
    assert(ui !is null, "ui must not be null");
    assert(state !is null, "state must not be null");
    assert(layer !is null, "layer must not be null");
    this.ui = ui;
    this.state = state;
    this.layer = layer;
    openEventMap = internalEventMap();
    closedEventMap = suppressedEventMap();
    menuController = new PopupMenuController(ui, this);
  }

  invariant {
    assert(ui !is null);
    assert(state !is null);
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
    foreach (i, child; layerComponent().panel.children) {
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
    if (!layer.visible && !controllerPushed) {
      return;
    }
    layer.visible = false;
    layer.update(WidgetUpdateScope.layout);
    // Hover leave events of the hidden rows arrive after the controller is
    // gone; suppress the internal events at the source while closed.
    layer.components.view.renameEvents = closedEventMap;
    if (!state.highlighted.isNull) {
      state.highlighted.nullify();
      markRowsChanged();
    }
    menuController.resetPointer();
    popMenuController();
    if (!action.isNull) {
      emitViewValueEvent(ui, actionEventName, layer, action.get);
    }
    emitViewValueEvent(ui, closedEventName, layer, 0);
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
    ui.popController();
  }

  /// True when the menu controller is the top controller (always true when
  /// `ui` cannot report its top controller).
  bool isMenuControllerOnTop() {
    import yguilib.internal.uisystem_impl : UiSystemImpl;

    auto impl = cast(UiSystemImpl) ui;
    return impl is null || impl.activeControllerOrNull() is menuController;
  }

  /// Called when the layer widget is released: pops the controller without
  /// touching widgets or sending events.
  void onLayerReleased() {
    popMenuController();
  }

  /// Highlights item `index`, or clears the highlight when null.
  void highlightIndex(Nullable!size_t index) {
    if (index == state.highlighted) {
      return;
    }
    state.highlighted = index;
    markRowsChanged();
  }

  PopupMenuLayerComponent layerComponent() {
    auto comp = layer.components.get!PopupMenuLayerComponent();
    assert(comp !is null, "layer lacks PopupMenuLayerComponent");
    return comp;
  }

  void ensureLayerSize() {
    if (layer.parent is null ||
        (layer.rect.width > 0.0f && layer.rect.height > 0.0f)) {
      return;
    }
    // A zero-size layer would be culled before LayoutSystem stretches it,
    // delaying row creation by one frame.
    layer.rect.width = layer.parent.rect.width;
    layer.rect.height = layer.parent.rect.height;
  }

  void markRowsChanged() {
    Widget panel = layerComponent().panel;
    WidgetArrayComponent arr = panel.components.widgetArray;
    arr.itemsCount = state.items.length;
    arr.modelChanged = true;
    panel.update(WidgetUpdateScope.visuals);
  }

  UiSystem ui;
  MenuState state;
  Widget layer;
  PopupMenuController menuController;
  /// True while `menuController` is on the controller stack.
  bool controllerPushed;
  /// Layer rename maps: identity while open, suppressing while closed.
  string[string] openEventMap;
  string[string] closedEventMap;
  string actionEventName = defaultPopupMenuActionEvent;
  string closedEventName = defaultPopupMenuClosedEvent;
}

/**
 * Returns the panel's top-left in layer coordinates for open point `at`
 * (layer coordinates): offset by `style.cursorOffset`, flipped left/up of
 * `at` when it would overflow and the flipped side fits, then clamped into
 * `layer` by
 * `style.edgeMargin`. Sizes are passed as `PointF(width, height)`.
 */
PointF placePopup(
  PointF at,
  PointF panel,
  PointF layer,
  in PopupMenuStyle style
) nothrow @safe @nogc {
  return PointF(
    placeAxis(at.x, panel.x, layer.x, style.cursorOffset.x, style.edgeMargin),
    placeAxis(at.y, panel.y, layer.y, style.cursorOffset.y, style.edgeMargin)
  );
}

/// Layout-phase system placing every visible popup menu panel (flip and
/// clamp into its layer) after `LayoutSystem` has measured it.
final class PopupMenuSystem : WidgetSystem {
  /// Execution priority (after LayoutSystem=0 and ScrollSystem=10).
  enum int popupMenuSystemPriority = 20;

  this() nothrow @safe {
  }

  override @property int priority() const nothrow @safe {
    return popupMenuSystemPriority;
  }

  override @property SystemPhase phases() const nothrow @safe {
    return SystemPhase.layout;
  }

  override void layout(ref WidgetSystemContext ctx) {
    // Layers are looked up in the fresh unclipped list on every layout pass,
    // so no widget references are cached (nothing to drop on release).
    foreach (ref vw; ctx.unclippedWidgets) {
      Widget layer = vw.widget;
      if (layer is null || layer.released) {
        continue;
      }
      auto comp = layer.components.get!PopupMenuLayerComponent();
      if (comp is null || comp.panel.released || !comp.panel.visible) {
        continue;
      }
      placePanel(layer, comp);
    }
  }

private:
  static void placePanel(Widget layer, PopupMenuLayerComponent comp) {
    Widget panel = comp.panel;
    const PointF origin = absOriginOf(layer);
    const PointF pos = placePopup(
      PointF(comp.openPos.x - origin.x, comp.openPos.y - origin.y),
      PointF(panel.rect.width, panel.rect.height),
      PointF(layer.rect.width, layer.rect.height),
      comp.style
    );
    panel.rect.x = pos.x;
    panel.rect.y = pos.y;
  }
}

private:

/// Internal view events of menu widgets. While the menu is open the layer's
/// ViewComponent maps them to themselves (`event.view.viewWidget` is the
/// layer) and `PopupMenuController` consumes them; while it is closed they
/// are suppressed. The row index is the source row's position in the
/// panel's children.
enum popupMenuItemEnterEvent = "popupMenuItemEnter";
enum popupMenuItemLeaveEvent = "popupMenuItemLeave";
enum popupMenuItemDownEvent = "popupMenuItemDown";
enum popupMenuItemUpEvent = "popupMenuItemUp";
enum popupMenuOutsideEvent = "popupMenuOutside";

/// Mouse buttons that activate items: left (1) and right (3).
enum ubyte leftMouseButton = 1;
enum ubyte rightMouseButton = 3;

/// Layer rename map of an open menu: internal events pass, renamed to
/// themselves.
string[string] internalEventMap() {
  return [
    popupMenuItemEnterEvent: popupMenuItemEnterEvent,
    popupMenuItemLeaveEvent: popupMenuItemLeaveEvent,
    popupMenuItemDownEvent: popupMenuItemDownEvent,
    popupMenuItemUpEvent: popupMenuItemUpEvent,
    popupMenuOutsideEvent: popupMenuOutsideEvent,
  ];
}

/// Layer rename map of a closed menu: internal events are suppressed.
string[string] suppressedEventMap() {
  string[string] map;
  foreach (name; internalEventMap().byKey) {
    map[name] = "";
  }
  return map;
}

/**
 * Interaction controller of one `PopupMenu`. It is on the controller stack
 * only while the menu is open, so it sees every event before the other
 * controllers: it consumes keyboard, text and wheel events (modal) and the
 * menu's internal view events; raw mouse events pass on to `InputSystem`.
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
    switch (ev.kind) {
    case AppEvent.Kind.keyDown:
      handleKeyDown(ev.keyData);
      return consumedResult();
    case AppEvent.Kind.keyUp:
    case AppEvent.Kind.textInput:
    case AppEvent.Kind.textEditing:
    case AppEvent.Kind.mouseWheel:
      return consumedResult();
    case AppEvent.Kind.view:
      if (isOwnEvent(ev)) {
        handleOwnEvent(ev);
        return consumedResult();
      }
      break;
    default:
      break;
    }
    return super.handleEvent(ev);
  }

  override void onWidgetReleased(Widget w) {
    if (w is menu.layer) {
      menu.onLayerReleased();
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
    return HandleResult(HandleResult.Result.nothing, true);
  }

  bool isOwnEvent(in AppEvent ev) {
    if (ev.view.viewWidget !is menu.layer) {
      return false;
    }
    const string name = ev.view.eventName;
    return name == popupMenuItemEnterEvent ||
      name == popupMenuItemLeaveEvent || name == popupMenuItemDownEvent ||
      name == popupMenuItemUpEvent || name == popupMenuOutsideEvent;
  }

  void handleKeyDown(in AppEvent.KeyData k) {
    if (isKey(k, Keycode.down, Scancode.down)) {
      menu.highlightIndex(menu.stepActivatable(menu.highlighted(), true));
    } else if (isKey(k, Keycode.up, Scancode.up)) {
      menu.highlightIndex(menu.stepActivatable(menu.highlighted(), false));
    } else if (isKey(k, Keycode.home, Scancode.home)) {
      menu.highlightIndex(menu.stepActivatable(Nullable!size_t.init, true));
    } else if (isKey(k, Keycode.end, Scancode.end)) {
      menu.highlightIndex(menu.stepActivatable(Nullable!size_t.init, false));
    } else if (isKey(k, Keycode.return_, Scancode.return_) ||
        isKey(k, Keycode.kpEnter, Scancode.kpEnter)) {
      const Nullable!size_t h = menu.highlighted();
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
    const string name = ev.view.eventName;
    if (name == popupMenuOutsideEvent) {
      menu.close();
      return;
    }
    const Nullable!size_t row = menu.rowIndexOf(ev.view.widget);
    if (row.isNull) {
      return;
    }
    const auto val = MouseEvent.AppEventViewValue.fromRaw(ev.view.value);
    if (name == popupMenuItemEnterEvent) {
      hoveredRow = row;
      // Disabled items and separators show no highlight.
      menu.highlightIndex(menu.isActivatable(row.get)
        ? row : Nullable!size_t.init);
    } else if (name == popupMenuItemLeaveEvent) {
      if (hoveredRow == row) {
        hoveredRow.nullify();
      }
      if (menu.isHighlighted(row.get)) {
        menu.highlightIndex(Nullable!size_t.init);
      }
    } else if (name == popupMenuItemDownEvent) {
      if (isActivationButton(val.buttons)) {
        pressInside = true;
      }
    } else if (name == popupMenuItemUpEvent) {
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

/// Sums `rect.x/y` up the parent chain (the collector's absolute origin).
PointF absOriginOf(Widget w) nothrow @safe @nogc {
  float x = 0.0f;
  float y = 0.0f;
  for (Widget p = w; p !is null; p = p.parent) {
    x += p.rect.x;
    y += p.rect.y;
  }
  return PointF(x, y);
}

float placeAxis(
  float at,
  float extent,
  float layerExtent,
  float offset,
  float margin
) nothrow @safe @nogc {
  import std.algorithm.comparison : clamp, max;

  float pos = at + offset;
  const float flipped = at - offset - extent;
  // Flip only when the flipped side fits; otherwise shift (clamp) in place.
  if (pos + extent > layerExtent - margin && flipped >= margin) {
    pos = flipped;
  }
  const float maxPos = max(margin, layerExtent - margin - extent);
  return clamp(pos, margin, maxPos);
}

/// Names of one row and its children, cached per row index.
struct RowNames {
  string row;
  string label;
  string shortcut;
  string sep;
}

/// Creates generic rows (label | shortcut | separator line) and configures
/// them from the shared `MenuState`.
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
      .onMouseEnter(popupMenuItemEnterEvent)
      .onMouseLeave(popupMenuItemLeaveEvent)
      .onMouseDown(popupMenuItemDownEvent)
      .onMouseUp(popupMenuItemUpEvent)
      .build();
    buildRowText(row, rowName ~ "Label", style.text);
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
    assert(w.children.length == 3, "row must have 3 children");
    applyNames(w, index);
    const PopupMenuItem it = state.items[index];
    Widget label = w.children[0];
    Widget shortcut = w.children[1];
    Widget sep = w.children[2];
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
    applyText(shortcut, it.shortcut, shortcutColor);
  }

private:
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
      names ~= RowNames(base, base ~ "Label", base ~ "Shortcut", base ~ "Sep");
    }
    const RowNames n = names[index];
    if (row.name == n.row) {
      return;
    }
    row.name = n.row;
    row.children[0].name = n.label;
    row.children[1].name = n.shortcut;
    row.children[2].name = n.sep;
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
  PopupMenuStyle style;
  RowNames[] names;
}

version (unittest) {
  import yguilib.widget.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widget.internal.data_system : DataSystem;
  import yguilib.widget.internal.layout_system : LayoutSystem;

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

  PopupMenu makeTestMenu(UiSystem ui, Widget root) {
    PopupMenuBuilder b;
    return b.name("menu")
      .item("cut", "Cut", "Ctrl+X")
      .item("copy", "Copy", "Ctrl+C")
      .separator()
      .item("paste", "Paste", "")
      .build(ui, root);
  }
}

// Tree shape, names and row creation on the first frame after open.
unittest {
  import yguilib.controls.testing : verifyAllNamed;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  auto menu = makeTestMenu(ui, root);
  Widget layer = menu.rootWidget();
  assert(layer.parent is root);
  assert(layer.name == "menu");
  assert(!layer.visible && !menu.isOpen());
  assert(layer.handleInput);
  assert(layer.components.view !is null);
  // Internal events are suppressed while closed.
  assert(layer.components.view.renameEvents[popupMenuOutsideEvent] == "");
  auto comp = layer.components.get!PopupMenuLayerComponent();
  assert(comp !is null);
  Widget panel = comp.panel;
  assert(panel.parent is layer && panel.name == "menuPanel");
  assert(panel.components.widgetArray.itemsCount == 4);
  assert(menu.itemCount() == 4);
  assert(menu.itemId(2) == "" && menu.itemId(3) == "paste");

  auto frame = new TestFrame(root);
  frame.run();
  assert(panel.children.length == 0, "closed menu must not build rows");

  menu.open(PointF(50, 60));
  assert(menu.isOpen() && layer.visible);
  assert(menu.highlighted().isNull);
  assert(layer.components.view.renameEvents[popupMenuOutsideEvent] ==
    popupMenuOutsideEvent);
  frame.run();
  assert(panel.children.length == 4);
  assert(layer.rect.width == 400.0f && layer.rect.height == 300.0f);
  Widget row0 = panel.children[0];
  assert(row0.name == "menuRow_0");
  assert(row0.children[0].name == "menuRow_0Label");
  assert(row0.children[1].name == "menuRow_0Shortcut");
  assert(row0.children[2].name == "menuRow_0Sep");
  assert(row0.children[0].components.textLabel.caption == "Cut");
  assert(row0.children[1].components.textLabel.caption == "Ctrl+X");
  assert(row0.handleInput && row0.inputEnabled);
  assert(row0.components.mouseEvent.mouseEnter == popupMenuItemEnterEvent);

  Widget sepRow = panel.children[2];
  assert(!sepRow.children[0].visible && !sepRow.children[1].visible);
  assert(sepRow.children[2].visible);
  assert(sepRow.rect.height == PopupMenuStyle.init.separatorHeight);
  // Item without a shortcut hides the shortcut column.
  assert(!panel.children[3].children[1].visible);
  verifyAllNamed(layer);

  // Panel placed at the open point plus the cursor offset.
  assert(panel.rect.x == 51.0f && panel.rect.y == 61.0f);

  menu.close();
  assert(!menu.isOpen() && !layer.visible);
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
  Widget panel = menu.rootWidget().components
    .get!PopupMenuLayerComponent().panel;
  auto frame = new TestFrame(root);
  menu.open(PointF(10, 10));
  frame.run();

  const PopupMenuStyle st;
  assert(menu.isActivatable(0) && menu.isActivatable(3));
  assert(!menu.isActivatable(2), "separator must not be activatable");
  assert(!menu.itemEnabled(2));
  assert(!menu.isActivatable(4));

  Widget label1 = panel.children[1].children[0];
  Widget short1 = panel.children[1].children[1];
  assert(label1.components.textLabel.color == st.text);
  assert(short1.components.textLabel.color == st.shortcutText);
  menu.itemEnabled(1, false);
  assert(!menu.itemEnabled(1) && !menu.isActivatable(1));
  assert(panel.components.widgetArray.modelChanged);
  frame.run();
  assert(!panel.components.widgetArray.modelChanged);
  assert(label1.components.textLabel.color == st.disabledText);
  assert(short1.components.textLabel.color == st.disabledText);
  menu.itemEnabled(1, true);
  frame.run();
  assert(label1.components.textLabel.color == st.text);

  Widget row0 = panel.children[0];
  menu.highlightIndex(Nullable!size_t(0));
  assert(menu.highlighted().get == 0);
  frame.run();
  assert(row0.components.background.color == st.highlightBg);
  assert(row0.children[0].components.textLabel.color == st.highlightText);
  menu.highlightIndex(Nullable!size_t.init);
  frame.run();
  assert(row0.components.background.color == ColorF(0, 0, 0, 0));
  assert(row0.children[0].components.textLabel.color == st.text);

  // Reopening clears the highlight.
  menu.highlightIndex(Nullable!size_t(3));
  menu.close();
  menu.open(PointF(10, 10));
  assert(menu.highlighted().isNull);
}

// items(...) shrinks and grows: rows are reused, surplus rows hidden.
unittest {
  import yguilib.controls.testing : verifyAllNamed;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  auto menu = makeTestMenu(ui, root);
  Widget panel = menu.rootWidget().components
    .get!PopupMenuLayerComponent().panel;
  auto frame = new TestFrame(root);
  menu.open(PointF(10, 10));
  frame.run();
  assert(panel.children.length == 4);
  Widget[] rows = panel.children.dup;

  // Row 2 was a separator; it becomes an item row again later.
  menu.items([
    PopupMenuItem.item("a", "Alpha", ""),
    PopupMenuItem.separator(),
  ]);
  assert(menu.itemCount() == 2);
  frame.run();
  assert(panel.children.length == 4);
  assert(panel.children[0].visible && panel.children[1].visible);
  assert(!panel.children[2].visible && !panel.children[3].visible);
  assert(panel.children[0].children[0].components.textLabel.caption ==
    "Alpha");
  assert(panel.children[1].children[2].visible);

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
  assert(panel.children.length == 5);
  foreach (i, row; rows) {
    assert(panel.children[i] is row, "rows must be reused");
    assert(row.visible);
  }
  Widget row1 = panel.children[1];
  assert(!row1.children[2].visible && row1.children[0].visible);
  assert(row1.rect.height == PopupMenuStyle.init.rowHeight);
  assert(row1.children[0].components.textLabel.caption == "Charlie");
  assert(panel.children[3].children[0].components.textLabel.color ==
    PopupMenuStyle.init.disabledText);
  assert(!menu.isActivatable(3) && menu.isActivatable(4));
  assert(menu.itemId(4) == "f");
  assert(panel.children[4].name == "menuRow_4");
  verifyAllNamed(menu.rootWidget());
}

// placePopup: fits, overflow right / bottom (flip), larger than layer.
unittest {
  PopupMenuStyle st;
  st.edgeMargin = 4.0f;
  st.cursorOffset = PointF(1.0f, 1.0f);
  const PointF layer = PointF(400, 300);

  // Fits: offset applied.
  assert(placePopup(PointF(50, 60), PointF(100, 80), layer, st) ==
    PointF(51, 61));
  // Overflow right: flipped left of the point.
  assert(placePopup(PointF(350, 60), PointF(100, 80), layer, st) ==
    PointF(249, 61));
  // Overflow bottom: flipped above the point.
  assert(placePopup(PointF(50, 280), PointF(100, 80), layer, st) ==
    PointF(51, 199));
  // Flip would go past the left edge: not flipped, shifted in instead.
  assert(placePopup(PointF(60, 60), PointF(380, 80), layer, st) ==
    PointF(16, 61));
  // Larger than the layer: pinned at the margin.
  assert(placePopup(PointF(200, 150), PointF(500, 400), layer, st) ==
    PointF(4, 4));
  // Negative point (outside the layer): clamped in.
  assert(placePopup(PointF(-30, -30), PointF(100, 80), layer, st) ==
    PointF(4, 4));
}

// PopupMenuSystem flips/clamps the measured panel near the corner and uses
// the layer's absolute origin.
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  auto menu = makeTestMenu(ui, root);
  Widget panel = menu.rootWidget().components
    .get!PopupMenuLayerComponent().panel;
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
  import yguilib.controls.text_edit : TextEditBuilder, TextEditComponent,
    TextEditModel, TextEditSystem;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widget.internal.focus_system : FocusSystem;
  import yguilib.widget.internal.input_system : InputSystem;
  import yguilib.widget.visible : VisibleWidget;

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

    override Widget focusedWidget() {
      return focusSys.focusedWidget();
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

    this(UiSystem ui) {
      assert(ui !is null);
      super(ui);
    }

    override HandleResult handleEvent(AppEvent ev) {
      seen ~= ev;
      if (ev.kind == AppEvent.Kind.view &&
          ev.view.eventName == "targetDown" && menu !is null) {
        const auto val = MouseEvent.AppEventViewValue.fromRaw(ev.view.value);
        if (val.buttons == rightMouseButton) {
          menu.open(PointF(val.windowX, val.windowY));
        }
      }
      return super.handleEvent(ev);
    }

    /// Names of the recorded view events, in order.
    string[] viewNames() {
      string[] names;
      foreach (ref ev; seen) {
        if (ev.kind == AppEvent.Kind.view) {
          names ~= ev.view.eventName;
        }
      }
      return names;
    }

    /// Recorded view events named `name`.
    AppEvent[] viewEventsNamed(string name) {
      AppEvent[] res;
      foreach (ref ev; seen) {
        if (ev.kind == AppEvent.Kind.view && ev.view.eventName == name) {
          res ~= ev;
        }
      }
      return res;
    }

    /// Number of recorded events of `kind`.
    size_t countKind(AppEvent.Kind kind) {
      size_t n = 0;
      foreach (ref ev; seen) {
        if (ev.kind == kind) {
          n++;
        }
      }
      return n;
    }
  }

  /**
   * Root (400x300) with a full-size `target` (opens the menu on a right
   * press, top 240 px), a text edit below it and the test menu on top.
   * Dispatches like `UiSystemImpl`: controllers newest first, then
   * Focus/Input/TextEdit systems; `frame` runs preLayout, layout and
   * postLayout (hover refresh).
   */
  final class MenuHarness {
    HarnessUi ui;
    Widget root;
    Widget target;
    Widget edit;
    TextEditComponent editComp;
    PopupMenu menu;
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
        .onMouseDown("targetDown")
        .onMouseUp("targetUp")
        .build();
      buildEdit();
      menu = makeTestMenu(ui, root);
      panel = menu.rootWidget().components
        .get!PopupMenuLayerComponent().panel;
      below = new BelowController(ui);
      below.menu = menu;
      ui.pushController(below);
      input = new InputSystem(ui);
      textSys = new TextEditSystem();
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
      TextEditBuilder b;
      edit = b.name("edit")
        .tracker(tracker)
        .build(ui, root, RectF(20, 250, 120, 28));
      editComp = edit.components.get!TextEditComponent();
      editComp.measurer = (string s) => 10.0f * s.length;
    }

    WidgetSystemContext context() {
      WidgetSystemContext ctx;
      ctx.host = ui;
      ctx.root = root;
      ctx.visibleWidgets = visible;
      return ctx;
    }

    void dispatch(AppEvent ev) {
      foreach_reverse (c; ui.stack.dup) {
        if (c.handleEvent(ev).consume) {
          return;
        }
      }
      WidgetSystemContext ctx = context();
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
      WidgetSystemContext ctx = context();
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
      import yguilib.controls.testing : calcAbsRect;

      const RectF r = calcAbsRect(panel.children[i]);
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
    const Nullable!size_t h = menu.highlighted();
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
  assert(h.panel.children[3].components.background.color ==
    PopupMenuStyle.init.highlightBg);

  // Disabled items are skipped; disabling the highlighted one clears it.
  h.menu.itemEnabled(1, false);
  h.key(Keycode.home, Scancode.home);
  h.key(Keycode.down, Scancode.down);
  assert(litIndex(h.menu) == 3);
  h.menu.itemEnabled(3, false);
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
  assert(h.below.viewNames() == [defaultPopupMenuClosedEvent]);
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
  assert(h.below.viewNames().length == 0);
  h.menu.close();
  h.step();
  assert(h.below.viewNames() == [defaultPopupMenuClosedEvent]);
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
  assert(h.below.viewNames() ==
    [defaultPopupMenuActionEvent, defaultPopupMenuClosedEvent]);
  AppEvent act = h.below.viewEventsNamed(defaultPopupMenuActionEvent)[0];
  assert(act.view.value[0] == 1);
  assert(act.view.viewWidget is h.menu.rootWidget());
  assert(h.menu.itemId(cast(size_t) act.view.value[0]) == "copy");
  assert(h.menu.highlighted().isNull);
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
  assert(h.below.viewNames() ==
    [defaultPopupMenuActionEvent, defaultPopupMenuClosedEvent]);
  assert(h.below.viewEventsNamed(defaultPopupMenuActionEvent)[0]
    .view.value[0] == 3);
  // The hover leave after hiding is suppressed at the source.
  h.motion(PointF(300, 280));
  foreach (name; h.below.viewNames()) {
    assert(name == defaultPopupMenuActionEvent ||
      name == defaultPopupMenuClosedEvent, name);
  }

  // Right button activates as well.
  h.open(PointF(50, 60));
  h.clearSeen();
  h.click(h.rowCenter(0), rightMouseButton);
  assert(h.below.viewNames() ==
    [defaultPopupMenuActionEvent, defaultPopupMenuClosedEvent]);
  assert(h.below.viewEventsNamed(defaultPopupMenuActionEvent)[0]
    .view.value[0] == 0);

  // Press on one row, release over another: the hovered one activates.
  h.open(PointF(50, 60));
  h.clearSeen();
  h.motion(h.rowCenter(0));
  h.button(h.rowCenter(0), leftMouseButton, true);
  h.motion(h.rowCenter(1));
  h.button(h.rowCenter(1), leftMouseButton, false);
  assert(h.below.viewEventsNamed(defaultPopupMenuActionEvent)[0]
    .view.value[0] == 1);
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
  assert(h.below.viewEventsNamed(defaultPopupMenuActionEvent).length == 0);
  assert(h.below.viewEventsNamed("targetUp").length == 1);

  h.click(h.rowCenter(0), 2);
  assert(h.menu.isOpen());
  assert(h.below.viewEventsNamed(defaultPopupMenuActionEvent).length == 0);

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
  assert(h.below.viewEventsNamed(defaultPopupMenuActionEvent).length == 0);
}

// A press outside the panel closes without activation and is swallowed;
// a press on the panel padding does nothing; disabled items ignore clicks.
unittest {
  auto h = new MenuHarness();
  h.open(PointF(50, 60));
  h.menu.itemEnabled(1, false);
  h.step();
  h.clearSeen();

  // Disabled item: no highlight, click ignored, menu stays open.
  h.motion(h.rowCenter(1));
  assert(litIndex(h.menu) == -1);
  h.click(h.rowCenter(1), leftMouseButton);
  // Separator: same.
  h.click(h.rowCenter(2), leftMouseButton);
  // Panel padding (top edge): swallowed, menu stays open.
  import yguilib.controls.testing : calcAbsRect;

  const RectF pr = calcAbsRect(h.panel);
  h.click(PointF(pr.x + pr.width / 2, pr.y + 1), leftMouseButton);
  assert(h.menu.isOpen());
  assert(h.below.viewNames().length == 0);

  // Outside: closes, no action, the target under it gets nothing.
  h.click(PointF(300, 200), leftMouseButton);
  assert(!h.menu.isOpen() && !h.menuControllerOnStack());
  assert(h.below.viewNames() == [defaultPopupMenuClosedEvent]);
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
  assert(h.below.viewNames().length == 0);
  assert(h.panel.rect.x == 201.0f && h.panel.rect.y == 101.0f);

  h.open(PointF(395, 295));
  // Shrink the window: the layer follows and the panel stays inside.
  h.root.rect.width = 260.0f;
  h.root.rect.height = 180.0f;
  h.root.update(WidgetUpdateScope.layout);
  h.step();
  const PopupMenuStyle st;
  Widget layer = h.menu.rootWidget();
  assert(layer.rect.width == 260.0f && layer.rect.height == 180.0f);
  assert(h.panel.rect.x >= st.edgeMargin && h.panel.rect.y >= st.edgeMargin);
  assert(h.panel.rect.x + h.panel.rect.width <= 260.0f - st.edgeMargin);
  assert(h.panel.rect.y + h.panel.rect.height <= 180.0f - st.edgeMargin);

  h.ui.releaseWidget(layer);
  assert(!h.menuControllerOnStack());
  assert(h.ui.stack.length == 1);
}

// The menu never takes focus: a focused text edit keeps focus and its
// draft while the menu is opened, used by keys and mouse, and closed.
unittest {
  auto h = new MenuHarness();
  h.ui.focusWidget(h.edit);
  h.step();
  assert(h.editComp.isEditing());
  h.text("X");
  assert(h.editComp.displayText() == "helloX");

  h.motion(PointF(60, 70));
  h.button(PointF(60, 70), rightMouseButton, true);
  h.button(PointF(60, 70), rightMouseButton, false);
  assert(h.menu.isOpen());
  assert(h.ui.focusedWidget() is h.edit && h.editComp.isEditing());

  // Keys and text go to the menu, not the edit (Esc would cancel it).
  h.text("Z");
  h.key(Keycode.backspace, Scancode.backspace);
  h.key(Keycode.down, Scancode.down);
  assert(h.editComp.displayText() == "helloX");
  // A press on the panel padding and hovering keep the focus.
  import yguilib.controls.testing : calcAbsRect;

  const RectF pr = calcAbsRect(h.panel);
  h.click(PointF(pr.x + pr.width / 2, pr.y + 1), leftMouseButton);
  h.motion(h.rowCenter(1));
  assert(h.ui.focusedWidget() is h.edit && h.editComp.isEditing());
  // Activate by mouse.
  h.click(h.rowCenter(1), leftMouseButton);
  assert(!h.menu.isOpen());
  assert(h.ui.focusedWidget() is h.edit && h.editComp.isEditing());
  assert(h.editComp.displayText() == "helloX");

  // Outside close (over the text edit itself) keeps the session too.
  h.open(PointF(60, 70));
  h.click(PointF(30, 260), leftMouseButton);
  assert(!h.menu.isOpen());
  assert(h.ui.focusedWidget() is h.edit && h.editComp.isEditing());
  assert(h.editComp.displayText() == "helloX");

  // Esc closes the menu only; typing continues the same draft.
  h.open(PointF(60, 70));
  h.key(Keycode.escape, Scancode.escape);
  assert(!h.menu.isOpen() && h.editComp.isEditing());
  h.text("Y");
  assert(h.editComp.displayText() == "helloXY");
}
