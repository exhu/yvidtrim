module yguilib.controller;
import yguilib.events.app_event : AppEvent;
import yguilib.timers : FrameTime, invalidTimerId, TimerId, TimerMode;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;

interface Controller {
  /// Returns true if this controller consumes `ev` (stopping propagation to
  /// older controllers and bubble widget systems).
  bool handleEvent(in AppEvent ev);

  /// Called in Phase 2 convergence when one or more `ModelStore` slots
  /// watched by this controller committed. May commit derived models
  /// (which trigger another convergence pass in the same step, bounded by
  /// `maxSyncPasses`).
  void onModelsChanged();

  /// Called in Phase 2 for each due timer owned by this controller.
  void onTimer(TimerId id, float dt);

  /// Called in Phase 2 after due timers for a frame requested via
  /// `requestFrame(maxFps)`.
  void onFrame(in FrameTime time);

  void onPush();
  void onPop();

  /// Called when a widget is released so controllers can clean up references.
  void onWidgetReleased(Widget w);
}

/// Base controller providing default no-op implementations. Quit on
/// `windowClose`/`appQuit` is the dispatcher's default when no controller
/// consumes the event (consume it to intercept quit, e.g. to confirm).
class DefaultController : Controller {

  @disable this();

  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    fUiSystem = uiSystem;
  }

  override bool handleEvent(in AppEvent ev) {
    return false;
  }

  override void onModelsChanged() {
  }

  override void onTimer(TimerId id, float dt) {
  }

  override void onFrame(in FrameTime time) {
  }

  override void onPush() {
  }

  override void onPop() {
  }

  override void onWidgetReleased(Widget w) {
  }

  /// Posts `ev` to the UI system's event queue (thread-safe).
  void sendAppEvent(AppEvent ev) {
    fUiSystem.sendAppEvent(ev);
  }

  /// Stops the main event loop immediately after the current callback.
  void requestQuit() {
    fUiSystem.requestQuit();
  }

protected:
  UiSystem getUiSystem() {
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

  /// Requests one `onFrame` call, at most `maxFps` per second (`displayFps` =
  /// every displayed frame); see `WidgetSystemHost.requestControllerFrame`.
  void requestFrame(uint maxFps) {
    fUiSystem.requestControllerFrame(this, maxFps);
  }

private:
  invariant {
    assert(fUiSystem !is null);
  }

  UiSystem fUiSystem;
}

// Verifies DefaultController fallbacks and timer/quit helpers.
unittest {
  import yguilib.events.event_id : EventId;
  import yguilib.internal.uisystem_impl : UiSystemImpl;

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

    UiSystem getHost() {
      return getUiSystem();
    }
  }

  auto ui = new UiSystemImpl(null);
  auto ctrl = new TestCtrl(ui);
  assert(ctrl.getHost() is ui);
  ctrl.onModelsChanged();
  ctrl.onTimer(invalidTimerId, 0.016f);
  ctrl.onFrame(FrameTime(0, 0.016f));

  // Quit and redraw are handled by the event loop, not the controller.
  assert(!ctrl.handleEvent(AppEvent(AppEvent.Kind.windowClose)));
  assert(!ctrl.handleEvent(AppEvent(AppEvent.Kind.appQuit)));
  assert(!ctrl.handleEvent(
    AppEvent.windowEvent(
      AppEvent.Kind.windowExposed,
      AppEvent.WindowData(0, 0, 0)
    )
  ));
  assert(!ctrl.handleEvent(
    AppEvent.userEvent(AppEvent.UserData(EventId(1)))
  ));

  TimerId tid = ctrl.beginTimer(50, TimerMode.oneShot);
  assert(tid != invalidTimerId);
  assert(ui.isTimerActive(tid));
  ctrl.endTimer(tid);
  assert(tid == invalidTimerId);

  ctrl.requestQuit();
  assert(ui.getEventLoopForTest().isQuitRequested());
}
