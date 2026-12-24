/**
 * press_support.d - Press/animation tracking helpers for `ButtonSystem`:
 * active widget set, 60 FPS animation-timer driver, primary-press hit
 * tracking and view-event emission.
 */
module yguilib.widgets.internal.press_support;

import std.typecons : Nullable;
import yguilib.internal.allochelpers : ReusableArray;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.internal.common : hitTestTopmost;
import yguilib.render.render_types : PointF;
import yguilib.timers : invalidTimerId, TimerId, TimerIntervalMs, TimerMode;
import yguilib.widgets.widget : isEffectivelyVisible, Widget;
import yguilib.widgets.input_comp : PressState;
import yguilib.widgets.system : WidgetSystem, WidgetSystemContext,
  WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidget;
import yguilib.widgets.widget_view : passViewEvent;

package(yguilib):

/// Set of widgets with ongoing per-widget work (e.g. running animations).
struct ActiveWidgets {
  /// Adds `w` once; null is allowed and ignored.
  void track(Widget w) {
    if (w is null) {
      return;
    }
    items.addUnique(w);
  }

  /// Removes `w` if present; null is allowed and ignored.
  void remove(Widget w) {
    if (w is null) {
      return;
    }
    items.removeFirst(w);
  }

  /// Returns true when no widget is tracked.
  @property bool empty() const nothrow @safe {
    return items.empty;
  }

  /// Returns the number of tracked widgets.
  @property size_t length() const nothrow @safe {
    return items.length;
  }

  /// Returns the tracked widget at `idx`.
  Widget opIndex(size_t idx) {
    return items[idx];
  }

  /// Removes the tracked widget at `idx`.
  void removeAt(size_t idx) {
    items.removeAt(idx);
  }

  /// Drops widgets that are not effectively visible, calling `onRemoved`
  /// for each dropped widget (iterates backwards).
  void removeInvisible(scope void delegate(Widget) onRemoved) {
    assert(onRemoved !is null, "onRemoved must not be null");
    for (ptrdiff_t i = cast(ptrdiff_t) items.length - 1; i >= 0; --i) {
      Widget w = items[i];
      if (!isEffectivelyVisible(w)) {
        items.removeAt(cast(size_t) i);
        onRemoved(w);
      }
    }
  }

private:
  ReusableArray!Widget items;
}

/// Shared 60 FPS animation-timer lifecycle and active-button stepping driver.
struct ButtonAnimDriver {
  ActiveWidgets activeButtons;
  TimerId animTimerId = invalidTimerId;

  /// Returns true when no button is actively animating.
  bool empty() const nothrow @safe {
    return activeButtons.empty;
  }

  /// Adds `w` to the active set without starting the timer.
  void track(Widget w) {
    activeButtons.track(w);
  }

  /// Adds `w` and ensures the 60 FPS timer is running when `host` is non-null.
  void trackAndStart(Widget w, WidgetSystem sys, WidgetSystemHost host) {
    activeButtons.track(w);
    ensureTimer(sys, host);
  }

  /// Removes `w` and stops the animation timer if no buttons remain active.
  void remove(Widget w, WidgetSystemHost host) {
    activeButtons.remove(w);
    stopIfIdle(host);
  }

  /// Starts the 60 FPS repeat timer if buttons are active and not yet timed.
  void ensureTimer(WidgetSystem sys, WidgetSystemHost host) {
    assert(sys !is null, "sys must not be null");
    if (animTimerId == invalidTimerId &&
        !activeButtons.empty &&
        host !is null) {
      animTimerId = host.startSystemTimer(
        sys, TimerIntervalMs.fps60, TimerMode.repeat
      );
    }
  }

  /// Stops the animation timer if running and resets `animTimerId`.
  void stopTimer(WidgetSystemHost host) {
    if (animTimerId != invalidTimerId && host !is null) {
      host.stopTimer(animTimerId);
    }
    animTimerId = invalidTimerId;
  }

