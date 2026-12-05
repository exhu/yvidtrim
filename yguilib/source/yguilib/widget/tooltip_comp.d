/**
 * tooltip_comp.d - Built-in tooltip components: per-widget `Tooltip` hint
 * text and the topmost tooltip overlay layer's `TooltipLayerComponent`
 * (style and timing), driven by `TooltipSystem`.
 */
module yguilib.widget.tooltip_comp;

import yguilib.common : WidgetColors;
import yguilib.render.render_types : ColorF, PointF;
import yguilib.serhelpers : SerIgnore;
import yguilib.widget : Widget;
import yguilib.widget.component : WidgetComponent;
import yguilib.widget.drawing_components : BoxShadow;
import yguilib.widget.layout_components : Insets;

/// Component attached to a Widget to declare tooltip hint text.
final class Tooltip : WidgetComponent {
  /// Explicit tooltip text; when null or empty, falls back to owner's
  /// `TextLabel.caption`.
  string text;
  /// Enables or disables tooltip display for the owning widget.
  bool enabled = true;
  /// When true, resolves text only if the owner's `TextLabel` was truncated.
  bool onlyWhenTruncated = false;

  /// Constructs an enabled Tooltip with caption fallback.
  this() nothrow @safe {
  }

  /// Creates an enabled Tooltip with explicit `hintText`.
  /// `hintText` is allowed to be null or empty (falls back to caption).
  static Tooltip withText(string hintText) nothrow @safe {
    auto comp = new Tooltip();
    comp.text = hintText;
    return comp;
  }

  /// Creates a Tooltip showing `hintText` only when the owner's
  /// `TextLabel` is truncated. `hintText` is allowed to be null or empty.
  static Tooltip whenTruncated(string hintText) nothrow @safe {
    auto comp = new Tooltip();
    comp.text = hintText;
    comp.onlyWhenTruncated = true;
    return comp;
  }

  /// Creates a Tooltip falling back to caption only when the owner's
  /// `TextLabel` is truncated.
  static Tooltip captionWhenTruncated() nothrow @safe {
    auto comp = new Tooltip();
    comp.onlyWhenTruncated = true;
    return comp;
  }

  /// Resolves the display text for `owner`. `owner` is allowed to be null.
  string resolveText(const Widget owner) const nothrow @safe {
    if (!enabled) {
      return "";
    }
    if (onlyWhenTruncated) {
      if (owner is null || owner.components.textLabel is null ||
          !owner.components.textLabel.truncated()) {
        return "";
      }
    }
    if (text.length > 0) {
      return text;
    }
    if (owner !is null && owner.components.textLabel !is null) {
      return owner.components.textLabel.caption;
    }
    return "";
  }
}

/// Visual styling and positioning options for a tooltip popup layer.
struct TooltipStyle {
  WidgetColors colors = WidgetColors(
    ColorF(0.10f, 0.12f, 0.16f, 0.94f),
    ColorF(0.36f, 0.42f, 0.54f, 0.96f),
    ColorF(0.95f, 0.96f, 0.98f, 1.0f)
  );
  float cornerRadius = 5.0f;
  float borderWidth = 1.0f;
  float fontSize = 12.0f;
  Insets padding = Insets.vh(6.0f, 10.0f);
  float maxWidth = 360.0f;
  float maxHeight = float.infinity;
  float edgeMargin = 8.0f;
  float flipGap = 8.0f;
  PointF cursorOffset = PointF(12.0f, 18.0f);
  /// Drop shadow at full opacity (fades with the popup; alpha 0 disables).
  BoxShadow shadow = BoxShadow(
    PointF(2.0f, 3.0f), 6.0f, ColorF(0, 0, 0, 0.4f)
  );
}

/// Timing and pointer-dwell parameters for `TooltipSystem`.
struct TooltipTiming {
  uint showDelayMs = 450;
  float fadeInDuration = 0.12f;
  float fadeOutDuration = 0.22f;
  float moveResetThreshold = 3.0f;
}

