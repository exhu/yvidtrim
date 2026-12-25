/**
 * state_look_comp.d - `StateLook`: colours of a widget by its state (normal,
 * hovered, checked, pressed, disabled) with animated hover and press.
 * Processed by
 * `yguilib.widgets.internal.state_look_system.StateLookSystem`.
 */
module yguilib.widgets.state_look_comp;

import std.math : round;
import yguilib.render.render_types : lerpColor, PointF;
import yguilib.style : ButtonStyle, WidgetColors;
import yguilib.theme : isThemeColorArg, ThemeColor, ThemePalette;
import yguilib.timers : AnimationTimer, AnimationWrapMode;
import yguilib.widgets.drawing_comp : applyColors, applyRelief;
import yguilib.widgets.widget : isEffectivelyEnabled, Widget, WidgetComponent,
  WidgetUpdateScope;

/**
 * Colours the background, border and text of its widget by state:
 *
 * - disabled: the widget or an ancestor is disabled (`isEffectivelyEnabled`);
 * - pressed: the nearest `PressState` at or above the widget is pressed;
 * - hovered: the nearest `HoverState` at or above the widget is hovered; not
 *   shown while checked, because it would hide that state;
 * - checked: `isChecked`, set by the widget's owner;
 * - focused: the nearest `Focus` at or above the widget has visible focus;
 *   only with `ButtonStyle.focused` set, and not shown while checked.
 *
 * Hover fades the colours to `ButtonStyle.hovered`, a press to
 * `ButtonStyle.pressed`. The text fades, too, so that it stays readable when a
 * coloured button turns into a neutral one. The relief of the background
 * (`Background.relief`) follows the state and the press in the same way. A
 * press also sinks the contents (`Widget.contentOffset`); none of this needs a
 * layout.
 */
final class StateLook : WidgetComponent {
  /// Call `applyRestColors` to change `normal` on a live widget.
  ButtonStyle style;
  /// Shown on the next update or layout pass.
  bool isChecked = false;

  this() {
    pressTimer.start(1.0f, AnimationWrapMode.once);
    pressTimer.setPaused(true);
    hoverTimer.start(1.0f, AnimationWrapMode.once);
    hoverTimer.setPaused(true);
  }

  /// Returns the resting colours for enabled state `enabled`.
  WidgetColors restColors(bool enabled) const {
    if (!enabled) {
      return style.disabled;
    }
    if (isChecked) {
      return style.checked;
    }
    return isFocused ? style.focused.get(style.normal) : style.normal;
  }

  /// Returns the resting `Background.relief` for enabled state `enabled`.
  float restRelief(bool enabled) const nothrow @safe @nogc {
    if (!enabled) {
      return style.disabledRelief;
    }
    return isChecked ? style.checkedRelief : style.relief;
  }

  /// Press animation progress in [0..1].
  float getPressProgress() const nothrow @safe @nogc {
    return pressProgress;
  }

  /// Hover animation progress in [0..1].
  float getHoverProgress() const nothrow @safe @nogc {
    return hoverProgress;
  }

package(yguilib):
  /// Enabled state the current colours were applied for.
  bool appliedEnabled = true;
  /// `isChecked` state the current colours were applied for.
  bool appliedChecked = false;
  /// Visible focus state the current colours were applied for.
  bool isFocused = false;
  /// Press state the animation runs towards.
  bool isPressed = false;
  /// Hover state the animation runs towards.
  bool isHovered = false;
  /// The hover animation must reach `hoverPulsePeak` before it may run back.
  bool isPulsePending = false;

  enum float hoverPulsePeak = 0.75f;

