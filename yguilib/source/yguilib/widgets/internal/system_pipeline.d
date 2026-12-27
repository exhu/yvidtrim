module yguilib.widgets.internal.system_pipeline;

package(yguilib):

import std.array : Appender;
import yguilib.events.event_id : EventId;
import yguilib.internal.allochelpers : ReusableArray;
import yguilib.internal.frame_stats : telemetryEndFrame, telemetryLayout,
  telemetryNoOpUpdate, telemetryNowNs, telemetryPreLayout, telemetryRender;
import yguilib.events.app_event : AppEvent;
import yguilib.render.renderer : Renderer;
import yguilib.render.render_types : RectF;
import yguilib.timers : FrameTime, TimerId;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
import yguilib.widgets.system : SystemEventResult, SystemPhase,
  WidgetSystem, WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidget, VisibleWidgets;
import yguilib.window : Window;

/// Orchestrates registered WidgetSystems across event, preLayout, layout,
/// postLayout, and render phases.
final class WidgetSystemPipeline {
  this(WidgetSystemHost host) {
    assert(host !is null);
    this.host = host;
    this.collector = new VisibleWidgetsCollector;
    debug {
      fUpdateChecker = new UpdateChecker();
    }
  }

  invariant {
    assert(host !is null);
    assert(collector !is null);
  }

  /// Registers a system, inserts it in priority order, and calls onRegister.
  void registerSystem(WidgetSystem system) {
    assert(system !is null);
    if (systems.contains(system)) {
      return;
    }
    insertSorted(systems, system);
    rebuildPhaseLists();
    system.onRegister(host);
  }

  /// Unregisters a system and calls onUnregister.
  void unregisterSystem(WidgetSystem system) {
    assert(system !is null);
    if (!systems.removeFirst(system)) {
      return;
    }
    rebuildPhaseLists();
    system.onUnregister();
  }

  /// Finds the first registered system of type T (or null if none).
  T findSystem(T : WidgetSystem)() {
    foreach (s; systems[]) {
      if (auto match = cast(T) s) {
        return match;
      }
    }
    return null;
  }

  /// Finds the first registered system matching `type` (or null if none).
  WidgetSystem findSystemByType(TypeInfo_Class type) {
    assert(type !is null);
    foreach (s; systems[]) {
      if (typeid(s) is type) {
        return s;
      }
    }
    return null;
  }

  /// Notifies all registered systems that a window has closed.
  void notifyWindowClosed(Window window) {
    assert(window !is null);
    foreach (s; systems[].dup) {
      s.onWindowClosed(window);
    }
  }

  /// Notifies all registered systems that a widget is released, and purges
  /// cached visible widget references.
  void notifyWidgetReleased(Widget w) {
    if (w is null) {
      return;
    }
    fLastVisibleWidgets = null;
    fLastUnclippedWidgets = null;
    collector.clearBuffer();
    foreach (s; systems[].dup) {
      s.onWidgetReleased(w);
    }
    debug {
      fUpdateChecker.removeWidget(w);
    }
  }

  /// Returns the cached clipped visible widgets from the last layout pass.
  VisibleWidgets getLastVisibleWidgets() {
    return fLastVisibleWidgets;
  }

  /// Capture pass (before the controllers): dispatches an AppEvent through
  /// all SystemPhase.capture systems in `capturePriority` order. Stops early
  /// if a system sets `result.consumed = true`.
  /// Note: `window` is allowed to be null in headless unit tests.
  SystemEventResult handleCaptureEvent(in AppEvent event, Window window) {
    WidgetSystemContext ctx = makeContext(window);
    SystemEventResult aggregate;

    foreach (s; captureSystems) {
      const SystemEventResult res = s.handleCaptureEvent(event, ctx);
      if (res.requestPipelinePass) {
        aggregate.requestPipelinePass = true;
      }
      if (res.consumed) {
        aggregate.consumed = true;
        break;
      }
    }
    return aggregate;
  }

  /// Bubble pass (after the controllers): dispatches an AppEvent through all
  /// SystemPhase.event systems in priority order. Stops early if a system
  /// sets `result.consumed = true`.
  /// Note: `window` is allowed to be null in headless unit tests.
  SystemEventResult handleEvent(in AppEvent event, Window window) {
    WidgetSystemContext ctx = makeContext(window);
    SystemEventResult aggregate;

    foreach (s; eventSystems) {
      const SystemEventResult res = s.handleEvent(event, ctx);
      if (res.requestPipelinePass) {
        aggregate.requestPipelinePass = true;
      }
      if (res.consumed) {
        aggregate.consumed = true;
        break;
      }
    }
    return aggregate;
  }

  /// Phase 3, before layout: calls `onThemeChanged(ctx)` on all systems.
  /// Note: `window` is allowed to be null in headless tests.
  void notifyThemeChanged(Window window) {
    WidgetSystemContext ctx = makeContext(window);
    foreach (s; systems[].dup) {
      s.onThemeChanged(ctx);
    }
  }

  /// Phase 2a: Runs `update(ctx)` on all `SystemPhase.update` systems.
  /// Note: `window` is allowed to be null in headless tests.
  void runUpdatePhase(Window window) {
    WidgetSystemContext ctx = makeContext(window);
    foreach (s; updateSystems) {
      s.update(ctx);
    }
  }

