/**
 * key_activation_system.d - `KeyActivationSystem`: sends
 * `KeyboardEvent.activate` of the focused widget on Enter/Space.
 */
module yguilib.widgets.internal.key_activation_system;

import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.keyboard : Scancode;
import yguilib.widgets.internal.press_support : isActivationKey, isSpaceKey;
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
 */
final class KeyActivationSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.capture;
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

  override void onWidgetReleased(Widget w) {
    if (pressed is w) {
      pressed = null;
    }
  }

private:
  /// Widget whose activation key is held, or null.
  Widget pressed;
  /// Key holding `pressed`.
  Scancode pressScancode;

  /// Returns true if the key was consumed.
  bool handleKeyDown(in AppEvent.KeyData k, WidgetSystemHost h) {
    Widget w = targetFromKey(k, h);
    if (w is null) {
      return false;
    }
    if (!k.repeat) {
      pressed = w;
      pressScancode = k.scancode;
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
    if (focusedTarget(h) is w) {
      passViewEvent(
        h, w,
        ViewAppEventBuilder(w.components.keyboardEvent.activate)
          .widget(w)
          .build()
      );
    }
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
        !isEffectivelyVisible(w) || w.components.keyboardEvent is null ||
        w.components.keyboardEvent.activate.isNull) {
      return null;
    }
    return w;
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