  /// Stops the animation timer when no active buttons remain.
  void stopIfIdle(WidgetSystemHost host) {
    if (activeButtons.empty) {
      stopTimer(host);
    }
  }

  /// Drops invisible active buttons, invokes `onRemoved`, and stops if idle.
  void removeInvisible(
    WidgetSystemHost host,
    scope void delegate(Widget) onRemoved
  ) {
    activeButtons.removeInvisible(onRemoved);
    stopIfIdle(host);
  }

  /// Steps active buttons in reverse order; removes settled ones and stops
  /// the timer when idle.
  void step(WidgetSystemHost host, scope bool delegate(Widget) stepWidget) {
    assert(stepWidget !is null, "stepWidget must not be null");
    for (ptrdiff_t i = cast(ptrdiff_t) activeButtons.length - 1; i >= 0; --i) {
      Widget w = activeButtons[i];
      if (!stepWidget(w)) {
        activeButtons.removeAt(cast(size_t) i);
      }
    }
    stopIfIdle(host);
  }
}

/// Tracks the button pressed by the primary mouse button until release.
struct PressTracker {
  /// Currently pressed widget, or null.
  Widget pressed = null;

  /// Returns the topmost visible `handleInput` widget at `p` if it carries
  /// a `ButtonComponent`, or a null `Nullable!VisibleWidget` if none or
  /// occluded.
  static Nullable!VisibleWidget hitTest(
    ref WidgetSystemContext ctx,
    PointF p
  ) {
    auto hit = hitTestTopmost(ctx, p);
    if (!hit.isNull && hit.get().widget.components.button !is null) {
      return hit;
    }
    return Nullable!VisibleWidget.init;
  }

  /// Starts tracking `w` as pressed.
  void begin(Widget w) {
    assert(w !is null, "w must not be null");
    pressed = w;
  }

  /// Returns the pressed widget (may be null) and stops tracking it.
  Widget end() {
    Widget w = pressed;
    pressed = null;
    return w;
  }

  /// Stops tracking if `w` is the pressed widget.
  void forget(Widget w) {
    if (pressed is w) {
      pressed = null;
    }
  }

  /// Stops tracking if the pressed widget is no longer effectively visible.
  void forgetInvisible() {
    if (pressed !is null && !isEffectivelyVisible(pressed)) {
      pressed = null;
    }
  }
}

/// Returns the `PressState` nearest at or above `w`, or null if there is none.
/// `w` is allowed to be null.
PressState pressStateFromWidget(Widget w) {
  for (; w !is null; w = w.getParent()) {
    if (w.components.pressState !is null) {
      return w.components.pressState;
    }
  }
  return null;
}

/// The one `PressState` an input system currently marks as pressed through its
/// flag `flag` (`"byMouse"` or `"byKey"`).
struct PressMark(string flag) {
  /// Moves the mark to `next` (null = none). When that changes something,
  /// requests an update through `host` (allowed to be null: no request).
  void moveTo(PressState next, WidgetSystemHost host) {
    if (next is fState) {
      return;
    }
    if (fState !is null) {
      __traits(getMember, fState, flag) = false;
    }
    fState = next;
    if (fState !is null) {
      __traits(getMember, fState, flag) = true;
    }
    if (host !is null) {
      host.sendAppEvent(AppEvent.makeNoRepeatUpdate());
    }
  }

  /// True while a `PressState` is marked.
  bool isActive() const nothrow @safe @nogc {
    return fState !is null;
  }

private:
  PressState fState;
}

/// Returns true for an Enter, keypad Enter or Space key without Ctrl, Alt or
/// Gui.
bool isActivationKey(in AppEvent.KeyData k) {
  if ((k.mod & (Keymod.ctrl | Keymod.alt | Keymod.gui)) != 0) {
    return false;
  }
  return k.key == Keycode.return_ || k.scancode == Scancode.return_ ||
    k.key == Keycode.kpEnter || k.scancode == Scancode.kpEnter ||
    isSpaceKey(k);
}

/// Returns true for the Space key, with any modifiers.
bool isSpaceKey(in AppEvent.KeyData k) {
  return k.key == Keycode.space || k.scancode == Scancode.space;
}

