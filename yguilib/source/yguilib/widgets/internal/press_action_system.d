/**
 * press_action_system.d - `PressActionSystem`: fires the `PressAction` of
 * widgets pressed by the primary mouse button or an activation key.
 */
module yguilib.widgets.internal.press_action_system;

import yguilib.commands.registry : CommandPayload, CommandPhase,
  CommandSource, CommandStateModel;
import yguilib.events.app_event : ViewAppEventBuilder;
import yguilib.timers : FrameTime, invalidTimerId, TimerId, TimerMode;
import yguilib.widgets.input_comp : PressAction, PressState, PressTrigger;
import yguilib.widgets.internal.press_support : pressStateFromWidget;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidgets;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget;
import yguilib.widgets.widget_sync : updateInputEnabled;
import yguilib.widgets.widget_view : passViewEvent;

package(yguilib):

/// What holds a press.
enum PressSource {
  mouse,
  key,
}

/**
 * Does not look at input itself: `InputSystem` and `KeyActivationSystem`
 * report presses with `beginPress` and `endPress` as they happen, so a press
 * and release within one loop step is not lost.
 *
 * - A command is fired globally; an event goes through the parent views.
 * - Auto-repeat follows the newest press. It pauses while the pointer is
 *   dragged off, and stops on release, disable, hide and widget release.
 * - The enabled state of a command is copied to `Widget.inputEnabled`, and the
 *   checked state of a checkable one to `StateLook.isChecked`.
 */
final class PressActionSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.preLayout | SystemPhase.postLayout;
  }

  override void onRegister(WidgetSystemHost newHost) {
    if (host !is newHost) {
      stopRepeat();
    }
    super.onRegister(newHost);
    if (host !is null && host.getModelStore() !is null) {
      const slot = host.getModelStore().findSystemSlot!CommandStateModel();
      if (!slot.isNull) {
        host.getModelStore().watchSystem(slot, this);
      }
    }
  }

  override void onUnregister() {
    stopRepeat();
    super.onUnregister();
  }

  /// `source` starts to press `w` (enabled; its `PressAction` is optional).
  void beginPress(Widget w, PressSource source) {
    assert(w !is null, "w must not be null");
    stopRepeat();
    auto action = w.components.pressAction;
    if (action is null || action.trigger != PressTrigger.press) {
      return;
    }
    fire(w, action, false);
    if (action.repeat.enabled) {
      repeating = w;
      repeatSource = source;
      repeatInDelay = true;
      repeatTimerId = startTimer(action.repeat.delayMs, TimerMode.oneShot);
    }
  }

  /// `source` no longer presses `w`. `activated` is true if it was released
  /// properly: over `w`, or with `w` still focused.
  void endPress(Widget w, PressSource source, bool activated) {
    assert(w !is null, "w must not be null");
    if (repeating is w && repeatSource == source) {
      stopRepeat();
    }
    auto action = w.components.pressAction;
    if (activated && action !is null &&
        action.trigger == PressTrigger.release) {
      fire(w, action, false);
    }
  }

  override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
    if (id == invalidTimerId || id != repeatTimerId) {
      return;
    }
    stopStaleRepeat();
    if (repeating is null) {
      return;
    }
    auto action = repeating.components.pressAction;
    if (repeatInDelay) {
      // The oneShot delay timer has expired: no stop needed.
      repeatInDelay = false;
      repeatTimerId = startTimer(action.repeat.intervalMs, TimerMode.repeat);
    }
    if (isPressedBySource(repeating, repeatSource)) {
      fire(repeating, action, true);
    }
  }

  override bool onModelsChanged(ref WidgetSystemContext ctx) {
    stopStaleRepeat();
    syncCommandStates(ctx.getPreLayoutWidgets());
    return true;
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    stopStaleRepeat();
    syncCommandStates(ctx.getPreLayoutWidgets());
  }

  override void postLayout(ref WidgetSystemContext ctx) {
    stopStaleRepeat();
    syncCommandStates(ctx.visibleWidgets);
  }

  override void onWidgetReleased(Widget w) {
    if (repeating !is null && repeating is w) {
      stopRepeat();
    }
  }

  /// Timer of the running auto-repeat (or `invalidTimerId`).
  TimerId getRepeatTimerId() const nothrow @safe {
    return repeatTimerId;
  }

