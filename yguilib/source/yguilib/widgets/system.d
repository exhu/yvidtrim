module yguilib.widgets.system;

import yguilib.controller : Controller;
import yguilib.events.app_event : AppEvent;
import yguilib.model_store : ModelStore;
import yguilib.render.renderer : Renderer;
import yguilib.style : lightContrastPalette;
import yguilib.theme : ControlLook, ThemeModel, ThemePalette;
import yguilib.timers : FrameTime, invalidTimerId, TimerId, TimerMode;
import yguilib.uisystem : FocusControl, UiRegistry;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.visible : VisibleWidget, VisibleWidgets;
import yguilib.window : Window;

/// Narrow host interface providing UI-system services needed by WidgetSystems:
/// `sendAppEvent`, main-thread timers, the text clipboard, view registries
/// (`UiRegistry`), explicit focus (`FocusControl`) and the theme.
interface WidgetSystemHost : UiRegistry, FocusControl {
  /// Posts `ev` to the event queue (callable from any thread).
  void sendAppEvent(AppEvent ev);

  /**
   * Requests Phase 2 `SystemPhase.update` on widget systems without waking
   * controllers (used for widget-internal state such as hover/press changes
   * watched by `StateLookSystem`). Main-thread only.
   */
  void requestSystemUpdate();

  /// Returns the current theme (never null). `getTheme().colorFrom(c)` gives
  /// the color to draw; `setKind` switches the theme. Main-thread only.
  ThemeModel getTheme();

  /// Returns this host's `ModelStore` (allowed to be null only in minimal
  /// isolated test doubles; non-null in `UiSystemImpl` and
  /// `MockWidgetSystemHost`). Main-thread only.
  ModelStore getModelStore();

  /// Puts UTF-8 `text` on the system text clipboard; empty text clears it.
  /// Headless (no main window) systems use an in-process clipboard.
  /// Main-thread only.
  void setClipboardText(string text);
  /// Returns the clipboard text, or null when it is empty or not text.
  string getClipboardText();

  /**
   * Starts a timer owned by `target` (must not be null), firing on the main
   * thread during Phase 2b of the event loop (after Phase 1 input drain and
   * Phase 2a model-sync `update()`, and before Phase 3 `updateView()` and
   * rendering).
   *
   * When due in Phase 2b, `UiSystem` calls `target.onTimer(id, dt)`. If it
   * returns `true`, `target.updateView()` is scheduled for Phase 3.
   * Automatically cancelled when `target` is popped from the controller
   * list (`UiSystem.popController`).
   *
   * Note: Timers are not deduplicated per `target`. Calling this multiple
   * times for the same owner registers independent timers; if multiple are
   * due in the same event-loop step, `onTimer` is called independently for
   * each due timer `(id, dt)`. Calling `startControllerTimer()` /
   * `stopTimer()` from inside `onTimer()` is safe.
   */
  TimerId startControllerTimer(
    Controller target,
    uint intervalMs,
    TimerMode mode
  );

  /**
   * Starts a timer owned by `target` (must not be null), firing on the main
   * thread during Phase 2b of the event loop.
   *
   * When due in Phase 2b, `UiSystem` calls `target.onTimer(ctx, id, dt)`
   * regardless of `SystemPhase` flags, before Phase 3 layout and rendering.
   * Automatically cancelled when `target` is unregistered via
   * `unregisterWidgetSystem()`.
   */
  TimerId startSystemTimer(
    WidgetSystem target,
    uint intervalMs,
    TimerMode mode
  );

  /// Cancels an active timer. Passing `invalidTimerId` (0) or an already
  /// stopped/expired ID is a safe no-op.
  void stopTimer(TimerId id);

  /// Returns `true` if `id` refers to a currently active timer.
  bool isTimerActive(TimerId id) const;

  /**
   * Requests one call of `target.onFrame(time)` (`target` must not be null)
   * before the next displayed frame, in Phase 2b after the due timers.
   *
   * For smooth, short animations: all requested frames share one time and one
   * render. Request again from `onFrame` to continue; without a request the
   * event loop sleeps. Repeated requests for one frame are merged. `maxFps`
   * limits the rate; `displayFps` follows the display.
   *
   * Slow or long-running changes (spinner, caret blink) and real deadlines
   * should use a timer, as every frame redraws the window.
   * Cancelled when `target` is popped (`UiSystem.popController`).
   */
  void requestControllerFrame(Controller target, uint maxFps);

