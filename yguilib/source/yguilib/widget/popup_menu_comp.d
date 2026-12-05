/**
 * popup_menu_comp.d - Built-in popup menu style and layer marker component
 * for `PopupMenuSystem`.
 */
module yguilib.widget.popup_menu_comp;

import yguilib.render.render_types : ColorF, PointF;
import yguilib.serhelpers : SerIgnore;
import yguilib.widget : Widget;
import yguilib.widget.component : WidgetComponent;
import yguilib.widget.layout_components : Insets;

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
  @SerIgnore Widget panel;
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
