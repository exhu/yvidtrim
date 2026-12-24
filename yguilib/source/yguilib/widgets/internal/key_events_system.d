/**
 * key_events_system.d - `KeyEventsSystem`: turns keys into the view events of
 * `KeyEvents` components.
 */
module yguilib.widgets.internal.key_events_system;

import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.internal.common : scopeRootFromRoot;
import yguilib.widgets.input_comp : KeyEvents;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidgets;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget;
import yguilib.widgets.widget_view : passViewEvent;

package(yguilib):

/**
 * Finds the control that a key belongs to within the current focus scope
 * (`scopeRootFromRoot`), sends the event of its binding and consumes the key.
 *
 * - Capture pass, before controllers and command bindings: from the focused
 *   widget upwards, the first `KeyEvents` with `capturesFocused` and a
 *   matching key.
 * - Bubble pass, after controllers: the same walk over the other components,
 *   then the ones with `worksUnfocused` among the visible widgets: the topmost
 *   preferred one, else the topmost one.
 * - A component is skipped while inactive or while its widget or its target is
 *   released, hidden or disabled.
 * - Nothing happens while a viewport is captured.
 */
final class KeyEventsSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override int getPriority() const nothrow @safe {
    return keyEventsSystemPriority;
  }

  override int getCapturePriority() const nothrow @safe {
    return keyEventsCapturePriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.capture | SystemPhase.event;
  }

  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    return handleKey(event, ctx, true);
  }

  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    return handleKey(event, ctx, false);
  }

private:
  /// Binding that takes a key.
  struct Match {
    /// Widget sending the event; null if nothing matches.
    Widget target;
    KeyEvents.Binding binding;
  }

  SystemEventResult handleKey(
    in AppEvent event,
    ref WidgetSystemContext ctx,
    bool isCapture
  ) {
    if (event.getKind() != AppEvent.Kind.keyDown) {
      return SystemEventResult(false, false);
    }
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (h is null || h.getCapturedWidget() !is null) {
      return SystemEventResult(false, false);
    }
    Widget scopeRoot = scopeRootFromRoot(ctx.root);
    if (ctx.root !is null && scopeRoot is null) {
      return SystemEventResult(false, false);
    }
    const AppEvent.KeyData k = event.getKeyData();
    Match m = findFocused(k, h.getFocusedWidget(), scopeRoot, isCapture);
    if (m.target is null && !isCapture) {
      m = findUnfocused(k, ctx.visibleWidgets, scopeRoot);
    }
    if (m.target is null) {
      return SystemEventResult(false, false);
    }
    if (!k.repeat || m.binding.repeats) {
      passViewEvent(
        h, m.target,
        ViewAppEventBuilder(m.binding.event).widget(m.target).build()
      );
    }
    return SystemEventResult(true, false);
  }

  /// Walks from `focused` (allowed to be null) up to `scopeRoot` (null =
  /// unscoped), over the components with `capturesFocused == isCapture`.
  static Match findFocused(
    in AppEvent.KeyData k,
    Widget focused,
    Widget scopeRoot,
    bool isCapture
  ) {
    for (Widget w = focused; w !is null; w = w.getParent()) {
      const keys = w.components.keyEvents;
      if (keys !is null && keys.capturesFocused == isCapture) {
        Match m = matchFromWidget(w, k, scopeRoot);
        if (m.target !is null) {
          return m;
        }
      }
      if (w is scopeRoot) {
        break;
      }
    }
    return Match.init;
  }

  static Match findUnfocused(
    in AppEvent.KeyData k,
    VisibleWidgets visible,
    Widget scopeRoot
  ) {
    Match topmost;
    foreach_reverse (ref vw; visible) {
      const keys = vw.widget.components.keyEvents;
      if (keys is null || !keys.worksUnfocused) {
        continue;
      }
      Match m = matchFromWidget(vw.widget, k, scopeRoot);
      if (m.target is null) {
        continue;
      }
      if (keys.isPreferred) {
        return m;
      }
      if (topmost.target is null) {
        topmost = m;
      }
    }
    return topmost;
  }

  /// Returns the binding of the `KeyEvents` of `owner` that takes `k`, if the
  /// component is usable and its target is within `scopeRoot`.
  static Match matchFromWidget(
    Widget owner,
    in AppEvent.KeyData k,
    Widget scopeRoot
  ) {
    KeyEvents keys = owner.components.keyEvents;
    if (!keys.isActive || !isUsable(owner)) {
      return Match.init;
    }
    Widget target = keys.target !is null ? keys.target : owner;
    if (!isUsable(target) || (scopeRoot !is null && target !is scopeRoot &&
        !target.isChildOf(scopeRoot))) {
      return Match.init;
    }
    foreach (ref binding; keys.bindings) {
      if (binding.chord.matches(k)) {
        return Match(target, binding);
      }
    }
    return Match.init;
  }

  static bool isUsable(Widget w) {
    return !w.getReleased() && isEffectivelyVisible(w) &&
      isEffectivelyEnabled(w);
  }
}

