/**
 * virtlist_controller.d - Page 7 controller for VirtList showcase.
 */
module guidemo.pages.virtlist_controller;

import guidemo.common : PageModelParams, syncPageStatusHandle;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, VirtListPageModel;
import guidemo.pages.virtlist_items : HorizontalItemsModel,
  VerticalItemsModel;
import guidemo.pages.virtlist_page : VirtListPage, VirtListPageEvents,
  VirtListPageModels, VirtListWidgetCounts, hListDefaultCount,
  hViewportDefaultWidth, vListDefaultCount;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.controls.virtlist : VirtListModel;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle;
import yguilib.timers : invalidTimerId, TimerId, TimerMode;
import yguilib.uisystem : UiSystem;

/// Parameters for constructing VirtListPageController.
alias VirtListPageControllerParams =
  PageModelParams!(VirtListPage, VirtListPageModels);

/// Minimum horizontal VirtList viewport width in pixels.
enum float hViewportMinWidth = 300.0f;
/// Horizontal viewport width change per narrow/widen click.
enum float hViewportWidthStep = 70.0f;
/// Vertical item count used by the 10K / 50 toggle's small dataset.
enum size_t vListSmallCount = 50;

/// Controller handling Page 7 VirtList actions, metrics sync, and video pulse
/// animation timer lifecycle.
final class VirtListPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref VirtListPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!VirtListPageEvents();
    fDemo = params.getDemo();
    auto models = params.getModels();
    fModel = models.page;
    fVList = models.vList;
    fHList = models.hList;
    fVItems = models.vItems;
    fHItems = models.hItems;
    page = params.page;
    auto store = params.ui.getModelStore();
    if (!fDemo.getSlotId().isNull) {
      store.watchController(fDemo.getSlotId(), this);
    }
    if (!fModel.getSlotId().isNull) {
      store.watchController(fModel.getSlotId(), this);
    }
    if (!fVList.getSlotId().isNull) {
      store.watchController(fVList.getSlotId(), this);
    }
    if (!fHList.getSlotId().isNull) {
      store.watchController(fHList.getSlotId(), this);
    }
    if (!fVItems.getSlotId().isNull) {
      store.watchController(fVItems.getSlotId(), this);
    }
    if (!fHItems.getSlotId().isNull) {
      store.watchController(fHItems.getSlotId(), this);
    }
    syncTelemetry();
    syncAnimTimer();
    syncPageStatusHandle(fDemo, DemoPage.virtList, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onPop() {
    stopTimer(animTimerId);
  }

  override void onModelsChanged() {
    syncTelemetry();
    syncAnimTimer();
    syncPageStatusHandle(fDemo, DemoPage.virtList, page.formatStatus());
  }

  override Effects onTimer(TimerId id, float dt) {
    if (id == invalidTimerId || id != animTimerId) {
      return Effects();
    }
    syncTelemetry();
    syncAnimTimer();
    if (!isPageActive(fDemo.get(), DemoPage.virtList) ||
        !page.hasActiveVideos()) {
      return Effects();
    }
    page.tickAnimations(dt);
    return Effects();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }

    const EventId id = ev.getView().id;
    if (id == fEvents.vertChanged || id == fEvents.horizChanged) {
      syncTelemetry();
      syncAnimTimer();
      return HandleResult.consumed();
    }

    if (handleVerticalAction(id) || handleHorizontalAction(id)) {
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

private:
  bool syncTelemetry() {
    const auto vm = fVList.get();
    const auto hm = fHList.get();
    const VirtListWidgetCounts counts = page.getWidgetCounts();
    const auto cur = fModel.get();
    if (cur.vItemsCount == vm.itemsCount &&
        cur.vFirstVisible == vm.firstVisibleIndex &&
        cur.vVisibleCount == vm.visibleItemsCount &&
        cur.vActiveWidgets == counts.vActiveWidgets &&
        cur.vPooledWidgets == counts.vPooledWidgets &&
        cur.hItemsCount == hm.itemsCount &&
        cur.hFirstVisible == hm.firstVisibleIndex &&
        cur.hVisibleCount == hm.visibleItemsCount &&
        cur.hActiveWidgets == counts.hActiveWidgets &&
        cur.hPooledWidgets == counts.hPooledWidgets &&
        cur.recycledStopsCount == counts.recycledStopsCount &&
        cur.activeVideosCount == counts.activeVideosCount) {
      return false;
    }

    fModel.mutate((ed) {
      ed.vItemsCount = vm.itemsCount;
      ed.vFirstVisible = vm.firstVisibleIndex;
      ed.vVisibleCount = vm.visibleItemsCount;
      ed.vActiveWidgets = counts.vActiveWidgets;
      ed.vPooledWidgets = counts.vPooledWidgets;
      ed.hItemsCount = hm.itemsCount;
      ed.hFirstVisible = hm.firstVisibleIndex;
      ed.hVisibleCount = hm.visibleItemsCount;
      ed.hActiveWidgets = counts.hActiveWidgets;
      ed.hPooledWidgets = counts.hPooledWidgets;
      ed.recycledStopsCount = counts.recycledStopsCount;
      ed.activeVideosCount = counts.activeVideosCount;
    });
    return true;
  }

  bool handleVerticalAction(EventId id) {
    if (id == fEvents.expandRow) {
      expandVisibleRow();
    } else if (id == fEvents.insertAbove) {
      insertAboveViewport();
    } else if (id == fEvents.insertHere) {
      insertAtCurrent();
    } else if (id == fEvents.removeHere) {
      removeAtCurrent();
    } else if (id == fEvents.toggleCount) {
      toggleVerticalCount();
    } else if (id == fEvents.jump5000) {
      jumpToMiddle();
    } else {
      return false;
    }
    return true;
  }

  bool handleHorizontalAction(EventId id) {
    if (id == fEvents.horizResize) {
      resizeHorizontalItem();
    } else if (id == fEvents.horizInsert) {
      insertHorizontalClip();
    } else if (id == fEvents.horizRemove) {
      removeHorizontalClip();
    } else if (id == fEvents.horizNarrow) {
      commitHorizontalViewportWidth(
        narrowedWidth(fModel.get().hViewportWidth)
      );
    } else if (id == fEvents.horizWiden) {
      commitHorizontalViewportWidth(
        widenedWidth(fModel.get().hViewportWidth)
      );
    } else if (id == fEvents.horizReset) {
      resetHorizontalList();
    } else {
      return false;
    }
    return true;
  }

  /// Toggles expanded/oversized dimensions on a visible vertical row.
  void expandVisibleRow() {
    const auto vm = fVList.get();
    size_t targetIdx = size_t.max;
    fVItems.mutate((items) {
      targetIdx = items.toggleExpandNear(
        vm.firstVisibleIndex, vm.visibleItemsCount
      );
    });
    if (targetIdx == size_t.max) {
      return;
    }
    fVList.mutate((m) { m.updateItem(targetIdx); });
  }

  /// Inserts a new video row at index 0 to test anchor stability above view.
  void insertAboveViewport() {
    insertVerticalAt(0);
  }

  /// Inserts a new video row at the current first visible index.
  void insertAtCurrent() {
    insertVerticalAt(fVList.get().firstVisibleIndex);
  }

  /// Inserts a new video row at `idx` into the items and list models.
  void insertVerticalAt(size_t idx) {
    fVItems.mutate((items) { items.insertItemAt(idx); });
    fVList.mutate((m) { m.insertItems(idx, 1); });
  }

  /// Removes the item at the current first visible index.
  void removeAtCurrent() {
    const auto vm = fVList.get();
    if (vm.itemsCount == 0) {
      return;
    }
    const size_t idx = vm.firstVisibleIndex < vm.itemsCount
      ? vm.firstVisibleIndex
      : vm.itemsCount - 1;
    fVItems.mutate((items) { items.removeItemAt(idx); });
    fVList.mutate((m) { m.removeItems(idx, 1); });
  }

  /// Toggles vertical dataset size between 10,000 and 50 items.
  void toggleVerticalCount() {
    const size_t target = (fVList.get().itemsCount > vListSmallCount)
      ? vListSmallCount
      : vListDefaultCount;
    fVItems.mutate((items) { items.resetItems(target); });
    fVList.mutate((m) {
      m.itemsCount = target;
      m.requestScrollToIndex(0);
    });
  }

  /// Jumps the vertical list directly to index 5000 (or last item).
  void jumpToMiddle() {
    const size_t count = fVList.get().itemsCount;
    if (count == 0) {
      return;
    }
    const size_t target = (count > 5000) ? 5000 : (count / 2);
    fVList.mutate((m) { m.requestScrollToIndex(target); });
  }

  /// Toggles resized/oversized dimensions on a visible horizontal clip card.
  void resizeHorizontalItem() {
    const auto hm = fHList.get();
    size_t targetIdx = size_t.max;
    fHItems.mutate((items) {
      targetIdx = items.toggleResizeNear(
        hm.firstVisibleIndex, hm.visibleItemsCount
      );
    });
    if (targetIdx == size_t.max) {
      return;
    }
    fHList.mutate((m) { m.updateItem(targetIdx); });
  }

  /// Inserts a wide GOP segment card at the first visible horizontal index.
  void insertHorizontalClip() {
    const size_t idx = fHList.get().firstVisibleIndex;
    fHItems.mutate((items) { items.insertItemAt(idx); });
    fHList.mutate((m) { m.insertItems(idx, 1); });
  }

  /// Removes the card at the first visible horizontal index.
  void removeHorizontalClip() {
    const auto hm = fHList.get();
    if (hm.itemsCount == 0) {
      return;
    }
    const size_t idx = hm.firstVisibleIndex < hm.itemsCount
      ? hm.firstVisibleIndex
      : hm.itemsCount - 1;
    fHItems.mutate((items) { items.removeItemAt(idx); });
    fHList.mutate((m) { m.removeItems(idx, 1); });
  }

  /// Resets horizontal filmstrip items and viewport width.
  void resetHorizontalList() {
    fHItems.mutate((items) { items.resetItems(hListDefaultCount); });
    fHList.mutate((m) {
      m.itemsCount = hListDefaultCount;
      m.updateItems(0, hListDefaultCount);
      m.requestScrollToIndex(0);
    });
    commitHorizontalViewportWidth(hViewportDefaultWidth);
  }

  /// Stores the horizontal viewport `width` in the page model.
  void commitHorizontalViewportWidth(float width) {
    fModel.mutate((model) { model.hViewportWidth = width; });
  }

  /// Returns `width` narrowed by one step (min `hViewportMinWidth`).
  static float narrowedWidth(float width) {
    if (width <= hViewportMinWidth) {
      return width;
    }
    const float w = width - hViewportWidthStep;
    return (w < hViewportMinWidth) ? hViewportMinWidth : w;
  }

  /// Returns `width` widened by one step (max `hViewportDefaultWidth`).
  static float widenedWidth(float width) {
    if (width >= hViewportDefaultWidth) {
      return width;
    }
    const float w = width + hViewportWidthStep;
    return (w > hViewportDefaultWidth) ? hViewportDefaultWidth : w;
  }

  void syncAnimTimer() {
    const bool onPage = isPageActive(fDemo.get(), DemoPage.virtList);
    const bool active = onPage && page.hasActiveVideos();
    if (active) {
      if (animTimerId == invalidTimerId) {
        animTimerId = startTimer(33, TimerMode.repeat);
      }
    } else {
      stopTimer(animTimerId);
    }
  }

  const VirtListPageEvents fEvents;
  ModelHandle!DemoModel fDemo;
  ModelHandle!VirtListPageModel fModel;
  ModelHandle!VirtListModel fVList;
  ModelHandle!VirtListModel fHList;
  ModelHandle!VerticalItemsModel fVItems;
  ModelHandle!HorizontalItemsModel fHItems;
  VirtListPage page;
  TimerId animTimerId = invalidTimerId;
}

unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.virtlist : VirtListWidgetView, registerVirtList,
    virtListWidgetViewName;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;
  import yguilib.widgets.widget_view : findWidgetView;

  VirtListPageController makeController(
    UiSystem ui,
    Widget root,
    ModelHandle!DemoModel demoHandle,
    VirtListPageModels models
  ) {
    auto page = new VirtListPage(ui, root, models);
    VirtListPageControllerParams params;
    params.withUi(ui)
      .withDemo(demoHandle)
      .withModels(models)
      .withPage(page);
    auto ctrl = new VirtListPageController(params);
    ui.pushController(ctrl);
    return ctrl;
  }

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));

  auto root = new Widget(ui.nextWidgetId());
  auto demoHandle = store.createShared!DemoModel();
  auto models = VirtListPageModels.make(store);
  auto ctrl = makeController(ui, root, demoHandle, models);
  auto page = ctrl.page;

  // Initially inactive (Page 1 active): timer stopped
  assert(!ui.isTimerActive(ctrl.animTimerId));
  assert(models.page.get().vItemsCount == 10000);
  assert(models.page.get().hItemsCount == 1200);

  // Insert, remove, expand, and horizontal mutations update counts
  const events = ui.getEvents().set!VirtListPageEvents();
  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.insertAbove).build()).consume
  );
  runQueuedEvents(ui);
  assert(models.page.get().vItemsCount == 10001);

  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.insertHere).build()).consume
  );
  runQueuedEvents(ui);
  assert(models.page.get().vItemsCount == 10002);

  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.removeHere).build()).consume
  );
  runQueuedEvents(ui);
  assert(models.page.get().vItemsCount == 10001);

  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.expandRow).build()).consume
  );
  findWidgetView!VirtListWidgetView(ui, virtListWidgetViewName).update();

  assert(
    ctrl.handleEvent(
      ViewAppEventBuilder(events.horizInsert).build()
    ).consume
  );
  runQueuedEvents(ui);
  assert(models.page.get().hItemsCount == 1201);

  assert(
    ctrl.handleEvent(
      ViewAppEventBuilder(events.horizRemove).build()
    ).consume
  );
  runQueuedEvents(ui);
  assert(models.page.get().hItemsCount == 1200);

  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.horizNarrow).build()).consume
  );
  assert(models.page.get().hViewportWidth == 513.0f);
  runQueuedEvents(ui);
  assert(page.getHorizontalListRoot().rect.width == 513.0f);

  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.horizReset).build()).consume
  );
  assert(models.hItems.get().getItemsLength() == hListDefaultCount);
  runQueuedEvents(ui);
  assert(page.getHorizontalListRoot().rect.width == hViewportDefaultWidth);

  // Toggle count resets the vertical items model
  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.toggleCount).build()).consume
  );
  assert(models.vItems.get().getItemsLength() == vListSmallCount);
  assert(models.vList.get().itemsCount == vListSmallCount);
  runQueuedEvents(ui);
  assert(models.page.get().vItemsCount == vListSmallCount);

  // Unrelated event is not consumed
  const otherEvId = ui.getEvents().register("test.virtList.other");
  auto hrOther = ctrl.handleEvent(
    ViewAppEventBuilder(otherEvId).build()
  );
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // Switching activePage to DemoPage.virtList triggers onModelsChanged
  demoHandle.mutate((dm) { dm.activePage = DemoPage.virtList; });
  runQueuedEvents(ui);

  // Popping controller stops timer cleanly
  ctrl.onPop();
  assert(!ui.isTimerActive(ctrl.animTimerId));
}

