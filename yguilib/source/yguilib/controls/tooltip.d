/**
 * tooltip.d - Fluent builder and helper for the topmost tooltip overlay
 * layer. The `Tooltip`/`TooltipLayerComponent` components live in
 * `yguilib.widgets.tooltip_comp`; the built-in `TooltipSystem` drives them.
 */
module yguilib.controls.tooltip;

import yguilib.controls.internal.common : orDefault;
import yguilib.render.render_types : RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : Border, TextLabel;
import yguilib.style : TooltipStyle;
import yguilib.widgets.tooltip_comp : TooltipLayerComponent, TooltipTiming;

/// Fluent builder for creating a topmost tooltip layer and its popup child.
struct TooltipLayerBuilder {
  /// Sets the layer widget name (popup child is named `<name>Popup`).
  ref TooltipLayerBuilder name(string layerName) return {
    widgetName = layerName;
    return this;
  }

  /// Sets the tooltip popup visual style.
  ref TooltipLayerBuilder style(in TooltipStyle tooltipStyle) return {
    config = tooltipStyle;
    return this;
  }

  /// Sets the layer's dwell delay and fade timing (read by `TooltipSystem`).
  ref TooltipLayerBuilder timing(in TooltipTiming tooltipTiming) return {
    fTiming = tooltipTiming;
    return this;
  }

  /// Builds the transparent pass-through tooltip layer and hidden popup child
  /// and registers the layer with `ui` (retrieve it via
  /// `UiSystem.getTooltipLayer()`). Asserts that no other live tooltip layer is
  /// registered. `parent` is allowed to be null in headless unit tests.
  Widget build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    const string layerName = orDefault(widgetName, "tooltipLayer");

    auto layer = WidgetBuilder.make(ui)
      .parent(parent)
      .name(layerName)
      .rect(RectF(0, 0, 0, 0))
      .visible(true)
      .autoSize()
      .anchorLeft(0.0f)
      .anchorTop(0.0f)
      .anchorRight(0.0f)
      .anchorBottom(0.0f)
      .build();

    auto popup = buildPopupWidget(ui, layer, layerName ~ "Popup");
    auto layerComp = new TooltipLayerComponent(popup);
    layerComp.style = config;
    layerComp.timing = fTiming;
    layer.components.tooltipLayer = layerComp;
    ui.registerLayerWidget!TooltipLayerComponent(layer);
    return layer;
  }

private:
  TooltipStyle config;
  TooltipTiming fTiming;
  string widgetName = null;

  Widget buildPopupWidget(UiSystem ui, Widget layer, string popupName) {
    auto b = WidgetBuilder.make(ui)
      .parent(layer)
      .name(popupName)
      .rect(RectF(0, 0, 0, 0))
      .visible(false)
      .autoSize()
      .padding(config.padding)
      .maxWidth(config.maxWidth)
      .maxHeight(config.maxHeight);

    if (config.cornerRadius > 0.0f) {
      b.roundBg(config.colors.bg).bgRadius(config.cornerRadius);
    } else {
      b.bg(config.colors.bg);
    }
    // Full-opacity shadow; `TooltipSystem` scales it with the popup fade.
    b.boxShadow(
      config.shadow.offset, config.shadow.blur, config.shadow.color
    );

    if (config.borderWidth > 0.0f) {
      b.border(config.colors.border)
        .borderWidth(config.borderWidth)
        .borderStyle(
          config.cornerRadius > 0.0f ? Border.Style.round : Border.Style.rect
        )
        .borderRadius(config.cornerRadius);
    }

    b.text("")
      .textColor(config.colors.text)
      .fontSize(config.fontSize)
      .textAlign(TextLabel.Alignment.left)
      .multiline(true)
      .ellipsis(true);

    return b.build();
  }
}

/// Convenience helper creating a tooltip layer widget.
/// `parent` and `name` are allowed to be null.
Widget createTooltipLayer(
  UiSystem ui,
  Widget parent,
  in TooltipStyle style,
  string name
) {
  assert(ui !is null, "ui must not be null");
  TooltipLayerBuilder b;
  b.style(style);
  if (name.length > 0) {
    b.name(name);
  }
  return b.build(ui, parent);
}

// Test 1: TooltipLayerBuilder structure and component configuration.
unittest {
  import yguilib.widgets.test_fixture : verifyAllNamed;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.drawing_comp : Background;

  auto ui = new UiSystemImpl(null);
  auto root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 800, 600))
    .build();

  TooltipLayerBuilder builder;
  auto layer = builder.name("appTooltipLayer").build(ui, root);

  assert(layer !is null);
  assert(layer.getParent() is root);
  assert(layer.name == "appTooltipLayer");
  assert(layer.visible);
  assert(!layer.handleInput);
  assert(layer.components.background is null);
  assert(layer.components.border is null);
  assert(layer.components.anchor !is null);
  assert(layer.components.size !is null);
  assert(layer.components.tooltipLayer !is null);

  auto layerComp = layer.components.tooltipLayer;
  assert(layerComp !is null);
  auto popup = layerComp.popupWidget;
  assert(popup !is null);
  assert(popup.getParent() is layer);
  assert(popup.name == "appTooltipLayerPopup");
  assert(!popup.visible);
  assert(!popup.handleInput);
  assert(popup.components.background !is null);
  assert(popup.components.background.style == Background.Style.round);
  assert(popup.components.border !is null);
  assert(popup.components.border.style == Border.Style.round);
  assert(popup.components.textLabel !is null);
  assert(popup.components.textLabel.multiline);
  assert(popup.components.textLabel.overflowEllipsis);
  assert(popup.components.textLabel.alignment == TextLabel.Alignment.left);
  verifyAllNamed(layer);

  // Also test createTooltipLayer with null parent and default fallback name.
  // A ui holds a single live tooltip layer, so use a separate one.
  auto standaloneUi = new UiSystemImpl(null);
  auto standalone =
    createTooltipLayer(standaloneUi, null, TooltipStyle.init, null);
  assert(standalone.name == "tooltipLayer");
  assert(standaloneUi.getTooltipLayer() is standalone);
  verifyAllNamed(standalone);
}

// Test 2: TooltipLayerBuilder.timing is stored on the layer component.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto plainUi = new UiSystemImpl(null);
  TooltipLayerBuilder defaults;
  auto plain = defaults.build(plainUi, null);
  assert(plain.components.tooltipLayer.timing == TooltipTiming.init);

  TooltipTiming fast;
  fast.showDelayMs = 50;
  fast.fadeInDuration = 0.0f;
  auto fastUi = new UiSystemImpl(null);
  TooltipLayerBuilder builder;
  auto layer = builder.name("fastTips").timing(fast).build(fastUi, null);
  assert(layer.components.tooltipLayer.timing == fast);
}

// Test 3: building the tooltip layer registers it as `ui.getTooltipLayer()`
// until it is released.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  UiSystem ui = new UiSystemImpl(null);
  auto root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 800, 600))
    .build();
  assert(ui.getTooltipLayer() is null);

  auto layer = createTooltipLayer(ui, root, TooltipStyle.init, null);
  assert(ui.getTooltipLayer() is layer);
  assert(ui.layerWidget!TooltipLayerComponent() is layer);
  assert(ui.getDialogLayer() is null);
  assert(ui.getPopupMenuLayer() is null);

  ui.releaseWidget(layer);
  assert(ui.getTooltipLayer() is null);

  auto again = createTooltipLayer(ui, root, TooltipStyle.init, "tips");
  assert(ui.getTooltipLayer() is again);
}
