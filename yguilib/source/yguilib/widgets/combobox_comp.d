/**
 * combobox_comp.d - Component of `yguilib.controls.combobox` buttons, read by
 * layout to size them and by `WidgetPainterSystem` to draw the chevron.
 */
module yguilib.widgets.combobox_comp;

import yguilib.style : ComboBoxArrowStyle;
import yguilib.widgets.widget : WidgetComponent;

/// Every caption a combobox button can show. An auto-width combobox is sized
/// to the widest of them, so selecting an item does not resize it.
final class ComboBoxComponent : WidgetComponent {
  /// Possible button captions, measured with the widget's `TextLabel` font.
  string[] captions;
  ComboBoxArrowStyle arrow;
}
