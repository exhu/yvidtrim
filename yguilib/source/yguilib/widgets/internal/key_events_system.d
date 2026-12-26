/**
 * key_events_system.d - `KeyEventsSystem`: turns keys into the view events of
 * `KeyEvents` components.
 */
module yguilib.widgets.internal.key_events_system;

import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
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
 * True if a `KeyEvents` with `capturesFocused` and `anyKey`, at or above
 * `focused` (allowed to be null) within `scopeRoot` (null = unscoped), is
 * usable. `KeyEventsSystem` then takes every key but the modifiers, so
 * `FocusSystem`, which runs earlier, must leave Tab and F6 alone.
 */
bool capturesAnyKey(Widget focused, Widget scopeRoot) {
  for (Widget w = focused; w !is null; w = w.getParent()) {
    const keys = w.components.keyEvents;
    if (keys !is null && keys.capturesFocused && !keys.anyKey.isNull &&
        KeyEventsSystem.usableTarget(w, scopeRoot) !is null) {
      return true;
    }
    if (w is scopeRoot) {
      break;
    }
  }
  return false;
}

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
 * - A component with `KeyEvents.typed` matches the keys that type a character,
 *   after its own bindings.
 * - A component with `KeyEvents.anyKey` matches every key that is not only a
 *   modifier, after its own bindings and `typed`.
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
    /// Payload of `KeyEvents.typed`; `Keycode.unknown` for no payload.
    Keycode typedKey;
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
      auto builder = ViewAppEventBuilder(m.binding.event).widget(m.target);
      if (m.typedKey != Keycode.unknown) {
        builder = builder.payload(m.typedKey);
      }
      passViewEvent(h, m.target, builder.build());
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
    Widget target = usableTarget(owner, scopeRoot);
    if (target is null) {
      return Match.init;
    }
    KeyEvents keys = owner.components.keyEvents;
    foreach (ref binding; keys.bindings) {
      if (binding.chord.matches(k)) {
        return Match(target, binding);
      }
    }
    if (!keys.typed.isNull) {
      const Keycode typedKey = typedKeyFromKeyData(k);
      if (typedKey != Keycode.unknown) {
        return Match(
          target, KeyEvents.Binding(KeyChord.init, keys.typed, true), typedKey
        );
      }
    }
    if (!keys.anyKey.isNull && !isModifierKey(k)) {
      return Match(
        target, KeyEvents.Binding(KeyChord.init, keys.anyKey, false)
      );
    }
    return Match.init;
  }

  /// Returns the widget that sends the events of the `KeyEvents` of `owner`,
  /// or null if the component is not usable or the widget is not within
  /// `scopeRoot` (null = unscoped).
  static Widget usableTarget(Widget owner, Widget scopeRoot) {
    KeyEvents keys = owner.components.keyEvents;
    if (!keys.isActive || !isUsable(owner)) {
      return null;
    }
    Widget target = keys.target !is null ? keys.target : owner;
    if (!isUsable(target) || (scopeRoot !is null && target !is scopeRoot &&
        !target.isChildOf(scopeRoot))) {
      return null;
    }
    return target;
  }

  static bool isUsable(Widget w) {
    return !w.getReleased() && isEffectivelyVisible(w) &&
      isEffectivelyEnabled(w);
  }
}

private:

/// Returns the key code of the character that `k` types, or `Keycode.unknown`
/// if it types none or is pressed with Ctrl, Alt or Gui.
Keycode typedKeyFromKeyData(in AppEvent.KeyData k) nothrow @safe @nogc {
  import std.uni : isGraphical;

  if ((k.mod & (Keymod.ctrl | Keymod.alt | Keymod.gui)) != 0) {
    return Keycode.unknown;
  }
  const Keycode key = k.typedKey != Keycode.unknown ? k.typedKey : k.key;
  // Keys without a character have codes above the Unicode range.
  return key <= dchar.max && isGraphical(cast(dchar) key)
    ? key : Keycode.unknown;
}

/// True for a key that is only a modifier or a lock. The scancode counts only
/// without a keycode, so a Caps Lock key remapped to Esc is Esc.
bool isModifierKey(in AppEvent.KeyData k) nothrow @safe @nogc {
  switch (k.key) {
  case Keycode.lctrl, Keycode.rctrl, Keycode.lshift, Keycode.rshift,
      Keycode.lalt, Keycode.ralt, Keycode.lgui, Keycode.rgui,
      Keycode.lmeta, Keycode.rmeta, Keycode.lhyper, Keycode.rhyper,
      Keycode.mode, Keycode.level5Shift,
      Keycode.capslock, Keycode.numlockclear, Keycode.scrolllock:
    return true;
  case Keycode.unknown:
    break;
  default:
    return false;
  }
  switch (k.scancode) {
  case Scancode.lctrl, Scancode.rctrl, Scancode.lshift, Scancode.rshift,
      Scancode.lalt, Scancode.ralt, Scancode.lgui, Scancode.rgui,
      Scancode.mode, Scancode.capslock, Scancode.numlockclear,
      Scancode.scrolllock:
    return true;
  default:
    return false;
  }
}

