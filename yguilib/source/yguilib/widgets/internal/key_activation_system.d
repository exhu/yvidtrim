/**
 * key_activation_system.d - `KeyActivationSystem`: sends
 * `KeyboardEvent.activate` of the focused widget on Enter/Space, and presses
 * its `PressAction`.
 */
module yguilib.widgets.internal.key_activation_system;

import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.keyboard : Scancode;
import yguilib.widgets.internal.press_action_system : PressActionSystem,
  PressSource;
import yguilib.widgets.internal.press_support : isActivationKey, isSpaceKey,
  PressMark, pressStateFromWidget;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget;
import yguilib.widgets.widget_view : passViewEvent;

package(yguilib):

/**
 * Turns Enter, keypad Enter and Space (without Ctrl, Alt or Gui) into the
 * `KeyboardEvent.activate` view event of the focused, enabled and visible
 * widget. Runs in the capture pass, before controllers and command bindings.
 *
 * - The key press is consumed; the event is sent when that key is released
 *   while the widget is still focused. Auto-repeat sends nothing.
 * - Space works only after keyboard or API focus (`getFocusVisible`), like
 *   for buttons; after mouse focus it is not consumed.
 * - A newer activation key press replaces one that is still held.
 * - A widget with a `PressAction` is pressed for as long as the key is held.
 * - `PressState.byKey` is set while the key is held and the widget can still
 *   be activated.
 */
final class KeyActivationSystem : WidgetSystem {
  this() nothrow @safe {
  }

  /// Reports key presses to `system`; without it, `PressAction` has no effect
  /// here.
  void setPressActions(PressActionSystem system) {
    assert(system !is null, "system must not be null");
    pressActions = system;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.capture | SystemPhase.preLayout;
  }

  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (h is null) {
      return SystemEventResult(false, false);
    }
    switch (event.getKind()) {
    case AppEvent.Kind.keyDown:
      return SystemEventResult(handleKeyDown(event.getKeyData(), h), false);
    case AppEvent.Kind.keyUp:
      return SystemEventResult(handleKeyUp(event.getKeyData(), h), false);
    default:
      break;
    }
    return SystemEventResult(false, false);
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (pressMark.isActive() && h !is null && focusedTarget(h) !is pressed) {
      pressMark.moveTo(null, h);
    }
  }

  override void onWidgetReleased(Widget w) {
    if (pressed is w) {
      pressed = null;
      pressMark.moveTo(null, host);
    }
  }

private:
  /// Widget whose activation key is held, or null.
  Widget pressed;
  /// Key holding `pressed`.
  Scancode pressScancode;
  PressMark!"byKey" pressMark;
  /// Null until `setPressActions`.
  PressActionSystem pressActions;

  /// Reports the end of the key press of `w` (null = no press).
  void endPress(Widget w, bool activated) {
    if (w !is null && pressActions !is null) {
      pressActions.endPress(w, PressSource.key, activated);
    }
  }

  /// Returns true if the key was consumed.
  bool handleKeyDown(in AppEvent.KeyData k, WidgetSystemHost h) {
    Widget w = targetFromKey(k, h);
    if (w is null) {
      return false;
    }
    if (!k.repeat) {
      endPress(pressed, false);
      pressed = w;
      pressScancode = k.scancode;
      pressMark.moveTo(pressStateFromWidget(w), h);
      if (pressActions !is null) {
        pressActions.beginPress(w, PressSource.key);
      }
    }
    return true;
  }

  /// Returns true if the key was consumed.
  bool handleKeyUp(in AppEvent.KeyData k, WidgetSystemHost h) {
    // Modifiers may have changed while the key was held: match it by scancode.
    if (pressed is null || k.scancode != pressScancode) {
      return targetFromKey(k, h) !is null;
    }
    Widget w = pressed;
    pressed = null;
    pressMark.moveTo(null, h);
    const bool activated = focusedTarget(h) is w;
    if (activated && hasActivateEvent(w)) {
      passViewEvent(
        h, w,
        ViewAppEventBuilder(w.components.keyboardEvent.activate)
          .widget(w)
          .build()
      );
    }
    endPress(w, activated);
    return true;
  }

  /// Returns the focused widget that key `k` activates, or null.
  static Widget targetFromKey(in AppEvent.KeyData k, WidgetSystemHost h) {
    if (!isActivationKey(k) || (isSpaceKey(k) && !h.getFocusVisible())) {
      return null;
    }
    return focusedTarget(h);
  }

  /// Returns the focused widget if it can be activated, or null.
  static Widget focusedTarget(WidgetSystemHost h) {
    Widget w = h.getFocusedWidget();
    if (w is null || w.getReleased() || !isEffectivelyEnabled(w) ||
        !isEffectivelyVisible(w) ||
        (!hasActivateEvent(w) && w.components.pressAction is null)) {
      return null;
    }
    return w;
  }

  static bool hasActivateEvent(const Widget w) {
    return w.components.keyboardEvent !is null &&
      !w.components.keyboardEvent.activate.isNull;
  }
}

