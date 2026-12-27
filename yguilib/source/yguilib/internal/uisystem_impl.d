module yguilib.internal.uisystem_impl;

package(yguilib):

import std.logger : warningf;
import std.typecons : Nullable;
import yguilib.internal.allochelpers : SmallBuffer;
import yguilib.clibs.sdl3;
import yguilib.commands.context : capturedInputContext, dialogInputContext,
  InputContext, InputContextStack, InputMode;
import yguilib.commands.registry : CommandRegistry;
import yguilib.commands.internal.command_key_system : CommandKeySystem;
import yguilib.internal.memstats : logMemStats, telemetrySampleHeap;
import yguilib.widgets.internal.key_activation_system : KeyActivationSystem;
import yguilib.timers : FrameTime, TimerId, TimerIntervalMs, TimerMode;
import yguilib.uisystem;
import yguilib.controller : Controller, DefaultController, Effects,
  HandleResult;
import yguilib.internal.controller_stack : ControllerStackStorage;
import yguilib.controls.internal.control_events : registerControlEvents;
import yguilib.controls.internal.control_models : registerControlModels;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId, EventRegistry, nullEventId;
import yguilib.model_registry : ModelRegistry;
import yguilib.events.internal.message_bus : MessageBus;
import yguilib.events.internal.sdl_events : appEventFromSdlEvent,
  eventInLogicUnits;
import yguilib.events.internal.touch_pinch : TouchPinch;
import yguilib.object_registry : ObjectRegistry;
import yguilib.model : ModelTracker;
import yguilib.settings : UiSettingsModel;
import yguilib.style : makeThemeModel;
import yguilib.theme : ColorRole, ThemeModel;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget, WidgetUpdateScope;
import yguilib.widgets.widget_view : passViewEvent, WidgetViewController,
  WidgetView;
import yguilib.widgets.internal.access_key_system : AccessKeySystem;
import yguilib.widgets.internal.attach_system : AttachSystem;
import yguilib.widgets.internal.focus_ring_system : FocusRingSystem;
import yguilib.widgets.internal.focus_system : FocusSystem;
import yguilib.widgets.internal.input_system;
import yguilib.widgets.internal.layout_system : LayoutSystem;
import yguilib.widgets.internal.system_pipeline : WidgetSystemPipeline;
import yguilib.widgets.internal.widget_painter : WidgetPainterSystem;
debug {
  import yguilib.widgets.internal.debug_draw_system : DebugDrawSystem;
}
import yguilib.widgets.internal.data_system: DataSystem;
import yguilib.widgets.internal.dialog_layer_system : DialogLayerSystem;
import yguilib.widgets.internal.key_events_system : KeyEventsSystem;
import yguilib.widgets.internal.popup_menu_system : PopupMenuSystem;
import yguilib.widgets.internal.press_action_system : PressActionSystem;
import yguilib.widgets.internal.scroll_system : ScrollSystem;
import yguilib.widgets.internal.state_look_system : StateLookSystem;
import yguilib.widgets.internal.switcher_system : SwitcherSystem;
import yguilib.widgets.internal.text_view_system : TextViewSystem;
import yguilib.widgets.internal.text_edit_system : TextEditSystem,
  acceptsTextInput;
import yguilib.widgets.internal.tooltip_system : TooltipSystem;
import yguilib.widgets.internal.virtlist_system : VirtListSystem;
import yguilib.widgets.internal.video_system : VideoSystem;
import yguilib.widgets.system : SystemEventResult, WidgetSystem;
import yguilib.window : SystemCursor, Window;
import yguilib.internal.frame_clock : fallbackRefreshHz, FrameClock;
import yguilib.internal.timer_service : TimerEntry, TimerService;

class UiSystemImpl : UiSystem {
  /// Constructs UiSystemImpl. Window w is allowed to be null in headless tests.
  this(Window w) {
    fMainWindow = w;
    fThemeTracker = ModelTracker!ThemeModel(makeThemeModel());
    fThemeTracker.update();
    fSettings = new UiSettingsModel();
    // First: systems register their event sets in their constructors.
    fEvents = new EventRegistry();
    fModels = new ModelRegistry();
    fCommands = new CommandRegistry(fEvents, &sendAppEvent);
    fInputContexts = new InputContextStack();
    messageBus = MessageBus(this);
    pipeline = new WidgetSystemPipeline(this);
    focusSystem = new FocusSystem();
    pipeline.registerSystem(focusSystem);
    inputSystem = new InputSystem(this);
    pipeline.registerSystem(inputSystem);
    pipeline.registerSystem(new LayoutSystem());
    pipeline.registerSystem(new VirtListSystem(this));
    pipeline.registerSystem(new ScrollSystem(this));
    pipeline.registerSystem(new AttachSystem());
    pipeline.registerSystem(new WidgetPainterSystem());
    pipeline.registerSystem(new FocusRingSystem(focusSystem));
    debug {
      pipeline.registerSystem(new DebugDrawSystem());
    } else {
      import std.logger : tracef;

      tracef("DebugDrawSystem not registered (release build without "
        ~ "-d-debug); DebugDrawComponent has no effect");
    }
    pipeline.registerSystem(new DataSystem());
    registerPressSystems();
    pipeline.registerSystem(new KeyEventsSystem());
    pipeline.registerSystem(new SwitcherSystem());
    pipeline.registerSystem(new DialogLayerSystem(
      fEvents,
      &getDialogLayer,
      () { popInputContext(dialogInputContext); }
    ));
    pipeline.registerSystem(new TooltipSystem());
    auto popupMenus = new PopupMenuSystem();
    pipeline.registerSystem(popupMenus);
    pipeline.registerSystem(new AccessKeySystem(
      popupMenus, pipeline.findSystem!KeyActivationSystem()
    ));
    pipeline.registerSystem(new TextEditSystem(fEvents));
    pipeline.registerSystem(new TextViewSystem());
    pipeline.registerSystem(new VideoSystem());
    fCommandKeySystem = new CommandKeySystem(fCommands, fInputContexts);
    pipeline.registerSystem(fCommandKeySystem);
    registerControlEvents(fEvents);
    registerControlModels(fModels);
    fWidgetViewControllers = new ObjectRegistry!WidgetViewController();
    fWidgetViews = new ObjectRegistry!WidgetView();
    applyClearColor();
  }

  invariant {
    assert(fSettings !is null);
    assert(fEvents !is null);
    assert(fModels !is null);
    assert(fCommands !is null);
    assert(fInputContexts !is null);
    assert(fCommandKeySystem !is null);
    assert(pipeline !is null);
    assert(focusSystem !is null);
    assert(inputSystem !is null);
    assert(fWidgetViewControllers !is null);
    assert(fWidgetViews !is null);
  }

  override ThemeModel getTheme() {
    return fThemeTracker.getSharedModel();
  }

  override EventRegistry getEvents() {
    return fEvents;
  }

  override ModelRegistry getModels() {
    return fModels;
  }

  override CommandRegistry getCommands() {
    return fCommands;
  }

  override UiSettingsModel getSettings() {
    return fSettings;
  }

  override void pushInputContext(string name, bool blocksLower) {
    fInputContexts.push(name, blocksLower);
    fCommandKeySystem.releaseInactiveHeld();
  }

  override bool popInputContext(string name) {
    const bool popped = fInputContexts.pop(name);
    if (popped) {
      fCommandKeySystem.releaseInactiveHeld();
    }
    return popped;
  }

  override bool hasInputContext(string name) const {
    return fInputContexts.has(name);
  }

  override bool hasBlockingInputContext() const {
    return fInputContexts.hasBlocking();
  }

  override const(InputContext)[] getInputContexts() const {
    return fInputContexts.getEntries();
  }

  override InputMode getInputMode() {
    if (hasInputContext(dialogInputContext)) {
      return InputMode.modalDialog;
    }
    if (fCapturedWidget !is null || hasInputContext(capturedInputContext)) {
      return InputMode.capturedViewport;
    }
    if (getFocusedWidget() !is null) {
      return InputMode.widgetFocus;
    }
    return InputMode.normal;
  }

  override void enterCapturedMode(Widget target) {
    assert(target !is null, "captured viewport target must not be null");
    assert(!target.getReleased(), "captured target must not be released");
    auto vp = target.components.viewportCapture;
    assert(vp !is null, "captured target must have ViewportCapture");

    if (!isEffectivelyEnabled(target) || !isEffectivelyVisible(target) ||
        hasInputContext(dialogInputContext)) {
      import std.logger : tracef;

      tracef("enterCapturedMode: skipped for '%s' (uId %d)",
        target.name, target.uId);
      return;
    }
    if (target is fCapturedWidget) {
      return;
    }
    if (fCapturedWidget !is null) {
      leaveCapturedMode();
    }

    fPreCaptureFocus = focusSystem.getFocusedWidget();
    focusSystem.clearFocus();
    fCapturedWidget = target;
    fCapturedContext = vp.contextName.length > 0
      ? vp.contextName
      : capturedInputContext;
    pushInputContext(fCapturedContext, true);
    inputSystem.setPersistentCapture(target);
    if (!vp.captureEntered.isNull) {
      passViewEvent(
        this,
        target,
        ViewAppEventBuilder(vp.captureEntered).widget(target).build()
      );
    }
  }

  override void leaveCapturedMode() {
    if (fCapturedWidget is null) {
      return;
    }
    Widget prev = fCapturedWidget;
    const string ctx = fCapturedContext;
    Widget prevFocus = fPreCaptureFocus;
    fCapturedWidget = null;
    fCapturedContext = null;
    fPreCaptureFocus = null;

    inputSystem.clearPersistentCapture();
    popInputContext(ctx);

    const bool prevAlive = !prev.getReleased() &&
      !releasingWidgets.contains(prev);
    if (prevAlive) {
      focusSystem.focusWidget(prev);
    }
    if (focusSystem.getFocusedWidget() is null && prevFocus !is null &&
        !prevFocus.getReleased() && !releasingWidgets.contains(prevFocus)) {
      focusSystem.focusWidget(prevFocus);
    }
    if (prevAlive && prev.components.viewportCapture !is null &&
        !prev.components.viewportCapture.captureLeft.isNull) {
      passViewEvent(
        this,
        prev,
        ViewAppEventBuilder(prev.components.viewportCapture.captureLeft)
          .widget(prev)
          .build()
      );
    }
  }

  override Widget getCapturedWidget() {
    return fCapturedWidget;
  }

  override uint nextWidgetId() {
    return fNextWidgetId++;
  }

  override Widget makeWidget() {
    return new Widget(nextWidgetId());
  }

  /// safe to call from a thread
  override void sendAppEvent(AppEvent ev) {
    messageBus.send(ev);
  }

  override void requestSystemUpdate() {
    fPendingSystemUpdate = true;
  }

  override TimerId startControllerTimer(
    Controller target,
    uint intervalMs,
    TimerMode mode
  ) {
    assert(target !is null);
    return timerService.startTimer(cast(Object) target, intervalMs, mode);
  }

  override TimerId startSystemTimer(
    WidgetSystem target,
    uint intervalMs,
    TimerMode mode
  ) {
    return timerService.startTimer(target, intervalMs, mode);
  }

  override void stopTimer(TimerId id) {
    timerService.stopTimer(id);
  }

  override bool isTimerActive(TimerId id) const {
    return timerService.isTimerActive(id);
  }

  override void requestControllerFrame(Controller target, uint maxFps) {
    assert(target !is null);
    frameClock.request(cast(Object) target, maxFps, timerService.getNowNs());
  }

  override void requestSystemFrame(WidgetSystem target, uint maxFps) {
    frameClock.request(target, maxFps, timerService.getNowNs());
  }

  override bool isFrameRequested(const Object owner) const {
    return frameClock.isRequested(owner);
  }

  override float getPixelScaling() const {
    return fMainWindow !is null ? fMainWindow.getPixelScaling() : 1.0f;
  }

  override bool isFullscreen() const {
    if (fMainWindow !is null) {
      return fMainWindow.isFullscreen();
    }
    return fHeadlessFullscreen;
  }

  override void setFullscreen(bool enabled) {
    if (fMainWindow !is null) {
      fMainWindow.setFullscreen(enabled);
    } else {
      fHeadlessFullscreen = enabled;
    }
  }

  override void setWindowTitle(string title) {
    if (fMainWindow !is null) {
      fMainWindow.setTitle(title);
    }
  }

  override void setSystemCursor(SystemCursor cursor) {
    fSystemCursor = cursor;
    if (fMainWindow !is null) {
      fMainWindow.setSystemCursor(cursor);
    }
  }

  override SystemCursor getSystemCursor() const {
    return fSystemCursor;
  }

  override Window getMainWindow() {
    return fMainWindow;
  }

  override void setClipboardText(string text) {
    if (fMainWindow is null) {
      fHeadlessClipboard = text.length > 0 ? text : null;
      return;
    }
    fMainWindow.setClipboardText(text);
  }

  override string getClipboardText() {
    if (fMainWindow is null) {
      return fHeadlessClipboard;
    }
    return fMainWindow.getClipboardText();
  }

  override void requestScreenshot(string path) {
    if (fMainWindow is null) {
      warningf("requestScreenshot(%s): no main window", path);
      return;
    }
    fMainWindow.requestScreenshot(path);
    if (fMainWindow.rootWidget !is null) {
      // A dirty tree makes Phase 3 render (and capture) this iteration.
      fMainWindow.rootWidget.update(WidgetUpdateScope.visuals);
    }
  }

  override void registerWidgetSystem(WidgetSystem system) {
    assert(system !is null);
    pipeline.registerSystem(system);
  }

  override void unregisterWidgetSystem(WidgetSystem system) {
    assert(system !is null);
    timerService.stopTimersForOwner(system);
    pipeline.unregisterSystem(system);
    frameClock.cancel(system);
  }

  override void pushController(Controller c) {
    controllers.push(c);
  }

  override void popController() {
    Controller active = controllers.activeOrNull();
    if (active !is null) {
      timerService.stopTimersForOwner(cast(Object) active);
    }
    controllers.pop();
    if (active !is null) {
      frameClock.cancel(cast(Object) active);
    }
  }

  override void focusWidget(Widget w) {
    focusSystem.focusWidget(w);
  }

  override bool focusGroupWithName(string name) {
    return focusSystem.focusGroupWithName(name);
  }

  /// Returns the focused widget, or null when none is focused.
  override Widget getFocusedWidget() {
    return focusSystem.getFocusedWidget();
  }

  override bool getFocusVisible() {
    return focusSystem.getFocusVisible();
  }

  override void clearFocus() {
    focusSystem.clearFocus();
  }

  override bool getTextInputActive() {
    return acceptsTextInput(focusSystem.getFocusedWidget());
  }

  override void releaseWidget(Widget w) {
    if (w is null || w.getReleased() || releasingWidgets.contains(w)) {
      return;
    }
    releasingWidgets.push(w);
    scope (exit) releasingWidgets.removeFirst(w);

    // 1. Snapshot children and recursively release them bottom-up
    SmallBuffer!(Widget, 16) childrenSnapshot;
    childrenSnapshot.assignSlice(w.getChildren());
    foreach (child; childrenSnapshot[]) {
      releaseWidget(child);
    }

    // 2. Clean up references to w in Window, registries, controllers,
    // and pipeline
    if (w is fPreCaptureFocus) {
      fPreCaptureFocus = null;
    }
    if (w is fCapturedWidget) {
      leaveCapturedMode();
    }
    if (fMainWindow !is null && fMainWindow.rootWidget is w) {
      fMainWindow.rootWidget = null;
    }
    notifyReleaseListeners(w);
    foreach (ref layer; layerWidgets) {
      if (layer is w) {
        layer = null;
      }
    }

    // 3. Clear w's own fields and mark released
    w.release();
  }

  override void mainEventLoop() {
    if (yguilib_sdl3_init() != 0) {
      throw new Exception("Failed to initialize SDL3");
    }
    scope (exit) yguilib_sdl3_quit();

    // A theme set before the loop must show from the first frame.
    syncTheme();
    if (fMainWindow !is null) {
      fMainWindow.create();
    }
    scope (exit) {
      if (fMainWindow !is null) {
        pipeline.notifyWindowClosed(fMainWindow);
        fMainWindow.destroy();
      }
    }

    scope (exit) {
      while (getActiveControllerOrNull() !is null) {
        popController();
      }
    }

    pipeline.updateAndRender(fMainWindow);

    messageBus.bindMainThread();
    scope (exit) messageBus.unbindMainThread();

    // Runs until quit (a controller's Effects.quit, or an unconsumed
    // windowClose/appQuit).
    while (runEventLoopStep()) {
    }
    messageBus.logStats();
    logMemStats();
  }

  override
  ObjectRegistry!WidgetViewController getWidgetViewControllers() {
    return fWidgetViewControllers;
  }

  override ObjectRegistry!WidgetView getWidgetViews() {
    return fWidgetViews;
  }

  override string dumpInfo() {
    import std.conv : to;
    import std.json : JSONValue;
    import yguilib.internal.serhelpers : serializeToJson, shortTypeName;

    JSONValue[string] root;
    root["type"] = JSONValue("UiSystem");

    JSONValue[string] fields;
    fields["inputMode"] = JSONValue(to!string(getInputMode()));
    JSONValue[] contextList;
    foreach (ctx; getInputContexts()) {
      JSONValue[string] ctxJson;
      ctxJson["name"] = JSONValue(ctx.name);
      ctxJson["blocksLower"] = JSONValue(ctx.blocksLower);
      contextList ~= JSONValue(ctxJson);
    }
    fields["inputContexts"] = JSONValue(contextList);

    JSONValue[] controllerList;
    foreach (ctrl; controllers) {
      JSONValue[string] ctrlJson;
      ctrlJson["type"] = JSONValue(shortTypeName(ctrl));
      controllerList ~= JSONValue(ctrlJson);
    }
    fields["controllers"] = JSONValue(controllerList);

    JSONValue[string] viewsJson;
    foreach (name, view; fWidgetViews) {
      viewsJson[name] = JSONValue(shortTypeName(view));
    }
    fields["widgetViews"] = JSONValue(viewsJson);

    JSONValue[string] viewControllersJson;
    foreach (name, ctrl; fWidgetViewControllers) {
      viewControllersJson[name] = JSONValue(shortTypeName(ctrl));
    }
    fields["widgetViewControllers"] = JSONValue(viewControllersJson);
    fields["window"] = dumpWindowInfoJson();

    root["fields"] = JSONValue(fields);
    return serializeToJson(JSONValue(root), true);
  }

protected:
  override WidgetSystem findWidgetSystemByType(TypeInfo_Class type) {
    return pipeline.findSystemByType(type);
  }

  override Widget layerWidgetFromType(TypeInfo_Class comp) {
    assert(comp !is null, "layer component type must not be null");
    Widget* p = comp in layerWidgets;
    if (p is null) {
      return null;
    }
    if (*p !is null && (*p).getReleased()) {
      layerWidgets.remove(comp);
      return null;
    }
    return *p;
  }

  override void registerLayerWidgetWithType(Widget w, TypeInfo_Class comp) {
    assert(w !is null, "layer widget must not be null");
    assert(comp !is null, "layer component type must not be null");
    assert(!w.getReleased(), "layer widget must not be released");
    const Widget existing = layerWidgetFromType(comp);
    assert(
      existing is null || existing is w,
      "another live widget already holds this layer"
    );
    layerWidgets[comp] = w;
  }

package(yguilib):
  InputContextStack getInputContextStack() {
    return fInputContexts;
  }

  WidgetSystemPipeline getSystemPipeline() {
    return pipeline;
  }

  void timerClock(long delegate() clock) {
    timerService.setClock(clock);
  }

  int getNextWaitTimeoutMs() const {
    import std.algorithm.comparison : min;

    if (fPendingSystemUpdate) {
      return 0;
    }
    const long nowNs = timerService.getNowNs();
    const int timerMs = timerService.nextWaitTimeoutMs(nowNs);
    const int frameMs = frameClock.nextWaitTimeoutMs(nowNs);
    if (timerMs < 0 || frameMs < 0) {
      return timerMs < 0 ? frameMs : timerMs;
    }
    return min(timerMs, frameMs);
  }