  /// Phase 2: calls `system.onModelsChanged(ctx)` when `system` is still
  /// registered; returns false otherwise. Returns true to request a widget
  /// pipeline pass in Phase 3 even when no widget has been marked dirty yet.
  /// Note: `window` is allowed to be null in headless tests.
  bool runSystemModelsChanged(WidgetSystem system, Window window) {
    assert(system !is null);
    if (!systems.contains(system)) {
      return false;
    }
    WidgetSystemContext ctx = makeContext(window);
    return system.onModelsChanged(ctx);
  }

  /// Phase 2b: Invokes `system.onTimer(ctx, id, dt)` for a due timer.
  /// Note: `window` is allowed to be null in headless tests.
  void runSystemTimer(
    WidgetSystem system,
    Window window,
    TimerId id,
    float dt
  ) {
    assert(system !is null);
    WidgetSystemContext ctx = makeContext(window);
    system.onTimer(ctx, id, dt);
  }

  /// Phase 2b: calls `system.onFrame` for a frame it requested, before Phase 3
  /// layout and rendering. `window` is allowed to be null in headless tests.
  void runSystemFrame(WidgetSystem system, Window window, in FrameTime time) {
    assert(system !is null);
    WidgetSystemContext ctx = makeContext(window);
    system.onFrame(ctx, time);
  }

  /**
   * Delivers a `Kind.widgetSystem` event to its target system only.
   * A target that is no longer registered (a stale event posted before
   * `onUnregister`) drops the event and returns `(false, false)`.
   * Note: `window` is allowed to be null in headless tests.
   */
  SystemEventResult runSystemEvent(in AppEvent event, Window window) {
    assert(event.getKind() == AppEvent.Kind.widgetSystem);
    const WidgetSystem target = event.getSystem().target;
    foreach (s; systems[]) {
      if (s is target) {
        WidgetSystemContext ctx = makeContext(window);
        return s.handleSystemEvent(event.getSystem(), ctx);
      }
    }
    return SystemEventResult(false, false);
  }

  /**
   * In debug builds, reports widgets of `window` (allowed to be null) that
   * changed since the last render without a matching `Widget.update`: an
   * assert in yguilib unit tests, an error in the log otherwise.
   * `updateAndRender` calls it first; call it on loop steps that skip
   * rendering, since a missed update is the reason why nothing is dirty.
   */
  void checkMissedUpdates(Window window) {
    debug {
      if (window is null || window.rootWidget is null) {
        return;
      }
      foreach (ref m; fUpdateChecker.takeMissed(window.rootWidget)) {
        version (unittest) {
          assert(false, m.describe());
        } else {
          import std.logger : errorf;

          errorf("Missed update: %s", m.describe());
        }
      }
    }
  }

  /// Runs preLayout, layout (if tree layout is dirty), postLayout, and render
  /// (if tree is dirty) for `window`, followed by `window.swapBuffers()` when
  /// a frame was rendered. A pending `Window.requestScreenshot` is saved
  /// after the render and before the swap. Returns true if it swapped.
  bool updateAndRender(Window window) {
    if (window is null || window.rootWidget is null ||
        window.renderer is null) {
      return false;
    }
    checkMissedUpdates(window);
    if (!updateAndRenderTree(window)) {
      telemetryNoOpUpdate();
      if (window.hasPendingScreenshot()) {
        import std.logger : tracef;

        tracef("Screenshot pending, but no frame rendered; waiting");
      }
      return false;
    }
    if (window.hasPendingScreenshot()) {
      import std.logger : tracef;

      tracef("Saving pending screenshot after render");
      saveScreenshot(window.renderer, window.takePendingScreenshotPath());
    }
    telemetryEndFrame();
    window.swapBuffers();
    return true;
  }

private:
  /// Captures the frame just rendered by `renderer` and saves it as PNG.
  static void saveScreenshot(Renderer renderer, string path) {
    import std.logger : errorf, infof;
    import yguilib.render.image : Image;

    const Image frame = renderer.captureFrame();
    if (frame !is null && frame.savePng(path)) {
      infof("Screenshot saved: %s (%dx%d)", path, frame.getWidth(),
        frame.getHeight());
    } else {
      errorf("Screenshot failed: %s", path);
    }
  }

  WidgetSystemContext makeContext(Window window) {
    WidgetSystemContext ctx;
    ctx.host = host;
    ctx.window = window;
    if (window !is null) {
      ctx.root = window.rootWidget;
      ctx.renderer = window.renderer;
    }
    ctx.visibleWidgets = fLastVisibleWidgets;
    ctx.unclippedWidgets = fLastUnclippedWidgets;
    return ctx;
  }

  /// Runs preLayout, layout, postLayout, and render on `window.rootWidget` and
  /// `window.renderer` without calling `window.swapBuffers()`. Useful for unit
  /// testing. Returns true if the render phase was executed.
  bool updateAndRenderTree(Window window) {
    WidgetSystemContext ctx = makeContext(window);
    assert(ctx.root !is null);
    assert(ctx.renderer !is null);
    if (preLayoutSystems.length > 0) {
      const bool layoutDirty = ctx.root.isTreeLayoutDirty();
      if (fLastUnclippedWidgets.length == 0 || layoutDirty) {
        fLastUnclippedWidgets = collector.collectVisibleWithRenderer(
          ctx.root,
          ctx.renderer,
          true
        );
        ctx.unclippedWidgets = fLastUnclippedWidgets;
      }
      if (fLastVisibleWidgets.length == 0 || layoutDirty) {
        fLastVisibleWidgets = collector.collectVisibleWithRenderer(
          ctx.root,
          ctx.renderer,
          false
        );
        ctx.visibleWidgets = fLastVisibleWidgets;
      }
    }
    runPreLayoutPhase(ctx);
    runLayoutAndPostLayoutPhases(ctx);
    const bool rendered = runRenderPhase(ctx);
    debug {
      fUpdateChecker.takeSnapshot(ctx.root);
    }
    return rendered;
  }

