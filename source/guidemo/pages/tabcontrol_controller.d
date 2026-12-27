/**
 * tabcontrol_controller.d - Page 5 controller for TabControl showcase.
 */
module guidemo.pages.tabcontrol_controller;

import guidemo.common : PageModelParams, syncPageStatusHandle;
import guidemo.model : DemoModel, DemoPage, TabControlPageModel;
import guidemo.pages.tabcontrol_page : TabControlPage, TabControlPageEvents,
  TabControlPageModels, getDefaultDynamicTabNames;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.controls.tabcontrol : TabsModel;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle;

/// Parameters for constructing TabControlPageController.
alias TabControlPageControllerParams =
  PageModelParams!(TabControlPage, TabControlPageModels);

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
    fDemo = params.getDemo();
    auto models = params.getModels();
    fModel = models.page;
    fDynamicTabs = models.dynamicTabs;
    page = params.page;
    auto store = params.ui.getModelStore();
    if (!fDemo.getSlotId().isNull) {
      store.watchController(fDemo.getSlotId(), this);
    }
    if (!fModel.getSlotId().isNull) {
      store.watchController(fModel.getSlotId(), this);
    }
    if (!fDynamicTabs.getSlotId().isNull) {
      store.watchController(fDynamicTabs.getSlotId(), this);
    }
    syncPageStatusHandle(fDemo, DemoPage.tabControl, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    syncPageStatusHandle(fDemo, DemoPage.tabControl, page.formatStatus());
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
        return HandleResult.consumed();
      }
      return super.handleEvent(ev);
    }

    if (handleMutation(id)) {
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

private:
  bool handleTabSwitch(EventId id, size_t idx) {
    bool handled = true;
    auto model = fModel.edit();
    model.lastEventName = getUiSystem().getEvents().name(id);
    model.lastEventIndex = idx;
    if (id == fEvents.pageTabSwitch) {
      model.subTab = idx;
    } else if (id == fEvents.dynamicTabSwitch) {
      model.dynamicTab = idx;
    } else if (id == fEvents.verticalTabSwitch) {
      model.verticalTab = idx;
    } else {
      handled = false;
    }
    fModel.commit(model);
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
      commitViewportWidth(narrowedWidth(fModel.get().viewportWidth));
    } else if (id == fEvents.widenViewport) {
      commitViewportWidth(widenedWidth(fModel.get().viewportWidth));
    } else {
      return false;
    }
    return true;
  }

  /// Appends a new tab to the dynamic TabsModel (up to 10 tabs).
  void addDynamicTab() {
    import std.format : format;

    fDynamicTabs.mutate((m) {
      if (m.tabNames.length < maxDynamicTabs) {
        const size_t nextNum = m.tabNames.length + 1;
        m.tabNames ~= format("Clip %d", nextNum);
        m.activeTab = m.tabNames.length - 1;
      }
    });
    syncDynamicTabs();
  }

  /// Removes the last tab from the dynamic TabsModel (down to 1 tab).
  void removeDynamicTab() {
    fDynamicTabs.mutate((m) {
      if (m.tabNames.length > 1) {
        m.tabNames = m.tabNames[0 .. $ - 1];
        if (m.activeTab >= m.tabNames.length) {
          m.activeTab = m.tabNames.length - 1;
        }
      }
    });
    syncDynamicTabs();
  }

  /// Resets the dynamic TabsModel back to 6 tabs.
  void resetDynamicTabs() {
    fDynamicTabs.mutate((m) {
      m.tabNames = getDefaultDynamicTabNames();
      m.activeTab = 0;
    });
    syncDynamicTabs();
  }

  /// Copies the dynamic tab count and active tab into the page model.
  void syncDynamicTabs() {
    const auto dm = fDynamicTabs.get();
    fModel.mutate((model) {
      model.dynamicTabCount = dm.tabNames.length;
      model.dynamicTab = dm.activeTab;
    });
  }

  /// Stores the dynamic tab viewport `width` in the page model.
  void commitViewportWidth(float width) {
    fModel.mutate((model) { model.viewportWidth = width; });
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
  ModelHandle!DemoModel fDemo;
  ModelHandle!TabControlPageModel fModel;
  ModelHandle!TabsModel fDynamicTabs;
  TabControlPage page;
}