  /// Returns the top (newest) controller, or null when the stack is empty.
  Controller getActiveControllerOrNull() {
    return controllers.activeOrNull();
  }

  bool hasPendingQueuedWork() {
    return messageBus.hasPending() || fPendingSystemUpdate;
  }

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

  version (unittest) {
    /**
     * Test-only helper: handles queued events with up to two non-blocking
     * loop steps (without waiting for SDL events). Compiled only under
     * `version (unittest)`; used by `runQueuedEvents`.
     */
    void runQueuedSteps()() {
      // Step 0 always runs (handles queued events, syncTheme, dirty tree).
      // Step 1 drains follow-up events or updates queued during step 0.
      foreach (i; 0 .. 2) {
        if (i > 0 && !hasPendingQueuedWork()) {
          break;
        }
        if (!runStepBody()) {
          break;
        }
      }
    }

    /// Test helper: runs one non-blocking loop step without waiting for SDL.
    bool stepForTest() {
      return runStepBody();
    }

    /// Test helper: runs Phase 3 (updateView, syncTheme, renderIfNeeded).
    void presentForTest() {
      LoopStep step;
      presentPhase(step);
    }

    /// Test helper: dispatches `ev` through the capture, controller and
    /// bubble passes like the main loop does.
    void dispatchForTest(AppEvent ev) {
      LoopStep step;
      dispatchDiscreteEvent(ev, step);
    }

    /// Test helper: removes and returns the queued events.
    AppEvent[] takeQueuedForTest() {
      AppEvent[] result;
      for (auto next = nextAppEvent(); !next.isNull;
          next = nextAppEvent()) {
        result ~= next.get();
      }
      return result;
    }
  }

private:
  /// Registers the systems of presses and their look. `PressActionSystem`
  /// comes before `StateLookSystem`, which shows the command state it copies.
  void registerPressSystems() {
    auto pressActions = new PressActionSystem();
    inputSystem.setPressActions(pressActions);
    auto keyActivation = new KeyActivationSystem();
    keyActivation.setPressActions(pressActions);
    pipeline.registerSystem(pressActions);
    pipeline.registerSystem(keyActivation);
    pipeline.registerSystem(new StateLookSystem());
  }

  void notifyReleaseListeners(Widget w) {
    SmallBuffer!(WidgetView, 16) viewsSnapshot;
    foreach (view; fWidgetViews) {
      if (view !is null) {
        viewsSnapshot.push(view);
      }
    }
    foreach (view; viewsSnapshot[]) {
      view.unregisterViewWidget(w);
    }

    SmallBuffer!(WidgetViewController, 16) viewCtrlsSnapshot;
    foreach (ctrl; fWidgetViewControllers) {
      if (ctrl !is null) {
        viewCtrlsSnapshot.push(ctrl);
      }
    }
    foreach (ctrl; viewCtrlsSnapshot[]) {
      ctrl.unregisterViewWidget(w);
    }

    SmallBuffer!(Controller, 16) ctrlsSnapshot;
    snapshotControllers(ctrlsSnapshot);
    foreach (ctrl; ctrlsSnapshot[]) {
      if (ctrl !is null) {
        ctrl.onWidgetReleased(w);
      }
    }

    pipeline.notifyWidgetReleased(w);
  }

  auto dumpWindowInfoJson() {
    import std.json : JSONValue;
    if (fMainWindow is null) {
      return JSONValue(null);
    }
    JSONValue[string] winJson;
    winJson["title"] = JSONValue(fMainWindow.getTitle());
    winJson["width"] = JSONValue(fMainWindow.width);
    winJson["height"] = JSONValue(fMainWindow.height);

    if (fMainWindow.rootWidget !is null) {
      JSONValue[string] rootWidgetJson;
      rootWidgetJson["name"] = JSONValue(fMainWindow.rootWidget.name);
      rootWidgetJson["uId"] = JSONValue(fMainWindow.rootWidget.uId);
      winJson["rootWidget"] = JSONValue(rootWidgetJson);
    } else {
      winJson["rootWidget"] = JSONValue(null);
    }
    return JSONValue(winJson);
  }
  alias ControllerDirtyList = SmallBuffer!(Controller, 16);

  struct LoopStep {
    bool keepRunning = true;
    /// Phase 2: run Controller.update() on all active controllers and
    /// SystemPhase.update on widget systems.
    bool broadcastUpdate = false;
    /// Phase 2: run SystemPhase.update only (wired in Phase 02).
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

  void enqueueSdlEvent(in yguilib_sdl3_Event sdlEv) {
    const bool finger = sdlEv.type == yguilib_sdl3_EventType.fingerDown
      || sdlEv.type == yguilib_sdl3_EventType.fingerMotion
      || sdlEv.type == yguilib_sdl3_EventType.fingerUp;
    Nullable!AppEvent appEv = finger
      ? fTouchPinch.eventFromFinger(sdlEv.finger)
      : appEventFromSdlEvent(sdlEv);
    if (!appEv.isNull) {
      sendAppEvent(eventInLogicUnits(
        appEv.get(),
        fMainWindow !is null ? fMainWindow.getPointsPerUnit() : 1.0f
      ));
    }
  }

  void waitForEventsIfIdle() {
    if (fPendingSystemUpdate) {
      return;
    }
    if (!messageBus.prepareToWait()) {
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

  /**
   * Snapshots active controllers to a local stack buffer to avoid GC
   * allocations and protect against stack mutations during handleEvent.
   */
  void snapshotControllers(ref SmallBuffer!(Controller, 16) outBuf) {
    controllers.snapshot(outBuf);
  }

  bool isMainWindowEvent(uint windowId) const {
    return (windowId == 0 || fMainWindow.id == 0 ||
      windowId == fMainWindow.id);
  }

  bool handleMainWindowEvent(in AppEvent event) {
    if (fMainWindow is null || !event.isWindowEvent()) {
      return false;
    }
    if (isMainWindowEvent(event.getWindow().windowId)) {
      fMainWindow.handleWindowEvent(event);
      if (fMainWindow.rootWidget !is null && event.isWindowRedrawEvent()) {
        fMainWindow.rootWidget.update(WidgetUpdateScope.all);
        return true;
      }
    }
    return false;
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
        fCapturedWidget !is null) {
      leaveCapturedMode();
    }

    const SystemEventResult captured = pipeline.handleCaptureEvent(
      event,
      fMainWindow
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
      fMainWindow
    ).requestPipelinePass;
    if (event.getKind() == AppEvent.Kind.windowClose ||
        event.getKind() == AppEvent.Kind.appQuit) {
      step.keepRunning = false;
    }
  }

  /**
   * Runs `handleEvent` on controllers from newest to oldest, stopping on
   * `consume` or quit; records effects in `step`. Returns true if handled
   * (consumed or quit).
   */
  bool dispatchToControllers(AppEvent event, ref LoopStep step) {
    const bool inputBlocked = (event.isKeyboardEvent() ||
      event.isMouseEvent() || event.isGamepadEvent()) &&
      hasBlockingInputContext();
    if (inputBlocked) {
      return false;
    }

    SmallBuffer!(Controller, 16) activeBuf;
    snapshotControllers(activeBuf);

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
    while (processed < maxEventsPerStep) {
      if (processed > 0 && timerService.hasDueTimers(timerService.getNowNs())) {
        break;
      }
      Nullable!AppEvent nullableEvent = nextAppEvent();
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
          fMainWindow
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
      snapshotControllers(activeBuf);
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
    pipeline.runUpdatePhase(fMainWindow);
  }

  void runTimedPhase(ref LoopStep step) {
    const long nowNs = timerService.getNowNs();
    timerService.fireDueTimers(nowNs, (TimerEntry entry, float dt) {
      if (!step.keepRunning) {
        return;
      }
      if (auto ctrl = cast(Controller) entry.owner) {
        step.applyEffects(ctrl, ctrl.onTimer(entry.id, dt));
      } else if (auto sys = cast(WidgetSystem) entry.owner) {
        pipeline.runSystemTimer(sys, fMainWindow, entry.id, dt);
      }
    });
    if (!step.keepRunning) {
      return;
    }
    runRequestedFrames(step);
  }

  void runRequestedFrames(ref LoopStep step) {
    const long nowNs = timerService.getNowNs();
    if (frameClock.nextWaitTimeoutMs(nowNs) < 0) {
      return;
    }
    frameClock.setRefreshHz(getFrameRateHz());
    step.frameRan = frameClock.runDueFrames(
      nowNs,
      (Object owner, in FrameTime time) {
        if (!step.keepRunning) {
          return;
        }
        if (auto ctrl = cast(Controller) owner) {
          step.applyEffects(ctrl, ctrl.onFrame(time));
        } else if (auto sys = cast(WidgetSystem) owner) {
          pipeline.runSystemFrame(sys, fMainWindow, time);
        }
      }
    );
  }

  /// Display refresh rate, or a low rate while the window cannot be seen: just
  /// enough to let the animations end.
  float getFrameRateHz() const {
    enum float hiddenHz = 10.0f;
    if (fMainWindow is null) {
      return fallbackRefreshHz;
    }
    return fMainWindow.isShown() ? fMainWindow.getRefreshHz() : hiddenHz;
  }

  void presentPhase(ref LoopStep step) {
    const bool swapped = renderIfNeeded(step.dirtyViews, step.pipelinePass);
    if (step.frameRan) {
      frameClock.endFrame(
        swapped && fMainWindow !is null &&
        fMainWindow.isVsyncOn() && fMainWindow.isShown()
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
      snapshotControllers(activeBuf);
      foreach (c; activeBuf[]) {
        if (c !is null && dirtyViews.contains(c)) {
          c.updateView();
        }
      }
    }

    syncTheme();
    const bool treeNeedsRender = fMainWindow !is null &&
      fMainWindow.rootWidget !is null &&
      (fMainWindow.rootWidget.isTreeDirty() ||
        fMainWindow.rootWidget.isTreeLayoutDirty());
    if (needRender || treeNeedsRender) {
      return pipeline.updateAndRender(fMainWindow);
    }
    pipeline.checkMissedUpdates(fMainWindow);
    return false;
  }

  /// Prepares a repaint of the whole tree if the theme changed; no layout.
  void syncTheme() {
    if (!fThemeTracker.update()) {
      return;
    }
    applyClearColor();
    pipeline.notifyThemeChanged(fMainWindow);
    if (fMainWindow !is null && fMainWindow.rootWidget !is null) {
      fMainWindow.rootWidget.update(WidgetUpdateScope.visuals);
    }
  }

  void applyClearColor() {
    if (fMainWindow !is null) {
      fMainWindow.setClearColor(
        getTheme().getPalette().colorFromRole(ColorRole.windowBg)
      );
    }
  }

  bool runEventLoopStep() {
    waitForEventsIfIdle();
    drainSdlEvents();
    const bool keepRunning = runStepBody();
    if (keepRunning) {
      telemetrySampleHeap();
    }
    return keepRunning;
  }

  Nullable!AppEvent nextAppEvent() {
    return messageBus.get();
  }

  ModelTracker!ThemeModel fThemeTracker;
  UiSettingsModel fSettings;
  EventRegistry fEvents;
  ModelRegistry fModels;
  CommandRegistry fCommands;
  InputContextStack fInputContexts;
  CommandKeySystem fCommandKeySystem;
  ControllerStackStorage controllers;
  MessageBus messageBus;
  TouchPinch fTouchPinch;
  TimerService timerService;
  FrameClock frameClock;
  Window fMainWindow;
  WidgetSystemPipeline pipeline;
  FocusSystem focusSystem;
  InputSystem inputSystem;
  Widget fCapturedWidget;
  string fCapturedContext;
  Widget fPreCaptureFocus;
  ObjectRegistry!WidgetViewController fWidgetViewControllers;
  ObjectRegistry!WidgetView fWidgetViews;
  SmallBuffer!(Widget, 16) releasingWidgets;
  /// Shared layer widgets keyed by their layer component type; released
  /// entries are nulled on release and pruned on lookup.
  Widget[TypeInfo_Class] layerWidgets;
  uint fNextWidgetId = 1;
  bool fHeadlessFullscreen = false;
  bool fPendingSystemUpdate = false;
  string fHeadlessClipboard;
  SystemCursor fSystemCursor = SystemCursor.default_;
}

////// TESTS /////

// Verifies cross-thread event dispatch to the active controller.
unittest {
  import core.thread;
  import core.time;

  class ThreadTestController : DefaultController {
    this(UiSystem ui, EventId quitId) {
      assert(ui !is null);
      super(ui);
      this.quitId = quitId;
    }
    const EventId quitId;
    const(AppEvent)[] received;

    override HandleResult handleEvent(in AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.user) {
        received ~= ev;
      }
      if (ev.getKind() == AppEvent.Kind.user && ev.getUser().id == quitId) {
        return HandleResult.quit();
      }
      return HandleResult.nothing();
    }
  }

  auto window = new Window(100, 100, "aaa");
  auto ui = new UiSystemImpl(window);
  const ev101 = ui.getEvents().register("test.thread.101");
  const ev102 = ui.getEvents().register("test.thread.102");
  const evQuit = ui.getEvents().register("test.thread.quit");
  auto ctrl = new ThreadTestController(ui, evQuit);
  ui.pushController(ctrl);

  auto worker = new Thread({
    Thread.sleep(msecs(20));
    ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(ev101)));
    ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(ev102)));
    ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(evQuit)));
  });
  worker.start();

  ui.mainEventLoop();
  worker.join();

  assert(ctrl.received.length == 3);
  assert(ctrl.received[0].getKind() == AppEvent.Kind.user);
  assert(ctrl.received[0].getUser().id == ev101);
  assert(ctrl.received[1].getUser().id == ev102);
  assert(ctrl.received[2].getUser().id == evQuit);
}

// Verifies timer-driven periodic tick and view updates in the main event loop.
unittest {
  class TickController : DefaultController {
    UiSystemImpl ui;
    TimerId timerId = 0;
    int tickCalls = 0;
    int viewTicks = 0;

    this(UiSystemImpl ui) {
      assert(ui !is null);
      super(ui);
      this.ui = ui;
    }

    override void onPush() {
      timerId = startTimer(10, TimerMode.repeat);
    }

    override HandleResult handleEvent(in AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.appQuit) {
        return HandleResult.quit();
      }
      return HandleResult.nothing();
    }

    override Effects onTimer(TimerId id, float dt) {
      if (id == timerId) {
        tickCalls++;
        return Effects.withView();
      }
      return Effects();
    }

    override void updateView() {
      viewTicks++;
      if (viewTicks >= 2) {
        stopTimer(timerId);
        ui.sendAppEvent(AppEvent(AppEvent.Kind.appQuit));
      }
    }
  }

  auto window = new Window(100, 100, "aaa");
  auto uiTick = new UiSystemImpl(window);
  auto tickCtrl = new TickController(uiTick);
  uiTick.pushController(tickCtrl);

  uiTick.mainEventLoop();
  assert(tickCtrl.tickCalls >= 2);
  assert(tickCtrl.viewTicks >= 2);
}

// Verifies window resize event handling and renderer viewport updates.
unittest {
  class ResizeTestController : DefaultController {
    this(UiSystemImpl ui, Window window) {
      assert(ui !is null);
      assert(window !is null);
      super(ui);
      this.window = window;
      this.startId = ui.getEvents().register("test.resize.start");
      this.quitId = ui.getEvents().register("test.resize.quit");
    }
    Window window;
    const EventId startId;
    const EventId quitId;
    const(AppEvent)[] received;
    int updateCount = 0;
    bool sentResize = false;
    bool sawResized = false;
    bool sentQuit = false;

    int viewportWidth = 0;
    int viewportHeight = 0;

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.user && ev.getUser().id == startId) {
        return HandleResult.view();
      }
      if (sentResize && !sawResized &&
          ev.getKind() == AppEvent.Kind.windowResized &&
          ev.getWindow().width == 640 && ev.getWindow().height == 480) {
        sawResized = true;
        received ~= ev;
        if (window.renderer !is null) {
          viewportWidth = window.renderer.getViewportWidth();
          viewportHeight = window.renderer.getViewportHeight();
        }
        return HandleResult.view();
      }
      if (ev.getKind() == AppEvent.Kind.user && ev.getUser().id == quitId) {
        received ~= ev;
        return HandleResult.quit();
      }
      return super.handleEvent(ev);
    }

    override void updateView() {
      updateCount++;
      if (!sentResize) {
        sentResize = true;
        sendAppEvent(
          AppEvent.windowEvent(
            AppEvent.Kind.windowResized,
            AppEvent.WindowData(0, 640, 480)
          )
        );
      } else if (sawResized && !sentQuit) {
        sentQuit = true;
        sendAppEvent(AppEvent.userEvent(AppEvent.UserData(quitId)));
      }
    }
  }

  auto window = new Window(320, 240, "test_resize_window");
  auto ui = new UiSystemImpl(window);
  auto ctrl = new ResizeTestController(ui, window);
  ui.pushController(ctrl);

  ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(ctrl.startId)));

  ui.mainEventLoop();

  assert(ctrl.received.length == 2);
  assert(ctrl.received[0].getKind() == AppEvent.Kind.windowResized);
  assert(ctrl.received[0].getWindow().width == 640);
  assert(ctrl.received[0].getWindow().height == 480);
  assert(ctrl.received[1].getKind() == AppEvent.Kind.user);
  assert(window.width == 640);
  assert(window.height == 480);
  assert(ctrl.viewportWidth == 640);
  assert(ctrl.viewportHeight == 480);
  assert(ctrl.updateCount >= 1);
}

// Verifies window expose event handling and controller notification.
unittest {
  class ExposeTestController : DefaultController {
    this(UiSystemImpl ui) {
      assert(ui !is null);
      super(ui);
      quitId = ui.getEvents().register("test.expose.quit");
    }
    const EventId quitId;
    const(AppEvent)[] received;
    int updateCount = 0;

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.windowExposed) {
        if (!sawExposed) {
          received ~= ev;
          sawExposed = true;
        }
      }
      if (ev.getKind() == AppEvent.Kind.user && ev.getUser().id == quitId) {
        received ~= ev;
        return HandleResult.quit();
      }
      return super.handleEvent(ev);
    }

    bool sawExposed = false;

    override void updateView() {
      updateCount++;
      if (updateCount == 1) {
        sendAppEvent(AppEvent.userEvent(AppEvent.UserData(quitId)));
      }
    }
  }

  auto window = new Window(320, 240, "test_expose_window");
  auto ui = new UiSystemImpl(window);
  auto ctrl = new ExposeTestController(ui);
  ui.pushController(ctrl);

  ui.sendAppEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowExposed,
    AppEvent.WindowData(0, 320, 240)
  ));

  ui.mainEventLoop();

  assert(ctrl.received.length == 2);
  assert(ctrl.received[0].getKind() == AppEvent.Kind.windowExposed);
  assert(ctrl.received[1].getKind() == AppEvent.Kind.user);
  assert(ctrl.updateCount >= 1);
}

