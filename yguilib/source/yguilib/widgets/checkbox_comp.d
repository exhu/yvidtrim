/**
 * checkbox_comp.d - `CheckboxComponent` of a checkbox control. Processed by
 * `yguilib.widgets.internal.checkbox_system.CheckboxSystem` and painted by
 * `WidgetPainterSystem`; built by `yguilib.controls.checkbox.CheckboxBuilder`.
 */
module yguilib.widgets.checkbox_comp;

import std.typecons : Nullable;
import yguilib.commands.registry : CommandRegistry, CommandStateModel;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF;
import yguilib.style : CheckboxStyle;
import yguilib.widgets.widget : isEffectivelyEnabled, Widget, WidgetComponent,
  WidgetUpdateScope;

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
  /// Enabled state the current text colour was applied for.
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

  /// Applies enabled or disabled text colour to `w` when the enabled state
  /// differs from `appliedEnabled`. Returns true if synced.
  bool syncEnabled(Widget w) {
    assert(w !is null, "w must not be null");
    if (isEffectivelyEnabled(w) == appliedEnabled) {
      return false;
    }
    appliedEnabled = isEffectivelyEnabled(w);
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
      isEffectivelyEnabled(w) ? style.textColor : style.disabledTextColor;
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
