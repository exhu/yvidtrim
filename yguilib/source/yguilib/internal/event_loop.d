/**
 * Internal phased event-loop engine for `UiSystemImpl`.
 */
module yguilib.internal.event_loop;

package(yguilib):

import std.logger : warningf;
import std.typecons : Nullable;
import yguilib.clibs.sdl3;
import yguilib.controller : Controller, Effects;
import yguilib.events.app_event : AppEvent;
import yguilib.events.internal.sdl_events : appEventFromSdlEvent,
  eventInLogicUnits;
import yguilib.events.internal.touch_pinch : TouchPinch;
import yguilib.internal.allochelpers : SmallBuffer;
import yguilib.internal.frame_clock : fallbackRefreshHz;
import yguilib.internal.memstats : telemetrySampleHeap;
import yguilib.internal.timer_service : TimerEntry;
import yguilib.internal.uisystem_impl : UiSystemImpl;
import yguilib.model_store : ModelStore, ViewWatch;
import yguilib.timers : FrameTime;
import yguilib.widgets.system : SystemEventResult, WidgetSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.window : Window;

final class EventLoop {
  @disable this();

  this(UiSystemImpl host) {
    assert(host !is null, "host must not be null");
    fHost = host;
  }

  invariant {
    assert(fHost !is null);
  }

  /// Marks that `SystemPhase.update` should run without waking controllers.
  void requestSystemUpdate() {
    fPendingSystemUpdate = true;
  }

  /// Requests immediate loop termination after the current callback returns.
  void requestQuit() {
    fQuitRequested = true;
  }

  /// True when `requestQuit()` has been called for the current loop run.
  bool isQuitRequested() const nothrow @safe @nogc {
    return fQuitRequested;
  }

  /// Clears a prior quit request (called at the start of `mainEventLoop()`).
  void resetQuitRequested() {
    fQuitRequested = false;
  }

  /// True when a system-only update is pending.
  bool hasPendingSystemUpdate() const nothrow @safe @nogc {
    return fPendingSystemUpdate;
  }

  /// Runs one complete iteration: wait if idle, poll SDL, execute step body,
  /// sample heap telemetry. Returns false when quit was requested.
  bool runStep() {
    waitForEventsIfIdle();
    drainSdlEvents();
    const bool keepRunning = runStepBody();
    if (keepRunning) {
      telemetrySampleHeap();
    }
    return keepRunning;
  }

  /// Executes one step without waiting for SDL events or sampling telemetry.
  /// Returns false when quit was requested.
  bool runStepWithoutWait() {
    return runStepBody();
  }

  /// Test-only: runs up to 2 non-blocking steps (used by `runQueuedEvents`).
  /// Compiled only under `version (unittest)` as a template so downstream app
  /// tests (`yvidtrim_test`, `guidemo_test`) link cleanly against `libyguilib`.
  version (unittest) void runQueuedSteps()() {
    // Step 0 always runs (handles queued events, dirty models, dirty tree).
    // Step 1 drains follow-up events or updates queued during step 0.
    foreach (i; 0 .. 2) {
      if (i > 0 && !fHost.hasPendingQueuedWork()) {
        break;
      }
      if (!runStepBody()) {
        break;
      }
    }
  }

  /// Dispatches one discrete event (used by `dispatchForTest`).
  void dispatchDiscreteEventForTest(AppEvent event) {
    LoopStep step;
    dispatchDiscreteEvent(event, step);
  }

  /// Runs Phase 3 presentation only (used by `presentForTest`).
  void presentOnly() {
    LoopStep step;
    presentPhase(step);
  }

  /// Converges models committed before the main loop starts and updates
  /// their views (used before creating the main window).
  void flushInitialModels() {
    if (!fHost.getModelStore().hasDirtySlots()) {
      return;
    }
    LoopStep step;
    flushUpdatesPhase(step);
    runDirtyViews(step);
  }

