/**
 * Integration tests for `UiSystemImpl` and `EventLoop`: event dispatch,
 * timers, frames, focus, capture, modal controls, and update checker.
 */
module yguilib.internal.uisystem_test;

version (unittest):

package(yguilib):

import std.typecons : Nullable;
import yguilib.clibs.sdl3;
import yguilib.commands.context : capturedInputContext, dialogInputContext,
  InputContext, InputContextStack, InputMode;
import yguilib.controller : Controller, DefaultController, Effects,
  HandleResult;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId, EventRegistry, nullEventId;
import yguilib.internal.event_loop : EventLoop;
import yguilib.internal.uisystem_impl : UiSystemImpl;
import yguilib.timers : FrameTime, TimerId, TimerIntervalMs, TimerMode;
import yguilib.uisystem;
import yguilib.widgets.internal.input_system;
import yguilib.widgets.internal.state_look_system : StateLookSystem;
import yguilib.widgets.internal.video_system : VideoSystem;
import yguilib.widgets.system : SystemEventResult, WidgetSystem;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget, WidgetUpdateScope;
import yguilib.widgets.widget_view : passViewEvent, WidgetViewController,
  WidgetView;
import yguilib.window : SystemCursor, Window;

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
  EventLoop.LoopStep step;

  ui.getEventLoopForTest().dispatchDiscreteEvent(
    AppEvent.userEvent(AppEvent.UserData(capEv)), step
  );
  assert(log == ["capture"]);
  assert(step.keepRunning && step.pipelinePass);

  log = null;
  step = EventLoop.LoopStep.init;
  ui.getEventLoopForTest().dispatchDiscreteEvent(
    AppEvent.userEvent(AppEvent.UserData(ctrlEv)), step
  );
  assert(log == ["capture", "controller"]);
  assert(step.keepRunning && !step.pipelinePass);

  log = null;
  step = EventLoop.LoopStep.init;
  ui.getEventLoopForTest().dispatchDiscreteEvent(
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
  EventLoop.LoopStep step;

  ui.getEventLoopForTest().dispatchDiscreteEvent(AppEvent(AppEvent.Kind.appQuit), step);
  assert(!step.keepRunning);
  step = EventLoop.LoopStep.init;
  ui.getEventLoopForTest().dispatchDiscreteEvent(
    AppEvent.windowEvent(
      AppEvent.Kind.windowClose,
      AppEvent.WindowData(0, 0, 0)
    ), step
  );
  assert(!step.keepRunning);

  ctrl.consumeQuit = true;
  step = EventLoop.LoopStep.init;
  ui.getEventLoopForTest().dispatchDiscreteEvent(AppEvent(AppEvent.Kind.appQuit), step);
  assert(step.keepRunning);
  step = EventLoop.LoopStep.init;
  ui.getEventLoopForTest().dispatchDiscreteEvent(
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
    ui.getSystemPipeline().updateAndRender(window);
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
  ui.getSystemPipeline().updateAndRender(window);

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
    ui.getSystemPipeline().updateAndRender(window);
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
  ui.getSystemPipeline().updateAndRender(window);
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
  ui.getSystemPipeline().updateAndRender(win);
  scope (exit) ui.getSystemPipeline().findSystem!VideoSystem().onWindowClosed(win);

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
  ui.getSystemPipeline().updateAndRender(window);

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
  ui.getSystemPipeline().updateAndRender(window);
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
    ui.getSystemPipeline().updateAndRender(window);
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
    ui.getSystemPipeline().updateAndRender(window);
    for (auto next = ui.nextAppEvent(); !next.isNull;
        next = ui.nextAppEvent()) {
      ui.dispatchForTest(next.get());
    }
    ui.getSystemPipeline().updateAndRender(window);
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
  assert(ui.getInputSystemForTest().isCursorLocked());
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
  assert(!ui.getInputSystemForTest().isCursorLocked());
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
  ui.getInputSystemForTest().postLayout(ctx);
  assert(ui.getCapturedWidget() is null);
  vp.visible = true;
  vp.update(WidgetUpdateScope.layout);

  ui.enterCapturedMode(vp);
  assert(ui.getCapturedWidget() is vp);
  vp.inputEnabled = false;
  vp.update(WidgetUpdateScope.visuals);
  ui.getInputSystemForTest().preLayout(ctx);
  assert(ui.getCapturedWidget() is null);
  vp.inputEnabled = true;

  // 7. Auto-leave on widget release.
  ui.enterCapturedMode(vp);
  assert(ui.getCapturedWidget() is vp);
  ui.releaseWidget(vp);
  assert(ui.getCapturedWidget() is null);
  assert(!ui.hasInputContext(capturedInputContext));
  assert(!ui.getInputSystemForTest().isCursorLocked());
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

  ui.getSystemPipeline().updateAndRender(window);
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
  ui.getSystemPipeline().updateAndRender(window);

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

// removeController(c) removes a middle or bottom controller without
// disturbing remaining order, calls onPop(), cancels its timers and frame
// requests, disposes controller-owned models, drops ModelStore subscriptions,
// and returns false for an absent controller.
unittest {
  import yguilib.internal.allochelpers : SmallBuffer;
  import yguilib.model : VersionedModel;
  import yguilib.model_store : ModelStore, ViewWatch;
  import yguilib.timers : displayFps;

  static class TestModel : VersionedModel {
    int v;
  }

  static final class TeardownCtrl : DefaultController {
    string name;
    string[]* log;

    this(UiSystem ui, string name, string[]* log) {
      super(ui);
      this.name = name;
      this.log = log;
    }

    override void onPop() {
      *log ~= name ~ ":onPop";
    }
  }

  string[] log;
  auto ui = new UiSystemImpl(null);
  ModelStore store = ui.getModelStore();
  assert(store !is null);

  auto c1 = new TeardownCtrl(ui, "c1", &log);
  auto c2 = new TeardownCtrl(ui, "c2", &log);
  auto c3 = new TeardownCtrl(ui, "c3", &log);
  auto absent = new TeardownCtrl(ui, "absent", &log);

  ui.pushController(c1);
  ui.pushController(c2);
  ui.pushController(c3);

  auto sharedH = store.createShared!TestModel();
  auto c1Model = store.createForController!TestModel(c1);
  auto c2Model = store.createForController!TestModel(c2);
  auto c3Model = store.createForController!TestModel(c3);

  store.watchController(sharedH.getSlotId(), c1);
  store.watchController(sharedH.getSlotId(), c2);
  store.watchController(sharedH.getSlotId(), c3);
  int viewCbCalls = 0;
  store.watchControllerView(sharedH.getSlotId(), c2, () { viewCbCalls++; });

  const TimerId c2Timer = ui.startControllerTimer(c2, 50, TimerMode.repeat);
  ui.requestControllerFrame(c2, displayFps);
  assert(ui.isTimerActive(c2Timer));
  assert(ui.isFrameRequested(c2));

  // Absent returns false without side effects.
  assert(!ui.removeController(absent));
  assert(ui.hasController(c1) && ui.hasController(c2) && ui.hasController(c3));

  // Remove middle controller c2.
  assert(ui.removeController(c2));
  assert(!ui.hasController(c2));
  assert(!ui.isTimerActive(c2Timer));
  assert(!ui.isFrameRequested(c2));
  assert(!c2Model.isAlive());
  assert(c1Model.isAlive() && c3Model.isAlive() && sharedH.isAlive());
  assert(log == ["c2:onPop"]);

  // Verify c2 subscriptions were dropped from sharedH while c1/c3 remain.
  SmallBuffer!(Controller, 16) obsCtrls;
  SmallBuffer!(ViewWatch, 16) obsViews;
  SmallBuffer!(WidgetSystem, 8) obsSystems;
  const uint[1] slotIdx = [sharedH.getSlotId().index];
  store.collectDirtyObservers(slotIdx[], obsCtrls, obsViews, obsSystems);
  assert(obsCtrls.length == 2);
  assert(obsCtrls[0] is c1 && obsCtrls[1] is c3);
  assert(obsViews.length == 0);

  // Remaining order is [c1, c3].
  SmallBuffer!(Controller, 16) snap;
  ui.snapshotControllers(snap);
  assert(snap.length == 2 && snap[0] is c1 && snap[1] is c3);

  // Remove bottom controller c1.
  assert(ui.removeController(c1));
  assert(!c1Model.isAlive() && c3Model.isAlive());
  assert(log == ["c2:onPop", "c1:onPop"]);

  // Remaining is [c3]; popController() disposes c3's model & subscriptions.
  ui.popController();
  assert(!ui.hasController(c3));
  assert(!c3Model.isAlive());
  assert(log == ["c2:onPop", "c1:onPop", "c3:onPop"]);

  obsCtrls.clear();
  obsViews.clear();
  obsSystems.clear();
  store.collectDirtyObservers(slotIdx[], obsCtrls, obsViews, obsSystems);
  assert(obsCtrls.length == 0);
}

// releaseWidget(w) disposes widget-owned models bottom-up across the subtree
// and drops widget-owned view subscriptions, leaving unrelated ones intact.
unittest {
  import yguilib.internal.allochelpers : SmallBuffer;
  import yguilib.model : VersionedModel;
  import yguilib.model_store : ModelStore, ViewWatch;

  static class WModel : VersionedModel {
    int v;
  }

  auto ui = new UiSystemImpl(null);
  ModelStore store = ui.getModelStore();

  Widget parent = ui.makeWidget();
  Widget child = ui.makeWidget();
  parent.addChild(child);
  Widget unrelated = ui.makeWidget();

  auto sharedH = store.createShared!WModel();
  auto parentH = store.createForWidget!WModel(parent);
  auto childH = store.createForWidget!WModel(child);
  auto unrelatedH = store.createForWidget!WModel(unrelated);

  store.watchWidgetView(sharedH.getSlotId(), parent, () {});
  store.watchWidgetView(sharedH.getSlotId(), child, () {});
  store.watchWidgetView(sharedH.getSlotId(), unrelated, () {});

  ui.releaseWidget(parent);
  assert(!parentH.isAlive());
  assert(!childH.isAlive());
  assert(unrelatedH.isAlive());
  assert(sharedH.isAlive());

  SmallBuffer!(Controller, 16) obsCtrls;
  SmallBuffer!(ViewWatch, 16) obsViews;
  SmallBuffer!(WidgetSystem, 8) obsSystems;
  const uint[1] slotIdx = [sharedH.getSlotId().index];
  store.collectDirtyObservers(slotIdx[], obsCtrls, obsViews, obsSystems);
  assert(obsViews.length == 1);
  assert(obsViews[0].owner is unrelated);
}

// unregisterWidgetSystem(s) drops system subscriptions in ModelStore, and
// WidgetSystemPipeline.runSystemModelsChanged invokes only registered systems.
unittest {
  import yguilib.internal.allochelpers : SmallBuffer;
  import yguilib.model : VersionedModel;
  import yguilib.model_store : ModelStore, ViewWatch;
  import yguilib.widgets.system : WidgetSystemContext;

  static class SModel : VersionedModel {
    int v;
  }

  static final class WatchSys : WidgetSystem {
    int calls = 0;
    bool requestPass = false;

    override bool onModelsChanged(ref WidgetSystemContext ctx) {
      calls++;
      return requestPass;
    }
  }

  auto ui = new UiSystemImpl(null);
  ModelStore store = ui.getModelStore();
  auto s1 = new WatchSys();
  s1.requestPass = true;
  auto s2 = new WatchSys();
  ui.registerWidgetSystem(s1);
  ui.registerWidgetSystem(s2);

  auto sharedH = store.createShared!SModel();
  store.watchSystem(sharedH.getSlotId(), s1);
  store.watchSystem(sharedH.getSlotId(), s2);

  auto pipeline = ui.getSystemPipeline();
  assert(pipeline.runSystemModelsChanged(s1, null));
  assert(s1.calls == 1);
  assert(!pipeline.runSystemModelsChanged(s2, null));
  assert(s2.calls == 1);

  ui.unregisterWidgetSystem(s1);
  assert(!pipeline.runSystemModelsChanged(s1, null));
  assert(s1.calls == 1);

  SmallBuffer!(Controller, 16) obsCtrls;
  SmallBuffer!(ViewWatch, 16) obsViews;
  SmallBuffer!(WidgetSystem, 8) obsSystems;
  const uint[1] slotIdx = [sharedH.getSlotId().index];
  store.collectDirtyObservers(slotIdx[], obsCtrls, obsViews, obsSystems);
  assert(obsSystems.length == 1);
  assert(obsSystems[0] is s2);
}

// Selective controller wakeup: only controllers subscribed to a dirty slot
// receive onModelsChanged(), and legacy update() is not invoked.
unittest {
  import yguilib.model : VersionedModel;
  import yguilib.model_store : ModelStore;

  static class WakeModel : VersionedModel {
    int val;
  }

  static final class WatchCtrl : DefaultController {
    int modelChanges = 0;
    int legacyUpdates = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override void onModelsChanged() {
      modelChanges++;
    }

    override Effects update() {
      legacyUpdates++;
      return Effects();
    }
  }

  auto ui = new UiSystemImpl(null);
  ModelStore store = ui.getModelStore();
  auto ctrlA = new WatchCtrl(ui);
  auto ctrlB = new WatchCtrl(ui);
  auto ctrlC = new WatchCtrl(ui);
  ui.pushController(ctrlA);
  ui.pushController(ctrlB);
  ui.pushController(ctrlC);

  auto m1 = store.createShared!WakeModel();
  auto m2 = store.createShared!WakeModel();
  store.watchController(m1.getSlotId(), ctrlA);
  store.watchController(m2.getSlotId(), ctrlB);

  m1.mutate((WakeModel m) { m.val = 1; });
  assert(ui.stepForTest());

  assert(ctrlA.modelChanges == 1);
  assert(ctrlB.modelChanges == 0);
  assert(ctrlC.modelChanges == 0);
  assert(ctrlA.legacyUpdates == 0);
  assert(ctrlB.legacyUpdates == 0);
  assert(ctrlC.legacyUpdates == 0);
}

// Multi-pass convergence: m1 -> A -> m2 -> B -> m3 -> view converges in one
// stepForTest() and invokes the view callback once.
unittest {
  import yguilib.model : VersionedModel;
  import yguilib.model_store : ModelHandle, ModelStore;

  static class ChainModel : VersionedModel {
    int val;
  }

  static final class ForwardCtrl : DefaultController {
    ModelHandle!ChainModel src;
    ModelHandle!ChainModel dst;
    int calls = 0;

    this(UiSystem ui, ModelHandle!ChainModel src, ModelHandle!ChainModel dst) {
      super(ui);
      this.src = src;
      this.dst = dst;
    }

    override void onModelsChanged() {
      calls++;
      const int nextVal = src.get().val + 1;
      dst.mutate((ChainModel m) { m.val = nextVal; });
    }
  }

  auto ui = new UiSystemImpl(null);
  ModelStore store = ui.getModelStore();
  auto m1 = store.createShared!ChainModel();
  auto m2 = store.createShared!ChainModel();
  auto m3 = store.createShared!ChainModel();

  auto ctrlA = new ForwardCtrl(ui, m1, m2);
  auto ctrlB = new ForwardCtrl(ui, m2, m3);
  ui.pushController(ctrlA);
  ui.pushController(ctrlB);
  store.watchController(m1.getSlotId(), ctrlA);
  store.watchController(m2.getSlotId(), ctrlB);

  int viewCalls = 0;
  int seenVal = -1;
  store.watchSystemView(m3.getSlotId(), () {
    viewCalls++;
    seenVal = m3.get().val;
  });

  m1.mutate((ChainModel m) { m.val = 10; });
  assert(ui.stepForTest());

  assert(ctrlA.calls == 1);
  assert(ctrlB.calls == 1);
  assert(m3.get().val == 12);
  assert(viewCalls == 1);
  assert(seenVal == 12);
}

// Cycle detection: cyclic controller writes assert after maxSyncPasses in
// debug builds.
unittest {
  debug {
    import core.exception : AssertError;
    import std.exception : collectException;
    import std.string : indexOf;
    import yguilib.model : VersionedModel;
    import yguilib.model_store : ModelHandle, ModelStore;

    static class CycleModel : VersionedModel {
      int val;
    }

    static final class PingPongCtrl : DefaultController {
      ModelHandle!CycleModel dst;

      this(UiSystem ui, ModelHandle!CycleModel dst) {
        super(ui);
        this.dst = dst;
      }

      override void onModelsChanged() {
        dst.mutate((CycleModel m) { m.val++; });
      }
    }

    auto ui = new UiSystemImpl(null);
    ModelStore store = ui.getModelStore();
    auto m1 = store.createShared!CycleModel();
    auto m2 = store.createShared!CycleModel();

    auto ctrlA = new PingPongCtrl(ui, m2);
    auto ctrlB = new PingPongCtrl(ui, m1);
    ui.pushController(ctrlA);
    ui.pushController(ctrlB);
    store.watchController(m1.getSlotId(), ctrlA);
    store.watchController(m2.getSlotId(), ctrlB);

    m1.mutate((CycleModel m) { m.val = 1; });
    auto err = collectException!AssertError(ui.stepForTest());
    assert(err !is null);
    assert(err.msg.indexOf("Cyclic model update") >= 0);
  }
}

// Same-step convergence after onTimer and onFrame: model committed during
// timed callbacks wakes subscribed controller, system, and view in the same
// stepForTest().
unittest {
  import yguilib.model : VersionedModel;
  import yguilib.model_store : ModelHandle, ModelStore;
  import yguilib.timers : displayFps;
  import yguilib.widgets.system : WidgetSystemContext;

  static class TimedModel : VersionedModel {
    int count;
  }

  static final class CommitCtrl : DefaultController {
    ModelHandle!TimedModel model;
    int timerCalls = 0;
    int frameCalls = 0;

    this(UiSystem ui, ModelHandle!TimedModel model) {
      super(ui);
      this.model = model;
    }

    override Effects onTimer(TimerId id, float dt) {
      timerCalls++;
      model.mutate((TimedModel m) { m.count++; });
      return Effects();
    }

    override Effects onFrame(in FrameTime time) {
      frameCalls++;
      model.mutate((TimedModel m) { m.count++; });
      return Effects();
    }
  }

  static final class ObserverCtrl : DefaultController {
    int calls = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override void onModelsChanged() {
      calls++;
    }
  }

  static final class ObserverSys : WidgetSystem {
    int calls = 0;

    override bool onModelsChanged(ref WidgetSystemContext ctx) {
      calls++;
      return false;
    }
  }

  auto ui = new UiSystemImpl(null);
  long fakeNowNs = 1_000_000_000L;
  ui.timerClock(() => fakeNowNs);

  ModelStore store = ui.getModelStore();
  auto model = store.createShared!TimedModel();
  auto producer = new CommitCtrl(ui, model);
  auto observer = new ObserverCtrl(ui);
  auto obsSys = new ObserverSys();
  ui.pushController(producer);
  ui.pushController(observer);
  ui.registerWidgetSystem(obsSys);

  int viewCalls = 0;
  store.watchController(model.getSlotId(), observer);
  store.watchSystem(model.getSlotId(), obsSys);
  store.watchSystemView(model.getSlotId(), () { viewCalls++; });

  // Timer commit converges in the same step.
  ui.startControllerTimer(producer, 16, TimerMode.oneShot);
  fakeNowNs += 16_000_000L;
  assert(ui.stepForTest());
  assert(producer.timerCalls == 1);
  assert(observer.calls == 1);
  assert(obsSys.calls == 1);
  assert(viewCalls == 1);

  // Frame commit converges in the same step.
  ui.requestControllerFrame(producer, displayFps);
  fakeNowNs += 16_000_000L;
  assert(ui.stepForTest());
  assert(producer.frameCalls == 1);
  assert(observer.calls == 2);
  assert(obsSys.calls == 2);
  assert(viewCalls == 2);
}

// Phase 3 write guard: committing a ModelStore-registered model inside
// Controller.updateView() or a ViewWatch callback throws AssertError in debug.
unittest {
  debug {
    import core.exception : AssertError;
    import std.exception : assertThrown;
    import yguilib.model : VersionedModel;
    import yguilib.model_store : ModelHandle, ModelStore;

    static class GuardModel : VersionedModel {
      int val;
    }

    static final class BadViewCtrl : DefaultController {
      ModelHandle!GuardModel model;

      this(UiSystem ui, ModelHandle!GuardModel model) {
        super(ui);
        this.model = model;
      }

      override Effects update() {
        return Effects.withView();
      }

      override void updateView() {
        model.mutate((GuardModel m) { m.val++; });
      }
    }

    // Case 1: Controller.updateView() commits a registered model.
    {
      auto ui = new UiSystemImpl(null);
      ModelStore store = ui.getModelStore();
      auto m = store.createShared!GuardModel();
      ui.pushController(new BadViewCtrl(ui, m));
      ui.sendAppEvent(AppEvent.makeNoRepeat(AppEvent.Kind.update));
      assertThrown!AssertError(ui.stepForTest());
    }

    // Case 2: ViewWatch callback commits a registered model.
    {
      auto ui = new UiSystemImpl(null);
      ModelStore store = ui.getModelStore();
      auto m = store.createShared!GuardModel();
      store.watchSystemView(m.getSlotId(), () {
        m.mutate((GuardModel gm) { gm.val++; });
      });
      m.mutate((GuardModel gm) { gm.val = 1; });
      assertThrown!AssertError(ui.stepForTest());
    }
  }
}

// View callback deduplication and stale-owner skip: a view watching m1 and m2
// with the same callback runs once when both commit; callbacks whose Widget
// owner is released or Controller owner is removed before Phase 3 are skipped.
unittest {
  import yguilib.model : VersionedModel;
  import yguilib.model_store : ModelStore;

  static class ViewModel : VersionedModel {
    int val;
  }

  static final class RemoverCtrl : DefaultController {
    UiSystem ui;
    Widget targetWidget;
    Controller targetCtrl;

    this(UiSystem ui, Widget targetWidget, Controller targetCtrl) {
      super(ui);
      this.ui = ui;
      this.targetWidget = targetWidget;
      this.targetCtrl = targetCtrl;
    }

    override void onModelsChanged() {
      ui.releaseWidget(targetWidget);
      ui.removeController(targetCtrl);
    }
  }

  auto ui = new UiSystemImpl(null);
  ModelStore store = ui.getModelStore();
  auto m1 = store.createShared!ViewModel();
  auto m2 = store.createShared!ViewModel();

  int dedupCalls = 0;
  void delegate() dedupCb = () { dedupCalls++; };
  store.watchSystemView(m1.getSlotId(), dedupCb);
  store.watchSystemView(m2.getSlotId(), dedupCb);

  Widget ownedW = ui.makeWidget();
  auto ownedC = new DefaultController(ui);
  ui.pushController(ownedC);
  int staleWidgetCalls = 0;
  int staleCtrlCalls = 0;
  store.watchWidgetView(m1.getSlotId(), ownedW, () { staleWidgetCalls++; });
  store.watchControllerView(m1.getSlotId(), ownedC, () { staleCtrlCalls++; });

  auto remover = new RemoverCtrl(ui, ownedW, ownedC);
  ui.pushController(remover);
  store.watchController(m1.getSlotId(), remover);

  m1.mutate((ViewModel m) { m.val = 1; });
  m2.mutate((ViewModel m) { m.val = 2; });
  assert(ui.stepForTest());

  assert(dedupCalls == 1);
  assert(staleWidgetCalls == 0);
  assert(staleCtrlCalls == 0);
}

// Idle sleep timeout: -1 when clean, 0 when a registered model is dirty, and
// -1 again after stepForTest().
unittest {
  import yguilib.model : VersionedModel;
  import yguilib.model_store : ModelStore;

  static class IdleModel : VersionedModel {
    int val;
  }

  auto ui = new UiSystemImpl(null);
  ModelStore store = ui.getModelStore();
  auto m = store.createShared!IdleModel();

  assert(ui.getNextWaitTimeoutMs() == -1);
  m.mutate((IdleModel im) { im.val = 1; });
  assert(ui.getNextWaitTimeoutMs() == 0);
  assert(ui.hasPendingQueuedWork());
  assert(ui.stepForTest());
  assert(ui.getNextWaitTimeoutMs() == -1);
}

// Subscribed WidgetSystem.onModelsChanged fires only when its watched slot
// commits, and returning true triggers updateAndRender even on a clean tree.
unittest {
  import yguilib.model : VersionedModel;
  import yguilib.model_store : ModelStore;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;

  static class SysSyncModel : VersionedModel {
    int val;
  }

  static final class CountingSyncSys : WidgetSystem {
    int modelCalls = 0;
    int preLayoutCalls = 0;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.preLayout;
    }

    override bool onModelsChanged(ref WidgetSystemContext ctx) {
      modelCalls++;
      return true;
    }

    override void preLayout(ref WidgetSystemContext ctx) {
      preLayoutCalls++;
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(200, 200, "test_sys_models_changed");
  win.create();
  scope (exit) win.destroy();

  auto ui = new UiSystemImpl(win);
  auto root = new Widget(ui.nextWidgetId());
  root.rect = RectF(0, 0, 200, 200);
  win.rootWidget = root;

  auto sys = new CountingSyncSys();
  ui.registerWidgetSystem(sys);
  ui.getSystemPipeline().updateAndRender(win);
  assert(sys.preLayoutCalls == 1);
  assert(sys.modelCalls == 0);

  ModelStore store = ui.getModelStore();
  auto watched = store.createShared!SysSyncModel();
  auto unwatched = store.createShared!SysSyncModel();
  store.watchSystem(watched.getSlotId(), sys);

  // Committing unwatched slot does not invoke onModelsChanged or preLayout.
  unwatched.mutate((SysSyncModel m) { m.val = 1; });
  assert(ui.stepForTest());
  assert(sys.modelCalls == 0);
  assert(sys.preLayoutCalls == 1);

  // Committing watched slot invokes onModelsChanged; returning true triggers
  // a pipeline pass on the otherwise clean tree.
  watched.mutate((SysSyncModel m) { m.val = 2; });
  assert(ui.stepForTest());
  assert(sys.modelCalls == 1);
  assert(sys.preLayoutCalls == 2);
}

// CommandStateModel wakeup on clean tree: disabling or checking a command
// wakes PressActionSystem, updates the bound button, and triggers a render
// pass even when the widget tree is completely clean.
unittest {
  import yguilib.commands.registry : CommandDef, CommandInfo;
  import yguilib.controls.button : ButtonBuilder;
  import yguilib.controls.options : ActivationOptions;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;

  struct CmdTestSet {
    CommandDef action;
    CommandDef toggle;
  }

  static final class RenderSpy : WidgetSystem {
    int renders = 0;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.render;
    }

    override void render(ref WidgetSystemContext ctx) {
      renders++;
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(200, 120, "test_cmd_state_wakeup");
  win.create();
  scope (exit) win.destroy();

  auto ui = new UiSystemImpl(win);
  const cmds = ui.getCommands().registerSet!CmdTestSet("cmdwake", [
    CommandInfo("action", "Action", false),
    CommandInfo("toggle", "Toggle", true),
  ]);
  auto root = new Widget(ui.nextWidgetId());
  root.rect = RectF(0, 0, 200, 120);
  win.rootWidget = root;

  ButtonBuilder ab;
  Widget actionBtn = ab.text("Act")
    .activation(ActivationOptions.fromCommand(cmds.action))
    .build(ui, root, RectF(10, 10, 80, 30));
  ButtonBuilder tb;
  Widget toggleBtn = tb.text("Tog")
    .activation(ActivationOptions.fromCommand(cmds.toggle))
    .build(ui, root, RectF(10, 50, 80, 30));

  auto spy = new RenderSpy();
  ui.registerWidgetSystem(spy);
  ui.getSystemPipeline().updateAndRender(win);
  assert(!root.isTreeDirty());
  assert(actionBtn.inputEnabled);
  assert(!toggleBtn.components.stateLook.isChecked);

  // Disable command on a clean tree.
  int prevRenders = spy.renders;
  ui.getCommands().getStateModel().setEnabled(cmds.action.id, false);
  assert(ui.stepForTest());
  assert(!actionBtn.inputEnabled);
  assert(spy.renders == prevRenders + 1);
  assert(!root.isTreeDirty());

  // Check command on a clean tree.
  prevRenders = spy.renders;
  ui.getCommands().getStateModel().setChecked(cmds.toggle.id, true);
  assert(ui.stepForTest());
  assert(toggleBtn.components.stateLook.isChecked);
  assert(spy.renders == prevRenders + 1);
  assert(!root.isTreeDirty());
}

// System models (ThemeModel, UiSettingsModel, CommandStateModel,
// CommandBindingsModel) are registered in ModelStore, discoverable via
// findSystemSlot!T(), and wake subscribed controllers and views.
unittest {
  import yguilib.commands.registry : CommandBindingsModel, CommandDef,
    CommandInfo, CommandStateModel, InputBinding, InputTrigger;
  import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
  import yguilib.model_store : ModelStore;
  import yguilib.settings : MouseOpenAction, UiSettingsModel;
  import yguilib.theme : ThemeKind, ThemeModel;

  struct SysCmdSet {
    CommandDef ping;
  }

  static final class WatchCtrl : DefaultController {
    int modelCalls = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override void onModelsChanged() {
      modelCalls++;
    }
  }

  auto ui = new UiSystemImpl(null);
  ModelStore store = ui.getModelStore();

  assert(ui.getTheme().isRegisteredInStore());
  assert(ui.getSettings().isRegisteredInStore());
  assert(ui.getCommands().getStateModel().isRegisteredInStore());
  assert(ui.getCommands().getBindingsModel().isRegisteredInStore());

  const themeSlot = store.findSystemSlot!ThemeModel();
  const settingsSlot = store.findSystemSlot!UiSettingsModel();
  const cmdStateSlot = store.findSystemSlot!CommandStateModel();
  const cmdBindSlot = store.findSystemSlot!CommandBindingsModel();
  assert(!themeSlot.isNull);
  assert(!settingsSlot.isNull);
  assert(!cmdStateSlot.isNull);
  assert(!cmdBindSlot.isNull);

  const cmds = ui.getCommands().registerSet!SysCmdSet("sysvis", [
    CommandInfo("ping", "Ping", false),
  ]);

  auto ctrl = new WatchCtrl(ui);
  ui.pushController(ctrl);
  store.watchController(themeSlot, ctrl);
  store.watchController(settingsSlot, ctrl);
  store.watchController(cmdStateSlot, ctrl);
  store.watchController(cmdBindSlot, ctrl);

  int viewCalls = 0;
  store.watchSystemView(themeSlot, () { viewCalls++; });
  store.watchSystemView(settingsSlot, () { viewCalls++; });
  store.watchSystemView(cmdStateSlot, () { viewCalls++; });
  store.watchSystemView(cmdBindSlot, () { viewCalls++; });

  ui.getTheme().setKind(ThemeKind.dark);
  assert(ui.stepForTest());
  assert(ctrl.modelCalls == 1 && viewCalls == 1);

  ui.getSettings().setMouseOpenAction(MouseOpenAction.singleClick);
  assert(ui.stepForTest());
  assert(ctrl.modelCalls == 2 && viewCalls == 2);

  ui.getCommands().getStateModel().setEnabled(cmds.ping.id, false);
  assert(ui.stepForTest());
  assert(ctrl.modelCalls == 3 && viewCalls == 3);

  const chord = KeyChord(Keycode.p, Scancode.p, Keymod.none);
  const binding = InputBinding(
    InputTrigger.fromKey(chord), cmds.ping.id, "", false, false
  );
  ui.getCommands().rebindCommand(binding, false);
  assert(ui.stepForTest());
  assert(ctrl.modelCalls == 4 && viewCalls == 4);
}

// Theme set before mainEventLoop() runs onThemeChanged and sets clear color
// before frame 0 renders.
unittest {
  import yguilib.style : darkPalette;
  import yguilib.theme : ColorRole, ThemeKind;
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;

  static final class ThemeSpy : WidgetSystem {
    int themeChanges = 0;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.none;
    }

    override void onThemeChanged(ref WidgetSystemContext ctx) {
      themeChanges++;
    }
  }

  auto win = new Window(120, 80, "test_theme_before_loop");
  auto ui = new UiSystemImpl(win);
  auto spy = new ThemeSpy();
  ui.registerWidgetSystem(spy);
  ui.getTheme().setKind(ThemeKind.dark);
  ui.sendAppEvent(AppEvent(AppEvent.Kind.appQuit));
  ui.mainEventLoop();
  assert(spy.themeChanges == 1);
  assert(
    win.getClearColor() == darkPalette.colorFromRole(ColorRole.windowBg)
  );
}

// Registered SwitcherModel & TextEditModel wake their systems via
// onModelsChanged on a clean tree without Effects.update; hover
// (requestSystemUpdate) runs StateLookSystem only.
unittest {
  import yguilib.controls.text_input : TextInputBuilder;
  import yguilib.model : ModelTracker;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.switcher_comp : SwitcherModel;
  import yguilib.widgets.system : SystemPhase, WidgetSystemContext;
  import yguilib.widgets.text_edit_comp : TextEditModel;

  static final class UpdateSpy : WidgetSystem {
    int updates = 0;

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.update;
    }

    override void update(ref WidgetSystemContext ctx) {
      updates++;
    }
  }

  static final class CtrlSpy : DefaultController {
    int updates = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override Effects update() {
      updates++;
      return Effects();
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(300, 200, "test_sw_te_model_wakeup");
  win.create();
  scope (exit) win.destroy();

  auto ui = new UiSystemImpl(win);
  auto root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 300, 200))
    .build();
  win.rootWidget = root;

  auto swModel = new SwitcherModel();
  swModel.selectNone = true;
  ui.getModelStore().registerForWidget(root, swModel);
  auto swTracker = ModelTracker!SwitcherModel(swModel);

  auto box = WidgetBuilder.make(ui)
    .parent(root)
    .name("swBox")
    .rect(RectF(0, 0, 120, 60))
    .switcher(swTracker)
    .switcherHideWhenEmpty(true)
    .build();
  auto childA = WidgetBuilder.make(ui)
    .parent(box)
    .name("childA")
    .rect(RectF(0, 0, 120, 60))
    .build();

  auto teModel = new TextEditModel();
  teModel.text = "alpha";
  ui.getModelStore().registerForWidget(root, teModel);
  auto teTracker = ModelTracker!TextEditModel(teModel);

  TextInputBuilder tb;
  auto edit = tb.name("edit")
    .tracker(teTracker)
    .contextMenu(false)
    .build(ui, root, RectF(0, 80, 120, 30));

  auto sysSpy = new UpdateSpy();
  ui.registerWidgetSystem(sysSpy);
  auto ctrlSpy = new CtrlSpy(ui);
  ui.pushController(ctrlSpy);

  ui.getSystemPipeline().updateAndRender(win);
  assert(!box.visible && !childA.visible);
  assert(edit.components.textEdit.getDisplayText() == "alpha");
  assert(!root.isTreeDirty());

  // 1. Committing SwitcherModel reveals hideWhenEmpty switcher in one step.
  auto sm = swTracker.edit();
  sm.selectName("childA");
  swTracker.commit(sm);
  assert(ui.stepForTest());
  assert(box.visible && childA.visible);
  assert(ctrlSpy.updates == 0);
  assert(!root.isTreeDirty());

  // 2. Committing TextEditModel refreshes the widget in one step.
  auto tm = teTracker.edit();
  tm.text = "beta";
  tm.cursor = 4;
  tm.selStart = 4;
  tm.selEnd = 4;
  teTracker.commit(tm);
  assert(ui.stepForTest());
  assert(edit.components.textEdit.getDisplayText() == "beta");
  assert(ctrlSpy.updates == 0);
  assert(!root.isTreeDirty());

  // 3. Hover (requestSystemUpdate) wakes StateLookSystem only.
  const int prevSysUpdates = sysSpy.updates;
  ui.requestSystemUpdate();
  assert(ui.stepForTest());
  assert(sysSpy.updates == prevSysUpdates + 1);
  assert(ctrlSpy.updates == 0);
}

// ui.requestQuit() stops remaining callbacks in handleEvent, onModelsChanged,
// onTimer, and onFrame, returning false from runStepWithoutWait().
unittest {
  import yguilib.model : VersionedModel;
  import yguilib.timers : displayFps;

  static final class QuitModel : VersionedModel {
    int v = 0;
  }

  static final class QuitCtrl : DefaultController {
    string mode;
    int* calls;
    bool didQuit = false;
    TimerId tid;

    this(UiSystem ui, string mode, int* calls) {
      assert(ui !is null);
      assert(calls !is null);
      super(ui);
      this.mode = mode;
      this.calls = calls;
    }

    override HandleResult handleEvent(AppEvent ev) {
      (*calls)++;
      if (mode == "handleEvent" && !didQuit) {
        didQuit = true;
        getUiSystem().requestQuit();
      }
      return HandleResult.nothing();
    }

    override void onModelsChanged() {
      (*calls)++;
      if (mode == "onModelsChanged" && !didQuit) {
        didQuit = true;
        getUiSystem().requestQuit();
      }
    }

    override Effects onTimer(TimerId id, float dt) {
      (*calls)++;
      if (mode == "onTimer" && !didQuit) {
        didQuit = true;
        getUiSystem().requestQuit();
      }
      return Effects();
    }

    override Effects onFrame(in FrameTime time) {
      (*calls)++;
      if (mode == "onFrame" && !didQuit) {
        didQuit = true;
        getUiSystem().requestQuit();
      }
      return Effects();
    }
  }

  // handleEvent
  {
    auto ui = new UiSystemImpl(null);
    int calls = 0;
    ui.pushController(new QuitCtrl(ui, "other", &calls));
    ui.pushController(new QuitCtrl(ui, "handleEvent", &calls));
    const ev = ui.getEvents().register("test.reqQuit.ev");
    ui.sendAppEvent(AppEvent.userEvent(AppEvent.UserData(ev)));
    assert(!ui.stepForTest());
    assert(calls == 1);
  }

  // onModelsChanged
  {
    auto ui = new UiSystemImpl(null);
    int calls = 0;
    auto cOld = new QuitCtrl(ui, "other", &calls);
    auto cNew = new QuitCtrl(ui, "onModelsChanged", &calls);
    ui.pushController(cOld);
    ui.pushController(cNew);
    auto h = ui.getModelStore().createShared!QuitModel();
    ui.getModelStore().watchController(h.getSlotId(), cOld);
    ui.getModelStore().watchController(h.getSlotId(), cNew);
    h.mutate((QuitModel m) { m.v = 1; });
    assert(!ui.stepForTest());
    assert(calls == 1);
  }

  // onTimer
  {
    auto ui = new UiSystemImpl(null);
    long fakeNowNs = 1_000_000_000L;
    ui.timerClock(() => fakeNowNs);
    int calls = 0;
    auto c1 = new QuitCtrl(ui, "onTimer", &calls);
    auto c2 = new QuitCtrl(ui, "other", &calls);
    ui.pushController(c1);
    ui.pushController(c2);
    ui.startControllerTimer(c1, 10, TimerMode.oneShot);
    ui.startControllerTimer(c2, 10, TimerMode.oneShot);
    fakeNowNs += 20_000_000L;
    assert(!ui.stepForTest());
    assert(calls == 1);
  }

  // onFrame
  {
    auto ui = new UiSystemImpl(null);
    long fakeNowNs = 1_000_000_000L;
    ui.timerClock(() => fakeNowNs);
    int calls = 0;
    auto c1 = new QuitCtrl(ui, "onFrame", &calls);
    auto c2 = new QuitCtrl(ui, "other", &calls);
    ui.pushController(c1);
    ui.pushController(c2);
    ui.requestControllerFrame(c1, displayFps);
    ui.requestControllerFrame(c2, displayFps);
    fakeNowNs += 20_000_000L;
    assert(!ui.stepForTest());
    assert(calls == 1);
  }
}

// ui.getInputState() commits and notifies ModelStore watchers on context,
// capture, and focus changes.
unittest {
  import yguilib.widgets.input_comp : Focus, ViewportCapture;

  static final class WatchCtrl : DefaultController {
    int changes = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override void onModelsChanged() {
      changes++;
    }
  }

  auto ui = new UiSystemImpl(null);
  auto watcher = new WatchCtrl(ui);
  ui.pushController(watcher);
  auto state = ui.getInputState();
  ui.getModelStore().watchController(state.getSlotId(), watcher);
  ui.stepForTest();
  watcher.changes = 0;

  // Push / pop input context.
  ui.pushInputContext("customCtx", true);
  assert(state.hasBlockingInputContext());
  assert(ui.stepForTest());
  assert(watcher.changes == 1);

  assert(ui.popInputContext("customCtx"));
  assert(!state.hasBlockingInputContext());
  assert(ui.stepForTest());
  assert(watcher.changes == 2);

  // Focus change via FocusSystem.
  auto root = ui.makeWidget();
  auto child = ui.makeWidget();
  child.components.focus = new Focus();
  root.addChild(child);
  ui.focusWidget(child);
  assert(state.hasFocusedWidget());
  assert(state.getInputMode() == InputMode.widgetFocus);
  assert(ui.stepForTest());
  assert(watcher.changes == 3);

  ui.clearFocus();
  assert(!state.hasFocusedWidget());
  assert(ui.stepForTest());
  assert(watcher.changes == 4);

  // Enter / leave capture mode.
  child.components.viewportCapture = new ViewportCapture();
  ui.enterCapturedMode(child);
  assert(state.isViewportCaptured());
  assert(state.getInputMode() == InputMode.capturedViewport);
  assert(ui.stepForTest());
  assert(watcher.changes == 5);

  ui.leaveCapturedMode();
  assert(!state.isViewportCaptured());
  assert(ui.stepForTest());
  assert(watcher.changes == 6);
}

// ui.getWindowMetrics() commits and notifies ModelStore watchers on resize,
// scale change, fullscreen events, and setFullscreen().
unittest {
  static final class MetricsWatcher : DefaultController {
    int changes = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override void onModelsChanged() {
      changes++;
    }
  }

  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_metrics_model");
  win.create();
  scope (exit) win.destroy();

  auto ui = new UiSystemImpl(win);
  auto watcher = new MetricsWatcher(ui);
  ui.pushController(watcher);
  auto metrics = ui.getWindowMetrics();
  ui.getModelStore().watchController(metrics.getSlotId(), watcher);
  ui.stepForTest();
  watcher.changes = 0;

  ui.sendAppEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowResized,
    AppEvent.WindowData(win.id, 640, 480, 1.0f)
  ));
  assert(ui.stepForTest());
  assert(metrics.getPixelWidth() == 640);
  assert(metrics.getPixelHeight() == 480);
  assert(watcher.changes == 1);

  ui.sendAppEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowDisplayScaleChanged,
    AppEvent.WindowData(win.id, 640, 480, 2.0f)
  ));
  assert(ui.stepForTest());
  assert(metrics.getDisplayScaling() == 2.0f);
  assert(watcher.changes == 2);

  ui.sendAppEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowEnterFullscreen,
    AppEvent.WindowData(win.id, 1280, 720, 2.0f)
  ));
  assert(ui.stepForTest());
  assert(metrics.isFullscreen());
  assert(watcher.changes == 3);

  ui.sendAppEvent(AppEvent.windowEvent(
    AppEvent.Kind.windowLeaveFullscreen,
    AppEvent.WindowData(win.id, 640, 480, 2.0f)
  ));
  assert(ui.stepForTest());
  assert(!metrics.isFullscreen());
  assert(watcher.changes == 4);

  ui.setFullscreen(true);
  assert(metrics.isFullscreen());
  assert(ui.stepForTest());
  assert(watcher.changes == 5);
}