  void runPreLayoutPhase(ref WidgetSystemContext ctx) {
    const long startNs = telemetryNowNs();
    uint unclippedRecollects = 0;
    foreach (s; preLayoutSystems) {
      s.preLayout(ctx);
      if (ctx.unclippedDirty) {
        ctx.unclippedDirty = false;
        unclippedRecollects++;
        fLastUnclippedWidgets = collector.collectVisibleWithRenderer(
          ctx.root,
          ctx.renderer,
          true
        );
        ctx.unclippedWidgets = fLastUnclippedWidgets;
      }
    }
    telemetryPreLayout(startNs, unclippedRecollects);
  }

  void runLayoutAndPostLayoutPhases(ref WidgetSystemContext ctx) {
    if (!ctx.root.isTreeLayoutDirty() && fLastVisibleWidgets.length > 0) {
      return;
    }
    const long startNs = telemetryNowNs();

    fLastUnclippedWidgets = collector.collectVisibleWithRenderer(
      ctx.root,
      ctx.renderer,
      true
    );
    ctx.unclippedWidgets = fLastUnclippedWidgets;

    snapshotRects(ctx.unclippedWidgets);

    foreach (s; layoutSystems) {
      s.layout(ctx);
    }

    const size_t laidOut = ctx.unclippedWidgets.length;
    const size_t moved =
      syncDirtyAfterLayout(ctx.root, ctx.unclippedWidgets);

    fLastUnclippedWidgets = collector.collectVisibleWithRenderer(
      ctx.root,
      ctx.renderer,
      true
    );
    ctx.unclippedWidgets = fLastUnclippedWidgets;

    fLastVisibleWidgets = collector.collectVisibleWithRenderer(
      ctx.root,
      ctx.renderer,
      false
    );
    ctx.visibleWidgets = fLastVisibleWidgets;

    foreach (s; postLayoutSystems) {
      s.postLayout(ctx);
    }
    telemetryLayout(startNs, laidOut, moved);
  }

  bool runRenderPhase(ref WidgetSystemContext ctx) {
    if (!ctx.root.isTreeDirty()) {
      return false;
    }
    const long startNs = telemetryNowNs();

    foreach (s; renderSystems) {
      s.render(ctx);
    }
    if (ctx.renderer !is null) {
      ctx.renderer.flush();
    }

    telemetryRender(startNs);
    clearDirtyAfterRender(ctx.root, ctx.visibleWidgets);
    return true;
  }

  void snapshotRects(VisibleWidgets widgets) {
    oldRectBuf.clear();
    foreach (ref vw; widgets) {
      oldRectBuf ~= vw.widget.rect;
    }
  }

  /// Marks widgets dirty whose rect the layout changed; returns their number.
  size_t syncDirtyAfterLayout(Widget root, VisibleWidgets unclipped) {
    size_t moved = 0;
    const RectF[] oldRects = oldRectBuf[];
    foreach (size_t i, ref vw; unclipped) {
      if (i < oldRects.length && vw.widget.rect != oldRects[i]) {
        vw.widget.setDirty(true);
        moved++;
      }
    }
    clearTreeLayoutDirty(root);
    return moved;
  }

  static void clearTreeLayoutDirty(Widget w) {
    if (w is null || !w.visible) {
      return;
    }
    w.setLayoutDirty(false);
    w.subtreeLayoutDirty = false;
    foreach (child; w.getChildren()) {
      clearTreeLayoutDirty(child);
    }
  }

  static void clearDirtyAfterRender(Widget root, VisibleWidgets visible) {
    clearTreeDirty(root);
  }

  static void clearTreeDirty(Widget w) {
    if (w is null || !w.visible) {
      return;
    }
    w.setDirty(false);
    w.subtreeDirty = false;
    foreach (child; w.getChildren()) {
      clearTreeDirty(child);
    }
  }

  static void insertSorted(
    ref ReusableArray!WidgetSystem list,
    WidgetSystem item
  ) {
    size_t insertPos = list.length;
    foreach (i, existing; list[]) {
      if (item.getPriority() < existing.getPriority()) {
        insertPos = i;
        break;
      }
    }
    list.insertAt(insertPos, item);
  }

  void rebuildPhaseLists() {
    import std.algorithm.mutation : SwapStrategy;
    import std.algorithm.sorting : sort;

    captureSystems = filterByPhase(SystemPhase.capture);
    sort!((a, b) => a.getCapturePriority() < b.getCapturePriority(),
      SwapStrategy.stable)(captureSystems);
    eventSystems = filterByPhase(SystemPhase.event);
    updateSystems = filterByPhase(SystemPhase.update);
    preLayoutSystems = filterByPhase(SystemPhase.preLayout);
    layoutSystems = filterByPhase(SystemPhase.layout);
    postLayoutSystems = filterByPhase(SystemPhase.postLayout);
    renderSystems = filterByPhase(SystemPhase.render);
  }