version (unittest) {
  import yguilib.events.event_id : EventId;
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

// `anyKey`: every key without a binding, but no lone modifiers or locks.
unittest {
  auto f = new KeysFixture();
  WidgetSystemContext ctx;
  ctx.host = f.host;
  ctx.root = f.root;
  KeyEvents keys = f.outer.components.keyEvents;
  keys.capturesFocused = true;
  keys.anyKey = EventId(20);
  f.host.focusWidget(f.leaf);

  /// Sends a key down to the capture pass; returns whether it was consumed.
  bool send(Keycode kc, Scancode sc, ushort mod, bool isRepeat) {
    f.host.sentEvents = null;
    return f.sys.handleCaptureEvent(AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, kc, sc, mod, isRepeat)
    ), ctx).consumed;
  }

  /// Asserts that the last key sent only the event `id` from `outer`.
  void assertSent(uint id) {
    assert(f.host.sentEvents.length == 1);
    assert(f.host.sentEvents[0].getView().id == EventId(id));
    assert(f.host.sentEvents[0].getView().widget is f.outer);
  }

  assert(send(Keycode.q, Scancode.q, 0, false));
  assertSent(20);
  assert(send(Keycode.escape, Scancode.escape, 0, false));
  assertSent(20);
  assert(send(Keycode.tab, Scancode.tab, Keymod.lshift, false));
  assertSent(20);
  // Esc on a remapped Caps Lock.
  assert(send(Keycode.escape, Scancode.capslock, 0, false));
  assertSent(20);
  // A binding wins, but only with its own modifiers.
  assert(send(Keycode.j, Scancode.j, 0, false));
  assertSent(1);
  assert(send(Keycode.j, Scancode.j, Keymod.lctrl, false));
  assertSent(20);

  // A repeat is consumed without an event.
  assert(send(Keycode.q, Scancode.q, 0, true));
  assert(f.host.sentEvents.length == 0);

  // Lone modifiers and locks, also without a keycode.
  assert(!send(Keycode.lshift, Scancode.lshift, Keymod.lshift, false));
  assert(!send(Keycode.rctrl, Scancode.rctrl, Keymod.rctrl, false));
  assert(!send(Keycode.lalt, Scancode.lalt, Keymod.lalt, false));
  assert(!send(Keycode.mode, Scancode.ralt, 0, false));
  assert(!send(Keycode.rgui, Scancode.rgui, Keymod.rgui, false));
  assert(!send(Keycode.capslock, Scancode.capslock, Keymod.caps, false));
  assert(!send(Keycode.numlockclear, Scancode.numlockclear, 0, false));
  assert(!send(Keycode.unknown, Scancode.lshift, 0, false));
  assert(f.host.sentEvents.length == 0);

  keys.isActive = false;
  assert(!send(Keycode.q, Scancode.q, 0, false));
}

