/**
 * checkbox_system.d - `CheckboxSystem`: `WidgetSystem` driving pointer and
 * keyboard activation and `CommandStateModel` sync for widgets carrying a
 * `CheckboxComponent` (see `yguilib.widgets.checkbox_comp`).
 */
module yguilib.widgets.internal.checkbox_system;

import yguilib.commands.registry : CommandPayload, CommandPhase, CommandSource;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.internal.common : hitTestTopmost;
import yguilib.render.render_types : PointF;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.checkbox_comp : CheckboxComponent;
import yguilib.widgets.internal.press_support : emitButtonAction, PressTracker;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidgets;

package(yguilib):

/// WidgetSystem driving interaction and command sync of checkboxes.
final class CheckboxSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.capture |
      SystemPhase.event |
      SystemPhase.preLayout |
      SystemPhase.postLayout;
  }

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
      handleWindowMouseLeave();
      break;
    default:
      break;
    }
    return SystemEventResult(false, false);
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    syncStates(ctx.getPreLayoutWidgets());
  }

  override void postLayout(ref WidgetSystemContext ctx) {
    syncStates(ctx.visibleWidgets);
    press.forgetInvisible();
  }

  override void onWidgetReleased(Widget w) {
    if (w is null) {
      return;
    }
    press.forget(w);
  }

private:
  PressTracker press;
  bool pressedByKey = false;
  Scancode pressScancode;

  void syncStates(VisibleWidgets widgets) {
    foreach (ref vw; widgets) {
      if (vw.widget is null) {
        continue;
      }
      auto comp = vw.widget.components.checkbox;
      if (comp is null) {
        continue;
      }
      syncCommandState(vw.widget, comp);
      if (comp.syncEnabled(vw.widget) && !vw.widget.inputEnabled) {
        if (press.pressed is vw.widget) {
          press.end();
        }
      }
    }
  }

  void syncCommandState(Widget w, CheckboxComponent comp) {
    if (comp.commandTracker.isNull || !comp.commandTracker.get.update()) {
      return;
    }
    auto model = comp.commandTracker.get.getModel();
    const bool on = model.getEnabled(comp.command);
    if (w.inputEnabled != on) {
      w.inputEnabled = on;
      w.update(WidgetUpdateScope.visuals);
    }
    const bool chk = model.getChecked(comp.command);
    if (comp.checked != chk) {
      comp.checked = chk;
      w.update(WidgetUpdateScope.visuals);
    }
  }

  void activate(ref WidgetSystemContext ctx, Widget w, CheckboxComponent comp) {
    assert(
      comp.command.isNull || comp.actionEvent.isNull,
      "a checkbox has either a command or an actionEvent"
    );
    if (comp.command.isNull) {
      emitButtonAction(ctx, w, comp.actionEvent);
      return;
    }
    comp.commandRegistry.fire(
      comp.command,
      CommandPayload(CommandPhase.press, false, CommandSource.button)
    );
  }

  void setPressedVisual(Widget w, CheckboxComponent comp, bool pressed) {
    if (comp.isPressed != pressed) {
      comp.isPressed = pressed;
      w.update(WidgetUpdateScope.visuals);
    }
  }

  void cancelActivePress() {
    Widget prev = press.end();
    if (prev is null) {
      return;
    }
    auto comp = prev.components.checkbox;
    if (comp !is null) {
      setPressedVisual(prev, comp, false);
    }
  }

  CheckboxComponent getPressedComponent() {
    if (press.pressed is null) {
      return null;
    }
    auto comp = press.pressed.components.checkbox;
    if (comp is null || !press.pressed.inputEnabled) {
      press.end();
      return null;
    }
    return comp;
  }

  bool isKeyPressActive() const nothrow @safe {
    return pressedByKey && press.pressed !is null;
  }

  Widget focusedCheckbox(ref WidgetSystemContext ctx) {
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (h is null) {
      return null;
    }
    Widget w = h.getFocusedWidget();
    if (w is null || w.getReleased() || !w.inputEnabled ||
        w.components.checkbox is null) {
      return null;
    }
    return w;
  }

  static bool isActivationKey(in AppEvent.KeyData k) {
    if ((k.mod & (Keymod.ctrl | Keymod.alt | Keymod.gui)) != 0) {
      return false;
    }
    return k.key == Keycode.return_ || k.scancode == Scancode.return_ ||
      k.key == Keycode.kpEnter || k.scancode == Scancode.kpEnter ||
      k.key == Keycode.space || k.scancode == Scancode.space;
  }

  bool handleKeyDown(in AppEvent event, ref WidgetSystemContext ctx) {
    if (!isActivationKey(event.getKeyData())) {
      return false;
    }
    Widget w = focusedCheckbox(ctx);
    if (w is null) {
      return false;
    }
    if (press.pressed is w || event.getKeyData().repeat) {
      return true;
    }
    if (press.pressed !is null) {
      cancelActivePress();
    }
    auto comp = w.components.checkbox;
    setPressedVisual(w, comp, true);
    press.begin(w);
    pressedByKey = true;
    pressScancode = event.getKeyData().scancode;
    return true;
  }

  bool handleKeyUp(in AppEvent event, ref WidgetSystemContext ctx) {
    if (!isActivationKey(event.getKeyData())) {
      return false;
    }
    if (isKeyPressActive() && event.getKeyData().scancode == pressScancode) {
      auto comp = getPressedComponent();
      if (comp is null) {
        return true;
      }
      Widget target = press.end();
      setPressedVisual(target, comp, false);
      if (focusedCheckbox(ctx) is target) {
        activate(ctx, target, comp);
      }
      return true;
    }
    return focusedCheckbox(ctx) !is null;
  }

  void handleMouseButtonDown(in AppEvent event, ref WidgetSystemContext ctx) {
    if (event.getMouse().button != 1) {
      return;
    }
    const p = PointF(event.getMouse().x, event.getMouse().y);
    auto hitVw = hitTestTopmost(ctx, p);
    Widget hit = hitVw.isNull ? null : hitVw.get().widget;
    if (press.pressed !is null && press.pressed !is hit) {
      cancelActivePress();
    }
    if (hit is null) {
      return;
    }
    auto comp = hit.components.checkbox;
    if (comp is null || !hit.inputEnabled) {
      return;
    }
    setPressedVisual(hit, comp, true);
    press.begin(hit);
    pressedByKey = false;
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
    auto hitVw = hitTestTopmost(ctx, p);
    const bool over = !hitVw.isNull && hitVw.get().widget is press.pressed;
    setPressedVisual(press.pressed, comp, over);
  }

  void handleMouseButtonUp(in AppEvent event, ref WidgetSystemContext ctx) {
    if (event.getMouse().button != 1 || isKeyPressActive()) {
      return;
    }
    auto comp = getPressedComponent();
    if (comp is null) {
      return;
    }
    Widget target = press.end();
    setPressedVisual(target, comp, false);
    const p = PointF(event.getMouse().x, event.getMouse().y);
    auto hitVw = hitTestTopmost(ctx, p);
    if (!hitVw.isNull && hitVw.get().widget is target) {
      activate(ctx, target, comp);
    }
  }

  void handleWindowMouseLeave() {
    if (isKeyPressActive()) {
      return;
    }
    cancelActivePress();
  }
}
