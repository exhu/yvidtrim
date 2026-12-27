/**
 * ui_layers.d - Builders for the default window UI tree and its shared
 * per-window layers: `root -> content | dialogLayer | popupMenuLayer |
 * tooltipLayer`.
 *
 * `UiLayersBuilder` / `createUiLayers` construct `root`, a full-window
 * `content` widget (anchored to all four edges) where application widgets
 * belong, and the three overlay layers above it so overlays always draw and
 * hit-test on top without reordering.
 *
 * Each overlay layer is a full-window widget (anchored to all four edges).
 * The dialog (`DialogLayerComponent`) and popup menu
 * (`PopupMenuLayerComponent`) layers are hidden by default and hittable
 * (`handleInput`), so they consume every click while shown; the tooltip
 * layer (`TooltipLayerComponent`, from `yguilib.controls.tooltip`) is a
 * pass-through overlay. Building a layer registers it with `UiSystem`;
 * retrieve it via `UiSystem.getDialogLayer()`, `UiSystem.getPopupMenuLayer()`,
 * or `UiSystem.getTooltipLayer()`.
 */
module yguilib.controls.ui_layers;

import yguilib.controls.internal.common : EventChoice,
  fullWindowLayerBuilder, orDefault;
import yguilib.events.event_id : EventId, EventRegistry;
import yguilib.controls.tooltip : TooltipLayerBuilder;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.style : defaultContentBgColor, defaultPopupMenuBackdropColor,
  DialogStyle;
import yguilib.theme : isThemeColorArg, ThemeColor, themeColorFrom;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.dialog_layer_comp : DialogLayerComponent;
import yguilib.widgets.layout_comp : AlignItems, JustifyContent;
import yguilib.widgets.popup_menu_comp : PopupMenuLayerComponent;
import yguilib.widgets.switcher_comp : SwitcherModel;

/// Event set of the UI layers (prefix `"yguilib.uilayer"`), registered by
/// `registerControlEvents`.
struct UiLayerEvents {
  /// Default view event the dialog layer emits on a backdrop mouse-down.
  EventId dialogBackdropDown;
  /// Default view event the popup menu layer emits on a backdrop mouse-down.
  EventId popupMenuBackdropDown;
}

/**
 * Fluent builder for the shared modal dialog layer
 * (`DialogLayerComponent`): a column flex container centring its dialogs on
 * both axes, acting as the focus modal root (and the focus group named after
 * the layer) while shown.
 */
struct DialogLayerBuilder {
  /// Sets the layer widget name (default `"dialogLayer"`); it is also the
  /// focus group name.
  ref DialogLayerBuilder name(string layerName) return {
    fSpec.setName(layerName);
    return this;
  }

  /// Sets the backdrop colour; a zero alpha adds no background.
  ref DialogLayerBuilder backdropColor(C)(C color) return
  if (isThemeColorArg!C) {
    fSpec.setBackdropColor(themeColorFrom(color));
    return this;
  }

  /// Sets the view event emitted on a backdrop mouse-down (default
  /// `UiLayerEvents.dialogBackdropDown`); null emits none but the layer
  /// still consumes the click.
  ref DialogLayerBuilder backdropMouseDownEvent(EventId id) return {
    fSpec.setBackdropMouseDownEvent(id);
    return this;
  }

  /// Builds the hidden layer under `parent` (allowed to be null in headless
  /// tests) with an empty `DialogLayerComponent` stack and registers it with
  /// `ui`. Asserts that no other live dialog layer is registered.
  Widget build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    const string layerName = fSpec.resolvedName();
    auto started = fSpec.startSwitcherLayer(
      ui, parent, ui.getEvents().set!UiLayerEvents().dialogBackdropDown
    );
    auto b = started.builder
      .flexColumn()
      .justify(JustifyContent.center)
      .alignItems(AlignItems.center)
      // While visible, the layer is the focus scope and its only group.
      .focusModalRoot(true)
      .focusSkip(true)
      .focusGroupName(layerName)
      .component(new DialogLayerComponent());
    return finishLayer!DialogLayerComponent(ui, b, started.switcherModel);
  }