// End-to-end App pipeline test: verifies Page 7 activation, 10,000-item
// layout, video animation timer lifecycle, and Jump 5000 recycling.
unittest {
  import yguilib.app : App;
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.widget : Widget;

  auto app = App.makeAppWithTitleWh("virtlist_page_test", 1280, 720);
  auto ui = app.getUi();
  auto store = ui.getModelStore();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));

  auto root = new Widget(ui.nextWidgetId());
  root.name = "testDemoRoot";
  app.withRootWidget(root);

  auto demoHandle = store.createShared!DemoModel();
  auto models = VirtListPageModels.make(store);
  auto page = new VirtListPage(ui, root, models);
  VirtListPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(models)
    .withPage(page);
  auto pageCtrl = new VirtListPageController(params);

  final class Page7HarnessController : DefaultController {
    VirtListPageController target;
    int step = 0;
    TimerId pollId = invalidTimerId;
    bool passed = false;

    @disable this();

    this(UiSystem sys, VirtListPageController targetCtrl) {
      assert(sys !is null, "sys must not be null");
      assert(targetCtrl !is null, "targetCtrl must not be null");
      super(sys);
      target = targetCtrl;
      pollId = startTimer(10, TimerMode.repeat);
    }

    override void onPop() {
      stopTimer(pollId);
    }

    override Effects onTimer(TimerId id, float dt) {
      if (id == invalidTimerId || id != pollId) {
        return Effects();
      }
      if (step == 0) {
        target.fDemo.mutate((dm) { dm.activePage = DemoPage.virtList; });
        step = 1;
        return Effects();
      }
      if (step == 1) {
        target.syncTelemetry();
        target.syncAnimTimer();
        const auto m = models.page.get();
        if (m.activeVideosCount > 0 &&
            getUiSystem().isTimerActive(target.animTimerId)) {
          assert(target.onTimer(target.animTimerId, 0.05f) == Effects());
          const jumpEv =
            getUiSystem().getEvents().set!VirtListPageEvents().jump5000;
          getUiSystem().sendAppEvent(
            ViewAppEventBuilder(jumpEv).build()
          );
          step = 2;
        }
        return Effects();
      }
      if (step == 2) {
        target.syncTelemetry();
        const auto m = models.page.get();
        if (m.vFirstVisible >= 4900) {
          assert(m.recycledStopsCount > 0);
          target.fDemo.mutate((dm) {
            dm.activePage = DemoPage.layoutPainter;
          });
          step = 3;
        }
        return Effects();
      }
      if (step == 3 && !getUiSystem().isTimerActive(target.animTimerId)) {
        passed = true;
        stopTimer(pollId);
        return Effects.withQuit();
      }
      return Effects();
    }
  }

  ui.pushController(pageCtrl);
  auto harness = new Page7HarnessController(ui, pageCtrl);
  ui.pushController(harness);
  app.run();
  assert(harness.passed);
}