private:
  /// Widget whose action repeats, or null.
  Widget repeating;
  PressSource repeatSource;
  TimerId repeatTimerId = invalidTimerId;
  /// True until the first repeat.
  bool repeatInDelay = false;

  void stopRepeat() {
    stopTimer(repeatTimerId);
    repeating = null;
    repeatInDelay = false;
  }

  void stopStaleRepeat() {
    if (repeating !is null && (repeating.getReleased() ||
        repeating.components.pressAction is null ||
        !isEffectivelyEnabled(repeating) ||
        !isEffectivelyVisible(repeating))) {
      stopRepeat();
    }
  }

  /// A widget without a `PressState` counts as pressed until released.
  static bool isPressedBySource(Widget w, PressSource source) {
    const PressState state = pressStateFromWidget(w);
    if (state is null) {
      return true;
    }
    return source == PressSource.mouse ? state.byMouse : state.byKey;
  }

  void fire(Widget w, PressAction action, bool repeat) {
    assert(
      action.command.isNull || action.event.isNull,
      "a PressAction has either a command or an event"
    );
    if (!action.command.isNull) {
      action.commandRegistry.fire(
        action.command,
        CommandPayload(CommandPhase.press, repeat, CommandSource.button)
      );
    } else if (!action.event.isNull && host !is null) {
      passViewEvent(
        host, w, ViewAppEventBuilder(action.event).widget(w).build()
      );
    }
  }

  static void syncCommandStates(VisibleWidgets widgets) {
    foreach (ref vw; widgets) {
      if (vw.widget !is null && vw.widget.components.pressAction !is null) {
        syncCommandState(vw.widget, vw.widget.components.pressAction);
      }
    }
  }

  static void syncCommandState(Widget w, PressAction action) {
    if (action.commandTracker.isNull || !action.commandTracker.get.update()) {
      return;
    }
    const model = action.commandTracker.get.getModel();
    updateInputEnabled(w, model.getEnabled(action.command));
    if (action.isCheckable && w.components.stateLook !is null) {
      w.components.stateLook.isChecked = model.getChecked(action.command);
    }
  }
}

