/**
 * simple_button_controller.d - Page 9 controller for the plain push
 * button showcase.
 */
module guidemo.pages.simple_button_controller;

import guidemo.common : PageModelParams, syncPageStatusHandle;
import guidemo.model : DemoModel, DemoPage, SimpleButtonPageModel;
import guidemo.pages.simple_button_page : SimpleButtonPage,
  SimpleButtonPageEvents;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle;

/// Parameters for constructing SimpleButtonPageController.
alias SimpleButtonPageControllerParams =
  PageModelParams!(SimpleButtonPage, ModelHandle!SimpleButtonPageModel);

/// Controller counting button clicks and toggling the target button.
final class SimpleButtonPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref SimpleButtonPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!SimpleButtonPageEvents();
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
    syncPageStatusHandle(fDemo, DemoPage.simpleButton, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    syncPageStatusHandle(fDemo, DemoPage.simpleButton, page.formatStatus());
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }

    const EventId id = ev.getView().id;
    if (id == fEvents.toggle) {
      fModel.mutate((m) {
        m.targetEnabled = !m.targetEnabled;
        m.lastAction = m.targetEnabled ? "enable" : "disable";
      });
      return HandleResult.consumed();
    }
    const string action = actionFromEventId(id);
    if (action.length == 0) {
      return super.handleEvent(ev);
    }
    fModel.mutate((m) {
      m.clickCount++;
      m.lastAction = action;
    });
    return HandleResult.consumed();
  }

private:
  /// Returns the action label of a counting button event, or empty.
  string actionFromEventId(EventId id) const {
    if (id == fEvents.primary) {
      return "primary";
    }
    if (id == fEvents.secondary) {
      return "secondary";
    }
    if (id == fEvents.danger) {
      return "danger";
    }
    if (id == fEvents.target) {
      return "target";
    }
    if (id == fEvents.fixed) {
      return "fixed";
    }
    if (id == fEvents.autoSize) {
      return "auto";
    }
    return null;
  }

  const SimpleButtonPageEvents fEvents;
  ModelHandle!DemoModel fDemo;
  ModelHandle!SimpleButtonPageModel fModel;
  SimpleButtonPage page;
}

unittest {
  import std.algorithm.searching : canFind;
  import guidemo.pages.simple_button_page : simpleBtnDisabledFocusGroup,
    simpleBtnSizingFocusGroup, simpleBtnStylesFocusGroup;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto root = new Widget(ui.nextWidgetId());
  auto demoHandle = store.createShared!DemoModel();
  auto pageHandle = store.createShared!SimpleButtonPageModel();
  auto page = new SimpleButtonPage(ui, root, pageHandle.reader());
  SimpleButtonPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new SimpleButtonPageController(params);
  ui.pushController(ctrl);
  assert(page.getPrimaryButton().inputEnabled);
  assert(page.getTargetButton().inputEnabled);
  assert(page.getToggleButton().inputEnabled);

  // Style buttons count clicks and record the last action.
  const events = ui.getEvents().set!SimpleButtonPageEvents();
  auto primaryEv = ViewAppEventBuilder(events.primary).build();
  assert(ctrl.handleEvent(primaryEv).consume);
  auto dangerEv = ViewAppEventBuilder(events.danger).build();
  const hrDanger = ctrl.handleEvent(dangerEv);
  assert(hrDanger.consume);
  assert(pageHandle.get().clickCount == 2);
  assert(pageHandle.get().lastAction == "danger");

  // Toggle disables the target button after queued drain.
  auto toggleEv = ViewAppEventBuilder(events.toggle).build();
  assert(ctrl.handleEvent(toggleEv).consume);
  assert(!pageHandle.get().targetEnabled);
  runQueuedEvents(ui);
  assert(!page.getTargetButton().inputEnabled);
  assert(page.formatTargetState() == "Target button: disabled");
  assert(page.formatStatus() ==
    "Clicks: 2 | Last: disable | Target: disabled");

  // Toggling again re-enables it; target clicks count.
  ctrl.handleEvent(toggleEv);
  runQueuedEvents(ui);
  assert(page.getTargetButton().inputEnabled);
  auto targetEv = ViewAppEventBuilder(events.target).build();
  assert(ctrl.handleEvent(targetEv).consume);
  assert(pageHandle.get().clickCount == 3);
  assert(page.formatStats() == "Clicks: 3 | Last action: target");

  // Unrelated event is not consumed.
  const otherEvId = ui.getEvents().register("test.simpleButton.other");
  auto otherEv = ViewAppEventBuilder(otherEvId).build();
  auto hrOther = ctrl.handleEvent(otherEv);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // ModelStore notifications sync status when activePage changes.
  demoHandle.mutate((dm) { dm.activePage = DemoPage.simpleButton; });
  runQueuedEvents(ui);
  assert(demoHandle.get().statusText.canFind("Clicks: 3"));

  // Each section card is a named focus group of its buttons.
  ui.focusWidget(page.getPrimaryButton());
  assert(ui.getFocusedWidget() is page.getPrimaryButton());
  assert(ui.focusGroupWithName(simpleBtnDisabledFocusGroup));
  assert(ui.getFocusedWidget() is page.getTargetButton());
  assert(ui.focusGroupWithName(simpleBtnSizingFocusGroup));
  assert(ui.getFocusedWidget().name == "simpleBtnFixed");
  assert(ui.focusGroupWithName(simpleBtnStylesFocusGroup));
  assert(ui.getFocusedWidget() is page.getPrimaryButton());
  ui.clearFocus();
}
