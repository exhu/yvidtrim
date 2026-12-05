/**
 * ui_layers.d - Builders for the shared per-window layers identified by
 * their layer components: the modal dialog layer (`DialogLayerComponent`)
 * and the popup menu layer (`PopupMenuLayerComponent`).
 *
 * Each layer is a full-window widget (anchored to all four edges), hidden by
 * default and hittable (`handleInput`), so it consumes every click while
 * shown. Building a layer registers it with the `UiSystem`; retrieve it via
 * `UiSystem.dialogLayer()` / `UiSystem.popupMenuLayer()`. Build the layers
 * as the last children of the root widget so they draw and hit-test on top:
 * `...app content... | dialogLayer | popupMenuLayer | tooltipLayer`.
 *
 * `UiLayersBuilder` / `createUiLayers` build all three layers (including the
 * tooltip layer from `yguilib.controls.tooltip`) in that order. Apps that
 * build the layers before their content call `UiLayers.raiseToTop` once the
 * content exists.
 */
module yguilib.controls.ui_layers;

import yguilib.controls.common : orDefault;
import yguilib.controls.tooltip : TooltipLayerBuilder;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.dialog_layer_comp : DialogLayerComponent;
import yguilib.widget.layout_components : AlignItems, JustifyContent;
import yguilib.widget.popup_menu_comp : PopupMenuLayerComponent;

/// Default view event the dialog layer emits on a backdrop mouse-down.
enum defaultDialogLayerBackdropEvent = "dialogLayerBackdropDown";

/// Default view event the popup menu layer emits on a backdrop mouse-down.
enum defaultPopupMenuLayerBackdropEvent = "popupMenuLayerBackdropDown";

/// Default dialog backdrop colour: a semitransparent dim.
enum ColorF defaultDialogBackdropColor = ColorF(0.02f, 0.03f, 0.05f, 0.72f);

/// Default popup menu backdrop colour: fully transparent (no background).
enum ColorF defaultPopupMenuBackdropColor = ColorF(0.0f, 0.0f, 0.0f, 0.0f);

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
    widgetName = layerName;
    return this;
  }

  /// Sets the backdrop colour; a zero alpha adds no background.
  ref DialogLayerBuilder backdropColor(ColorF color) return {
    backdrop = color;
    return this;
  }

  /// Sets the view event name emitted on a backdrop mouse-down (default
  /// `defaultDialogLayerBackdropEvent`); empty emits none but the layer
  /// still consumes the click.
  ref DialogLayerBuilder backdropMouseDownEvent(string eventName) return {
    mouseDownEvent = eventName;
    return this;
  }

  /// Builds the hidden layer under `parent` (allowed to be null in headless
  /// tests) with an empty `DialogLayerComponent` stack and registers it with
  /// `ui`. Asserts that no other live dialog layer is registered.
  Widget build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    const string layerName = orDefault(widgetName, "dialogLayer");
    auto b = layerBuilder(ui, parent, layerName, backdrop, mouseDownEvent)
      .flexColumn()
      .justify(JustifyContent.center)
      .alignItems(AlignItems.center)
      // While visible, the layer is the focus scope and its only group.
      .focusModalRoot(true)
      .focusSkip(true)
      .focusGroupName(layerName)
      .dialogLayerComponent(new DialogLayerComponent());
    return finishLayer!DialogLayerComponent(ui, b);
  }

private:
  string widgetName = null;
  ColorF backdrop = defaultDialogBackdropColor;
  string mouseDownEvent = defaultDialogLayerBackdropEvent;
}

/// Fluent builder for the shared popup menu layer
/// (`PopupMenuLayerComponent`).
struct PopupMenuLayerBuilder {
  /// Sets the layer widget name (default `"popupMenuLayer"`).
  ref PopupMenuLayerBuilder name(string layerName) return {
    widgetName = layerName;
    return this;
  }

  /// Sets the backdrop colour; a zero alpha (the default) adds no
  /// background.
  ref PopupMenuLayerBuilder backdropColor(ColorF color) return {
    backdrop = color;
    return this;
  }

  /// Sets the view event name emitted on a backdrop mouse-down (default
  /// `defaultPopupMenuLayerBackdropEvent`); empty emits none but the layer
  /// still consumes the click.
  ref PopupMenuLayerBuilder backdropMouseDownEvent(string eventName) return {
    mouseDownEvent = eventName;
    return this;
  }

  /// Builds the hidden layer under `parent` (allowed to be null in headless
  /// tests) with a `PopupMenuLayerComponent` marker and registers it with
  /// `ui`. Asserts that no other live popup menu layer is registered.
  Widget build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    const string layerName = orDefault(widgetName, "popupMenuLayer");
    auto b = layerBuilder(ui, parent, layerName, backdrop, mouseDownEvent)
      .popupMenuLayerComponent(new PopupMenuLayerComponent());
    return finishLayer!PopupMenuLayerComponent(ui, b);
  }

private:
  string widgetName = null;
  ColorF backdrop = defaultPopupMenuBackdropColor;
  string mouseDownEvent = defaultPopupMenuLayerBackdropEvent;
}

