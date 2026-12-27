/**
 * canvas_controller.d - Page 10 controller for the Canvas 2D API showcase.
 *
 * Runs a ~30 fps controller timer only while the page is active and the
 * model is `animating`; [Space] toggles `animating`. Each tick advances
 * `dashOffset` and `rotation`; the page marks its animated widgets dirty.
 * [I] cycles slot 7 through the interop, image, offscreen and patterns
 * sections; [P] shows the offscreen section and requests an
 * `offscreen-<time>.png` save (performed by the page draw on the main
 * thread). [S] cycles the shadows section's hard shadow blur through
 * 0, 2, .., 16. `onPop` releases the page GPU resources while the GL context
 * is still alive.
 */
module guidemo.pages.canvas_controller;

import guidemo.common : PageControllerParams, isKey, syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : CanvasPageModel, CanvasSlot7, DemoModel, DemoPage;
import guidemo.pages.canvas_page : CanvasPage;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.model_store : ModelHandle;
import yguilib.timers : invalidTimerId, TimerId, TimerMode;
import yguilib.utils.screenshot : pngPathFromPrefixTime;

/// Animation timer interval (~30 fps).
enum uint canvasAnimIntervalMs = 33;
/// Dash offset speed in pixels per second.
enum float canvasDashSpeed = 24.0f;
/// Rotation speed in radians per second.
enum float canvasRotationSpeed = 1.2f;
/// Largest hard shadow blur reached by the [S] cycle.
enum int canvasMaxShadowBlur = 16;
/// Hard shadow blur increment per [S] press.
enum int canvasShadowBlurStep = 2;

/// Parameters for constructing CanvasPageController.
alias CanvasPageControllerParams =
  PageControllerParams!(CanvasPage, ModelHandle!CanvasPageModel);