  /// Milliseconds until the next due timer, frame, or pending system update;
  /// -1 when completely idle.
  int getNextWaitTimeoutMs() const {
    import std.algorithm.comparison : min;

    if (fPendingSystemUpdate || fHost.getModelStoreConst().hasDirtySlots()) {
      return 0;
    }
    const long nowNs = fHost.getNowNs();
    const int timerMs = fHost.nextTimerWaitTimeoutMs(nowNs);
    const int frameMs = fHost.nextFrameWaitTimeoutMs(nowNs);
    if (timerMs < 0 || frameMs < 0) {
      return timerMs < 0 ? frameMs : timerMs;
    }
    return min(timerMs, frameMs);
  }

  alias ControllerDirtyList = SmallBuffer!(Controller, 16);

  struct LoopStep {
    bool keepRunning = true;
    /// Phase 2: run Controller.update() on all active controllers and
    /// SystemPhase.update on widget systems.
    bool broadcastUpdate = false;
    /// Phase 2: run SystemPhase.update only.
    bool systemUpdate = false;
    /// Phase 3: run widget pipeline even when rootWidget is not yet dirty.
    bool pipelinePass = false;
    /// True when FrameClock ran at least one onFrame callback in this step.
    bool frameRan = false;
    ControllerDirtyList dirtyViews;
    SmallBuffer!(ViewWatch, 16) dirtyViewCallbacks;

    void applyEffects(Controller ctrl, in Effects eff) {
      assert(ctrl !is null);
      broadcastUpdate |= eff.update;
      if (eff.view) {
        dirtyViews.addUnique(ctrl);
      }
      if (eff.quit) {
        keepRunning = false;
      }
    }
  }

  /**
   * Dispatches a discrete event in three passes:
   * 1. capture: `SystemPhase.capture` widget systems; consumed -> done.
   * 2. controllers from newest (active) to oldest, stopping on `consume` or
   *    quit. Blocking barrier: while `hasBlockingInputContext()`, raw input
   *    events (keyboard, text, mouse, wheel) skip all controllers.
   * 3. bubble: `SystemPhase.event` widget systems, unless a controller
   *    consumed the event or quit was requested.
   * Without a consuming controller, `windowClose`/`appQuit` then quit.
   */
  void dispatchDiscreteEvent(AppEvent event, ref LoopStep step) {
    assert(
      event.getKind() != AppEvent.Kind.widgetSystem,
      "widgetSystem events bypass the controller stack"
    );
    step.pipelinePass |= handleMainWindowEvent(event);
    if (event.getKind() == AppEvent.Kind.windowFocusLost &&
        fHost.getCapturedWidget() !is null) {
      fHost.leaveCapturedMode();
    }

    Window win = fHost.getMainWindow();
    auto pipeline = fHost.getSystemPipeline();
    const SystemEventResult captured = pipeline.handleCaptureEvent(
      event,
      win
    );
    step.pipelinePass |= captured.requestPipelinePass;
    if (captured.consumed) {
      return;
    }

    if (dispatchToControllers(event, step)) {
      return;
    }

    step.pipelinePass |= pipeline.handleEvent(
      event,
      win
    ).requestPipelinePass;
    if (event.getKind() == AppEvent.Kind.windowClose ||
        event.getKind() == AppEvent.Kind.appQuit) {
      step.keepRunning = false;
    }
  }

private:

  bool runStepBody() {
    if (fQuitRequested) {
      return false;
    }
    LoopStep step;
    drainEventsPhase(step);
    if (!step.keepRunning || fQuitRequested) {
      return false;
    }
    flushUpdatesPhase(step);
    if (!step.keepRunning || fQuitRequested) {
      return false;
    }
    runTimedPhase(step);
    if (!step.keepRunning || fQuitRequested) {
      return false;
    }
    flushUpdatesPhase(step);
    if (!step.keepRunning || fQuitRequested) {
      return false;
    }
    presentPhase(step);
    return !fQuitRequested;
  }

