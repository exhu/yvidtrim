/**
 * button_system_controller.d - Page 4 controller for AnimatedHoverButtonSystem.
 */
module guidemo.pages.button_system_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.model : ButtonSystemPageModel, DemoModel, DemoPage;
import guidemo.pages.button_system_page : ButtonSystemPage,
  ButtonSystemPageEvents;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;

/// Parameters for constructing ButtonSystemPageController.
alias ButtonSystemPageControllerParams =
  PageControllerParams!(ButtonSystemPage, ModelTracker!ButtonSystemPageModel);

/// Controller handling Page 4 system-driven button action and reset events.
final class ButtonSystemPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref ButtonSystemPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!ButtonSystemPageEvents();
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.page = params.page;
    this.tracker =
      ModelTracker!ButtonSystemPageModel.from(params.getTrackers());
    syncPageStatus(
      this.demoTracker,
      DemoPage.buttonSystem,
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
      DemoPage.buttonSystem,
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
  const ButtonSystemPageEvents fEvents;
  ModelTracker!DemoModel demoTracker;
  ModelTracker!ButtonSystemPageModel tracker;
  ButtonSystemPage page;
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto root = new Widget(ui.nextWidgetId());
  auto standaloneDemo = ModelTracker!DemoModel(new DemoModel());
  auto pageTracker = ModelTracker!ButtonSystemPageModel(
    new ButtonSystemPageModel()
  );
  auto page = new ButtonSystemPage(ui, root, pageTracker);
  ButtonSystemPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(standaloneDemo)
    .withTrackers(pageTracker)
    .withPage(page);
  auto ctrl = new ButtonSystemPageController(params);

  const events = ui.getEvents().set!ButtonSystemPageEvents();
  auto evInc = ViewAppEventBuilder(events.countAction).build();
  auto hrInc = ctrl.handleEvent(evInc);
  assert(hrInc.effects.update);
  assert(hrInc.consume);
  assert(pageTracker.getModel().buttonClickCount == 1);

  auto evReset = ViewAppEventBuilder(events.countReset).build();
  auto hrReset = ctrl.handleEvent(evReset);
  assert(hrReset.consume);
  assert(pageTracker.getModel().buttonClickCount == 0);

  // Page 3 event is not consumed
  const otherEv = ui.getEvents().register("test.buttonSystem.other");
  auto evOther = ViewAppEventBuilder(otherEv).build();
  auto hrOther = ctrl.handleEvent(evOther);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // Phase 2 update() syncs page visibility when activePage changes
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto pageTracker2 = ModelTracker!ButtonSystemPageModel(
    new ButtonSystemPageModel()
  );
  auto page2 = new ButtonSystemPage(ui, root, pageTracker2);
  ButtonSystemPageControllerParams params2;
  params2.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker2)
    .withPage(page2);
  auto ctrl2 = new ButtonSystemPageController(params2);
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.buttonSystem;
  demoTracker.commit(dm);
  assert(ctrl2.update() == Effects.withView());
  assert(ctrl2.update() == Effects());
  ctrl2.updateView();
}