/// The three shared per-window layers built by `UiLayersBuilder`.
struct UiLayers {
  /// Modal dialog layer (`DialogLayerComponent`).
  Widget dialogLayer;
  /// Popup menu layer (`PopupMenuLayerComponent`).
  Widget popupMenuLayer;
  /// Tooltip layer (`TooltipLayerComponent`).
  Widget tooltipLayer;

  /// Moves the layers (children of `root`) to the end of `root`'s children
  /// in the order `dialogLayer | popupMenuLayer | tooltipLayer`, so they
  /// draw and hit-test above content added after them.
  void raiseToTop(Widget root) {
    assert(root !is null, "root must not be null");
    moveToLastChild(root, dialogLayer);
    moveToLastChild(root, popupMenuLayer);
    moveToLastChild(root, tooltipLayer);
  }
}

/**
 * Builds and registers the dialog, popup menu and tooltip layers, in that
 * order, as children of a root widget. Configure each layer through its
 * builder field before calling `build`.
 */
struct UiLayersBuilder {
  /// Dialog layer configuration.
  DialogLayerBuilder dialog;
  /// Popup menu layer configuration.
  PopupMenuLayerBuilder popupMenu;
  /// Tooltip layer configuration.
  TooltipLayerBuilder tooltip;

  /// Builds the three layers under `root` (appended as its last children)
  /// and registers them with `ui`.
  UiLayers build(UiSystem ui, Widget root) {
    assert(ui !is null, "ui must not be null");
    assert(root !is null, "root must not be null");
    UiLayers layers;
    layers.dialogLayer = dialog.build(ui, root);
    layers.popupMenuLayer = popupMenu.build(ui, root);
    layers.tooltipLayer = tooltip.build(ui, root);
    return layers;
  }
}

/// Builds the default dialog, popup menu and tooltip layers under `root` and
/// registers them with `ui`.
UiLayers createUiLayers(UiSystem ui, Widget root) {
  UiLayersBuilder b;
  return b.build(ui, root);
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

/// Returns a builder for a hidden, hittable, full-window layer widget.
/// `parent` is allowed to be null; `eventName` is allowed to be empty.
WidgetBuilder layerBuilder(
  UiSystem ui,
  Widget parent,
  string layerName,
  ColorF backdrop,
  string eventName
) {
  auto b = WidgetBuilder.make(ui)
    .parent(parent)
    .name(layerName)
    .rect(RectF(0, 0, 0, 0))
    .visible(false)
    .autoSize()
    .anchorLeft(0.0f)
    .anchorTop(0.0f)
    .anchorRight(0.0f)
    .anchorBottom(0.0f)
    .handleInput(true);
  if (backdrop.a > 0.0f) {
    b.bg(backdrop);
  }
  if (eventName.length > 0) {
    b.onMouseDown(eventName);
  }
  return b;
}

/// Builds `b` and registers the layer with `ui` as the layer for its
/// component `C`, which `b` must set.
Widget finishLayer(C)(UiSystem ui, WidgetBuilder b) {
  Widget layer = b.build();
  ui.registerLayerWidget!C(layer);
  return layer;
}

/// Moves `child` (a child of `parent`) to the end of `parent`'s children,
/// so it draws and hit-tests above its siblings.
void moveToLastChild(Widget parent, Widget child) {
  assert(child !is null, "child must not be null");
  assert(child.parent is parent, "child must be a child of parent");
  parent.removeChild(child);
  parent.addChild(child);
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
  import yguilib.widget.layout_components : FlexDirection;

  UiSystem ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  assert(ui.dialogLayer() is null);

  auto layer = createDialogLayer(ui, root);
  assert(layer.parent is root);
  assert(layer.name == "dialogLayer");
  assert(ui.dialogLayer() is layer);
  assert(ui.layerWidgetFromType(typeid(DialogLayerComponent)) is layer);
  assert(ui.popupMenuLayer() is null);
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
  assert(layer.components.dialogLayer.top() is null);
  assert(layer.components.background !is null);
  assert(layer.components.background.color == defaultDialogBackdropColor);
  assert(layer.components.mouseEvent.mouseDown ==
    defaultDialogLayerBackdropEvent);
}

// Verifies the popup menu layer defaults: no backdrop, registered, hidden.
unittest {
  UiSystem ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);

  auto layer = createPopupMenuLayer(ui, root);
  assert(layer.name == "popupMenuLayer");
  assert(ui.popupMenuLayer() is layer);
  assert(ui.dialogLayer() is null);
  assertFullWindowLayer!PopupMenuLayerComponent(ui, layer);
  assert(layer.components.background is null);
  assert(layer.components.flexContainer is null);
  assert(layer.components.popupMenuLayer !is null);
  assert(layer.components.dialogLayer is null);
  assert(layer.components.popupMenuLayer.activePanel is null);
  assert(createDialogLayer(ui, root).components.popupMenuLayer is null);
  assert(layer.components.mouseEvent.mouseDown ==
    defaultPopupMenuLayerBackdropEvent);
}