private:
  OverlayLayerSpec fSpec =
    OverlayLayerSpec.make("dialogLayer", DialogStyle.init.backdrop);
}

/// Fluent builder for the shared popup menu layer
/// (`PopupMenuLayerComponent`).
struct PopupMenuLayerBuilder {
  /// Sets the layer widget name (default `"popupMenuLayer"`).
  ref PopupMenuLayerBuilder name(string layerName) return {
    fSpec.setName(layerName);
    return this;
  }

  /// Sets the backdrop colour; a zero alpha (the default) adds no
  /// background.
  ref PopupMenuLayerBuilder backdropColor(C)(C color) return
  if (isThemeColorArg!C) {
    fSpec.setBackdropColor(themeColorFrom(color));
    return this;
  }

  /// Sets the view event emitted on a backdrop mouse-down (default
  /// `UiLayerEvents.popupMenuBackdropDown`); null emits none but the layer
  /// still consumes the click.
  ref PopupMenuLayerBuilder backdropMouseDownEvent(EventId id) return {
    fSpec.setBackdropMouseDownEvent(id);
    return this;
  }

  /// Builds the hidden layer under `parent` (allowed to be null in headless
  /// tests) with a `PopupMenuLayerComponent` marker and registers it with
  /// `ui`. Asserts that no other live popup menu layer is registered.
  Widget build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    auto started = fSpec.startSwitcherLayer(
      ui, parent, ui.getEvents().set!UiLayerEvents().popupMenuBackdropDown
    );
    auto b = started.builder
      .component(new PopupMenuLayerComponent());
    return finishLayer!PopupMenuLayerComponent(ui, b, started.switcherModel);
  }

private:
  OverlayLayerSpec fSpec = OverlayLayerSpec.make(
    "popupMenuLayer", defaultPopupMenuBackdropColor
  );
}

/**
 * Fluent builder for the full-window application content layer (child 0 of
 * the root widget built by `UiLayersBuilder`). Anchored to all four edges of
 * the root so it always matches the root's size.
 */
struct ContentLayerBuilder {
  /// Sets the content widget name (default `"contentLayer"`).
  ref ContentLayerBuilder name(string layerName) return {
    widgetName = layerName;
    return this;
  }

  /// Sets the background colour; a zero alpha (the default) adds no
  /// background.
  ref ContentLayerBuilder bgColor(C)(C color) return if (isThemeColorArg!C) {
    bg = color;
    return this;
  }

  /// Sets an optional callback invoked with the content widget's
  /// `WidgetBuilder` before `.build()`, e.g. to configure flex layout.
  /// `fn` may be null to clear.
  ref ContentLayerBuilder configure(void delegate(WidgetBuilder) fn) return {
    configureFn = fn;
    return this;
  }

  /// Builds the visible, pass-through, 4-edge-anchored content widget under
  /// `parent` (allowed to be null in headless tests).
  Widget build(UiSystem ui, Widget parent, RectF initialRect) {
    assert(ui !is null, "ui must not be null");
    const string layerName = orDefault(widgetName, "contentLayer");
    auto b = fullWindowLayerBuilder(
      ui, parent, layerName, initialRect, true
    );
    if (bg.isVisible()) {
      b.bg(bg);
    }
    if (configureFn !is null) {
      configureFn(b);
    }
    return b.build();
  }

private:
  string widgetName = null;
  ThemeColor bg = defaultContentBgColor;
  void delegate(WidgetBuilder) configureFn = null;
}

/// Default UI tree built by `UiLayersBuilder`: `root` containing `content`
/// followed by the three shared per-window overlay layers.
struct UiLayers {
  /// Window root widget (pass to `App.withRootWidget`).
  Widget root;
  /// Full-window application content container (first child of `root`).
  Widget content;
  /// Modal dialog layer (`DialogLayerComponent`).
  Widget dialogLayer;
  /// Popup menu layer (`PopupMenuLayerComponent`).
  Widget popupMenuLayer;
  /// Tooltip layer (`TooltipLayerComponent`).
  Widget tooltipLayer;
}