// `typed`: characters of any layout, after the bindings and before `anyKey`.
unittest {
  auto f = new KeysFixture();
  WidgetSystemContext ctx;
  ctx.host = f.host;
  ctx.root = f.root;
  KeyEvents keys = f.outer.components.keyEvents;
  keys.typed = EventId(30);
  keys.capturesFocused = true;
  f.host.focusWidget(f.leaf);

  /// Sends a key down to the capture pass; returns whether it was consumed.
  bool send(in AppEvent.KeyData k) {
    f.host.sentEvents = null;
    return f.sys.handleCaptureEvent(
      AppEvent.keyEvent(AppEvent.Kind.keyDown, k), ctx
    ).consumed;
  }

  /// True if the key sends only `typed`, with `code` as the payload.
  bool types(in AppEvent.KeyData k, uint code) {
    if (!send(k) || f.host.sentEvents.length != 1) {
      return false;
    }
    const view = f.host.sentEvents[0].getView();
    return view.id == keys.typed && view.widget is f.outer &&
      view.payload.get!Keycode() == cast(Keycode) code;
  }

  AppEvent.KeyData keyWithMod(Keycode kc, Scancode sc, uint mod) {
    return AppEvent.KeyData(1, kc, sc, cast(ushort) mod, false);
  }

  // Latin; a repeat is sent too.
  assert(types(keyWithMod(Keycode.q, Scancode.q, 0), 'q'));
  assert(types(
    AppEvent.KeyData(1, Keycode.q, Scancode.q, 0, true), 'q'
  ));
  assert(types(keyWithMod(Keycode.space, Scancode.space, 0), ' '));
  // Lock keys and AltGr do not prevent it.
  assert(types(keyWithMod(
    Keycode.key1, Scancode.key1, Keymod.num | Keymod.caps | Keymod.mode
  ), '1'));
  // Cyrillic, as a keycode and as SDL reports it: with a Latin keycode.
  assert(types(
    keyWithMod(cast(Keycode) 'ф', Scancode.a, 0), 'ф'
  ));
  assert(types(AppEvent.KeyData(
    1, Keycode.a, Scancode.a, 0, false, cast(Keycode) 'ф'
  ), 'ф'));
  // Shift is applied.
  assert(types(AppEvent.KeyData(
    1, Keycode.minus, Scancode.minus, Keymod.lshift, false, cast(Keycode) '_'
  ), '_'));

  // Control, function, arrow, keypad and modifier keys, and shortcuts.
  const AppEvent.KeyData[] excluded = [
    keyWithMod(Keycode.escape, Scancode.escape, 0),
    keyWithMod(Keycode.return_, Scancode.return_, 0),
    keyWithMod(Keycode.tab, Scancode.tab, 0),
    keyWithMod(Keycode.backspace, Scancode.backspace, 0),
    keyWithMod(Keycode.delete_, Scancode.delete_, 0),
    keyWithMod(Keycode.f1, Scancode.f1, 0),
    keyWithMod(Keycode.left, Scancode.left, 0),
    keyWithMod(Keycode.kp1, Scancode.kp1, 0),
    keyWithMod(Keycode.leftTab, Scancode.tab, Keymod.lshift),
    keyWithMod(Keycode.lshift, Scancode.lshift, Keymod.lshift),
    keyWithMod(Keycode.unknown, Scancode.unknown, 0),
    keyWithMod(Keycode.q, Scancode.q, Keymod.lctrl),
    keyWithMod(Keycode.q, Scancode.q, Keymod.ralt),
    keyWithMod(Keycode.q, Scancode.q, Keymod.lgui),
  ];
  foreach (ref k; excluded) {
    assert(!send(k));
    assert(f.host.sentEvents.length == 0);
  }

  // A binding wins; `anyKey` gets only the keys that type nothing.
  keys.anyKey = EventId(20);
  assert(send(keyWithMod(Keycode.j, Scancode.j, 0)));
  assert(f.host.sentEvents[0].getView().id == EventId(1));
  assert(types(keyWithMod(Keycode.q, Scancode.q, 0), 'q'));
  assert(send(keyWithMod(Keycode.f1, Scancode.f1, 0)));
  assert(f.host.sentEvents[0].getView().id == keys.anyKey);

  keys.isActive = false;
  assert(!send(keyWithMod(Keycode.q, Scancode.q, 0)));
}

// `typed` obeys `capturesFocused` and `worksUnfocused`.
unittest {
  auto f = new KeysFixture();
  WidgetSystemContext ctx;
  ctx.host = f.host;
  ctx.root = f.root;
  ctx.visibleWidgets = [VisibleWidget(f.outer, f.outer.rect)];
  const AppEvent press = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.q, Scancode.q, 0, false)
  );
  KeyEvents keys = f.outer.components.keyEvents;
  keys.typed = EventId(30);

  // Unfocused.
  assert(!f.sys.handleCaptureEvent(press, ctx).consumed);
  assert(f.sys.handleEvent(press, ctx).consumed);
  keys.worksUnfocused = false;
  assert(!f.sys.handleEvent(press, ctx).consumed);

  // Focused: only in the pass that `capturesFocused` selects.
  f.host.focusWidget(f.leaf);
  assert(!f.sys.handleCaptureEvent(press, ctx).consumed);
  assert(f.sys.handleEvent(press, ctx).consumed);
  keys.capturesFocused = true;
  assert(f.sys.handleCaptureEvent(press, ctx).consumed);
  assert(!f.sys.handleEvent(press, ctx).consumed);
}

// `capturesAnyKey` agrees with what the capture pass takes.
unittest {
  auto f = new KeysFixture();
  KeyEvents keys = f.outer.components.keyEvents;
  keys.capturesFocused = true;
  assert(!capturesAnyKey(f.leaf, f.root));
  keys.anyKey = EventId(20);
  assert(capturesAnyKey(f.outer, f.root));
  assert(capturesAnyKey(f.leaf, f.root));
  assert(capturesAnyKey(f.leaf, null));
  assert(!capturesAnyKey(null, f.root));
  assert(!capturesAnyKey(f.other, f.root));
  // Above the scope.
  assert(!capturesAnyKey(f.leaf, f.inner));

  keys.capturesFocused = false;
  assert(!capturesAnyKey(f.leaf, f.root));
  keys.capturesFocused = true;
  keys.isActive = false;
  assert(!capturesAnyKey(f.leaf, f.root));
  keys.isActive = true;
  keys.target = f.other;
  f.other.visible = false;
  assert(!capturesAnyKey(f.leaf, f.root));
}