version (unittest) {
  import yguilib.events.app_event : AppEvent;
  import yguilib.events.event_id : EventId;
  import yguilib.events.keyboard : Keycode, Scancode;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.input_comp : PressRepeat;
  import yguilib.widgets.internal.input_system : InputSystem;
  import yguilib.widgets.internal.key_activation_system : KeyActivationSystem;
  import yguilib.widgets.internal.state_look_system : StateLookSystem;
  import yguilib.widgets.system : SystemEventResult;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.widgets.visible : VisibleWidget;

  /// The systems behind a pressable widget, wired as in `UiSystemImpl` and
  /// driven by raw events.
  final class PressFixture {
    MockWidgetSystemHost host;
    PressActionSystem actions;
    InputSystem input;
    KeyActivationSystem keys;
    StateLookSystem looks;
    WidgetSystemContext ctx;

    this(MockWidgetSystemHost host) {
      assert(host !is null, "host must not be null");
      this.host = host;
      ctx.host = host;
      actions = new PressActionSystem();
      input = new InputSystem(host);
      input.setPressActions(actions);
      keys = new KeyActivationSystem();
      keys.setPressActions(actions);
      looks = new StateLookSystem();
      foreach (s; all()) {
        s.onRegister(host);
      }
    }

    /// Makes `widgets` the visible ones, at their `rect`.
    void show(Widget[] widgets...) {
      ctx.visibleWidgets = null;
      foreach (w; widgets) {
        ctx.visibleWidgets ~= VisibleWidget(w, w.rect, false, RectF.init);
      }
    }

    void mouse(AppEvent.Kind kind, float x, float y, ubyte button) {
      input.handleEvent(AppEvent.mouseEvent(
        kind, AppEvent.MouseData(1, x, y, 0, 0, 0, button)
      ), ctx);
      looks.update(ctx);
    }

    void down(float x, float y) {
      mouse(AppEvent.Kind.mouseButtonDown, x, y, 1);
    }

    void up(float x, float y) {
      mouse(AppEvent.Kind.mouseButtonUp, x, y, 1);
    }

    void move(float x, float y) {
      mouse(AppEvent.Kind.mouseMotion, x, y, 0);
    }

    void leaveWindow() {
      input.handleEvent(AppEvent(AppEvent.Kind.windowMouseLeave), ctx);
      looks.update(ctx);
    }

    /// Sends a key event; returns true if it was consumed.
    bool key(AppEvent.Kind kind, in AppEvent.KeyData k) {
      const res = keys.handleCaptureEvent(AppEvent.keyEvent(kind, k), ctx);
      looks.update(ctx);
      return res.consumed;
    }

    bool keyDown(Keycode kc, Scancode sc) {
      return key(
        AppEvent.Kind.keyDown, AppEvent.KeyData(1, kc, sc, 0, false)
      );
    }

    bool keyUp(Keycode kc, Scancode sc) {
      return key(AppEvent.Kind.keyUp, AppEvent.KeyData(1, kc, sc, 0, false));
    }

    void preLayout() {
      foreach (s; all()) {
        s.preLayout(ctx);
      }
    }

    void postLayout() {
      foreach (s; all()) {
        s.postLayout(ctx);
      }
    }

    /// Runs the press animations to their end.
    void settle() {
      foreach (_; 0 .. 30) {
        looks.onFrame(ctx, FrameTime(0, 0.016f));
      }
      assert(!looks.isAnyAnimating());
    }

    /// Lets the running repeat timer fire once.
    void repeatTick() {
      actions.onTimer(ctx, actions.getRepeatTimerId(), 0.05f);
    }

    bool isRepeating() {
      return host.isTimerActive(actions.getRepeatTimerId());
    }

    /// Returns the view events sent since the last call.
    AppEvent[] takeSent() {
      AppEvent[] res;
      foreach (ev; host.sentEvents) {
        if (ev.getKind() == AppEvent.Kind.view) {
          res ~= ev;
        }
      }
      host.sentEvents = null;
      return res;
    }

    void unregister() {
      foreach (s; all()) {
        s.onUnregister();
      }
    }

  private:
    WidgetSystem[] all() {
      return [input, actions, keys, looks];
    }
  }

  /// A widget at (0, 0, 50, 20) with only `handleInput`, a `PressState` and a
  /// `PressAction` sending "test.pressed".
  Widget makePressable(MockWidgetSystemHost host, uint uId) {
    auto w = new Widget(uId);
    w.rect = RectF(0, 0, 50, 20);
    w.handleInput = true;
    w.components.pressState = new PressState();
    w.components.pressAction = new PressAction();
    w.components.pressAction.event = host.evId("test.pressed");
    return w;
  }
}

// Release trigger: primary button only, released over the widget.
unittest {
  auto f = new PressFixture(new MockWidgetSystemHost());
  auto w = makePressable(f.host, 1);
  f.show(w);

  f.down(10, 10);
  assert(w.components.pressState.byMouse && f.takeSent().length == 0);
  f.up(10, 10);
  const sent = f.takeSent();
  assert(sent.length == 1 && sent[0].getView().widget is w);
  assert(sent[0].getView().id == f.host.evId("test.pressed"));

  // Dragged off, then back.
  f.down(10, 10);
  f.move(100, 10);
  f.up(100, 10);
  assert(f.takeSent().length == 0);
  f.down(10, 10);
  f.move(100, 10);
  f.move(10, 10);
  f.up(10, 10);
  assert(f.takeSent().length == 1);

  f.mouse(AppEvent.Kind.mouseButtonDown, 10, 10, 3);
  f.mouse(AppEvent.Kind.mouseButtonUp, 10, 10, 3);
  assert(f.takeSent().length == 0);

  // Covered, or disabled, when released.
  auto cover = new Widget(2);
  cover.rect = w.rect;
  cover.handleInput = true;
  f.down(10, 10);
  f.show(w, cover);
  f.up(10, 10);
  f.show(w);
  f.down(10, 10);
  w.inputEnabled = false;
  f.up(10, 10);
  assert(f.takeSent().length == 0);
}