version (unittest) {
  import yguilib.events.event_id : EventId;
  import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.input_comp : Focus;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost, WidgetFixture;
  import yguilib.widgets.visible : VisibleWidget;

  /// A root with two sibling controls, the first one holding a nested one.
  /// Each takes `j`, with an event of its own.
  private final class KeysFixture {
    WidgetFixture fix;
    MockWidgetSystemHost host;
    KeyEventsSystem sys;
    Widget root, outer, inner, other, leaf;

    this() {
      fix = new WidgetFixture();
      host = new MockWidgetSystemHost();
      sys = new KeyEventsSystem();
      root = fix.makeRootWithRect(RectF(0, 0, 400, 300));
      outer = fix.makeChildWithRect(root, RectF(0, 0, 200, 300));
      inner = fix.makeChildWithRect(outer, RectF(0, 0, 100, 100));
      leaf = fix.makeChildWithRect(inner, RectF(0, 0, 50, 20));
      other = fix.makeChildWithRect(root, RectF(200, 0, 200, 300));
      foreach (i, w; [outer, inner, other]) {
        auto keys = new KeyEvents();
        keys.bindings = [KeyEvents.Binding(
          KeyChord(Keycode.j, Scancode.j, 0), EventId(cast(uint) i + 1), false
        )];
        keys.worksUnfocused = true;
        w.components.keyEvents = keys;
      }
    }

    /// Sends `j` to one pass. Returns the widget that sent the event, or null
    /// if the key was not consumed.
    Widget press(bool isCapture, bool isRepeat) {
      WidgetSystemContext ctx;
      ctx.host = host;
      ctx.root = root;
      foreach (w; [root, outer, inner, leaf, other]) {
        if (isEffectivelyVisible(w)) {
          ctx.visibleWidgets ~= VisibleWidget(w, w.rect);
        }
      }
      host.sentEvents = null;
      const AppEvent ev = AppEvent.keyEvent(
        AppEvent.Kind.keyDown,
        AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, isRepeat)
      );
      const res = isCapture
        ? sys.handleCaptureEvent(ev, ctx) : sys.handleEvent(ev, ctx);
      if (!res.consumed) {
        assert(host.sentEvents.length == 0);
        return null;
      }
      if (host.sentEvents.length == 0) {
        return null;
      }
      assert(host.sentEvents.length == 1);
      return cast(Widget) host.sentEvents[0].getView().widget;
    }
  }
}

// Focus inside, nested controls and the capture pass.
unittest {
  auto f = new KeysFixture();
  assert(f.sys.getPriority() == WidgetSystem.keyEventsSystemPriority);
  assert(f.sys.getCapturePriority() == WidgetSystem.keyEventsCapturePriority);
  assert(f.sys.getPhases() == (SystemPhase.capture | SystemPhase.event));

  f.host.focusWidget(f.leaf);
  assert(f.press(false, false) is f.inner);
  // Without `capturesFocused` the capture pass leaves the key alone.
  assert(f.press(true, false) is null);
  f.outer.components.keyEvents.capturesFocused = true;
  assert(f.press(true, false) is f.outer);
  // The bubble pass skips the capturing one.
  assert(f.press(false, false) is f.inner);
  f.inner.components.keyEvents.capturesFocused = true;
  assert(f.press(true, false) is f.inner);

  f.host.focusWidget(f.other);
  assert(f.press(false, false) is f.other);
  assert(f.press(true, false) is null);
}

// Unfocused: the preferred control, else the topmost one.
unittest {
  auto f = new KeysFixture();
  assert(f.press(true, false) is null);
  assert(f.press(false, false) is f.other);
  f.inner.components.keyEvents.isPreferred = true;
  assert(f.press(false, false) is f.inner);
  f.inner.components.keyEvents.worksUnfocused = false;
  assert(f.press(false, false) is f.other);
}

// Modal scope: controls outside it get no keys, focused or not.
unittest {
  auto f = new KeysFixture();
  f.outer.components.focus = new Focus();
  f.outer.components.focus.modalRoot = true;
  f.outer.components.keyEvents.capturesFocused = true;
  assert(f.press(false, false) is f.inner);
  f.host.focusWidget(f.other);
  f.other.components.keyEvents.capturesFocused = true;
  assert(f.press(true, false) is null);
  assert(f.press(false, false) is f.inner);
  f.root.visible = false;
  assert(f.press(false, false) is null);
}

// Hidden, disabled and inactive components, and an unusable target.
unittest {
  auto f = new KeysFixture();
  f.host.focusWidget(f.leaf);
  f.inner.visible = false;
  assert(f.press(false, false) is f.outer);
  f.inner.visible = true;
  f.inner.inputEnabled = false;
  assert(f.press(false, false) is f.outer);
  f.inner.inputEnabled = true;
  f.inner.components.keyEvents.isActive = false;
  assert(f.press(false, false) is f.outer);

  f.outer.components.keyEvents.target = f.leaf;
  assert(f.press(false, false) is f.leaf);
  f.leaf.visible = false;
  assert(f.press(false, false) is f.other);
}

// A repeated key, a captured viewport and a key without a binding.
unittest {
  auto f = new KeysFixture();
  // Consumed without an event.
  WidgetSystemContext ctx;
  ctx.host = f.host;
  ctx.root = f.root;
  ctx.visibleWidgets = [VisibleWidget(f.other, f.other.rect)];
  const AppEvent repeated = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, true)
  );
  assert(f.sys.handleEvent(repeated, ctx).consumed);
  assert(f.host.sentEvents.length == 0);
  f.other.components.keyEvents.bindings[0].repeats = true;
  assert(f.press(false, true) is f.other);

  f.host.capturedWidget = f.other;
  assert(f.press(false, false) is null);
  f.host.capturedWidget = null;

  assert(!f.sys.handleEvent(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.q, Scancode.q, 0, false)
  ), ctx).consumed);
}
