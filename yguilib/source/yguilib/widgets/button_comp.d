/**
 * button_comp.d - `ButtonComponent` of a plain push button and its trigger
 * and auto-repeat settings. Processed by
 * `yguilib.widgets.internal.button_system.ButtonSystem`; built by
 * `yguilib.controls.button.ButtonBuilder`.
 */
module yguilib.widgets.button_comp;

import std.typecons : Nullable;
import yguilib.commands.registry : CommandRegistry, CommandStateModel;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.style : ButtonStyle, WidgetColors;
import yguilib.timers : AnimationTimer, AnimationWrapMode;
import yguilib.widgets.widget : isEffectivelyEnabled, Widget, WidgetComponent,
  WidgetUpdateScope;
import yguilib.widgets.drawing_comp : applyColors;
import yguilib.widgets.layout_comp : Insets;

/// When a button sends its `actionEvent`.
enum ButtonTrigger { release, press }

/// Auto-repeat of the press-trigger action while a button is held.
struct ButtonRepeat {
  bool enabled = false;
  /// Delay before the first repeated event.
  uint delayMs = 400;
  /// Interval between subsequent repeated events.
  uint intervalMs = 80;
}

/// Component marking a widget as a push button handled by `ButtonSystem`.
final class ButtonComponent : WidgetComponent {
  ButtonStyle style;
  /// View event id sent on click; null disables the event.
  EventId actionEvent;
  /// Command fired on click (`CommandSource.button`) instead of
  /// `actionEvent`; null for none. Mutually exclusive with `actionEvent`.
  /// The button mirrors the command's enabled state.
  EventId command;
  /// Registry `command` belongs to; set together with `command`.
  CommandRegistry commandRegistry;
  /// Watches the state of `command`; null without a command.
  Nullable!(ModelTracker!CommandStateModel) commandTracker;
  /// Whether `actionEvent` is sent on release (default) or on press.
  ButtonTrigger trigger = ButtonTrigger.release;
  /// Auto-repeat of `actionEvent` while held (press trigger only).
  ButtonRepeat repeat;
  /// Enabled state the current colours were applied for.
  bool appliedEnabled = true;
  /// True when bound to a checkable command (tracks `checked` state).
  bool isCheckable = false;
  /// Current checked state for toggle/checkable buttons.
  bool isChecked = false;
  /// `isChecked` state the current colours were applied for.
  bool appliedChecked = false;
  /// True while the primary button is held and the pointer is over it.
  bool isPressed = false;
  /// Press animation progress in [0..1].
  float pressProgress = 0.0f;
  /// Normalized (duration 1.0) press timer; see module comment.
  AnimationTimer pressTimer;
  /// Padding of the unpressed button.
  Insets basePadding;
  /// Last applied whole-pixel caption sink.
  int appliedSink = 0;

  this() {
    pressTimer.start(1.0f, AnimationWrapMode.once);
    pressTimer.setPaused(true);
  }

  /// Makes the button fire `id` of `registry` (see `command`).
  void bindCommand(CommandRegistry registry, EventId id) {
    assert(registry !is null, "registry must not be null");
    assert(!id.isNull, "id must not be null");
    assert(actionEvent.isNull, "a button has either a command or an action");
    command = id;
    commandRegistry = registry;
    isCheckable = registry.isCheckable(id);
    commandTracker =
      ModelTracker!CommandStateModel(registry.getStateModel());
  }

  /// Returns the resting colours for enabled state `enabled`.
  WidgetColors restColors(bool enabled) const {
    if (!enabled) {
      return style.disabled;
    }
    return isChecked ? style.checked : style.normal;
  }

  /// Cancels the press, restores base padding and resting colours of `w`
  /// for its current enabled and `isChecked` state.
  void resetPress(Widget w) {
    assert(w !is null, "w must not be null");
    isPressed = false;
    pressTimer.stop();
    pressProgress = 0.0f;
    applySink(w, 0);
    appliedEnabled = isEffectivelyEnabled(w);
    appliedChecked = isChecked;
    applyColors(w, restColors(appliedEnabled));
  }

  /// Applies normal/disabled colours and cancels any press when
  /// the enabled state differs from `appliedEnabled`. Returns true if synced.
  bool syncEnabled(Widget w) {
    assert(w !is null, "w must not be null");
    if (isEffectivelyEnabled(w) == appliedEnabled) {
      return false;
    }
    resetPress(w);
    return true;
  }

  /// Applies checked/normal resting colours when `isChecked` differs from
  /// `appliedChecked` on an enabled button.
  void syncChecked(Widget w) {
    assert(w !is null, "w must not be null");
    if (isChecked == appliedChecked) {
      return;
    }
    appliedChecked = isChecked;
    if (!isEffectivelyEnabled(w)) {
      return;
    }
    const WidgetColors c = restColors(true);
    if (pressProgress == 0.0f) {
      applyColors(w, c);
    } else if (w.components.textLabel !is null &&
        w.components.textLabel.color != c.text) {
      w.components.textLabel.color = c.text;
      w.update(WidgetUpdateScope.visuals);
    }
  }

  /// Applies a caption sink of `sink` whole pixels to `w` when it changed.
  void applySink(Widget w, int sink) {
    assert(w !is null, "w must not be null");
    if (sink == appliedSink) {
      return;
    }
    appliedSink = sink;
    if (w.components.size is null) {
      return;
    }
    Insets p = basePadding;
    const float effectiveSink = sink > 0
      ? (cast(float) sink < basePadding.bottom
        ? cast(float) sink
        : basePadding.bottom)
      : 0.0f;
    p.top += effectiveSink;
    p.bottom -= effectiveSink;
    w.components.size.padding = p;
    w.update(WidgetUpdateScope.layout);
  }
}

/// Sets the resting (normal) colours of button `w` (must carry a
/// ButtonComponent). Applies them at once when enabled and idle;
/// a running press animation lerps from the new colours.
void applyButtonRestColors(Widget w, in WidgetColors c) {
  assert(w !is null, "w must not be null");
  auto comp = w.components.button;
  assert(comp !is null, "w must carry a ButtonComponent");
  comp.style.normal = c;
  if (!isEffectivelyEnabled(w)) {
    // Disabled colours stay; `syncEnabled` restores the new normal ones.
    return;
  }
  if (comp.pressProgress == 0.0f) {
    applyColors(w, c);
  } else {
    // Text is not animated; bg/border follow on the next press step.
    if (w.components.textLabel !is null &&
        w.components.textLabel.color != c.text) {
      w.components.textLabel.color = c.text;
      w.update(WidgetUpdateScope.visuals);
    }
  }
}
