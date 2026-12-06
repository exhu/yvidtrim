/**
 * button.d - Plain push button control (component + WidgetSystem).
 *
 * DESIGN
 * ------
 * A button is a single widget (background, border, text label) with an
 * attached `ButtonComponent`. `ButtonSystem` processes every visible widget
 * carrying the component; no per-button registration is needed.
 *
 * - No hover visuals: plain pointer motion without a held press is ignored
 *   and never starts a timer.
 * - Press animation: while pressed, background and border fade from
 *   `ButtonStyle.normal` to `ButtonStyle.pressed` and the caption sinks by
 *   up to `ButtonStyle.sinkPx` whole pixels (top padding grows, bottom
 *   padding shrinks). The fade-in lasts `pressInSec`, the fade-out
 *   `pressOutSec`: the press `AnimationTimer` runs over a normalized
 *   duration of 1.0 and is stepped with `dt / pressInSec` or
 *   `dt / pressOutSec` depending on direction.
 * - Action: with `ButtonTrigger.release` (default), releasing the primary
 *   button over the same button that was pressed sends a view event named
 *   `actionEvent` with `view.widget` set to the button. Dragging off
 *   un-sinks the button and cancels the action unless the pointer is
 *   dragged back before release. With `ButtonTrigger.press` the event is
 *   sent once on the primary button press; release only un-sinks. The
 *   event bubbles through parent ViewComponents (`passViewEvent`), so
 *   composite views can rename it.
 * - Rest colours: `applyButtonRestColors` replaces `ButtonStyle.normal` at
 *   runtime (e.g. active/inactive tab), applying it at once when idle.
 * - Disabled state: `Widget.inputEnabled` is the enabled flag; change it
 *   and call `Widget.update(WidgetUpdateScope.visuals)` (marks the widget
 *   dirty). Hittability is
 *   the separate `Widget.handleInput` flag (set by the button builder), so
 *   a disabled button still blocks clicks to widgets behind it. The system
 *   ignores buttons with `inputEnabled == false`, and in `postLayout` syncs
 *   visible buttons whose flag changed: muted `ButtonStyle.disabled`
 *   colours are applied (or normal ones restored) and any press cancelled.
 * - Repeat: a `ButtonTrigger.press` button with `ButtonComponent.repeat`
 *   enabled sends `actionEvent` on press, again after `repeat.delayMs`
 *   (oneShot timer) and then every `repeat.intervalMs` (repeat timer)
 *   until release. While dragged off, the timer keeps running but events
 *   are skipped; dragging back resumes them. Repeat stops on release,
 *   disable, hide, widget release, a press on another button and system
 *   unregister.
 * - Keyboard: buttons get a `Focus` component unless built with
 *   `.focusable(false)`. Enter, keypad Enter or Space (no Ctrl/Alt/Gui) on
 *   the focused enabled button (`WidgetSystemHost.focusedWidget`) is
 *   consumed and acts like a primary mouse press: keyDown starts the press
 *   (the `.press` trigger fires and repeats while held), releasing that key
 *   un-sinks it and fires the `.release` trigger if the button is still
 *   focused. Pointer motion, mouse release and window leave do not affect a
 *   key press.
 * - Timers: the system runs a 60 FPS repeat timer only while some button
 *   animates and stops it once all settle (0% CPU when idle). The auto-
 *   repeat timer runs only while a repeat button is held.
 */
module yguilib.controls.button;

import std.math : round;
import yguilib.common : WidgetColors;
import yguilib.events.event_id : EventId, nullEventId;
import yguilib.controls.common : ButtonBaseConfig, applyBgAndBorderColors,
  applyColors, defaultDisabledColors;
import yguilib.controls.internal.button_support : ButtonAnimDriver,
  ButtonBuilderCommon, PressTracker, emitButtonAction;
import yguilib.events : AppEvent;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.render.render_types : ColorF, PointF, RectF, lerpColor;
import yguilib.timercontrol : TimerId, invalidTimerId;
import yguilib.timers : AnimationTimer, AnimationWrapMode, TimerMode;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.component : WidgetComponent;
import yguilib.widget.layout_components : Insets;
import yguilib.widget.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;

/// Widget construction styling options (caption, colours, padding, action).
alias ButtonConfig = ButtonBaseConfig;

