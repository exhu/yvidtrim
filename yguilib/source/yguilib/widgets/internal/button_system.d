/**
 * button_system.d - `ButtonSystem`: `WidgetSystem` driving press animation,
 * keyboard activation and click events of widgets carrying a
 * `ButtonComponent` (see `yguilib.widgets.button_comp`).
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
 * - Command: a button with `ButtonComponent.command` fires that command
 *   (`CommandSource.button`, press phase, `repeat` set on auto-repeats)
 *   where it would send `actionEvent`; the event is global (no
 *   `passViewEvent`). Its `inputEnabled` follows the command's enabled
 *   state, synced in `preLayout`/`postLayout` when
 *   `ButtonComponent.commandTracker` sees a new `CommandStateModel` version.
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
 *   `.focusable(false)`. Enter or keypad Enter (no Ctrl/Alt/Gui) on the
 *   focused enabled button (`WidgetSystemHost.focusedWidget`) is consumed
 *   and acts like a primary mouse press; Space does so only after keyboard
 *   or API focus (`FocusControl.focusVisible`), after mouse focus it is not
 *   consumed and reaches command bindings. KeyDown starts the press
 *   (the `.press` trigger fires and repeats while held), releasing that key
 *   un-sinks it and fires the `.release` trigger if the button is still
 *   focused. Pointer motion, mouse release and window leave do not affect a
 *   key press.
 * - Timers: the system runs a 60 FPS repeat timer only while some button
 *   animates and stops it once all settle (0% CPU when idle). The auto-
 *   repeat timer runs only while a repeat button is held.
 */
module yguilib.widgets.internal.button_system;

import std.math : round;
import yguilib.commands.registry : CommandPayload, CommandPhase, CommandSource;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.render.render_types : PointF, lerpColor;
import yguilib.timers : invalidTimerId, TimerId, TimerMode;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.button_comp : ButtonComponent, ButtonTrigger;
import yguilib.widgets.drawing_comp : applyBgAndBorderColors;
import yguilib.widgets.internal.press_support : ButtonAnimDriver, PressTracker,
  emitButtonAction;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidgets;

package(yguilib):