/// Controller animating the Canvas page and toggling it with [Space];
/// [I] cycles the slot 7 sections, [P] saves the offscreen image.
final class CanvasPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref CanvasPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fDemo = params.getDemo();
    fModel = params.getModels();
    page = params.page;
    auto store = params.ui.getModelStore();
    if (!fDemo.getSlotId().isNull) {
      store.watchController(fDemo.getSlotId(), this);
    }
    if (!fModel.getSlotId().isNull) {
      store.watchController(fModel.getSlotId(), this);
    }
    syncAnimTimer();
    syncPageStatus(fDemo, DemoPage.canvas, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onPop() {
    stopTimer(animTimerId);
    page.releaseGpuResources();
  }

  override void onModelsChanged() {
    page.syncSlot7();
    syncAnimTimer();
    syncPageStatus(fDemo, DemoPage.canvas, page.formatStatus());
  }

  override Effects onTimer(TimerId id, float dt) {
    import std.math : PI;

    if (id == invalidTimerId || id != animTimerId) {
      return Effects();
    }
    syncAnimTimer();
    if (!wantsAnimation()) {
      return Effects();
    }
    fModel.mutate((m) {
      m.dashOffset = (m.dashOffset + dt * canvasDashSpeed) % 1000.0f;
      m.rotation = (m.rotation + dt * canvasRotationSpeed) % (2 * PI);
    });
    return Effects();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.keyDown
        && isPageActive(fDemo.get(), DemoPage.canvas)
        && isKey(ev, Keycode.space, Scancode.space)) {
      fModel.mutate((m) { m.animating = !m.animating; });
      syncAnimTimer();
      return HandleResult.consumed();
    }
    if (ev.getKind() == AppEvent.Kind.keyDown
        && isPageActive(fDemo.get(), DemoPage.canvas)
        && isKey(ev, Keycode.i, Scancode.i)) {
      fModel.mutate((m) { m.slot7 = nextSlot7(m.slot7); });
      return HandleResult.consumed();
    }
    if (ev.getKind() == AppEvent.Kind.keyDown
        && isPageActive(fDemo.get(), DemoPage.canvas)
        && isKey(ev, Keycode.p, Scancode.p)) {
      requestOffscreenSave();
      return HandleResult.consumed();
    }
    if (ev.getKind() == AppEvent.Kind.keyDown
        && isPageActive(fDemo.get(), DemoPage.canvas)
        && isKey(ev, Keycode.s, Scancode.s)) {
      fModel.mutate((m) {
        m.hardShadowBlur = nextShadowBlur(m.hardShadowBlur);
      });
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

private:
  /// Returns the slot 7 section after `s` in the [I] cycle.
  static CanvasSlot7 nextSlot7(CanvasSlot7 s) {
    return s == CanvasSlot7.max ? CanvasSlot7.min : cast(CanvasSlot7)(s + 1);
  }

  /// Returns the [S] cycle blur after `b`: 0, 2, .., 16, then 0 again.
  static int nextShadowBlur(int b) {
    return b >= canvasMaxShadowBlur ? 0 : b + canvasShadowBlurStep;
  }

  /// Shows the offscreen section and asks its draw to save a PNG.
  void requestOffscreenSave() {
    import std.datetime.systime : Clock;
    import std.logger : tracef;

    const string path = pngPathFromPrefixTime("offscreen", Clock.currTime());
    tracef("[P]: requesting offscreen save %s", path);
    fModel.mutate((m) {
      m.slot7 = CanvasSlot7.offscreen;
      m.offscreenSavePath = path;
      m.offscreenSaveSerial++;
    });
  }

  bool wantsAnimation() {
    return fModel.get().animating
      && isPageActive(fDemo.get(), DemoPage.canvas);
  }

  /// Starts the timer when animation is wanted, stops it otherwise.
  void syncAnimTimer() {
    if (wantsAnimation()) {
      if (animTimerId == invalidTimerId) {
        animTimerId = startTimer(canvasAnimIntervalMs, TimerMode.repeat);
      }
    } else {
      stopTimer(animTimerId);
    }
  }

  ModelHandle!DemoModel fDemo;
  ModelHandle!CanvasPageModel fModel;
  CanvasPage page;
  TimerId animTimerId = invalidTimerId;
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto root = new Widget(ui.nextWidgetId());
  auto demoHandle = store.createShared!DemoModel();
  auto pageHandle = store.createShared!CanvasPageModel();
  auto page = new CanvasPage(ui, root, pageHandle.reader());
  CanvasPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new CanvasPageController(params);
  ui.pushController(ctrl);

  AppEvent makeKeyDown(Keycode k, Scancode sc) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, k, sc)
    );
  }

  // Page inactive: no timer, [Space] not consumed
  assert(!ui.isTimerActive(ctrl.animTimerId));
  auto hrHidden = ctrl.handleEvent(makeKeyDown(Keycode.space, Scancode.space));
  assert(!hrHidden.consume);
  assert(pageHandle.get().animating);

  // Page active: timer starts and ticks advance the model
  demoHandle.mutate((dm) { dm.activePage = DemoPage.canvas; });
  runQueuedEvents(ui);
  assert(ui.isTimerActive(ctrl.animTimerId));
  ctrl.onTimer(ctrl.animTimerId, 0.5f);
  assert(pageHandle.get().dashOffset > 0);
  assert(pageHandle.get().rotation > 0);
  assert(page.update());

  // [Space] pauses: timer stops, ticks are ignored
  auto hrSpace = ctrl.handleEvent(makeKeyDown(Keycode.space, Scancode.space));
  assert(hrSpace.consume);
  assert(!pageHandle.get().animating);
  assert(!ui.isTimerActive(ctrl.animTimerId));
  const float rot = pageHandle.get().rotation;
  assert(ctrl.onTimer(ctrl.animTimerId, 0.5f) == Effects());
  assert(pageHandle.get().rotation == rot);
  runQueuedEvents(ui);
  assert(demoHandle.get().statusText.length > 0);

  // [Space] resumes
  ctrl.handleEvent(makeKeyDown(Keycode.space, Scancode.space));
  assert(pageHandle.get().animating);
  assert(ui.isTimerActive(ctrl.animTimerId));

  // [I] cycles images -> offscreen -> patterns -> text -> interop -> images
  assert(pageHandle.get().slot7 == CanvasSlot7.images);
  auto hrI = ctrl.handleEvent(makeKeyDown(Keycode.i, Scancode.i));
  assert(hrI.consume);
  assert(pageHandle.get().slot7 == CanvasSlot7.offscreen);
  runQueuedEvents(ui);
  assert(demoHandle.get().statusText.length > 0);
  ctrl.handleEvent(makeKeyDown(Keycode.i, Scancode.i));
  assert(pageHandle.get().slot7 == CanvasSlot7.patterns);
  ctrl.handleEvent(makeKeyDown(Keycode.i, Scancode.i));
  assert(pageHandle.get().slot7 == CanvasSlot7.text);
  ctrl.handleEvent(makeKeyDown(Keycode.i, Scancode.i));
  assert(pageHandle.get().slot7 == CanvasSlot7.interop);
  ctrl.handleEvent(makeKeyDown(Keycode.i, Scancode.i));
  assert(pageHandle.get().slot7 == CanvasSlot7.images);

  // [P] shows the offscreen section and requests a timestamped PNG save
  {
    import std.algorithm.searching : endsWith, startsWith;

    auto hrP = ctrl.handleEvent(makeKeyDown(Keycode.p, Scancode.p));
    assert(hrP.consume);
    assert(pageHandle.get().slot7 == CanvasSlot7.offscreen);
    assert(pageHandle.get().offscreenSaveSerial == 1);
    const string p = pageHandle.get().offscreenSavePath;
    assert(p.length == "offscreen-YYYYMMDD-HHMMSS.png".length);
    assert(p.startsWith("offscreen-") && p.endsWith(".png"));
    ctrl.handleEvent(makeKeyDown(Keycode.p, Scancode.p));
    assert(pageHandle.get().offscreenSaveSerial == 2);
  }

  // [S] cycles the hard shadow blur 0, 2, .., 16 and wraps to 0
  assert(pageHandle.get().hardShadowBlur == 0);
  auto hrS = ctrl.handleEvent(makeKeyDown(Keycode.s, Scancode.s));
  assert(hrS.consume);
  assert(pageHandle.get().hardShadowBlur == 2);
  foreach (_; 0 .. 7) {
    ctrl.handleEvent(makeKeyDown(Keycode.s, Scancode.s));
  }
  assert(pageHandle.get().hardShadowBlur == 16);
  ctrl.handleEvent(makeKeyDown(Keycode.s, Scancode.s));
  assert(pageHandle.get().hardShadowBlur == 0);

  // Switching away stops the timer
  demoHandle.mutate((dm) { dm.activePage = DemoPage.knob; });
  runQueuedEvents(ui);
  assert(!ui.isTimerActive(ctrl.animTimerId));

  // Unrelated event is not consumed
  const otherEvId = ui.getEvents().register("test.canvas.other");
  auto otherEv = ViewAppEventBuilder(otherEvId).build();
  assert(!ctrl.handleEvent(otherEv).consume);

  demoHandle.mutate((dm) { dm.activePage = DemoPage.canvas; });
  runQueuedEvents(ui);
  ctrl.onPop();
  assert(!ui.isTimerActive(ctrl.animTimerId));
}