// Press trigger fires once on press; both sources; without a PressState too.
unittest {
  auto f = new PressFixture(new MockWidgetSystemHost());
  auto w = makePressable(f.host, 1);
  w.components.pressAction.trigger = PressTrigger.press;
  f.show(w);
  f.down(10, 10);
  assert(f.takeSent().length == 1 && !f.isRepeating());
  f.up(10, 10);
  assert(f.takeSent().length == 0);

  f.host.focusWidget(w);
  assert(f.keyDown(Keycode.return_, Scancode.return_));
  assert(f.takeSent().length == 1);
  assert(f.keyUp(Keycode.return_, Scancode.return_));
  assert(f.takeSent().length == 0);

  w.components.pressState = null;
  w.components.pressAction.repeat = PressRepeat(true);
  f.down(10, 10);
  f.repeatTick();
  assert(f.takeSent().length == 2);
  f.up(10, 10);
  assert(!f.isRepeating());
}

// Repeat: delay then interval, paused while dragged off, and every stop.
unittest {
  auto f = new PressFixture(new MockWidgetSystemHost());
  auto w = makePressable(f.host, 1);
  auto other = makePressable(f.host, 2);
  other.rect = RectF(100, 0, 50, 20);
  w.components.pressAction.trigger = PressTrigger.press;
  w.components.pressAction.repeat = PressRepeat(true, 300, 50);
  f.show(w, other);

  void hold() {
    f.up(200, 10);
    f.takeSent();
    f.down(10, 10);
    assert(f.takeSent().length == 1 && f.isRepeating());
  }

  hold();
  const TimerId delayId = f.actions.getRepeatTimerId();
  f.repeatTick();
  assert(f.actions.getRepeatTimerId() != delayId && f.isRepeating());
  f.repeatTick();
  assert(f.takeSent().length == 2);
  f.move(80, 10);
  f.repeatTick();
  assert(f.takeSent().length == 0 && f.isRepeating());
  f.move(10, 10);
  f.repeatTick();
  assert(f.takeSent().length == 1);
  f.up(10, 10);
  assert(!f.isRepeating());

  hold();
  f.leaveWindow();
  assert(!f.isRepeating());

  hold();
  w.inputEnabled = false;
  f.repeatTick();
  assert(!f.isRepeating() && f.takeSent().length == 0);
  w.inputEnabled = true;

  hold();
  w.visible = false;
  f.preLayout();
  assert(!f.isRepeating());
  w.visible = true;

  hold();
  f.actions.onWidgetReleased(w);
  assert(!f.isRepeating());

  hold();
  f.down(110, 10);
  assert(!f.isRepeating());

  // A key press takes the repeat over; the older mouse release keeps it.
  hold();
  f.host.focusWidget(w);
  f.keyDown(Keycode.space, Scancode.space);
  assert(f.takeSent().length == 1);
  f.up(10, 10);
  assert(f.isRepeating());
  f.keyUp(Keycode.space, Scancode.space);
  assert(!f.isRepeating());

  hold();
  f.unregister();
  assert(!f.isRepeating());
}

// The pointer leaves the window and returns with the button held: a click.
unittest {
  auto f = new PressFixture(new MockWidgetSystemHost());
  auto w = makePressable(f.host, 1);
  f.show(w);
  f.down(10, 10);
  f.leaveWindow();
  assert(!w.components.pressState.isPressed());
  f.move(10, 10);
  f.up(10, 10);
  assert(f.takeSent().length == 1);

  f.down(10, 10);
  f.leaveWindow();
  f.up(200, 10);
  assert(f.takeSent().length == 0);
}

// Through a whole `UiSystem`: `PressAction` is wired to the input systems.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  assert(ui.findWidgetSystem!PressActionSystem() !is null);
  assert(ui.findWidgetSystem!StateLookSystem() !is null);
  const ev = ui.getEvents().register("test.wired");
  auto w = ui.makeWidget();
  w.rect = RectF(0, 0, 50, 20);
  w.handleInput = true;
  w.components.pressAction = new PressAction();
  w.components.pressAction.event = ev;
  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.visibleWidgets = [VisibleWidget(w, w.rect, false, RectF.init)];
  foreach (kind; [
    AppEvent.Kind.mouseButtonDown, AppEvent.Kind.mouseButtonUp
  ]) {
    ui.findWidgetSystem!InputSystem().handleEvent(AppEvent.mouseEvent(
      kind, AppEvent.MouseData(1, 10, 10, 0, 0, 0, 1)
    ), ctx);
  }
  const sent = ui.takeQueuedForTest();
  assert(sent.length == 1 && sent[0].getView().id == ev);
}
