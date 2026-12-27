/**
 * key_activation_system.d - `KeyActivationSystem`: sends
 * `KeyboardEvent.activate` of the focused widget on Enter/Space, and presses
 * its `PressAction` or, on Enter, the default button of the dialog. Also holds
 * the presses of `AccessKeySystem`.
 */
module yguilib.widgets.internal.key_activation_system;

import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.keyboard : Scancode;
import yguilib.widgets.internal.press_action_system : PressActionSystem,
  PressSource;
import yguilib.widgets.internal.press_support : defaultButtonFromRoot,
  isActivationKey, isSpaceKey, PressMark, pressStateFromWidget;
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
 * - Enter presses the `DefaultButton` of the shown dialog instead, unless the
 *   focused widget has a `PressAction` without `yieldsEnter`. That press ends
 *   without firing if the button is hidden or disabled while the key is held.
 * - `pressByAccessKey` starts a press with another key. It ends like the one
 *   of the default button, but also sends `KeyboardEvent.activate`, which
 *   checkboxes use.
 */
final class KeyActivationSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override int getCapturePriority() const nothrow @safe {
    return keyActivationCapturePriority;
  }

  /// Reports key presses to `system`; without it, `PressAction` has no effect
  /// here.
  void setPressActions(PressActionSystem system) {
    assert(system !is null, "system must not be null");
    pressActions = system;
  }

  /// Presses `w` until `key` is released, as Enter does with the focused
  /// widget, whether `w` can be focused or not. No-op if `w` is hidden or
  /// disabled or has nothing to activate.
  void pressByAccessKey(Widget w, Scancode key) {
    assert(w !is null, "w must not be null");
    if (canBePressed(w)) {
      Target target;
      target.widget = w;
      target.kind = PressKind.accessKey;
      startPress(target, key, host);
    }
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
      return SystemEventResult(
        handleKeyDown(event.getKeyData(), h, ctx.root), false
      );
    case AppEvent.Kind.keyUp:
      return SystemEventResult(
        handleKeyUp(event.getKeyData(), h, ctx.root), false
      );
    default:
      break;
    }
    return SystemEventResult(false, false);
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (pressMark.isActive() && h !is null && !canActivatePressed(h)) {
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
  /// Why a widget is pressed.
  enum PressKind {
    focused,
    defaultButton,
    accessKey,
  }

  /// Widget that a key activates.
  static struct Target {
    /// Null if there is none.
    Widget widget;
    PressKind kind;
  }

  /// Widget whose activation key is held, or null.
  Widget pressed;
  /// Why `pressed` is pressed. The focus matters only for `focused`.
  PressKind pressKind;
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

  /// Presses `target.widget` (not null) until `key` is released. `h` is
  /// allowed to be null.
  void startPress(Target target, Scancode key, WidgetSystemHost h) {
    endPress(pressed, false);
    pressed = target.widget;
    pressKind = target.kind;
    pressScancode = key;
    pressMark.moveTo(pressStateFromWidget(pressed), h);
    if (pressActions !is null) {
      pressActions.beginPress(pressed, PressSource.key);
    }
  }

  /// Returns true if the key was consumed. `root` is allowed to be null.
  bool handleKeyDown(in AppEvent.KeyData k, WidgetSystemHost h, Widget root) {
    Target target = targetFromKey(k, h, root);
    if (target.widget is null) {
      return false;
    }
    if (!k.repeat) {
      startPress(target, k.scancode, h);
    }
    return true;
  }

  /// Returns true if the key was consumed. `root` is allowed to be null.
  bool handleKeyUp(in AppEvent.KeyData k, WidgetSystemHost h, Widget root) {
    // Modifiers may have changed while the key was held: match it by scancode.
    if (pressed is null || k.scancode != pressScancode) {
      return targetFromKey(k, h, root).widget !is null;
    }
    Widget w = pressed;
    const bool activated = canActivatePressed(h);
    pressed = null;
    pressMark.moveTo(null, h);
    if (activated && pressKind != PressKind.defaultButton &&
        hasActivateEvent(w)) {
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

  /// Returns true if releasing the key now activates `pressed`.
  bool canActivatePressed(WidgetSystemHost h) {
    if (pressed is null) {
      return false;
    }
    return pressKind == PressKind.focused
      ? focusedTarget(h) is pressed : isUsable(pressed);
  }

  /// Returns the widget that key `k` activates. `root` is allowed to be null.
  static Target targetFromKey(
    in AppEvent.KeyData k,
    WidgetSystemHost h,
    Widget root
  ) {
    if (!isActivationKey(k) || (isSpaceKey(k) && !h.getFocusVisible())) {
      return Target.init;
    }
    Widget w = focusedTarget(h);
    if (isSpaceKey(k) || (w !is null && w.components.pressAction !is null &&
        !w.components.pressAction.yieldsEnter)) {
      return Target(w, PressKind.focused);
    }
    Widget button = defaultButtonFromRoot(root);
    return button !is null
      ? Target(button, PressKind.defaultButton)
      : Target(w, PressKind.focused);
  }

  /// Returns the focused widget if it can be activated, or null.
  static Widget focusedTarget(WidgetSystemHost h) {
    Widget w = h.getFocusedWidget();
    return w !is null && canBePressed(w) ? w : null;
  }

  /// Returns true if `w` is usable and has something to activate.
  static bool canBePressed(Widget w) {
    return isUsable(w) &&
      (hasActivateEvent(w) || w.components.pressAction !is null);
  }

  static bool isUsable(Widget w) {
    return !w.getReleased() && isEffectivelyEnabled(w) &&
      isEffectivelyVisible(w);
  }

  static bool hasActivateEvent(const Widget w) {
    return w.components.keyboardEvent !is null &&
      !w.components.keyboardEvent.activate.isNull;
  }
}

version (unittest) {
  import yguilib.events.event_id : EventId;
  import yguilib.events.keyboard : Keycode, Keymod;
  import yguilib.widgets.input_comp : DefaultButton, Focus, KeyboardEvent,
    PressAction;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;

  /// A focused widget with `activate`, driven by key events.
  class ActivationFixture {
    static final class Host : MockWidgetSystemHost {
      bool visibleFocus = true;

      override bool getFocusVisible() {
        return visibleFocus;
      }
    }

    Host host;
    KeyActivationSystem sys;
    /// Window root; null here.
    Widget root;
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
      ctx.root = root;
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

  /// A modal root with the checkbox-like `w`, a Cancel button and the default
  /// button `ok`; nothing is focused.
  final class DefaultButtonFixture : ActivationFixture {
    Widget cancel;
    Widget ok;
    EventId cancelEvent;
    EventId okEvent;

    this() {
      auto actions = new PressActionSystem();
      actions.onRegister(host);
      sys.setPressActions(actions);
      root = new Widget(10);
      root.components.focus = new Focus();
      root.components.focus.modalRoot = true;
      root.addChild(w);
      cancelEvent = host.evId("cancel");
      cancel = makeButton(11, cancelEvent);
      okEvent = host.evId("ok");
      ok = makeButton(12, okEvent);
      ok.components.defaultButton = new DefaultButton();
      host.focusWidget(null);
    }

    /// Ids of the view events sent since the last call.
    EventId[] takeIds() {
      EventId[] ids;
      foreach (ref ev; host.sentEvents) {
        if (ev.getKind() == AppEvent.Kind.view) {
          ids ~= ev.getView().id;
        }
      }
      host.sentEvents = null;
      return ids;
    }

    private Widget makeButton(uint id, EventId event) {
      auto button = new Widget(id);
      button.components.pressAction = new PressAction();
      button.components.pressAction.event = event;
      root.addChild(button);
      return button;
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

  /// Number of system update requests since the last call, asserting no
  /// `AppEvent.Kind.update` was posted.
  size_t takeUpdates() {
    foreach (ref ev; f.host.sentEvents) {
      assert(ev.getKind() != AppEvent.Kind.update);
    }
    f.host.sentEvents = null;
    const size_t n = f.host.systemUpdateRequests;
    f.host.systemUpdateRequests = 0;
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

// Enter presses the default button of the modal root, unless a focused button
// takes Enter itself; Space never does.
unittest {
  auto f = new DefaultButtonFixture();
  const ok = f.okEvent;

  /// Presses and releases `k` with `w` focused (null = nothing).
  EventId[] tap(Widget w, in AppEvent.KeyData k) {
    f.host.focusWidget(w);
    f.down(k);
    f.down(repeated(k));
    f.up(k);
    return f.takeIds();
  }

  assert(tap(null, enterKey) == [ok]);
  assert(tap(f.w, enterKey) == [ok], "a checkbox yields Enter");
  assert(tap(f.w, spaceKey) == [f.activate]);
  assert(tap(f.cancel, enterKey) == [f.cancelEvent]);
  assert(tap(f.cancel, spaceKey) == [f.cancelEvent]);
  f.cancel.components.pressAction.yieldsEnter = true;
  assert(tap(f.cancel, enterKey) == [ok], "a combobox yields Enter");
  assert(tap(f.cancel, spaceKey) == [f.cancelEvent]);
  assert(tap(null, spaceKey).length == 0);
  assert(tap(null, withCtrl(enterKey)).length == 0);

  // Without a usable default button Enter goes to the focused widget.
  f.ok.inputEnabled = false;
  assert(tap(f.w, enterKey) == [f.activate]);
  assert(tap(f.cancel, enterKey) == [f.cancelEvent]);
  f.host.focusWidget(null);
  assert(!f.down(enterKey) && !f.up(enterKey));
  f.ok.inputEnabled = true;
  f.ok.visible = false;
  assert(tap(f.w, enterKey) == [f.activate]);
  f.ok.visible = true;
  f.root.components.focus.modalRoot = false;
  assert(tap(f.w, enterKey) == [f.activate]);
}

// The default button is hidden, disabled or released while Enter is held; a
// focus change does not matter.
unittest {
  auto f = new DefaultButtonFixture();
  assert(f.down(enterKey));
  f.host.focusWidget(f.cancel);
  assert(f.up(enterKey));
  assert(f.takeIds() == [f.okEvent]);
  f.host.focusWidget(null);

  f.down(enterKey);
  f.ok.visible = false;
  assert(f.up(enterKey));
  assert(f.takeIds().length == 0);
  f.ok.visible = true;

  f.down(enterKey);
  f.ok.inputEnabled = false;
  assert(f.up(enterKey));
  assert(f.takeIds().length == 0);
  f.ok.inputEnabled = true;

  f.down(enterKey);
  f.sys.onWidgetReleased(f.ok);
  f.ok.release();
  f.up(enterKey);
  assert(f.takeIds().length == 0);
}
