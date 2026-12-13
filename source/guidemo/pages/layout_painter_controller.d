/**
 * layout_painter_controller.d - Page 1 controller for Layout & Painter demo.
 */
module guidemo.pages.layout_painter_controller;

import guidemo.common : PageControllerParams, isKey, syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, LayoutPainterPageModel;
import guidemo.pages.layout_painter_page : LayoutPainterPage;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.model : ModelTracker;
import yguilib.timers : AnimationTimer, AnimationWrapMode, invalidTimerId,
  TimerId, TimerIntervalMs, TimerMode;
import yguilib.widgets.layout_comp : AlignItems, FlexDirection, FlexWrap,
  JustifyContent;

/// Parameters for constructing LayoutPainterPageController.
alias LayoutPainterPageControllerParams = PageControllerParams!(
  LayoutPainterPage,
  ModelTracker!LayoutPainterPageModel
);

/// Controller handling Page 1 keyboard shortcuts and alpha pulse animation.
final class LayoutPainterPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref LayoutPainterPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.page = params.page;
    this.tracker = ModelTracker!LayoutPainterPageModel.from(
      params.getTrackers()
    );
    alphaTimer.start(1.2f, AnimationWrapMode.pingPong);
    const bool onPage = isPageActive(
      this.demoTracker.getModel(),
      DemoPage.layoutPainter
    );
    alphaTimer.setPaused(!onPage);
    wasOnPage1 = onPage;
    syncAlphaTimer();
    syncPageStatus(
      this.demoTracker,
      DemoPage.layoutPainter,
      page.formatStatus()
    );
  }

  invariant {
    assert(page !is null);
  }

  override void onPop() {
    stopTimer(alphaTimerId);
  }

  override bool updateView() {
    page.update();
    return true;
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    const bool pageChanged = tracker.update();
    syncAlphaTimer();
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.layoutPainter,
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

  override Effects onTimer(TimerId id, float dt) {
    if (id == invalidTimerId || id != alphaTimerId) {
      return Effects();
    }
    syncAlphaTimer();
    if (!isPageActive(demoTracker.getModel(), DemoPage.layoutPainter) ||
        alphaTimer.getPaused()) {
      return Effects();
    }

    alphaTimer.update(dt);
    auto model = tracker.edit();
    model.alphaValue = alphaTimer.map(0.2f, 1.0f);
    tracker.commit(model);
    return Effects.withView();
  }

  override HandleResult handleEvent(AppEvent ev) {
    const bool onPage1 = isPageActive(
      demoTracker.getModel(),
      DemoPage.layoutPainter
    );

    if (ev.getKind() == AppEvent.Kind.keyDown && onPage1) {
      if (handlePageKey(ev)) {
        return HandleResult.consumedUpdate();
      }
    }

    return super.handleEvent(ev);
  }

private:
  bool handlePageKey(in AppEvent ev) {
    auto model = tracker.edit();
    bool handled = true;
    if (isKey(ev, Keycode.t, Scancode.t)) {
      model.textSampleIndex = (model.textSampleIndex + 1) % 3;
    } else if (isKey(ev, Keycode.d, Scancode.d)) {
      model.direction = model.direction == FlexDirection.row
        ? FlexDirection.column
        : FlexDirection.row;
    } else if (isKey(ev, Keycode.w, Scancode.w)) {
      model.wrap = model.wrap == FlexWrap.nowrap
        ? FlexWrap.wrap
        : FlexWrap.nowrap;
    } else if (isKey(ev, Keycode.j, Scancode.j)) {
      const size_t nextJ = (cast(size_t) model.justify + 1) %
        (JustifyContent.max + 1);
      model.justify = cast(JustifyContent) nextJ;
    } else if (isKey(ev, Keycode.a, Scancode.a)) {
      const size_t nextA = (cast(size_t) model.alignItems + 1) %
        (AlignItems.max + 1);
      model.alignItems = cast(AlignItems) nextA;
    } else if (isKey(ev, Keycode.g, Scancode.g)) {
      model.gap = (model.gap >= 24.0f) ? 0.0f : (model.gap + 8.0f);
    } else if (isKey(ev, Keycode.v, Scancode.v)) {
      model.child2Visible = !model.child2Visible;
    } else {
      handled = false;
    }
    tracker.commit(model);
    return handled;
  }

  void syncAlphaTimer() {
    const bool onPage1 = isPageActive(
      demoTracker.getModel(),
      DemoPage.layoutPainter
    );
    if (onPage1 != wasOnPage1) {
      alphaTimer.setPaused(!onPage1);
      wasOnPage1 = onPage1;
    }
    if (onPage1 && !alphaTimer.getPaused()) {
      if (alphaTimerId == invalidTimerId) {
        alphaTimerId = startTimer(
          TimerIntervalMs.fps60,
          TimerMode.repeat
        );
      }
    } else {
      stopTimer(alphaTimerId);
    }
  }

  ModelTracker!DemoModel demoTracker;
  ModelTracker!LayoutPainterPageModel tracker;
  LayoutPainterPage page;
  AnimationTimer alphaTimer;
  TimerId alphaTimerId = invalidTimerId;
  bool wasOnPage1 = true;
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto demoModel = new DemoModel();
  auto demoTracker = ModelTracker!DemoModel(demoModel);
  auto root = new Widget(ui.nextWidgetId());
  auto pageTracker = ModelTracker!LayoutPainterPageModel(
    new LayoutPainterPageModel()
  );
  auto page = new LayoutPainterPage(ui, root, pageTracker);
  LayoutPainterPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker)
    .withPage(page);
  auto ctrl = new LayoutPainterPageController(params);

  AppEvent makeKeyDown(Keycode k, Scancode sc) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, k, sc)
    );
  }

  assert(ui.isTimerActive(ctrl.alphaTimerId));

  // Page 1 active: [D] toggles FlexDirection and consumes event
  auto hrD = ctrl.handleEvent(makeKeyDown(Keycode.d, Scancode.d));
  assert(hrD.effects.update);
  assert(hrD.consume);
  assert(pageTracker.getModel().direction == FlexDirection.column);
  assert(ctrl.update() == Effects.withView());
  assert(ctrl.update() == Effects());
  assert(ctrl.updateView());
  assert(demoTracker.getModel().statusText.length > 0);

  // Page 1 active: [M] is unrelated and must not be consumed or trigger update
  auto hrM = ctrl.handleEvent(makeKeyDown(Keycode.m, Scancode.m));
  assert(hrM == HandleResult.nothing());
  assert(!hrM.consume);

  // Page 1 alpha pulse animates on onTimer(id, dt)
  const float alphaBefore = pageTracker.getModel().alphaValue;
  assert(ctrl.onTimer(ctrl.alphaTimerId, 0.016f).view);
  assert(pageTracker.getModel().alphaValue != alphaBefore);

  // Switch away from Page 1: shortcuts ignored and timer stopped
  auto dm = demoTracker.edit();
  dm.activePage = 1;
  demoTracker.commit(dm);
  assert(ctrl.onTimer(ctrl.alphaTimerId, 0.016f) == Effects());
  assert(!ui.isTimerActive(ctrl.alphaTimerId));

  auto hrD2 = ctrl.handleEvent(makeKeyDown(Keycode.d, Scancode.d));
  assert(hrD2 == HandleResult.nothing());
  assert(!hrD2.consume);
  assert(pageTracker.getModel().direction == FlexDirection.column);

  // Switch back to Page 1: update() restarts timer
  dm = demoTracker.edit();
  dm.activePage = 0;
  demoTracker.commit(dm);
  assert(ctrl.update() == Effects.withView());
  assert(ui.isTimerActive(ctrl.alphaTimerId));

  ctrl.onPop();
  assert(!ui.isTimerActive(ctrl.alphaTimerId));
}