/**
 * Builds the default window root widget with its `content` container and
 * registers the dialog, popup menu and tooltip layers in order:
 * `content | dialogLayer | popupMenuLayer | tooltipLayer`.
 * Configure each layer through its builder field before calling `build`.
 */
struct UiLayersBuilder {
  /// Application content layer configuration.
  ContentLayerBuilder content;
  /// Dialog layer configuration.
  DialogLayerBuilder dialog;
  /// Popup menu layer configuration.
  PopupMenuLayerBuilder popupMenu;
  /// Tooltip layer configuration.
  TooltipLayerBuilder tooltip;

  /// Sets the root widget name (default `"root"`).
  ref UiLayersBuilder rootName(string name) return {
    fRootName = name;
    return this;
  }

  /// Sets the initial root widget rectangle (default `RectF(0, 0, 0, 0)`).
  ref UiLayersBuilder rootRect(RectF r) return {
    fRootRect = r;
    return this;
  }

  /// Builds `root`, `content`, and the three overlay layers under `root`,
  /// registering the overlay layers with `ui`.
  UiLayers build(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    UiLayers layers;
    layers.root = WidgetBuilder.make(ui)
      .name(orDefault(fRootName, "root"))
      .rect(fRootRect)
      .build();
    const RectF contentRect = RectF(0, 0, fRootRect.width, fRootRect.height);
    layers.content = content.build(ui, layers.root, contentRect);
    layers.dialogLayer = dialog.build(ui, layers.root);
    layers.popupMenuLayer = popupMenu.build(ui, layers.root);
    layers.tooltipLayer = tooltip.build(ui, layers.root);
    return layers;
  }

private:
  string fRootName = null;
  RectF fRootRect = RectF(0, 0, 0, 0);
}

/// Builds the default root, content, dialog, popup menu and tooltip layers
/// and registers the overlay layers with `ui`.
UiLayers createUiLayers(UiSystem ui) {
  UiLayersBuilder b;
  return b.build(ui);
}

/// Builds the default dialog layer under `root` and registers it with `ui`.
Widget createDialogLayer(UiSystem ui, Widget root) {
  assert(root !is null, "root must not be null");
  DialogLayerBuilder b;
  return b.build(ui, root);
}

/// Builds the default popup menu layer under `root` and registers it with
/// `ui`.
Widget createPopupMenuLayer(UiSystem ui, Widget root) {
  assert(root !is null, "root must not be null");
  PopupMenuLayerBuilder b;
  return b.build(ui, root);
}

private:

/// Shared configuration and switcher-layer setup for modal/popup overlays.
struct OverlayLayerSpec {
  /// Returns a spec with fallback `defaultName` and `defaultBackdrop`.
  static OverlayLayerSpec make(string defaultName, ThemeColor defaultBackdrop) {
    OverlayLayerSpec s;
    s.fDefaultName = defaultName;
    s.fBackdrop = defaultBackdrop;
    return s;
  }

  /// Sets the layer widget name (empty or null = the default name).
  void setName(string layerName) {
    fName = layerName;
  }

  /// Sets the backdrop colour.
  void setBackdropColor(ThemeColor color) {
    fBackdrop = color;
  }

  /// Chooses the backdrop mouse-down event (null = none).
  void setBackdropMouseDownEvent(EventId id) {
    fMouseDownEvent.setId(id);
  }

  /// The set name, or the default name.
  string resolvedName() const nothrow @safe @nogc {
    return orDefault(fName, fDefaultName);
  }

  struct SwitcherLayerStart {
    WidgetBuilder builder;
    SwitcherModel switcherModel;
  }

