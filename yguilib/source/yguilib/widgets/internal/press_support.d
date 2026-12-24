/**
 * press_support.d - Helpers of the press and animation systems: active widget
 * set, 60 FPS animation-timer driver, `PressState` and `HoverState` marking,
 * and activation keys.
 */
module yguilib.widgets.internal.press_support;

import yguilib.internal.allochelpers : ReusableArray;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.timers : invalidTimerId, TimerId, TimerIntervalMs, TimerMode;
import yguilib.widgets.widget : isEffectivelyVisible, Widget;
import yguilib.widgets.input_comp : HoverState, PressState;
import yguilib.widgets.system : WidgetSystem, WidgetSystemHost;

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

/// Shared 60 FPS animation-timer lifecycle and active-widget stepping driver.
struct WidgetAnimDriver {
  ActiveWidgets activeWidgets;
  TimerId animTimerId = invalidTimerId;

  /// Returns true when no widget is animating.
  bool empty() const nothrow @safe {
    return activeWidgets.empty;
  }

  /// Adds `w` to the active set without starting the timer.
  void track(Widget w) {
    activeWidgets.track(w);
  }

  /// Adds `w` and ensures the 60 FPS timer is running when `host` is non-null.
  void trackAndStart(Widget w, WidgetSystem sys, WidgetSystemHost host) {
    activeWidgets.track(w);
    ensureTimer(sys, host);
  }

  /// Removes `w` and stops the animation timer if no widgets remain active.
  void remove(Widget w, WidgetSystemHost host) {
    activeWidgets.remove(w);
    stopIfIdle(host);
  }

  /// Starts the 60 FPS repeat timer if widgets are active and not yet timed.
  void ensureTimer(WidgetSystem sys, WidgetSystemHost host) {
    assert(sys !is null, "sys must not be null");
    if (animTimerId == invalidTimerId &&
        !activeWidgets.empty &&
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

  /// Stops the animation timer when no active widgets remain.
  void stopIfIdle(WidgetSystemHost host) {
    if (activeWidgets.empty) {
      stopTimer(host);
    }
  }

  /// Drops invisible active widgets, invokes `onRemoved`, and stops if idle.
  void removeInvisible(
    WidgetSystemHost host,
    scope void delegate(Widget) onRemoved
  ) {
    activeWidgets.removeInvisible(onRemoved);
    stopIfIdle(host);
  }

  /// Steps active widgets in reverse order; removes settled ones and stops
  /// the timer when idle.
  void step(WidgetSystemHost host, scope bool delegate(Widget) stepWidget) {
    assert(stepWidget !is null, "stepWidget must not be null");
    for (ptrdiff_t i = cast(ptrdiff_t) activeWidgets.length - 1; i >= 0; --i) {
      Widget w = activeWidgets[i];
      if (!stepWidget(w)) {
        activeWidgets.removeAt(cast(size_t) i);
      }
    }
    stopIfIdle(host);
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

/// Returns the `HoverState` nearest at or above `w`, or null if there is none.
/// `w` is allowed to be null.
HoverState hoverStateFromWidget(Widget w) {
  for (Widget cur = w; cur !is null; cur = cur.getParent()) {
    if (cur.components.hoverState !is null) {
      return cur.components.hoverState;
    }
  }
  return null;
}

/// The one `HoverState` that is hovered.
struct HoverMark {
  /// Moves the mark to `next` (null = none). When that changes something,
  /// requests an update through `host` (allowed to be null: no request).
  void moveTo(HoverState next, WidgetSystemHost host) {
    if (next is fState) {
      return;
    }
    if (fState !is null) {
      fState.isHovered = false;
    }
    fState = next;
    if (fState !is null) {
      fState.isHovered = true;
      fState.wasEntered = true;
    }
    if (host !is null) {
      host.sendAppEvent(AppEvent.makeNoRepeatUpdate());
    }
  }

  /// Returns true if `state` (allowed to be null) is the hovered one.
  bool isAt(const HoverState state) const nothrow @safe @nogc {
    return state !is null && state is fState;
  }

private:
  HoverState fState;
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

// Unit tests for ActiveWidgets
unittest {
  auto first = new Widget(1);
  auto second = new Widget(2);
  ActiveWidgets active;
  assert(active.empty);
  active.track(null);
  assert(active.empty);
  active.track(first);
  active.track(first);
  active.track(second);
  assert(active.length == 2);
  assert(active[0] is first);
  active.remove(first);
  assert(active.length == 1);
  assert(active[0] is second);
  active.track(first);
  second.visible = false;
  Widget[] dropped;
  active.removeInvisible((Widget w) { dropped ~= w; });
  assert(dropped.length == 1 && dropped[0] is second);
  assert(active.length == 1 && active[0] is first);
  active.removeAt(0);
  assert(active.empty);
}