// Verifies unconsumed event propagation and consumption across controllers.
unittest {
  class EventPropTestController : DefaultController {
    string name;
    string[]* log;
    EventId pingId;
    EventId quitId;
    bool shouldConsume = false;
    this(UiSystem ui, string name, string[]* log, EventId ping, EventId quit) {
      assert(ui !is null);
      assert(log !is null);
      super(ui);
      this.name = name;
      this.log = log;
      this.pingId = ping;
      this.quitId = quit;
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.user && ev.getUser().id == pingId) {
        *log ~= name ~ ":handleEvent";
        return HandleResult(Effects(), shouldConsume);
      }
      if (ev.getKind() == AppEvent.Kind.user && ev.getUser().id == quitId) {
        return HandleResult.quit();
      }
      return super.handleEvent(ev);
    }
  }

  {
    string[] log;
    auto window = new Window(100, 100, "test_prop");
    auto ui = new UiSystemImpl(window);
    const pingEv = ui.getEvents().register("test.prop.ping");
    const quitEv = ui.getEvents().register("test.prop.quit");

    auto cOldest = new EventPropTestController(
      ui, "oldest", &log, pingEv, quitEv
    );
    auto cNewest = new EventPropTestController(
      ui, "newest", &log, pingEv, quitEv
    );

    ui.pushController(cOldest);
    ui.pushController(cNewest);

    ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(pingEv)));
    ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(quitEv)));

    ui.mainEventLoop();

    assert(log == ["newest:handleEvent", "oldest:handleEvent"]);
  }

  {
    string[] log;
    auto window = new Window(100, 100, "test_consume");
    auto ui = new UiSystemImpl(window);
    const pingEv = ui.getEvents().register("test.consume.ping");
    const quitEv = ui.getEvents().register("test.consume.quit");

    auto cOldest = new EventPropTestController(
      ui, "oldest", &log, pingEv, quitEv
    );
    auto cNewest = new EventPropTestController(
      ui, "newest", &log, pingEv, quitEv
    );
    cNewest.shouldConsume = true;

    ui.pushController(cOldest);
    ui.pushController(cNewest);

    ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(pingEv)));
    ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(quitEv)));

    ui.mainEventLoop();

    assert(log == ["newest:handleEvent"]);
  }
}

// Verifies updateView ordering and batched view updates across stack.
unittest {
  class ViewOrderTestController : DefaultController {
    string name;
    string[]* log;
    EventId pingId;
    EventId quitId;
    bool quitAfterUpdate;
    this(UiSystem ui, string name, string[]* log, EventId ping, EventId quit) {
      assert(ui !is null);
      assert(log !is null);
      super(ui);
      this.name = name;
      this.log = log;
      this.pingId = ping;
      this.quitId = quit;
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.user && ev.getUser().id == pingId) {
        return HandleResult.view();
      }
      if (ev.getKind() == AppEvent.Kind.user && ev.getUser().id == quitId) {
        return HandleResult.quit();
      }
      return super.handleEvent(ev);
    }

    override void updateView() {
      *log ~= name ~ ":updateView";
      if (quitAfterUpdate) {
        sendAppEvent(AppEvent.userEvent(AppEvent.UserData(quitId)));
      }
    }
  }

  string[] log;
  auto window = new Window(100, 100, "test_view_order");
  auto ui = new UiSystemImpl(window);
  const pingEv = ui.getEvents().register("test.viewOrder.ping");
  const quitEv = ui.getEvents().register("test.viewOrder.quit");

  auto cOldest = new ViewOrderTestController(
    ui, "oldest", &log, pingEv, quitEv
  );
  auto cNewest = new ViewOrderTestController(
    ui, "newest", &log, pingEv, quitEv
  );
  cNewest.quitAfterUpdate = true;

  ui.pushController(cOldest);
  ui.pushController(cNewest);

  ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(pingEv)));

  ui.mainEventLoop();

  // "oldest:updateView" followed by "newest:updateView" for pingEv.
  assert(log == [
    "oldest:updateView",
    "newest:updateView"
  ]);
}

// `runQueuedEvents` does not call `updateView()` again in its second step, so
// a view left stale by the order of the controllers stays stale, as in the
// event loop.
unittest {
  import yguilib.controller : DefaultController;
  import yguilib.uisystem : runQueuedEvents;

  static struct Shared {
    int written;
    int shown;
  }

  static final class Reader : DefaultController {
    Shared* data;

    this(UiSystem ui, Shared* data) {
      super(ui);
      this.data = data;
    }

    override Effects update() {
      return Effects.withView();
    }

    override void updateView() {
      data.shown = data.written;
    }
  }

  static final class Writer : DefaultController {
    Shared* data;

    this(UiSystem ui, Shared* data) {
      super(ui);
      this.data = data;
    }

    override Effects update() {
      return Effects.withView();
    }

    override void updateView() {
      data.written = 1;
    }
  }

  auto ui = new UiSystemImpl(null);
  Shared data;
  // The reader is older, so its `updateView()` runs first.
  ui.pushController(new Reader(ui, &data));
  ui.pushController(new Writer(ui, &data));
  ui.sendAppEvent(AppEvent.makeNoRepeat(AppEvent.Kind.update));
  runQueuedEvents(ui);
  assert(data.written == 1);
  assert(data.shown == 0);
}

// Verifies multiple Effects.update returns trigger Phase 2 update() on each.
unittest {
  class MultiUpdateTestController : DefaultController {
    UiSystemImpl ui;
    int* updateCount;
    EventId pingId;
    this(UiSystemImpl ui, int* count, EventId ping) {
      assert(ui !is null);
      assert(count !is null);
      super(ui);
      this.ui = ui;
      this.updateCount = count;
      this.pingId = ping;
    }

    override Effects update() {
      (*updateCount)++;
      if (*updateCount >= 2) {
        ui.sendAppEvent(AppEvent(AppEvent.Kind.appQuit));
      }
      return Effects();
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.user && ev.getUser().id == pingId) {
        return HandleResult.update();
      }
      if (ev.getKind() == AppEvent.Kind.appQuit) {
        return HandleResult.quit();
      }
      return super.handleEvent(ev);
    }
  }

  int updateCount = 0;
  auto window = new Window(100, 100, "test_multi_update");
  auto ui = new UiSystemImpl(window);
  const pingEv = ui.getEvents().register("test.multiUpdate.ping");

  auto cOldest = new MultiUpdateTestController(ui, &updateCount, pingEv);
  auto cNewest = new MultiUpdateTestController(ui, &updateCount, pingEv);

  ui.pushController(cOldest);
  ui.pushController(cNewest);

  ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(pingEv)));

  ui.mainEventLoop();

  // Both controllers handled event 42 and returned Result.update.
  // Phase 2 invoked update() once on each controller (1 increment each).
  assert(updateCount == 2);
}

// Verifies Effects.quit immediately terminates event loop without propagation.
unittest {
  class QuitTestController : DefaultController {
    string name;
    string[]* log;
    bool shouldQuit;
    this(UiSystem ui, string name, string[]* log) {
      assert(ui !is null);
      assert(log !is null);
      super(ui);
      this.name = name;
      this.log = log;
    }

    override HandleResult handleEvent(AppEvent ev) {
      *log ~= name ~ ":handleEvent";
      if (shouldQuit) {
        return HandleResult.quit();
      }
      return HandleResult.nothing();
    }
  }

  string[] log;
  auto window = new Window(100, 100, "test_quit");
  auto ui = new UiSystemImpl(window);

  auto cOldest = new QuitTestController(ui, "oldest", &log);
  auto cNewest = new QuitTestController(ui, "newest", &log);
  cNewest.shouldQuit = true;

  ui.pushController(cOldest);
  ui.pushController(cNewest);

  const ev1 = ui.getEvents().register("test.quit.one");
  ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(ev1)));
  ui.mainEventLoop();

  assert(log == ["newest:handleEvent"]);
}

// Verifies timer auto-cleanup, idle sleep (-1), and non-merged curved
// mouseMotion flood without timer starvation or multi-render stalls.
unittest {
  import yguilib.render.render_types : PointF, RectF;
  import yguilib.timers : TimerId;
  import yguilib.timers : TimerMode;
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;

  final class FloodController : DefaultController {
    PointF[] motionPoints;
    int timerCount = 0;
    int viewCount = 0;

    this(UiSystem ui) {
      assert(ui !is null);
      super(ui);
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.mouseMotion) {
        motionPoints ~= PointF(ev.getMouse().x, ev.getMouse().y);
        return HandleResult.consumed();
      }
      return super.handleEvent(ev);
    }

    override Effects onTimer(TimerId id, float dt) {
      timerCount++;
      return Effects.withView();
    }

    override void updateView() {
      viewCount++;
    }
  }

  final class RenderCountSystem : WidgetSystem {
    int phaseUpdateCount = 0;
    int timerCount = 0;
    int renderCount = 0;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.update | SystemPhase.render;
    }

    override void update(ref WidgetSystemContext ctx) {
      phaseUpdateCount++;
    }

    override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
      timerCount++;
      if (ctx.root !is null) {
        ctx.root.update(WidgetUpdateScope.visuals);
      }
    }

    override void render(ref WidgetSystemContext ctx) {
      renderCount++;
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(200, 200, "test_flood_timers");
  win.create();
  scope (exit) win.destroy();

  auto ui = new UiSystemImpl(win);
  long fakeNowNs = 1_000_000_000L;
  ui.timerClock(() => fakeNowNs);

  auto root = new Widget(ui.nextWidgetId());
  root.rect = RectF(0, 0, 200, 200);
  win.rootWidget = root;
  ui.getSystemPipeline().updateAndRender(win);

  // Flush any OS window-creation events (e.g. initial Expose) before testing.
  yguilib_sdl3_Event discardEv;
  while (yguilib_sdl3_poll_event(&discardEv) > 0) {}

  auto sys = new RenderCountSystem();
  ui.registerWidgetSystem(sys);

  auto ctrl = new FloodController(ui);
  ui.pushController(ctrl);

  // Idle when no timers active
  assert(ui.getNextWaitTimeoutMs() == -1);

  const TimerId cTimer = ui.startControllerTimer(
    ctrl,
    TimerIntervalMs.fps60,
    TimerMode.repeat
  );
  const TimerId sTimer = ui.startSystemTimer(
    sys,
    TimerIntervalMs.fps60,
    TimerMode.repeat
  );
  assert(ui.isTimerActive(cTimer));
  assert(ui.isTimerActive(sTimer));
  assert(ui.getNextWaitTimeoutMs() == 16);

  // Queue 200 curved mouseMotion waypoints across a 16 ms window
  foreach (i; 0 .. 200) {
    const float fx = cast(float) i;
    const float fy = cast(float) ((i * 7) % 100);
    ui.sendAppEvent(AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, fx, fy)
    ));
  }

  // Advance clock by 16 ms so timer is already due at start of flood:
  // Step 1 processes 1 event, yields Phase 1 to fire due timers without
  // starvation, and renders once.
  fakeNowNs += 16_000_000L;
  assert(ui.runEventLoopStep());
  assert(ctrl.motionPoints.length == 1);
  assert(ctrl.timerCount == 1);
  assert(ctrl.viewCount == 1);
  assert(sys.phaseUpdateCount == 0);
  assert(sys.timerCount == 1);
  assert(sys.renderCount == 1);

  // Step 2 drains all remaining 199 queued mouseMotion events immediately
  // without waiting for next deadline (16 ms still remaining).
  assert(ui.runEventLoopStep());
  assert(ctrl.motionPoints.length == 200);
  foreach (i; 0 .. 200) {
    assert(ctrl.motionPoints[i].x == cast(float) i);
    assert(ctrl.motionPoints[i].y == cast(float) ((i * 7) % 100));
  }
  assert(ctrl.timerCount == 1);
  assert(sys.renderCount == 1);

  // Phase 2a runs SystemPhase.update on update events without firing timers.
  ui.sendAppEvent(AppEvent.makeNoRepeat(AppEvent.Kind.update));
  assert(ui.runEventLoopStep());
  assert(sys.phaseUpdateCount == 1);
  assert(sys.timerCount == 1);

  // Queue another 200 curved waypoints before deadline -> all 200 drain in one
  // step, and advancing clock fires timers once with a single render pass.
  ctrl.motionPoints = null;
  foreach (i; 0 .. 200) {
    const float fx = cast(float) (200 - i);
    const float fy = cast(float) ((i * 5) % 80);
    ui.sendAppEvent(AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, fx, fy)
    ));
  }
  fakeNowNs += 8_000_000L;
  assert(ui.runEventLoopStep());
  assert(ctrl.motionPoints.length == 200);
  assert(ctrl.timerCount == 1);
  assert(sys.renderCount == 1);

  fakeNowNs += 8_000_000L;
  assert(ui.runEventLoopStep());
  assert(ctrl.timerCount == 2);
  assert(ctrl.viewCount == 2);
  assert(sys.timerCount == 2);
  assert(sys.renderCount == 2);

  // Pop controller & unregister system -> timers auto-cancelled, idle = -1
  ui.popController();
  assert(!ui.isTimerActive(cTimer));
  ui.unregisterWidgetSystem(sys);
  assert(!ui.isTimerActive(sTimer));
  assert(ui.getNextWaitTimeoutMs() == -1);
}