/// Press animation and state colours of a `Button`.
struct ButtonStyle {
  /// Resting colours; the builder's bg/border/text settings override them.
  WidgetColors normal = WidgetColors(
    ColorF(0.20f, 0.22f, 0.28f, 1.0f),
    ColorF(0.35f, 0.38f, 0.48f, 1.0f),
    ColorF(0.95f, 0.95f, 0.95f, 1.0f)
  );
  /// Fully pressed colours (text colour is not animated).
  WidgetColors pressed = WidgetColors(
    ColorF(0.12f, 0.13f, 0.17f, 1.0f),
    ColorF(0.55f, 0.60f, 0.75f, 1.0f),
    ColorF(0.95f, 0.95f, 0.95f, 1.0f)
  );
  /// Muted colours shown while the button is disabled.
  WidgetColors disabled = defaultDisabledColors;
  /// Caption sink distance in pixels when fully pressed.
  float sinkPx = 2.0f;
  /// Seconds to animate from normal to fully pressed.
  float pressInSec = 0.06f;
  /// Seconds to animate from fully pressed back to normal.
  float pressOutSec = 0.15f;
}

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
  /// Whether `actionEvent` is sent on release (default) or on press.
  ButtonTrigger trigger = ButtonTrigger.release;
  /// Auto-repeat of `actionEvent` while held (press trigger only).
  ButtonRepeat repeat;
  /// `inputEnabled` state the current colours were applied for.
  bool appliedEnabled = true;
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
    pressTimer.paused(true);
  }

  /// Returns the resting colours for enabled state `enabled`.
  WidgetColors restColors(bool enabled) const {
    return enabled ? style.normal : style.disabled;
  }

  /// Cancels the press, restores base padding and resting colours of `w`
  /// for its current `inputEnabled` state.
  void resetPress(Widget w) {
    assert(w !is null, "w must not be null");
    isPressed = false;
    pressTimer.stop();
    pressProgress = 0.0f;
    applySink(w, 0);
    appliedEnabled = w.inputEnabled;
    applyColors(w, restColors(appliedEnabled));
  }

  /// Applies normal/disabled colours and cancels any press when
  /// `w.inputEnabled` differs from `appliedEnabled`. Returns true if synced.
  bool syncEnabled(Widget w) {
    assert(w !is null, "w must not be null");
    if (w.inputEnabled == appliedEnabled) {
      return false;
    }
    resetPress(w);
    return true;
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

/// Fluent builder for push buttons.
struct ButtonBuilder {
  mixin ButtonBuilderCommon;
  ButtonStyle buttonStyle;
  bool isEnabled = true;
  bool isVisible = true;
  bool isFocusable = true;
  ButtonTrigger buttonTrigger = ButtonTrigger.release;
  ButtonRepeat buttonRepeat;

  /// Sets the view event id sent on click (registered in the build `ui`).
  ref ButtonBuilder action(EventId id) return {
    config.actionEvent = id;
    return this;
  }

  /// Temporary string form of `action` (removed with the string names): the
  /// name must be registered when the button is built.
  ref ButtonBuilder action(string eventName) return {
    config.actionEventName = eventName;
    return this;
  }

  /// Sets the press style. Its `normal` colours become the builder's
  /// bg/border/text; later `bg()`/`border()` calls override them.
  ref ButtonBuilder style(in ButtonStyle s) return {
    buttonStyle = s;
    config.normalBg = s.normal.bg;
    config.borderColor = s.normal.border;
    config.textColor = s.normal.text;
    return this;
  }

  /// Sets the fully pressed background and border colours.
  ref ButtonBuilder pressedColors(ColorF bg, ColorF border) return {
    buttonStyle.pressed.bg = bg;
    buttonStyle.pressed.border = border;
    return this;
  }

  /// Sets the colours shown while the button is disabled.
  ref ButtonBuilder disabledColors(in WidgetColors c) return {
    buttonStyle.disabled = c;
    return this;
  }

  /// Sets the caption sink distance in pixels when fully pressed.
  ref ButtonBuilder sink(float px) return {
    buttonStyle.sinkPx = px;
    return this;
  }

  /// Sets when the action event is sent (release by default).
  ref ButtonBuilder trigger(ButtonTrigger t) return {
    buttonTrigger = t;
    return this;
  }

  /// Enables auto-repeat with `delayMs` before the first repeated event
  /// and `intervalMs` between later ones (needs `ButtonTrigger.press`).
  ref ButtonBuilder repeatWithTiming(uint delayMs, uint intervalMs) return {
    buttonRepeat = ButtonRepeat(true, delayMs, intervalMs);
    return this;
  }

  /// Sets the auto-repeat settings; enabled needs `ButtonTrigger.press`.
  ref ButtonBuilder repeat(in ButtonRepeat r) return {
    buttonRepeat = r;
    return this;
  }

  /// Sets the initial enabled state (`Widget.inputEnabled`).
  ref ButtonBuilder enabled(bool on) return {
    isEnabled = on;
    return this;
  }

  /// Sets the initial visibility (`Widget.visible`).
  ref ButtonBuilder visible(bool on) return {
    isVisible = on;
    return this;
  }

  /// Sets whether the button gets a `Focus` component (default true), so
  /// Tab can reach it and Enter/Space press it.
  ref ButtonBuilder focusable(bool on) return {
    isFocusable = on;
    return this;
  }

  /// Builds the button widget; `parent` may be null.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(
      !buttonRepeat.enabled || buttonTrigger == ButtonTrigger.press,
      "repeat requires ButtonTrigger.press"
    );
    assert(
      !buttonRepeat.enabled || buttonRepeat.intervalMs > 0,
      "repeat.intervalMs must be > 0"
    );
    assert(buttonStyle.sinkPx >= 0.0f, "sinkPx must be >= 0");
    auto b = makeButtonBase(ui, parent, rect, "button");
    auto comp = new ButtonComponent();
    comp.style = buttonStyle;
    comp.style.normal = WidgetColors(
      config.normalBg,
      config.borderColor,
      config.textColor
    );
    comp.actionEvent = ui.events().resolveId(
      config.actionEvent, config.actionEventName, nullEventId
    );
    comp.trigger = buttonTrigger;
    comp.repeat = buttonRepeat;
    comp.basePadding = config.padding;
    comp.appliedEnabled = isEnabled;
    b.component(comp);
    if (!isEnabled) {
      b.inputEnabled(false);
    }
    if (!isVisible) {
      b.visible(false);
    }
    if (isFocusable) {
      b.focus(false);
    }
    Widget w = b.build();
    if (!isEnabled) {
      applyColors(w, comp.style.disabled);
    }
    return w;
  }
}

/// Creates a push button; `config` colours override `style.normal`.
/// `parent` may be null.
Widget createButton(
  UiSystem ui,
  Widget parent,
  RectF rect,
  in ButtonConfig config,
  in ButtonStyle style
) {
  ButtonBuilder b;
  b.buttonStyle = style;
  b.config = config;
  return b.build(ui, parent, rect);
}

/// Sets the resting (normal) colours of button `w` (must carry a
/// ButtonComponent). Applies them at once when enabled and idle;
/// a running press animation lerps from the new colours.
void applyButtonRestColors(Widget w, in WidgetColors c) {
  assert(w !is null, "w must not be null");
  auto comp = w.components.get!ButtonComponent();
  assert(comp !is null, "w must carry a ButtonComponent");
  comp.style.normal = c;
  if (!w.inputEnabled) {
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

/// WidgetSystem driving press animation and click events of buttons.
final class ButtonSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override @property SystemPhase phases() const nothrow @safe {
    return SystemPhase.capture |
      SystemPhase.event |
      SystemPhase.preLayout |
      SystemPhase.postLayout;
  }

  override void onRegister(WidgetSystemHost newHost) {
    if (host !is null && host !is newHost) {
      anim.stopTimer(host);
      stopRepeat();
    }
    super.onRegister(newHost);
    if (newHost !is null) {
      anim.ensureTimer(this, newHost);
    }
  }

  override void onUnregister() {
    anim.stopTimer(host);
    stopRepeat();
    super.onUnregister();
  }

  /// Capture pass: Enter/Space of the focused button (before app
  /// shortcuts).
  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    switch (event.kind) {
    case AppEvent.Kind.keyDown:
      return SystemEventResult(handleKeyDown(event, ctx), false);
    case AppEvent.Kind.keyUp:
      return SystemEventResult(handleKeyUp(event, ctx), false);
    default:
      break;
    }
    return SystemEventResult(false, false);
  }

  /// Bubble pass: mouse press, drag and release.
  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    switch (event.kind) {
    case AppEvent.Kind.mouseButtonDown:
      handleMouseButtonDown(event, ctx);
      break;
    case AppEvent.Kind.mouseMotion:
      handleMouseMotion(event, ctx);
      break;
    case AppEvent.Kind.mouseButtonUp:
      handleMouseButtonUp(event, ctx);
      break;
    case AppEvent.Kind.windowMouseLeave:
      handleWindowMouseLeave(ctx);
      break;
    default:
      break;
    }
    return SystemEventResult(false, false);
  }

  override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
    if (id != invalidTimerId && id == repeatTimerId) {
      onRepeatTimer(ctx);
      return;
    }
    if (id != invalidTimerId && id == anim.animTimerId) {
      stepActiveButtons(dt);
    }
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    syncEnabledStates(ctx);
  }

  override void postLayout(ref WidgetSystemContext ctx) {
    syncEnabledStates(ctx);
    anim.removeInvisible(host, (Widget w) {
      auto comp = w.components.get!ButtonComponent();
      if (comp !is null) {
        comp.resetPress(w);
      }
    });
    const bool hadPress = press.pressed !is null;
    press.forgetInvisible();
    if (hadPress && press.pressed is null) {
      stopRepeat();
    }
  }

  override void onWidgetReleased(Widget w) {
    if (w is null) {
      return;
    }
    if (press.pressed is w) {
      stopRepeat();
    }
    press.forget(w);
    anim.remove(w, host);
  }

  /// Returns true while some button press animation is running.
  bool isAnyAnimating() const nothrow @safe {
    return !anim.empty;
  }

  /// Current 60 FPS animation timer ID (or `invalidTimerId`).
  @property TimerId animTimerId() const nothrow @safe {
    return anim.animTimerId;
  }

