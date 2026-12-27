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
import yguilib.timers : FrameTime;
import yguilib.widgets.system : SystemEventResult, WidgetSystem;
import yguilib.widgets.widget : WidgetUpdateScope;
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
    // Step 0 always runs (handles queued events, syncTheme, dirty tree).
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

  /// Syncs `ThemeModel` changes into the clear color, systems, and root tree.
  void syncTheme() {
    if (!fHost.updateThemeTracker()) {
      return;
    }
    fHost.applyClearColor();
    Window win = fHost.getMainWindow();
    fHost.getSystemPipeline().notifyThemeChanged(win);
    if (win !is null && win.rootWidget !is null) {
      win.rootWidget.update(WidgetUpdateScope.visuals);
    }
  }

  /// Milliseconds until the next due timer, frame, or pending system update;
  /// -1 when completely idle.
  int getNextWaitTimeoutMs() const {
    import std.algorithm.comparison : min;

    if (fPendingSystemUpdate) {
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
    LoopStep step;
    drainEventsPhase(step);
    if (!step.keepRunning) {
      return false;
    }
    flushUpdatesPhase(step);
    if (!step.keepRunning) {
      return false;
    }
    runTimedPhase(step);
    if (!step.keepRunning) {
      return false;
    }
    flushUpdatesPhase(step);
    if (!step.keepRunning) {
      return false;
    }
    presentPhase(step);
    return true;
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
    if (fPendingSystemUpdate) {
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
    Window win = fHost.getMainWindow();
    if (win is null || !event.isWindowEvent()) {
      return false;
    }
    if (isMainWindowEvent(event.getWindow().windowId)) {
      win.handleWindowEvent(event);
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
      if (!step.keepRunning || result.consume) {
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
      if (!step.keepRunning) {
        return;
      }
    }
  }

  void flushUpdatesPhase(ref LoopStep step) {
    if (fPendingSystemUpdate) {
      step.systemUpdate = true;
      fPendingSystemUpdate = false;
    }
    if (!step.broadcastUpdate && !step.systemUpdate) {
      return;
    }
    const bool runControllers = step.broadcastUpdate;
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
        if (!step.keepRunning) {
          return;
        }
      }
    }
    fHost.getSystemPipeline().runUpdatePhase(fHost.getMainWindow());
  }

  void runTimedPhase(ref LoopStep step) {
    const long nowNs = fHost.getNowNs();
    Window win = fHost.getMainWindow();
    auto pipeline = fHost.getSystemPipeline();
    fHost.fireDueTimers(nowNs, (TimerEntry entry, float dt) {
      if (!step.keepRunning) {
        return;
      }
      if (auto ctrl = cast(Controller) entry.owner) {
        step.applyEffects(ctrl, ctrl.onTimer(entry.id, dt));
      } else if (auto sys = cast(WidgetSystem) entry.owner) {
        pipeline.runSystemTimer(sys, win, entry.id, dt);
      }
    });
    if (!step.keepRunning) {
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
        if (!step.keepRunning) {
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
    const bool swapped = renderIfNeeded(step.dirtyViews, step.pipelinePass);
    if (step.frameRan) {
      Window win = fHost.getMainWindow();
      fHost.endFrameClock(
        swapped && win !is null && win.isVsyncOn() && win.isShown()
      );
    }
  }

  /// Updates the dirty views and renders. Returns true if it swapped buffers.
  bool renderIfNeeded(
    ref const ControllerDirtyList dirtyViews,
    bool needRender
  ) {
    if (!dirtyViews.empty) {
      SmallBuffer!(Controller, 16) activeBuf;
      fHost.snapshotControllers(activeBuf);
      foreach (c; activeBuf[]) {
        if (c !is null && dirtyViews.contains(c)) {
          c.updateView();
        }
      }
    }

    syncTheme();
    Window win = fHost.getMainWindow();
    auto pipeline = fHost.getSystemPipeline();
    const bool treeNeedsRender = win !is null &&
      win.rootWidget !is null &&
      (win.rootWidget.isTreeDirty() || win.rootWidget.isTreeLayoutDirty());
    if (needRender || treeNeedsRender) {
      return pipeline.updateAndRender(win);
    }
    pipeline.checkMissedUpdates(win);
    return false;
  }

  UiSystemImpl fHost;
  TouchPinch fTouchPinch;
  bool fPendingSystemUpdate = false;
}