/// WidgetSystem driving press animation and click events of buttons.
final class ButtonSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override SystemPhase getPhases() const nothrow @safe {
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
    switch (event.getKind()) {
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
    switch (event.getKind()) {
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
    syncEnabledStates(ctx.getPreLayoutWidgets());
  }

  override void postLayout(ref WidgetSystemContext ctx) {
    syncEnabledStates(ctx.visibleWidgets);
    anim.removeInvisible(host, (Widget w) {
      auto comp = w.components.button;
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
  TimerId getAnimTimerId() const nothrow @safe {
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
    auto comp = getPressedComponent();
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
      activate(ctx, press.pressed, comp, true);
    }
  }

  /// Triggers button `w` (component `comp`): fires its command (press
  /// phase, `repeat` set for an auto-repeat) or sends its `actionEvent`.
  void activate(
    ref WidgetSystemContext ctx,
    Widget w,
    ButtonComponent comp,
    bool repeat
  ) {
    assert(
      comp.command.isNull || comp.actionEvent.isNull,
      "a button has either a command or an actionEvent"
    );
    if (comp.command.isNull) {
      emitButtonAction(ctx, w, comp.actionEvent);
      return;
    }
    comp.commandRegistry.fire(
      comp.command,
      CommandPayload(CommandPhase.press, repeat, CommandSource.button)
    );
  }

  /// Applies disabled/normal colours to visible buttons whose
  /// `inputEnabled` changed since their colours were last applied (a
  /// command button first takes its command's enabled state).
  void syncEnabledStates(VisibleWidgets widgets) {
    foreach (ref vw; widgets) {
      if (vw.widget is null) {
        continue;
      }
      auto comp = vw.widget.components.button;
      if (comp !is null) {
        syncCommandState(vw.widget, comp);
      }
      if (comp !is null && comp.syncEnabled(vw.widget)) {
        if (!vw.widget.inputEnabled) {
          if (press.pressed is vw.widget) {
            press.end();
            stopRepeat();
          }
          anim.remove(vw.widget, host);
        }
      }
      if (comp !is null) {
        comp.syncChecked(vw.widget);
      }
    }
  }

  /// Sets `w.inputEnabled` (and `comp.isChecked` when checkable) from the
  /// state of `comp.command` when the state model has a newer version.
  void syncCommandState(Widget w, ButtonComponent comp) {
    if (comp.commandTracker.isNull || !comp.commandTracker.get.update()) {
      return;
    }
    auto model = comp.commandTracker.get.getModel();
    const bool on = model.getEnabled(comp.command);
    if (w.inputEnabled != on) {
      w.inputEnabled = on;
      w.update(WidgetUpdateScope.visuals);
    }
    if (comp.isCheckable) {
      comp.isChecked = model.getChecked(comp.command);
    }
  }

  /// Cancels any active press and stops its repeat timer.
  void cancelActivePress(WidgetSystemHost fallbackHost) {
    Widget prev = press.end();
    stopRepeat();
    if (prev is null) {
      return;
    }
    auto prevComp = prev.components.button;
    if (prevComp !is null && prevComp.isPressed) {
      prevComp.isPressed = false;
      trackActiveButton(prev, fallbackHost);
    }
  }

  /// Returns the pressed widget's enabled component, or null (forgetting
  /// a press whose button got disabled or lost its component).
  ButtonComponent getPressedComponent() {
    if (press.pressed is null) {
      return null;
    }
    auto comp = press.pressed.components.button;
    if (comp is null || !press.pressed.inputEnabled) {
      press.end();
      stopRepeat();
      return null;
    }
    return comp;
  }

  void handleMouseButtonDown(in AppEvent event, ref WidgetSystemContext ctx) {
    if (event.getMouse().button != 1) {
      return;
    }
    const p = PointF(event.getMouse().x, event.getMouse().y);
    auto hitVw = press.hitTest(ctx, p);
    Widget hit = hitVw.isNull ? null : hitVw.get().widget;
    if (press.pressed !is null && press.pressed !is hit) {
      cancelActivePress(ctx.host);
    }
    if (hit is null) {
      return;
    }
    auto comp = hit.components.button;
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
      activate(ctx, w, comp, false);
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
    Widget w = h.getFocusedWidget();
    if (w is null || w.getReleased() || !w.inputEnabled ||
        w.components.button is null) {
      return null;
    }
    return w;
  }

  /// Returns the focused enabled button when activation key `k` applies to
  /// it (Space only while `focusVisible`), else null.
  Widget keyTargetButton(in AppEvent.KeyData k, ref WidgetSystemContext ctx) {
    Widget w = focusedButton(ctx);
    if (w is null) {
      return null;
    }
    const bool isSpace = k.key == Keycode.space ||
      k.scancode == Scancode.space;
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    return isSpace && !h.getFocusVisible() ? null : w;
  }

  /// Enter/Space on the focused button starts its press (like a primary
  /// mouse press). Returns true if the key was consumed.
  bool handleKeyDown(in AppEvent event, ref WidgetSystemContext ctx) {
    if (!isActivationKey(event.getKeyData())) {
      return false;
    }
    Widget w = keyTargetButton(event.getKeyData(), ctx);
    if (w is null) {
      return false;
    }
    if (press.pressed is w || event.getKeyData().repeat) {
      // Already held (auto-repeat or a second activation key).
      return true;
    }
    if (press.pressed !is null) {
      cancelActivePress(ctx.host);
    }
    beginPress(w, w.components.button, ctx);
    pressedByKey = true;
    pressScancode = event.getKeyData().scancode;
    return true;
  }

  /// Releasing the key that started a key press ends it and, for the
  /// `.release` trigger, sends the action if the button is still focused.
  /// Returns true if the key was consumed.
  bool handleKeyUp(in AppEvent event, ref WidgetSystemContext ctx) {
    if (!isActivationKey(event.getKeyData())) {
      return false;
    }
    if (isKeyPressActive() && event.getKeyData().scancode == pressScancode) {
      auto comp = getPressedComponent();
      if (comp is null) {
        return true;
      }
      Widget target = endPress(comp, ctx);
      if (comp.trigger == ButtonTrigger.release &&
          focusedButton(ctx) is target) {
        activate(ctx, target, comp, false);
      }
      return true;
    }
    return keyTargetButton(event.getKeyData(), ctx) !is null;
  }

  void handleMouseMotion(in AppEvent event, ref WidgetSystemContext ctx) {
    if (isKeyPressActive()) {
      return;
    }
    auto comp = getPressedComponent();
    if (comp is null) {
      return;
    }
    const p = PointF(event.getMouse().x, event.getMouse().y);
    auto hitVw = press.hitTest(ctx, p);
    const bool over = !hitVw.isNull && hitVw.get().widget is press.pressed;
    if (over != comp.isPressed) {
      comp.isPressed = over;
      trackActiveButton(press.pressed, ctx.host);
    }
  }

  void handleMouseButtonUp(in AppEvent event, ref WidgetSystemContext ctx) {
    if (event.getMouse().button != 1 || isKeyPressActive()) {
      return;
    }
    auto comp = getPressedComponent();
    if (comp is null) {
      return;
    }
    Widget target = endPress(comp, ctx);

    if (comp.trigger != ButtonTrigger.release) {
      return;
    }
    const p = PointF(event.getMouse().x, event.getMouse().y);
    auto hitVw = press.hitTest(ctx, p);
    if (!hitVw.isNull && hitVw.get().widget is target) {
      activate(ctx, target, comp, false);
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
      auto comp = w.components.button;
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
    comp.pressProgress = comp.pressTimer.getProgress();
    applyPressVisuals(w, comp);
    return !comp.pressTimer.isAtTarget(forward);
  }

  static void applyPressVisuals(Widget w, ButtonComponent comp) {
    const float t = comp.pressProgress;
    const rest = comp.restColors(true);
    applyBgAndBorderColors(
      w,
      lerpColor(rest.bg, comp.style.pressed.bg, t),
      lerpColor(rest.border, comp.style.pressed.border, t)
    );
    comp.applySink(w, cast(int) round(t * comp.style.sinkPx));
  }

package(yguilib):
  PressTracker press;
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