  WidgetSystem[] filterByPhase(SystemPhase phase) {
    WidgetSystem[] res;
    foreach (s; systems[]) {
      if ((s.getPhases() & phase) != 0) {
        res ~= s;
      }
    }
    return res;
  }

  WidgetSystemHost host;
  VisibleWidgetsCollector collector;
  VisibleWidgets fLastVisibleWidgets;
  VisibleWidgets fLastUnclippedWidgets;
  Appender!(RectF[]) oldRectBuf;
  debug {
    import yguilib.widgets.update_checker : UpdateChecker;
    UpdateChecker fUpdateChecker;
  }

  ReusableArray!WidgetSystem systems;
  // references to systems
  WidgetSystem[] captureSystems;
  WidgetSystem[] eventSystems;
  WidgetSystem[] updateSystems;
  WidgetSystem[] preLayoutSystems;
  WidgetSystem[] layoutSystems;
  WidgetSystem[] postLayoutSystems;
  WidgetSystem[] renderSystems;
}

version (unittest) {
private:
  import yguilib.timers : invalidTimerId;
  import yguilib.widgets.test_fixture : DummyHost = MockWidgetSystemHost;

  static string[] executionLog;

  class PriorityTestSystem : WidgetSystem {
    string name;
    int fPrio;
    this(string name, int priority) nothrow @safe {
      fPrio = priority;
      this.name = name;
    }

    override int getPriority() const nothrow @safe {
      return fPrio;
    }

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.preLayout;
    }

    override void preLayout(ref WidgetSystemContext ctx) {
      executionLog ~= name;
    }
  }
}

// Verifies priority sorting, registration, lookup, and unregistration.
unittest {
  auto host = new DummyHost;
  auto pipeline = new WidgetSystemPipeline(host);

  auto s10 = new PriorityTestSystem("s10", 10);
  auto sFocus = new PriorityTestSystem(
    "sFocus",
    WidgetSystem.focusSystemPriority
  );
  auto s0 = new PriorityTestSystem("s0", 0);
  auto sNeg10 = new PriorityTestSystem("sNeg10", -10);

  pipeline.registerSystem(s10);
  pipeline.registerSystem(sFocus);
  pipeline.registerSystem(s0);
  pipeline.registerSystem(sNeg10);

  // findSystem
  assert(pipeline.findSystem!PriorityTestSystem() is sFocus);

  // Execution order
  executionLog = null;
  WidgetSystemContext ctx;
  ctx.host = host;
  pipeline.runPreLayoutPhase(ctx);
  assert(executionLog == ["sFocus", "sNeg10", "s0", "s10"]);

  // Unregister
  pipeline.unregisterSystem(sFocus);
  pipeline.unregisterSystem(s0);
  executionLog = null;
  pipeline.runPreLayoutPhase(ctx);
  assert(executionLog == ["sNeg10", "s10"]);
}

// Verifies event consumption and view update aggregation.
unittest {
  final class EvSys : WidgetSystem {
    int fPrio;
    bool consumed;
    bool requestUpdate;
    bool wasCalled;

    this(int priority, bool consumed, bool requestUpdate) nothrow @safe {
      fPrio = priority;
      this.consumed = consumed;
      this.requestUpdate = requestUpdate;
    }

    override int getPriority() const nothrow @safe {
      return fPrio;
    }

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.event;
    }

    override SystemEventResult handleEvent(
      in AppEvent event,
      ref WidgetSystemContext ctx
    ) {
      wasCalled = true;
      return SystemEventResult(consumed, requestUpdate);
    }
  }

  auto host = new DummyHost;
  auto pipeline = new WidgetSystemPipeline(host);

  auto e1 = new EvSys(-20, false, true);
  auto e2 = new EvSys(-10, true, false);
  auto e3 = new EvSys(0, false, false);

  pipeline.registerSystem(e1);
  pipeline.registerSystem(e2);
  pipeline.registerSystem(e3);

  AppEvent ev;
  auto res = pipeline.handleEvent(ev, null);
  assert(res.consumed);
  assert(res.requestPipelinePass);
  assert(e1.wasCalled);
  assert(e2.wasCalled);
  assert(!e3.wasCalled); // stopped early because e2 consumed it
}

