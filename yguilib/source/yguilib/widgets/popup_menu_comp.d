/**
 * popup_menu_comp.d - The shared popup menu layer marker component and row
 * checkmark component for `PopupMenuSystem`.
 */
module yguilib.widgets.popup_menu_comp;

import yguilib.events.app_event : AppEvent;
import yguilib.render.render_types : ColorF, PointF;
import yguilib.internal.serhelpers : SerIgnore;
import yguilib.style : PopupMenuStyle;
import yguilib.widgets.widget : WidgetComponent;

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
  float columnWidth = PopupMenuStyle.init.checkColumnWidth;
  /// Gap between the checkmark column and the label text.
  float gap = PopupMenuStyle.init.checkGap;
  /// Stroke colour of the checkmark.
  ColorF color = PopupMenuStyle.init.text;
}
