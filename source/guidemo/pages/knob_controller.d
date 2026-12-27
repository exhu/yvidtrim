/**
 * knob_controller.d - Page 8 controller for the cursor-locked drag value
 * knob showcase.
 */
module guidemo.pages.knob_controller;

import guidemo.common : PageModelParams, syncPageStatusHandle;
import guidemo.model : DemoModel, DemoPage, KnobPageModel;
import guidemo.pages.knob_page : KnobPage, KnobPageEvents;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle;
import yguilib.widgets.input_comp : MouseEvent;

/// Value change per pixel of horizontal relative drag motion.
enum float knobSensitivity = 0.01f;

/// Parameters for constructing KnobPageController.
alias KnobPageControllerParams =
  PageModelParams!(KnobPage, ModelHandle!KnobPageModel);

/// Controller translating locked-cursor drag deltas into knob value changes.
final class KnobPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref KnobPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!KnobPageEvents();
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
    syncPageStatusHandle(fDemo, DemoPage.knob, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    syncPageStatusHandle(fDemo, DemoPage.knob, page.formatStatus());
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }

    const EventId id = ev.getView().id;
    if (id == fEvents.down) {
      fModel.mutate((m) { m.dragging = true; });
    } else if (id == fEvents.up) {
      fModel.mutate((m) { m.dragging = false; });
    } else if (id == fEvents.drag) {
      const auto val =
        ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
      if (val.relX == 0.0f) {
        return HandleResult.consumed();
      }
      fModel.mutate((m) { m.value += val.relX * knobSensitivity; });
    } else {
      return super.handleEvent(ev);
    }
    return HandleResult.consumed();
  }

private:
  const KnobPageEvents fEvents;
  ModelHandle!DemoModel fDemo;
  ModelHandle!KnobPageModel fModel;
  KnobPage page;
}

unittest {
  import std.algorithm.searching : canFind;
  import std.math : isClose;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto root = new Widget(ui.nextWidgetId());
  auto demoHandle = store.createShared!DemoModel();
  auto knobHandle = store.createShared!KnobPageModel();
  auto page = new KnobPage(ui, root, knobHandle.reader());
  KnobPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(knobHandle)
    .withPage(page);
  auto ctrl = new KnobPageController(params);
  ui.pushController(ctrl);

  const events = ui.getEvents().set!KnobPageEvents();
  auto downEv = ViewAppEventBuilder(events.down).build();
  assert(ctrl.handleEvent(downEv).consume);
  assert(knobHandle.get().dragging);

  // Locked drag: local coords stay at the press point, deltas in relX/relY.
  auto dragVal = MouseEvent.AppEventViewValue.pack(
    MouseEvent.PackParams(10.0f, 10.0f, 1, true, 25.0f, 7.0f, 30.0f, 30.0f)
  );
  auto dragEv = ViewAppEventBuilder(events.drag)
    .payload(dragVal)
    .build();
  assert(ctrl.handleEvent(dragEv).consume);
  assert(isClose(knobHandle.get().value, 25.0f * knobSensitivity));

  // Negative relX beyond any widget/window bound keeps accumulating.
  auto backVal = MouseEvent.AppEventViewValue.pack(
    MouseEvent.PackParams(10.0f, 10.0f, 1, true, -5000.0f, 0.0f, 30.0f, 30.0f)
  );
  auto backEv = ViewAppEventBuilder(events.drag)
    .payload(backVal)
    .build();
  ctrl.handleEvent(backEv);
  assert(isClose(
    knobHandle.get().value,
    (25.0f - 5000.0f) * knobSensitivity
  ));

  // Vertical-only drag is ignored.
  const float before = knobHandle.get().value;
  auto vertVal = MouseEvent.AppEventViewValue.pack(
    MouseEvent.PackParams(10.0f, 10.0f, 1, true, 0.0f, 40.0f, 30.0f, 30.0f)
  );
  auto vertEv = ViewAppEventBuilder(events.drag)
    .payload(vertVal)
    .build();
  ctrl.handleEvent(vertEv);
  assert(knobHandle.get().value == before);

  auto upEv = ViewAppEventBuilder(events.up).build();
  assert(ctrl.handleEvent(upEv).consume);
  assert(!knobHandle.get().dragging);

  // View reflects the model after queued drain.
  runQueuedEvents(ui);
  assert(page.formatValue() == "-49.75");

  // Unrelated event is not consumed.
  const otherEvId = ui.getEvents().register("test.knob.other");
  auto otherEv = ViewAppEventBuilder(otherEvId).build();
  auto hrOther = ctrl.handleEvent(otherEv);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // ModelStore notifications sync status when activePage changes.
  demoHandle.mutate((dm) { dm.activePage = DemoPage.knob; });
  runQueuedEvents(ui);
  assert(demoHandle.get().statusText.canFind("-49.75"));
}