// Capture pass: only capture systems, ordered by capturePriority, stops on
// consume; handleEvent (bubble) never calls handleCaptureEvent.
unittest {
  static string[] log;

  final class CapSys : WidgetSystem {
    string name;
    int fPrio;
    int fCapPrio;
    bool consume;

    this(string name, int prio, int capPrio) nothrow @safe {
      this.name = name;
      fPrio = prio;
      fCapPrio = capPrio;
    }

    override int getPriority() const nothrow @safe {
      return fPrio;
    }

    override int getCapturePriority() const nothrow @safe {
      return fCapPrio;
    }

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.capture | SystemPhase.event;
    }

    override SystemEventResult handleCaptureEvent(
      in AppEvent event,
      ref WidgetSystemContext ctx
    ) {
      log ~= "cap:" ~ name;
      return SystemEventResult(consume, true);
    }

    override SystemEventResult handleEvent(
      in AppEvent event,
      ref WidgetSystemContext ctx
    ) {
      log ~= "ev:" ~ name;
      return SystemEventResult(false, false);
    }
  }

  auto pipeline = new WidgetSystemPipeline(new DummyHost);
  pipeline.registerSystem(new CapSys("a", -100, -100));
  pipeline.registerSystem(new CapSys("b", 20, -200));
  auto c = new CapSys("c", 0, 0);
  c.consume = true;
  pipeline.registerSystem(c);
  pipeline.registerSystem(new CapSys("d", 30, 30));

  AppEvent ev;
  const SystemEventResult res = pipeline.handleCaptureEvent(ev, null);
  assert(res.consumed && res.requestPipelinePass);
  assert(log == ["cap:b", "cap:a", "cap:c"]);

  log = null;
  assert(!pipeline.handleEvent(ev, null).consumed);
  assert(log == ["ev:a", "ev:c", "ev:b", "ev:d"]);

  log = null;
  pipeline.unregisterSystem(c);
  assert(!pipeline.handleCaptureEvent(ev, null).consumed);
  assert(log == ["cap:b", "cap:a", "cap:d"]);
}

// runSystemEvent reaches only the target; unregistered targets drop it.
unittest {
  final class PostSys : WidgetSystem {
    const(AppEvent.SystemData)[] received;

    override SystemEventResult handleSystemEvent(
      in AppEvent.SystemData data,
      ref WidgetSystemContext ctx
    ) {
      assert(ctx.host !is null);
      received ~= data;
      return SystemEventResult(true, true);
    }
  }

  auto host = new DummyHost;
  auto pipeline = new WidgetSystemPipeline(host);
  auto a = new PostSys();
  auto b = new PostSys();
  pipeline.registerSystem(a);
  pipeline.registerSystem(b);

  auto w = new Widget(1);
  const AppEvent ev = AppEvent.widgetSystemEvent(
    AppEvent.SystemData(b, w, 7)
  );
  const SystemEventResult res = pipeline.runSystemEvent(ev, null);
  assert(res.consumed && res.requestPipelinePass);
  assert(a.received.length == 0);
  assert(b.received.length == 1);
  assert(b.received[0].widget is w);
  assert(b.received[0].code == 7);

  // Stale event for a system unregistered after posting: dropped.
  pipeline.unregisterSystem(b);
  const SystemEventResult stale = pipeline.runSystemEvent(ev, null);
  assert(!stale.consumed && !stale.requestPipelinePass);
  assert(b.received.length == 1);
  assert(a.received.length == 0);
}

