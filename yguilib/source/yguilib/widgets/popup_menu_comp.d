/**
 * popup_menu_comp.d - Built-in popup menu style and the shared popup menu
 * layer marker component for `PopupMenuSystem`.
 */
module yguilib.widgets.popup_menu_comp;

import yguilib.events.app_event : AppEvent;
import yguilib.render.render_types : ColorF, PointF;
import yguilib.internal.serhelpers : SerIgnore;
import yguilib.widgets.widget : WidgetComponent;
import yguilib.widgets.drawing_comp : BoxShadow;
import yguilib.widgets.layout_comp : Insets;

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
  /// Width of the leading checkmark column when a menu has checkable items.
  float checkColumnWidth = 14.0f;
  /// Gap between the checkmark column and the item label.
  float checkGap = 6.0f;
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
  /// Drop shadow of the panel (alpha 0 disables it).
  BoxShadow shadow = BoxShadow(
    PointF(3.0f, 4.0f), 8.0f, ColorF(0, 0, 0, 0.45f)
  );
}

/**
 * Receiver of the keyboard, text and wheel events that `PopupMenuSystem`
 * captures (before focus keys, text edits and controllers) while a popup
 * menu is open; implemented by the open menu.
 */
interface PopupMenuInputSink {
  /// Handles a captured keyDown, keyUp, textInput, textEditing or
  /// mouseWheel event; the capture pass consumes it either way.
  void handleCapturedInput(in AppEvent ev);
}

/**
 * Marker component on the shared full-window popup menu layer
 * (registered under this component type, see `UiSystem.getPopupMenuLayer()`).
 * Every menu panel is a child of the layer; the layer's `SwitcherComponent`
 * tracks the one open panel, while this component holds its owner and
 * placement state for `PopupMenuSystem`.
 */
final class PopupMenuLayerComponent : WidgetComponent {
  /// Opaque owner of the active menu panel (the `PopupMenu` handle), or null
  /// when no menu is open.
  @SerIgnore Object activeOwner;
  /// Placement style of the open menu.
  PopupMenuStyle style;
  /// Window position passed to the last `PopupMenu.open`.
  PointF openPos;

  /// Forgets the open menu owner.
  void clearActive() {
    activeOwner = null;
  }
}

/// Built-in component on a popup menu row label reserving a leading checkmark
/// column (when `showColumn` is true) and painting a checkmark when `checked`.
final class PopupMenuCheckComponent : WidgetComponent {
  /// Reserves the leading checkmark column even when unchecked so labels align.
  bool showColumn = false;
  /// Draws the checkmark inside the column when true.
  bool checked = false;
  /// Width of the checkmark column in logical pixels.
  float columnWidth = 14.0f;
  /// Gap between the checkmark column and the label text.
  float gap = 6.0f;
  /// Stroke colour of the checkmark.
  ColorF color = ColorF(0.92f, 0.94f, 0.98f, 1.0f);
}
