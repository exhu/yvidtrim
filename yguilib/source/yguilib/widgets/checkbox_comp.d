/**
 * checkbox_comp.d - `CheckboxComponent` of a checkbox control and its visual
 * style. Processed by `yguilib.widgets.internal.checkbox_system.CheckboxSystem`
 * and painted by `WidgetPainterSystem`; built by
 * `yguilib.controls.checkbox.CheckboxBuilder`.
 */
module yguilib.widgets.checkbox_comp;

import std.typecons : Nullable;
import yguilib.commands.registry : CommandRegistry, CommandStateModel;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF;
import yguilib.widgets.widget : Widget, WidgetComponent, WidgetUpdateScope;
import yguilib.widgets.drawing_comp : defaultDisabledColors;
import yguilib.widgets.layout_comp : Insets;

/// Visual styling options of a `Checkbox`.
struct CheckboxStyle {
  /// Side length of the square checkbox box in logical pixels.
  float boxSize = 18.0f;
  /// Corner radius of the checkbox box in logical pixels.
  float boxRadius = 3.0f;
  /// Horizontal gap between the box and the caption in logical pixels.
  float boxGap = 8.0f;
  /// Border width of the checkbox box in logical pixels.
  float borderWidth = 1.5f;
  /// Caption font size in points.
  float fontSize = 13.0f;
  /// Outer padding of the checkbox widget.
  Insets padding = Insets(4.0f, 4.0f, 4.0f, 4.0f);

  /// Box fill colour when unchecked.
  ColorF boxBg = ColorF(0.14f, 0.16f, 0.21f, 1.0f);
  /// Box border colour when unchecked.
  ColorF boxBorder = ColorF(0.42f, 0.46f, 0.56f, 1.0f);
  /// Box fill colour while pressed.
  ColorF pressedBoxBg = ColorF(0.10f, 0.12f, 0.16f, 1.0f);
  /// Box fill colour when checked.
  ColorF checkedBoxBg = ColorF(0.16f, 0.44f, 0.62f, 1.0f);
  /// Box border colour when checked.
  ColorF checkedBoxBorder = ColorF(0.34f, 0.76f, 0.96f, 1.0f);
  /// Checkmark stroke colour when checked.
  ColorF checkColor = ColorF(1.0f, 1.0f, 1.0f, 1.0f);
  /// Caption text colour when enabled.
  ColorF textColor = ColorF(0.95f, 0.95f, 0.95f, 1.0f);

  /// Muted box fill colour when disabled.
  ColorF disabledBoxBg = defaultDisabledColors.bg;
  /// Muted box border colour when disabled.
  ColorF disabledBoxBorder = defaultDisabledColors.border;
  /// Muted checkmark colour when disabled.
  ColorF disabledCheckColor = defaultDisabledColors.text;
  /// Muted caption colour when disabled.
  ColorF disabledTextColor = defaultDisabledColors.text;
}

/// Built-in component marking a widget as a checkbox handled by
/// `CheckboxSystem` and painted by `WidgetPainterSystem`.
final class CheckboxComponent : WidgetComponent {
  CheckboxStyle style;
  /// Current checked state.
  bool checked = false;
  /// View event id sent on click/activation; null disables the event.
  /// Mutually exclusive with `command`.
  EventId actionEvent;
  /// Checkable command fired on click/activation (`CommandSource.button`)
  /// instead of `actionEvent`; null for none. Mutually exclusive with
  /// `actionEvent`. Mirrors the command's enabled and checked states.
  EventId command;
  /// Registry `command` belongs to; set together with `command`.
  CommandRegistry commandRegistry;
  /// Watches the state of `command`; null without a command.
  Nullable!(ModelTracker!CommandStateModel) commandTracker;
  /// `inputEnabled` state the current text colour was applied for.
  bool appliedEnabled = true;
  /// True while the primary button or activation key is held over it.
  bool isPressed = false;

  /// Makes the checkbox fire checkable command `id` of `registry`.
  void bindCommand(CommandRegistry registry, EventId id) {
    assert(registry !is null, "registry must not be null");
    assert(!id.isNull, "id must not be null");
    assert(actionEvent.isNull, "a checkbox has either a command or an action");
    assert(registry.isCheckable(id), "checkbox command must be checkable");
    command = id;
    commandRegistry = registry;
    commandTracker =
      ModelTracker!CommandStateModel(registry.getStateModel());
  }

  /// Applies enabled or disabled text colour to `w` when `w.inputEnabled`
  /// differs from `appliedEnabled`. Returns true if synced.
  bool syncEnabled(Widget w) {
    assert(w !is null, "w must not be null");
    if (w.inputEnabled == appliedEnabled) {
      return false;
    }
    appliedEnabled = w.inputEnabled;
    if (!appliedEnabled) {
      isPressed = false;
    }
    applyTextColor(w);
    return true;
  }

  /// Applies the appropriate enabled/disabled text colour to `w`.
  void applyTextColor(Widget w) {
    assert(w !is null, "w must not be null");
    if (w.components.textLabel is null) {
      return;
    }
    const ColorF col =
      w.inputEnabled ? style.textColor : style.disabledTextColor;
    if (w.components.textLabel.color != col) {
      w.components.textLabel.color = col;
      w.update(WidgetUpdateScope.visuals);
    }
  }
}

/// Sets the checked state of checkbox widget `w` (must carry a
/// `CheckboxComponent`) and marks it dirty when changed.
void setCheckboxChecked(Widget w, bool value) {
  assert(w !is null, "w must not be null");
  auto comp = w.components.checkbox;
  assert(comp !is null, "w must carry a CheckboxComponent");
  if (comp.checked == value) {
    return;
  }
  comp.checked = value;
  w.update(WidgetUpdateScope.visuals);
}

/// Returns the checked state of checkbox widget `w` (must carry a
/// `CheckboxComponent`).
bool getCheckboxChecked(const Widget w) {
  assert(w !is null, "w must not be null");
  const comp = w.components.checkbox;
  assert(comp !is null, "w must carry a CheckboxComponent");
  return comp.checked;
}