// Verifies full frame pipeline with core systems and dirty flag separation.
unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.render.render_types : ColorF;
  import yguilib.widgets.drawing_comp : Background;
  import yguilib.widgets.internal.input_system : InputSystem;
  import yguilib.widgets.internal.layout_system : LayoutSystem;
  import yguilib.widgets.internal.widget_painter : WidgetPainterSystem;

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_pipeline");
  win.create();
  scope (exit) win.destroy();

  auto host = new DummyHost;
  auto pipeline = new WidgetSystemPipeline(host);

  auto layoutSys = new LayoutSystem();
  auto inputSys = new InputSystem(host);
  auto painterSys = new WidgetPainterSystem();

  static string[] phaseLog;
  static bool layoutRanWhileDirty;
  static bool renderRanWhileDirty;

  final class CustomPhaseSystem : WidgetSystem {
    this() nothrow @safe {
    }

    override int getPriority() const nothrow @safe {
      return 100;
    }

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.preLayout | SystemPhase.layout |
        SystemPhase.postLayout | SystemPhase.render;
    }

    override void preLayout(ref WidgetSystemContext ctx) {
      phaseLog ~= "preLayout";
    }

    override void layout(ref WidgetSystemContext ctx) {
      phaseLog ~= "layout";
      if (ctx.root !is null) {
        layoutRanWhileDirty = ctx.root.isTreeLayoutDirty();
      }
    }

    override void postLayout(ref WidgetSystemContext ctx) {
      phaseLog ~= "postLayout";
    }

    override void render(ref WidgetSystemContext ctx) {
      phaseLog ~= "render";
      if (ctx.root !is null) {
        renderRanWhileDirty = ctx.root.isTreeDirty();
      }
    }
  }

  auto customSys = new CustomPhaseSystem();

  pipeline.registerSystem(layoutSys);
  pipeline.registerSystem(inputSys);
  pipeline.registerSystem(painterSys);
  pipeline.registerSystem(customSys);

  auto root = new Widget(1);
  root.rect = RectF(0, 0, 320, 240);
  root.components.background = Background.rect(ColorF(0.1f, 0.1f, 0.1f, 1.0f));
  auto child = new Widget(2);
  child.rect = RectF(10, 10, 100, 50);
  root.addChild(child);
  child.components.background = Background.rect(ColorF(1.0f, 0, 0, 1.0f));
  win.rootWidget = root;

  // Initial state: root and child are dirty and layoutDirty
  assert(root.isTreeLayoutDirty());
  assert(root.isTreeDirty());

  phaseLog = null;
  assert(pipeline.updateAndRenderTree(win));

  assert(phaseLog == ["preLayout", "layout", "postLayout", "render"]);
  assert(layoutRanWhileDirty);
  assert(renderRanWhileDirty);

  // After pipeline completes, dirty flags should be cleared
  assert(!root.isTreeLayoutDirty());
  assert(!root.isTreeDirty());
  assert(pipeline.getLastVisibleWidgets().length == 2);

  // Subsequent call without invalidation should only run preLayout
  phaseLog = null;
  assert(!pipeline.updateAndRenderTree(win));
  assert(phaseLog == ["preLayout"]);

  // Toggling a hidden WidgetArray container to visible = true populates its
  // children during preLayout on the very first updateAndRenderTree pass.
  import yguilib.widgets.data_comp : WidgetArrayComponent,
    WidgetArrayProvider;
  import yguilib.widgets.internal.data_system : DataSystem;

  final class SimpleArrayProvider : WidgetArrayProvider {
    uint nextId = 100;
    override void addWidget(Widget parent) {
      auto item = new Widget(nextId++);
      item.rect = RectF(0, 0, 40, 20);
      if (parent !is null) {
        parent.addChild(item);
      }
      item.components.background = Background.rect(ColorF(0, 1, 0, 1));
    }

    override void updateWidgetAt(Widget w, size_t index) {
    }
  }

  pipeline.registerSystem(new DataSystem());
  auto hiddenPage = new Widget(3);
  hiddenPage.rect = RectF(0, 60, 200, 100);
  root.addChild(hiddenPage);
  hiddenPage.visible = false;
  hiddenPage.update(WidgetUpdateScope.layout);
  auto arrBox = new Widget(4);
  arrBox.rect = RectF(0, 0, 160, 30);
  hiddenPage.addChild(arrBox);
  auto arrComp = new WidgetArrayComponent();
  arrComp.provider = new SimpleArrayProvider();
  arrComp.itemsCount = 3;
  arrBox.components.widgetArray = arrComp;

  // Render while hiddenPage is invisible: arrBox is not populated yet
  assert(pipeline.updateAndRenderTree(win));
  assert(arrBox.getChildren().length == 0);

  // Show hiddenPage: first pass must collect visible before preLayout so
  // DataSystem populates arrBox.children immediately
  hiddenPage.visible = true;
  hiddenPage.update(WidgetUpdateScope.layout);
  assert(pipeline.updateAndRenderTree(win));
  assert(arrBox.getChildren().length == 3);

  // Test ScrollSystem in full pipeline with off-screen child
  import yguilib.render.render_types : PointF;
  import yguilib.widgets.internal.scroll_system : ScrollSystem;
  import yguilib.widgets.scroll_comp : ScrollableArea;

  pipeline.registerSystem(new ScrollSystem(host));
  auto scrollContainer = new Widget(5);
  scrollContainer.rect = RectF(0, 100, 100, 100);
  root.addChild(scrollContainer);
  auto scrollArea = new ScrollableArea()
    .withOffset(PointF(0, 0))
    .withScrollChangedEvent(EventId(7));
  scrollContainer.components.scrollableArea = scrollArea;

  // Child larger than viewport and overflowing window bounds
  auto largeContent = new Widget(6);
  largeContent.rect = RectF(0, 0, 400, 300);
  scrollContainer.addChild(largeContent);
  largeContent.components.background = Background.rect(ColorF(0, 0, 1, 1));

  assert(pipeline.updateAndRenderTree(win));
  assert(scrollArea.getViewportSize() == PointF(100, 100));
  assert(scrollArea.getContentSize() == PointF(400, 300));
  assert(largeContent.rect.x == 0.0f);
  assert(largeContent.rect.y == 0.0f);

  // Scroll offset moves largeContent
  scrollContainer.components.scrollableArea.offset = PointF(50, 80);
  scrollContainer.update(WidgetUpdateScope.layout);
  assert(pipeline.updateAndRenderTree(win));
  assert(largeContent.rect.x == -50.0f);
  assert(largeContent.rect.y == -80.0f);
}

// Verifies SystemPhase.update (runUpdatePhase) and runSystemTimer.
unittest {
  import std.math.operations : isClose;

  final class UpdateOnlySystem : WidgetSystem {
    int updateCalls = 0;
    int timerCalls = 0;
    TimerId lastId = invalidTimerId;
    float lastDt = 0.0f;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.update;
    }

    override void update(ref WidgetSystemContext ctx) {
      updateCalls++;
    }

    override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
      timerCalls++;
      lastId = id;
      lastDt = dt;
    }
  }

  final class NoUpdateSystem : WidgetSystem {
    int updateCalls = 0;
    int timerCalls = 0;
    TimerId lastId = invalidTimerId;
    float lastDt = 0.0f;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.preLayout;
    }

    override void update(ref WidgetSystemContext ctx) {
      updateCalls++;
    }

    override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
      timerCalls++;
      lastId = id;
      lastDt = dt;
    }
  }

  auto host = new DummyHost;
  auto pipeline = new WidgetSystemPipeline(host);
  auto updSys = new UpdateOnlySystem();
  auto otherSys = new NoUpdateSystem();

  pipeline.registerSystem(updSys);
  pipeline.registerSystem(otherSys);

  pipeline.runUpdatePhase(null);
  assert(updSys.updateCalls == 1);
  assert(otherSys.updateCalls == 0);

  pipeline.runSystemTimer(updSys, null, 7, 0.016f);
  assert(updSys.timerCalls == 1);
  assert(updSys.lastId == 7);
  assert(isClose(updSys.lastDt, 0.016f));

  // onTimer runs independently of SystemPhase.update.
  pipeline.runSystemTimer(otherSys, null, 9, 0.032f);
  assert(otherSys.timerCalls == 1);
  assert(otherSys.lastId == 9);
  assert(isClose(otherSys.lastDt, 0.032f));
}

