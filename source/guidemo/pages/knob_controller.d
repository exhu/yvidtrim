/**
 * knob_controller.d - Page 8 controller for the cursor-locked drag value
 * knob showcase.
 */
module guidemo.pages.knob_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.model : DemoModel, DemoPage, KnobPageModel;
import guidemo.pages.knob_page : KnobPage, KnobPageEvents;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.widgets.input_comp : MouseEvent;

/// Value change per pixel of horizontal relative drag motion.
enum float knobSensitivity = 0.01f;

/// Parameters for constructing KnobPageController.
alias KnobPageControllerParams =
  PageControllerParams!(KnobPage, ModelTracker!KnobPageModel);

/// Controller translating locked-cursor drag deltas into knob value changes.
final class KnobPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(
    ref PageControllerParams!(KnobPage, ModelTracker!KnobPageModel) params
  ) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!KnobPageEvents();
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.tracker = ModelTracker!KnobPageModel.from(params.getTrackers());
    this.page = params.page;
    syncPageStatus(this.demoTracker, DemoPage.knob, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    const bool pageChanged = tracker.update();
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.knob,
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
    if (id == fEvents.down) {
      commitDragging(true);
    } else if (id == fEvents.up) {
      commitDragging(false);
    } else if (id == fEvents.drag) {
      const auto val =
        ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
      if (val.relX == 0.0f) {
        return HandleResult.consumed();
      }
      auto m = tracker.edit();
      m.value += val.relX * knobSensitivity;
      tracker.commit(m);
    } else {
      return super.handleEvent(ev);
    }
    return HandleResult.consumedUpdate();
  }

private:
  void commitDragging(bool dragging) {
    auto m = tracker.edit();
    m.dragging = dragging;
    tracker.commit(m);
  }

  const KnobPageEvents fEvents;
  ModelTracker!DemoModel demoTracker;
  ModelTracker!KnobPageModel tracker;
  KnobPage page;
}

unittest {
  import std.math : isClose;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto root = new Widget(ui.nextWidgetId());
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto knobTracker = ModelTracker!KnobPageModel(new KnobPageModel());
  auto page = new KnobPage(ui, root, knobTracker);
  KnobPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(knobTracker)
    .withPage(page);
  auto ctrl = new KnobPageController(params);

  const events = ui.getEvents().set!KnobPageEvents();
  auto downEv = ViewAppEventBuilder(events.down).build();
  assert(ctrl.handleEvent(downEv).consume);
  assert(knobTracker.getModel().dragging);

  // Locked drag: local coords stay at the press point, deltas in relX/relY.
  auto dragVal = MouseEvent.AppEventViewValue.pack(
    MouseEvent.PackParams(10.0f, 10.0f, 1, true, 25.0f, 7.0f, 30.0f, 30.0f)
  );
  auto dragEv = ViewAppEventBuilder(events.drag)
    .payload(dragVal)
    .build();
  assert(ctrl.handleEvent(dragEv).consume);
  assert(isClose(knobTracker.getModel().value, 25.0f * knobSensitivity));

  // Negative relX beyond any widget/window bound keeps accumulating.
  auto backVal = MouseEvent.AppEventViewValue.pack(
    MouseEvent.PackParams(10.0f, 10.0f, 1, true, -5000.0f, 0.0f, 30.0f, 30.0f)
  );
  auto backEv = ViewAppEventBuilder(events.drag)
    .payload(backVal)
    .build();
  ctrl.handleEvent(backEv);
  assert(isClose(
    knobTracker.getModel().value,
    (25.0f - 5000.0f) * knobSensitivity
  ));

  // Vertical-only drag is ignored.
  const float before = knobTracker.getModel().value;
  auto vertVal = MouseEvent.AppEventViewValue.pack(
    MouseEvent.PackParams(10.0f, 10.0f, 1, true, 0.0f, 40.0f, 30.0f, 30.0f)
  );
  auto vertEv = ViewAppEventBuilder(events.drag)
    .payload(vertVal)
    .build();
  ctrl.handleEvent(vertEv);
  assert(knobTracker.getModel().value == before);

  auto upEv = ViewAppEventBuilder(events.up).build();
  assert(ctrl.handleEvent(upEv).consume);
  assert(!knobTracker.getModel().dragging);

  // View reflects the model after updateView.
  ctrl.updateView();
  assert(page.formatValue() == "-49.75");

  // Unrelated event is not consumed.
  const otherEvId = ui.getEvents().register("test.knob.other");
  auto otherEv = ViewAppEventBuilder(otherEvId).build();
  auto hrOther = ctrl.handleEvent(otherEv);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // Phase 2 update() detects DemoModel.activePage change.
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.knob;
  demoTracker.commit(dm);
  assert(ctrl.update() == Effects.withView());
  ctrl.updateView();
}