private:
  void ensureAnimTimer(WidgetSystemHost fallbackHost) {
    if (host is null && fallbackHost !is null) {
      host = fallbackHost;
    }
    anim.ensureTimer(this, host);
  }

  /// Starts the oneShot delay timer of `comp`'s auto-repeat (restarting).
  void startRepeat(ButtonComponent comp) {
    stopRepeat();
    if (host is null) {
      return;
    }
    repeatTimerId = startTimer(comp.repeat.delayMs, TimerMode.oneShot);
    repeatInDelay = true;
  }

  void stopRepeat() {
    stopTimer(repeatTimerId);
    repeatInDelay = false;
  }

  /// Handles the auto-repeat timer: after the delay switches to the
  /// interval timer; emits the action while the pointer is over the button.
  void onRepeatTimer(ref WidgetSystemContext ctx) {
    auto comp = pressedComponent();
    if (comp is null) {
      stopRepeat();
      return;
    }
    if (repeatInDelay) {
      // The oneShot delay timer has expired: no stop needed.
      repeatTimerId = startTimer(comp.repeat.intervalMs, TimerMode.repeat);
      repeatInDelay = false;
    }
    if (comp.isPressed) {
      emitButtonAction(ctx, press.pressed, comp.actionEvent);
    }
  }

  /// Applies disabled/normal colours to visible buttons whose
  /// `inputEnabled` changed since their colours were last applied.
  void syncEnabledStates(ref WidgetSystemContext ctx) {
    foreach (ref vw; ctx.visibleWidgets) {
      if (vw.widget is null) {
        continue;
      }
      auto comp = vw.widget.components.get!ButtonComponent();
      if (comp !is null && comp.syncEnabled(vw.widget)) {
        if (!vw.widget.inputEnabled) {
          if (press.pressed is vw.widget) {
            press.end();
            stopRepeat();
          }
          anim.remove(vw.widget, host);
        }
      }
    }
  }

  /// Cancels any active press and stops its repeat timer.
  void cancelActivePress(WidgetSystemHost fallbackHost) {
    Widget prev = press.end();
    stopRepeat();
    if (prev is null) {
      return;
    }
    auto prevComp = prev.components.get!ButtonComponent();
    if (prevComp !is null && prevComp.isPressed) {
      prevComp.isPressed = false;
      trackActiveButton(prev, fallbackHost);
    }
  }

  /// Returns the pressed widget's enabled component, or null (forgetting
  /// a press whose button got disabled or lost its component).
  ButtonComponent pressedComponent() {
    if (press.pressed is null) {
      return null;
    }
    auto comp = press.pressed.components.get!ButtonComponent();
    if (comp is null || !press.pressed.inputEnabled) {
      press.end();
      stopRepeat();
      return null;
    }
    return comp;
  }

  void handleMouseButtonDown(in AppEvent event, ref WidgetSystemContext ctx) {
    if (event.mouse.button != 1) {
      return;
    }
    const p = PointF(event.mouse.x, event.mouse.y);
    auto hitVw = press.hitTest(ctx, p);
    Widget hit = hitVw.isNull ? null : hitVw.get().widget;
    if (press.pressed !is null && press.pressed !is hit) {
      cancelActivePress(ctx.host);
    }
    if (hit is null) {
      return;
    }
    auto comp = hit.components.get!ButtonComponent();
    if (comp is null || !hit.inputEnabled) {
      return;
    }
    beginPress(hit, comp, ctx);
    pressedByKey = false;
  }

  /// Starts the press of enabled button `w` (component `comp`): press
  /// visuals, the `.press` trigger action and its auto-repeat.
  void beginPress(
    Widget w,
    ButtonComponent comp,
    ref WidgetSystemContext ctx
  ) {
    comp.isPressed = true;
    press.begin(w);
    trackActiveButton(w, ctx.host);
    if (comp.trigger == ButtonTrigger.press) {
      emitButtonAction(ctx, w, comp.actionEvent);
    }
    if (comp.trigger == ButtonTrigger.press && comp.repeat.enabled) {
      startRepeat(comp);
    } else {
      stopRepeat();
    }
  }

  /// Ends the active press of `comp` (un-sinks it, stops repeat) and returns
  /// the released button.
  Widget endPress(ButtonComponent comp, ref WidgetSystemContext ctx) {
    Widget target = press.end();
    stopRepeat();
    comp.isPressed = false;
    trackActiveButton(target, ctx.host);
    return target;
  }

  /// True while the active press was started by an activation key.
  bool isKeyPressActive() const nothrow @safe {
    return pressedByKey && press.pressed !is null;
  }

  /// Returns the focused enabled button (from `ctx.host`, else `host`), or
  /// null.
  Widget focusedButton(ref WidgetSystemContext ctx) {
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (h is null) {
      return null;
    }
    Widget w = h.focusedWidget();
    if (w is null || w.released || !w.inputEnabled ||
        w.components.get!ButtonComponent() is null) {
      return null;
    }
    return w;
  }

  /// Enter/Space on the focused button starts its press (like a primary
  /// mouse press). Returns true if the key was consumed.
  bool handleKeyDown(in AppEvent event, ref WidgetSystemContext ctx) {
    if (!isActivationKey(event.keyData)) {
      return false;
    }
    Widget w = focusedButton(ctx);
    if (w is null) {
      return false;
    }
    if (press.pressed is w || event.keyData.repeat) {
      // Already held (auto-repeat or a second activation key).
      return true;
    }
    if (press.pressed !is null) {
      cancelActivePress(ctx.host);
    }
    beginPress(w, w.components.get!ButtonComponent(), ctx);
    pressedByKey = true;
    pressScancode = event.keyData.scancode;
    return true;
  }

  /// Releasing the key that started a key press ends it and, for the
  /// `.release` trigger, sends the action if the button is still focused.
  /// Returns true if the key was consumed.
  bool handleKeyUp(in AppEvent event, ref WidgetSystemContext ctx) {
    if (!isActivationKey(event.keyData)) {
      return false;
    }
    if (isKeyPressActive() && event.keyData.scancode == pressScancode) {
      auto comp = pressedComponent();
      if (comp is null) {
        return true;
      }
      Widget target = endPress(comp, ctx);
      if (comp.trigger == ButtonTrigger.release &&
          focusedButton(ctx) is target) {
        emitButtonAction(ctx, target, comp.actionEvent);
      }
      return true;
    }
    return focusedButton(ctx) !is null;
  }

  void handleMouseMotion(in AppEvent event, ref WidgetSystemContext ctx) {
    if (isKeyPressActive()) {
      return;
    }
    auto comp = pressedComponent();
    if (comp is null) {
      return;
    }
    const p = PointF(event.mouse.x, event.mouse.y);
    auto hitVw = press.hitTest(ctx, p);
    const bool over = !hitVw.isNull && hitVw.get().widget is press.pressed;
    if (over != comp.isPressed) {
      comp.isPressed = over;
      trackActiveButton(press.pressed, ctx.host);
    }
  }

  void handleMouseButtonUp(in AppEvent event, ref WidgetSystemContext ctx) {
    if (event.mouse.button != 1 || isKeyPressActive()) {
      return;
    }
    auto comp = pressedComponent();
    if (comp is null) {
      return;
    }
    Widget target = endPress(comp, ctx);

    if (comp.trigger != ButtonTrigger.release) {
      return;
    }
    const p = PointF(event.mouse.x, event.mouse.y);
    auto hitVw = press.hitTest(ctx, p);
    if (!hitVw.isNull && hitVw.get().widget is target) {
      emitButtonAction(ctx, target, comp.actionEvent);
    }
  }

  void handleWindowMouseLeave(ref WidgetSystemContext ctx) {
    if (isKeyPressActive()) {
      return;
    }
    cancelActivePress(ctx.host);
  }

  void trackActiveButton(Widget w, WidgetSystemHost fallbackHost) {
    if (host is null && fallbackHost !is null) {
      host = fallbackHost;
    }
    anim.trackAndStart(w, this, host);
  }

  void stepActiveButtons(float dt) {
    anim.step(host, (Widget w) {
      auto comp = w.components.get!ButtonComponent();
      return comp !is null && w.inputEnabled && stepComponent(w, comp, dt);
    });
  }

  /// Steps the press animation of `w`; returns true while still animating.
  static bool stepComponent(Widget w, ButtonComponent comp, float dt) {
    const bool forward = comp.isPressed;
    if (comp.pressTimer.isAtTarget(forward)) {
      return false;
    }
    const float sec = forward
      ? comp.style.pressInSec
      : comp.style.pressOutSec;
    // Normalized duration 1.0: non-positive durations settle at once.
    const float step = sec > 0.0f ? dt / sec : 1.0f;
    comp.pressTimer.stepTowards(step, forward);
    comp.pressProgress = comp.pressTimer.progress();
    applyPressVisuals(w, comp);
    return !comp.pressTimer.isAtTarget(forward);
  }

  static void applyPressVisuals(Widget w, ButtonComponent comp) {
    const float t = comp.pressProgress;
    applyBgAndBorderColors(
      w,
      lerpColor(comp.style.normal.bg, comp.style.pressed.bg, t),
      lerpColor(comp.style.normal.border, comp.style.pressed.border, t)
    );
    comp.applySink(w, cast(int) round(t * comp.style.sinkPx));
  }

  PressTracker!ButtonComponent press;
  ButtonAnimDriver anim;
  TimerId repeatTimerId = invalidTimerId;
  bool repeatInDelay = false;
  /// True when the active press was started by an activation key.
  bool pressedByKey = false;
  /// Scancode of the activation key holding the press.
  Scancode pressScancode;

  /// Returns true for an Enter, keypad Enter or Space key without Ctrl, Alt
  /// or Gui.
  static bool isActivationKey(in AppEvent.KeyData k) {
    if ((k.mod & (Keymod.ctrl | Keymod.alt | Keymod.gui)) != 0) {
      return false;
    }
    return k.key == Keycode.return_ || k.scancode == Scancode.return_ ||
      k.key == Keycode.kpEnter || k.scancode == Scancode.kpEnter ||
      k.key == Keycode.space || k.scancode == Scancode.space;
  }
}

