/**
 * press_support.d - Helpers of the press and animation systems: active widget
 * set, `PressState` and `HoverState` marking, activation keys, and the default
 * button of a dialog.
 */
module yguilib.widgets.internal.press_support;

import yguilib.internal.allochelpers : ReusableArray;
import yguilib.internal.common : isModalRoot, scopeRootFromRoot;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.widgets.widget : isEffectivelyVisible, Widget;
import yguilib.widgets.input_comp : HoverState, PressState;
import yguilib.widgets.system : WidgetSystemHost;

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

  /// Calls `stepWidget` for each tracked widget (iterates backwards) and drops
  /// those for which it returns false.
  void step(scope bool delegate(Widget) stepWidget) {
    assert(stepWidget !is null, "stepWidget must not be null");
    for (ptrdiff_t i = cast(ptrdiff_t) items.length - 1; i >= 0; --i) {
      if (!stepWidget(items[i])) {
        items.removeAt(cast(size_t) i);
      }
    }
  }

private:
  ReusableArray!Widget items;
}

/// Returns true if the `Focus` nearest at or above `w` has visible focus.
/// `w` is allowed to be null.
bool hasVisibleFocus(Widget w) {
  for (; w !is null; w = w.getParent()) {
    if (w.components.focus !is null) {
      return w.components.focus.focusVisible;
    }
  }
  return false;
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
  return isEnterKey(k) || isSpaceKey(k);
}

/// Returns true for the Enter and keypad Enter keys, with any modifiers.
bool isEnterKey(in AppEvent.KeyData k) {
  return k.key == Keycode.return_ || k.scancode == Scancode.return_ ||
    k.key == Keycode.kpEnter || k.scancode == Scancode.kpEnter;
}

/// Returns true for the Space key, with any modifiers.
bool isSpaceKey(in AppEvent.KeyData k) {
  return k.key == Keycode.space || k.scancode == Scancode.space;
}

/// Returns the visible, enabled `DefaultButton` with a `PressAction` inside the
/// active modal root of the window root `root` (allowed to be null), or null
/// if there is no such button or no modal root.
Widget defaultButtonFromRoot(Widget root) {
  Widget scopeRoot = scopeRootFromRoot(root);
  if (scopeRoot is null || !isModalRoot(scopeRoot)) {
    return null;
  }
  return defaultButtonIn(scopeRoot);
}

/// Returns the first usable default button in the subtree of `w`, or null.
Widget defaultButtonIn(Widget w) {
  if (w.getReleased() || !w.visible || !w.inputEnabled) {
    return null;
  }
  if (w.components.defaultButton !is null &&
      w.components.pressAction !is null) {
    return w;
  }
  foreach (child; w.getChildren()) {
    Widget found = defaultButtonIn(child);
    if (found !is null) {
      return found;
    }
  }
  return null;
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