// Verifies notifyWidgetReleased, notifyWindowClosed, findSystemByType, and
// ctx.unclippedWidgets preservation in postLayout.
unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_pipeline_lifecycle");
  win.create();
  scope (exit) win.destroy();

  auto host = new DummyHost;
  auto pipeline = new WidgetSystemPipeline(host);

  final class LifecycleSystem : WidgetSystem {
    Window closedWin;
    Widget releasedWidget;
    size_t postLayoutUnclippedCount = 0;
    bool postLayoutHasUnclipped = false;
    WidgetSystemPipeline owner;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.postLayout;
    }

    override void onWindowClosed(Window window) {
      closedWin = window;
      // Verify snapshot safety if a system unregisters itself during callback
      if (owner !is null) {
        owner.unregisterSystem(this);
      }
    }

    override void onWidgetReleased(Widget w) {
      releasedWidget = w;
    }

    override void postLayout(ref WidgetSystemContext ctx) {
      postLayoutUnclippedCount = ctx.unclippedWidgets.length;
      postLayoutHasUnclipped = ctx.unclippedWidgets.length > 0 &&
        !ctx.unclippedWidgets[1].hasClip;
    }
  }

  auto sys = new LifecycleSystem();
  sys.owner = pipeline;
  pipeline.registerSystem(sys);

  // findSystemByType
  assert(pipeline.findSystemByType(typeid(LifecycleSystem)) is sys);
  assert(pipeline.findSystemByType(typeid(PriorityTestSystem)) is null);

  auto root = new Widget(1);
  root.rect = RectF(0, 0, 320, 240);
  root.clipChildren = true;
  auto child = new Widget(2);
  child.rect = RectF(10, 10, 50, 50);
  root.addChild(child);
  win.rootWidget = root;

  assert(pipeline.updateAndRenderTree(win));
  assert(sys.postLayoutUnclippedCount == 2);
  assert(sys.postLayoutHasUnclipped);
  assert(pipeline.getLastVisibleWidgets().length == 2);
  assert(pipeline.getLastVisibleWidgets()[1].hasClip);

  // notifyWidgetReleased purges cached visible widgets and notifies systems
  pipeline.notifyWidgetReleased(child);
  assert(sys.releasedWidget is child);
  assert(pipeline.getLastVisibleWidgets().length == 0);

  // notifyWindowClosed iterates snapshot safely even when system unregisters
  pipeline.notifyWindowClosed(win);
  assert(sys.closedWin is win);
  assert(pipeline.findSystemByType(typeid(LifecycleSystem)) is null);
}