version (unittest) private AppEvent mouseEv(
  AppEvent.Kind kind,
  float x,
  float y
) {
  auto ev = AppEvent(kind);
  ev.mouse.x = x;
  ev.mouse.y = y;
  ev.mouse.button = 1;
  return ev;
}

// Unit tests for ButtonBuilder, enabled state, and ButtonSystem
unittest {
  import yguilib.controls.testing : DummyWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import std.math : isClose;
  import yguilib.widget.visible : VisibleWidget;

  bool colorClose(ColorF a, ColorF b) {
    return isClose(a.r, b.r) && isClose(a.g, b.g) && isClose(a.b, b.b) &&
      isClose(a.a, b.a);
  }

  auto host = new DummyWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.events();

  // Builder tree and defaults
  ButtonBuilder b;
  auto btn = b
    .text("OK")
    .bg(ColorF(0.3f, 0.3f, 0.3f, 1.0f))
    .fixedSize(100.0f, 30.0f)
    .action(host.evId("okClicked"))
    .build(testUi, null, RectF(10, 10, 100, 30));
  assert(btn !is null);
  assert(btn.name == "button");
  assert(btn.inputEnabled);
  assert(btn.components.textLabel.caption == "OK");
  auto comp = btn.components.get!ButtonComponent();
  assert(comp !is null);
  assert(comp.appliedEnabled);
  assert(comp.actionEvent == host.evId("okClicked"));
  assert(comp.style.normal.bg == ColorF(0.3f, 0.3f, 0.3f, 1.0f));
  assert(comp.style.normal.border == ButtonConfig.init.borderColor);
  assert(comp.basePadding == ButtonConfig.init.padding);
  assert(comp.style.sinkPx == 2.0f);
  assert(btn.components.background.color == comp.style.normal.bg);

  auto sys = new ButtonSystem();
  sys.onRegister(host);
  assert((sys.phases & SystemPhase.event) != 0);
  assert((sys.phases & SystemPhase.postLayout) != 0);
  assert((sys.phases & SystemPhase.update) == 0);
  assert(sys.animTimerId == invalidTimerId);

  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(10, 10, 100, 30), false, RectF.init),
  ];
  const Insets base = comp.basePadding;

  // Hover (motion without press) starts no timer
  auto res = sys.handleEvent(
    mouseEv(AppEvent.Kind.mouseMotion, 50, 20), ctx
  );
  assert(!res.consumed && !res.requestUpdateView);
  assert(!sys.isAnyAnimating());
  assert(sys.animTimerId == invalidTimerId);

  // Press -> timer active, progress and sink grow, padding shifts
  res = sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  assert(!res.consumed);
  assert(comp.isPressed);
  assert(host.isTimerActive(sys.animTimerId));
  foreach (_; 0 .. 10) {
    sys.onTimer(ctx, sys.animTimerId, 0.016f);
  }
  assert(comp.pressProgress == 1.0f);
  assert(comp.appliedSink == 2);
  assert(btn.components.size.padding.top == base.top + 2.0f);
  assert(btn.components.size.padding.bottom == base.bottom - 2.0f);
  assert(colorClose(btn.components.background.color, comp.style.pressed.bg));
  // Fully pressed and held: settled, timer stopped
  assert(!sys.isAnyAnimating());
  assert(sys.animTimerId == invalidTimerId);

  // Release inside -> exactly one event
  host.sentEvents = null;
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 50, 20), ctx);
  assert(!comp.isPressed);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].kind == AppEvent.Kind.view);
  assert(host.sentEvents[0].view.id == host.evId("okClicked"));
  assert(host.sentEvents[0].view.widget is btn);
  assert(host.isTimerActive(sys.animTimerId));
  foreach (_; 0 .. 20) {
    sys.onTimer(ctx, sys.animTimerId, 0.016f);
  }
  assert(comp.pressProgress == 0.0f && comp.appliedSink == 0);
  assert(btn.components.size.padding == base);
  assert(btn.components.background.color == comp.style.normal.bg);
  assert(!sys.isAnyAnimating());
  assert(sys.animTimerId == invalidTimerId);

  // Press, drag off (un-sinks), drag back (re-sinks), drag off, release
  host.sentEvents = null;
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  sys.onTimer(ctx, sys.animTimerId, 0.016f);
  assert(comp.pressProgress > 0.0f);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 300, 20), ctx);
  assert(!comp.isPressed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 60, 20), ctx);
  assert(comp.isPressed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 300, 20), ctx);
  assert(!comp.isPressed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 300, 20), ctx);
  assert(host.sentEvents.length == 0);
  foreach (_; 0 .. 20) {
    sys.onTimer(ctx, sys.animTimerId, 0.016f);
  }
  assert(comp.pressProgress == 0.0f);
  assert(btn.components.size.padding == base);
  assert(btn.components.background.color == comp.style.normal.bg);
  assert(sys.animTimerId == invalidTimerId);

  // Window mouse leave un-presses visually, release still cancels
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  auto leave = AppEvent(AppEvent.Kind.windowMouseLeave);
  sys.handleEvent(leave, ctx);
  assert(!comp.isPressed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 300, 20), ctx);
  assert(host.sentEvents.length == 0);
  foreach (_; 0 .. 20) {
    sys.onTimer(ctx, sys.animTimerId, 0.016f);
  }
  assert(sys.animTimerId == invalidTimerId);

  // inputEnabled = false mid-press: pressed button is ignored at once,
  // postLayout applies muted colours and cancels the press
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  sys.onTimer(ctx, sys.animTimerId, 0.016f);
  assert(comp.appliedSink > 0);
  btn.dirty = false;
  btn.layoutDirty = false;
  btn.inputEnabled = false;
  btn.update(WidgetUpdateScope.visuals);
  assert(btn.dirty && !btn.layoutDirty);
  sys.onTimer(ctx, sys.animTimerId, 0.016f);
  assert(!sys.isAnyAnimating());
  sys.postLayout(ctx);
  assert(!comp.appliedEnabled);
  assert(comp.pressProgress == 0.0f && !comp.isPressed);
  assert(btn.components.size.padding == base);
  assert(btn.components.background.color == comp.style.disabled.bg);
  assert(btn.components.textLabel.color == comp.style.disabled.text);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 50, 20), ctx);
  assert(host.sentEvents.length == 0);
  sys.onTimer(ctx, sys.animTimerId, 0.016f);
  assert(!sys.isAnyAnimating());
  assert(sys.animTimerId == invalidTimerId);

  // Press on disabled button is ignored
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  assert(!comp.isPressed && !sys.isAnyAnimating());
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 50, 20), ctx);
  assert(host.sentEvents.length == 0);

  // Re-enable restores normal colours on the next postLayout
  btn.inputEnabled = true;
  btn.update(WidgetUpdateScope.visuals);
  sys.postLayout(ctx);
  assert(comp.appliedEnabled);
  assert(btn.components.background.color == comp.style.normal.bg);
  assert(btn.components.border.color == comp.style.normal.border);
  assert(btn.components.textLabel.color == comp.style.normal.text);

  // Builder-disabled button and null-safety
  ButtonBuilder db;
  auto dis = db.enabled(false).action(host.evId("never"))
    .build(testUi, null, RectF(200, 10, 100, 30));
  auto disComp = dis.components.get!ButtonComponent();
  assert(!dis.inputEnabled && !disComp.appliedEnabled);
  assert(dis.components.background.color == disComp.style.disabled.bg);
  assert(dis.components.textLabel.color == disComp.style.disabled.text);
  ctx.visibleWidgets = [
    VisibleWidget(dis, RectF(200, 10, 100, 30), false, RectF.init),
  ];
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 250, 20), ctx);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 250, 20), ctx);
  assert(host.sentEvents.length == 0);
  // postLayout keeps the builder-disabled colours (already in sync)
  sys.postLayout(ctx);
  assert(dis.components.background.color == disComp.style.disabled.bg);

  // Style/pressedColors and createButton convenience
  ButtonStyle st;
  st.normal.bg = ColorF(0.5f, 0.1f, 0.1f, 1.0f);
  ButtonBuilder sb;
  auto styled = sb.style(st)
    .pressedColors(ColorF(0.1f, 0.1f, 0.1f, 1.0f), ColorF(1, 1, 1, 1))
    .build(testUi, null, RectF(0, 0, 80, 30));
  auto stComp = styled.components.get!ButtonComponent();
  assert(stComp.style.normal.bg == ColorF(0.5f, 0.1f, 0.1f, 1.0f));
  assert(stComp.style.pressed.bg == ColorF(0.1f, 0.1f, 0.1f, 1.0f));
  ButtonConfig cfg;
  cfg.text = "Created";
  cfg.actionEvent = host.evId("created");
  auto created = createButton(testUi, null, RectF(0, 0, 80, 30), cfg, st);
  auto crComp = created.components.get!ButtonComponent();
  assert(created.components.textLabel.caption == "Created");
  assert(crComp.actionEvent == host.evId("created"));
  assert(crComp.style.normal.bg == cfg.normalBg);

  // onWidgetReleased cleanup stops timer
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(10, 10, 100, 30), false, RectF.init),
  ];
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  assert(host.isTimerActive(sys.animTimerId));
  sys.onWidgetReleased(btn);
  assert(!sys.isAnyAnimating());
  assert(sys.animTimerId == invalidTimerId);
  assert(sys.press.pressed is null);

  // postLayout resets and forgets invisible buttons
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  sys.onTimer(ctx, sys.animTimerId, 0.016f);
  btn.visible = false;
  sys.postLayout(ctx);
  assert(!sys.isAnyAnimating());
  assert(sys.press.pressed is null);
  assert(comp.pressProgress == 0.0f);
  assert(btn.components.size.padding == base);
  assert(sys.animTimerId == invalidTimerId);
  sys.onUnregister();
}

