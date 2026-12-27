/**
 * virtlist_controller.d - Page 7 controller for VirtList showcase.
 */
module guidemo.pages.virtlist_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, VirtListPageModel;
import guidemo.pages.virtlist_items : HorizontalItemsModel,
  VerticalItemsModel;
import guidemo.pages.virtlist_page : VirtListPage, VirtListPageEvents,
  VirtListPageTrackers, hListDefaultCount, hViewportDefaultWidth,
  vListDefaultCount;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.controls.virtlist : VirtListModel;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.timers : invalidTimerId, TimerId, TimerMode;
import yguilib.uisystem : UiSystem;

/// Parameters for constructing VirtListPageController.
alias VirtListPageControllerParams =
  PageControllerParams!(VirtListPage, VirtListPageTrackers);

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
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.tracker =
      ModelTracker!VirtListPageModel.from(params.getTrackers().page);
    this.vListTracker = ModelTracker!VirtListModel.from(
      params.getTrackers().vList
    );
    this.hListTracker = ModelTracker!VirtListModel.from(
      params.getTrackers().hList
    );
    this.vItemsTracker = ModelTracker!VerticalItemsModel.from(
      params.getTrackers().vItems
    );
    this.hItemsTracker = ModelTracker!HorizontalItemsModel.from(
      params.getTrackers().hItems
    );
    this.page = params.page;
    syncAnimTimer();
    syncPageStatus(
      this.demoTracker,
      DemoPage.virtList,
      page.formatStatus()
    );
  }

  invariant {
    assert(page !is null);
  }

  override void onPop() {
    stopTimer(animTimerId);
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    const bool telemetryChanged = page.syncTelemetry();
    const bool pageChanged = tracker.update();
    const bool itemsChanged = vItemsTracker.update() |
      hItemsTracker.update();
    syncAnimTimer();
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.virtList,
      page.formatStatus()
    );
    if (statusChanged) {
      demoTracker.update();
      requestUpdate();
    }
    return (demoChanged || pageChanged || telemetryChanged ||
        itemsChanged || statusChanged)
      ? Effects.withView()
      : Effects();
  }

  override void updateView() {
    page.update();
  }

  override Effects onTimer(TimerId id, float dt) {
    if (id == invalidTimerId || id != animTimerId) {
      return Effects();
    }
    syncAnimTimer();
    if (!isPageActive(demoTracker.getModel(), DemoPage.virtList) ||
        !page.hasActiveVideos()) {
      return Effects();
    }
    return page.tickAnimations(dt) ? Effects.withView() : Effects();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }

    const EventId id = ev.getView().id;
    if (id == fEvents.vertChanged || id == fEvents.horizChanged) {
      return HandleResult.update();
    }

    if (handleVerticalAction(id) || handleHorizontalAction(id)) {
      requestUpdate();
      return HandleResult.consumedUpdate();
    }
    return super.handleEvent(ev);
  }

