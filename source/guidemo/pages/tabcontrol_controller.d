/**
 * tabcontrol_controller.d - Page 5 controller for TabControl showcase.
 */
module guidemo.pages.tabcontrol_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.model : DemoModel, DemoPage, TabControlPageModel;
import guidemo.pages.tabcontrol_page : TabControlPage, TabControlPageEvents,
  TabControlPageTrackers, getDefaultDynamicTabNames;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.controls.tabcontrol : TabsModel;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;

/// Parameters for constructing TabControlPageController.
alias TabControlPageControllerParams =
  PageControllerParams!(TabControlPage, TabControlPageTrackers);

/// Maximum number of dynamic tabs.
enum size_t maxDynamicTabs = 10;
/// Minimum dynamic tab viewport width in pixels.
enum float minViewportWidth = 300.0f;
/// Maximum dynamic tab viewport width in pixels.
enum float maxViewportWidth = 580.0f;
/// Dynamic tab viewport width change per narrow/widen click.
enum float viewportWidthStep = 70.0f;

/// Controller handling Page 5 tab switch and dynamic tab mutation events.
final class TabControlPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref TabControlPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!TabControlPageEvents();
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.tracker = ModelTracker!TabControlPageModel.from(
      params.getTrackers().page
    );
    this.dynamicTabsTracker = ModelTracker!TabsModel.from(
      params.getTrackers().dynamicTabs
    );
    this.page = params.page;
    syncPageStatus(
      this.demoTracker,
      DemoPage.tabControl,
      page.formatStatus()
    );
  }

  invariant {
    assert(page !is null);
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    const bool pageChanged = tracker.update();
    const bool tabsChanged = dynamicTabsTracker.update();
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.tabControl,
      page.formatStatus()
    );
    if (statusChanged) {
      demoTracker.update();
      requestUpdate();
    }
    return (demoChanged || pageChanged || tabsChanged || statusChanged)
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
    if (id == fEvents.pageTabSwitch ||
        id == fEvents.dynamicTabSwitch ||
        id == fEvents.verticalTabSwitch) {
      import yguilib.controls.tabcontrol : TabIndex;

      const size_t idx = ev.getView().payload.get!TabIndex().index;
      if (handleTabSwitch(id, idx)) {
        return HandleResult.consumedUpdate();
      }
      return super.handleEvent(ev);
    }

    if (handleMutation(id)) {
      requestUpdate();
      return HandleResult.consumedUpdate();
    }
    return super.handleEvent(ev);
  }