// Verifies that a hidden zero-sized anchored switcher layer containing an
// autoSize WidgetArrayComponent and TextEditComponent populates and syncs on
// the very first updateAndRenderTree pass (both from clean and dirty root).
unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.events.event_id : EventRegistry;
  import yguilib.model : ModelTracker;
  import yguilib.widgets.data_comp : WidgetArrayComponent,
    WidgetArrayProvider;
  import yguilib.widgets.internal.data_system : DataSystem;
  import yguilib.widgets.internal.layout_system : LayoutSystem;
  import yguilib.widgets.internal.switcher_system : SwitcherSystem;
  import yguilib.widgets.internal.text_edit_system : TextEditSystem;
  import yguilib.widgets.layout_comp : Anchor, FlexContainer, Size;
  import yguilib.widgets.switcher_comp : SwitcherComponent, SwitcherModel;
  import yguilib.widgets.text_edit_comp : TextEditComponent, TextEditModel;

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_zero_sized_prelayout");
  win.create();
  scope (exit) win.destroy();

  final class FixedItemProvider : WidgetArrayProvider {
    uint nextId = 200;
    override void addWidget(Widget parent) {
      auto item = new Widget(nextId++);
      item.components.size = Size.fixed(50.0f, 20.0f);
      parent.addChild(item);
    }
    override void updateWidgetAt(Widget w, size_t index) {}
  }

  auto host = new DummyHost;
  auto pipeline = new WidgetSystemPipeline(host);
  auto evReg = new EventRegistry();
  pipeline.registerSystem(new SwitcherSystem());
  pipeline.registerSystem(new DataSystem());
  pipeline.registerSystem(new TextEditSystem(evReg));
  pipeline.registerSystem(new LayoutSystem());

  auto root = new Widget(1);
  root.rect = RectF(0, 0, 320, 240);
  win.rootWidget = root;

  auto layer = new Widget(2);
  layer.rect = RectF(0, 0, 0, 0);
  layer.visible = false;
  layer.components.size = Size.autoSize();
  layer.components.anchor = new Anchor()
    .withLeft(0.0f).withTop(0.0f).withRight(0.0f).withBottom(0.0f);
  auto swModel = new SwitcherModel();
  swModel.selectNone = true;
  auto swTracker = ModelTracker!SwitcherModel(swModel);
  auto swComp = new SwitcherComponent(
    ModelTracker!SwitcherModel.from(swTracker)
  );
  swComp.hideWhenEmpty = true;
  layer.components.switcher = swComp;
  root.addChild(layer);

  auto card = new Widget(3);
  card.name = "card";
  card.rect = RectF(0, 0, 0, 0);
  card.visible = false;
  card.components.size = Size.autoSize();
  card.components.flexContainer = new FlexContainer();
  layer.addChild(card);

  auto arrBox = new Widget(4);
  arrBox.rect = RectF(0, 0, 0, 0);
  arrBox.components.size = Size.autoSize();
  arrBox.components.flexContainer = new FlexContainer();
  auto arrComp = new WidgetArrayComponent();
  arrComp.provider = new FixedItemProvider();
  arrComp.itemsCount = 2;
  arrBox.components.widgetArray = arrComp;
  card.addChild(arrBox);

  auto edit = new Widget(5);
  edit.rect = RectF(0, 0, 0, 0);
  edit.components.size = Size.fixed(80.0f, 24.0f);
  auto textModel = new TextEditModel();
  textModel.text = "hello";
  auto textTracker = ModelTracker!TextEditModel(textModel);
  edit.components.textEdit = new TextEditComponent(
    ModelTracker!TextEditModel.from(textTracker)
  );
  card.addChild(edit);

  // Frame 0: layer stays hidden and unpopulated.
  pipeline.updateAndRenderTree(win);
  assert(!layer.visible && arrBox.getChildren().length == 0);

  // Select card while root is clean: first pass must unhide, populate, sync,
  // and lay out to non-zero sizes immediately.
  auto sm = swTracker.edit();
  sm.selectName("card");
  swTracker.commit(sm);
  pipeline.updateAndRenderTree(win);
  assert(layer.visible && card.visible);
  assert(layer.rect == RectF(0, 0, 320, 240));
  assert(arrBox.getChildren().length == 2);
  assert(arrBox.rect.width >= 100.0f && arrBox.rect.height >= 20.0f);
  assert(edit.components.textEdit.syncedText == "hello");

  // Hide, mutate model and mark root layout-dirty before selecting again:
  // SwitcherSystem.preLayout must still trigger unclipped refresh.
  sm = swTracker.edit();
  sm.clearSelection();
  swTracker.commit(sm);
  pipeline.updateAndRenderTree(win);
  assert(!layer.visible);

  auto tm = textTracker.edit();
  tm.text = "updated";
  textTracker.commit(tm);
  arrComp.itemsCount = 3;
  root.update(WidgetUpdateScope.layout);
  sm = swTracker.edit();
  sm.selectName("card");
  swTracker.commit(sm);
  pipeline.updateAndRenderTree(win);
  assert(layer.visible && arrBox.getChildren().length == 3);
  assert(edit.components.textEdit.syncedText == "updated");
}

// Verifies that widgets created during SystemPhase.layout are present in
// ctx.unclippedWidgets in postLayout and in ctx.getPreLayoutWidgets() on a
// subsequent visuals-only (non-layout-dirty) pass.
unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_layout_created_unclipped");
  win.create();
  scope (exit) win.destroy();

  final class LayoutSpawnerSystem : WidgetSystem {
    Widget spawned;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.layout;
    }

    override void layout(ref WidgetSystemContext ctx) {
      if (spawned is null && ctx.root !is null) {
        spawned = new Widget(2);
        spawned.rect = RectF(0, 0, 80, 24);
        ctx.root.addChild(spawned);
      }
    }
  }

  final class UnclippedObserverSystem : WidgetSystem {
    LayoutSpawnerSystem spawner;
    bool seenInPreLayout = false;
    bool seenInPostLayout = false;

    this(LayoutSpawnerSystem spawner) {
      assert(spawner !is null);
      this.spawner = spawner;
    }

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.preLayout | SystemPhase.postLayout;
    }

    override void preLayout(ref WidgetSystemContext ctx) {
      seenInPreLayout = containsSpawned(ctx.getPreLayoutWidgets());
    }

    override void postLayout(ref WidgetSystemContext ctx) {
      seenInPostLayout = containsSpawned(ctx.unclippedWidgets);
    }

    bool containsSpawned(VisibleWidgets widgets) const {
      if (spawner.spawned is null) {
        return false;
      }
      foreach (ref vw; widgets) {
        if (vw.widget is spawner.spawned) {
          return true;
        }
      }
      return false;
    }
  }

  auto host = new DummyHost;
  auto pipeline = new WidgetSystemPipeline(host);
  auto spawner = new LayoutSpawnerSystem();
  auto observer = new UnclippedObserverSystem(spawner);
  pipeline.registerSystem(spawner);
  pipeline.registerSystem(observer);

  auto root = new Widget(1);
  root.rect = RectF(0, 0, 320, 240);
  win.rootWidget = root;

  // First pass: spawner creates child in layout; postLayout must see it at
  // once without needing a second layout pass.
  pipeline.updateAndRenderTree(win);
  assert(spawner.spawned !is null);
  assert(!observer.seenInPreLayout);
  assert(observer.seenInPostLayout);
  assert(!root.isTreeLayoutDirty());

  // Visuals-only update (layout not dirty): preLayout must still see spawned.
  spawner.spawned.update(WidgetUpdateScope.visuals);
  assert(!root.isTreeLayoutDirty());
  pipeline.updateAndRenderTree(win);
  assert(observer.seenInPreLayout);
}