  /// Same as `requestControllerFrame` for `target.onFrame(ctx, time)`.
  /// Cancelled when `target` is unregistered (`unregisterWidgetSystem`).
  void requestSystemFrame(WidgetSystem target, uint maxFps);

  /// Returns true while `owner` (a controller or widget system) waits for a
  /// requested frame.
  bool isFrameRequested(const Object owner) const;

  /// Enters persistent viewport capture mode for `target` (must be non-null,
  /// not released, and carry a `ViewportCapture` component). Main-thread only.
  void enterCapturedMode(Widget target);

  /// Leaves persistent viewport capture mode (no-op when not capturing).
  /// Main-thread only.
  void leaveCapturedMode();

  /// Returns the currently captured viewport widget, or null when none.
  /// Main-thread only.
  Widget getCapturedWidget();
}

/// Flags indicating which pipeline phases a WidgetSystem participates in.
enum SystemPhase : uint {
  none       = 0,
  event      = 1 << 0,
  update     = 1 << 1,
  preLayout  = 1 << 2,
  layout     = 1 << 3,
  postLayout = 1 << 4,
  render     = 1 << 5,
  /// Capture pass: `handleCaptureEvent` runs before the controllers.
  capture    = 1 << 6,
}

/// Result of handling an AppEvent in a WidgetSystem.
struct SystemEventResult {
  bool consumed;
  /// Run the widget pipeline (`preLayout` -> `layout` -> `render`) in
  /// Phase 3 even when no widget has been marked dirty yet.
  bool requestPipelinePass;
}

/// Shared per-window context passed to WidgetSystem lifecycle methods.
struct WidgetSystemContext {
  /// Host interface; allowed to be null in isolated unit tests.
  WidgetSystemHost host;
  /// Target window; allowed to be null in headless unit tests.
  Window window;
  /// Root widget of the window's widget tree; allowed to be null when empty.
  Widget root;
  /// Window renderer; allowed to be null in layout/input unit tests.
  Renderer renderer;
  /// Visible widgets collected with parent clipping (for event, postLayout,
  /// and render phases).
  VisibleWidgets visibleWidgets;
  /// Visible widgets collected without parent clipping (for preLayout and
  /// layout phases).
  VisibleWidgets unclippedWidgets;
  /// Set by a `preLayout` system (e.g. `SwitcherSystem`, `DataSystem`) when
  /// it unhides, hides, or adds widgets so the pipeline refreshes
  /// `unclippedWidgets` before running remaining `preLayout` systems.
  bool unclippedDirty;

  /// Returns the palette of the current theme; the default one without a host.
  ref const(ThemePalette) getPalette() {
    return paletteFromHost(host);
  }

  /// Returns the current look of the controls; the default without a host.
  ControlLook getLook() {
    return lookFromHost(host);
  }

  /// Returns `unclippedWidgets` when populated, falling back to
  /// `visibleWidgets` for isolated unit tests that only set `visibleWidgets`.
  VisibleWidgets getPreLayoutWidgets() nothrow @safe {
    return unclippedWidgets.length > 0 ? unclippedWidgets : visibleWidgets;
  }
}

/// Returns the palette of the current theme of `host`, or the default
/// (high-contrast light) one if `host` is null (isolated unit tests).
ref const(ThemePalette) paletteFromHost(WidgetSystemHost host) {
  return host is null ? lightContrastPalette : host.getTheme().getPalette();
}

/// Returns the current look of the controls of `host`, or the default one if
/// `host` is null (isolated unit tests).
ControlLook lookFromHost(WidgetSystemHost host) {
  return host is null ? ControlLook.init : host.getTheme().getLook();
}

