/**
 * layout_painter_controller.d - Page 1 controller for Layout & Painter demo.
 */
module guidemo.pages.layout_painter_controller;

import guidemo.common : PageModelParams, isKey, syncPageStatusHandle;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, LayoutPainterPageModel;
import guidemo.pages.layout_painter_page : LayoutPainterPage;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.model_store : ModelHandle;
import yguilib.timers : AnimationTimer, AnimationWrapMode, FrameTime;
import yguilib.widgets.layout_comp : AlignItems, FlexDirection, FlexWrap,
  JustifyContent;

/// Parameters for constructing LayoutPainterPageController.
alias LayoutPainterPageControllerParams = PageModelParams!(
  LayoutPainterPage,
  ModelHandle!LayoutPainterPageModel
);

/// Controller handling Page 1 keyboard shortcuts and alpha pulse animation.
final class LayoutPainterPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref LayoutPainterPageControllerParams params) {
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
    alphaTimer.start(1.2f, AnimationWrapMode.pingPong);
    const bool onPage = isPageActive(fDemo.get(), DemoPage.layoutPainter);
    alphaTimer.setPaused(!onPage);
    wasOnPage1 = onPage;
    syncAlphaPulse();
    syncPageStatusHandle(fDemo, DemoPage.layoutPainter, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    syncAlphaPulse();
    syncPageStatusHandle(fDemo, DemoPage.layoutPainter, page.formatStatus());
  }

  override Effects onFrame(in FrameTime time) {
    syncAlphaPulse();
    if (!isPageActive(fDemo.get(), DemoPage.layoutPainter) ||
        alphaTimer.getPaused()) {
      return Effects();
    }

    alphaTimer.update(time.dtSec);
    const float nextAlpha = alphaTimer.map(0.2f, 1.0f);
    if (fModel.get().alphaValue != nextAlpha) {
      fModel.mutate((m) { m.alphaValue = nextAlpha; });
    }
    return Effects();
  }

  override HandleResult handleEvent(AppEvent ev) {
    const bool onPage1 = isPageActive(fDemo.get(), DemoPage.layoutPainter);

    if (ev.getKind() == AppEvent.Kind.keyDown && onPage1) {
      if (handlePageKey(ev)) {
        return HandleResult.consumed();
      }
    }

    return super.handleEvent(ev);
  }

private:
  bool handlePageKey(in AppEvent ev) {
    bool handled = true;
    auto model = fModel.edit();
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
    fModel.commit(model);
    return handled;
  }

  void syncAlphaPulse() {
    const bool onPage1 = isPageActive(fDemo.get(), DemoPage.layoutPainter);
    if (onPage1 != wasOnPage1) {
      alphaTimer.setPaused(!onPage1);
      wasOnPage1 = onPage1;
    }
    if (onPage1 && !alphaTimer.getPaused()) {
      requestFrame(alphaPulseMaxFps);
    }
  }

  /// The pulse never ends, so it does not redraw at the full display rate.
  enum uint alphaPulseMaxFps = 30;

  ModelHandle!DemoModel fDemo;
  ModelHandle!LayoutPainterPageModel fModel;
  LayoutPainterPage page;
  AnimationTimer alphaTimer;
  bool wasOnPage1 = true;
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto demoHandle = store.createShared!DemoModel();
  auto root = new Widget(ui.nextWidgetId());
  auto pageHandle = store.createShared!LayoutPainterPageModel();
  auto page = new LayoutPainterPage(ui, root, pageHandle.reader());
  LayoutPainterPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new LayoutPainterPageController(params);
  ui.pushController(ctrl);

  AppEvent makeKeyDown(Keycode k, Scancode sc) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, k, sc)
    );
  }

  assert(ui.isFrameRequested(ctrl));

  // Page 1 active: [D] toggles FlexDirection and consumes event
  auto hrD = ctrl.handleEvent(makeKeyDown(Keycode.d, Scancode.d));
  assert(hrD.consume);
  assert(pageHandle.get().direction == FlexDirection.column);
  runQueuedEvents(ui);
  assert(demoHandle.get().statusText.length > 0);

  // Page 1 active: [M] is unrelated and must not be consumed or trigger update
  auto hrM = ctrl.handleEvent(makeKeyDown(Keycode.m, Scancode.m));
  assert(hrM == HandleResult.nothing());
  assert(!hrM.consume);

  // Page 1 alpha pulse animates in onFrame
  const float alphaBefore = pageHandle.get().alphaValue;
  assert(ctrl.onFrame(FrameTime(0, 0.016f)) == Effects());
  assert(pageHandle.get().alphaValue != alphaBefore);

  // Switch away from Page 1: shortcuts ignored and pulse stopped
  demoHandle.mutate((dm) { dm.activePage = 1; });
  runQueuedEvents(ui);
  assert(ctrl.onFrame(FrameTime(0, 0.016f)) == Effects());

  auto hrD2 = ctrl.handleEvent(makeKeyDown(Keycode.d, Scancode.d));
  assert(hrD2 == HandleResult.nothing());
  assert(!hrD2.consume);
  assert(pageHandle.get().direction == FlexDirection.column);

  // Switch back to Page 1: onModelsChanged restarts the pulse
  demoHandle.mutate((dm) { dm.activePage = 0; });
  runQueuedEvents(ui);
  const float alphaBefore2 = pageHandle.get().alphaValue;
  ctrl.onFrame(FrameTime(0, 0.016f));
  assert(pageHandle.get().alphaValue != alphaBefore2);
}