private:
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
        narrowedWidth(tracker.getModel().hViewportWidth)
      );
    } else if (id == fEvents.horizWiden) {
      commitHorizontalViewportWidth(
        widenedWidth(tracker.getModel().hViewportWidth)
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
    const auto vm = vListTracker.getModel();
    auto items = vItemsTracker.edit();
    const size_t targetIdx = items.toggleExpandNear(
      vm.firstVisibleIndex, vm.visibleItemsCount
    );
    vItemsTracker.commit(items);
    if (targetIdx == size_t.max) {
      return;
    }
    auto m = vListTracker.edit();
    m.updateItem(targetIdx);
    vListTracker.commit(m);
  }

  /// Inserts a new video row at index 0 to test anchor stability above view.
  void insertAboveViewport() {
    insertVerticalAt(0);
  }

  /// Inserts a new video row at the current first visible index.
  void insertAtCurrent() {
    insertVerticalAt(vListTracker.getModel().firstVisibleIndex);
  }

  /// Inserts a new video row at `idx` into the items and list models.
  void insertVerticalAt(size_t idx) {
    auto items = vItemsTracker.edit();
    items.insertItemAt(idx);
    vItemsTracker.commit(items);
    auto m = vListTracker.edit();
    m.insertItems(idx, 1);
    vListTracker.commit(m);
  }

  /// Removes the item at the current first visible index.
  void removeAtCurrent() {
    const auto vm = vListTracker.getModel();
    if (vm.itemsCount == 0) {
      return;
    }
    const size_t idx = vm.firstVisibleIndex < vm.itemsCount
      ? vm.firstVisibleIndex
      : vm.itemsCount - 1;
    auto items = vItemsTracker.edit();
    items.removeItemAt(idx);
    vItemsTracker.commit(items);
    auto m = vListTracker.edit();
    m.removeItems(idx, 1);
    vListTracker.commit(m);
  }

  /// Toggles vertical dataset size between 10,000 and 50 items.
  void toggleVerticalCount() {
    const size_t target = (vListTracker.getModel().itemsCount > vListSmallCount)
      ? vListSmallCount
      : vListDefaultCount;
    auto items = vItemsTracker.edit();
    items.resetItems(target);
    vItemsTracker.commit(items);
    auto m = vListTracker.edit();
    m.itemsCount = target;
    m.requestScrollToIndex(0);
    vListTracker.commit(m);
  }

  /// Jumps the vertical list directly to index 5000 (or last item).
  void jumpToMiddle() {
    const size_t count = vListTracker.getModel().itemsCount;
    if (count == 0) {
      return;
    }
    const size_t target = (count > 5000) ? 5000 : (count / 2);
    auto m = vListTracker.edit();
    m.requestScrollToIndex(target);
    vListTracker.commit(m);
  }

  /// Toggles resized/oversized dimensions on a visible horizontal clip card.
  void resizeHorizontalItem() {
    const auto hm = hListTracker.getModel();
    auto items = hItemsTracker.edit();
    const size_t targetIdx = items.toggleResizeNear(
      hm.firstVisibleIndex, hm.visibleItemsCount
    );
    hItemsTracker.commit(items);
    if (targetIdx == size_t.max) {
      return;
    }
    auto m = hListTracker.edit();
    m.updateItem(targetIdx);
    hListTracker.commit(m);
  }

  /// Inserts a wide GOP segment card at the first visible horizontal index.
  void insertHorizontalClip() {
    const size_t idx = hListTracker.getModel().firstVisibleIndex;
    auto items = hItemsTracker.edit();
    items.insertItemAt(idx);
    hItemsTracker.commit(items);
    auto m = hListTracker.edit();
    m.insertItems(idx, 1);
    hListTracker.commit(m);
  }

  /// Removes the card at the first visible horizontal index.
  void removeHorizontalClip() {
    const auto hm = hListTracker.getModel();
    if (hm.itemsCount == 0) {
      return;
    }
    const size_t idx = hm.firstVisibleIndex < hm.itemsCount
      ? hm.firstVisibleIndex
      : hm.itemsCount - 1;
    auto items = hItemsTracker.edit();
    items.removeItemAt(idx);
    hItemsTracker.commit(items);
    auto m = hListTracker.edit();
    m.removeItems(idx, 1);
    hListTracker.commit(m);
  }

  /// Resets horizontal filmstrip items and viewport width.
  void resetHorizontalList() {
    auto items = hItemsTracker.edit();
    items.resetItems(hListDefaultCount);
    hItemsTracker.commit(items);
    auto m = hListTracker.edit();
    m.itemsCount = hListDefaultCount;
    m.updateItems(0, hListDefaultCount);
    m.requestScrollToIndex(0);
    hListTracker.commit(m);
    commitHorizontalViewportWidth(hViewportDefaultWidth);
  }

  /// Stores the horizontal viewport `width` in the page model.
  void commitHorizontalViewportWidth(float width) {
    auto model = tracker.edit();
    model.hViewportWidth = width;
    tracker.commit(model);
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
    const bool onPage = isPageActive(demoTracker.getModel(), DemoPage.virtList);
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
  ModelTracker!DemoModel demoTracker;
  ModelTracker!VirtListPageModel tracker;
  ModelTracker!VirtListModel vListTracker;
  ModelTracker!VirtListModel hListTracker;
  ModelTracker!VerticalItemsModel vItemsTracker;
  ModelTracker!HorizontalItemsModel hItemsTracker;
  VirtListPage page;
  TimerId animTimerId = invalidTimerId;
}

unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  VirtListPageController makeController(
    UiSystem ui,
    Widget root,
    ref ModelTracker!DemoModel demoTracker,
    ref VirtListPageTrackers trackers
  ) {
    auto page = new VirtListPage(ui, root, trackers);
    VirtListPageControllerParams params;
    params.withUi(ui)
      .withDemoTracker(demoTracker)
      .withTrackers(trackers)
      .withPage(page);
    return new VirtListPageController(params);
  }

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  auto vlCtrl = registerVirtList(ui);
  ui.pushController(vlCtrl);

  auto root = new Widget(ui.nextWidgetId());
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto trackers = VirtListPageTrackers.make();
  auto ctrl = makeController(ui, root, demoTracker, trackers);
  auto page = ctrl.page;

  // Initially inactive (Page 1 active): timer stopped
  assert(!ui.isTimerActive(ctrl.animTimerId));
  assert(trackers.page.getModel().vItemsCount == 10000);
  assert(trackers.page.getModel().hItemsCount == 1200);

  // Insert, remove, expand, and horizontal mutations update counts
  const events = ui.getEvents().set!VirtListPageEvents();
  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.insertAbove).build()).consume
  );
  assert(ctrl.update() == Effects.withView());
  assert(trackers.page.getModel().vItemsCount == 10001);

  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.insertHere).build()).consume
  );
  assert(ctrl.update() == Effects.withView());
  assert(trackers.page.getModel().vItemsCount == 10002);

  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.removeHere).build()).consume
  );
  assert(ctrl.update() == Effects.withView());
  assert(trackers.page.getModel().vItemsCount == 10001);

  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.expandRow).build()).consume
  );
  import yguilib.controls.virtlist : VirtListWidgetView,
    virtListWidgetViewName;
  import yguilib.widgets.widget_view : findWidgetView;
  findWidgetView!VirtListWidgetView(ui, virtListWidgetViewName).update();

  assert(
    ctrl.handleEvent(
      ViewAppEventBuilder(events.horizInsert).build()
    ).consume
  );
  assert(ctrl.update() == Effects.withView());
  assert(trackers.page.getModel().hItemsCount == 1201);

  assert(
    ctrl.handleEvent(
      ViewAppEventBuilder(events.horizRemove).build()
    ).consume
  );
  assert(ctrl.update() == Effects.withView());
  assert(trackers.page.getModel().hItemsCount == 1200);

  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.horizNarrow).build()).consume
  );
  assert(trackers.page.getModel().hViewportWidth == 513.0f);
  ctrl.update();
  ctrl.updateView();
  assert(page.getHorizontalListRoot().rect.width == 513.0f);

  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.horizReset).build()).consume
  );
  assert(trackers.hItems.getModel().getItemsLength() == hListDefaultCount);
  ctrl.update();
  ctrl.updateView();
  assert(page.getHorizontalListRoot().rect.width == hViewportDefaultWidth);

  // Toggle count resets the vertical items model
  assert(
    ctrl.handleEvent(ViewAppEventBuilder(events.toggleCount).build()).consume
  );
  assert(trackers.vItems.getModel().getItemsLength() == vListSmallCount);
  assert(trackers.vList.getModel().itemsCount == vListSmallCount);
  assert(ctrl.update() == Effects.withView());
  assert(trackers.page.getModel().vItemsCount == vListSmallCount);

  // Unrelated event is not consumed
  const otherEvId = ui.getEvents().register("test.virtList.other");
  auto hrOther = ctrl.handleEvent(
    ViewAppEventBuilder(otherEvId).build()
  );
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // Switching activePage to DemoPage.virtList starts timer
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.virtList;
  demoTracker.commit(dm);
  assert(ctrl.update() == Effects.withView());
  assert(!ctrl.update().view);
  ctrl.updateView();

  // Popping controller stops timer cleanly
  ctrl.onPop();
  assert(!ui.isTimerActive(ctrl.animTimerId));
}