// Unit tests for ButtonTrigger.press, applyButtonRestColors, builder setters
// and view-event routing through parent ViewComponents
unittest {
  import yguilib.controls.testing : DummyWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widget : ViewComponent;
  import yguilib.widget.visible : VisibleWidget;

  auto host = new DummyWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.events();

  void settle(ButtonSystem sys, ref WidgetSystemContext ctx) {
    foreach (_; 0 .. 30) {
      if (sys.animTimerId != invalidTimerId) {
        sys.onTimer(ctx, sys.animTimerId, 0.016f);
      }
    }
  }

  // Builder setters: trigger, sink, disabledColors, visible
  const WidgetColors dimmed = WidgetColors(
    ColorF(0.1f, 0.1f, 0.1f, 1.0f),
    ColorF(0.2f, 0.2f, 0.2f, 1.0f),
    ColorF(0.3f, 0.3f, 0.3f, 1.0f)
  );
  ButtonBuilder b;
  auto btn = b
    .text("Tab")
    .action(host.evId("tabPressed"))
    .trigger(ButtonTrigger.press)
    .sink(1.0f)
    .disabledColors(dimmed)
    .build(testUi, null, RectF(0, 0, 80, 30));
  auto comp = btn.components.get!ButtonComponent();
  assert(comp.trigger == ButtonTrigger.press);
  assert(comp.style.sinkPx == 1.0f);
  assert(comp.style.disabled == dimmed);
  assert(btn.visible);
  ButtonBuilder hb;
  auto hidden = hb.visible(false).build(testUi, null, RectF(0, 0, 80, 30));
  assert(!hidden.visible);
  ButtonBuilder rb;
  auto relBtn = rb.build(testUi, null, RectF(0, 0, 80, 30));
  assert(relBtn.components.get!ButtonComponent().trigger ==
    ButtonTrigger.release);

  auto sys = new ButtonSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(0, 0, 80, 30), false, RectF.init),
  ];

  // Press trigger: one event on mouseDown, none on mouseUp
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].kind == AppEvent.Kind.view);
  assert(host.sentEvents[0].view.id == host.evId("tabPressed"));
  assert(host.sentEvents[0].view.widget is btn);
  assert(comp.isPressed);
  assert(host.isTimerActive(sys.animTimerId));
  settle(sys, ctx);
  assert(comp.pressProgress == 1.0f && comp.appliedSink == 1);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  assert(host.sentEvents.length == 1);
  assert(!comp.isPressed);
  assert(host.isTimerActive(sys.animTimerId));
  settle(sys, ctx);
  assert(comp.pressProgress == 0.0f && comp.appliedSink == 0);
  assert(btn.components.background.color == comp.style.normal.bg);
  assert(!sys.isAnyAnimating());
  assert(sys.animTimerId == invalidTimerId);

  // applyButtonRestColors while idle applies at once
  const WidgetColors active = WidgetColors(
    ColorF(0.4f, 0.5f, 0.6f, 1.0f),
    ColorF(0.7f, 0.7f, 0.7f, 1.0f),
    ColorF(1.0f, 1.0f, 0.0f, 1.0f)
  );
  applyButtonRestColors(btn, active);
  assert(comp.style.normal == active);
  assert(btn.components.background.color == active.bg);
  assert(btn.components.border.color == active.border);
  assert(btn.components.textLabel.color == active.text);

  // Mid-press: normal updated, background lerps to new normal on settle
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  sys.onTimer(ctx, sys.animTimerId, 0.016f);
  assert(comp.pressProgress > 0.0f);
  const WidgetColors inactive = WidgetColors(
    ColorF(0.25f, 0.25f, 0.25f, 1.0f),
    ColorF(0.3f, 0.3f, 0.3f, 1.0f),
    ColorF(0.8f, 0.8f, 0.8f, 1.0f)
  );
  applyButtonRestColors(btn, inactive);
  assert(comp.style.normal == inactive);
  assert(btn.components.background.color != inactive.bg);
  assert(btn.components.textLabel.color == inactive.text);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  settle(sys, ctx);
  assert(comp.pressProgress == 0.0f);
  assert(btn.components.background.color == inactive.bg);
  assert(btn.components.border.color == inactive.border);
  assert(sys.animTimerId == invalidTimerId);

  // Disabled: rest colours are stored, disabled colours stay visible
  btn.inputEnabled = false;
  btn.update(WidgetUpdateScope.visuals);
  sys.postLayout(ctx);
  assert(btn.components.background.color == dimmed.bg);
  applyButtonRestColors(btn, active);
  assert(comp.style.normal == active);
  assert(btn.components.background.color == dimmed.bg);
  assert(btn.components.textLabel.color == dimmed.text);
  btn.inputEnabled = true;
  btn.update(WidgetUpdateScope.visuals);
  sys.postLayout(ctx);
  assert(btn.components.background.color == active.bg);

  // Routing: parent ViewComponent renames the action event
  auto viewRoot = testUi.makeWidget();
  viewRoot.name = "viewRoot";
  viewRoot.components.view = new ViewComponent;
  viewRoot.components.view.renameIds.set(
    host.evId("clicked"),
    host.evId("renamed")
  );
  ButtonBuilder cb;
  auto child = cb.action(host.evId("clicked"))
    .build(testUi, viewRoot, RectF(0, 0, 80, 30));
  viewRoot.update(WidgetUpdateScope.parentView);
  assert(child.parentView is viewRoot);
  ctx.visibleWidgets = [
    VisibleWidget(child, RectF(0, 0, 80, 30), false, RectF.init),
  ];
  host.sentEvents = null;
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].view.id == host.evId("renamed"));
  assert(host.sentEvents[0].view.widget is child);
  assert(host.sentEvents[0].view.viewWidget is viewRoot);
  settle(sys, ctx);
  sys.onUnregister();
}