  /// Shows the resting colours of `w` for its current state at once, without
  /// a press, hover or focus.
  void reset(Widget w) {
    assert(w !is null, "w must not be null");
    isFocused = false;
    isPressed = false;
    pressTimer.stop();
    pressProgress = 0.0f;
    isHovered = false;
    isPulsePending = false;
    hoverTimer.stop();
    hoverProgress = 0.0f;
    applySink(w, 0);
    appliedEnabled = isEffectivelyEnabled(w);
    appliedChecked = isChecked;
    applyColors(w, restColors(appliedEnabled));
    applyRelief(w, restRelief(appliedEnabled));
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

  /// Applies the resting colours if the visible focus of an enabled widget
  /// changed to `focused`.
  void syncFocused(Widget w, bool focused) {
    assert(w !is null, "w must not be null");
    if (focused == isFocused) {
      return;
    }
    isFocused = focused;
    showRestColors(w);
  }

  /// Applies the resting colours of an enabled `w`. During a press or hover
  /// they follow with the animation.
  void showRestColors(Widget w) {
    assert(w !is null, "w must not be null");
    if (isAtRest() && isEffectivelyEnabled(w)) {
      applyColors(w, restColors(true));
      applyRelief(w, restRelief(true));
    }
  }

  /// Returns true if neither a press nor a hover shows.
  bool isAtRest() const nothrow @safe @nogc {
    return pressProgress == 0.0f && hoverProgress == 0.0f;
  }

  /// Advances the animations of `w` by `dt` seconds; returns true while one
  /// is still running. Fades mix the colors of `palette`.
  bool step(Widget w, float dt, const ref ThemePalette palette) {
    assert(w !is null, "w must not be null");
    if (!isAnimating()) {
      return false;
    }
    stepTimer(
      pressTimer, dt, isPressed ? style.pressInSec : style.pressOutSec,
      isPressed
    );
    pressProgress = pressTimer.getProgress();
    const bool hoverIn = isHoverForward();
    stepTimer(
      hoverTimer, dt, hoverIn ? style.hoverInSec : style.hoverOutSec, hoverIn
    );
    hoverProgress = hoverTimer.getProgress();
    if (hoverProgress >= hoverPulsePeak) {
      isPulsePending = false;
    }
    showAnimatedColors(w, palette);
    applySink(w, cast(int) round(pressProgress * style.sinkPx));
    return isAnimating();
  }

  /// Applies the colours of an enabled `w` for the current progress of the
  /// animations. Fades mix the colors of `palette`.
  void showAnimatedColors(Widget w, const ref ThemePalette palette) {
    assert(w !is null, "w must not be null");
    const WidgetColors rest = restColors(true);
    WidgetColors c;
    static foreach (i; 0 .. WidgetColors.tupleof.length) {
      c.tupleof[i] = mixColors(
        mixColors(
          rest.tupleof[i], style.hovered.tupleof[i], hoverProgress, palette
        ),
        style.pressed.tupleof[i],
        pressProgress,
        palette
      );
    }
    applyColors(w, c);
    const float relief = restRelief(true);
    applyRelief(
      w, relief + (style.pressedRelief - relief) * pressProgress
    );
  }

private:
  /// Runs over a duration of 1.0, see `step`.
  AnimationTimer pressTimer;
  float pressProgress = 0.0f;
  /// Runs over a duration of 1.0, see `step`.
  AnimationTimer hoverTimer;
  float hoverProgress = 0.0f;

  bool isHoverForward() const nothrow @safe {
    return isHovered || isPulsePending;
  }

  bool isAnimating() const nothrow @safe {
    return isPulsePending || !pressTimer.isAtTarget(isPressed) ||
      !hoverTimer.isAtTarget(isHoverForward());
  }

  /// Advances `timer` (duration 1.0) by `dt` seconds of an animation taking
  /// `sec` seconds; a non-positive `sec` settles at once.
  static void stepTimer(
    ref AnimationTimer timer,
    float dt,
    float sec,
    bool forward
  ) {
    timer.stepTowards(sec > 0.0f ? dt / sec : 1.0f, forward);
  }

  /// Mixes `a` and `b`. At both ends the color itself is returned, so that it
  /// follows a theme switch; in between a fixed color of `palette`.
  static ThemeColor mixColors(
    in ThemeColor a, in ThemeColor b, float t, const ref ThemePalette palette
  ) nothrow @safe @nogc {
    if (t <= 0.0f) {
      return a;
    }
    if (t >= 1.0f) {
      return b;
    }
    return ThemeColor(lerpColor(a.resolve(palette), b.resolve(palette), t));
  }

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
/// at once when it is enabled and neither pressed nor hovered.
void applyRestColors(Widget w, in WidgetColors c) {
  assert(w !is null, "w must not be null");
  auto look = w.components.stateLook;
  assert(look !is null, "w must carry a StateLook");
  look.style.normal = c;
  look.showRestColors(w);
}

/// Sets the hovered background of `w` (must carry a `StateLook`) and shows it
/// at once as far as `w` is hovered. For effects that animate the colour.
/// `palette` is the current one (`WidgetSystemContext.getPalette`).
void applyHoverBg(C)(Widget w, C color, const ref ThemePalette palette)
if (isThemeColorArg!C) {
  assert(w !is null, "w must not be null");
  auto look = w.components.stateLook;
  assert(look !is null, "w must carry a StateLook");
  look.style.hovered.bg = color;
  if (look.getHoverProgress() > 0.0f && isEffectivelyEnabled(w)) {
    look.showAnimatedColors(w, palette);
  }
}
