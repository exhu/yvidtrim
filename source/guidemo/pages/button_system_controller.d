/**
 * button_system_controller.d - Page 4 controller: action and reset events.
 */
module guidemo.pages.button_system_controller;

import guidemo.common : PageModelParams, syncPageStatusHandle;
import guidemo.model : ButtonSystemPageModel, DemoModel, DemoPage;
import guidemo.pages.button_system_page : ButtonSystemPage,
  ButtonSystemPageEvents;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle;

/// Parameters for constructing ButtonSystemPageController.
alias ButtonSystemPageControllerParams =
  PageModelParams!(ButtonSystemPage, ModelHandle!ButtonSystemPageModel);

/// Controller handling Page 4 system-driven button action and reset events.
final class ButtonSystemPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref ButtonSystemPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!ButtonSystemPageEvents();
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
    syncPageStatusHandle(fDemo, DemoPage.buttonSystem, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    syncPageStatusHandle(fDemo, DemoPage.buttonSystem, page.formatStatus());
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
  const ButtonSystemPageEvents fEvents;
  ModelHandle!DemoModel fDemo;
  ModelHandle!ButtonSystemPageModel fModel;
  ButtonSystemPage page;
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
  auto pageHandle = store.createShared!ButtonSystemPageModel();
  auto page = new ButtonSystemPage(ui, root, pageHandle.reader());
  ButtonSystemPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new ButtonSystemPageController(params);
  ui.pushController(ctrl);

  const events = ui.getEvents().set!ButtonSystemPageEvents();
  auto evInc = ViewAppEventBuilder(events.countAction).build();
  auto hrInc = ctrl.handleEvent(evInc);
  assert(hrInc.consume);
  assert(pageHandle.get().buttonClickCount == 1);

  auto evReset = ViewAppEventBuilder(events.countReset).build();
  auto hrReset = ctrl.handleEvent(evReset);
  assert(hrReset.consume);
  assert(pageHandle.get().buttonClickCount == 0);

  // Page 3 event is not consumed
  const otherEv = ui.getEvents().register("test.buttonSystem.other");
  auto evOther = ViewAppEventBuilder(otherEv).build();
  auto hrOther = ctrl.handleEvent(evOther);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // ModelStore notifications sync status when activePage changes
  auto demoHandle2 = store.createShared!DemoModel();
  auto pageHandle2 = store.createShared!ButtonSystemPageModel();
  auto page2 = new ButtonSystemPage(ui, root, pageHandle2.reader());
  ButtonSystemPageControllerParams params2;
  params2.withUi(ui)
    .withDemo(demoHandle2)
    .withModels(pageHandle2)
    .withPage(page2);
  auto ctrl2 = new ButtonSystemPageController(params2);
  ui.pushController(ctrl2);
  demoHandle2.mutate((dm) { dm.activePage = DemoPage.buttonSystem; });
  runQueuedEvents(ui);
  assert(demoHandle2.get().statusText.canFind("Clicks: 0"));
}
