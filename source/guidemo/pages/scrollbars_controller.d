/**
 * scrollbars_controller.d - Page 6 controller for Scrollbars showcase.
 */
module guidemo.pages.scrollbars_controller;

import guidemo.common : PageModelParams, syncPageStatusHandle;
import guidemo.model : DemoModel, DemoPage, ScrollbarsPageModel;
import guidemo.pages.scrollbars_page : ScrollbarsPage, ScrollbarsPageEvents,
  ScrollbarsPageModels, playgroundDefaultWidth;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.controls.scrollbars : ScrollbarModel;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle;

/// Parameters for constructing ScrollbarsPageController.
alias ScrollbarsPageControllerParams =
  PageModelParams!(ScrollbarsPage, ScrollbarsPageModels);

/// Minimum playground scrollbar width in pixels.
enum float playgroundMinWidth = 260.0f;
/// Playground scrollbar width change per narrow/widen click.
enum float playgroundWidthStep = 75.0f;

/// Controller handling Page 6 scrollbar position and playground events.
final class ScrollbarsPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref ScrollbarsPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!ScrollbarsPageEvents();
    fDemo = params.getDemo();
    auto models = params.getModels();
    fModel = models.page;
    fPlayground = models.playground;
    page = params.page;
    auto store = params.ui.getModelStore();
    if (!fDemo.getSlotId().isNull) {
      store.watchController(fDemo.getSlotId(), this);
    }
    if (!fModel.getSlotId().isNull) {
      store.watchController(fModel.getSlotId(), this);
    }
    if (!fPlayground.getSlotId().isNull) {
      store.watchController(fPlayground.getSlotId(), this);
    }
    syncPageStatusHandle(fDemo, DemoPage.scrollbars, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    syncPageStatusHandle(fDemo, DemoPage.scrollbars, page.formatStatus());
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }

    if (handleScrollEvent(ev) || handleMutation(ev.getView().id)) {
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

private:
  bool handleScrollEvent(in AppEvent ev) {
    import yguilib.controls.scrollbars : ScrollPos;

    const EventId id = ev.getView().id;
    auto model = fModel.edit();
    bool handled = true;
    if (id == fEvents.horizScroll) {
      model.hScroll = ev.getView().payload.get!ScrollPos().offset;
    } else if (id == fEvents.vertScroll) {
      model.vScroll = ev.getView().payload.get!ScrollPos().offset;
    } else if (id == fEvents.liveScroll) {
      model.liveValue = ev.getView().payload.get!ScrollPos().offset;
      model.liveEventCount += 1;
    } else if (id == fEvents.releaseScroll) {
      model.releaseValue = ev.getView().payload.get!ScrollPos().offset;
      model.releaseEventCount += 1;
    } else if (id == fEvents.jumpScroll) {
      model.jumpValue = ev.getView().payload.get!ScrollPos().offset;
      model.jumpEventCount += 1;
    } else if (id == fEvents.playgroundScroll) {
      model.playgroundValue = ev.getView().payload.get!ScrollPos().offset;
    } else {
      handled = false;
    }
    fModel.commit(model);
    return handled;
  }

  bool handleMutation(EventId id) {
    if (id == fEvents.visDec) {
      shrinkVisibleSize();
    } else if (id == fEvents.visInc) {
      growVisibleSize();
    } else if (id == fEvents.rangeToggle) {
      togglePlaygroundRange();
    } else if (id == fEvents.narrowBar) {
      commitBarWidth(narrowedWidth(fModel.get().playgroundBarWidth));
    } else if (id == fEvents.widenBar) {
      commitBarWidth(widenedWidth(fModel.get().playgroundBarWidth));
    } else if (id == fEvents.resetBar) {
      resetPlayground();
    } else {
      return false;
    }
    return true;
  }

  /// Halves the playground visible size (min 20).
  void shrinkVisibleSize() {
    fPlayground.mutate((m) {
      if (m.visibleSize > 20) {
        m.visibleSize = (m.visibleSize > 100) ? (m.visibleSize / 2) : 20;
      }
    });
  }

  /// Doubles the playground visible size (max 1000).
  void growVisibleSize() {
    fPlayground.mutate((m) {
      if (m.visibleSize < 1000) {
        m.visibleSize = (m.visibleSize < 500) ? (m.visibleSize * 2) : 1000;
      }
    });
  }

  /// Toggles the playground range max between 1000 and 10000.
  void togglePlaygroundRange() {
    fPlayground.mutate((m) {
      m.max = (m.max <= 1000) ? 10000 : 1000;
      if (m.value > m.max) {
        m.value = m.max;
      }
    });
    syncPlaygroundValue();
  }

  /// Resets the playground scrollbar model and width to defaults.
  void resetPlayground() {
    fPlayground.mutate((m) {
      m.min = 0;
      m.max = 1000;
      m.value = 200;
      m.visibleSize = 200;
      m.stepSize = 50;
    });
    commitBarWidth(playgroundDefaultWidth);
    syncPlaygroundValue();
  }

  /// Copies the playground scrollbar value into the page model.
  void syncPlaygroundValue() {
    const long val = fPlayground.get().value;
    fModel.mutate((model) { model.playgroundValue = val; });
  }

  /// Stores the playground bar `width` in the page model.
  void commitBarWidth(float width) {
    fModel.mutate((model) { model.playgroundBarWidth = width; });
  }

  /// Returns `width` narrowed by one step (min `playgroundMinWidth`).
  static float narrowedWidth(float width) {
    if (width <= playgroundMinWidth) {
      return width;
    }
    const float w = width - playgroundWidthStep;
    return (w < playgroundMinWidth) ? playgroundMinWidth : w;
  }

  /// Returns `width` widened by one step (max `playgroundDefaultWidth`).
  static float widenedWidth(float width) {
    if (width >= playgroundDefaultWidth) {
      return width;
    }
    const float w = width + playgroundWidthStep;
    return (w > playgroundDefaultWidth) ? playgroundDefaultWidth : w;
  }

  const ScrollbarsPageEvents fEvents;
  ModelHandle!DemoModel fDemo;
  ModelHandle!ScrollbarsPageModel fModel;
  ModelHandle!ScrollbarModel fPlayground;
  ScrollbarsPage page;
}

