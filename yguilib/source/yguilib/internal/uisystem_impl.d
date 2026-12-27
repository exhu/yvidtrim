module yguilib.internal.uisystem_impl;

package(yguilib):

import std.logger : warningf;
import std.typecons : Nullable;
import yguilib.internal.allochelpers : SmallBuffer;
import yguilib.clibs.sdl3;
import yguilib.commands.context : capturedInputContext, dialogInputContext,
  InputContext, InputContextStack, InputMode, InputStateModel;
import yguilib.commands.registry : CommandRegistry;
import yguilib.commands.internal.command_key_system : CommandKeySystem;
import yguilib.internal.event_loop : EventLoop;
import yguilib.internal.memstats : logMemStats;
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
import yguilib.model_store : ModelStore;
import yguilib.events.internal.message_bus : MessageBus;
import yguilib.object_registry : ObjectRegistry;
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
import yguilib.widgets.system : WidgetSystem;
import yguilib.window : SystemCursor, Window, WindowMetricsModel,
  WindowMetricsSnapshot;
import yguilib.internal.frame_clock : FrameClock;
import yguilib.internal.timer_service : TimerEntry, TimerService;

class UiSystemImpl : UiSystem {
  /// Constructs UiSystemImpl. Window w is allowed to be null in headless tests.
  this(Window w) {
    fModelStore = new ModelStore();
    fMainWindow = w;
    fTheme = makeThemeModel();
    fModelStore.registerSystem(fTheme);
    fSettings = new UiSettingsModel();
    fModelStore.registerSystem(fSettings);
    fInputState = new InputStateModel();
    fModelStore.registerSystem(fInputState);
    fWindowMetrics = new WindowMetricsModel();
    fModelStore.registerSystem(fWindowMetrics);
    // First: systems register their event sets in their constructors.
    fEvents = new EventRegistry();
    fModels = new ModelRegistry();
    fCommands = new CommandRegistry(fEvents, &sendAppEvent);
    fModelStore.registerSystem(fCommands.getStateModel());
    fModelStore.registerSystem(fCommands.getBindingsModel());
    fModelStore.watchSystemView(fTheme.getSlotId(), &onThemeModelChanged);
    fInputContexts = new InputContextStack();
    messageBus = MessageBus(this);
    pipeline = new WidgetSystemPipeline(this);
    focusSystem = new FocusSystem();
    focusSystem.onFocusChanged = &syncInputStateModel;
    inputSystem = new InputSystem(this);
    fCommandKeySystem = new CommandKeySystem(fCommands, fInputContexts);
    fWidgetViewControllers = new ObjectRegistry!WidgetViewController();
    fWidgetViews = new ObjectRegistry!WidgetView();
    fLoop = new EventLoop(this);
    // All invariant fields are now initialized before any onRegister(this).
    pipeline.registerSystem(focusSystem);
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
    pipeline.registerSystem(fCommandKeySystem);
    registerControlEvents(fEvents);
    registerControlModels(fModels);
    initSystemModels();
    applyClearColor();
  }

  invariant {
    assert(fModelStore !is null);
    assert(fTheme !is null);
    assert(fSettings !is null);
    assert(fInputState !is null);
    assert(fWindowMetrics !is null);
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
    assert(fLoop !is null);
  }

  override ThemeModel getTheme() {
    return fTheme;
  }