// A controller and a system animate in the same frames, with one render each;
// frames end with the requests, a pop or an unregister.
unittest {
  import yguilib.render.render_types : RectF;
  import yguilib.timers : displayFps;
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;

  final class FrameController : DefaultController {
    long[] times;
    size_t framesLeft = 3;

    this(UiSystem ui) {
      assert(ui !is null);
      super(ui);
    }

    override Effects onFrame(in FrameTime time) {
      times ~= time.nowNs;
      framesLeft--;
      if (framesLeft > 0) {
        requestFrame(displayFps);
      }
      return Effects.withView();
    }
  }

  final class FrameSystem : WidgetSystem {
    long[] times;
    int renderCount = 0;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.render;
    }

    override void onFrame(ref WidgetSystemContext ctx, in FrameTime time) {
      times ~= time.nowNs;
      ctx.root.update(WidgetUpdateScope.visuals);
      requestFrame(displayFps);
    }

    override void render(ref WidgetSystemContext ctx) {
      renderCount++;
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();
  auto win = new Window(200, 200, "test_frame_clock");
  win.create();
  scope (exit) win.destroy();
  auto ui = new UiSystemImpl(win);
  long fakeNowNs = 1_000_000_000L;
  ui.timerClock(() => fakeNowNs);
  auto root = new Widget(ui.nextWidgetId());
  root.rect = RectF(0, 0, 200, 200);
  win.rootWidget = root;
  auto sys = new FrameSystem();
  ui.registerWidgetSystem(sys);
  auto ctrl = new FrameController(ui);
  ui.pushController(ctrl);
  ui.getSystemPipeline().updateAndRender(win);
  sys.renderCount = 0;
  yguilib_sdl3_Event discardEv;
  while (yguilib_sdl3_poll_event(&discardEv) > 0) {}

  assert(ui.getNextWaitTimeoutMs() == -1);
  ui.requestControllerFrame(ctrl, displayFps);
  ui.requestSystemFrame(sys, displayFps);
  assert(ui.isFrameRequested(ctrl) && ui.isFrameRequested(sys));
  assert(ui.getNextWaitTimeoutMs() == 0);
  foreach (_; 0 .. 3) {
    assert(ui.runEventLoopStep());
    fakeNowNs += 20_000_000L;
  }
  assert(ctrl.times.length == 3 && ctrl.times == sys.times);
  assert(sys.renderCount == 3);
  assert(!ui.isFrameRequested(ctrl) && ui.isFrameRequested(sys));

  ui.requestControllerFrame(ctrl, displayFps);
  ui.popController();
  assert(!ui.isFrameRequested(ctrl));
  ui.unregisterWidgetSystem(sys);
  assert(!ui.isFrameRequested(sys));
  assert(ui.getNextWaitTimeoutMs() == -1);
}

// Verifies dirty flag optimization gating in updateAndRender.
unittest {
  import yguilib.render.render_types : ColorF, RectF;
  import yguilib.widgets.drawing_comp : Background;

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_dirty_gating");
  win.create();
  scope (exit) win.destroy();

  auto ui = new UiSystemImpl(win);
  auto root = new Widget(ui.nextWidgetId());
  root.rect = RectF(0, 0, 320, 240);
  root.components.background = Background.rect(ColorF(0.1f, 0.1f, 0.1f, 1.0f));
  win.rootWidget = root;

  assert(root.isTreeLayoutDirty());
  assert(root.isTreeDirty());

  // First layout and render pass: performs layout and rendering
  ui.getSystemPipeline().updateAndRender(win);
  assert(!root.isTreeLayoutDirty());
  assert(!root.isTreeDirty());

  // With flags clean, layout and rendering must be skipped
  ui.getSystemPipeline().updateAndRender(win);
  assert(!root.isTreeLayoutDirty());
  assert(!root.isTreeDirty());

  // Mark paint-only dirty
  root.update(WidgetUpdateScope.visuals);
  assert(!root.isTreeLayoutDirty());
  assert(root.isTreeDirty());

  // updateAndRender must execute render and clear dirty without layoutDirty
  ui.getSystemPipeline().updateAndRender(win);
  assert(!root.isTreeLayoutDirty());
  assert(!root.isTreeDirty());
}

// Verifies end-to-end custom WidgetSystem registration, lookup, and execution.
unittest {
  import yguilib.render.render_types : ColorF, RectF;
  import yguilib.widgets.widget : WidgetComponent;
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;

  final class CounterComponent : WidgetComponent {
    int count;
    this(int count) {
      this.count = count;
    }
  }

  final class CounterSystem : WidgetSystem {
    this() nothrow @safe {
    }

    override int getPriority() const nothrow @safe {
      return 10;
    }

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.preLayout;
    }

    override void preLayout(ref WidgetSystemContext ctx) {
      if (ctx.root is null) {
        return;
      }
      traverse(ctx.root);
    }

    int totalCount = 0;

  private:
    void traverse(Widget w) {
      if (auto c = w.components.get!CounterComponent()) {
        totalCount += c.count;
      }
      foreach (child; w.getChildren()) {
        traverse(child);
      }
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_custom_system");
  win.create();
  scope (exit) win.destroy();

  auto ui = new UiSystemImpl(win);
  auto customSys = new CounterSystem();
  ui.registerWidgetSystem(customSys);

  // Verify typed lookup via UiSystem interface
  UiSystem uiSys = ui;
  auto found = uiSys.findWidgetSystem!CounterSystem();
  assert(found is customSys);

  auto root = new Widget(ui.nextWidgetId());
  root.rect = RectF(0, 0, 320, 240);
  root.components.set(new CounterComponent(5));
  auto child = new Widget(ui.nextWidgetId());
  child.rect = RectF(10, 10, 100, 50);
  child.components.set(new CounterComponent(10));
  root.addChild(child);
  win.rootWidget = root;

  assert(customSys.totalCount == 0);
  ui.getSystemPipeline().updateAndRender(win);
  assert(customSys.totalCount == 15);

  // Unregister system
  ui.unregisterWidgetSystem(customSys);
  assert(uiSys.findWidgetSystem!CounterSystem() is null);

  ui.getSystemPipeline().updateAndRender(win);
  assert(customSys.totalCount == 15); // not incremented further
}

// Verifies widgetViewControllers and widgetViews registries on UiSystem.
unittest {
  import yguilib.widgets.widget_view : WidgetViewBase;

  class DummyController : WidgetViewController {
    string name;
    this(string name) {
      this.name = name;
    }
    string getControllerName() {
      return name;
    }
    void registerWidgetView(WidgetView v) {}
    void unregisterWidgetView(WidgetView v) {}
    void unregisterViewWidget(Widget viewWidget) {}
  }

  class DummyView : WidgetViewBase {
    override void translateEventForViewWidget(
      ref AppEvent sourceEvent,
      Widget viewWidget
    ) scope return {
    }
  }

  UiSystem ui = new UiSystemImpl(null);
  assert(ui.getWidgetViewControllers() !is null);
  assert(ui.getWidgetViews() !is null);

  auto ctrl = new DummyController("mainCtrl");
  assert(ui.getWidgetViewControllers().register(ctrl.getControllerName(),
    ctrl));
  assert(ui.getWidgetViewControllers().findByName("mainCtrl") is ctrl);
  assert(ui.getWidgetViewControllers().unregister("mainCtrl", ctrl));
  assert(ui.getWidgetViewControllers().findByName("mainCtrl") is null);

  auto view = new DummyView();
  assert(ui.getWidgetViews().register(view.getWidgetViewName(), view));
  assert(ui.getWidgetViews().findByName("DummyView") is view);
  assert(ui.getWidgetViews().unregister("DummyView", view));
  assert(ui.getWidgetViews().findByName("DummyView") is null);
}

// Verifies sequential nextWidgetId generation and independent counters.
unittest {
  auto ui1 = new UiSystemImpl(null);
  assert(ui1.nextWidgetId() == 1);
  assert(ui1.nextWidgetId() == 2);
  assert(ui1.nextWidgetId() == 3);

  auto ui2 = new UiSystemImpl(null);
  assert(ui2.nextWidgetId() == 1);
  assert(ui2.nextWidgetId() == 2);
  assert(ui1.nextWidgetId() == 4);
}

// Verifies releaseWidget unregistering from views, controllers, window, and
// pipeline.
unittest {
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.widget_view : WidgetViewBase;

  class TestView : WidgetViewBase {
    override void translateEventForViewWidget(
      ref AppEvent sourceEvent,
      Widget viewWidget
    ) scope return {
    }
  }

  auto win = new Window(100, 100, "test_release_widget");
  auto ui = new UiSystemImpl(win);

  auto view = new TestView();
  ui.getWidgetViews().register("TestView", view);

  auto root = new Widget(ui.nextWidgetId());
  auto child = new Widget(ui.nextWidgetId());
  root.addChild(child);
  win.rootWidget = root;

  view.registerViewWidget(root);
  view.registerViewWidget(child);
  assert(view.isWidgetRegistered(root));
  assert(view.isWidgetRegistered(child));
  assert(win.rootWidget is root);

  // Releasing root should release child first, then root, and clear
  // window.rootWidget
  ui.releaseWidget(root);

  assert(root.getReleased());
  assert(child.getReleased());
  assert(win.rootWidget is null);
  assert(!view.isWidgetRegistered(root));
  assert(!view.isWidgetRegistered(child));
}

// Verifies dumpInfo returns expected structure with controllers, views,
// view controllers, and window with root widget info.
unittest {
  import std.json : parseJSON;
  import yguilib.controller : DefaultController;
  import yguilib.widgets.widget_view : WidgetViewBase, WidgetViewControllerBase;

  class DumpTestView : WidgetViewBase {
    override void translateEventForViewWidget(
      ref AppEvent sourceEvent,
      Widget viewWidget
    ) scope return {
    }
  }

  class DumpTestViewController : WidgetViewControllerBase {
    this(UiSystem ui) {
      assert(ui !is null);
      super(ui);
    }
    override string getControllerName() {
      return "DumpTestViewController";
    }
  }

  auto win = new Window(800, 600, "dump_test_window");
  auto ui = new UiSystemImpl(win);

  auto root = new Widget(ui.nextWidgetId());
  root.name = "testRoot";
  win.rootWidget = root;

  auto ctrl = new DefaultController(ui);
  ui.pushController(ctrl);

  auto view = new DumpTestView();
  ui.getWidgetViews().register("testView", view);

  auto viewCtrl = new DumpTestViewController(ui);
  ui.getWidgetViewControllers().register("testViewCtrl", viewCtrl);

  string jsonStr = ui.dumpInfo();
  auto doc = parseJSON(jsonStr);

  assert(doc["type"].str == "UiSystem");
  auto fields = doc["fields"];

  assert(fields["inputMode"].str == "normal");
  assert(fields["inputContexts"].array.length == 1);
  assert(fields["inputContexts"].array[0]["name"].str == "main");
  assert(fields["inputContexts"].array[0]["blocksLower"].boolean == false);

  // Controllers: check DefaultController is in the stack
  assert(fields["controllers"].array.length >= 1);
  bool foundCtrl = false;
  foreach (c; fields["controllers"].array) {
    if (c["type"].str == "DefaultController") {
      foundCtrl = true;
      assert("inputUnderModal" !in c.object);
    }
  }
  assert(foundCtrl);

  // Widget views
  assert("testView" in fields["widgetViews"].object);
  assert(fields["widgetViews"]["testView"].str == "DumpTestView");

  // Widget view controllers
  assert("testViewCtrl" in fields["widgetViewControllers"].object);
  assert(fields["widgetViewControllers"]["testViewCtrl"].str
    == "DumpTestViewController");

  // Window & rootWidget
  auto winJson = fields["window"];
  assert(winJson["title"].str == "dump_test_window");
  assert(winJson["width"].integer == 800);
  assert(winJson["height"].integer == 600);
  assert(winJson["rootWidget"]["name"].str == "testRoot");
  assert(winJson["rootWidget"]["uId"].integer == root.uId);
  // Ensure full widget tree fields are not included
  assert("children" !in winJson["rootWidget"].object);
  assert("components" !in winJson["rootWidget"].object);
}

// Verifies a Controller with two independent timers (10 ms and 25 ms)
// receives distinct TimerIds, runs updateView() at most once per step, and
// stops all timers on popController().
unittest {
  import yguilib.timers : invalidTimerId;

  final class MultiTimerController : DefaultController {
    TimerId fastId = invalidTimerId;
    TimerId slowId = invalidTimerId;
    TimerId[] firedIds;
    int viewCount = 0;

    this(UiSystem ui) {
      assert(ui !is null);
      super(ui);
    }

    override void onPush() {
      fastId = startTimer(10, TimerMode.repeat);
      slowId = startTimer(25, TimerMode.repeat);
    }

    override Effects onTimer(TimerId id, float dt) {
      firedIds ~= id;
      return Effects.withView();
    }

    override void updateView() {
      viewCount++;
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto ui = new UiSystemImpl(null);
  long fakeNowNs = 1_000_000_000L;
  ui.timerClock(() => fakeNowNs);

  auto ctrl = new MultiTimerController(ui);
  ui.pushController(ctrl);

  assert(ctrl.fastId != invalidTimerId);
  assert(ctrl.slowId != invalidTimerId);
  assert(ctrl.fastId != ctrl.slowId);
  assert(ui.isTimerActive(ctrl.fastId));
  assert(ui.isTimerActive(ctrl.slowId));

  // t = 10 ms: only fastId fires
  fakeNowNs += 10_000_000L;
  assert(ui.runEventLoopStep());
  assert(ctrl.firedIds == [ctrl.fastId]);
  assert(ctrl.viewCount == 1);

  // t = 20 ms: only fastId fires
  fakeNowNs += 10_000_000L;
  assert(ui.runEventLoopStep());
  assert(ctrl.firedIds == [ctrl.fastId, ctrl.fastId]);
  assert(ctrl.viewCount == 2);

  // t = 25 ms: only slowId fires (fastId next due at 30 ms)
  fakeNowNs += 5_000_000L;
  assert(ui.runEventLoopStep());
  assert(ctrl.firedIds == [ctrl.fastId, ctrl.fastId, ctrl.slowId]);
  assert(ctrl.viewCount == 3);

  // t = 30 ms: fastId fires (next due at 40 ms)
  fakeNowNs += 5_000_000L;
  assert(ui.runEventLoopStep());
  assert(ctrl.firedIds.length == 4);
  assert(ctrl.firedIds[3] == ctrl.fastId);
  assert(ctrl.viewCount == 4);

  // t = 50 ms: both fastId (40 ms) and slowId (50 ms) due in same step;
  // updateView() must run at most once for this step.
  fakeNowNs += 20_000_000L;
  assert(ui.runEventLoopStep());
  assert(ctrl.firedIds.length == 6);
  assert(ctrl.firedIds[4] == ctrl.fastId);
  assert(ctrl.firedIds[5] == ctrl.slowId);
  assert(ctrl.viewCount == 5);

  // popController() cancels all timers owned by this controller
  ui.popController();
  assert(!ui.isTimerActive(ctrl.fastId));
  assert(!ui.isTimerActive(ctrl.slowId));
  assert(ui.getNextWaitTimeoutMs() == -1);
}

// Verifies WidgetSystem multi-timer dispatch, Phase 2a update(ctx) when
// needModelUpdate is true (without active timers), and timer cleanup on
// unregisterWidgetSystem().
unittest {
  import yguilib.timers : invalidTimerId;
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;

  final class MultiTimerSystem : WidgetSystem {
    TimerId t1 = invalidTimerId;
    TimerId t2 = invalidTimerId;
    TimerId[] firedIds;
    int updateCalls = 0;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.update;
    }

    override void update(ref WidgetSystemContext ctx) {
      updateCalls++;
    }

    override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
      firedIds ~= id;
    }

    void startBothTimers() {
      t1 = startTimer(10, TimerMode.repeat);
      t2 = startTimer(25, TimerMode.repeat);
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto ui = new UiSystemImpl(null);
  long fakeNowNs = 1_000_000_000L;
  ui.timerClock(() => fakeNowNs);

  auto sys = new MultiTimerSystem();
  ui.registerWidgetSystem(sys);

  // No active timers: Phase 2a update(ctx) still runs when needModelUpdate
  assert(ui.getNextWaitTimeoutMs() == -1);
  ui.sendAppEvent(AppEvent.makeNoRepeat(AppEvent.Kind.update));
  assert(ui.runEventLoopStep());
  assert(sys.updateCalls == 1);
  assert(sys.firedIds.length == 0);

  // Start two independent timers on the system
  sys.startBothTimers();
  assert(sys.t1 != invalidTimerId);
  assert(sys.t2 != invalidTimerId);
  assert(sys.t1 != sys.t2);
  assert(ui.isTimerActive(sys.t1));
  assert(ui.isTimerActive(sys.t2));

  // t = 10 ms: t1 fires, update(ctx) does not run (needModelUpdate is false)
  fakeNowNs += 10_000_000L;
  assert(ui.runEventLoopStep());
  assert(sys.firedIds == [sys.t1]);
  assert(sys.updateCalls == 1);

  // t = 25 ms: both t1 (20 ms) and t2 (25 ms) fire with distinct TimerIds
  fakeNowNs += 15_000_000L;
  assert(ui.runEventLoopStep());
  assert(sys.firedIds == [sys.t1, sys.t1, sys.t2]);
  assert(sys.updateCalls == 1);

  // unregisterWidgetSystem() cancels all timers owned by the system
  ui.unregisterWidgetSystem(sys);
  assert(!ui.isTimerActive(sys.t1));
  assert(!ui.isTimerActive(sys.t2));
  assert(ui.getNextWaitTimeoutMs() == -1);
}

// Verifies mainEventLoop() pops all remaining controllers in LIFO order on
// exit and stops all of their active timers.
unittest {
  import yguilib.timers : invalidTimerId;

  final class LifoPopTestController : DefaultController {
    string name;
    string[]* popLog;
    TimerId timerId = invalidTimerId;

    this(UiSystem ui, string name, string[]* popLog) {
      assert(ui !is null);
      assert(popLog !is null);
      super(ui);
      this.name = name;
      this.popLog = popLog;
    }

    override void onPush() {
      timerId = startTimer(10, TimerMode.repeat);
    }

    override void onPop() {
      *popLog ~= name ~ ":onPop";
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.user && ev.getUser().id == quitId) {
        return HandleResult.quit();
      }
      return super.handleEvent(ev);
    }
    EventId quitId;
  }

  string[] popLog;
  auto ui = new UiSystemImpl(null);
  const quitEv = ui.getEvents().register("test.lifo.quit");
  auto c1 = new LifoPopTestController(ui, "c1", &popLog);
  auto c2 = new LifoPopTestController(ui, "c2", &popLog);
  c1.quitId = quitEv;
  c2.quitId = quitEv;

  ui.pushController(c1);
  ui.pushController(c2);

  assert(c1.timerId != invalidTimerId);
  assert(c2.timerId != invalidTimerId);
  assert(ui.isTimerActive(c1.timerId));
  assert(ui.isTimerActive(c2.timerId));

  ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(quitEv)));
  ui.mainEventLoop();

  assert(ui.getActiveControllerOrNull() is null);
  assert(popLog == ["c2:onPop", "c1:onPop"]);
  assert(!ui.isTimerActive(c1.timerId));
  assert(!ui.isTimerActive(c2.timerId));
}

// Verifies requestScreenshot saves the next rendered frame and clears the
// pending request.
unittest {
  import std.file : exists, remove, tempDir;
  import std.path : buildPath;
  import yguilib.render.image : Image;
  import yguilib.render.render_types : ColorF, RectF;
  import yguilib.widgets.drawing_comp : Background;

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_request_screenshot");
  win.create();
  scope (exit) win.destroy();

  auto ui = new UiSystemImpl(win);
  auto root = new Widget(ui.nextWidgetId());
  root.rect = RectF(0, 0, 320, 240);
  root.components.background = Background.rect(ColorF(1, 0, 0, 1));
  win.rootWidget = root;

  // Render once so the tree is clean before the request.
  ui.getSystemPipeline().updateAndRender(win);
  assert(!root.isTreeDirty());

  const string path = buildPath(tempDir(), "yguilib_test_screenshot.png");
  if (exists(path)) {
    remove(path);
  }
  scope (exit) {
    if (exists(path)) {
      remove(path);
    }
  }

  ui.requestScreenshot(path);
  assert(win.hasPendingScreenshot());
  assert(root.isTreeDirty());

  ui.getSystemPipeline().updateAndRender(win);
  assert(!win.hasPendingScreenshot());
  assert(exists(path));

  Image img = Image.loadFromFile(path);
  assert(img !is null);
  assert(img.getWidth() == win.renderer.getPixelWidth());
  assert(img.getHeight() == win.renderer.getPixelHeight());
  assert(img.pixels[0 .. 4] == [255, 0, 0, 255]);
}

// Verifies widgetSystem events reach their system directly: a top
// controller that consumes everything never sees or blocks them.
unittest {
  import yguilib.widgets.system : SystemEventResult, WidgetSystemContext;

  final class ConsumeAllController : DefaultController {
    AppEvent.Kind[] seen;

    this(UiSystem ui) {
      assert(ui !is null);
      super(ui);
    }

    override HandleResult handleEvent(AppEvent ev) {
      seen ~= ev.getKind();
      return HandleResult.consumed();
    }
  }

  final class PostingSystem : WidgetSystem {
    const(AppEvent.SystemData)[] received;

    void post(Widget w, uint code) {
      postSystemEvent(w, code);
    }

    override SystemEventResult handleSystemEvent(
      in AppEvent.SystemData data,
      ref WidgetSystemContext ctx
    ) {
      received ~= data;
      return SystemEventResult(true, false);
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto ui = new UiSystemImpl(null);
  auto sys = new PostingSystem();
  ui.registerWidgetSystem(sys);
  auto ctrl = new ConsumeAllController(ui);
  ui.pushController(ctrl);

  const userEv = ui.getEvents().register("test.sysEvent.user");
  auto w = new Widget(ui.nextWidgetId());
  sys.post(w, 5);
  ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(userEv)));
  sys.post(null, 6);
  assert(ui.runEventLoopStep());

  assert(sys.received.length == 2);
  assert(sys.received[0].target is sys);
  assert(sys.received[0].widget is w);
  assert(sys.received[0].code == 5);
  assert(sys.received[1].widget is null);
  assert(sys.received[1].code == 6);
  assert(ctrl.seen == [AppEvent.Kind.user]);

  // After unregistering, a posted event is a no-op (no host) and a
  // stale queued one is dropped.
  sys.post(w, 7);
  ui.unregisterWidgetSystem(sys);
  sys.post(w, 8);
  assert(ui.runEventLoopStep());
  assert(sys.received.length == 2);
  assert(ctrl.seen == [AppEvent.Kind.user]);
  ui.popController();
}

// Verifies isFullscreen/fullscreen in headless and windowed UiSystemImpl.
unittest {
  auto headless = new UiSystemImpl(null);
  assert(!headless.isFullscreen());
  headless.setFullscreen(true);
  assert(headless.isFullscreen());
  headless.setFullscreen(false);
  assert(!headless.isFullscreen());

  auto win = new Window(320, 240, "fs_ui_test");
  auto windowed = new UiSystemImpl(win);
  assert(!windowed.isFullscreen());
  windowed.setFullscreen(true);
  assert(windowed.isFullscreen());
  assert(win.isFullscreen());
  windowed.setFullscreen(false);
  assert(!windowed.isFullscreen());
  assert(!win.isFullscreen());
}

// Verifies the in-process clipboard of a headless UiSystemImpl.
unittest {
  auto ui = new UiSystemImpl(null);
  assert(ui.getClipboardText() is null);
  ui.setClipboardText("abc");
  assert(ui.getClipboardText() == "abc");
  ui.setClipboardText("");
  assert(ui.getClipboardText() is null);
}

version (unittest) {
private:
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;

  /// Records the dispatch passes of user events into a shared log.
  final class OrderLogSystem : WidgetSystem {
    string[]* log;
    /// User event id consumed in the capture pass.
    EventId captureId;

    this(string[]* log, EventId captureId) {
      assert(log !is null);
      this.log = log;
      this.captureId = captureId;
    }

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.capture | SystemPhase.event;
    }

    override SystemEventResult handleCaptureEvent(
      in AppEvent event,
      ref WidgetSystemContext ctx
    ) {
      if (event.getKind() != AppEvent.Kind.user) {
        return SystemEventResult(false, false);
      }
      *log ~= "capture";
      const bool mine = event.getUser().id == captureId;
      return SystemEventResult(mine, mine);
    }

    override SystemEventResult handleEvent(
      in AppEvent event,
      ref WidgetSystemContext ctx
    ) {
      if (event.getKind() == AppEvent.Kind.user) {
        *log ~= "bubble";
        return SystemEventResult(false, true);
      }
      return SystemEventResult(false, false);
    }
  }

  /// Logs every event kind it sees and consumes the configured ones.
  final class OrderLogController : DefaultController {
    string[]* log;
    AppEvent.Kind[] seen;
    /// User event id consumed by this controller.
    EventId consumeId;
    /// Consume `appQuit`/`windowClose` (intercepts the default quit).
    bool consumeQuit;

    this(UiSystem ui, string[]* log, EventId consumeId) {
      assert(ui !is null);
      assert(log !is null);
      super(ui);
      this.log = log;
      this.consumeId = consumeId;
    }

    override HandleResult handleEvent(AppEvent ev) {
      seen ~= ev.getKind();
      if (ev.getKind() == AppEvent.Kind.user) {
        *log ~= "controller";
        return HandleResult(Effects(), ev.getUser().id == consumeId);
      }
      if (consumeQuit && (ev.getKind() == AppEvent.Kind.appQuit ||
          ev.getKind() == AppEvent.Kind.windowClose)) {
        return HandleResult.consumed();
      }
      return super.handleEvent(ev);
    }
  }
}

// Dispatch order: capture -> controllers -> bubble. A capture consume skips
// controllers and bubble; a controller consume skips bubble; otherwise all
// three run. requestPipelinePass of either pass requests a render.
unittest {
  string[] log;
  auto ui = new UiSystemImpl(null);
  const capEv = ui.getEvents().register("test.order.capture");
  const ctrlEv = ui.getEvents().register("test.order.controller");
  const bubEv = ui.getEvents().register("test.order.bubble");
  ui.registerWidgetSystem(new OrderLogSystem(&log, capEv));
  auto ctrl = new OrderLogController(ui, &log, ctrlEv);
  ui.pushController(ctrl);
  UiSystemImpl.LoopStep step;

  ui.dispatchDiscreteEvent(
    AppEvent.userEvent(AppEvent.UserData(capEv)), step
  );
  assert(log == ["capture"]);
  assert(step.keepRunning && step.pipelinePass);

  log = null;
  step = UiSystemImpl.LoopStep.init;
  ui.dispatchDiscreteEvent(
    AppEvent.userEvent(AppEvent.UserData(ctrlEv)), step
  );
  assert(log == ["capture", "controller"]);
  assert(step.keepRunning && !step.pipelinePass);

  log = null;
  step = UiSystemImpl.LoopStep.init;
  ui.dispatchDiscreteEvent(
    AppEvent.userEvent(AppEvent.UserData(bubEv)), step
  );
  assert(log == ["capture", "controller", "bubble"]);
  assert(step.keepRunning && step.pipelinePass);
  ui.popController();
}