unittest {
  import std.algorithm.searching : canFind;
  import yguilib.controls.tabcontrol : TabIndex;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : UiSystem, makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;

  TabControlPageController makeController(
    UiSystem ui,
    Widget root,
    ModelHandle!DemoModel demoHandle,
    TabControlPageModels models
  ) {
    auto page = new TabControlPage(ui, root, models);
    TabControlPageControllerParams params;
    params.withUi(ui)
      .withDemo(demoHandle)
      .withModels(models)
      .withPage(page);
    auto ctrl = new TabControlPageController(params);
    ui.pushController(ctrl);
    return ctrl;
  }

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto root = new Widget(ui.nextWidgetId());
  auto demoHandle = store.createShared!DemoModel();
  auto models = TabControlPageModels.make(store);
  auto ctrl = makeController(ui, root, demoHandle, models);

  const events = ui.getEvents().set!TabControlPageEvents();
  auto evSub = ViewAppEventBuilder(events.pageTabSwitch)
    .payload(TabIndex(2))
    .build();
  auto hrSub = ctrl.handleEvent(evSub);
  assert(hrSub.consume);
  assert(models.page.get().subTab == 2);

  auto evDyn = ViewAppEventBuilder(events.dynamicTabSwitch)
    .payload(TabIndex(1))
    .build();
  auto hrDyn = ctrl.handleEvent(evDyn);
  assert(hrDyn.consume);
  assert(models.page.get().dynamicTab == 1);

  auto evVert = ViewAppEventBuilder(events.verticalTabSwitch)
    .payload(TabIndex(3))
    .build();
  auto hrVert = ctrl.handleEvent(evVert);
  assert(hrVert.consume);
  assert(models.page.get().verticalTab == 3);

  // Mutation events are consumed
  auto evAdd = ViewAppEventBuilder(events.addTab).build();
  auto hrAdd = ctrl.handleEvent(evAdd);
  assert(hrAdd.consume);
  assert(models.page.get().dynamicTabCount == 7);
  assert(models.dynamicTabs.get().tabNames.length == 7);
  assert(models.page.get().dynamicTab == 6);

  auto evRem = ViewAppEventBuilder(events.removeTab).build();
  assert(ctrl.handleEvent(evRem).consume);
  assert(models.page.get().dynamicTabCount == 6);
  assert(models.page.get().dynamicTab == 5);

  auto evNarrow = ViewAppEventBuilder(events.narrowViewport).build();
  assert(ctrl.handleEvent(evNarrow).consume);
  assert(models.page.get().viewportWidth == 510.0f);
  auto evWiden = ViewAppEventBuilder(events.widenViewport).build();
  assert(ctrl.handleEvent(evWiden).consume);
  assert(models.page.get().viewportWidth == maxViewportWidth);

  auto evReset = ViewAppEventBuilder(events.resetTabs).build();
  assert(ctrl.handleEvent(evReset).consume);
  assert(models.page.get().dynamicTabCount == 6);
  assert(models.page.get().dynamicTab == 0);

  // Unrelated event is not consumed
  const otherEvId = ui.getEvents().register("test.tabControl.other");
  auto evOther = ViewAppEventBuilder(otherEvId).build();
  auto hrOther = ctrl.handleEvent(evOther);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);

  // ModelStore notifications sync status when activePage changes
  auto demoHandle2 = store.createShared!DemoModel();
  auto models2 = TabControlPageModels.make(store);
  makeController(ui, root, demoHandle2, models2);
  demoHandle2.mutate((dm) { dm.activePage = DemoPage.tabControl; });
  runQueuedEvents(ui);
  assert(demoHandle2.get().statusText.canFind("DynTabs: 6"));
}