/// Base class for all internal and user-defined systems that process
/// the Widget tree.
abstract class WidgetSystem {
  /// Priority constant for FocusSystem (runs before InputSystem in event
  /// phase).
  enum int focusSystemPriority = -100;
  /// Priority constant for KeyEventsSystem.
  enum int keyEventsSystemPriority = -60;
  /// Capture priority of KeyEventsSystem: after the open popup menu, the
  /// focus keys and a focused text input, before CommandKeySystem.
  enum int keyEventsCapturePriority = 1;
  /// Capture priority of KeyActivationSystem: after a focused text input,
  /// which commits on Enter before the default button is pressed.
  enum int keyActivationCapturePriority = 2;
  /// Capture priority of AccessKeySystem: before the open popup menu, which
  /// takes all keys, so that it sees Alt go up.
  enum int accessKeyCapturePriority = -300;
  /// Priority constant for AccessKeySystem: after the systems that show, add
  /// or enable widgets in the preLayout phase (switcher -50, data and press
  /// actions 0).
  enum int accessKeySystemPriority = 10;
  /// Priority constant for VideoSystem (presents frames before the
  /// painter draws them in the render phase).
  enum int videoSystemPriority = -10;
  /// Priority constant for InputSystem.
  enum int inputSystemPriority = 0;
  /// Priority constant for LayoutSystem.
  enum int layoutSystemPriority = 0;
  /// Priority constant for VirtListSystem.
  enum int virtListSystemPriority = 5;
  /// Priority constant for ScrollSystem.
  enum int scrollSystemPriority = 10;
  /// Priority constant for AttachSystem (after every system that places
  /// widgets, including the popup menu and tooltip ones at 20).
  enum int attachSystemPriority = 30;
  /// Priority constant for WidgetPainterSystem.
  enum int painterSystemPriority = 0;
  /// Priority constant for FocusRingSystem (draws over the painted widgets,
  /// below debug overlays).
  enum int focusRingSystemPriority = 50;
  /// Priority constant for DebugDrawSystem (runs after WidgetPainterSystem).
  enum int debugDrawSystemPriority = 100;
  /// Capture priority of CommandKeySystem: after every widget-local key
  /// system (access keys -300, popup menu -200, focus -100, text input 0,
  /// key events 1, key activation 2, others 0).
  enum int commandKeyCapturePriority = 100;
  /// Default priority for user-defined systems when not specified.
  enum int defaultPriority = 0;

  /// Constructs a WidgetSystem with default execution priority.
  this() nothrow @safe {
  }

  /// Read-only priority within a phase (lower runs earlier).
  /// Override in subclasses to customize execution priority.
  int getPriority() const nothrow @safe {
    return defaultPriority;
  }

  /// Bitmask of SystemPhase values this system is active in.
  SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.none;
  }

  /// Read-only priority within the capture pass (lower runs earlier).
  /// Defaults to `priority`; override when the capture order must differ
  /// from the other phases (e.g. an open popup menu before focus keys).
  int getCapturePriority() const nothrow @safe {
    return getPriority();
  }

  /// Called once when the system is registered with the pipeline.
  /// `newHost` is allowed to be null in isolated tests.
  void onRegister(WidgetSystemHost newHost) {
    host = newHost;
  }

  /// Called once when the system is unregistered from the pipeline.
  void onUnregister() {
    host = null;
  }

  /// Called when a window is closed/removed so systems with per-window state
  /// can clean up entries keyed by `window` or `window.id`.
  void onWindowClosed(Window window) {}

  /// Called when a widget is released so systems can purge cached references.
  void onWidgetReleased(Widget w) {}

  /**
   * Phase 1, capture pass (`SystemPhase.capture`): runs before the
   * controllers. Consume only events this system acts on and that must
   * win over application shortcuts (focus keys, keys of a focused text
   * edit, an open popup menu). A consumed event reaches neither the
   * controllers nor the bubble pass. Default: not consumed.
   */
  SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    return SystemEventResult(false, false);
  }

  /// Phase 1, bubble pass (`SystemPhase.event`): handles the AppEvents no
  /// controller consumed.
  SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    return SystemEventResult(false, false);
  }

  /**
   * Receives the `Kind.widgetSystem` events this system posted via
   * `postSystemEvent`. Called on the main thread, independently of
   * `SystemPhase.event` (no phase flag is needed). Default: ignored.
   */
  SystemEventResult handleSystemEvent(
    in AppEvent.SystemData data,
    ref WidgetSystemContext ctx
  ) {
    return SystemEventResult(false, false);
  }

  /// Phase 2a: Non-timed model/data update.
  void update(ref WidgetSystemContext ctx) {}

  /// Phase 2: called when one or more `ModelStore` slots watched by this
  /// system committed. Return true to request a widget pipeline pass in
  /// Phase 3 even when no widget has been marked dirty yet.
  bool onModelsChanged(ref WidgetSystemContext ctx) {
    return false;
  }

  /// Phase 2b: Timer handler called independently for each due timer.
  void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {}

  /// Phase 2b: a frame requested with `requestFrame`. Step the animations by
  /// `time.dtSec` and request again while some are running.
  void onFrame(ref WidgetSystemContext ctx, in FrameTime time) {}

  /**
   * Phase 3, before layout: the theme changed. Painting looks up the new colors
   * itself and the whole tree is repainted; override this only to refresh
   * colors the system has computed. `ctx.renderer` may be null.
   */
  void onThemeChanged(ref WidgetSystemContext ctx) {}

  /// Phase 3a: Pre-layout update (bindings, data array sync).
  void preLayout(ref WidgetSystemContext ctx) {}

  /// Phase 3: Layout calculation (sizing and positioning).
  void layout(ref WidgetSystemContext ctx) {}

  /// Phase 4: Post-layout reaction (hover refresh, spatial indexing).
  void postLayout(ref WidgetSystemContext ctx) {}

  /// Phase 5: Rendering (drawing widgets, overlays, diagnostics).
  void render(ref WidgetSystemContext ctx) {}