version (unittest) {
  import yguilib.events.event_id : EventId;
  import yguilib.events.keyboard : Keycode, Keymod;
  import yguilib.widgets.input_comp : KeyboardEvent;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;

  /// A focused widget with `activate`, driven by key events.
  final class ActivationFixture {
    static final class Host : MockWidgetSystemHost {
      bool visibleFocus = true;

      override bool getFocusVisible() {
        return visibleFocus;
      }
    }

    Host host;
    KeyActivationSystem sys;
    Widget w;
    EventId activate;

    this() {
      host = new Host();
      sys = new KeyActivationSystem();
      sys.onRegister(host);
      activate = host.evId("activate");
      w = new Widget(1);
      w.components.keyboardEvent = new KeyboardEvent();
      w.components.keyboardEvent.activate = activate;
      host.focusWidget(w);
    }

    /// Sends a key event; returns true if it was consumed.
    bool key(AppEvent.Kind kind, in AppEvent.KeyData k) {
      WidgetSystemContext ctx;
      ctx.host = host;
      return sys.handleCaptureEvent(
        AppEvent.keyEvent(kind, k), ctx
      ).consumed;
    }

    bool down(in AppEvent.KeyData k) {
      return key(AppEvent.Kind.keyDown, k);
    }

    bool up(in AppEvent.KeyData k) {
      return key(AppEvent.Kind.keyUp, k);
    }

    /// Number of events sent since the last call.
    size_t takeSent() {
      foreach (ref ev; host.sentEvents) {
        assert(ev.getView().id == activate);
        assert(ev.getView().widget is w);
      }
      const size_t n = host.sentEvents.length;
      host.sentEvents = null;
      return n;
    }
  }

  enum enterKey = AppEvent.KeyData(
    1, Keycode.return_, Scancode.return_, 0, false
  );
  enum spaceKey = AppEvent.KeyData(
    1, Keycode.space, Scancode.space, 0, false
  );
  enum otherKey = AppEvent.KeyData(1, Keycode.a, Scancode.a, 0, false);

  AppEvent.KeyData repeated(AppEvent.KeyData k) {
    k.repeat = true;
    return k;
  }

  AppEvent.KeyData withCtrl(AppEvent.KeyData k) {
    k.mod = Keymod.ctrl;
    return k;
  }
}

// Enter and Space send one event on release; repeats and other keys none.
unittest {
  auto f = new ActivationFixture();
  foreach (k; [enterKey, spaceKey]) {
    assert(f.down(k));
    assert(f.down(repeated(k)));
    assert(f.takeSent() == 0);
    assert(f.up(k));
    assert(f.takeSent() == 1);
  }
  assert(!f.down(otherKey) && !f.up(otherKey));
  assert(!f.down(withCtrl(enterKey)) && !f.up(withCtrl(enterKey)));
  assert(f.takeSent() == 0);

  // A release without a press here (pressed elsewhere) sends nothing.
  assert(f.up(enterKey));
  assert(f.takeSent() == 0);

  // Ctrl pressed while Enter is held does not lose the release.
  assert(f.down(enterKey));
  assert(f.up(withCtrl(enterKey)));
  assert(f.takeSent() == 1);
}

// After mouse focus Space is left to shortcuts; Enter still activates.
unittest {
  auto f = new ActivationFixture();
  f.host.visibleFocus = false;
  assert(!f.down(spaceKey) && !f.up(spaceKey));
  assert(f.takeSent() == 0);
  assert(f.down(enterKey) && f.up(enterKey));
  assert(f.takeSent() == 1);
}