// A focused text edit captures a plain `q` key (an app shortcut key)
// before any controller, both before and during an editing session.
unittest {
  import yguilib.controls.text_input : TextInputBuilder;
  import yguilib.events.keyboard : Keycode, Scancode;
  import yguilib.model : ModelTracker;
import yguilib.settings : UiSettingsModel;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.text_edit_comp : TextEditModel;

  string[] log;
  auto ui = new UiSystemImpl(null);
  auto ctrl = new OrderLogController(ui, &log, nullEventId);
  ui.pushController(ctrl);
  auto root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 320, 240))
    .build();
  auto model = new TextEditModel();
  model.text = "abc";
  auto tracker = ModelTracker!TextEditModel(model);
  TextInputBuilder b;
  auto edit = b.tracker(tracker)
    .contextMenu(false)
    .build(ui, root, RectF(10, 10, 100, 28));

  const AppEvent qDown = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.q, Scancode.q, 0, false)
  );
  // Unfocused: q reaches the controller.
  ui.dispatchForTest(qDown);
  assert(ctrl.seen == [AppEvent.Kind.keyDown]);

  // Focus (first seen by the capture pass) starts a session: captured.
  ui.focusWidget(edit);
  assert(ui.getTextInputActive());
  ctrl.seen = null;
  ui.dispatchForTest(qDown);
  assert(edit.components.textEdit.isEditing());
  ui.dispatchForTest(
    AppEvent.textEvent(AppEvent.Kind.textInput, AppEvent.TextData(1, "q"))
  );
  assert(edit.components.textEdit.isEditing());
  assert(ctrl.seen.length == 0);

  // Return ends the session (focus stays): q is still captured.
  ui.dispatchForTest(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.return_, Scancode.return_, 0, false)
  ));
  assert(!edit.components.textEdit.isEditing());
  assert(ui.getFocusedWidget() is edit);
  ui.dispatchForTest(qDown);
  assert(!edit.components.textEdit.isEditing());
  // The commit's textEdited view event is queued, not dispatched here.
  assert(ctrl.seen.length == 0);
  ui.popController();
}

// windowClose/appQuit quit by default when no controller consumes them; a
// consuming controller intercepts the quit; Result.quit always quits.
unittest {
  string[] log;
  auto ui = new UiSystemImpl(null);
  auto ctrl = new OrderLogController(ui, &log, nullEventId);
  ui.pushController(ctrl);
  UiSystemImpl.LoopStep step;

  ui.dispatchDiscreteEvent(AppEvent(AppEvent.Kind.appQuit), step);
  assert(!step.keepRunning);
  step = UiSystemImpl.LoopStep.init;
  ui.dispatchDiscreteEvent(
    AppEvent.windowEvent(
      AppEvent.Kind.windowClose,
      AppEvent.WindowData(0, 0, 0)
    ), step
  );
  assert(!step.keepRunning);

  ctrl.consumeQuit = true;
  step = UiSystemImpl.LoopStep.init;
  ui.dispatchDiscreteEvent(AppEvent(AppEvent.Kind.appQuit), step);
  assert(step.keepRunning);
  step = UiSystemImpl.LoopStep.init;
  ui.dispatchDiscreteEvent(
    AppEvent.windowEvent(
      AppEvent.Kind.windowClose,
      AppEvent.WindowData(0, 0, 0)
    ), step
  );
  assert(step.keepRunning);
  assert(ctrl.seen == [
    AppEvent.Kind.appQuit, AppEvent.Kind.windowClose,
    AppEvent.Kind.appQuit, AppEvent.Kind.windowClose,
  ]);
  ui.popController();
}

version (unittest) {
private:
  /// Headless UI with a root, a dialog layer and two dialog cards.
  struct ModalHarness {
    UiSystemImpl ui;
    Widget root;
    Widget layer;
    Widget a;
    Widget b;
  }

  ModalHarness makeModalHarness() {
    return makeModalHarnessWithWindow(null);
  }

  /// `window` is allowed to be null: headless, without a window root.
  ModalHarness makeModalHarnessWithWindow(Window window) {
    import yguilib.controls.dialog : DialogCardBuilder;
    import yguilib.controls.ui_layers : createDialogLayer;
    import yguilib.render.render_types : RectF;
    import yguilib.widgets.builder : WidgetBuilder;

    ModalHarness h;
    h.ui = new UiSystemImpl(window);
    h.root = WidgetBuilder.make(h.ui)
      .name("root")
      .rect(RectF(0, 0, 640, 480))
      .build();
    if (window !is null) {
      window.rootWidget = h.root;
    }
    h.layer = createDialogLayer(h.ui, h.root);
    DialogCardBuilder ca;
    h.a = ca.name("a").size(200.0f, 120.0f).build(h.ui, h.layer);
    DialogCardBuilder cb;
    h.b = cb.name("b").size(200.0f, 120.0f).build(h.ui, h.layer);
    return h;
  }

  AppEvent keyDownEvent(Keycode kc, Scancode sc, ushort mod) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, kc, sc, mod, false)
    );
  }

  /// Drains the queued events; returns the widgets that sent
  /// `DialogLayerEvents.cancel`, in order.
  Widget[] drainCancelSenders(UiSystemImpl ui) {
    import yguilib.widgets.dialog_layer_comp : DialogLayerEvents;

    const cancel = ui.getEvents().set!DialogLayerEvents().cancel;
    Widget[] senders;
    for (auto next = ui.nextAppEvent(); !next.isNull;
        next = ui.nextAppEvent()) {
      const AppEvent ev = next.get();
      if (ev.getKind() == AppEvent.Kind.view &&
          ev.getView().id == cancel) {
        senders ~= cast(Widget) ev.getView().widget;
      }
    }
    return senders;
  }

  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
}

// Blocking barrier: while a dialog is shown, raw input events skip
// controllers; non-input events (view, user, window) still reach every
// controller.
unittest {
  import yguilib.controls.dialog : closeDialog, showDialog;
  import yguilib.events.app_event : ViewAppEventBuilder;

  auto h = makeModalHarness();
  string[] log;
  auto plain = new OrderLogController(h.ui, &log, nullEventId);
  h.ui.pushController(plain);

  AppEvent[] inputs = [
    keyDownEvent(Keycode.q, Scancode.q, 0),
    AppEvent.textEvent(AppEvent.Kind.textInput, AppEvent.TextData(1, "q")),
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 10.0f, 10.0f)
    ),
    AppEvent.wheelEvent(
      AppEvent.WheelData(1, 0.0f, -1.0f, 10.0f, 10.0f, 1, 0, -1)
    ),
  ];
  const someViewEv = h.ui.getEvents().register("test.modal.someView");
  const someUserEv = h.ui.getEvents().register("test.modal.someUser");
  AppEvent[] others = [
    ViewAppEventBuilder(someViewEv).build(),
    AppEvent.userEvent(AppEvent.UserData(someUserEv)),
    AppEvent.windowEvent(
      AppEvent.Kind.windowResized, AppEvent.WindowData(0, 640, 480)
    ),
  ];

  // No dialog: every event reaches the controller.
  assert(!h.ui.hasBlockingInputContext());
  foreach (ev; inputs ~ others) {
    h.ui.dispatchForTest(ev);
  }
  assert(plain.seen.length == inputs.length + others.length);

  // Dialog shown: raw input skips controllers; view/user/window still arrive.
  showDialog(h.ui, h.a);
  assert(h.ui.hasBlockingInputContext());
  plain.seen = null;
  foreach (ev; inputs) {
    h.ui.dispatchForTest(ev);
  }
  assert(plain.seen.length == 0);
  foreach (ev; others) {
    h.ui.dispatchForTest(ev);
  }
  assert(plain.seen.length == others.length);

  // Nested dialogs keep the barrier; closing the last one lifts it.
  showDialog(h.ui, h.b);
  assert(h.ui.hasBlockingInputContext());
  closeDialog(h.ui, h.b);
  assert(h.ui.hasBlockingInputContext());
  closeDialog(h.ui, h.a);
  assert(!h.ui.hasBlockingInputContext());
  plain.seen = null;
  h.ui.dispatchForTest(inputs[0]);
  assert(plain.seen == [AppEvent.Kind.keyDown]);
  h.ui.popController();
}

// Esc (no modifiers, unconsumed) with nested dialogs sends one
// `DialogLayerEvents.cancel` from the top dialog only and is consumed;
// dialogs do not close themselves. Without a dialog Esc reaches the
// controllers.
unittest {
  import yguilib.controls.dialog : activeDialog, closeDialog, showDialog;

  auto h = makeModalHarness();
  string[] log;
  auto ctrl = new OrderLogController(h.ui, &log, nullEventId);
  h.ui.pushController(ctrl);
  const AppEvent esc = keyDownEvent(Keycode.escape, Scancode.escape, 0);

  showDialog(h.ui, h.a);
  showDialog(h.ui, h.b);
  drainCancelSenders(h.ui);
  h.ui.dispatchForTest(esc);
  assert(drainCancelSenders(h.ui) == [h.b]);
  assert(activeDialog(h.ui) is h.b);
  assert(ctrl.seen.length == 0);

  // Esc with a modifier or as a repeat sends no cancel.
  h.ui.dispatchForTest(
    keyDownEvent(Keycode.escape, Scancode.escape, Keymod.lshift)
  );
  h.ui.dispatchForTest(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, 0, true)
  ));
  assert(drainCancelSenders(h.ui).length == 0);

  closeDialog(h.ui, h.b);
  h.ui.dispatchForTest(esc);
  assert(drainCancelSenders(h.ui) == [h.a]);

  closeDialog(h.ui, h.a);
  h.ui.dispatchForTest(esc);
  assert(drainCancelSenders(h.ui).length == 0);
  assert(ctrl.seen == [AppEvent.Kind.keyDown]);
  h.ui.popController();
}

// `KeyEvents.anyKey` in a shown dialog: every key, Tab, Enter and Esc too,
// sends only that event, not the command bound to it, a dialog cancel or a
// focus change. A lone modifier sends nothing.
unittest {
  import yguilib.commands.context : globalInputContext;
  import yguilib.commands.registry : CommandDef, CommandInfo, KeyBinding;
  import yguilib.controls.dialog : closeDialog, showDialog;
  import yguilib.events.keyboard : KeyChord;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.input_comp : KeyEvents;

  struct AnyKeyCommands {
    CommandDef play;
  }

  auto h = makeModalHarness();
  string[] log;
  auto ctrl = new OrderLogController(h.ui, &log, nullEventId);
  h.ui.pushController(ctrl);
  immutable CommandInfo[] infos = [CommandInfo("play", "Play")];
  const cmds = h.ui.getCommands().registerSet!AnyKeyCommands(
    "test.anyKey", infos
  );
  const anyKey = h.ui.getEvents().register("test.anyKey.pressed");

  // Every key used below fires the command, also while a dialog is shown.
  const KeyChord space = KeyChord(Keycode.space, Scancode.space, 0);
  const KeyChord tab = KeyChord(Keycode.tab, Scancode.tab, 0);
  const KeyChord enter = KeyChord(Keycode.return_, Scancode.return_, 0);
  const KeyChord esc = KeyChord(Keycode.escape, Scancode.escape, 0);
  foreach (chord; [space, tab, enter, esc]) {
    KeyBinding b;
    b.chord = chord;
    b.context = globalInputContext;
    b.command = cmds.play.id;
    b.repeat = true;
    h.ui.getCommands().bindKey(b);
  }

  auto keys = new KeyEvents();
  keys.anyKey = anyKey;
  keys.capturesFocused = true;
  auto hint = WidgetBuilder.make(h.ui)
    .parent(h.a)
    .name("hint")
    .bounds(10, 10, 100, 20)
    .focus(false)
    .component(keys)
    .build();
  WidgetBuilder.make(h.ui)
    .parent(h.a)
    .name("other")
    .bounds(10, 40, 100, 20)
    .focus(false)
    .build();

  /// Presses and releases a key; returns all the events that it sent.
  AppEvent[] press(in KeyChord c, bool isRepeat) {
    const k = AppEvent.KeyData(1, c.key, c.scancode, c.mods, isRepeat);
    h.ui.dispatchForTest(AppEvent.keyEvent(AppEvent.Kind.keyDown, k));
    h.ui.dispatchForTest(AppEvent.keyEvent(AppEvent.Kind.keyUp, k));
    return h.ui.takeQueuedForTest();
  }

  bool isPlay(AppEvent[] sent) {
    return sent.length == 1 && cmds.play.matches(sent[0]);
  }

  showDialog(h.ui, h.a);
  h.ui.focusWidget(hint);
  h.ui.takeQueuedForTest();
  foreach (chord; [space, tab, enter, esc]) {
    AppEvent[] sent = press(chord, false);
    assert(sent.length == 1);
    assert(sent[0].getKind() == AppEvent.Kind.view);
    assert(sent[0].getView().id == anyKey);
    assert(sent[0].getView().widget is hint);
    assert(press(chord, true).length == 0);
    assert(h.ui.getFocusedWidget() is hint);
  }
  const KeyChord shift = KeyChord(
    Keycode.lshift, Scancode.lshift, Keymod.lshift
  );
  assert(press(shift, false).length == 0);
  assert(ctrl.seen.length == 0);

  // Without `anyKey` the same keys do their usual work.
  keys.isActive = false;
  assert(isPlay(press(space, false)));
  assert(press(tab, false).length == 0);
  assert(h.ui.getFocusedWidget() !is hint);
  keys.isActive = true;
  closeDialog(h.ui, h.a);
  h.ui.takeQueuedForTest();
  assert(isPlay(press(space, false)));
  h.ui.popController();
}

// Enter in a text edit inside a dialog commits it on key down, then presses
// the default button on key up; only the top dialog reacts. Without a usable
// default button the edit consumes Enter.
unittest {
  import yguilib.controls.button : ButtonBuilder;
  import yguilib.controls.dialog : closeDialog, showDialog;
  import yguilib.controls.options : ActivationOptions;
  import yguilib.controls.text_input : TextInputBuilder;
  import yguilib.events.event_id : EventId;
  import yguilib.model : ModelTracker;
import yguilib.settings : UiSettingsModel;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.text_edit_comp : TextEditModel;

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();
  auto window = new Window(640, 480, "default_button_test");
  window.create();
  scope (exit) window.destroy();

  auto h = makeModalHarnessWithWindow(window);
  const edited = h.ui.getEvents().register("test.default.edited");
  const okA = h.ui.getEvents().register("test.default.okA");
  const okB = h.ui.getEvents().register("test.default.okB");
  auto tracker = ModelTracker!TextEditModel(new TextEditModel());
  TextInputBuilder tb;
  auto edit = tb.tracker(tracker)
    .editedEvent(edited)
    .contextMenu(false)
    .build(h.ui, h.a, RectF(10, 10, 100, 28));

  Widget makeOk(Widget card, EventId id) {
    ButtonBuilder b;
    return b.defaultButton(true)
      .activation(ActivationOptions.fromAction(id))
      .build(h.ui, card, RectF(10, 50, 80, 28));
  }
  auto buttonA = makeOk(h.a, okA);
  makeOk(h.b, okB);

  /// Dispatches `ev`; returns the ids of `edited`, `okA`, `okB` it sent.
  EventId[] send(AppEvent ev) {
    h.ui.dispatchForTest(ev);
    EventId[] ids;
    foreach (sent; h.ui.takeQueuedForTest()) {
      if (sent.getKind() == AppEvent.Kind.view) {
        const EventId id = sent.getView().id;
        if (id == edited || id == okA || id == okB) {
          ids ~= id;
        }
      }
    }
    return ids;
  }
  const enter = AppEvent.KeyData(1, Keycode.return_, Scancode.return_, 0,
    false);
  const AppEvent down = AppEvent.keyEvent(AppEvent.Kind.keyDown, enter);
  const AppEvent up = AppEvent.keyEvent(AppEvent.Kind.keyUp, enter);

  showDialog(h.ui, h.a);
  h.ui.focusWidget(edit);
  send(AppEvent.textEvent(AppEvent.Kind.textInput, AppEvent.TextData(1, "q")));
  assert(edit.components.textEdit.isEditing());
  assert(send(down) == [edited]);
  assert(buttonA.components.pressState.byKey);
  assert(send(up) == [okA]);
  // Not editing any more: only the button.
  assert(send(down).length == 0);
  assert(send(up) == [okA]);

  showDialog(h.ui, h.b);
  send(down);
  assert(send(up) == [okB]);
  closeDialog(h.ui, h.b);

  buttonA.inputEnabled = false;
  h.ui.focusWidget(edit);
  send(AppEvent.textEvent(AppEvent.Kind.textInput, AppEvent.TextData(1, "q")));
  assert(send(down) == [edited]);
  assert(send(up).length == 0);
}

// Esc in a focused text edit inside a dialog reverts the edit session (the
// capture pass wins) and sends no cancel; the next Esc (no session) does.
unittest {
  import yguilib.controls.dialog : showDialog;
  import yguilib.controls.text_input : TextInputBuilder;
  import yguilib.model : ModelTracker;
import yguilib.settings : UiSettingsModel;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.text_edit_comp : TextEditModel;

  auto h = makeModalHarness();
  auto model = new TextEditModel();
  model.text = "abc";
  auto tracker = ModelTracker!TextEditModel(model);
  TextInputBuilder tb;
  auto edit = tb.tracker(tracker)
    .contextMenu(false)
    .build(h.ui, h.a, RectF(10, 10, 100, 28));
  const AppEvent esc = keyDownEvent(Keycode.escape, Scancode.escape, 0);

  showDialog(h.ui, h.a);
  h.ui.focusWidget(edit);
  assert(h.ui.getFocusedWidget() is edit);
  h.ui.dispatchForTest(keyDownEvent(Keycode.q, Scancode.q, 0));
  h.ui.dispatchForTest(
    AppEvent.textEvent(AppEvent.Kind.textInput, AppEvent.TextData(1, "q"))
  );
  auto te = edit.components.textEdit;
  assert(te.isEditing());
  assert(te.getDisplayText() != "abc");
  drainCancelSenders(h.ui);

  h.ui.dispatchForTest(esc);
  assert(!te.isEditing());
  assert(te.getDisplayText() == "abc");
  assert(drainCancelSenders(h.ui).length == 0);

  h.ui.dispatchForTest(esc);
  assert(drainCancelSenders(h.ui) == [h.a]);
}