protected:
  /// Starts a timer owned by this WidgetSystem via `host`.
  TimerId startTimer(uint intervalMs, TimerMode mode) {
    if (host is null) {
      return invalidTimerId;
    }
    return host.startSystemTimer(this, intervalMs, mode);
  }

  /// Stops a timer owned by this WidgetSystem and resets `id` to invalid.
  void stopTimer(ref TimerId id) {
    if (id != invalidTimerId && host !is null) {
      host.stopTimer(id);
    }
    id = invalidTimerId;
  }

  /// Requests one `onFrame` call, at most `maxFps` per second (`displayFps` =
  /// every displayed frame); see `WidgetSystemHost.requestControllerFrame`.
  void requestFrame(uint maxFps) {
    if (host !is null) {
      host.requestSystemFrame(this, maxFps);
    }
  }

  /**
   * Posts a `Kind.widgetSystem` event for `w` (allowed to be null) with
   * `code` to this system through `host.sendAppEvent`; no-op when `host`
   * is null. Callable from any thread (MessageBus). The event is
   * delivered on the main thread to `handleSystemEvent`, in FIFO order
   * with other events, bypassing the controller stack.
   */
  void postSystemEvent(Widget w, uint code) {
    WidgetSystemHost h = host;
    if (h is null) {
      return;
    }
    h.sendAppEvent(
      AppEvent.widgetSystemEvent(AppEvent.SystemData(this, w, code))
    );
  }

  /// Helper: Root-to-leaf (back-to-front) iteration over a widget list.
  static void traverseRootToLeaf(alias Fn)(VisibleWidgets widgets) {
    foreach (ref vw; widgets) {
      Fn(vw);
    }
  }

  /// Helper: Leaf-to-root (front-to-back) iteration over a widget list.
  static void traverseLeafToRoot(alias Fn)(VisibleWidgets widgets) {
    foreach_reverse (ref vw; widgets) {
      Fn(vw);
    }
  }

  WidgetSystemHost host;
}

/// Convenience base class for systems that perform a bottom-up (leaf-to-root)
/// pass followed by a top-down (root-to-leaf) pass over `VisibleWidgets`.
abstract class TwoPassWidgetSystem : WidgetSystem {
  this() nothrow @safe {
  }

  void beginPass(ref WidgetSystemContext ctx) {}
  void processLeafToRoot(ref VisibleWidget vw, ref WidgetSystemContext ctx) {}
  void processRootToLeaf(ref VisibleWidget vw, ref WidgetSystemContext ctx) {}
  void endPass(ref WidgetSystemContext ctx) {}

protected:
  final void runTwoPass(
    VisibleWidgets widgets,
    ref WidgetSystemContext ctx
  ) {
    beginPass(ctx);
    foreach_reverse (ref vw; widgets) {
      processLeafToRoot(vw, ctx);
    }
    foreach (ref vw; widgets) {
      processRootToLeaf(vw, ctx);
    }
    endPass(ctx);
  }
}

