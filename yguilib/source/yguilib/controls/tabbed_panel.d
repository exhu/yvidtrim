/**
 * tabbed_panel.d - Composite `TabbedPanel` pairing a `TabControl` with a
 * `SwitcherComponent` content container and synchronized models.
 */
module yguilib.controls.tabbed_panel;

import std.typecons : Nullable;
import yguilib.controls.internal.common : EventChoice, orDefault;
import yguilib.controls.internal.composite_view : assignBuilderModel,
  assignBuilderTracker, ensureDefaultModelTracker;
import yguilib.controls.tabcontrol : TabControlBuilder, TabControlEvents,
  TabsModel;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : RectF;
import yguilib.style : TabbedPanelStyle, TabControlStyle;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.internal.switcher_system : syncSwitcher;
import yguilib.widgets.layout_comp : AlignItems, BuilderSizeSpec, Dimension,
  FlexDirection, FluentBuilderSizing, Size, SizingMode;
import yguilib.widgets.switcher_comp : SwitcherModel;
import yguilib.widgets.widget : Widget;

/**
 * Constructed tabbed panel holding its outer flex container, tab strip,
 * switcher-backed content container, and synchronized model trackers.
 */
struct TabbedPanel {
  /// Outer flex wrapper containing `tabControl` and `content`.
  Widget root;
  /// `TabControl` root widget.
  Widget tabControl;
  /// `SwitcherComponent` container holding tab page widgets as direct children.
  Widget content;
  /// Tracker for the tab strip's `TabsModel`.
  ModelTracker!TabsModel tabsTracker;
  /// Tracker for the content container's `SwitcherModel`.
  ModelTracker!SwitcherModel switcherTracker;

  /**
   * Selects tab `index` across both `tabsTracker` and `switcherTracker`, and
   * updates page visibility synchronously when `content !is null`.
   * Returns true if `activeTab` or switcher selection state changed.
   */
  bool selectTab(size_t index) {
    const auto tabsModel = tabsTracker.getModel();
    if (index >= tabsModel.tabNames.length) {
      return false;
    }

    bool changed = false;
    if (tabsModel.activeTab != index) {
      auto editTabs = tabsTracker.edit();
      editTabs.activeTab = index;
      tabsTracker.commit(editTabs);
      changed = true;
    }

    const auto swModel = switcherTracker.getModel();
    if (swModel.selectNone || swModel.activeName.length > 0 ||
        swModel.activeIndex != index) {
      auto editSw = switcherTracker.edit();
      editSw.selectIndex(index);
      switcherTracker.commit(editSw);
      changed = true;
    }

    if (content !is null) {
      syncSwitcher(content);
    }
    return changed;
  }
}

/**
 * Fluent builder constructing a `TabbedPanel` (outer wrapper, `TabControl`,
 * and `SwitcherComponent` content container) with linked models.
 */
struct TabbedPanelBuilder {
  /// Sets the root widget name (`panelName` may be null/empty for default
  /// `"tabbedPanel"`).
  ref TabbedPanelBuilder name(string panelName) return {
    fName = panelName;
    return this;
  }

  /// Sets tab captions used when no explicit `TabsModel` or tracker is bound
  /// (`tabNames` may be null/empty).
  ref TabbedPanelBuilder tabs(string[] tabNames) return {
    fTabNames = tabNames;
    return this;
  }

  /// Sets the initial active tab index used when building a default
  /// `TabsModel` from `.tabs(...)`.
  ref TabbedPanelBuilder activeTab(size_t index) return {
    fActiveTab = index;
    return this;
  }

  /// Binds an explicit `TabsModel`.
  ref TabbedPanelBuilder model(TabsModel m) return {
    assignBuilderModel(fTabsTracker, m);
    return this;
  }

  /// Binds an existing `ModelTracker!TabsModel`.
  ref TabbedPanelBuilder modelTracker(
    ref ModelTracker!TabsModel tracker
  ) return {
    assignBuilderTracker(fTabsTracker, tracker);
    return this;
  }

  /// Sets the public tab switch event (default `TabControlEvents.switched`);
  /// `nullEventId` suppresses public event emission.
  ref TabbedPanelBuilder event(EventId id) return {
    fEvent.setId(id);
    return this;
  }