// Unit tests for ButtonRepeat: builder, delay/interval timeline, drag-off
// skip and stop conditions (release, disable, widget release, hide)
unittest {
  import yguilib.controls.testing : DummyWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widget.visible : VisibleWidget;

  auto host = new DummyWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.events();

  // Builder: repeatWithTiming / repeat set comp.repeat; default is off
  ButtonBuilder db;
  auto plain = db.trigger(ButtonTrigger.press).action(host.evId("plain"))
    .build(testUi, null, RectF(200, 0, 80, 30));
  auto plainComp = plain.components.get!ButtonComponent();
  assert(!plainComp.repeat.enabled);
  ButtonBuilder sb;
  auto viaStruct = sb.trigger(ButtonTrigger.press)
    .repeat(ButtonRepeat(true))
    .build(testUi, null, RectF(0, 0, 80, 30));
  auto vsComp = viaStruct.components.get!ButtonComponent();
  assert(vsComp.repeat == ButtonRepeat(true, 400, 80));
  ButtonBuilder b;
  auto btn = b
    .action(host.evId("step"))
    .trigger(ButtonTrigger.press)
    .repeatWithTiming(300, 50)
    .build(testUi, null, RectF(0, 0, 80, 30));
  auto comp = btn.components.get!ButtonComponent();
  assert(comp.repeat == ButtonRepeat(true, 300, 50));

  auto sys = new ButtonSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;

  // Non-repeat press-trigger button starts no repeat timer
  ctx.visibleWidgets = [
    VisibleWidget(plain, RectF(200, 0, 80, 30), false, RectF.init),
  ];
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 240, 15), ctx);
  assert(host.sentEvents.length == 1);
  assert(sys.repeatTimerId == invalidTimerId);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 240, 15), ctx);

  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(0, 0, 80, 30), false, RectF.init),
  ];

  // Press -> 1 event, delay timer; delay fire -> 2 events, interval timer
  host.sentEvents = null;
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].view.id == host.evId("step"));
  assert(host.isTimerActive(sys.repeatTimerId));
  const TimerId delayId = sys.repeatTimerId;
  sys.onTimer(ctx, delayId, 0.3f);
  assert(host.sentEvents.length == 2);
  assert(host.sentEvents[1].view.widget is btn);
  assert(sys.repeatTimerId != delayId);
  assert(host.isTimerActive(sys.repeatTimerId));
  sys.onTimer(ctx, sys.repeatTimerId, 0.05f);
  sys.onTimer(ctx, sys.repeatTimerId, 0.05f);
  assert(host.sentEvents.length == 4);

  // Animation timer ticks emit nothing
  assert(host.isTimerActive(sys.animTimerId));
  sys.onTimer(ctx, sys.animTimerId, 0.016f);
  assert(host.sentEvents.length == 4);

  // Dragged off: fire skipped, timer kept; dragged back: fire emits
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 300, 15), ctx);
  sys.onTimer(ctx, sys.repeatTimerId, 0.05f);
  assert(host.sentEvents.length == 4);
  assert(host.isTimerActive(sys.repeatTimerId));
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 40, 15), ctx);
  sys.onTimer(ctx, sys.repeatTimerId, 0.05f);
  assert(host.sentEvents.length == 5);

  // Release stops the repeat timer
  const TimerId intervalId = sys.repeatTimerId;
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!host.isTimerActive(intervalId));
  assert(host.sentEvents.length == 5);

  // Disabled mid-hold: next fire emits nothing and stops the timer
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(host.sentEvents.length == 6);
  TimerId heldId = sys.repeatTimerId;
  assert(host.isTimerActive(heldId));
  btn.inputEnabled = false;
  btn.update(WidgetUpdateScope.visuals);
  sys.onTimer(ctx, heldId, 0.3f);
  assert(host.sentEvents.length == 6);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!host.isTimerActive(heldId));
  btn.inputEnabled = true;
  btn.update(WidgetUpdateScope.visuals);
  sys.postLayout(ctx);

  // Widget release stops the repeat timer
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  heldId = sys.repeatTimerId;
  assert(host.isTimerActive(heldId));
  sys.onWidgetReleased(btn);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!host.isTimerActive(heldId));

  // Hidden button: postLayout forgets the press and stops the timer
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  heldId = sys.repeatTimerId;
  assert(host.isTimerActive(heldId));
  btn.visible = false;
  sys.postLayout(ctx);
  assert(sys.press.pressed is null);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!host.isTimerActive(heldId));
  sys.onUnregister();
  assert(sys.repeatTimerId == invalidTimerId);
}