// End-to-end App pipeline test: verifies Page 7 activation, 10,000-item
// layout, video animation timer lifecycle, and Jump 5000 recycling.
unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.app : App;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.widget : Widget;

  auto app = App.makeAppWithTitleWh("virtlist_page_test", 1280, 720);
  auto ui = app.getUi();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));

  auto root = new Widget(ui.nextWidgetId());
  root.name = "testDemoRoot";
  app.withRootWidget(root);

  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto trackers = VirtListPageTrackers.make();
  auto page = new VirtListPage(ui, root, trackers);
  VirtListPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(trackers)
    .withPage(page);
  auto pageCtrl = new VirtListPageController(params);

  final class Page7HarnessController : DefaultController {
    VirtListPageController target;
    ModelTracker!VirtListPageModel pageTracker;
    int step = 0;
    TimerId pollId = invalidTimerId;
    bool passed = false;

    @disable this();

    this(
      UiSystem sys,
      VirtListPageController targetCtrl,
      ref ModelTracker!VirtListPageModel targetTracker
    ) {
      assert(sys !is null, "sys must not be null");
      assert(targetCtrl !is null, "targetCtrl must not be null");
      super(sys);
      target = targetCtrl;
      pageTracker = ModelTracker!VirtListPageModel.from(targetTracker);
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
        auto dm = target.demoTracker.edit();
        dm.activePage = DemoPage.virtList;
        target.demoTracker.commit(dm);
        requestUpdate();
        step = 1;
        return Effects();
      }
      if (step == 1) {
        const auto m = trackers.page.getModel();
        if (m.activeVideosCount > 0 &&
            getUiSystem().isTimerActive(target.animTimerId)) {
          assert(target.onTimer(target.animTimerId, 0.05f).view);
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
        const auto m = trackers.page.getModel();
        if (m.vFirstVisible >= 4900) {
          assert(m.recycledStopsCount > 0);
          auto dm = target.demoTracker.edit();
          dm.activePage = DemoPage.layoutPainter;
          target.demoTracker.commit(dm);
          requestUpdate();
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
  auto harness = new Page7HarnessController(
    ui, pageCtrl, trackers.page
  );
  ui.pushController(harness);
  app.run();
  assert(harness.passed);
}