  /// Enables or disables `Ctrl+Tab` / `Ctrl+Shift+Tab` tab cycling (default
  /// `false`).
  ref TabbedPanelBuilder ctrlTabSwitch(bool enabled) return {
    fCtrlTabSwitch = enabled;
    return this;
  }

  /// Sets the tab strip direction: `row` puts tabs on top (column wrapper),
  /// `column` puts vertical tabs on the left (row wrapper).
  ref TabbedPanelBuilder direction(FlexDirection dir) return {
    fDirection = dir;
    return this;
  }

  /// Sets the full `TabbedPanelStyle`.
  ref TabbedPanelBuilder style(in TabbedPanelStyle s) return {
    fStyle = s;
    return this;
  }

  /// Sets the inner `TabControlStyle`.
  ref TabbedPanelBuilder tabStyle(in TabControlStyle s) return {
    fStyle.tabs = s;
    return this;
  }

  /// Sets the spacing gap between tab buttons.
  ref TabbedPanelBuilder tabGap(float g) return {
    fStyle.tabGap = g;
    return this;
  }

  /// Sets the spacing gap between the tab strip and content container.
  ref TabbedPanelBuilder panelGap(float g) return {
    fStyle.panelGap = g;
    return this;
  }

  /// Sets tab button width and height in logical pixels.
  ref TabbedPanelBuilder buttonSize(float width, float height) return {
    fStyle.tabs.button.width = width;
    fStyle.tabs.button.height = height;
    return this;
  }

  /// Controls whether the content container has background, border, and
  /// padding from `TabbedPanelStyle` (default true).
  ref TabbedPanelBuilder framed(bool enabled) return {
    fFramed = enabled;
    return this;
  }

  /// Sizes the content container to its largest page, so that switching
  /// tabs does not resize it (default false).
  ref TabbedPanelBuilder sizeToLargestPage(bool enabled) return {
    fSizeToLargestPage = enabled;
    return this;
  }

  mixin FluentBuilderSizing!TabbedPanelBuilder;

  /**
   * Builds the `TabbedPanel` widget hierarchy and links its `TabsModel` and
   * `SwitcherModel`.
   *
   * Params:
   *   ui = Active `UiSystem` (must not be null).
   *   parent = Parent widget (allowed to be null).
   *   rect = Initial rectangle of the outer wrapper.
   *   registry = `UiRegistry` for `TabControlWidgetView` lookup (allowed to
   *     be null, defaulting to `ui`).
   */
  TabbedPanel build(
    UiSystem ui,
    Widget parent,
    RectF rect,
    UiRegistry registry
  ) {
    assert(ui !is null, "ui must not be null");
    ensureDefaultModelTracker(
      fTabsTracker,
      () => new TabsModel(fTabNames, fActiveTab)
    );
    auto tabsTr = ModelTracker!TabsModel.from(fTabsTracker.get);
    auto switcherModel = new SwitcherModel();
    switcherModel.selectIndex(tabsTr.getModel().activeTab);
    auto swTr = ModelTracker!SwitcherModel(switcherModel);

    const string rootName = orDefault(fName, "tabbedPanel");
    const FlexDirection wrapperDir = (fDirection == FlexDirection.row)
      ? FlexDirection.column
      : FlexDirection.row;
    const Dimension autoDim = Dimension(0.0f, SizingMode.auto_);
    Size rootSize = fSizeSpec.resolve(autoDim, autoDim);
    const RectF initRect = BuilderSizeSpec.resolveInitialRect(rect, rootSize);

    Widget root = WidgetBuilder.make(ui)
      .parent(parent)
      .name(rootName)
      .rect(initRect)
      .component(rootSize)
      .flexDirection(wrapperDir)
      .gap(fStyle.panelGap)
      .alignItems(AlignItems.stretch)
      .build();

    const ev = ui.getEvents().set!TabControlEvents();
    const EventId targetEvent = fEvent.resolve(ui.getEvents(), ev.switched.id);

    TabControlBuilder tcBuilder;
    Widget tabControl = tcBuilder
      .name(rootName ~ "TabControl")
      .modelTracker(tabsTr)
      .switcherTracker(swTr)
      .direction(fDirection)
      .style(fStyle.tabs)
      .gap(fStyle.tabGap)
      .event(targetEvent)
      .ctrlTabSwitch(fCtrlTabSwitch)
      .keyScope(root)
      .build(ui, root, RectF(0, 0, 0, 0), registry);

    Widget content = buildContent(ui, root, rootName, swTr);
    return TabbedPanel(root, tabControl, content, tabsTr, swTr);
  }

private:
  Widget buildContent(
    UiSystem ui,
    Widget root,
    string rootName,
    ref ModelTracker!SwitcherModel swTr
  ) {
    auto cb = WidgetBuilder.make(ui)
      .parent(root)
      .name(rootName ~ "Content")
      .switcher(swTr)
      .switcherSizeToLargest(fSizeToLargestPage)
      .flexDirection(FlexDirection.column)
      .alignItems(AlignItems.stretch)
      .autoSize();
    if (fFramed) {
      cb.roundBg(fStyle.contentBg)
        .bgRadius(fStyle.contentRadius)
        .padding(fStyle.contentPadding);
      if (fStyle.contentBorderWidth > 0.0f) {
        cb.border(fStyle.contentBorder)
          .borderWidth(fStyle.contentBorderWidth);
      }
    }
    return cb.build();
  }