// Dynamic extension: after a widget tree is built and dispatching, a new
// event set can be registered, a subtree built with it dispatches to a
// controller holding the new ids, and re-registering the same set yields
// identical ids while trace-logging every re-registered name.
unittest {
  import std.logger : Logger, LogLevel, sharedLog;
  import yguilib.controls.button : ButtonBuilder;
  import yguilib.controls.options : ActivationOptions, SizeOptions;
  import yguilib.events.event_id : EventIdMap;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.builder : WidgetBuilder;

  static struct BaseEvents {
    EventId baseClick;
  }

  static struct PluginEvents {
    EventId rawClick;
    EventId action;
  }

  final class CaptureLogger : Logger {
    string[] messages;

    this() {
      super(LogLevel.all);
    }

    override void writeLogMsg(ref LogEntry payload) {
      messages ~= payload.msg;
    }
  }

  final class IdRecorderController : DefaultController {
    EventId expected;
    size_t hits;

    this(UiSystem ui, EventId expected) {
      assert(ui !is null);
      super(ui);
      this.expected = expected;
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.view && ev.getView().id == expected) {
        hits++;
        return HandleResult.consumed();
      }
      return super.handleEvent(ev);
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto window = new Window(400, 200, "dyn_ext_test");
  window.create();
  scope (exit) window.destroy();
  scope (exit) {
    if (window.renderer !is null) {
      while (window.renderer.inTarget()) {
        window.renderer.endTarget();
      }
    }
  }
  auto ui = new UiSystemImpl(window);
  const baseEv = ui.getEvents().registerSet!BaseEvents("test.base");

  auto root = WidgetBuilder.make(ui)
    .name("dynRoot")
    .rect(RectF(0, 0, 400, 200))
    .build();
  window.rootWidget = root;

  ButtonBuilder baseBtnB;
  baseBtnB.name("baseBtn")
    .text("Base")
    .sizing(SizeOptions.fixed(80, 30))
    .activation(ActivationOptions.fromAction(baseEv.baseClick))
    .build(ui, root, RectF(10, 10, 80, 30));

  auto baseCtrl = new IdRecorderController(ui, baseEv.baseClick);
  ui.pushController(baseCtrl);

  void clickAt(float x, float y) {
    ui.pipeline.updateAndRender(window);
    ui.dispatchForTest(
      AppEvent.mouseEvent(
        AppEvent.Kind.mouseButtonDown,
        AppEvent.MouseData(0, x, y, 1, 0, 0, 1, true, 1)
      )
    );
    ui.dispatchForTest(
      AppEvent.mouseEvent(
        AppEvent.Kind.mouseButtonUp,
        AppEvent.MouseData(0, x, y, 0, 0, 0, 1, false, 1)
      )
    );
    ui.stepForTest();
  }

  // Initial tree dispatches normally.
  clickAt(30.0f, 25.0f);
  assert(baseCtrl.hits == 1);

  // Dynamically register a plugin event set and attach a subtree using it.
  const pluginEv = ui.getEvents().registerSet!PluginEvents("plugin.extra");
  EventIdMap renameMap;
  renameMap.set(pluginEv.rawClick, pluginEv.action);
  auto pluginView = WidgetBuilder.make(ui)
    .parent(root)
    .name("pluginView")
    .rect(RectF(120, 10, 120, 40))
    .viewEvents(renameMap)
    .build();
  ButtonBuilder pluginBtnB;
  pluginBtnB.name("pluginBtn")
    .text("Plugin")
    .sizing(SizeOptions.fixed(100, 30))
    .activation(ActivationOptions.fromAction(pluginEv.rawClick))
    .build(ui, pluginView, RectF(0, 0, 100, 30));

  auto pluginCtrl = new IdRecorderController(
    ui, ui.getEvents().set!PluginEvents().action
  );
  ui.pushController(pluginCtrl);

  clickAt(150.0f, 25.0f);
  assert(pluginCtrl.hits == 1);
  assert(baseCtrl.hits == 1);

  // Re-registering the same set (e.g. view re-created) returns the same ids
  // and trace-logs each re-registered name.
  auto prevLog = sharedLog;
  scope (exit) sharedLog = prevLog;
  auto logger = new CaptureLogger();
  sharedLog = cast(shared) logger;

  const size_t countBefore = ui.getEvents().length;
  const pluginEvAgain = ui.getEvents().registerSet!PluginEvents("plugin.extra");
  assert(pluginEvAgain.rawClick == pluginEv.rawClick);
  assert(pluginEvAgain.action == pluginEv.action);
  assert(ui.getEvents().length == countBefore);
  assert(logger.messages.length == 2);
  import std.format : format;

  assert(
    logger.messages[0] == format(
      "event name re-registered: plugin.extra.rawClick -> #%d",
      pluginEv.rawClick.index
    )
  );
  assert(
    logger.messages[1] == format(
      "event name re-registered: plugin.extra.action -> #%d",
      pluginEv.action.index
    )
  );

  ui.popController();
  ui.popController();
}

// Buttons in the event loop steps: a press, a release and a hover each start
// the animation although nothing is dirty.
unittest {
  import yguilib.controls.button : ButtonBuilder;
  import yguilib.controls.options : ActivationOptions;
  import yguilib.render.render_types : ColorF, RectF;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.system : WidgetSystemContext;

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();
  auto window = new Window(200, 100, "button_loop_test");
  window.create();
  scope (exit) window.destroy();
  scope (exit) {
    if (window.renderer !is null) {
      while (window.renderer.inTarget()) {
        window.renderer.endTarget();
      }
    }
  }
  auto ui = new UiSystemImpl(window);
  auto root = WidgetBuilder.make(ui)
    .name("root").rect(RectF(0, 0, 200, 100)).build();
  window.rootWidget = root;
  const clicked = ui.getEvents().register("test.loop.clicked");
  ButtonBuilder b;
  auto btn = b
    .activation(ActivationOptions.fromAction(clicked))
    .build(ui, root, RectF(10, 10, 80, 30));
  ButtonBuilder hb;
  hb.hoverColors(ColorF(1, 0, 0, 1), ColorF(1, 1, 0, 1))
    .build(ui, root, RectF(110, 10, 80, 30));
  auto looks = ui.findWidgetSystem!StateLookSystem();
  ui.pipeline.updateAndRender(window);

  /// Sends a primary button event at (`x`, 20) and runs the loop steps.
  void mouse(AppEvent.Kind kind, float x) {
    ui.sendAppEvent(AppEvent.mouseEvent(
      kind, AppEvent.MouseData(0, x, 20, 0, 0, 0, 1)
    ));
    // The second step holds the follow-up event queued by the first.
    foreach (_; 0 .. 2) {
      ui.stepForTest();
    }
  }
  void settle() {
    WidgetSystemContext ctx;
    ctx.host = ui;
    foreach (_; 0 .. 30) {
      looks.onFrame(ctx, FrameTime(0, 0.016f));
    }
    assert(!looks.isAnyAnimating());
    ui.pipeline.updateAndRender(window);
    assert(!root.isTreeDirty() && !root.isTreeLayoutDirty());
  }

  // Hover first, so that the press itself changes nothing else.
  mouse(AppEvent.Kind.mouseMotion, 20);
  settle();
  mouse(AppEvent.Kind.mouseButtonDown, 20);
  assert(looks.isAnyAnimating());
  settle();
  assert(btn.contentOffset.y == 2.0f);
  mouse(AppEvent.Kind.mouseButtonUp, 20);
  assert(looks.isAnyAnimating());
  settle();
  assert(btn.contentOffset.y == 0.0f);

  mouse(AppEvent.Kind.mouseMotion, 120);
  assert(looks.isAnyAnimating());
  settle();
  mouse(AppEvent.Kind.mouseMotion, 20);
  assert(looks.isAnyAnimating());
  settle();
}

// Ctrl+Tab in the event loop steps: the page switches once and one tab-switch
// event is sent.
unittest {
  import yguilib.controller : DefaultController, HandleResult;
  import yguilib.controls.tabbed_panel : TabbedPanelBuilder;
  import yguilib.controls.tabcontrol : registerTabControl, TabIndex;
  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.builder : WidgetBuilder;

  static final class SwitchCounter : DefaultController {
    EventId switched;
    size_t[] indexes;

    this(UiSystem ui, EventId switched) {
      super(ui);
      this.switched = switched;
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.view && ev.getView().id == switched) {
        indexes ~= ev.getView().payload.get!TabIndex().index;
        return HandleResult.consumedUpdate();
      }
      return super.handleEvent(ev);
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();
  auto window = new Window(400, 200, "ctrl_tab_loop_test");
  window.create();
  scope (exit) window.destroy();
  scope (exit) {
    if (window.renderer !is null) {
      while (window.renderer.inTarget()) {
        window.renderer.endTarget();
      }
    }
  }
  auto ui = new UiSystemImpl(window);
  auto root = WidgetBuilder.make(ui)
    .name("root").rect(RectF(0, 0, 400, 200)).build();
  window.rootWidget = root;
  const switched = ui.getEvents().register("test.loop.switched");
  ui.pushController(registerTabControl(ui));
  auto counter = new SwitchCounter(ui, switched);
  ui.pushController(counter);
  TabbedPanelBuilder b;
  auto panel = b
    .tabs(["One", "Two", "Three"])
    .event(switched)
    .ctrlTabSwitch(true)
    .build(ui, root, RectF(0, 0, 400, 200));
  Widget[] pages;
  foreach (name; ["pageOne", "pageTwo", "pageThree"]) {
    pages ~= WidgetBuilder.make(ui)
      .parent(panel.content).name(name).autoSize().build();
  }
  ui.pipeline.updateAndRender(window);
  assert(pages[0].visible && !pages[1].visible);

  /// Sends a Ctrl+Tab key down and runs the loop steps.
  void press(bool repeat) {
    ui.sendAppEvent(AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, Keycode.tab, Scancode.tab, Keymod.lctrl, repeat)
    ));
    // The second step holds the update that the first one requested.
    foreach (_; 0 .. 2) {
      ui.stepForTest();
    }
  }

  press(false);
  assert(counter.indexes == [1]);
  assert(panel.tabsTracker.getModel().activeTab == 1);
  assert(!pages[0].visible && pages[1].visible && !pages[2].visible);

  press(true);
  assert(counter.indexes == [1]);
  assert(panel.tabsTracker.getModel().activeTab == 1);
}

// In the event loop a controller that changes a widget for each video frame
// gets one render per frame, not one for the video and one for its change.
unittest {
  import core.time : Duration;
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.controller : DefaultController;
  import yguilib.render.render_types : RectF;
  import yguilib.video.clock : MediaClock;
  import yguilib.video.frame : VideoFrame, VideoPixelFormat;
  import yguilib.video.frame_queue : VideoFrameQueue;
  import yguilib.widgets.internal.video_system : VideoSystem;
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;
  import yguilib.widgets.video_comp : VideoStream, VideoSurface;
  import yguilib.widgets.widget : WidgetUpdateScope;

  static final class PlayingClock : MediaClock {
    long nowUs;
    override long getNowUs() { return nowUs; }
    override bool getPaused() { return false; }
    override float getRate() { return 1.0f; }
  }

  static final class LabelMover : DefaultController {
    Widget label;
    int moves;

    this(UiSystem ui) {
      super(ui);
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() != AppEvent.Kind.view) {
        return HandleResult.nothing();
      }
      ++moves;
      return HandleResult.consumedUpdate();
    }

    override Effects update() {
      return Effects(false, true);
    }

    override void updateView() {
      label.update(WidgetUpdateScope.visuals);
    }
  }

  static final class RenderCounter : WidgetSystem {
    int renders;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.render;
    }

    override void render(ref WidgetSystemContext ctx) {
      ++renders;
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();
  auto win = new Window(320, 240, "test_video_one_render");
  win.create();
  scope (exit) win.destroy();

  auto ui = new UiSystemImpl(win);
  auto clock = new PlayingClock();
  ui.timerClock(() => 1_000_000_000L + clock.nowUs * 1000);
  auto queue = new VideoFrameQueue(8);
  auto root = new Widget(ui.nextWidgetId());
  root.rect = RectF(0, 0, 320, 240);
  auto video = new Widget(ui.nextWidgetId());
  video.rect = RectF(0, 0, 160, 90);
  auto surface = new VideoSurface(new VideoStream(queue, clock));
  surface.presentedEvent = ui.getEvents().register("test.loop.presented");
  video.components.videoSurface = surface;
  root.addChild(video);
  auto mover = new LabelMover(ui);
  mover.label = new Widget(ui.nextWidgetId());
  root.addChild(mover.label);
  win.rootWidget = root;
  auto counter = new RenderCounter();
  ui.registerWidgetSystem(counter);
  ui.pushController(mover);
  ui.pipeline.updateAndRender(win);
  scope (exit) ui.pipeline.findSystem!VideoSystem().onWindowClosed(win);

  void runSteps() {
    foreach (_; 0 .. 4) {
      ui.stepForTest();
    }
  }

  /// Pushes a frame, then lets its time come: a timer shows it.
  void showFrame(long ptsUs) {
    ubyte[64] pixels = 128;
    VideoFrame f;
    f.ptsUs = ptsUs;
    f.generation = queue.getGeneration();
    f.format = VideoPixelFormat.i420;
    f.width = 4;
    f.height = 4;
    foreach (ref p; f.planes) {
      p.data = pixels.ptr;
      p.pitch = 4;
    }
    f.release = (void* ctx) nothrow {};
    counter.renders = 0;
    assert(queue.push(f, Duration.zero) ==
      VideoFrameQueue.PushResult.accepted);
    runSteps();
    clock.nowUs = ptsUs;
    runSteps();
    assert(surface.getStream().getShownPtsUs() == ptsUs);
  }

  foreach (i; 1 .. 5) {
    showFrame(i * 40_000);
    assert(mover.moves == i);
    assert(counter.renders == 1);
  }
}

// Scroll keys of a text box in the event loop steps: a focused box takes them
// before the controllers, an unfocused one only what they leave, and a held
// key scrolls once per repeat.
unittest {
  import yguilib.controller : DefaultController, HandleResult;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox,
    ScrollableTextBoxBuilder, ScrollableTextBoxModel;
  import yguilib.controls.scrollbars : registerScrollbars, ScrollPos;
  import yguilib.events.keyboard : Keycode, Scancode;
  import yguilib.controls.text_input : registerTextInput, TextInputBuilder;
  import yguilib.widgets.text_edit_comp : TextEditModel;
  import yguilib.model : ModelTracker;
import yguilib.settings : UiSettingsModel;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.builder : WidgetBuilder;

  static final class ShortcutController : DefaultController {
    EventId scrolled;
    long[] offsets;
    bool consumesKeys;
    size_t keys;

    this(UiSystem ui, EventId scrolled) {
      super(ui);
      this.scrolled = scrolled;
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.view && ev.getView().id == scrolled) {
        offsets ~= ev.getView().payload.get!ScrollPos().offset;
        return HandleResult.consumedUpdate();
      }
      if (ev.getKind() == AppEvent.Kind.keyDown && consumesKeys) {
        keys++;
        return HandleResult.consumed();
      }
      return super.handleEvent(ev);
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();
  auto window = new Window(200, 100, "scroll_keys_loop_test");
  window.create();
  scope (exit) window.destroy();
  scope (exit) {
    if (window.renderer !is null) {
      while (window.renderer.inTarget()) {
        window.renderer.endTarget();
      }
    }
  }
  auto ui = new UiSystemImpl(window);
  auto root = WidgetBuilder.make(ui)
    .name("root").rect(RectF(0, 0, 200, 100)).build();
  window.rootWidget = root;
  const scrolled = ui.getEvents().register("test.loop.scrolled");
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerScrollableTextBox(ui));
  auto app = new ShortcutController(ui, scrolled);
  ui.pushController(app);
  string text;
  foreach (i; 0 .. 40) {
    text ~= "line\n";
  }
  auto tracker = ModelTracker!ScrollableTextBoxModel(
    ScrollableTextBoxModel.withText(text)
  );
  ScrollableTextBoxBuilder b;
  auto box = b.name("box").modelTracker(tracker).event(scrolled)
    .build(ui, root, RectF(0, 0, 200, 100));
  ui.pipeline.updateAndRender(window);

  /// Queues `count` key downs of `j` and runs the loop steps once for all.
  void press(size_t count, bool repeat) {
    foreach (_; 0 .. count) {
      ui.sendAppEvent(AppEvent.keyEvent(
        AppEvent.Kind.keyDown,
        AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, repeat)
      ));
    }
    // The second step holds the update that the first one requested.
    foreach (_; 0 .. 2) {
      ui.stepForTest();
    }
  }

  // Delivers the metrics of the first layout.
  press(0, false);
  assert(tracker.getModel().contentHeight > 200.0f);
  assert(app.offsets.length == 0);

  // Unfocused.
  press(1, false);
  assert(app.offsets == [24]);
  press(1, true);
  assert(app.offsets == [24, 48]);
  press(3, true);
  assert(app.offsets == [24, 48, 72, 96, 120]);
  assert(tracker.getModel().scrollOffsetY == 120.0f);

  app.consumesKeys = true;
  press(1, false);
  assert(app.keys == 1);
  assert(tracker.getModel().scrollOffsetY == 120.0f);

  // Focused.
  ui.focusWidget(box);
  press(1, false);
  press(2, true);
  assert(app.keys == 1);
  assert(tracker.getModel().scrollOffsetY == 192.0f);

  // A focused text input inside the box keeps the keys that the box binds.
  ui.pushController(registerTextInput(ui));
  auto editModel = new TextEditModel();
  auto editTracker = ModelTracker!TextEditModel(editModel);
  TextInputBuilder tb;
  auto edit = tb.name("edit").tracker(editTracker)
    .build(ui, box, RectF(0, 0, 100, 30));
  ui.focusWidget(edit);
  press(0, false);
  ui.sendAppEvent(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.down, Scancode.down, 0, false)
  ));
  press(0, false);
  assert(tracker.getModel().scrollOffsetY == 192.0f);
}

// A click on the combobox chevron in the event loop steps presses the box:
// both sink together and the menu opens.
unittest {
  import yguilib.controls.combobox : ComboBoxBuilder, ComboBoxModel,
    ComboBoxWidgetView, comboBoxWidgetViewName, registerComboBox;
  import yguilib.controls.ui_layers : createPopupMenuLayer;
  import yguilib.model : ModelTracker;
import yguilib.settings : UiSettingsModel;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.widget_view : findWidgetView;

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();
  auto window = new Window(200, 100, "combobox_loop_test");
  window.create();
  scope (exit) window.destroy();
  scope (exit) {
    if (window.renderer !is null) {
      while (window.renderer.inTarget()) {
        window.renderer.endTarget();
      }
    }
  }
  auto ui = new UiSystemImpl(window);
  ui.pushController(registerComboBox(ui));
  auto root = WidgetBuilder.make(ui)
    .name("root").rect(RectF(0, 0, 200, 100)).build();
  window.rootWidget = root;
  createPopupMenuLayer(ui, root);
  auto model = new ComboBoxModel();
  model.items = [".mp4", ".webm"];
  auto tracker = ModelTracker!ComboBoxModel(model);
  ComboBoxBuilder b;
  auto box = b.name("box").tracker(tracker)
    .build(ui, root, RectF(10, 10, 90, 30));
  auto chevron = box.getChildren()[0];
  auto looks = ui.findWidgetSystem!StateLookSystem();
  ui.pipeline.updateAndRender(window);
  const float x = box.rect.x + chevron.rect.x + chevron.rect.width * 0.5f;
  assert(chevron.rect.x + chevron.rect.width < box.rect.width);
  auto menu = findWidgetView!ComboBoxWidgetView(ui, comboBoxWidgetViewName)
    .findMenu(box);

  /// Sends a primary button event at (`x`, 25) and runs the loop steps.
  void mouse(AppEvent.Kind kind) {
    ui.sendAppEvent(AppEvent.mouseEvent(
      kind, AppEvent.MouseData(0, x, 25, 0, 0, 0, 1)
    ));
    // Later steps hold the events that the earlier ones sent.
    foreach (_; 0 .. 3) {
      ui.stepForTest();
    }
  }
  void settle() {
    WidgetSystemContext ctx;
    ctx.host = ui;
    foreach (_; 0 .. 30) {
      looks.onFrame(ctx, FrameTime(0, 0.016f));
    }
    ui.pipeline.updateAndRender(window);
  }

  mouse(AppEvent.Kind.mouseButtonDown);
  settle();
  assert(box.contentOffset.y == 2.0f);
  assert(chevron.contentOffset.y == 2.0f);
  assert(!menu.isOpen());
  mouse(AppEvent.Kind.mouseButtonUp);
  settle();
  assert(box.contentOffset.y == 0.0f);
  assert(chevron.contentOffset.y == 0.0f);
  assert(menu.isOpen());
}