// Phase 03: Kind.update no longer broadcasts updateView() on
// WidgetViewControllerBase, and committing a control model wakes only that
// control's view callback.
unittest {
  import yguilib.controls.scrollbars : registerScrollbars, ScrollbarBuilder,
    ScrollbarModel, ScrollbarWidgetView, scrollbarWidgetViewName;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.widget_view : findWidgetView,
    WidgetViewControllerBase;

  static final class SpyViewController : WidgetViewControllerBase {
    int updateCalls = 0;
    int updateViewCalls = 0;

    this(UiSystem ui) {
      super(ui);
    }

    override Effects update() {
      updateCalls++;
      return super.update();
    }

    override void updateView() {
      updateViewCalls++;
      super.updateView();
    }
  }

  auto ui = new UiSystemImpl(null);
  auto sbCtrl = registerScrollbars(ui);
  ui.pushController(sbCtrl);
  auto spy = new SpyViewController(ui);
  ui.pushController(spy);

  auto sbView = findWidgetView!ScrollbarWidgetView(
    ui, scrollbarWidgetViewName
  );
  assert(sbView !is null);

  auto m1 = new ScrollbarModel().withRange(0, 100).withValue(0);
  auto m2 = new ScrollbarModel().withRange(0, 100).withValue(0);
  auto h1 = ui.getModelStore().registerShared(m1);
  auto h2 = ui.getModelStore().registerShared(m2);

  ScrollbarBuilder b1;
  Widget sb1 = b1.name("sb1").modelHandle(h1)
    .build(ui, null, RectF(0, 0, 200, 20));
  ScrollbarBuilder b2;
  Widget sb2 = b2.name("sb2").modelHandle(h2)
    .build(ui, null, RectF(0, 0, 200, 20));
  assert(sbView.isWidgetRegistered(sb1));
  assert(sbView.isWidgetRegistered(sb2));

  int sb1Wakes = 0;
  int sb2Wakes = 0;
  ui.getModelStore().watchWidgetView(h1.getSlotId(), sb1, () { sb1Wakes++; });
  ui.getModelStore().watchWidgetView(h2.getSlotId(), sb2, () { sb2Wakes++; });

  // Kind.update calls update(), which returns Effects() (no updateView()).
  ui.sendAppEvent(AppEvent.makeNoRepeat(AppEvent.Kind.update));
  assert(ui.stepForTest());
  assert(spy.updateCalls == 1);
  assert(spy.updateViewCalls == 0);
  assert(sb1Wakes == 0 && sb2Wakes == 0);

  // Committing m1 wakes ONLY sb1's view callback, not sb2's or updateView().
  h1.mutate((ScrollbarModel m) { m.withValue(50); });
  assert(ui.stepForTest());
  assert(sb1Wakes == 1);
  assert(sb2Wakes == 0);
  assert(spy.updateViewCalls == 0);
}
