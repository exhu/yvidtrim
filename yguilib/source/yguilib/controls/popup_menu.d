/**
 * popup_menu.d - Reusable popup (context) menu: item types, fluent builder,
 * full-window overlay layer with a row panel synchronized by `DataSystem`,
 * the `PopupMenu` handle, and the `PopupMenuSystem` placement system.
 */
module yguilib.controls.popup_menu;

import std.typecons : Nullable;
import yguilib.controls.common : orDefault;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.component : WidgetComponent;
import yguilib.widget.data_components : WidgetArrayComponent,
  WidgetArrayProvider;
import yguilib.widget.drawing_components : Border, TextLabel;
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
      .viewEvents(internalEventMap())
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
  /// Shows the menu at window position `windowPos` with no highlight.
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
    // PHASE 2 HOOK (open): push the menu controller onto ui's controller
    // stack here (ui.pushController(menuController)).
  }

  /// Hides the menu. No-op when it is already closed.
  void close() {
    if (!layer.visible) {
      return;
    }
    layer.visible = false;
    layer.update(WidgetUpdateScope.layout);
    if (!state.highlighted.isNull) {
      state.highlighted.nullify();
      markRowsChanged();
    }
    // PHASE 2 HOOK (close): pop the menu controller (assert it is on top)
    // and send `closedEventName` here.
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
    markRowsChanged();
    layerComponent().panel.update(WidgetUpdateScope.layout);
  }

  /// Returns whether item `index` is enabled (separators are disabled).
  bool itemEnabled(size_t index) const {
    assert(index < state.items.length, "item index out of bounds");
    return state.items[index].enabled;
  }

  /// Enables or disables item `index`.
  void itemEnabled(size_t index, bool newValue) {
    assert(index < state.items.length, "item index out of bounds");
    if (state.items[index].enabled == newValue) {
      return;
    }
    state.items[index].enabled = newValue;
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
  }

  invariant {
    assert(ui !is null);
    assert(state !is null);
    assert(layer !is null);
  }

  /// True when item `index` exists, is enabled and is not a separator.
  bool isActivatable(size_t index) const {
    return index < state.items.length &&
      state.items[index].enabled && !state.items[index].isSeparator;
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

/// Internal view events of menu widgets; the layer's ViewComponent maps them
/// to themselves so `event.view.viewWidget` is the menu layer. Consumed by
/// the menu controller (phase 2); the row index is the source row's
/// position in the panel's children.
enum popupMenuItemEnterEvent = "popupMenuItemEnter";
enum popupMenuItemLeaveEvent = "popupMenuItemLeave";
enum popupMenuItemDownEvent = "popupMenuItemDown";
enum popupMenuItemUpEvent = "popupMenuItemUp";
enum popupMenuOutsideEvent = "popupMenuOutside";

string[string] internalEventMap() {
  return [
    popupMenuItemEnterEvent: popupMenuItemEnterEvent,
    popupMenuItemLeaveEvent: popupMenuItemLeaveEvent,
    popupMenuItemDownEvent: popupMenuItemDownEvent,
    popupMenuItemUpEvent: popupMenuItemUpEvent,
    popupMenuOutsideEvent: popupMenuOutsideEvent,
  ];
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
  assert(layer.components.view.renameEvents[popupMenuOutsideEvent] ==
    popupMenuOutsideEvent);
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