  void enqueueSdlEvent(in yguilib_sdl3_Event sdlEv) {
    const bool finger = sdlEv.type == yguilib_sdl3_EventType.fingerDown
      || sdlEv.type == yguilib_sdl3_EventType.fingerMotion
      || sdlEv.type == yguilib_sdl3_EventType.fingerUp;
    Nullable!AppEvent appEv = finger
      ? fTouchPinch.eventFromFinger(sdlEv.finger)
      : appEventFromSdlEvent(sdlEv);
    if (!appEv.isNull) {
      Window win = fHost.getMainWindow();
      fHost.sendAppEvent(eventInLogicUnits(
        appEv.get(),
        win !is null ? win.getPointsPerUnit() : 1.0f
      ));
    }
  }

  void waitForEventsIfIdle() {
    if (fPendingSystemUpdate || fHost.getModelStore().hasDirtySlots()) {
      return;
    }
    if (!fHost.prepareBusToWait()) {
      return;
    }
    const int waitMs = getNextWaitTimeoutMs();
    if (waitMs == 0) {
      return;
    }
    yguilib_sdl3_Event sdlEv;
    const int res = yguilib_sdl3_wait_event(&sdlEv, waitMs);
    if (res > 0) {
      enqueueSdlEvent(sdlEv);
    } else if (res < 0) {
      warningf(
        "yguilib_sdl3_wait_event failed (res=%d, waitMs=%d)",
        res,
        waitMs
      );
    }
  }

  void drainSdlEvents() {
    yguilib_sdl3_Event sdlEv;
    while (yguilib_sdl3_poll_event(&sdlEv) > 0) {
      enqueueSdlEvent(sdlEv);
    }
  }

  bool isMainWindowEvent(uint windowId) const {
    const Window win = fHost.getMainWindowConst();
    return (windowId == 0 || win.id == 0 || windowId == win.id);
  }

  bool handleMainWindowEvent(in AppEvent event) {
    if (!event.isWindowEvent()) {
      return false;
    }
    Window win = fHost.getMainWindow();
    if (win is null) {
      if (event.getKind() == AppEvent.Kind.windowEnterFullscreen) {
        fHost.setFullscreen(true);
      } else if (event.getKind() == AppEvent.Kind.windowLeaveFullscreen) {
        fHost.setFullscreen(false);
      }
      return false;
    }
    if (isMainWindowEvent(event.getWindow().windowId)) {
      win.handleWindowEvent(event);
      fHost.syncWindowMetricsModel();
      if (win.rootWidget !is null && event.isWindowRedrawEvent()) {
        win.rootWidget.update(WidgetUpdateScope.all);
        return true;
      }
    }
    return false;
  }

  /**
   * Runs `handleEvent` on controllers from newest to oldest, stopping on
   * `consume` or quit; records effects in `step`. Returns true if handled
   * (consumed or quit).
   */
  bool dispatchToControllers(AppEvent event, ref LoopStep step) {
    const bool inputBlocked = (event.isKeyboardEvent() ||
      event.isMouseEvent() || event.isGamepadEvent()) &&
      fHost.hasBlockingInputContext();
    if (inputBlocked) {
      return false;
    }

    SmallBuffer!(Controller, 16) activeBuf;
    fHost.snapshotControllers(activeBuf);

    foreach_reverse (c; activeBuf[]) {
      if (c is null) {
        continue;
      }

      const Controller.HandleResult result = c.handleEvent(event);
      step.applyEffects(c, result.effects);
      if (!step.keepRunning || fQuitRequested || result.consume) {
        return true;
      }
    }
    return false;
  }