  string fName = null;
  string[] fTabNames = null;
  size_t fActiveTab = 0;
  Nullable!(ModelTracker!TabsModel) fTabsTracker;
  EventChoice fEvent;
  bool fCtrlTabSwitch = false;
  FlexDirection fDirection = FlexDirection.row;
  TabbedPanelStyle fStyle;
  bool fFramed = true;
  bool fSizeToLargestPage = false;
}

////// TESTS //////

version (unittest) {
  private void verifyAllNamed(Widget w) {
    assert(w !is null);
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
}

// Verify widget naming, default framed vs unframed content styling, and
// row vs column wrapper flex directions.
unittest {
  import yguilib.controls.tabcontrol : registerTabControl;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.drawing_comp : Background;

  auto ui = new UiSystemImpl(null);
  registerTabControl(ui);

  const TabbedPanelStyle defStyle = TabbedPanelStyle.init;

  // Default: row tabs -> column wrapper, framed content with bg/border/padding.
  TabbedPanelBuilder b1;
  auto p1 = b1
    .name("settings")
    .tabs(["General", "Audio", "Video"])
    .activeTab(1)
    .build(ui, null, RectF(0, 0, 600, 400), null);

  verifyAllNamed(p1.root);
  assert(p1.root.name == "settings");
  assert(p1.tabControl.name == "settingsTabControl");
  assert(p1.content.name == "settingsContent");
  assert(p1.root.components.flexContainer.direction == FlexDirection.column);
  assert(
    p1.tabControl.components.flexContainer.direction == FlexDirection.row
  );
  assert(p1.tabsTracker.getModel().activeTab == 1);
  assert(p1.switcherTracker.getModel().activeIndex == 1);
  assert(p1.content.components.background !is null);
  assert(p1.content.components.background.style == Background.Style.round);
  assert(p1.content.components.background.color == defStyle.contentBg);
  assert(
    p1.content.components.background.cornerRadius == defStyle.contentRadius
  );
  assert(p1.content.components.border !is null);
  assert(p1.content.components.border.color == defStyle.contentBorder);
  assert(p1.content.components.border.width == defStyle.contentBorderWidth);
  assert(p1.content.components.size !is null);
  assert(p1.content.components.size.padding == defStyle.contentPadding);

  // Column tabs -> row wrapper, unframed content omits bg, border, and padding.
  TabbedPanelBuilder b2;
  auto p2 = b2
    .direction(FlexDirection.column)
    .tabs(["One", "Two"])
    .framed(false)
    .panelGap(8.0f)
    .build(ui, null, RectF(0, 0, 600, 400), null);

  verifyAllNamed(p2.root);
  assert(p2.root.name == "tabbedPanel");
  assert(p2.root.components.flexContainer.direction == FlexDirection.row);
  assert(p2.root.components.flexContainer.gap == 8.0f);
  assert(
    p2.tabControl.components.flexContainer.direction == FlexDirection.column
  );
  assert(p2.content.components.background is null);
  assert(p2.content.components.border is null);
  assert(p2.content.components.size.padding.top == 0.0f);
  assert(p2.content.components.size.padding.left == 0.0f);

  ui.releaseWidget(p1.root);
  ui.releaseWidget(p2.root);
}

// Verify clicking a tab button (ButtonSystem -> TabControlWidgetViewController
// -> TabControlSyncSystem + SwitcherSystem) updates TabsModel, SwitcherModel,
// page visibility, and emits the public event; also verify selectTab() syncs
// both models and visibility synchronously.
unittest {
  import yguilib.controller : HandleResult;
  import yguilib.controls.tabcontrol : registerTabControl,
    tabControlSyncSystem, TabControlWidgetView, tabControlWidgetViewName,
    TabIndex;
  import yguilib.events.app_event : AppEvent;
  import yguilib.widgets.internal.button_system : ButtonSystem;
  import yguilib.widgets.internal.switcher_system : SwitcherSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost,
    RecordingUiSystem;
  import yguilib.widgets.widget : WidgetUpdateScope;
  import yguilib.widgets.widget_view : findWidgetView;

  auto ui = new RecordingUiSystem();
  const tcEv = ui.getEvents().set!TabControlEvents();
  const customEv = ui.getEvents().register("test.tabbedPanel.switched");
  auto ctrl = registerTabControl(ui);
  auto view = findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName);
  assert(view !is null);
  auto syncSys = tabControlSyncSystem(ui);
  assert(syncSys !is null);

  TabbedPanelBuilder b;
  auto panel = b
    .name("demo")
    .tabs(["Alpha", "Beta", "Gamma"])
    .event(customEv)
    .build(ui, null, RectF(0, 0, 500, 300), null);

  Widget page0 = WidgetBuilder.make(ui)
    .parent(panel.content).name("page0").autoSize().build();
  Widget page1 = WidgetBuilder.make(ui)
    .parent(panel.content).name("page1").autoSize().build();
  Widget page2 = WidgetBuilder.make(ui)
    .parent(panel.content).name("page2").autoSize().build();

  // Populate tab buttons via provider as DataSystem does in preLayout.
  Widget tabsContainer = view.tabsContainer(panel.tabControl);
  auto prov = tabsContainer.components.widgetArray.provider;
  foreach (i; 0 .. 3) {
    prov.addWidget(tabsContainer);
    prov.updateWidgetAt(tabsContainer.getChildren()[i], i);
  }
  panel.tabControl.update(WidgetUpdateScope.parentView);

  // Initial sync via SwitcherSystem shows page0 only.
  auto swSys = new SwitcherSystem();
  WidgetSystemContext swCtx;
  swCtx.root = panel.root;
  syncSys.preLayout(swCtx);
  swSys.preLayout(swCtx);
  assert(page0.visible && !page1.visible && !page2.visible);

  // Click tab 2 via ButtonSystem -> TabControlWidgetViewController.
  auto host = new MockWidgetSystemHost();
  host.getWidgetViews().register(tabControlWidgetViewName, view);
  auto btnSys = new ButtonSystem();
  btnSys.onRegister(host);

  Widget tab2 = tabsContainer.getChildren()[2];
  tab2.rect = RectF(284, 0, 138, 30);
  WidgetSystemContext btnCtx;
  btnCtx.host = host;
  btnCtx.visibleWidgets = [
    VisibleWidget(tab2, tab2.rect, false, RectF.init),
  ];

  auto down = AppEvent(AppEvent.Kind.mouseButtonDown);
  down.getMouse().x = 320;
  down.getMouse().y = 15;
  down.getMouse().button = 1;
  btnSys.handleEvent(down, btnCtx);
  assert(host.sentEvents.length == 1);
  AppEvent pressEv = host.sentEvents[0];
  assert(pressEv.getKind() == AppEvent.Kind.view);
  assert(pressEv.getView().id == tcEv.buttonPress);
  assert(pressEv.getView().viewWidget is panel.tabControl);
  assert(pressEv.getView().payload.get!TabIndex().index == 2);
  btnSys.onWidgetReleased(tab2);
  btnSys.onUnregister();

  HandleResult hr = ctrl.handleEvent(pressEv);
  assert(hr.consume);
  assert(hr.effects.update);
  assert(panel.tabsTracker.getModel().activeTab == 2);
  assert(panel.switcherTracker.getModel().activeIndex == 2);

  assert(ui.sentEvents.length == 1);
  assert(ui.sentEvents[0].getKind() == AppEvent.Kind.view);
  assert(ui.sentEvents[0].getView().id == customEv);
  assert(ui.sentEvents[0].getView().viewWidget is panel.tabControl);
  assert(ui.sentEvents[0].getView().payload.get!TabIndex().index == 2);

  // TabControlSyncSystem + SwitcherSystem flip page visibility to page2.
  syncSys.preLayout(swCtx);
  swSys.preLayout(swCtx);
  assert(!page0.visible && !page1.visible && page2.visible);

  // Programmatic selectTab(1) updates both models and toggles page visibility
  // synchronously without needing SwitcherSystem.preLayout.
  assert(panel.selectTab(1));
  assert(panel.tabsTracker.getModel().activeTab == 1);
  assert(panel.switcherTracker.getModel().activeIndex == 1);
  assert(!page0.visible && page1.visible && !page2.visible);

  // Re-selecting the active tab or an out-of-range index returns false.
  assert(!panel.selectTab(1));
  assert(!panel.selectTab(99));
  assert(!page0.visible && page1.visible && !page2.visible);

  ui.releaseWidget(panel.root);
}