unittest {
  import std.algorithm.searching : canFind;
  import yguilib.controls.scrollbars : ScrollPos;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : UiSystem, makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;

  ScrollbarsPageController makeController(
    UiSystem ui,
    Widget root,
    ModelHandle!DemoModel demoHandle,
    ScrollbarsPageModels models
  ) {
    auto page = new ScrollbarsPage(ui, root, models);
    ScrollbarsPageControllerParams params;
    params.withUi(ui)
      .withDemo(demoHandle)
      .withModels(models)
      .withPage(page);
    auto ctrl = new ScrollbarsPageController(params);
    ui.pushController(ctrl);
    return ctrl;
  }

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto root = new Widget(ui.nextWidgetId());
  auto demoHandle = store.createShared!DemoModel();
  auto models = ScrollbarsPageModels.make(store);
  auto ctrl = makeController(ui, root, demoHandle, models);

  const events = ui.getEvents().set!ScrollbarsPageEvents();
  auto evHScroll = ViewAppEventBuilder(events.horizScroll)
    .payload(ScrollPos(120))
    .build();
  assert(ctrl.handleEvent(evHScroll).consume);
  assert(models.page.get().hScroll == 120);

  auto evLive = ViewAppEventBuilder(events.liveScroll)
    .payload(ScrollPos(480))
    .build();
  assert(ctrl.handleEvent(evLive).consume);
  assert(models.page.get().liveValue == 480);
  assert(models.page.get().liveEventCount == 1);
  auto evJump = ViewAppEventBuilder(events.jumpScroll)
    .payload(ScrollPos(610))
    .build();
  assert(ctrl.handleEvent(evJump).consume);
  assert(models.page.get().jumpValue == 610);
  assert(models.page.get().jumpEventCount == 1);

  // Playground mutations edit the shared handles
  auto evVisDec = ViewAppEventBuilder(events.visDec).build();
  assert(ctrl.handleEvent(evVisDec).consume);
  assert(models.playground.get().visibleSize == 100);
  auto evRange = ViewAppEventBuilder(events.rangeToggle).build();
  assert(ctrl.handleEvent(evRange).consume);
  assert(models.playground.get().max == 10000);
  auto evNarrow = ViewAppEventBuilder(events.narrowBar).build();
  assert(ctrl.handleEvent(evNarrow).consume);
  assert(models.page.get().playgroundBarWidth == 495.0f);
  auto evReset = ViewAppEventBuilder(events.resetBar).build();
  assert(ctrl.handleEvent(evReset).consume);
  assert(models.playground.get().max == 1000);
  assert(models.playground.get().visibleSize == 200);
  assert(models.page.get().playgroundBarWidth == playgroundDefaultWidth);
  assert(models.page.get().playgroundValue == 200);

  // Unrelated event is not consumed
  const otherEvId = ui.getEvents().register("test.scrollbars.other");
  auto evOther = ViewAppEventBuilder(otherEvId).build();
  auto hrOther = ctrl.handleEvent(evOther);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // ModelStore notifications sync status when activePage changes
  auto demoHandle2 = store.createShared!DemoModel();
  auto models2 = ScrollbarsPageModels.make(store);
  makeController(ui, root, demoHandle2, models2);
  demoHandle2.mutate((dm) { dm.activePage = DemoPage.scrollbars; });
  runQueuedEvents(ui);
  assert(demoHandle2.get().statusText.canFind("Viewport:"));
}