// External TabsModel edits reach the tab buttons and the linked switcher in one
// event loop step. So does TabbedPanel.selectTab in update() of a controller
// above the tab controller.
unittest {
  import yguilib.controls.tabbed_panel : TabbedPanel, TabbedPanelBuilder;
  import yguilib.controls.tabcontrol : registerTabControl, TabControlBuilder,
    TabControlWidgetView, tabControlWidgetViewName, TabsModel;
  import yguilib.model : ModelTracker;
import yguilib.settings : UiSettingsModel;
  import yguilib.render.render_types : RectF;
  import yguilib.style : tabActiveBg, TabbedPanelStyle, tabInactiveBg;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.switcher_comp : SwitcherModel;
  import yguilib.widgets.widget_view : findWidgetView;

  static final class SelectingController : DefaultController {
    Nullable!TabbedPanel panel;
    size_t wanted = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override Effects update() {
      panel.get.selectTab(wanted);
      return Effects();
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();
  auto window = new Window(400, 400, "tabs_loop_test");
  window.create();
  scope (exit) window.destroy();
  scope (exit) {
    if (window.renderer !is null) {
      while (window.renderer.inTarget()) {
        window.renderer.endTarget();
      }
    }
  }
  auto ui = new UiSystemImpl(window);
  ui.pushController(registerTabControl(ui));
  auto selecting = new SelectingController(ui);
  ui.pushController(selecting);
  auto root = WidgetBuilder.make(ui)
    .name("root").rect(RectF(0, 0, 400, 400)).build();
  window.rootWidget = root;

  auto tracker = ModelTracker!TabsModel(new TabsModel(["A", "B", "C"], 1));
  auto swTracker = ModelTracker!SwitcherModel(new SwitcherModel());
  TabControlBuilder tb;
  auto tabs = tb.modelTracker(tracker).switcherTracker(swTracker)
    .build(ui, root, RectF(0, 0, 400, 32));
  auto box = WidgetBuilder.make(ui)
    .parent(root)
    .name("box")
    .rect(RectF(0, 40, 400, 100))
    .switcher(swTracker)
    .build();
  Widget[] pages;
  foreach (name; ["p0", "p1", "p2"]) {
    pages ~= WidgetBuilder.make(ui).parent(box).name(name).build();
  }

  TabbedPanelBuilder pb;
  selecting.panel = pb.tabs(["X", "Y"])
    .build(ui, root, RectF(0, 200, 400, 150));

  auto view = findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName);
  bool isActiveOnly(Widget tabControl, size_t index) {
    const TabbedPanelStyle joined;
    const bool inPanel = tabControl is selecting.panel.get.tabControl;
    const activeBg = inPanel ? joined.contentBg : tabActiveBg;
    const inactiveBg = inPanel ? joined.joinedInactive.bg : tabInactiveBg;
    foreach (i, tab; view.tabsContainer(tabControl).getChildren()) {
      if (tab.components.background.color !=
          (i == index ? activeBg : inactiveBg)) {
        return false;
      }
    }
    return true;
  }
  /// The event loop steps without waiting for events.
  void step() {
    ui.stepForTest();
  }
  /// Delivers everything that earlier renders and syncs sent.
  void settle() {
    foreach (_; 0 .. 5) {
      step();
    }
  }

  ui.sendAppEvent(AppEvent.makeNoRepeatUpdate());
  step();
  assert(!pages[0].visible && pages[1].visible && !pages[2].visible);
  assert(isActiveOnly(tabs, 1));
  assert(isActiveOnly(selecting.panel.get.tabControl, 0));

  settle();
  auto edit = tracker.edit();
  edit.activeTab = 2;
  tracker.commit(edit);
  ui.sendAppEvent(AppEvent.makeNoRepeatUpdate());
  step();
  assert(!pages[0].visible && !pages[1].visible && pages[2].visible);
  assert(isActiveOnly(tabs, 2));

  settle();
  selecting.wanted = 1;
  ui.sendAppEvent(AppEvent.makeNoRepeatUpdate());
  step();
  assert(isActiveOnly(selecting.panel.get.tabControl, 1));

  // Tabs added past the viewport: the new active one is scrolled into view,
  // although its button does not exist yet when the views are synced.
  auto more = tracker.edit();
  more.tabNames = ["A", "B", "C", "D", "E", "F", "G"];
  more.activeTab = 6;
  tracker.commit(more);
  ui.sendAppEvent(AppEvent.makeNoRepeatUpdate());
  // Then the layout reports of the render and of the appearing arrows.
  settle();
  const viewport = view.scrollViewport(tabs);
  const tab = view.tabsContainer(tabs).getChildren()[6];
  const float offset = viewport.components.scrollableArea.offset.x;
  assert(offset > 0.0f);
  assert(tab.rect.x + tab.rect.width <=
    offset + viewport.rect.width + 0.5f);
}

// Verifies broadcast update() (requestUpdate(), Effects.update from one
// handleEvent, timer Effects), updateView() only for requesters, and the
// update() assert.
unittest {
  import core.exception : AssertError;
  import std.exception : assertThrown;

  final class TargetCtrl : DefaultController {
    int updateCalls = 0;
    int viewCalls = 0;
    EventId bothEv;

    this(UiSystem ui, EventId bothEv) {
      assert(ui !is null);
      super(ui);
      this.bothEv = bothEv;
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.user && ev.getUser().id == bothEv) {
        return HandleResult(Effects.withUpdate() | Effects.withView(), true);
      }
      return super.handleEvent(ev);
    }

    override Effects update() {
      updateCalls++;
      return Effects();
    }

    override void updateView() {
      viewCalls++;
    }
  }

  // 1. requestUpdate() from one controller updates all active controllers
  //    once per step.
  {
    auto ui = new UiSystemImpl(null);
    const ev = ui.getEvents().register("test.effects.both");
    auto cA = new TargetCtrl(ui, ev);
    auto cB = new TargetCtrl(ui, ev);
    ui.pushController(cA);
    ui.pushController(cB);

    cA.requestUpdate();
    assert(ui.runEventLoopStep());
    assert(cA.updateCalls == 1);
    assert(cB.updateCalls == 1);

    // Duplicate requests in one step still run update() once.
    cA.requestUpdate();
    cB.requestUpdate();
    assert(ui.runEventLoopStep());
    assert(cA.updateCalls == 2);
    assert(cB.updateCalls == 2);

    // 2. Effects.update + view from one handleEvent broadcasts update() but
    //    calls updateView() only on the controller that requested view.
    ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(ev)));
    assert(ui.runEventLoopStep());
    assert(cA.updateCalls == 3);
    assert(cA.viewCalls == 0);
    assert(cB.updateCalls == 3);
    assert(cB.viewCalls == 1);
  }

  // 3. Timer Effects: withUpdate broadcasts update() next step, withView runs
  //    updateView, withQuit exits the loop.
  {
    import yguilib.timers : invalidTimerId;

    final class TimerEffectsCtrl : DefaultController {
      int step = 0;
      int updateCalls = 0;
      int viewCalls = 0;
      TimerId tid = invalidTimerId;

      this(UiSystem ui) {
        assert(ui !is null);
        super(ui);
      }

      override void onPush() {
        tid = startTimer(10, TimerMode.repeat);
      }

      override Effects onTimer(TimerId id, float dt) {
        if (id != tid) {
          return Effects();
        }
        step++;
        if (step == 1) {
          return Effects.withUpdate() | Effects.withView();
        }
        stopTimer(tid);
        return Effects.withQuit();
      }

      override Effects update() {
        updateCalls++;
        return Effects();
      }

      override void updateView() {
        viewCalls++;
      }
    }

    auto ui = new UiSystemImpl(null);
    long fakeNowNs = 1_000_000_000L;
    ui.timerClock(() => fakeNowNs);
    auto tc = new TimerEffectsCtrl(ui);
    auto other = new TargetCtrl(ui, EventId.init);
    ui.pushController(other);
    ui.pushController(tc);

    fakeNowNs += 10_000_000L;
    assert(ui.runEventLoopStep());
    assert(tc.step == 1);
    assert(tc.updateCalls == 1);
    assert(other.updateCalls == 1);
    assert(tc.viewCalls == 1);
    assert(other.viewCalls == 0);

    // Next step fires the timer again, which returns Effects.withQuit().
    fakeNowNs += 10_000_000L;
    assert(!ui.runEventLoopStep());
    assert(tc.step == 2);
  }

  // 4. Controller.update() returning Effects.withUpdate() asserts.
  {
    final class BadUpdateCtrl : DefaultController {
      this(UiSystem ui) {
        assert(ui !is null);
        super(ui);
      }

      override Effects update() {
        return Effects.withUpdate();
      }
    }

    auto ui = new UiSystemImpl(null);
    auto bad = new BadUpdateCtrl(ui);
    ui.pushController(bad);
    bad.requestUpdate();
    assertThrown!AssertError(ui.runEventLoopStep());
  }
}

// Composite controls (ScrollableTextBox, Scrollbar, TabControl, VirtList,
// TextInput) function inside a modal dialog via widget systems and view
// events, and remain blocked behind it.
unittest {
  import yguilib.controls.dialog : DialogCardBuilder, closeDialog, showDialog;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox,
    ScrollableTextBoxBuilder, ScrollableTextBoxModel;
  import yguilib.controls.scrollbars : registerScrollbars, ScrollbarBuilder,
    ScrollbarModel, ScrollbarWidgetView, scrollbarWidgetViewName;
  import yguilib.controls.tabcontrol : registerTabControl, TabControlBuilder,
    TabsModel, TabControlWidgetView, tabControlWidgetViewName;
  import yguilib.widgets.test_fixture : calcAbsRect;
  import yguilib.controls.text_input : registerTextInput, TextInputBuilder;
  import yguilib.controls.ui_layers : createDialogLayer;
  import yguilib.controls.virtlist : registerVirtList, VirtListBuilder,
    VirtListModel;
  import yguilib.model : ModelTracker;
import yguilib.settings : UiSettingsModel;
  import yguilib.render.render_types : PointF, RectF;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.layout_comp : FlexDirection;
  import yguilib.widgets.text_edit_comp : TextEditModel;
  import yguilib.widgets.virtlist_comp : VirtListProvider;

  final class ModalRowProvider : VirtListProvider {
    UiSystem ui;

    this(UiSystem ui) {
      assert(ui !is null);
      this.ui = ui;
    }

    override Widget createWidget(Widget parent) {
      return WidgetBuilder.make(ui)
        .parent(parent)
        .name("modalRow")
        .rect(RectF(0, 0, 180, 30))
        .fixedSize(180, 30)
        .build();
    }

    override void updateWidgetAt(Widget w, size_t index) {
    }

    override void onWidgetRecycled(Widget w) {
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto window = new Window(800, 600, "modal_controls_test");
  window.create();
  scope (exit) window.destroy();
  scope (exit) {
    if (window.renderer !is null) {
      while (window.renderer.inTarget()) {
        window.renderer.endTarget();
      }
    }
  }

  auto ui = new UiSystemImpl(window);
  auto stbCtrl = registerScrollableTextBox(ui);
  auto sbCtrl = registerScrollbars(ui);
  auto tabCtrl = registerTabControl(ui);
  auto vlCtrl = registerVirtList(ui);
  auto tiCtrl = registerTextInput(ui);
  ui.pushController(stbCtrl);
  ui.pushController(sbCtrl);
  ui.pushController(tabCtrl);
  ui.pushController(vlCtrl);
  ui.pushController(tiCtrl);

  auto root = WidgetBuilder.make(ui)
    .name("modalRoot")
    .rect(RectF(0, 0, 800, 600))
    .build();
  window.rootWidget = root;
  auto content = WidgetBuilder.make(ui)
    .name("content")
    .parent(root)
    .rect(RectF(0, 0, 800, 600))
    .build();
  auto dialogLayer = createDialogLayer(ui, root);
  DialogCardBuilder cardB;
  auto card = cardB.name("modalCard")
    .size(380.0f, 560.0f)
    .build(ui, dialogLayer);
  card.rect = RectF(400, 20, 380, 560);

  string longText;
  foreach (i; 0 .. 30) {
    longText ~= "line\n";
  }

  // Behind-dialog controls (left half: x = 10..350).
  auto behindStbModel = new ScrollableTextBoxModel();
  behindStbModel.text = longText;
  auto behindStbTracker = ModelTracker!ScrollableTextBoxModel(behindStbModel);
  ScrollableTextBoxBuilder bStbB;
  auto behindStb = bStbB.name("behindStb")
    .modelTracker(behindStbTracker)
    .build(ui, content, RectF(10, 10, 200, 80));

  auto behindSbModel = new ScrollbarModel()
    .withRange(0, 100).withValue(0).withVisibleSize(20).withStepSize(10);
  auto behindSbTracker = ModelTracker!ScrollbarModel(behindSbModel);
  ScrollbarBuilder bSbB;
  auto behindSb = bSbB.name("behindSb")
    .modelTracker(behindSbTracker)
    .direction(FlexDirection.row)
    .build(ui, content, RectF(10, 100, 200, 24));

  auto behindTabsModel = new TabsModel(["A", "B"], 0);
  auto behindTabsTracker = ModelTracker!TabsModel(behindTabsModel);
  TabControlBuilder bTabB;
  auto behindTabs = bTabB.name("behindTabs")
    .modelTracker(behindTabsTracker)
    .buttonSize(90.0f, 28.0f)
    .build(ui, content, RectF(10, 134, 240, 32));

  auto behindVlModel = VirtListModel.withCount(40);
  auto behindVlTracker = ModelTracker!VirtListModel(behindVlModel);
  VirtListBuilder bVlB;
  auto behindVl = bVlB.name("behindVl")
    .modelTracker(behindVlTracker)
    .provider(new ModalRowProvider(ui))
    .direction(FlexDirection.column)
    .defaultItemSize(30.0f)
    .build(ui, content, RectF(10, 176, 200, 100));

  auto behindTiModel = new TextEditModel();
  behindTiModel.text = "behind";
  auto behindTiTracker = ModelTracker!TextEditModel(behindTiModel);
  TextInputBuilder bTiB;
  auto behindTi = bTiB.name("behindTi")
    .tracker(behindTiTracker)
    .build(ui, content, RectF(10, 286, 200, 28));

  // Inside-dialog controls (inside card at x >= 400).
  auto modalStbModel = new ScrollableTextBoxModel();
  modalStbModel.text = longText;
  auto modalStbTracker = ModelTracker!ScrollableTextBoxModel(modalStbModel);
  ScrollableTextBoxBuilder mStbB;
  auto modalStb = mStbB.name("modalStb")
    .modelTracker(modalStbTracker)
    .build(ui, card, RectF(0, 0, 200, 80));

  auto modalSbModel = new ScrollbarModel()
    .withRange(0, 100).withValue(0).withVisibleSize(20).withStepSize(10);
  auto modalSbTracker = ModelTracker!ScrollbarModel(modalSbModel);
  ScrollbarBuilder mSbB;
  auto modalSb = mSbB.name("modalSb")
    .modelTracker(modalSbTracker)
    .direction(FlexDirection.row)
    .build(ui, card, RectF(0, 0, 200, 24));

  auto modalTabsModel = new TabsModel(["A", "B"], 0);
  auto modalTabsTracker = ModelTracker!TabsModel(modalTabsModel);
  TabControlBuilder mTabB;
  auto modalTabs = mTabB.name("modalTabs")
    .modelTracker(modalTabsTracker)
    .buttonSize(90.0f, 28.0f)
    .build(ui, card, RectF(0, 0, 240, 32));

  auto modalVlModel = VirtListModel.withCount(40);
  auto modalVlTracker = ModelTracker!VirtListModel(modalVlModel);
  VirtListBuilder mVlB;
  auto modalVl = mVlB.name("modalVl")
    .modelTracker(modalVlTracker)
    .provider(new ModalRowProvider(ui))
    .direction(FlexDirection.column)
    .defaultItemSize(30.0f)
    .build(ui, card, RectF(0, 0, 200, 100));

  auto modalTiModel = new TextEditModel();
  modalTiModel.text = "modal";
  auto modalTiTracker = ModelTracker!TextEditModel(modalTiModel);
  TextInputBuilder mTiB;
  auto modalTi = mTiB.name("modalTi")
    .tracker(modalTiTracker)
    .build(ui, card, RectF(0, 0, 200, 28));

  void step() {
    ui.pipeline.updateAndRender(window);
    for (auto next = ui.nextAppEvent(); !next.isNull;
        next = ui.nextAppEvent()) {
      ui.dispatchForTest(next.get());
    }
    ui.pipeline.updateAndRender(window);
    for (auto next = ui.nextAppEvent(); !next.isNull;
        next = ui.nextAppEvent()) {
      ui.dispatchForTest(next.get());
    }
  }

  void sendEv(AppEvent ev) {
    ui.dispatchForTest(ev);
    step();
  }

  PointF centerOf(const Widget w) {
    const RectF r = calcAbsRect(w);
    return PointF(r.x + r.width * 0.5f, r.y + r.height * 0.5f);
  }

  void clickAt(PointF p) {
    sendEv(AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(0, p.x, p.y, 0, 0, 0, 0, false, 0)
    ));
    sendEv(AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(0, p.x, p.y, 1, 0, 0, 1, true, 1)
    ));
    sendEv(AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonUp,
      AppEvent.MouseData(0, p.x, p.y, 0, 0, 0, 1, false, 1)
    ));
  }

  void wheelAt(PointF p) {
    sendEv(AppEvent.wheelEvent(
      AppEvent.WheelData(0, 0.0f, -4.0f, p.x, p.y, 1, 0, -4)
    ));
  }

  showDialog(ui, card);
  step();
  assert(ui.hasBlockingInputContext());

  auto sbView = cast(ScrollbarWidgetView)
    ui.getWidgetViews().findByName(scrollbarWidgetViewName);
  auto tabView = cast(TabControlWidgetView)
    ui.getWidgetViews().findByName(tabControlWidgetViewName);
  assert(sbView !is null && tabView !is null);

  // 1. Behind-dialog controls remain blocked.
  wheelAt(centerOf(behindStb));
  assert(behindStbModel.scrollOffsetY == 0.0f);
  ui.focusWidget(behindStb);
  sendEv(keyDownEvent(Keycode.j, Scancode.j, 0));
  assert(behindStbModel.scrollOffsetY == 0.0f);

  clickAt(centerOf(sbView.incButton(behindSb)));
  assert(behindSbModel.value == 0);

  clickAt(centerOf(tabView.tabsContainer(behindTabs).getChildren()[1]));
  assert(behindTabsModel.activeTab == 0);

  wheelAt(centerOf(behindVl));
  assert(behindVlModel.firstVisibleIndex == 0);

  clickAt(centerOf(behindTi));
  assert(ui.getFocusedWidget() !is behindTi);
  sendEv(keyDownEvent(Keycode.x, Scancode.x, 0));
  sendEv(
    AppEvent.textEvent(AppEvent.Kind.textInput, AppEvent.TextData(1, "x"))
  );
  assert(!behindTi.components.textEdit.isEditing());
  assert(behindTi.components.textEdit.getDisplayText() == "behind");

  // 2. Inside-dialog controls all function via widget systems + view events.
  wheelAt(centerOf(modalStb));
  assert(modalStbModel.scrollOffsetY > 0.0f);
  const float afterWheel = modalStbModel.scrollOffsetY;
  ui.focusWidget(modalStb);
  sendEv(keyDownEvent(Keycode.j, Scancode.j, 0));
  assert(modalStbModel.scrollOffsetY > afterWheel);

  clickAt(centerOf(sbView.incButton(modalSb)));
  assert(modalSbModel.value > 0);

  clickAt(centerOf(tabView.tabsContainer(modalTabs).getChildren()[1]));
  assert(modalTabsModel.activeTab == 1);

  wheelAt(centerOf(modalVl));
  assert(modalVlModel.firstVisibleIndex > 0);

  clickAt(centerOf(modalTi));
  assert(ui.getFocusedWidget() is modalTi);
  sendEv(keyDownEvent(Keycode.x, Scancode.x, 0));
  sendEv(
    AppEvent.textEvent(AppEvent.Kind.textInput, AppEvent.TextData(1, "x"))
  );
  import std.algorithm.searching : canFind;

  assert(modalTi.components.textEdit.isEditing());
  assert(modalTi.components.textEdit.getDisplayText().canFind("x"));

  closeDialog(ui, card);
  assert(!ui.hasBlockingInputContext());
}

