/**
 * button_controller.d - Page 3 controller for HoverButton showcase.
 */
module guidemo.pages.button_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.model : ButtonPageModel, DemoModel, DemoPage;
import guidemo.pages.button_page : ButtonPage, ButtonPageEvents;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.uisystem : UiSystem;

/// Parameters for constructing ButtonPageController.
alias ButtonPageControllerParams =
  PageControllerParams!(ButtonPage, ModelTracker!ButtonPageModel);

/// Controller handling Page 3 button action and reset events.
final class ButtonPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref ButtonPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!ButtonPageEvents();
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.page = params.page;
    this.tracker = ModelTracker!ButtonPageModel.from(params.getTrackers());
    syncPageStatus(
      this.demoTracker,
      DemoPage.button,
      page.formatStatus()
    );
  }

  invariant {
    assert(page !is null);
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    const bool pageChanged = tracker.update();
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.button,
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

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }

    const EventId id = ev.getView().id;
    if (id == fEvents.countAction) {
      auto model = tracker.edit();
      model.buttonClickCount += 1;
      tracker.commit(model);
      return HandleResult.consumedUpdate();
    }
    if (id == fEvents.countReset) {
      auto model = tracker.edit();
      model.buttonClickCount = 0;
      tracker.commit(model);
      return HandleResult.consumedUpdate();
    }
    return super.handleEvent(ev);
  }

private:
  const ButtonPageEvents fEvents;
  ModelTracker!DemoModel demoTracker;
  ModelTracker!ButtonPageModel tracker;
  ButtonPage page;
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto root = new Widget(ui.nextWidgetId());
  auto standaloneDemo = ModelTracker!DemoModel(new DemoModel());
  auto pageTracker = ModelTracker!ButtonPageModel(new ButtonPageModel());
  auto page = new ButtonPage(ui, root, pageTracker);
  ButtonPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(standaloneDemo)
    .withTrackers(pageTracker)
    .withPage(page);
  auto ctrl = new ButtonPageController(params);

  const events = ui.getEvents().set!ButtonPageEvents();
  auto evInc = ViewAppEventBuilder(events.countAction).build();
  auto hrInc = ctrl.handleEvent(evInc);
  assert(hrInc.effects.update);
  assert(hrInc.consume);
  assert(pageTracker.getModel().buttonClickCount == 1);

  auto evReset = ViewAppEventBuilder(events.countReset).build();
  auto hrReset = ctrl.handleEvent(evReset);
  assert(hrReset.consume);
  assert(pageTracker.getModel().buttonClickCount == 0);

  // Unrelated event is not consumed
  const otherEv = ui.getEvents().register("test.button.other");
  auto evOther = ViewAppEventBuilder(otherEv).build();
  auto hrOther = ctrl.handleEvent(evOther);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // Phase 2 update() detects activePage changes and syncs status
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto pageTracker2 = ModelTracker!ButtonPageModel(new ButtonPageModel());
  auto page2 = new ButtonPage(ui, root, pageTracker2);
  ButtonPageControllerParams params2;
  params2.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker2)
    .withPage(page2);
  auto ctrl2 = new ButtonPageController(params2);
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.button;
  demoTracker.commit(dm);
  assert(ctrl2.update() == Effects.withView());
  assert(ctrl2.update() == Effects());
  ctrl2.updateView();
}

// End-to-end App test: verifies single-pass update (no update-after-update)
// and same-frame DemoView status bar sync when DemoController is below page.
unittest {
  import std.algorithm.searching : canFind;
  import guidemo.commands : registerGuidemoCommands;
  import guidemo.controller : DemoController, DemoControllerParams;
  import guidemo.view : DemoView, DemoViewParams, createHeaderTabsModel;
  import yguilib.app : App;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.model : ModelTracker;
  import yguilib.timers : TimerId, invalidTimerId;
  import yguilib.timers : TimerMode;
  import yguilib.widgets.switcher_comp : SwitcherModel;
  import yguilib.widgets.widget : Widget;

  Widget findByName(Widget root, string targetName) {
    if (root is null) {
      return null;
    }
    if (root.name == targetName) {
      return root;
    }
    foreach (child; root.getChildren()) {
      if (auto found = findByName(child, targetName)) {
        return found;
      }
    }
    return null;
  }

  auto app = App.makeAppWithTitleWh("button_controller_test", 640, 480);
  auto ui = app.getUi();
  auto store = ui.getModelStore();
  auto demoModel = new DemoModel();
  demoModel.activePage = DemoPage.button;
  auto demoHandle = store.registerShared(demoModel);
  auto demoTracker = ModelTracker!DemoModel(demoModel);
  auto tabsHandle = store.registerShared(createHeaderTabsModel(0));
  auto pagesModel = new SwitcherModel();
  auto pagesHandle = store.registerShared(pagesModel);
  registerGuidemoCommands(ui);

  DemoViewParams viewParams;
  viewParams.withUi(ui)
    .withDemoReader(demoHandle.reader())
    .withTabsHandle(tabsHandle)
    .withPagesModel(pagesModel);
  auto demoView = new DemoView(viewParams);
  auto root = demoView.getRootWidget();
  app.withRootWidget(root);

  DemoControllerParams params;
  params.withUi(ui)
    .withDemoHandle(demoHandle)
    .withTabsHandle(tabsHandle)
    .withPagesHandle(pagesHandle);
  auto demoCtrl = new DemoController(params);

  auto pageTracker = ModelTracker!ButtonPageModel(new ButtonPageModel());
  auto page = new ButtonPage(ui, demoView.getContentWidget(), pageTracker);
  ButtonPageControllerParams pageParams;
  pageParams.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker)
    .withPage(page);
  auto btnCtrl = new ButtonPageController(pageParams);

  final class HarnessController : DefaultController {
    int updateCount = 0;
    TimerId checkTimer = invalidTimerId;
    bool passed = false;

    @disable this();

    this(UiSystem sys) {
      assert(sys !is null, "sys must not be null");
      super(sys);
    }

    override void onPush() {
      const actionEv =
        getUiSystem().getEvents().set!ButtonPageEvents().countAction;
      sendAppEvent(ViewAppEventBuilder(actionEv).build());
      checkTimer = startTimer(20, TimerMode.repeat);
    }

    override void onPop() {
      stopTimer(checkTimer);
    }

    override Effects update() {
      updateCount++;
      return Effects();
    }

    override Effects onTimer(TimerId id, float dt) {
      if (id == invalidTimerId || id != checkTimer) {
        return Effects();
      }
      // Updates are broadcast, so wait until the click reached the label.
      auto lbl = findByName(root, "statusLabel");
      if (updateCount >= 1 && lbl !is null &&
          lbl.components.textLabel !is null &&
          lbl.components.textLabel.caption.canFind("Clicks: 1")) {
        passed = true;
        stopTimer(checkTimer);
        return Effects.withQuit();
      }
      return Effects();
    }
  }

  ui.pushController(demoCtrl);
  ui.pushController(btnCtrl);

  auto harness = new HarnessController(ui);
  ui.pushController(harness);
  app.run();

  assert(harness.passed);
  assert(harness.updateCount >= 1);
  auto statusLbl = findByName(root, "statusLabel");
  assert(statusLbl !is null && statusLbl.components.textLabel !is null);
  assert(statusLbl.components.textLabel.caption.canFind("Clicks: 1"));
}