// Verifies releasing a layer clears its registry entry and allows a new one.
unittest {
  UiSystem ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  auto dialogs = createDialogLayer(ui, root);
  auto menus = createPopupMenuLayer(ui, root);

  ui.releaseWidget(dialogs);
  assert(ui.dialogLayer() is null);
  assert(ui.popupMenuLayer() is menus);

  // Releasing an ancestor clears layers in its subtree.
  ui.releaseWidget(root);
  assert(ui.popupMenuLayer() is null);

  auto root2 = makeTestRoot(ui);
  auto dialogs2 = createDialogLayer(ui, root2);
  assert(ui.dialogLayer() is dialogs2);
}

// Verifies custom name, backdrop colour and event, and an empty event.
unittest {
  UiSystem ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  const ColorF dim = ColorF(0.0f, 0.0f, 0.0f, 0.5f);

  DialogLayerBuilder db;
  auto dialogs = db.name("modalHost")
    .backdropColor(ColorF(0.0f, 0.0f, 0.0f, 0.0f))
    .backdropMouseDownEvent("")
    .build(ui, root);
  assert(dialogs.name == "modalHost");
  assert(dialogs.components.focus.focusGroupName == "modalHost");
  assert(dialogs.components.background is null);
  assert(dialogs.components.mouseEvent is null);
  assert(dialogs.handleInput);
  assert(ui.dialogLayer() is dialogs);

  PopupMenuLayerBuilder pb;
  auto menus = pb.name("menuHost")
    .backdropColor(dim)
    .backdropMouseDownEvent("menuBackdropDown")
    .build(ui, root);
  assert(menus.name == "menuHost");
  assert(menus.components.background.color == dim);
  assert(menus.components.mouseEvent.mouseDown == "menuBackdropDown");
  assert(ui.popupMenuLayer() is menus);
}

// Verifies createUiLayers builds, orders and registers all three layers.
unittest {
  import yguilib.widget.tooltip_comp : TooltipLayerComponent;

  UiSystem ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  auto content = WidgetBuilder.make(ui).parent(root).name("content").build();

  UiLayers layers = createUiLayers(ui, root);
  assert(root.children.length == 4);
  assert(root.children[0] is content);
  assert(root.children[1] is layers.dialogLayer);
  assert(root.children[2] is layers.popupMenuLayer);
  assert(root.children[3] is layers.tooltipLayer);
  assert(layers.dialogLayer.name == "dialogLayer");
  assert(layers.popupMenuLayer.name == "popupMenuLayer");
  assert(layers.tooltipLayer.name == "tooltipLayer");
  assert(ui.dialogLayer() is layers.dialogLayer);
  assert(ui.popupMenuLayer() is layers.popupMenuLayer);
  assert(ui.tooltipLayer() is layers.tooltipLayer);
  assertFullWindowLayer!DialogLayerComponent(ui, layers.dialogLayer);
  assertFullWindowLayer!PopupMenuLayerComponent(ui, layers.popupMenuLayer);
  assert(layers.tooltipLayer.components.find!TooltipLayerComponent()
    !is null);
}

// Verifies UiLayersBuilder applies each layer's configuration.
unittest {
  UiSystem ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);

  UiLayersBuilder b;
  b.dialog.name("modalHost").backdropMouseDownEvent("backdropDown");
  b.popupMenu.name("menuHost");
  b.tooltip.name("tipHost");
  UiLayers layers = b.build(ui, root);
  assert(layers.dialogLayer.name == "modalHost");
  assert(layers.dialogLayer.components.mouseEvent.mouseDown ==
    "backdropDown");
  assert(layers.popupMenuLayer.name == "menuHost");
  assert(layers.tooltipLayer.name == "tipHost");
  assert(ui.dialogLayer() is layers.dialogLayer);
  assert(ui.popupMenuLayer() is layers.popupMenuLayer);
  assert(ui.tooltipLayer() is layers.tooltipLayer);
}

// Verifies raiseToTop moves layers above content added after them.
unittest {
  UiSystem ui = makeHeadlessUiSystem();
  auto root = makeTestRoot(ui);
  UiLayers layers = createUiLayers(ui, root);
  auto pageA = WidgetBuilder.make(ui).parent(root).name("pageA").build();
  auto pageB = WidgetBuilder.make(ui).parent(root).name("pageB").build();
  assert(root.children[$ - 1] is pageB);

  layers.raiseToTop(root);
  assert(root.children.length == 5);
  assert(root.children[0] is pageA);
  assert(root.children[1] is pageB);
  assert(root.children[2] is layers.dialogLayer);
  assert(root.children[3] is layers.popupMenuLayer);
  assert(root.children[4] is layers.tooltipLayer);
  // Reordering keeps the registrations.
  assert(ui.dialogLayer() is layers.dialogLayer);
  assert(ui.popupMenuLayer() is layers.popupMenuLayer);
  assert(ui.tooltipLayer() is layers.tooltipLayer);

  // Raising again is idempotent.
  layers.raiseToTop(root);
  assert(root.children[2] is layers.dialogLayer);
  assert(root.children[4] is layers.tooltipLayer);
}
