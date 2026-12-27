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
import yguilib.model : ModelTracker;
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
  PageControllerParams!(CanvasPage, ModelTracker!CanvasPageModel);

/// Controller animating the Canvas page and toggling it with [Space];
/// [I] cycles the slot 7 sections, [P] saves the offscreen image.
final class CanvasPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref CanvasPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.tracker = ModelTracker!CanvasPageModel.from(params.getTrackers());
    this.page = params.page;
    syncAnimTimer();
    syncPageStatus(this.demoTracker, DemoPage.canvas, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onPop() {
    stopTimer(animTimerId);
    page.releaseGpuResources();
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    const bool pageChanged = tracker.update();
    page.syncModels();
    syncAnimTimer();
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.canvas,
      page.formatStatus()
    );
    if (statusChanged) {
      demoTracker.update();
      requestUpdate();
    }
    return (demoChanged || pageChanged || statusChanged)
      ? Effects.withView()
      : Effects();
  }

  override void updateView() {
    page.update();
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
    auto m = tracker.edit();
    m.dashOffset = (m.dashOffset + dt * canvasDashSpeed) % 1000.0f;
    m.rotation = (m.rotation + dt * canvasRotationSpeed) % (2 * PI);
    tracker.commit(m);
    return Effects.withView();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.keyDown
        && isPageActive(demoTracker.getModel(), DemoPage.canvas)
        && isKey(ev, Keycode.space, Scancode.space)) {
      auto m = tracker.edit();
      m.animating = !m.animating;
      tracker.commit(m);
      syncAnimTimer();
      return HandleResult.consumedUpdate();
    }
    if (ev.getKind() == AppEvent.Kind.keyDown
        && isPageActive(demoTracker.getModel(), DemoPage.canvas)
        && isKey(ev, Keycode.i, Scancode.i)) {
      auto m = tracker.edit();
      m.slot7 = nextSlot7(m.slot7);
      tracker.commit(m);
      return HandleResult.consumedUpdate();
    }
    if (ev.getKind() == AppEvent.Kind.keyDown
        && isPageActive(demoTracker.getModel(), DemoPage.canvas)
        && isKey(ev, Keycode.p, Scancode.p)) {
      requestOffscreenSave();
      return HandleResult.consumedUpdate();
    }
    if (ev.getKind() == AppEvent.Kind.keyDown
        && isPageActive(demoTracker.getModel(), DemoPage.canvas)
        && isKey(ev, Keycode.s, Scancode.s)) {
      auto m = tracker.edit();
      m.hardShadowBlur = nextShadowBlur(m.hardShadowBlur);
      tracker.commit(m);
      return HandleResult.consumedUpdate();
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
    auto m = tracker.edit();
    m.slot7 = CanvasSlot7.offscreen;
    m.offscreenSavePath = path;
    m.offscreenSaveSerial++;
    tracker.commit(m);
  }

  bool wantsAnimation() {
    return tracker.getModel().animating
      && isPageActive(demoTracker.getModel(), DemoPage.canvas);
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

  ModelTracker!DemoModel demoTracker;
  ModelTracker!CanvasPageModel tracker;
  CanvasPage page;
  TimerId animTimerId = invalidTimerId;
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto root = new Widget(ui.nextWidgetId());
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto pageTracker = ModelTracker!CanvasPageModel(new CanvasPageModel());
  auto page = new CanvasPage(ui, root, pageTracker);
  CanvasPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker)
    .withPage(page);
  auto ctrl = new CanvasPageController(params);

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
  assert(pageTracker.getModel().animating);

  // Page active: timer starts and ticks advance the model
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.canvas;
  demoTracker.commit(dm);
  assert(ctrl.update() == Effects.withView());
  ctrl.updateView();
  assert(ui.isTimerActive(ctrl.animTimerId));
  assert(ctrl.onTimer(ctrl.animTimerId, 0.5f).view);
  assert(pageTracker.getModel().dashOffset > 0);
  assert(pageTracker.getModel().rotation > 0);
  assert(page.update());

  // [Space] pauses: timer stops, ticks are ignored
  auto hrSpace = ctrl.handleEvent(makeKeyDown(Keycode.space, Scancode.space));
  assert(hrSpace.consume);
  assert(hrSpace.effects.update);
  assert(!pageTracker.getModel().animating);
  assert(!ui.isTimerActive(ctrl.animTimerId));
  const float rot = pageTracker.getModel().rotation;
  assert(ctrl.onTimer(ctrl.animTimerId, 0.5f) == Effects());
  assert(pageTracker.getModel().rotation == rot);
  assert(ctrl.update() == Effects.withView());
  assert(demoTracker.getModel().statusText.length > 0);

  // [Space] resumes
  ctrl.handleEvent(makeKeyDown(Keycode.space, Scancode.space));
  assert(pageTracker.getModel().animating);
  assert(ui.isTimerActive(ctrl.animTimerId));

  // [I] cycles images -> offscreen -> patterns -> text -> interop -> images
  assert(pageTracker.getModel().slot7 == CanvasSlot7.images);
  auto hrI = ctrl.handleEvent(makeKeyDown(Keycode.i, Scancode.i));
  assert(hrI.consume);
  assert(pageTracker.getModel().slot7 == CanvasSlot7.offscreen);
  assert(ctrl.update() == Effects.withView());
  assert(demoTracker.getModel().statusText.length > 0);
  ctrl.handleEvent(makeKeyDown(Keycode.i, Scancode.i));
  assert(pageTracker.getModel().slot7 == CanvasSlot7.patterns);
  ctrl.handleEvent(makeKeyDown(Keycode.i, Scancode.i));
  assert(pageTracker.getModel().slot7 == CanvasSlot7.text);
  ctrl.handleEvent(makeKeyDown(Keycode.i, Scancode.i));
  assert(pageTracker.getModel().slot7 == CanvasSlot7.interop);
  ctrl.handleEvent(makeKeyDown(Keycode.i, Scancode.i));
  assert(pageTracker.getModel().slot7 == CanvasSlot7.images);

  // [P] shows the offscreen section and requests a timestamped PNG save
  {
    import std.algorithm.searching : endsWith, startsWith;

    auto hrP = ctrl.handleEvent(makeKeyDown(Keycode.p, Scancode.p));
    assert(hrP.consume);
    assert(pageTracker.getModel().slot7 == CanvasSlot7.offscreen);
    assert(pageTracker.getModel().offscreenSaveSerial == 1);
    const string p = pageTracker.getModel().offscreenSavePath;
    assert(p.length == "offscreen-YYYYMMDD-HHMMSS.png".length);
    assert(p.startsWith("offscreen-") && p.endsWith(".png"));
    ctrl.handleEvent(makeKeyDown(Keycode.p, Scancode.p));
    assert(pageTracker.getModel().offscreenSaveSerial == 2);
  }

  // [S] cycles the hard shadow blur 0, 2, .., 16 and wraps to 0
  assert(pageTracker.getModel().hardShadowBlur == 0);
  auto hrS = ctrl.handleEvent(makeKeyDown(Keycode.s, Scancode.s));
  assert(hrS.consume);
  assert(pageTracker.getModel().hardShadowBlur == 2);
  foreach (_; 0 .. 7) {
    ctrl.handleEvent(makeKeyDown(Keycode.s, Scancode.s));
  }
  assert(pageTracker.getModel().hardShadowBlur == 16);
  ctrl.handleEvent(makeKeyDown(Keycode.s, Scancode.s));
  assert(pageTracker.getModel().hardShadowBlur == 0);

  // Switching away stops the timer
  dm = demoTracker.edit();
  dm.activePage = DemoPage.knob;
  demoTracker.commit(dm);
  assert(ctrl.update() == Effects.withView());
  assert(!ui.isTimerActive(ctrl.animTimerId));

  // Unrelated event is not consumed
  const otherEvId = ui.getEvents().register("test.canvas.other");
  auto otherEv = ViewAppEventBuilder(otherEvId).build();
  assert(!ctrl.handleEvent(otherEv).consume);

  dm = demoTracker.edit();
  dm.activePage = DemoPage.canvas;
  demoTracker.commit(dm);
  ctrl.update();
  ctrl.onPop();
  assert(!ui.isTimerActive(ctrl.animTimerId));
}
