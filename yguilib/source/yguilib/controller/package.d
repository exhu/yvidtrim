module yguilib.controller;
import yguilib.events : AppEvent;
import yguilib.timercontrol : TimerId, invalidTimerId;
import yguilib.timers : TimerMode;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget;

alias HandleResult = Controller.HandleResult;

/// Side-effect flags returned by `Controller.handleEvent`,
/// `Controller.update`, and `Controller.onTimer`.
struct Effects {
  /// Request Phase 2a `update()` on this controller.
  bool update = false;
  /// Request Phase 3 `updateView()` on this controller.
  bool view = false;
  /// Request main event loop termination.
  bool quit = false;

  /// Combines two `Effects` values with bitwise OR per flag.
  Effects opBinary(string op)(in Effects rhs) const nothrow @safe pure
  if (op == "|") {
    return Effects(
      update || rhs.update,
      view || rhs.view,
      quit || rhs.quit
    );
  }

  /// Combines `rhs` into `this` in place (`e |= other`).
  ref Effects opOpAssign(string op)(in Effects rhs) nothrow @safe pure
  if (op == "|") {
    update |= rhs.update;
    view |= rhs.view;
    quit |= rhs.quit;
    return this;
  }

  /// Empty effects (all false).
  static Effects none() nothrow @safe pure {
    return Effects(false, false, false);
  }

  /// Effects requesting `update()`.
  static Effects withUpdate() nothrow @safe pure {
    return Effects(true, false, false);
  }

  /// Effects requesting `updateView()`.
  static Effects withView() nothrow @safe pure {
    return Effects(false, true, false);
  }

  /// Effects requesting quit.
  static Effects withQuit() nothrow @safe pure {
    return Effects(false, false, true);
  }
}

interface Controller {
  struct HandleResult {
    Effects effects;
    /// this controller consumes the event
    bool consume = false;

    bool isQuit() const nothrow @safe pure {
      return effects.quit;
    }

    bool isUpdateView() const nothrow @safe pure {
      return effects.view;
    }

    /// No effects, event not consumed.
    static HandleResult nothing() nothrow @safe pure {
      return HandleResult(Effects(), false);
    }

    /// Event consumed with no effects.
    static HandleResult consumed() nothrow @safe pure {
      return HandleResult(Effects(), true);
    }

    /// Event consumed and `update()` requested.
    static HandleResult consumedUpdate() nothrow @safe pure {
      return HandleResult(Effects.withUpdate(), true);
    }

    /// Event consumed and `updateView()` requested.
    static HandleResult consumedView() nothrow @safe pure {
      return HandleResult(Effects.withView(), true);
    }

    /// Event not consumed, `updateView()` requested.
    static HandleResult view() nothrow @safe pure {
      return HandleResult(Effects.withView(), false);
    }

    /// Event not consumed, `update()` requested.
    static HandleResult update() nothrow @safe pure {
      return HandleResult(Effects.withUpdate(), false);
    }

    /// Event not consumed, quit requested.
    static HandleResult quit() nothrow @safe pure {
      return HandleResult(Effects.withQuit(), false);
    }

    /// Event consumed, quit requested.
    static HandleResult consumedQuit() nothrow @safe pure {
      return HandleResult(Effects.withQuit(), true);
    }
  }

  /// handleEvent may be called more than once before updateView or update,
  /// and it should be lightweight and quick.
  /// Move complex event handling to `update` method.
  HandleResult handleEvent(AppEvent ev);

  /// Called once, and then uisystem is called to recheck models and update if
  /// true.
  /// Put view model update code (or calls to ui) there.
  /// Returns true if ui layer should be redrawn.
  bool updateView();

  /// Called in Phase 2 when a model-sync update is requested
  /// (`Effects.update`, `requestUpdate()`, or `requestUpdateAll()`).
  /// Only `view` and `quit` are allowed; returning `update` asserts.
  Effects update();

  /**
   * Called independently in Phase 2b for each due timer owned by this
   * controller.
   *
   * Return `Effects.withUpdate()` (or call `requestUpdate()`) if model/logic
   * recalculation is needed, `Effects.withView()` to request `updateView()`
   * immediately during the current update step (e.g., preemptive animations),
   * or `Effects.withQuit()` to exit the event loop.
   */
  Effects onTimer(TimerId id, float dt);

  void onPush();
  void onPop();
  /**
   * True if this controller still receives input events (keyboard, text,
   * mouse, wheel) while a modal scope is active (`UiSystem.modalActive`,
   * e.g. a dialog is shown). Other events (window, quit, user, view) reach
   * every controller regardless. Used by global tools such as screenshot
   * and debug-draw shortcuts.
   */
  @property bool inputUnderModal() const;

  void sendAppEvent(AppEvent ev);

  /// Called when a widget is released so controllers can clean up references.
  void onWidgetReleased(Widget w);
}

/// Base controller implementing default redraw handling. Quit on
/// `windowClose`/`appQuit` is the dispatcher's default when no controller
/// consumes the event (consume it to intercept quit, e.g. to confirm).
class DefaultController : Controller {