/// Sends a view event `actionEvent` targeting `target` through `ctx.host`,
/// bubbling it through parent ViewComponents (`passViewEvent`) so composite
/// views can rename or suppress it.
/// No-op when `ctx.host` is null or `actionEvent` is null.
void emitButtonAction(
  ref WidgetSystemContext ctx,
  Widget target,
  EventId actionEvent
) {
  assert(target !is null, "target must not be null");
  if (ctx.host is null || actionEvent.isNull) {
    return;
  }
  auto ev = ViewAppEventBuilder(actionEvent)
    .widget(target)
    .build();
  passViewEvent(ctx.host, target, ev);
}

// Unit tests for ActiveWidgets, PressTracker and emitButtonAction
unittest {
  import yguilib.events.app_event : AppEvent;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.button_comp : ButtonComponent;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;

  auto testUi = new UiSystemImpl(null);
  auto btn = testUi.makeWidget();
  btn.handleInput = true;
  btn.components.button = new ButtonComponent();
  auto named = testUi.makeWidget();
  named.handleInput = true;
  named.components.button = new ButtonComponent();

  // ActiveWidgets track/remove/removeInvisible
  ActiveWidgets active;
  assert(active.empty);
  active.track(null);
  assert(active.empty);
  active.track(btn);
  active.track(btn);
  active.track(named);
  assert(active.length == 2);
  assert(active[0] is btn);
  active.remove(btn);
  assert(active.length == 1);
  assert(active[0] is named);
  active.track(btn);
  named.visible = false;
  Widget[] dropped;
  active.removeInvisible((Widget w) { dropped ~= w; });
  assert(dropped.length == 1 && dropped[0] is named);
  assert(active.length == 1 && active[0] is btn);
  active.removeAt(0);
  assert(active.empty);

  // PressTracker begin/end/forget/forgetInvisible/hitTest + occlusion
  auto plain = testUi.makeWidget();
  plain.handleInput = true;
  auto glassOverlay = testUi.makeWidget();
  glassOverlay.handleInput = false;
  auto modalOverlay = testUi.makeWidget();
  modalOverlay.handleInput = true;

  WidgetSystemContext ctx;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(5, 5, 90, 30), false, RectF.init),
    VisibleWidget(glassOverlay, RectF(5, 5, 90, 30), false, RectF.init),
    VisibleWidget(plain, RectF(200, 5, 90, 30), false, RectF.init),
  ];
  PressTracker press;
  auto hit = press.hitTest(ctx, PointF(10, 10));
  assert(!hit.isNull && hit.get().widget is btn);
  assert(press.hitTest(ctx, PointF(0, 0)).isNull);
  // A hit widget without a ButtonComponent is not a button hit.
  assert(press.hitTest(ctx, PointF(210, 10)).isNull);

  ctx.visibleWidgets ~= VisibleWidget(
    modalOverlay, RectF(5, 5, 90, 30), false, RectF.init
  );
  assert(press.hitTest(ctx, PointF(10, 10)).isNull);
  press.begin(btn);
  assert(press.pressed is btn);
  assert(press.end() is btn);
  assert(press.pressed is null);
  assert(press.end() is null);
  press.begin(btn);
  press.forget(named);
  assert(press.pressed is btn);
  press.forget(btn);
  assert(press.pressed is null);
  press.begin(named);
  press.forgetInvisible();
  assert(press.pressed is null);

  // emitButtonAction sends one view event; nothing for empty name/no host
  auto host = new MockWidgetSystemHost();
  const click = host.evId("click");
  emitButtonAction(ctx, btn, click);
  ctx.host = host;
  emitButtonAction(ctx, btn, EventId.init);
  assert(host.sentEvents.length == 0);
  emitButtonAction(ctx, btn, click);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getKind() == AppEvent.Kind.view);
  assert(host.sentEvents[0].getView().id == click);
  assert(host.sentEvents[0].getView().widget is btn);
}
