/**
 * ui_layers.d - Builders for the shared per-window layers identified by
 * `WidgetUiRole`: the modal dialog layer and the popup menu layer.
 *
 * Each layer is a full-window widget (anchored to all four edges), hidden by
 * default and hittable (`handleInput`), so it consumes every click while
 * shown. Building a layer registers it with the `UiSystem`; retrieve it via
 * `UiSystem.dialogLayer()` / `UiSystem.popupMenuLayer()`. Build the layers
 * as the last children of the root widget so they draw and hit-test on top:
 * `...app content... | dialogLayer | popupMenuLayer | tooltipLayer`.
 */
module yguilib.controls.ui_layers;

import yguilib.controls.common : orDefault;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget, WidgetUiRole;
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
 * (`WidgetUiRole.dialogLayer`): a column flex container centring its dialogs on both axes, acting as the
 * focus modal root (and the focus group named after the layer) while shown.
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
    return finishLayer(ui, b, WidgetUiRole.dialogLayer);
  }

private:
  string widgetName = null;
  ColorF backdrop = defaultDialogBackdropColor;
  string mouseDownEvent = defaultDialogLayerBackdropEvent;
}

/// Fluent builder for the shared popup menu layer
/// (`WidgetUiRole.popupMenuLayer`).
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
    return finishLayer(ui, b, WidgetUiRole.popupMenuLayer);
  }

private:
  string widgetName = null;
  ColorF backdrop = defaultPopupMenuBackdropColor;
  string mouseDownEvent = defaultPopupMenuLayerBackdropEvent;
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

/// Builds `b`, assigns `role` and registers the layer with `ui`.
Widget finishLayer(UiSystem ui, WidgetBuilder b, WidgetUiRole role) {
  Widget layer = b.build();
  layer.role = role;
  ui.registerLayerWidget(layer);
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

  void assertFullWindowLayer(Widget layer, WidgetUiRole role) {
    assert(layer.role == role);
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
  assert(ui.layerWidget(WidgetUiRole.dialogLayer) is layer);
  assert(ui.popupMenuLayer() is null);
  assertFullWindowLayer(layer, WidgetUiRole.dialogLayer);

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
  assertFullWindowLayer(layer, WidgetUiRole.popupMenuLayer);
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