// Verify TabbedPanelBuilder.ctrlTabSwitch(true) cycles tabs and page
// visibility on Ctrl+Tab / Ctrl+Shift+Tab even when focus is inside a page.
unittest {
  import yguilib.controls.tabcontrol : registerTabControl,
    tabControlSyncSystem, TabIndex;
  import yguilib.events.app_event : AppEvent;
  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
  import yguilib.widgets.internal.switcher_system : SwitcherSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost,
    RecordingUiSystem;

  auto ui = new RecordingUiSystem();
  const customEv = ui.getEvents().register("test.tabbedPanel.ctrlTab");
  registerTabControl(ui);
  auto syncSys = tabControlSyncSystem(ui);
  assert(syncSys !is null);
  auto host = new MockWidgetSystemHost();
  syncSys.onRegister(host);

  TabbedPanelBuilder b;
  auto panel = b
    .name("opts")
    .tabs(["Basic", "Crop"])
    .event(customEv)
    .ctrlTabSwitch(true)
    .build(ui, null, RectF(0, 0, 400, 200), null);

  Widget page0 = WidgetBuilder.make(ui)
    .parent(panel.content).name("basicPage").autoSize().build();
  Widget focusChild = WidgetBuilder.make(ui)
    .parent(page0).name("basicChild").autoSize().build();
  Widget page1 = WidgetBuilder.make(ui)
    .parent(panel.content).name("cropPage").autoSize().build();

  auto swSys = new SwitcherSystem();
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.root = panel.root;
  syncSys.preLayout(ctx);
  swSys.preLayout(ctx);
  assert(page0.visible && !page1.visible);

  host.focusWidget(focusChild);
  auto ctrlTab = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.tab, Scancode.tab, Keymod.lctrl, false)
  );
  auto res = syncSys.handleEvent(ctrlTab, ctx);
  assert(res.consumed && res.requestUpdateView);
  assert(panel.tabsTracker.getModel().activeTab == 1);
  assert(panel.switcherTracker.getModel().activeIndex == 1);
  assert(host.sentEvents.length == 2);
  assert(host.sentEvents[0].getView().id == customEv);
  assert(host.sentEvents[0].getView().payload.get!TabIndex().index == 1);

  syncSys.preLayout(ctx);
  swSys.preLayout(ctx);
  assert(!page0.visible && page1.visible);

  auto ctrlShiftTab = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(
      1, Keycode.tab, Scancode.tab, Keymod.lctrl | Keymod.lshift, false
    )
  );
  assert(syncSys.handleEvent(ctrlShiftTab, ctx).consumed);
  assert(panel.tabsTracker.getModel().activeTab == 0);
  syncSys.preLayout(ctx);
  swSys.preLayout(ctx);
  assert(page0.visible && !page1.visible);

  syncSys.onUnregister();
  ui.releaseWidget(panel.root);
}