  void drainEventsPhase(ref LoopStep step) {
    enum size_t maxEventsPerStep = 256;
    size_t processed = 0;
    Window win = fHost.getMainWindow();
    auto pipeline = fHost.getSystemPipeline();
    while (processed < maxEventsPerStep) {
      if (processed > 0 && fHost.hasDueTimers(fHost.getNowNs())) {
        break;
      }
      Nullable!AppEvent nullableEvent = fHost.nextAppEvent();
      if (nullableEvent.isNull) {
        break;
      }
      processed++;
      AppEvent event = nullableEvent.get();
      if (event.getKind() == AppEvent.Kind.update) {
        step.broadcastUpdate = true;
        continue;
      }
      if (event.getKind() == AppEvent.Kind.widgetSystem) {
        // Routed straight to its system; controllers never see it.
        step.pipelinePass |= pipeline.runSystemEvent(
          event,
          win
        ).requestPipelinePass;
        continue;
      }
      dispatchDiscreteEvent(event, step);
      if (!step.keepRunning || fQuitRequested) {
        return;
      }
    }
  }

  void flushUpdatesPhase(ref LoopStep step) {
    if (fPendingSystemUpdate) {
      step.systemUpdate = true;
      fPendingSystemUpdate = false;
    }
    ModelStore store = fHost.getModelStore();
    if (!step.broadcastUpdate && !step.systemUpdate &&
        !store.hasDirtySlots()) {
      return;
    }
    const bool runControllers = step.broadcastUpdate;
    const bool runSystemUpdate = step.systemUpdate;
    step.broadcastUpdate = false;
    step.systemUpdate = false;
    if (runControllers) {
      SmallBuffer!(Controller, 16) activeBuf;
      fHost.snapshotControllers(activeBuf);
      foreach_reverse (c; activeBuf[]) {
        if (c is null) {
          continue;
        }
        const Effects eff = c.update();
        assert(
          !eff.update,
          "Controller.update() must not return Effects.update; " ~
            "call requestUpdate() instead"
        );
        step.applyEffects(c, eff);
        if (!step.keepRunning || fQuitRequested) {
          return;
        }
      }
    }
    runModelConvergence(step);
    if (!step.keepRunning || fQuitRequested) {
      return;
    }
    if (runControllers || runSystemUpdate) {
      fHost.getSystemPipeline().runUpdatePhase(fHost.getMainWindow());
    }
  }

  void runModelConvergence(ref LoopStep step) {
    enum size_t maxSyncPasses = 4;
    ModelStore store = fHost.getModelStore();
    if (!store.hasDirtySlots()) {
      return;
    }
    SmallBuffer!(WidgetSystem, 8) dirtySystems;
    SmallBuffer!(uint, 32) dirtySlots;
    SmallBuffer!(Controller, 16) subscribedCtrls;
    SmallBuffer!(Controller, 16) activeBuf;

    foreach (_; 0 .. maxSyncPasses) {
      if (!store.hasDirtySlots()) {
        break;
      }
      store.takeDirtySlots(dirtySlots);
      subscribedCtrls.clear();
      store.collectDirtyObservers(
        dirtySlots[],
        subscribedCtrls,
        step.dirtyViewCallbacks,
        dirtySystems
      );
      if (!subscribedCtrls.empty) {
        fHost.snapshotControllers(activeBuf);
        foreach_reverse (c; activeBuf[]) {
          if (!step.keepRunning || fQuitRequested) {
            return;
          }
          if (c !is null && subscribedCtrls.contains(c)) {
            c.onModelsChanged();
          }
        }
      }
    }
    debug {
      assert(
        !store.hasDirtySlots(),
        "Cyclic model update detected after 4 passes: " ~
          store.describeDirtySlots()
      );
    }
    Window win = fHost.getMainWindow();
    auto pipeline = fHost.getSystemPipeline();
    foreach (sys; dirtySystems[]) {
      if (sys !is null) {
        step.pipelinePass |= pipeline.runSystemModelsChanged(sys, win);
      }
    }
  }