// Edge-case tests: preLayout sync, disable mid-repeat, second press, leave
unittest {
  import yguilib.controls.testing : DummyWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widget.visible : VisibleWidget;

  auto host = new DummyWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.events();

  ButtonBuilder b1;
  auto btn1 = b1
    .text("One")
    .trigger(ButtonTrigger.press)
    .repeatWithTiming(200, 50)
    .padding(1.0f, 4.0f)
    .sink(4.0f)
    .action(host.evId("act1"))
    .build(testUi, null, RectF(0, 0, 80, 30));

  ButtonBuilder b2;
  auto btn2 = b2
    .text("Two")
    .action(host.evId("act2"))
    .build(testUi, null, RectF(100, 0, 80, 30));

  // applySink must not increase total vertical padding when bottom < sinkPx
  auto comp1 = btn1.components.get!ButtonComponent();
  comp1.applySink(btn1, 4);
  const auto p = btn1.components.size.padding;
  assert(p.top + p.bottom <= 2.0f + 0.001f);
  comp1.applySink(btn1, 0);

  auto sys = new ButtonSystem();
  assert((sys.phases & SystemPhase.preLayout) != 0);
  sys.onRegister(host);

  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn1, RectF(0, 0, 80, 30), false, RectF.init),
    VisibleWidget(btn2, RectF(100, 0, 80, 30), false, RectF.init),
  ];

  // Disable mid-press/repeat in preLayout stops repeat & anim timers
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(sys.press.pressed is btn1);
  assert(sys.repeatTimerId != invalidTimerId);
  btn1.inputEnabled = false;
  btn1.update(WidgetUpdateScope.visuals);
  sys.preLayout(ctx);
  assert(sys.press.pressed is null);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!sys.isAnyAnimating());
  assert(sys.animTimerId == invalidTimerId);

  // Re-enable in preLayout
  btn1.inputEnabled = true;
  btn1.update(WidgetUpdateScope.visuals);
  sys.preLayout(ctx);

  // Second mouseButtonDown on btn2 cancels btn1 press and stops repeat
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(sys.press.pressed is btn1);
  assert(sys.repeatTimerId != invalidTimerId);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 140, 15), ctx);
  assert(sys.press.pressed is btn2);
  assert(!comp1.isPressed);
  assert(sys.repeatTimerId == invalidTimerId);

  // windowMouseLeave cancels active press and repeat
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(sys.press.pressed is btn1);
  assert(sys.repeatTimerId != invalidTimerId);
  sys.handleEvent(AppEvent(AppEvent.Kind.windowMouseLeave), ctx);
  assert(sys.press.pressed is null);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!comp1.isPressed);
}

version (unittest) private AppEvent keyEv(
  AppEvent.Kind kind,
  Keycode kc,
  Scancode sc,
  bool repeat
) {
  return AppEvent.keyEvent(kind, AppEvent.KeyData(1, kc, sc, 0, repeat));
}