  /// Starts a hidden, hittable, full-window switcher overlay layer.
  /// `parent` is allowed to be null.
  SwitcherLayerStart startSwitcherLayer(
    UiSystem ui,
    Widget parent,
    EventId defaultBackdropEvent
  ) const {
    assert(ui !is null, "ui must not be null");
    auto switcherModel = new SwitcherModel();
    switcherModel.selectNone = true;
    auto switcherTracker = ModelTracker!SwitcherModel(switcherModel);
    const clickEvent = fMouseDownEvent.resolve(
      ui.getEvents(), defaultBackdropEvent
    );
    auto b = fullWindowLayerBuilder(
      ui, parent, resolvedName(), RectF(0, 0, 0, 0), false
    ).handleInput(true)
      .switcher(switcherTracker)
      .switcherHideWhenEmpty(true);
    if (fBackdrop.isVisible()) {
      b.bg(fBackdrop);
    }
    if (!clickEvent.isNull) {
      b.onMouseDown(clickEvent);
    }
    return SwitcherLayerStart(b, switcherModel);
  }

private:
  string fDefaultName;
  string fName;
  ThemeColor fBackdrop;
  EventChoice fMouseDownEvent;
}

/// Builds `b`, registers `swModel` for the layer widget, subscribes
/// `SwitcherSystem`, and registers the layer with `ui` for component `C`.
Widget finishLayer(C)(UiSystem ui, WidgetBuilder b, SwitcherModel swModel) {
  import yguilib.widgets.internal.switcher_system : SwitcherSystem;

  Widget layer = b.build();
  ui.getModelStore().registerForWidget(layer, swModel);
  if (auto sys = ui.findWidgetSystem!SwitcherSystem()) {
    sys.watchWidget(layer);
  }
  ui.registerLayerWidget!C(layer);
  return layer;
}

////// TESTS /////

version (unittest) {
  import yguilib.uisystem : makeHeadlessUiSystem;

  Widget makeTestRoot(UiSystem ui) {
    return WidgetBuilder.make(ui)
      .name("root")
      .rect(RectF(0, 0, 640, 480))
      .build();
  }

  void assertFullWindowLayer(C)(UiSystem ui, Widget layer) {
    assert(layer.components.find!C() !is null);
    assert(ui.layerWidget!C() is layer);
    assert(!layer.visible);
    assert(layer.handleInput);
    assert(layer.rect == RectF(0, 0, 0, 0));
    auto anchor = layer.components.anchor;
    assert(anchor !is null);
    assert(anchor.left.get() == 0.0f);
    assert(anchor.top.get() == 0.0f);
    assert(anchor.right.get() == 0.0f);
    assert(anchor.bottom.get() == 0.0f);
  }
}

// Verifies building the dialog layer registers it and sets its properties.
unittest {
  import yguilib.widgets.layout_comp : FlexDirection;

  UiSystem ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  assert(ui.getDialogLayer() is null);

  auto layer = createDialogLayer(ui, root);
  assert(layer.getParent() is root);
  assert(layer.name == "dialogLayer");
  assert(ui.getDialogLayer() is layer);
  assert(ui.layerWidget!DialogLayerComponent() is layer);
  assert(ui.getPopupMenuLayer() is null);
  assertFullWindowLayer!DialogLayerComponent(ui, layer);

  auto flex = layer.components.flexContainer;
  assert(flex !is null);
  assert(flex.direction == FlexDirection.column);
  assert(flex.justify == JustifyContent.center);
  assert(flex.alignItems == AlignItems.center);
  auto focus = layer.components.focus;
  assert(focus !is null);
  assert(focus.modalRoot);
  assert(focus.skip);
  assert(focus.focusGroupName == "dialogLayer");
  assert(layer.components.dialogLayer !is null);
  assert(layer.components.dialogLayer.getTop() is null);
  assert(layer.components.switcher !is null);
  assert(layer.components.switcher.hideWhenEmpty);
  assert(layer.components.switcher.activeChild(layer) is null);
  assert(layer.components.background !is null);
  assert(layer.components.background.color == DialogStyle.init.backdrop);
  assert(layer.components.mouseEvent.mouseDown ==
    ui.getEvents().set!UiLayerEvents().dialogBackdropDown);
}

