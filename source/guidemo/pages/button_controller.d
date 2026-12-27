/**
 * button_controller.d - Page 3 controller for HoverButton showcase.
 */
module guidemo.pages.button_controller;

import guidemo.common : PageModelParams, syncPageStatusHandle;
import guidemo.model : ButtonPageModel, DemoModel, DemoPage;
import guidemo.pages.button_page : ButtonPage, ButtonPageEvents;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle;
import yguilib.uisystem : UiSystem;

/// Parameters for constructing ButtonPageController.
alias ButtonPageControllerParams =
  PageModelParams!(ButtonPage, ModelHandle!ButtonPageModel);

/// Controller handling Page 3 button action and reset events.
final class ButtonPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref ButtonPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!ButtonPageEvents();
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
    syncPageStatusHandle(fDemo, DemoPage.button, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    syncPageStatusHandle(fDemo, DemoPage.button, page.formatStatus());
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }

    const EventId id = ev.getView().id;
    if (id == fEvents.countAction) {
      fModel.mutate((m) { m.buttonClickCount += 1; });
      return HandleResult.consumed();
    }
    if (id == fEvents.countReset) {
      fModel.mutate((m) { m.buttonClickCount = 0; });
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

private:
  const ButtonPageEvents fEvents;
  ModelHandle!DemoModel fDemo;
  ModelHandle!ButtonPageModel fModel;
  ButtonPage page;
}

unittest {
  import std.algorithm.searching : canFind;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto root = new Widget(ui.nextWidgetId());
  auto demoHandle = store.createShared!DemoModel();
  auto pageHandle = store.createShared!ButtonPageModel();
  auto page = new ButtonPage(ui, root, pageHandle.reader());
  ButtonPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new ButtonPageController(params);
  ui.pushController(ctrl);

  const events = ui.getEvents().set!ButtonPageEvents();
  auto evInc = ViewAppEventBuilder(events.countAction).build();
  auto hrInc = ctrl.handleEvent(evInc);
  assert(hrInc.consume);
  assert(pageHandle.get().buttonClickCount == 1);

  auto evReset = ViewAppEventBuilder(events.countReset).build();
  auto hrReset = ctrl.handleEvent(evReset);
  assert(hrReset.consume);
  assert(pageHandle.get().buttonClickCount == 0);

  // Unrelated event is not consumed
  const otherEv = ui.getEvents().register("test.button.other");
  auto evOther = ViewAppEventBuilder(otherEv).build();
  auto hrOther = ctrl.handleEvent(evOther);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // ModelStore notifications sync status when activePage changes
  auto demoHandle2 = store.createShared!DemoModel();
  auto pageHandle2 = store.createShared!ButtonPageModel();
  auto page2 = new ButtonPage(ui, root, pageHandle2.reader());
  ButtonPageControllerParams params2;
  params2.withUi(ui)
    .withDemo(demoHandle2)
    .withModels(pageHandle2)
    .withPage(page2);
  auto ctrl2 = new ButtonPageController(params2);
  ui.pushController(ctrl2);
  demoHandle2.mutate((dm) { dm.activePage = DemoPage.button; });
  runQueuedEvents(ui);
  assert(demoHandle2.get().statusText.canFind("Clicks: 0"));
}

// End-to-end App test: verifies same-frame DemoView status bar sync
// when DemoController is below page.
unittest {
  import std.algorithm.searching : canFind;
  import guidemo.commands : registerGuidemoCommands;
  import guidemo.controller : DemoController, DemoControllerParams;
  import guidemo.view : DemoView, DemoViewParams, createHeaderTabsModel;
  import yguilib.app : App;
  import yguilib.controller : Effects;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.timers : TimerId, TimerMode, invalidTimerId;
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

  auto pageHandle = store.createShared!ButtonPageModel();
  auto page = new ButtonPage(
    ui, demoView.getContentWidget(), pageHandle.reader()
  );
  ButtonPageControllerParams pageParams;
  pageParams.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto btnCtrl = new ButtonPageController(pageParams);

  final class HarnessController : DefaultController {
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

    override Effects onTimer(TimerId id, float dt) {
      if (id == invalidTimerId || id != checkTimer) {
        return Effects();
      }
      auto lbl = findByName(root, "statusLabel");
      if (lbl !is null &&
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
  auto statusLbl = findByName(root, "statusLabel");
  assert(statusLbl !is null && statusLbl.components.textLabel !is null);
  assert(statusLbl.components.textLabel.caption.canFind("Clicks: 1"));
}