// Keyboard: focusable default, Enter/Space/keypad Enter act only on the
// focused enabled button, press/release triggers and key repeat.
unittest {
  import yguilib.controls.testing : DummyWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widget.visible : VisibleWidget;

  enum AppEvent.Kind down = AppEvent.Kind.keyDown;
  enum AppEvent.Kind up = AppEvent.Kind.keyUp;
  auto host = new DummyWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.events();
  ButtonBuilder b1;
  auto ok = b1.action(host.evId("ok"))
    .build(testUi, null, RectF(0, 0, 80, 30));
  ButtonBuilder b2;
  auto other = b2.action(host.evId("other"))
    .build(testUi, null, RectF(100, 0, 80, 30));
  ButtonBuilder b3;
  auto plain = b3.focusable(false).build(testUi, null, RectF(0, 0, 80, 30));
  assert(ok.components.focus !is null && !ok.components.focus.focused);
  assert(plain.components.focus is null);
  auto okComp = ok.components.get!ButtonComponent();

  auto sys = new ButtonSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(ok, RectF(0, 0, 80, 30), false, RectF.init),
    VisibleWidget(other, RectF(100, 0, 80, 30), false, RectF.init),
  ];
  // Keys are handled in the capture pass; the bubble pass ignores them.
  SystemEventResult capture(AppEvent ev, ref WidgetSystemContext c) {
    assert(!sys.handleEvent(ev, c).consumed);
    return sys.handleCaptureEvent(ev, c);
  }

  // Nothing focused: keys pass through.
  auto res = capture(keyEv(down, Keycode.return_, Scancode.return_,
    false), ctx);
  assert(!res.consumed && !okComp.isPressed);
  assert(!capture(keyEv(up, Keycode.return_, Scancode.return_,
    false), ctx).consumed);

  // Enter on the focused button: down presses, up fires once (release).
  host.focusWidget(ok);
  res = capture(keyEv(down, Keycode.return_, Scancode.return_,
    false), ctx);
  assert(res.consumed && okComp.isPressed);
  assert(host.isTimerActive(sys.animTimerId));
  assert(host.sentEvents.length == 0);
  // Auto-repeat and pointer motion/release keep the key press.
  assert(capture(keyEv(down, Keycode.return_, Scancode.return_,
    true), ctx).consumed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 300, 20), ctx);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 300, 20), ctx);
  sys.handleEvent(AppEvent(AppEvent.Kind.windowMouseLeave), ctx);
  assert(okComp.isPressed && host.sentEvents.length == 0);
  // Another activation key's release does not end the press.
  assert(capture(keyEv(up, Keycode.space, Scancode.space, false),
    ctx).consumed);
  assert(okComp.isPressed);
  assert(capture(keyEv(up, Keycode.return_, Scancode.return_,
    false), ctx).consumed);
  assert(!okComp.isPressed);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].view.id == host.evId("ok"));
  assert(host.sentEvents[0].view.widget is ok);

  // Space and keypad Enter work too; only the focused button fires.
  host.sentEvents = null;
  host.focusWidget(other);
  capture(keyEv(down, Keycode.space, Scancode.space, false), ctx);
  capture(keyEv(up, Keycode.space, Scancode.space, false), ctx);
  capture(keyEv(down, Keycode.kpEnter, Scancode.kpEnter, false),
    ctx);
  capture(keyEv(up, Keycode.kpEnter, Scancode.kpEnter, false), ctx);
  assert(host.sentEvents.length == 2);
  assert(host.sentEvents[0].view.id == host.evId("other"));
  assert(host.sentEvents[1].view.widget is other);

  // Other keys and Ctrl+Enter are not consumed.
  assert(!capture(keyEv(down, Keycode.a, Scancode.a, false),
    ctx).consumed);
  assert(!capture(AppEvent.keyEvent(down, AppEvent.KeyData(1,
    Keycode.return_, Scancode.return_, Keymod.lctrl, false)), ctx).consumed);

  // Focus moved away while held: release un-presses without firing.
  host.sentEvents = null;
  host.focusWidget(ok);
  capture(keyEv(down, Keycode.space, Scancode.space, false), ctx);
  host.focusWidget(other);
  capture(keyEv(up, Keycode.space, Scancode.space, false), ctx);
  assert(!okComp.isPressed && sys.press.pressed is null);
  assert(host.sentEvents.length == 0);

  // A disabled focused button does nothing.
  ok.inputEnabled = false;
  host.focusWidget(ok);
  res = capture(keyEv(down, Keycode.return_, Scancode.return_,
    false), ctx);
  assert(!res.consumed && !okComp.isPressed);
  capture(keyEv(up, Keycode.return_, Scancode.return_, false), ctx);
  assert(host.sentEvents.length == 0);
  ok.inputEnabled = true;

  // A focused widget without ButtonComponent is ignored.
  auto notButton = testUi.makeWidget();
  host.focusWidget(notButton);
  assert(!capture(keyEv(down, Keycode.space, Scancode.space, false),
    ctx).consumed);
  sys.onUnregister();
}

// Keyboard on press-trigger buttons with ButtonRepeat: fires on keyDown,
// repeats while held, stops on keyUp.
unittest {
  import yguilib.controls.testing : DummyWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widget.visible : VisibleWidget;

  auto host = new DummyWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.events();
  ButtonBuilder b;
  auto btn = b.action(host.evId("step"))
    .trigger(ButtonTrigger.press)
    .repeatWithTiming(300, 50)
    .build(testUi, null, RectF(0, 0, 80, 30));
  auto sys = new ButtonSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(0, 0, 80, 30), false, RectF.init),
  ];
  SystemEventResult capture(AppEvent ev, ref WidgetSystemContext c) {
    return sys.handleCaptureEvent(ev, c);
  }

  host.focusWidget(btn);
  capture(keyEv(AppEvent.Kind.keyDown, Keycode.space, Scancode.space,
    false), ctx);
  assert(host.sentEvents.length == 1);
  assert(host.isTimerActive(sys.repeatTimerId));
  sys.onTimer(ctx, sys.repeatTimerId, 0.3f);
  sys.onTimer(ctx, sys.repeatTimerId, 0.05f);
  assert(host.sentEvents.length == 3);
  // OS key repeat does not add events; the timer drives repeat.
  capture(keyEv(AppEvent.Kind.keyDown, Keycode.space, Scancode.space,
    true), ctx);
  assert(host.sentEvents.length == 3);
  const TimerId intervalId = sys.repeatTimerId;
  capture(keyEv(AppEvent.Kind.keyUp, Keycode.space, Scancode.space,
    false), ctx);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!host.isTimerActive(intervalId));
  assert(host.sentEvents.length == 3);
  sys.onUnregister();
}