/// Marker component attached to the topmost tooltip overlay layer widget.
final class TooltipLayerComponent : WidgetComponent {
  /// Popup child of the layer (serialized with the layer's children).
  @SerIgnore Widget popupWidget;
  TooltipStyle style;
  /// Layer-level dwell delay and fade timing read by `TooltipSystem`.
  TooltipTiming timing;

  @disable this();

  /// Constructs a `TooltipLayerComponent` bound to `popupWidget`.
  this(Widget popupWidget) {
    assert(popupWidget !is null, "popupWidget must not be null");
    this.popupWidget = popupWidget;
  }

  invariant {
    assert(popupWidget !is null);
  }
}

////// TESTS /////

// Tooltip.resolveText explicit text, caption fallback, disabled.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widget.builder : WidgetBuilder;

  auto ui = new UiSystemImpl(null);
  auto w = WidgetBuilder.make(ui)
    .name("btn")
    .text("Caption Fallback")
    .build();

  auto explicit = Tooltip.withText("Explicit Hint");
  assert(explicit.resolveText(w) == "Explicit Hint");

  auto fallback = new Tooltip();
  assert(fallback.resolveText(w) == "Caption Fallback");
  assert(fallback.resolveText(null) == "");

  explicit.enabled = false;
  assert(explicit.resolveText(w) == "");
}

// Tooltip.onlyWhenTruncated with fitting and truncated labels.
unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.render : Renderer;
  import yguilib.widget.builder : WidgetBuilder;
  import yguilib.widget.drawing_components : TextLabel;
  import yguilib.widget.internal.text_label_cache : layoutLines,
    TextLayoutKey;
  import yguilib.window : Window;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_tooltip_truncated");
  win.create();
  scope(exit) win.destroy();

  auto r = new Renderer(320, 240, 1.0f);
  scope(exit) r.destroy();

  auto font = r.defaultFont();
  assert(font !is null);

  auto ui = new UiSystemImpl(null);
  const string caption = "Long caption that overflows narrow label";
  const float fullW = r.measureTextWithFont(caption, font).x;

  auto wFit = WidgetBuilder.make(ui)
    .name("fit")
    .text(caption)
    .build();
  auto wTrunc = WidgetBuilder.make(ui)
    .name("trunc")
    .text(caption)
    .build();
  auto wNoLabel = WidgetBuilder.make(ui)
    .name("noLabel")
    .build();

  auto explicitTrunc = Tooltip.whenTruncated("Full Info");
  auto captionTrunc = Tooltip.captionWhenTruncated();

  // Before layout, truncated() is false.
  assert(explicitTrunc.resolveText(wFit) == "");
  assert(captionTrunc.resolveText(wFit) == "");
  assert(explicitTrunc.resolveText(null) == "");
  assert(explicitTrunc.resolveText(wNoLabel) == "");

  TextLayoutKey keyFit;
  keyFit.withSize(fullW + 20.0f, 100.0f)
    .withCaption(caption)
    .withFont(font)
    .withMultiline(false)
    .withEllipsis(true)
    .withAlignment(TextLabel.Alignment.left);
  layoutLines(wFit.components.textLabel.layoutCache, r, font, keyFit);
  assert(!wFit.components.textLabel.truncated());
  assert(explicitTrunc.resolveText(wFit) == "");
  assert(captionTrunc.resolveText(wFit) == "");

  TextLayoutKey keyTrunc;
  keyTrunc.withSize(fullW * 0.5f, 100.0f)
    .withCaption(caption)
    .withFont(font)
    .withMultiline(false)
    .withEllipsis(true)
    .withAlignment(TextLabel.Alignment.left);
  layoutLines(wTrunc.components.textLabel.layoutCache, r, font, keyTrunc);
  assert(wTrunc.components.textLabel.truncated());
  assert(explicitTrunc.resolveText(wTrunc) == "Full Info");
  assert(captionTrunc.resolveText(wTrunc) == caption);
}