// Verifies the popup menu layer defaults: no backdrop, registered, hidden.
unittest {
  UiSystem ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);

  auto layer = createPopupMenuLayer(ui, root);
  assert(layer.name == "popupMenuLayer");
  assert(ui.getPopupMenuLayer() is layer);
  assert(ui.getDialogLayer() is null);
  assertFullWindowLayer!PopupMenuLayerComponent(ui, layer);
  assert(layer.components.background is null);
  assert(layer.components.flexContainer is null);
  assert(layer.components.popupMenuLayer !is null);
  assert(layer.components.dialogLayer is null);
  assert(layer.components.switcher !is null);
  assert(layer.components.switcher.hideWhenEmpty);
  assert(layer.components.switcher.activeChild(layer) is null);
  assert(createDialogLayer(ui, root).components.popupMenuLayer is null);
  assert(layer.components.mouseEvent.mouseDown ==
    ui.getEvents().set!UiLayerEvents().popupMenuBackdropDown);
}

// Verifies releasing a layer clears its registry entry and allows a new one.
unittest {
  UiSystem ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  auto dialogs = createDialogLayer(ui, root);
  auto menus = createPopupMenuLayer(ui, root);

  ui.releaseWidget(dialogs);
  assert(ui.getDialogLayer() is null);
  assert(ui.getPopupMenuLayer() is menus);

  // Releasing an ancestor clears layers in its subtree.
  ui.releaseWidget(root);
  assert(ui.getPopupMenuLayer() is null);

  auto root2 = makeTestRoot(ui);
  auto dialogs2 = createDialogLayer(ui, root2);
  assert(ui.getDialogLayer() is dialogs2);
}

// Verifies custom name, backdrop colour and event, and an empty event.
unittest {
  UiSystem ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  const ColorF dim = ColorF(0.0f, 0.0f, 0.0f, 0.5f);
  const menuBackdropDown = ui.getEvents().register("test.menuBackdropDown");

  import yguilib.events.event_id : nullEventId;

  DialogLayerBuilder db;
  auto dialogs = db.name("modalHost")
    .backdropColor(ColorF(0.0f, 0.0f, 0.0f, 0.0f))
    .backdropMouseDownEvent(nullEventId)
    .build(ui, root);
  assert(dialogs.name == "modalHost");
  assert(dialogs.components.focus.focusGroupName == "modalHost");
  assert(dialogs.components.background is null);
  assert(dialogs.components.mouseEvent is null);
  assert(dialogs.handleInput);
  assert(ui.getDialogLayer() is dialogs);

  PopupMenuLayerBuilder pb;
  auto menus = pb.name("menuHost")
    .backdropColor(dim)
    .backdropMouseDownEvent(menuBackdropDown)
    .build(ui, root);
  assert(menus.name == "menuHost");
  assert(menus.components.background.color == dim);
  assert(menus.components.mouseEvent.mouseDown == menuBackdropDown);
  assert(ui.getPopupMenuLayer() is menus);
}

// Verifies createUiLayers builds root, content and the three overlay layers.
unittest {
  import yguilib.widgets.test_fixture : verifyAllNamed;
  import yguilib.widgets.tooltip_comp : TooltipLayerComponent;

  UiSystem ui = makeHeadlessUiSystem();
  UiLayers layers = createUiLayers(ui);
  assert(layers.root !is null);
  assert(layers.root.name == "root");
  assert(layers.root.getChildren().length == 4);
  assert(layers.root.getChildren()[0] is layers.content);
  assert(layers.root.getChildren()[1] is layers.dialogLayer);
  assert(layers.root.getChildren()[2] is layers.popupMenuLayer);
  assert(layers.root.getChildren()[3] is layers.tooltipLayer);
  assert(layers.content.name == "contentLayer");
  assert(layers.content.visible);
  assert(!layers.content.handleInput);
  assert(layers.content.components.background is null);
  auto contentAnchor = layers.content.components.anchor;
  assert(contentAnchor !is null);
  assert(contentAnchor.left.get() == 0.0f);
  assert(contentAnchor.top.get() == 0.0f);
  assert(contentAnchor.right.get() == 0.0f);
  assert(contentAnchor.bottom.get() == 0.0f);
  assert(layers.dialogLayer.name == "dialogLayer");
  assert(layers.popupMenuLayer.name == "popupMenuLayer");
  assert(layers.tooltipLayer.name == "tooltipLayer");
  assert(ui.getDialogLayer() is layers.dialogLayer);
  assert(ui.getPopupMenuLayer() is layers.popupMenuLayer);
  assert(ui.getTooltipLayer() is layers.tooltipLayer);
  assertFullWindowLayer!DialogLayerComponent(ui, layers.dialogLayer);
  assertFullWindowLayer!PopupMenuLayerComponent(ui, layers.popupMenuLayer);
  assert(layers.tooltipLayer.components.find!TooltipLayerComponent()
    !is null);
  verifyAllNamed(layers.root);
}

