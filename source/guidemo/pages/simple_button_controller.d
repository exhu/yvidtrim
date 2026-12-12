/**
 * simple_button_controller.d - Page 9 controller for the plain push
 * button showcase.
 */
module guidemo.pages.simple_button_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.model : DemoModel, DemoPage, SimpleButtonPageModel;
import guidemo.pages.simple_button_page : SimpleButtonPage,
  SimpleButtonPageEvents;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;

/// Parameters for constructing SimpleButtonPageController.
alias SimpleButtonPageControllerParams =
  PageControllerParams!(SimpleButtonPage, ModelTracker!SimpleButtonPageModel);

/// Controller counting button clicks and toggling the target button.
final class SimpleButtonPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref SimpleButtonPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!SimpleButtonPageEvents();
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.tracker =
      ModelTracker!SimpleButtonPageModel.from(params.getTrackers());
    this.page = params.page;
    syncPageStatus(
      this.demoTracker,
      DemoPage.simpleButton,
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
      DemoPage.simpleButton,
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

  override bool updateView() {
    page.update();
    return true;
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }

    const EventId id = ev.getView().id;
    if (id == fEvents.toggle) {
      auto m = tracker.edit();
      m.targetEnabled = !m.targetEnabled;
      m.lastAction = m.targetEnabled ? "enable" : "disable";
      tracker.commit(m);
      return HandleResult.consumedUpdate();
    }
    const string action = actionFromEventId(id);
    if (action.length == 0) {
      return super.handleEvent(ev);
    }
    auto m = tracker.edit();
    m.clickCount++;
    m.lastAction = action;
    tracker.commit(m);
    return HandleResult.consumedUpdate();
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
  ModelTracker!DemoModel demoTracker;
  ModelTracker!SimpleButtonPageModel tracker;
  SimpleButtonPage page;
}

unittest {
  import guidemo.pages.simple_button_page : simpleBtnDisabledFocusGroup,
    simpleBtnSizingFocusGroup, simpleBtnStylesFocusGroup;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto root = new Widget(ui.nextWidgetId());
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto pageTracker =
    ModelTracker!SimpleButtonPageModel(new SimpleButtonPageModel());
  auto page = new SimpleButtonPage(ui, root, pageTracker);
  SimpleButtonPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker)
    .withPage(page);
  auto ctrl = new SimpleButtonPageController(params);
  assert(page.getPrimaryButton().inputEnabled);
  assert(page.getTargetButton().inputEnabled);
  assert(page.getToggleButton().inputEnabled);

  // Style buttons count clicks and record the last action.
  const events = ui.getEvents().set!SimpleButtonPageEvents();
  auto primaryEv = ViewAppEventBuilder(events.primary).build();
  assert(ctrl.handleEvent(primaryEv).consume);
  auto dangerEv = ViewAppEventBuilder(events.danger).build();
  const hrDanger = ctrl.handleEvent(dangerEv);
  assert(hrDanger.effects.update);
  assert(hrDanger.consume);
  assert(pageTracker.getModel().clickCount == 2);
  assert(pageTracker.getModel().lastAction == "danger");

  // Toggle disables the target button after updateView.
  auto toggleEv = ViewAppEventBuilder(events.toggle).build();
  assert(ctrl.handleEvent(toggleEv).consume);
  assert(!pageTracker.getModel().targetEnabled);
  assert(ctrl.update() == Effects.withView());
  ctrl.updateView();
  assert(!page.getTargetButton().inputEnabled);
  assert(page.formatTargetState() == "Target button: disabled");
  assert(page.formatStatus() ==
    "Clicks: 2 | Last: disable | Target: disabled");

  // Toggling again re-enables it; target clicks count.
  ctrl.handleEvent(toggleEv);
  ctrl.update();
  ctrl.updateView();
  assert(page.getTargetButton().inputEnabled);
  auto targetEv = ViewAppEventBuilder(events.target).build();
  assert(ctrl.handleEvent(targetEv).consume);
  assert(pageTracker.getModel().clickCount == 3);
  assert(page.formatStats() == "Clicks: 3 | Last action: target");

  // Unrelated event is not consumed.
  const otherEvId = ui.getEvents().register("test.simpleButton.other");
  auto otherEv = ViewAppEventBuilder(otherEvId).build();
  auto hrOther = ctrl.handleEvent(otherEv);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // Phase 2 update() detects DemoModel.activePage change.
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.simpleButton;
  demoTracker.commit(dm);
  assert(ctrl.update() == Effects.withView());
  ctrl.updateView();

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