  void runTimedPhase(ref LoopStep step) {
    const long nowNs = fHost.getNowNs();
    Window win = fHost.getMainWindow();
    auto pipeline = fHost.getSystemPipeline();
    fHost.fireDueTimers(nowNs, (TimerEntry entry, float dt) {
      if (!step.keepRunning || fQuitRequested) {
        return;
      }
      if (auto ctrl = cast(Controller) entry.owner) {
        step.applyEffects(ctrl, ctrl.onTimer(entry.id, dt));
      } else if (auto sys = cast(WidgetSystem) entry.owner) {
        pipeline.runSystemTimer(sys, win, entry.id, dt);
      }
    });
    if (!step.keepRunning || fQuitRequested) {
      return;
    }
    runRequestedFrames(step);
  }

  void runRequestedFrames(ref LoopStep step) {
    const long nowNs = fHost.getNowNs();
    if (fHost.nextFrameWaitTimeoutMs(nowNs) < 0) {
      return;
    }
    Window win = fHost.getMainWindow();
    auto pipeline = fHost.getSystemPipeline();
    fHost.setFrameRefreshHz(getFrameRateHz());
    step.frameRan = fHost.runDueFrames(
      nowNs,
      (Object owner, in FrameTime time) {
        if (!step.keepRunning || fQuitRequested) {
          return;
        }
        if (auto ctrl = cast(Controller) owner) {
          step.applyEffects(ctrl, ctrl.onFrame(time));
        } else if (auto sys = cast(WidgetSystem) owner) {
          pipeline.runSystemFrame(sys, win, time);
        }
      }
    );
  }

  /// Display refresh rate, or a low rate while the window cannot be seen: just
  /// enough to let the animations end.
  float getFrameRateHz() const {
    enum float hiddenHz = 10.0f;
    const Window win = fHost.getMainWindowConst();
    if (win is null) {
      return fallbackRefreshHz;
    }
    return win.isShown() ? win.getRefreshHz() : hiddenHz;
  }

  void presentPhase(ref LoopStep step) {
    const bool swapped = renderIfNeeded(step);
    if (step.frameRan) {
      Window win = fHost.getMainWindow();
      fHost.endFrameClock(
        swapped && win !is null && win.isVsyncOn() && win.isShown()
      );
    }
  }

  void runDirtyViews(ref LoopStep step) {
    ModelStore store = fHost.getModelStore();
    store.setInPresentViews(true);
    scope (exit) store.setInPresentViews(false);

    if (!step.dirtyViews.empty) {
      SmallBuffer!(Controller, 16) activeBuf;
      fHost.snapshotControllers(activeBuf);
      foreach (c; activeBuf[]) {
        if (c !is null && step.dirtyViews.contains(c)) {
          c.updateView();
        }
      }
    }
    foreach (ref watch; step.dirtyViewCallbacks[]) {
      if (isViewWatchAlive(watch)) {
        watch.callback();
      }
    }
  }

  bool isViewWatchAlive(in ViewWatch watch) const {
    if (watch.owner is null) {
      return true;
    }
    if (auto w = cast(const Widget) watch.owner) {
      return !w.getReleased();
    }
    if (auto c = cast(const Controller) watch.owner) {
      return fHost.hasController(c);
    }
    return true;
  }

  /// Updates the dirty views and renders. Returns true if it swapped buffers.
  bool renderIfNeeded(ref LoopStep step) {
    runDirtyViews(step);
    Window win = fHost.getMainWindow();
    auto pipeline = fHost.getSystemPipeline();
    const bool treeNeedsRender = win !is null &&
      win.rootWidget !is null &&
      (win.rootWidget.isTreeDirty() || win.rootWidget.isTreeLayoutDirty());
    if (step.pipelinePass || treeNeedsRender) {
      return pipeline.updateAndRender(win);
    }
    pipeline.checkMissedUpdates(win);
    return false;
  }

  UiSystemImpl fHost;
  TouchPinch fTouchPinch;
  bool fPendingSystemUpdate = false;
  bool fQuitRequested = false;
}