// Verifies UiLayersBuilder applies root, content and layer configuration.
unittest {
  import yguilib.widgets.layout_comp : FlexDirection;

  UiSystem ui = makeHeadlessUiSystem();
  const ColorF bg = ColorF(0.1f, 0.2f, 0.3f, 1.0f);

  UiLayersBuilder b;
  b.rootName("appRoot").rootRect(RectF(0, 0, 800, 600));
  b.content
    .name("appContent")
    .bgColor(bg)
    .configure((WidgetBuilder wb) {
      wb.flexColumn().gap(8.0f);
    });
  const backdropDown = ui.getEvents().register("test.backdropDown");
  b.dialog.name("modalHost").backdropMouseDownEvent(backdropDown);
  b.popupMenu.name("menuHost");
  b.tooltip.name("tipHost");
  UiLayers layers = b.build(ui);
  assert(layers.root.name == "appRoot");
  assert(layers.root.rect == RectF(0, 0, 800, 600));
  assert(layers.content.name == "appContent");
  assert(layers.content.rect == RectF(0, 0, 800, 600));
  assert(layers.content.components.background !is null);
  assert(layers.content.components.background.color == bg);
  assert(layers.content.components.flexContainer !is null);
  assert(layers.content.components.flexContainer.direction ==
    FlexDirection.column);
  assert(layers.content.components.flexContainer.gap == 8.0f);
  assert(layers.dialogLayer.name == "modalHost");
  assert(layers.dialogLayer.components.mouseEvent.mouseDown == backdropDown);
  assert(layers.popupMenuLayer.name == "menuHost");
  assert(layers.tooltipLayer.name == "tipHost");
  assert(ui.getDialogLayer() is layers.dialogLayer);
  assert(ui.getPopupMenuLayer() is layers.popupMenuLayer);
  assert(ui.getTooltipLayer() is layers.tooltipLayer);
}

// Verifies content stays anchored to root size on resize and below overlays.
unittest {
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.internal.layout_system : LayoutSystem;
  import yguilib.widgets.system : WidgetSystemContext;

  UiSystem ui = makeHeadlessUiSystem();
  UiLayersBuilder b;
  b.rootRect(RectF(0, 0, 640, 480));
  b.content.configure((WidgetBuilder wb) {
    wb.flexColumn();
  });
  UiLayers layers = b.build(ui);
  auto page = WidgetBuilder.make(ui)
    .parent(layers.content)
    .name("page")
    .rect(RectF(0, 0, 100, 50))
    .build();
  assert(layers.root.getChildren().length == 4);
  assert(layers.content.getChildren().length == 1);
  assert(layers.content.getChildren()[0] is page);

  layers.root.rect = RectF(0, 0, 1024, 768);
  auto collector = new VisibleWidgetsCollector();
  auto layout = new LayoutSystem();
  WidgetSystemContext ctx;
  ctx.root = layers.root;
  ctx.unclippedWidgets = collector.collectVisibleWithViewport(
    layers.root, 1024, 768, true
  );
  layout.layout(ctx);
  assert(layers.content.rect == RectF(0, 0, 1024, 768));
}