// Persistent viewport capture lifecycle: InputMode, view events, focus
// restore, Esc/F6/Tab, and auto-leave triggers (windowFocusLost, release,
// hide/disable, showDialog).
unittest {
  import yguilib.commands.registry : CommandDef, CommandInfo, CommandPhase,
    KeyBinding;
  import yguilib.controls.dialog : DialogCardBuilder, closeDialog, showDialog;
  import yguilib.controls.ui_layers : createDialogLayer;
  import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.system : WidgetSystemContext;

  struct CapCmds {
    CommandDef tab;
  }

  auto ui = new UiSystemImpl(null);
  auto root = WidgetBuilder.make(ui)
    .name("root")
    .bounds(0, 0, 400, 300)
    .build();

  const capEnterEv = ui.getEvents().register("test.vp.enter");
  const capLeaveEv = ui.getEvents().register("test.vp.leave");
  const vpMoveEv = ui.getEvents().register("test.vp.move");
  immutable CommandInfo[] capInfos = [CommandInfo("tab", "Tab")];
  const cmds = ui.getCommands().registerSet!CapCmds("test.vp", capInfos);
  KeyBinding tabBind;
  tabBind.chord = KeyChord(Keycode.tab, Scancode.tab, Keymod.none);
  tabBind.context = capturedInputContext;
  tabBind.command = cmds.tab.id;
  tabBind.release = true;
  ui.getCommands().bindKey(tabBind);

  auto g1 = WidgetBuilder.make(ui)
    .parent(root)
    .name("group1")
    .bounds(0, 0, 200, 200)
    .focusRoot(true)
    .focusSkip(true)
    .build();
  auto vp = WidgetBuilder.make(ui)
    .parent(g1)
    .name("viewport")
    .bounds(10, 10, 180, 180)
    .focus(false)
    .viewportCapture("", true)
    .onViewportCapture(capEnterEv, capLeaveEv)
    .onMouseMove(vpMoveEv)
    .build();

  auto g2 = WidgetBuilder.make(ui)
    .parent(root)
    .name("group2")
    .bounds(200, 0, 200, 200)
    .focusRoot(true)
    .focusSkip(true)
    .build();
  auto otherBtn = WidgetBuilder.make(ui)
    .parent(g2)
    .name("otherBtn")
    .bounds(10, 10, 80, 30)
    .focus(false)
    .build();

  auto vpNoFocus = WidgetBuilder.make(ui)
    .parent(root)
    .name("vpNoFocus")
    .bounds(210, 60, 100, 100)
    .viewportCapture("customCtx", false)
    .build();

  auto dialogLayer = createDialogLayer(ui, root);
  DialogCardBuilder dcb;
  auto card = dcb.name("capCard")
    .build(ui, dialogLayer);

  ui.takeQueuedForTest();

  // 1. Enter/leave lifecycle, InputMode, focus clear/restore, view events.
  ui.focusWidget(otherBtn);
  assert(ui.getInputMode() == InputMode.widgetFocus);
  ui.enterCapturedMode(vp);
  assert(ui.getCapturedWidget() is vp);
  assert(ui.getInputMode() == InputMode.capturedViewport);
  assert(ui.hasInputContext(capturedInputContext));
  assert(ui.hasBlockingInputContext());
  assert(ui.getFocusedWidget() is null);
  assert(ui.inputSystem.isCursorLocked());
  auto evs = ui.takeQueuedForTest();
  assert(evs.length == 1 && evs[0].getView().id == capEnterEv);

  // Idempotent re-enter is a no-op.
  ui.enterCapturedMode(vp);
  assert(ui.takeQueuedForTest().length == 0);

  // Tab passes through FocusSystem to CommandKeySystem in "captured".
  ui.dispatchForTest(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.tab, Scancode.tab, Keymod.none, false)
  ));
  evs = ui.takeQueuedForTest();
  assert(evs.length == 0);

  // Esc leaves capture, releases held Tab binding, restores focus to vp,
  // and posts captureLeft.
  ui.dispatchForTest(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, Keymod.none, false)
  ));
  assert(ui.getCapturedWidget() is null);
  assert(!ui.hasInputContext(capturedInputContext));
  assert(ui.getFocusedWidget() is vp);
  assert(ui.getFocusVisible());
  assert(ui.getInputMode() == InputMode.widgetFocus);
  assert(!ui.inputSystem.isCursorLocked());
  evs = ui.takeQueuedForTest();
  bool sawRelease = false;
  bool sawLeft = false;
  foreach (ev; evs) {
    if (cmds.tab.matches(ev) &&
        cmds.tab.payload(ev).phase == CommandPhase.release) {
      sawRelease = true;
    }
    if (ev.getKind() == AppEvent.Kind.view &&
        ev.getView().id == capLeaveEv) {
      sawLeft = true;
    }
  }
  assert(sawRelease);
  assert(sawLeft);

  // 2. F6 leaves capture and moves focus to the next group (otherBtn).
  ui.enterCapturedMode(vp);
  ui.takeQueuedForTest();
  ui.dispatchForTest(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.f6, Scancode.f6, Keymod.none, false)
  ));
  assert(ui.getCapturedWidget() is null);
  assert(ui.getFocusedWidget() is otherBtn);
  assert(ui.getFocusVisible());
  ui.takeQueuedForTest();

  // 3. Non-focusable viewport with custom context restores pre-capture focus.
  ui.enterCapturedMode(vpNoFocus);
  assert(ui.getCapturedWidget() is vpNoFocus);
  assert(ui.getInputMode() == InputMode.capturedViewport);
  assert(ui.hasInputContext("customCtx"));
  ui.leaveCapturedMode();
  assert(ui.getCapturedWidget() is null);
  assert(!ui.hasInputContext("customCtx"));
  assert(ui.getFocusedWidget() is otherBtn);

  // 4. Auto-leave on windowFocusLost.
  ui.enterCapturedMode(vp);
  ui.takeQueuedForTest();
  ui.dispatchForTest(AppEvent.windowEvent(
    AppEvent.Kind.windowFocusLost,
    AppEvent.WindowData(1, 400, 300)
  ));
  assert(ui.getCapturedWidget() is null);
  ui.takeQueuedForTest();

  // 5. Auto-leave on showDialog (and cannot enter while dialog is open).
  ui.enterCapturedMode(vp);
  ui.takeQueuedForTest();
  showDialog(ui, card);
  assert(ui.getCapturedWidget() is null);
  assert(ui.getInputMode() == InputMode.modalDialog);
  ui.enterCapturedMode(vp);
  assert(ui.getCapturedWidget() is null);
  closeDialog(ui, card);

  // 6. Auto-leave on hide/disable via preLayout / postLayout.
  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.root = root;

  ui.enterCapturedMode(vp);
  assert(ui.getCapturedWidget() is vp);
  vp.visible = false;
  vp.update(WidgetUpdateScope.layout);
  ui.inputSystem.postLayout(ctx);
  assert(ui.getCapturedWidget() is null);
  vp.visible = true;
  vp.update(WidgetUpdateScope.layout);

  ui.enterCapturedMode(vp);
  assert(ui.getCapturedWidget() is vp);
  vp.inputEnabled = false;
  vp.update(WidgetUpdateScope.visuals);
  ui.inputSystem.preLayout(ctx);
  assert(ui.getCapturedWidget() is null);
  vp.inputEnabled = true;

  // 7. Auto-leave on widget release.
  ui.enterCapturedMode(vp);
  assert(ui.getCapturedWidget() is vp);
  ui.releaseWidget(vp);
  assert(ui.getCapturedWidget() is null);
  assert(!ui.hasInputContext(capturedInputContext));
  assert(!ui.inputSystem.isCursorLocked());
}

// A change without Widget.update is reported on a loop step that renders
// nothing, once; the marked change is not reported.
unittest {
  import core.exception : AssertError;
  import std.exception : assertThrown;
  import yguilib.widgets.widget : WidgetUpdateScope;

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto window = new Window(100, 100, "missed_update_test");
  window.create();
  scope (exit) window.destroy();

  auto ui = new UiSystemImpl(window);
  auto root = ui.makeWidget();
  root.name = "root";
  root.rect = RectF(0, 0, 100, 100);
  window.rootWidget = root;

  void step() {
    ui.presentForTest();
  }
  step();
  assert(!root.isTreeDirty());

  root.inputEnabled = false;
  assertThrown!AssertError(step());
  step();

  root.inputEnabled = true;
  root.update(WidgetUpdateScope.visuals);
  step();
  assert(!root.isTreeDirty());
}

// Same-step Effects.update from onTimer: both controllers update and render
// in a single step with one pipeline render pass.
unittest {
  import yguilib.timers : invalidTimerId;
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;

  static final class RenderSpySystem : WidgetSystem {
    int renders = 0;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.render;
    }

    override void render(ref WidgetSystemContext ctx) {
      renders++;
    }
  }

  static final class TimerUpdaterCtrl : DefaultController {
    TimerId tid = invalidTimerId;
    int updateCalls = 0;
    int viewCalls = 0;
    Widget root;

    this(UiSystem ui, Widget root) {
      super(ui);
      this.root = root;
    }

    override void onPush() {
      tid = startTimer(10, TimerMode.oneShot);
    }

    override Effects onTimer(TimerId id, float dt) {
      if (id == tid) {
        return Effects.withUpdate();
      }
      return Effects();
    }

    override Effects update() {
      updateCalls++;
      return Effects.withView();
    }

    override void updateView() {
      viewCalls++;
      root.update(WidgetUpdateScope.visuals);
    }
  }

  static final class FollowerCtrl : DefaultController {
    int updateCalls = 0;
    int viewCalls = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override Effects update() {
      updateCalls++;
      return Effects.withView();
    }

    override void updateView() {
      viewCalls++;
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();
  auto window = new Window(100, 100, "timer_same_step_test");
  window.create();
  scope (exit) window.destroy();

  auto ui = new UiSystemImpl(window);
  long fakeNowNs = 1_000_000_000L;
  ui.timerClock(() => fakeNowNs);
  auto root = ui.makeWidget();
  window.rootWidget = root;
  auto spy = new RenderSpySystem();
  ui.registerWidgetSystem(spy);
  auto follower = new FollowerCtrl(ui);
  auto timerCtrl = new TimerUpdaterCtrl(ui, root);
  ui.pushController(follower);
  ui.pushController(timerCtrl);

  ui.pipeline.updateAndRender(window);
  spy.renders = 0;

  fakeNowNs += 10_000_000L;
  assert(ui.stepForTest());
  assert(timerCtrl.updateCalls == 1);
  assert(follower.updateCalls == 1);
  assert(timerCtrl.viewCalls == 1);
  assert(follower.viewCalls == 1);
  assert(spy.renders == 1);
}

// Same-step Effects.update from onFrame runs Controller.update() and
// downstream updateView() in the same step.
unittest {
  import yguilib.timers : displayFps;

  static final class FrameUpdaterCtrl : DefaultController {
    int frameCalls = 0;
    int updateCalls = 0;
    int viewCalls = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override Effects onFrame(in FrameTime time) {
      frameCalls++;
      return Effects.withUpdate();
    }

    override Effects update() {
      updateCalls++;
      return Effects.withView();
    }

    override void updateView() {
      viewCalls++;
    }
  }

  static final class DownstreamCtrl : DefaultController {
    int updateCalls = 0;
    int viewCalls = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override Effects update() {
      updateCalls++;
      return Effects.withView();
    }

    override void updateView() {
      viewCalls++;
    }
  }

  auto ui = new UiSystemImpl(null);
  long fakeNowNs = 1_000_000_000L;
  ui.timerClock(() => fakeNowNs);
  auto down = new DownstreamCtrl(ui);
  auto fc = new FrameUpdaterCtrl(ui);
  ui.pushController(down);
  ui.pushController(fc);

  ui.requestControllerFrame(fc, displayFps);
  fakeNowNs += 20_000_000L;
  assert(ui.stepForTest());
  assert(fc.frameCalls == 1);
  assert(fc.updateCalls == 1);
  assert(down.updateCalls == 1);
  assert(fc.viewCalls == 1);
  assert(down.viewCalls == 1);
}

// Uniform quit: Effects.withQuit() from update() stops older controllers,
// skips pipeline update phase, skips due timers/frames, and skips updateView().
unittest {
  import yguilib.timers : displayFps, invalidTimerId;
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;

  static final class UpdateSpySystem : WidgetSystem {
    int updates = 0;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.update;
    }

    override void update(ref WidgetSystemContext ctx) {
      updates++;
    }
  }

  static final class QuitInUpdateCtrl : DefaultController {
    int viewCalls = 0;
    int timerCalls = 0;
    int frameCalls = 0;
    TimerId tid = invalidTimerId;

    this(UiSystem ui) {
      super(ui);
    }

    override void onPush() {
      tid = startTimer(10, TimerMode.oneShot);
    }

    override Effects update() {
      return Effects.withView() | Effects.withQuit();
    }

    override Effects onTimer(TimerId id, float dt) {
      timerCalls++;
      return Effects();
    }

    override Effects onFrame(in FrameTime time) {
      frameCalls++;
      return Effects();
    }

    override void updateView() {
      viewCalls++;
    }
  }

  static final class OlderCtrl : DefaultController {
    int updateCalls = 0;
    int viewCalls = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override Effects update() {
      updateCalls++;
      return Effects.withView();
    }

    override void updateView() {
      viewCalls++;
    }
  }

  auto ui = new UiSystemImpl(null);
  long fakeNowNs = 1_000_000_000L;
  ui.timerClock(() => fakeNowNs);
  auto spy = new UpdateSpySystem();
  ui.registerWidgetSystem(spy);
  auto older = new OlderCtrl(ui);
  auto quitter = new QuitInUpdateCtrl(ui);
  ui.pushController(older);
  ui.pushController(quitter);

  ui.requestControllerFrame(quitter, displayFps);
  quitter.requestUpdate();
  fakeNowNs += 20_000_000L;
  assert(!ui.stepForTest());
  assert(older.updateCalls == 0);
  assert(spy.updates == 0);
  assert(quitter.timerCalls == 0);
  assert(quitter.frameCalls == 0);
  assert(quitter.viewCalls == 0);
  assert(older.viewCalls == 0);
}

// Uniform quit: Effects.withQuit() from onTimer() stops remaining due timers
// and skips due onFrame() callbacks and updateView().
unittest {
  import yguilib.timers : displayFps, invalidTimerId;

  static final class TimerQuitCtrl : DefaultController {
    TimerId t1 = invalidTimerId;
    TimerId t2 = invalidTimerId;
    int timerCalls = 0;
    int frameCalls = 0;
    int viewCalls = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override void onPush() {
      t1 = startTimer(10, TimerMode.oneShot);
      t2 = startTimer(10, TimerMode.oneShot);
    }

    override Effects onTimer(TimerId id, float dt) {
      timerCalls++;
      return Effects.withView() | Effects.withQuit();
    }

    override Effects onFrame(in FrameTime time) {
      frameCalls++;
      return Effects();
    }

    override void updateView() {
      viewCalls++;
    }
  }

  auto ui = new UiSystemImpl(null);
  long fakeNowNs = 1_000_000_000L;
  ui.timerClock(() => fakeNowNs);
  auto tc = new TimerQuitCtrl(ui);
  ui.pushController(tc);
  ui.requestControllerFrame(tc, displayFps);

  fakeNowNs += 20_000_000L;
  assert(!ui.stepForTest());
  assert(tc.timerCalls == 1);
  assert(tc.frameCalls == 0);
  assert(tc.viewCalls == 0);
}

// Uniform quit: Effects.withQuit() from onFrame() stops remaining due
// onFrame() callbacks and skips updateView().
unittest {
  import yguilib.timers : displayFps;

  static final class FrameQuitCtrl : DefaultController {
    int* sharedCalls;
    int viewCalls = 0;

    this(UiSystem ui, int* sharedCalls) {
      super(ui);
      this.sharedCalls = sharedCalls;
    }

    override Effects onFrame(in FrameTime time) {
      (*sharedCalls)++;
      return Effects.withView() | Effects.withQuit();
    }

    override void updateView() {
      viewCalls++;
    }
  }

  auto ui = new UiSystemImpl(null);
  long fakeNowNs = 1_000_000_000L;
  ui.timerClock(() => fakeNowNs);
  int calls = 0;
  auto c1 = new FrameQuitCtrl(ui, &calls);
  auto c2 = new FrameQuitCtrl(ui, &calls);
  ui.pushController(c1);
  ui.pushController(c2);
  ui.requestControllerFrame(c1, displayFps);
  ui.requestControllerFrame(c2, displayFps);

  fakeNowNs += 20_000_000L;
  assert(!ui.stepForTest());
  assert(calls == 1);
  assert(c1.viewCalls == 0);
  assert(c2.viewCalls == 0);
}

// Hover and press wake StateLookSystem via requestSystemUpdate() without
// calling update() or updateView() on active controllers.
unittest {
  import yguilib.controls.button : ButtonBuilder;
  import yguilib.controls.checkbox_view : registerCheckbox;
  import yguilib.controls.options : ActivationOptions;
  import yguilib.render.render_types : ColorF, RectF;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.widget_view : WidgetViewControllerBase;

  static final class CountingCtrl : DefaultController {
    int updateCalls = 0;
    int viewCalls = 0;

    this(UiSystem ui) {
      assert(ui !is null);
      super(ui);
    }

    override Effects update() {
      updateCalls++;
      return Effects();
    }

    override void updateView() {
      viewCalls++;
    }
  }

  static final class CountingViewCtrl : WidgetViewControllerBase {
    int updateCalls = 0;
    int viewCalls = 0;

    this(UiSystem ui) {
      assert(ui !is null);
      super(ui);
    }

    override Effects update() {
      updateCalls++;
      return Effects();
    }

    override void updateView() {
      viewCalls++;
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();
  auto window = new Window(200, 100, "hover_isolation_test");
  window.create();
  scope (exit) window.destroy();
  auto ui = new UiSystemImpl(window);
  registerCheckbox(ui);
  auto root = WidgetBuilder.make(ui)
    .name("root").rect(RectF(0, 0, 200, 100)).build();
  window.rootWidget = root;
  const clicked = ui.getEvents().register("test.hover.iso.clicked");
  ButtonBuilder hb;
  hb.activation(ActivationOptions.fromAction(clicked))
    .hoverColors(ColorF(1, 0, 0, 1), ColorF(1, 1, 0, 1))
    .build(ui, root, RectF(10, 10, 80, 30));
  auto looks = ui.findWidgetSystem!StateLookSystem();
  ui.pipeline.updateAndRender(window);

  auto ctrl = new CountingCtrl(ui);
  auto viewCtrl = new CountingViewCtrl(ui);
  ui.pushController(ctrl);
  ui.pushController(viewCtrl);

  ui.sendAppEvent(AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion, AppEvent.MouseData(0, 20, 20, 0, 0, 0, 0)
  ));
  assert(ui.stepForTest());
  assert(looks.isAnyAnimating());
  assert(ctrl.updateCalls == 0 && ctrl.viewCalls == 0);
  assert(viewCtrl.updateCalls == 0 && viewCtrl.viewCalls == 0);

  ui.sendAppEvent(AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown, AppEvent.MouseData(0, 20, 20, 0, 0, 0, 1)
  ));
  assert(ui.stepForTest());
  assert(looks.isAnyAnimating());
  assert(ctrl.updateCalls == 0 && ctrl.viewCalls == 0);
  assert(viewCtrl.updateCalls == 0 && viewCtrl.viewCalls == 0);
}

// requestSystemUpdate() idle/wake contract: idle wait timeout is -1,
// becomes 0 when requested, runs SystemPhase.update once without waking
// controllers, then returns to -1.
unittest {
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;

  static final class UpdateCountSystem : WidgetSystem {
    int calls = 0;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.update;
    }

    override void update(ref WidgetSystemContext ctx) {
      calls++;
    }
  }

  static final class NoWakeCtrl : DefaultController {
    int updateCalls = 0;
    int viewCalls = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override Effects update() {
      updateCalls++;
      return Effects();
    }

    override void updateView() {
      viewCalls++;
    }
  }

  auto ui = new UiSystemImpl(null);
  auto sys = new UpdateCountSystem();
  ui.registerWidgetSystem(sys);
  auto ctrl = new NoWakeCtrl(ui);
  ui.pushController(ctrl);

  assert(ui.getNextWaitTimeoutMs() == -1);
  ui.requestSystemUpdate();
  assert(ui.getNextWaitTimeoutMs() == 0);
  assert(ui.hasPendingQueuedWork());

  assert(ui.runEventLoopStep());
  assert(sys.calls == 1);
  assert(ctrl.updateCalls == 0 && ctrl.viewCalls == 0);
  assert(ui.getNextWaitTimeoutMs() == -1);
  assert(!ui.hasPendingQueuedWork());
}