// Verifies WidgetSystem default priorities and lifecycle no-op defaults.
unittest {
  final class TestSystem : WidgetSystem {
    int fPrio;
    this(int priority) nothrow @safe {
      fPrio = priority;
    }

    override int getPriority() const nothrow @safe {
      return fPrio;
    }
  }

  assert(WidgetSystem.focusSystemPriority == -100);
  assert(WidgetSystem.inputSystemPriority == 0);
  assert(WidgetSystem.layoutSystemPriority == 0);
  assert(WidgetSystem.painterSystemPriority == 0);
  assert(WidgetSystem.focusRingSystemPriority >
    WidgetSystem.painterSystemPriority);
  assert(WidgetSystem.focusRingSystemPriority <
    WidgetSystem.debugDrawSystemPriority);
  assert(WidgetSystem.defaultPriority == 0);

  auto defSys = new TestSystem(WidgetSystem.defaultPriority);
  assert(defSys.getPriority() == 0);
  assert(defSys.getPhases() == SystemPhase.none);

  auto customSys = new TestSystem(42);
  assert(customSys.getPriority() == 42);

  // Verify default lifecycle hooks do not throw or crash
  WidgetSystemContext ctx;
  AppEvent ev;
  customSys.onRegister(null);
  customSys.onWindowClosed(null);
  auto res = customSys.handleEvent(ev, ctx);
  assert(!res.consumed && !res.requestPipelinePass);
  res = customSys.handleCaptureEvent(ev, ctx);
  assert(!res.consumed && !res.requestPipelinePass);
  assert(customSys.getCapturePriority() == 42);
  res = customSys.handleSystemEvent(
    AppEvent.SystemData(customSys, null, 1),
    ctx
  );
  assert(!res.consumed && !res.requestPipelinePass);
  customSys.update(ctx);
  customSys.onTimer(ctx, 1, 0.016f);
  customSys.onFrame(ctx, FrameTime(0, 0.016f));
  customSys.onThemeChanged(ctx);
  customSys.preLayout(ctx);
  customSys.layout(ctx);
  customSys.postLayout(ctx);
  customSys.render(ctx);
  customSys.onUnregister();
}

// Verifies traverseRootToLeaf and traverseLeafToRoot visitation order.
unittest {
  import yguilib.render.render_types : RectF;

  static int[] order;

  final class OrderTestSystem : WidgetSystem {
    void testTraversals(VisibleWidgets widgets) {
      order = [];
      traverseRootToLeaf!((ref VisibleWidget vw) {
        order ~= cast(int) vw.absRect.x;
      })(widgets);
      assert(order == [1, 2, 3]);

      order = [];
      traverseLeafToRoot!((ref VisibleWidget vw) {
        order ~= cast(int) vw.absRect.x;
      })(widgets);
      assert(order == [3, 2, 1]);
    }
  }

  auto w1 = new Widget(1);
  w1.rect = RectF(1, 0, 10, 10);
  auto w2 = new Widget(2);
  w2.rect = RectF(2, 0, 10, 10);
  auto w3 = new Widget(3);
  w3.rect = RectF(3, 0, 10, 10);
  VisibleWidget[] list = [
    VisibleWidget(w1, RectF(1, 0, 10, 10), false, RectF.init),
    VisibleWidget(w2, RectF(2, 0, 10, 10), false, RectF.init),
    VisibleWidget(w3, RectF(3, 0, 10, 10), false, RectF.init),
  ];

  auto sys = new OrderTestSystem();
  sys.testTraversals(list);
}

// Verifies TwoPassWidgetSystem execution order.
unittest {
  import yguilib.render.render_types : RectF;

  final class TwoPassTestSystem : TwoPassWidgetSystem {
    string[] log;

    override void beginPass(ref WidgetSystemContext ctx) {
      log ~= "begin";
    }

    override void processLeafToRoot(
      ref VisibleWidget vw,
      ref WidgetSystemContext ctx
    ) {
      log ~= "leaf:" ~ vw.widget.name;
    }

    override void processRootToLeaf(
      ref VisibleWidget vw,
      ref WidgetSystemContext ctx
    ) {
      log ~= "root:" ~ vw.widget.name;
    }

    override void endPass(ref WidgetSystemContext ctx) {
      log ~= "end";
    }

    void execute(VisibleWidgets widgets, ref WidgetSystemContext ctx) {
      runTwoPass(widgets, ctx);
    }
  }

  auto a = new Widget(1);
  a.rect = RectF(0, 0, 10, 10);
  a.name = "A";
  auto b = new Widget(2);
  b.rect = RectF(0, 0, 10, 10);
  b.name = "B";
  VisibleWidget[] list = [
    VisibleWidget(a, RectF(0, 0, 10, 10), false, RectF.init),
    VisibleWidget(b, RectF(0, 0, 10, 10), false, RectF.init),
  ];

  WidgetSystemContext ctx;
  auto sys = new TwoPassTestSystem();
  sys.execute(list, ctx);

  assert(sys.log == ["begin", "leaf:B", "leaf:A", "root:A", "root:B", "end"]);
}