// Focus lost, disabled, hidden or released while the key is held.
unittest {
  auto f = new ActivationFixture();
  f.down(enterKey);
  f.host.focusWidget(new Widget(2));
  assert(f.up(enterKey));
  assert(f.takeSent() == 0);

  f = new ActivationFixture();
  f.down(enterKey);
  f.w.inputEnabled = false;
  assert(f.up(enterKey));
  assert(f.takeSent() == 0);
  assert(!f.down(enterKey), "a disabled widget must not consume keys");

  f = new ActivationFixture();
  f.down(enterKey);
  f.w.visible = false;
  assert(f.up(enterKey));
  assert(f.takeSent() == 0);

  f = new ActivationFixture();
  f.down(enterKey);
  f.sys.onWidgetReleased(f.w);
  f.w.release();
  assert(!f.up(enterKey));
  assert(f.host.sentEvents.length == 0);
}

// A newer key replaces a held one, also when its release never arrived.
unittest {
  auto f = new ActivationFixture();
  f.down(spaceKey);
  f.down(enterKey);
  f.up(enterKey);
  assert(f.takeSent() == 1);
  assert(f.up(spaceKey));
  assert(f.takeSent() == 0);
}

// No `activate` id: keys pass through.
unittest {
  auto f = new ActivationFixture();
  f.w.components.keyboardEvent.activate = EventId.init;
  assert(!f.down(enterKey) && !f.up(enterKey));
  f.w.components.keyboardEvent = null;
  assert(!f.down(enterKey) && !f.up(enterKey));
}

// WidgetBuilder.onActivate; the system is registered in every UiSystem.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.builder : WidgetBuilder;

  auto ui = new UiSystemImpl(null);
  assert(ui.findWidgetSystem!KeyActivationSystem() !is null);
  const activate = ui.getEvents().register("test.activate");
  auto w = WidgetBuilder.make(ui)
    .name("box")
    .rect(RectF(0, 0, 10, 10))
    .focus(false)
    .onActivate(activate)
    .build();
  assert(w.components.keyboardEvent.activate == activate);
  assert(!w.handleInput, "keyboard activation must not affect the pointer");

  auto clickable = WidgetBuilder.make(ui)
    .name("clickable")
    .rect(RectF(0, 0, 10, 10))
    .onClick(activate)
    .build();
  assert(clickable.components.mouseEvent.click == activate);
  assert(clickable.handleInput);
}

// An ancestor disabled before the press or while the key is held.
unittest {
  auto f = new ActivationFixture();
  auto parent = new Widget(2);
  parent.addChild(f.w);
  parent.inputEnabled = false;
  assert(!f.down(enterKey) && !f.up(enterKey));
  assert(f.takeSent() == 0);

  parent.inputEnabled = true;
  assert(f.down(enterKey));
  parent.inputEnabled = false;
  assert(f.up(enterKey));
  assert(f.takeSent() == 0);
}

// PressState.byKey: set while the key is held, with one update request per
// change; cleared when the widget can no longer be activated.
unittest {
  import yguilib.widgets.input_comp : PressState;

  auto f = new ActivationFixture();
  auto state = new PressState();
  f.w.components.pressState = state;
  WidgetSystemContext ctx;
  ctx.host = f.host;

  /// Number of update requests since the last call.
  size_t takeUpdates() {
    size_t n = 0;
    foreach (ref ev; f.host.sentEvents) {
      n += ev.getKind() == AppEvent.Kind.update;
    }
    f.host.sentEvents = null;
    return n;
  }

  assert(f.down(enterKey) && f.down(repeated(enterKey)));
  assert(state.byKey && state.isPressed() && !state.byMouse);
  f.sys.preLayout(ctx);
  assert(state.byKey && takeUpdates() == 1);
  assert(f.up(enterKey));
  assert(!state.byKey && takeUpdates() == 1);

  // Disabled while held.
  f.down(enterKey);
  f.w.inputEnabled = false;
  f.sys.preLayout(ctx);
  assert(!state.byKey && takeUpdates() == 2);
  f.up(enterKey);
  f.w.inputEnabled = true;

  // Focus lost while held.
  f.down(enterKey);
  f.host.focusWidget(new Widget(2));
  f.sys.preLayout(ctx);
  assert(!state.byKey);
  f.up(enterKey);

  // Released while held.
  f.host.focusWidget(f.w);
  f.down(enterKey);
  assert(state.byKey);
  f.sys.onWidgetReleased(f.w);
  assert(!state.byKey);
}