  @disable this();

  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    fUiSystem = uiSystem;
  }

  override Effects update() {
    return Effects();
  }

  override Effects onTimer(TimerId id, float dt) {
    return Effects();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.isWindowRedrawEvent()) {
      return HandleResult.view();
    }

    return HandleResult.nothing();
  }

  override bool updateView() {
    return true;
  }

  override void onPush() {
  }

  override void onPop() {
  }

  /// False by default; see `inputUnderModal(bool)`.
  @property override bool inputUnderModal() const {
    return fInputUnderModal;
  }

  override void onWidgetReleased(Widget w) {
  }

  override void sendAppEvent(AppEvent ev) {
    fUiSystem.sendAppEvent(ev);
  }

  /// Request a targeted Phase 2a `update()` on this controller (thread-safe).
  void requestUpdate() {
    sendAppEvent(AppEvent.makeNoRepeatUpdate(this));
  }

  /// Request Phase 2a `update()` on all active controllers (thread-safe).
  /// Use when a shared model was mutated and dependent controllers must sync.
  void requestUpdateAll() {
    sendAppEvent(AppEvent.makeNoRepeatUpdate(null));
  }

  void sendQuit() {
    sendAppEvent(AppEvent(AppEvent.Kind.appQuit));
  }

protected:
  UiSystem uiSystem() {
    return fUiSystem;
  }

  TimerId startTimer(
    uint intervalMs,
    TimerMode mode
  ) {
    return fUiSystem.startControllerTimer(this, intervalMs, mode);
  }

  void stopTimer(ref TimerId id) {
    if (id != invalidTimerId) {
      fUiSystem.stopTimer(id);
      id = invalidTimerId;
    }
  }

  /// Opts this controller in (`true`) or out of input events while a modal
  /// scope is active (see `Controller.inputUnderModal`).
  @property void inputUnderModal(bool enabled) {
    fInputUnderModal = enabled;
  }

private:
  invariant {
    assert(fUiSystem !is null);
  }

  UiSystem fUiSystem;
  bool fInputUnderModal = false;
}

// Verifies Effects, HandleResult helpers, and DefaultController fallbacks.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  const Effects combined = Effects.withUpdate() | Effects.withView();
  assert(combined.update && combined.view && !combined.quit);
  Effects acc;
  acc |= Effects.withQuit();
  assert(!acc.update && !acc.view && acc.quit);

  auto quitRes = HandleResult.quit();
  assert(quitRes.isQuit());
  assert(!quitRes.isUpdateView());

  auto redrawRes = HandleResult.view();
  assert(!redrawRes.isQuit());
  assert(redrawRes.isUpdateView());

  auto nothingRes = HandleResult.nothing();
  assert(!nothingRes.isQuit());
  assert(!nothingRes.isUpdateView());

  auto cuRes = HandleResult.consumedUpdate();
  assert(cuRes.consume && cuRes.effects.update && !cuRes.effects.view);

  class TestCtrl : DefaultController {
    this(UiSystem ui) {
      assert(ui !is null);
      super(ui);
    }

    TimerId beginTimer(uint ms, TimerMode mode) {
      return startTimer(ms, mode);
    }

    void endTimer(ref TimerId id) {
      stopTimer(id);
    }

    UiSystem host() {
      return uiSystem();
    }

    void optInModalInput() {
      inputUnderModal = true;
    }
  }

  auto ui = new UiSystemImpl(null);
  auto ctrl = new TestCtrl(ui);
  assert(ctrl.host() is ui);
  assert(ctrl.update() == Effects());
  assert(ctrl.onTimer(invalidTimerId, 0.016f) == Effects());
  assert(ctrl.updateView());
  assert(!ctrl.inputUnderModal);
  ctrl.optInModalInput();
  assert(ctrl.inputUnderModal);

  // Quit is the dispatcher's default, not the controller's.
  const HandleResult closeRes = ctrl.handleEvent(
    AppEvent(AppEvent.Kind.windowClose)
  );
  assert(!closeRes.isQuit() && !closeRes.consume);
  assert(!ctrl.handleEvent(AppEvent(AppEvent.Kind.appQuit)).isQuit());
  assert(
    ctrl.handleEvent(
      AppEvent.windowEvent(
        AppEvent.Kind.windowExposed,
        AppEvent.WindowData(0, 0, 0)
      )
    ).isUpdateView()
  );
  import yguilib.events.event_id : EventId;

  auto userRes = ctrl.handleEvent(
    AppEvent.userEvent(AppEvent.UserData(EventId(1)))
  );
  assert(userRes == HandleResult.nothing());

  TimerId tid = ctrl.beginTimer(50, TimerMode.oneShot);
  assert(tid != invalidTimerId);
  assert(ui.isTimerActive(tid));
  ctrl.endTimer(tid);
  assert(tid == invalidTimerId);

  ctrl.requestUpdate();
  ctrl.requestUpdateAll();
  ctrl.sendQuit();
}