private:
  bool handleTabSwitch(EventId id, size_t idx) {
    auto model = tracker.edit();
    model.lastEventName = getUiSystem().getEvents().name(id);
    model.lastEventIndex = idx;
    bool handled = true;
    if (id == fEvents.pageTabSwitch) {
      model.subTab = idx;
    } else if (id == fEvents.dynamicTabSwitch) {
      model.dynamicTab = idx;
    } else if (id == fEvents.verticalTabSwitch) {
      model.verticalTab = idx;
    } else {
      handled = false;
    }
    tracker.commit(model);
    return handled;
  }

  bool handleMutation(EventId id) {
    if (id == fEvents.addTab) {
      addDynamicTab();
    } else if (id == fEvents.removeTab) {
      removeDynamicTab();
    } else if (id == fEvents.resetTabs) {
      resetDynamicTabs();
    } else if (id == fEvents.narrowViewport) {
      commitViewportWidth(narrowedWidth(tracker.getModel().viewportWidth));
    } else if (id == fEvents.widenViewport) {
      commitViewportWidth(widenedWidth(tracker.getModel().viewportWidth));
    } else {
      return false;
    }
    return true;
  }

  /// Appends a new tab to the dynamic TabsModel (up to 10 tabs).
  void addDynamicTab() {
    import std.format : format;

    auto m = dynamicTabsTracker.edit();
    if (m.tabNames.length < maxDynamicTabs) {
      const size_t nextNum = m.tabNames.length + 1;
      m.tabNames ~= format("Clip %d", nextNum);
      m.activeTab = m.tabNames.length - 1;
    }
    dynamicTabsTracker.commit(m);
    syncDynamicTabs();
  }

  /// Removes the last tab from the dynamic TabsModel (down to 1 tab).
  void removeDynamicTab() {
    auto m = dynamicTabsTracker.edit();
    if (m.tabNames.length > 1) {
      m.tabNames = m.tabNames[0 .. $ - 1];
      if (m.activeTab >= m.tabNames.length) {
        m.activeTab = m.tabNames.length - 1;
      }
    }
    dynamicTabsTracker.commit(m);
    syncDynamicTabs();
  }

  /// Resets the dynamic TabsModel back to 6 tabs.
  void resetDynamicTabs() {
    auto m = dynamicTabsTracker.edit();
    m.tabNames = getDefaultDynamicTabNames();
    m.activeTab = 0;
    dynamicTabsTracker.commit(m);
    syncDynamicTabs();
  }

  /// Copies the dynamic tab count and active tab into the page model.
  void syncDynamicTabs() {
    const auto dm = dynamicTabsTracker.getModel();
    auto model = tracker.edit();
    model.dynamicTabCount = dm.tabNames.length;
    model.dynamicTab = dm.activeTab;
    tracker.commit(model);
  }

  /// Stores the dynamic tab viewport `width` in the page model.
  void commitViewportWidth(float width) {
    auto model = tracker.edit();
    model.viewportWidth = width;
    tracker.commit(model);
  }

  /// Returns `width` narrowed by one step (min `minViewportWidth`).
  static float narrowedWidth(float width) {
    if (width <= minViewportWidth) {
      return width;
    }
    const float w = width - viewportWidthStep;
    return (w < minViewportWidth) ? minViewportWidth : w;
  }

  /// Returns `width` widened by one step (max `maxViewportWidth`).
  static float widenedWidth(float width) {
    if (width >= maxViewportWidth) {
      return width;
    }
    const float w = width + viewportWidthStep;
    return (w > maxViewportWidth) ? maxViewportWidth : w;
  }

  const TabControlPageEvents fEvents;
  ModelTracker!DemoModel demoTracker;
  ModelTracker!TabControlPageModel tracker;
  ModelTracker!TabsModel dynamicTabsTracker;
  TabControlPage page;
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : UiSystem, makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  TabControlPageController makeController(
    UiSystem ui,
    Widget root,
    ref ModelTracker!DemoModel demoTracker,
    ref TabControlPageTrackers trackers
  ) {
    auto page = new TabControlPage(ui, root, trackers);
    TabControlPageControllerParams params;
    params.withUi(ui)
      .withDemoTracker(demoTracker)
      .withTrackers(trackers)
      .withPage(page);
    return new TabControlPageController(params);
  }

  auto ui = makeHeadlessUiSystem();
  auto root = new Widget(ui.nextWidgetId());
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto trackers = TabControlPageTrackers.make();
  auto ctrl = makeController(ui, root, demoTracker, trackers);

  // Tab switch events are consumed by the page controller (TabControl already
  // updated its TabsModel on the internal buttonPress event).
  import yguilib.controls.tabcontrol : TabIndex;

  const events = ui.getEvents().set!TabControlPageEvents();
  auto evSub = ViewAppEventBuilder(events.pageTabSwitch)
    .payload(TabIndex(2))
    .build();
  auto hrSub = ctrl.handleEvent(evSub);
  assert(hrSub.effects.update);
  assert(hrSub.consume);
  assert(trackers.page.getModel().subTab == 2);

  auto evDyn = ViewAppEventBuilder(events.dynamicTabSwitch)
    .payload(TabIndex(1))
    .build();
  auto hrDyn = ctrl.handleEvent(evDyn);
  assert(hrDyn.effects.update);
  assert(hrDyn.consume);
  assert(trackers.page.getModel().dynamicTab == 1);

  auto evVert = ViewAppEventBuilder(events.verticalTabSwitch)
    .payload(TabIndex(3))
    .build();
  auto hrVert = ctrl.handleEvent(evVert);
  assert(hrVert.effects.update);
  assert(hrVert.consume);
  assert(trackers.page.getModel().verticalTab == 3);

  // Mutation events are consumed
  auto evAdd = ViewAppEventBuilder(events.addTab).build();
  auto hrAdd = ctrl.handleEvent(evAdd);
  assert(hrAdd.effects.update);
  assert(hrAdd.consume);
  assert(trackers.page.getModel().dynamicTabCount == 7);
  assert(trackers.dynamicTabs.getModel().tabNames.length == 7);
  assert(trackers.page.getModel().dynamicTab == 6);

  auto evRem = ViewAppEventBuilder(events.removeTab).build();
  assert(ctrl.handleEvent(evRem).consume);
  assert(trackers.page.getModel().dynamicTabCount == 6);
  assert(trackers.page.getModel().dynamicTab == 5);

  auto evNarrow = ViewAppEventBuilder(events.narrowViewport).build();
  assert(ctrl.handleEvent(evNarrow).consume);
  assert(trackers.page.getModel().viewportWidth == 510.0f);
  auto evWiden = ViewAppEventBuilder(events.widenViewport).build();
  assert(ctrl.handleEvent(evWiden).consume);
  assert(trackers.page.getModel().viewportWidth == maxViewportWidth);

  auto evReset = ViewAppEventBuilder(events.resetTabs).build();
  assert(ctrl.handleEvent(evReset).consume);
  assert(trackers.page.getModel().dynamicTabCount == 6);
  assert(trackers.page.getModel().dynamicTab == 0);

  // Unrelated event is not consumed
  const otherEvId = ui.getEvents().register("test.tabControl.other");
  auto evOther = ViewAppEventBuilder(otherEvId).build();
  auto hrOther = ctrl.handleEvent(evOther);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // Phase 2 update() detects activePage changes
  auto demoTracker2 = ModelTracker!DemoModel(new DemoModel());
  auto trackers2 = TabControlPageTrackers.make();
  auto ctrl2 = makeController(ui, root, demoTracker2, trackers2);
  auto dm = demoTracker2.edit();
  dm.activePage = DemoPage.tabControl;
  demoTracker2.commit(dm);
  assert(ctrl2.update() == Effects.withView());
  assert(ctrl2.update() == Effects());
  ctrl2.updateView();
}