  override ModelStore getModelStore() {
    return fModelStore;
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

  override InputStateModel getInputState() {
    return fInputState;
  }

  override WindowMetricsModel getWindowMetrics() {
    return fWindowMetrics;
  }

  override void requestQuit() {
    fLoop.requestQuit();
  }

  override void pushInputContext(string name, bool blocksLower) {
    fInputContexts.push(name, blocksLower);
    fCommandKeySystem.releaseInactiveHeld();
    syncInputStateModel();
  }

  override bool popInputContext(string name) {
    const bool popped = fInputContexts.pop(name);
    if (popped) {
      fCommandKeySystem.releaseInactiveHeld();
      syncInputStateModel();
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
    return computeInputMode();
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
    syncInputStateModel();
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
    syncInputStateModel();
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
    fLoop.requestSystemUpdate();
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
    syncWindowMetricsModel();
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
    fModelStore.onSystemUnregistered(system);
  }

  override void pushController(Controller c) {
    controllers.push(c);
  }

  override void popController() {
    Controller active = controllers.activeOrNull();
    if (active !is null) {
      removeController(active);
    }
  }

  override bool removeController(Controller c) {
    assert(c !is null, "Controller must not be null");
    if (!controllers.contains(c)) {
      return false;
    }
    timerService.stopTimersForOwner(cast(Object) c);
    controllers.remove(c);
    frameClock.cancel(cast(Object) c);
    fModelStore.onControllerRemoved(c);
    return true;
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
    fModelStore.onWidgetReleased(w);
    foreach (ref layer; layerWidgets) {
      if (layer is w) {
        layer = null;
      }
    }

    // 3. Clear w's own fields and mark released
    w.release();
  }

  override void mainEventLoop() {
    fLoop.resetQuitRequested();
    if (yguilib_sdl3_init() != 0) {
      throw new Exception("Failed to initialize SDL3");
    }
    scope (exit) yguilib_sdl3_quit();

    // Declared before window/controller cleanup so disposeAll() runs last.
    scope (exit) fModelStore.disposeAll();

    // Models committed before the loop must show from the first frame.
    fLoop.flushInitialModels();
    if (fMainWindow !is null) {
      fMainWindow.create();
      syncWindowMetricsModel();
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
    fModelStore.bindMainThread();
    scope (exit) fModelStore.unbindMainThread();

    // Runs until quit (a controller's Effects.quit, or an unconsumed
    // windowClose/appQuit).
    while (fLoop.runStep()) {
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
  void syncInputStateModel() {
    if (fModelStore.isInPresentViews()) {
      return;
    }
    fInputState.sync(
      computeInputMode(),
      fInputContexts.getEntries(),
      fInputContexts.hasBlocking(),
      fCapturedWidget !is null,
      focusSystem.getFocusedWidget() !is null
    );
  }

  void syncWindowMetricsModel() {
    if (fModelStore.isInPresentViews()) {
      return;
    }
    if (fMainWindow !is null) {
      fWindowMetrics.sync(fMainWindow.getMetricsSnapshot());
    } else {
      fWindowMetrics.sync(WindowMetricsSnapshot(
        0, 0, 0, 0, 1.0f, 1.0f, 1.0f, fHeadlessFullscreen
      ));
    }
  }

  InputContextStack getInputContextStack() {
    return fInputContexts;
  }

  WidgetSystemPipeline getSystemPipeline() {
    return pipeline;
  }

  void timerClock(long delegate() clock) {
    timerService.setClock(clock);
  }

  const(Window) getMainWindowConst() const {
    return fMainWindow;
  }

  const(ModelStore) getModelStoreConst() const {
    return fModelStore;
  }

  int getNextWaitTimeoutMs() const {
    return fLoop.getNextWaitTimeoutMs();
  }

  /// Returns the top (newest) controller, or null when the stack is empty.
  Controller getActiveControllerOrNull() {
    return controllers.activeOrNull();
  }

  /// Returns true when `c` is currently in the controller list.
  bool hasController(in Controller c) const {
    return controllers.contains(c);
  }

  bool hasPendingQueuedWork() {
    return messageBus.hasPending() ||
      fLoop.hasPendingSystemUpdate() ||
      fModelStore.hasDirtySlots();
  }

  void applyClearColor() {
    if (fMainWindow !is null) {
      fMainWindow.setClearColor(
        getTheme().getPalette().colorFromRole(ColorRole.windowBg)
      );
    }
  }

  /**
   * Snapshots active controllers to a local stack buffer to avoid GC
   * allocations and protect against stack mutations during handleEvent.
   */
  void snapshotControllers(ref SmallBuffer!(Controller, 16) outBuf) {
    controllers.snapshot(outBuf);
  }

  bool prepareBusToWait() {
    return messageBus.prepareToWait();
  }

  Nullable!AppEvent nextAppEvent() {
    return messageBus.get();
  }

  bool hasDueTimers(long nowNs) {
    return timerService.hasDueTimers(nowNs);
  }

  long getNowNs() const {
    return timerService.getNowNs();
  }

  int nextTimerWaitTimeoutMs(long nowNs) const {
    return timerService.nextWaitTimeoutMs(nowNs);
  }

  void fireDueTimers(
    long nowNs,
    scope void delegate(TimerEntry, float) cb
  ) {
    timerService.fireDueTimers(nowNs, cb);
  }

  int nextFrameWaitTimeoutMs(long nowNs) const {
    return frameClock.nextWaitTimeoutMs(nowNs);
  }

  void setFrameRefreshHz(float hz) {
    frameClock.setRefreshHz(hz);
  }

  bool runDueFrames(
    long nowNs,
    scope void delegate(Object, in FrameTime) cb
  ) {
    return frameClock.runDueFrames(nowNs, cb);
  }

  void endFrameClock(bool vsynced) {
    frameClock.endFrame(vsynced);
  }

  version (unittest) {
    /**
     * Test-only helper: handles queued events with up to two non-blocking
     * loop steps (without waiting for SDL events). Compiled only under
     * `version (unittest)`; used by `runQueuedEvents`.
     */
    void runQueuedSteps()() {
      fLoop.runQueuedSteps();
    }

    /// Test helper: runs one complete loop step including wait and poll.
    bool runEventLoopStep() {
      return fLoop.runStep();
    }

    /// Test helper: runs one non-blocking loop step without waiting for SDL.
    bool stepForTest() {
      return fLoop.runStepWithoutWait();
    }

    /// Test helper: runs Phase 3 (updateView, renderIfNeeded).
    void presentForTest() {
      fLoop.presentOnly();
    }

    /// Test helper: dispatches `ev` through the capture, controller and
    /// bubble passes like the main loop does.
    void dispatchForTest(AppEvent ev) {
      fLoop.dispatchDiscreteEventForTest(ev);
    }

    /// Test helper: exposes `InputSystem` for internal integration tests.
    InputSystem getInputSystemForTest() {
      return inputSystem;
    }

    /// Test helper: exposes `EventLoop` for internal integration tests.
    EventLoop getEventLoopForTest() {
      return fLoop;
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
  void initSystemModels() {
    fInputState.setInitial(
      computeInputMode(),
      fInputContexts.getEntries(),
      fInputContexts.hasBlocking(),
      fCapturedWidget !is null,
      focusSystem.getFocusedWidget() !is null
    );
    if (fMainWindow !is null) {
      fWindowMetrics.setInitial(fMainWindow.getMetricsSnapshot());
    } else {
      fWindowMetrics.setInitial(WindowMetricsSnapshot(
        0, 0, 0, 0, 1.0f, 1.0f, 1.0f, fHeadlessFullscreen
      ));
    }
  }

  InputMode computeInputMode() {
    if (fInputContexts.has(dialogInputContext)) {
      return InputMode.modalDialog;
    }
    if (fCapturedWidget !is null ||
        fInputContexts.has(capturedInputContext)) {
      return InputMode.capturedViewport;
    }
    if (focusSystem.getFocusedWidget() !is null) {
      return InputMode.widgetFocus;
    }
    return InputMode.normal;
  }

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

  void onThemeModelChanged() {
    applyClearColor();
    pipeline.notifyThemeChanged(fMainWindow);
    if (fMainWindow !is null && fMainWindow.rootWidget !is null) {
      fMainWindow.rootWidget.update(WidgetUpdateScope.visuals);
    }
  }

  EventLoop fLoop;
  ModelStore fModelStore;
  ThemeModel fTheme;
  UiSettingsModel fSettings;
  InputStateModel fInputState;
  WindowMetricsModel fWindowMetrics;
  EventRegistry fEvents;
  ModelRegistry fModels;
  CommandRegistry fCommands;
  InputContextStack fInputContexts;
  CommandKeySystem fCommandKeySystem;
  ControllerStackStorage controllers;
  MessageBus messageBus;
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
  string fHeadlessClipboard;
  SystemCursor fSystemCursor = SystemCursor.default_;
}
