/**
 * state_look_comp.d - `StateLook`: colours of a widget by its state (normal,
 * checked, pressed, disabled) with an animated press. Processed by
 * `yguilib.widgets.internal.state_look_system.StateLookSystem`.
 */
module yguilib.widgets.state_look_comp;

import std.math : round;
import yguilib.render.render_types : lerpColor, PointF;
import yguilib.style : ButtonStyle, WidgetColors;
import yguilib.timers : AnimationTimer, AnimationWrapMode;
import yguilib.widgets.drawing_comp : applyBgAndBorderColors, applyColors;
import yguilib.widgets.widget : isEffectivelyEnabled, Widget, WidgetComponent,
  WidgetUpdateScope;

/**
 * Colours the background, border and text of its widget by state:
 *
 * - disabled: the widget or an ancestor is disabled (`isEffectivelyEnabled`);
 * - pressed: the nearest `PressState` at or above the widget is pressed;
 * - checked: `isChecked`, set by the widget's owner.
 *
 * A press fades background and border to `ButtonStyle.pressed` and sinks the
 * contents (`Widget.contentOffset`); neither needs a layout.
 */
final class StateLook : WidgetComponent {
  /// Call `applyRestColors` to change `normal` on a live widget.
  ButtonStyle style;
  /// Shown on the next update or layout pass.
  bool isChecked = false;

  this() {
    pressTimer.start(1.0f, AnimationWrapMode.once);
    pressTimer.setPaused(true);
  }

  /// Returns the resting colours for enabled state `enabled`.
  WidgetColors restColors(bool enabled) const {
    if (!enabled) {
      return style.disabled;
    }
    return isChecked ? style.checked : style.normal;
  }

  /// Press animation progress in [0..1].
  float getPressProgress() const nothrow @safe @nogc {
    return pressProgress;
  }

package(yguilib):
  /// Enabled state the current colours were applied for.
  bool appliedEnabled = true;
  /// `isChecked` state the current colours were applied for.
  bool appliedChecked = false;
  /// Press state the animation runs towards.
  bool isPressed = false;

  /// Shows the resting colours of `w` for its current state at once, without
  /// a press.
  void reset(Widget w) {
    assert(w !is null, "w must not be null");
    isPressed = false;
    pressTimer.stop();
    pressProgress = 0.0f;
    applySink(w, 0);
    appliedEnabled = isEffectivelyEnabled(w);
    appliedChecked = isChecked;
    applyColors(w, restColors(appliedEnabled));
  }

  /// Resets `w` if its enabled state changed. Returns true if it did.
  bool syncEnabled(Widget w) {
    assert(w !is null, "w must not be null");
    if (isEffectivelyEnabled(w) == appliedEnabled) {
      return false;
    }
    reset(w);
    return true;
  }

  /// Applies the resting colours if `isChecked` changed on an enabled widget.
  void syncChecked(Widget w) {
    assert(w !is null, "w must not be null");
    if (isChecked == appliedChecked) {
      return;
    }
    appliedChecked = isChecked;
    showRestColors(w);
  }

  /// Applies the resting colours of an enabled `w`. During a press only the
  /// text changes at once: background and border follow with the animation.
  void showRestColors(Widget w) {
    assert(w !is null, "w must not be null");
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

  /// Advances the press animation of `w` by `dt` seconds; returns true while
  /// it is still running.
  bool step(Widget w, float dt) {
    assert(w !is null, "w must not be null");
    if (pressTimer.isAtTarget(isPressed)) {
      return false;
    }
    const float sec = isPressed ? style.pressInSec : style.pressOutSec;
    // The timer has duration 1.0; a non-positive `sec` settles at once.
    pressTimer.stepTowards(sec > 0.0f ? dt / sec : 1.0f, isPressed);
    pressProgress = pressTimer.getProgress();
    const WidgetColors rest = restColors(true);
    applyBgAndBorderColors(
      w,
      lerpColor(rest.bg, style.pressed.bg, pressProgress),
      lerpColor(rest.border, style.pressed.border, pressProgress)
    );
    applySink(w, cast(int) round(pressProgress * style.sinkPx));
    return !pressTimer.isAtTarget(isPressed);
  }

private:
  /// Runs over a duration of 1.0, see `step`.
  AnimationTimer pressTimer;
  float pressProgress = 0.0f;

  /// Moves the contents of `w` down by `sink` whole pixels, at most by its
  /// bottom padding.
  static void applySink(Widget w, int sink) {
    import std.algorithm.comparison : max, min;

    const float room = w.components.size is null
      ? 0.0f : max(0.0f, w.components.size.padding.bottom);
    const PointF offset = PointF(0.0f, min(cast(float) sink, room));
    if (w.contentOffset != offset) {
      w.contentOffset = offset;
      w.update(WidgetUpdateScope.visuals);
    }
  }
}

/// Sets the normal colours of `w` (must carry a `StateLook`) and shows them
/// at once when it is enabled and not pressed.
void applyRestColors(Widget w, in WidgetColors c) {
  assert(w !is null, "w must not be null");
  auto look = w.components.stateLook;
  assert(look !is null, "w must carry a StateLook");
  look.style.normal = c;
  look.showRestColors(w);
}
