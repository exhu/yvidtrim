/**
 * tabbed_panel.d - Composite `TabbedPanel` pairing a `TabControl` with a
 * `SwitcherComponent` content container and synchronized models.
 */
module yguilib.controls.tabbed_panel;

import yguilib.controls.internal.common : applyFace, ControlBase, EventChoice,
  FaceSpec;
import yguilib.controls.internal.composite_view : ModelHandleBinding;
import yguilib.controls.options : SizeOptions;
import yguilib.controls.tabcontrol : TabControlBuilder, TabControlEvents,
  TabsModel;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.model_store : ModelHandle;
import yguilib.render.render_types : RectF;
import yguilib.style : TabbedPanelStyle, TabControlStyle;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : applyOpenSide, OpenSide;
import yguilib.widgets.internal.switcher_system : syncSwitcher;
import yguilib.widgets.layout_comp : AlignItems, Dimension, FlexDirection,
  Size, SizingMode;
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
   * Call from event handlers, `Controller.update()` or timers, not from
   * `updateView()`.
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
    fBase.setName(panelName);
    return this;
  }

  /// Replaces the sizing options; unset axes of the outer wrapper are sized
  /// to content.
  ref TabbedPanelBuilder sizing(SizeOptions opts) return {
    fBase.setSizing(opts);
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
    fTabs.setModel(m);
    return this;
  }

  /// Binds a `ModelHandle!TabsModel`.
  ref TabbedPanelBuilder modelHandle(ModelHandle!TabsModel h) return {
    fTabs.setHandle(h);
    return this;
  }

  /// Binds an existing `ModelTracker!TabsModel`.
  ref TabbedPanelBuilder modelTracker(
    ref ModelTracker!TabsModel tracker
  ) return {
    fTabs.setTracker(tracker);
    return this;
  }

  /// Sets the registry used to look up `TabControlWidgetView` (allowed to be
  /// null, defaulting to the `UiSystem` passed to `build`).
  ref TabbedPanelBuilder registry(UiRegistry reg) return {
    fRegistry = reg;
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

  /// Sets the spacing gap between the tab strip and content container. With 0
  /// (the default) and a frame the active tab is joined to the panel.
  ref TabbedPanelBuilder panelGap(float g) return {
    fStyle.panelGap = g;
    return this;
  }

  /// Sets tab button width and height in logical pixels.
  ref TabbedPanelBuilder buttonSize(float width, float height) return {
    fStyle.tabs.button.width = width;
    fStyle.tabs.button.height = height;
    fStyle.tabs.button.autoWidth = false;
    return this;
  }

  /// Sizes horizontal tab buttons to their captions (at least `minWidth`,
  /// 0 for no minimum) with fixed `height`.
  ref TabbedPanelBuilder buttonAutoWidth(float minWidth, float height) return {
    fStyle.tabs.button.autoWidth = true;
    fStyle.tabs.button.minWidth = minWidth;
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

  /**
   * Builds the `TabbedPanel` widget hierarchy and links its `TabsModel` and
   * `SwitcherModel`.
   *
   * Params:
   *   ui = Active `UiSystem` (must not be null).
   *   parent = Parent widget (allowed to be null).
   *   rect = Initial rectangle of the outer wrapper.
   */
  TabbedPanel build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    const string rootName = fBase.resolvedName();
    const FlexDirection wrapperDir = (fDirection == FlexDirection.row)
      ? FlexDirection.column
      : FlexDirection.row;
    Size rootSize = fBase.sizing().resolveAuto();

    Widget root = fBase.startRoot(ui, parent, rect, rootSize)
      .builder
      .flexDirection(wrapperDir)
      .gap(fStyle.panelGap)
      .alignItems(AlignItems.stretch)
      .build();

    auto tabsHandle = fTabs.resolveOrCreateForWidget(
      ui, root, () => new TabsModel(fTabNames, fActiveTab)
    );
    auto tabsTr = ModelTracker!TabsModel(fTabs.requireRaw("tabs unbound"));
    auto switcherModel = new SwitcherModel();
    switcherModel.selectIndex(tabsHandle.get().activeTab);
    auto swHandle = ui.getModelStore().registerForWidget(root, switcherModel);
    auto swTr = ModelTracker!SwitcherModel(switcherModel);

    const ev = ui.getEvents().set!TabControlEvents();
    const EventId targetEvent = fEvent.resolve(ui.getEvents(), ev.switched.id);

    TabControlBuilder tcBuilder;
    Widget tabControl = tcBuilder
      .name(rootName ~ "TabControl")
      .modelHandle(tabsHandle)
      .switcherHandle(swHandle)
      .direction(fDirection)
      .style(isJoined() ? fStyle.joinedTabs() : fStyle.tabs)
      .gap(fStyle.tabGap)
      .event(targetEvent)
      .ctrlTabSwitch(fCtrlTabSwitch)
      .keyScope(root)
      .registry(fRegistry)
      .build(ui, root, RectF(0, 0, 0, 0));

    Widget content = buildContent(ui, root, rootName, swTr);
    if (rootSize.height.mode != SizingMode.auto_) {
      // Only `stretch` would not last: layout re-measures auto heights.
      content.components.size.height = Dimension(1.0f, SizingMode.fraction);
    }
    return TabbedPanel(root, tabControl, content, tabsTr, swTr);
  }

private:
  /// True when the strip touches the frame of the panel, so that the active
  /// tab continues it.
  bool isJoined() const {
    return fFramed && fStyle.panelGap == 0.0f &&
      fStyle.contentBorderWidth > 0.0f;
  }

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
      // The border stays square-cornered, unlike the one `applyFace` draws.
      applyFace(cb, FaceSpec(
        fStyle.contentBg, fStyle.contentBorder, 0.0f, fStyle.contentRadius
      ));
      cb.padding(fStyle.contentPadding);
      if (fStyle.contentBorderWidth > 0.0f) {
        cb.border(fStyle.contentBorder)
          .borderWidth(fStyle.contentBorderWidth);
      }
    }
    Widget content = cb.build();
    if (isJoined()) {
      // The strip draws the line on this side.
      applyOpenSide(content, fDirection == FlexDirection.row
        ? OpenSide.top : OpenSide.left);
    }
    return content;
  }

  ControlBase fBase = ControlBase.withDefaultName("tabbedPanel");
  ModelHandleBinding!TabsModel fTabs;
  UiRegistry fRegistry;
  string[] fTabNames = null;
  size_t fActiveTab = 0;
  EventChoice fEvent;
  bool fCtrlTabSwitch = false;
  FlexDirection fDirection = FlexDirection.row;
  TabbedPanelStyle fStyle;
  bool fFramed = true;
  bool fSizeToLargestPage = false;
}

////// TESTS //////

version (unittest) {
private:
  void verifyAllNamed(Widget w) {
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
  import yguilib.widgets.drawing_comp : Background, Border;

  auto ui = new UiSystemImpl(null);
  registerTabControl(ui);

  const TabbedPanelStyle defStyle = TabbedPanelStyle.init;

  // Default: row tabs -> column wrapper, framed content with bg/border/padding.
  TabbedPanelBuilder b1;
  auto p1 = b1
    .name("settings")
    .tabs(["General", "Audio", "Video"])
    .activeTab(1)
    .build(ui, null, RectF(0, 0, 600, 400));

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
  assert(p1.content.components.background.style == Background.Style.rect);
  assert(p1.content.components.background.color == defStyle.contentBg);
  assert(p1.content.components.border.openSide == OpenSide.top);
  assert(p1.content.components.border !is null);
  assert(p1.content.components.border.color == defStyle.contentBorder);
  assert(p1.content.components.border.width == defStyle.contentBorderWidth);
  assert(p1.content.components.border.style == Border.Style.rect);
  assert(p1.content.components.size !is null);
  assert(p1.content.components.size.padding == defStyle.contentPadding);

  // Column tabs -> row wrapper, unframed content omits bg, border, and padding.
  TabbedPanelBuilder b2;
  auto p2 = b2
    .direction(FlexDirection.column)
    .tabs(["One", "Two"])
    .framed(false)
    .panelGap(8.0f)
    .sizing(SizeOptions.fixed(320.0f, 240.0f))
    .build(ui, null, RectF(0, 0, 600, 400));
  assert(p2.root.rect == RectF(0, 0, 320, 240));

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

// Verify clicking a tab button (PressActionSystem ->
// TabControlWidgetViewController -> updateView() + SwitcherSystem)
// updates TabsModel, SwitcherModel, page visibility, and emits the public
// event; also verify selectTab() syncs both models and visibility
// synchronously.
unittest {
  import yguilib.controller : HandleResult;
  import yguilib.controls.tabcontrol : registerTabControl,
    TabControlWidgetView, tabControlWidgetViewName,
    TabIndex;
  import yguilib.events.app_event : AppEvent;
  import yguilib.widgets.internal.press_action_system : PressFixture;
  import yguilib.widgets.internal.switcher_system : SwitcherSystem;
  import yguilib.widgets.system : WidgetSystemContext;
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

  TabbedPanelBuilder b;
  auto panel = b
    .name("demo")
    .tabs(["Alpha", "Beta", "Gamma"])
    .event(customEv)
    .build(ui, null, RectF(0, 0, 500, 300));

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
  swSys.preLayout(swCtx);
  assert(page0.visible && !page1.visible && !page2.visible);

  // Click tab 2 via PressActionSystem -> TabControlWidgetViewController.
  auto host = new MockWidgetSystemHost();
  host.getWidgetViews().register(tabControlWidgetViewName, view);
  auto press = new PressFixture(host);

  Widget tab2 = tabsContainer.getChildren()[2];
  tab2.rect = RectF(284, 0, 138, 30);
  press.show(tab2);
  press.down(320, 15);
  const pressed = press.takeSent();
  assert(pressed.length == 1);
  AppEvent pressEv = pressed[0];
  assert(pressEv.getKind() == AppEvent.Kind.view);
  assert(pressEv.getView().id == tcEv.buttonPress);
  assert(pressEv.getView().viewWidget is panel.tabControl);
  assert(pressEv.getView().payload.get!TabIndex().index == 2);
  press.unregister();

  HandleResult hr = ctrl.handleEvent(pressEv);
  assert(hr.consume);
  assert(panel.tabsTracker.getModel().activeTab == 2);
  assert(panel.switcherTracker.getModel().activeIndex == 2);

  assert(ui.sentEvents.length == 1);
  assert(ui.sentEvents[0].getKind() == AppEvent.Kind.view);
  assert(ui.sentEvents[0].getView().id == customEv);
  assert(ui.sentEvents[0].getView().viewWidget is panel.tabControl);
  assert(ui.sentEvents[0].getView().payload.get!TabIndex().index == 2);

  // The view sync and SwitcherSystem flip page visibility to page2.
  ctrl.updateView();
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
  import yguilib.controls.tabcontrol : registerTabControl, TabIndex;
  import yguilib.events.app_event : AppEvent;
  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
  import yguilib.widgets.internal.switcher_system : SwitcherSystem;
  import yguilib.uisystem : keyEventsSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.widgets.visible : VisibleWidget;

  auto ui = new RecordingUiSystem();
  const customEv = ui.getEvents().register("test.tabbedPanel.ctrlTab");
  auto ctrl = registerTabControl(ui);
  auto keySys = keyEventsSystem(ui);

  TabbedPanelBuilder b;
  auto panel = b
    .name("opts")
    .tabs(["Basic", "Crop"])
    .event(customEv)
    .ctrlTabSwitch(true)
    .build(ui, null, RectF(0, 0, 400, 200));

  Widget page0 = WidgetBuilder.make(ui)
    .parent(panel.content).name("basicPage").autoSize().build();
  Widget focusChild = WidgetBuilder.make(ui)
    .parent(page0).name("basicChild").autoSize().focus(false).build();
  Widget page1 = WidgetBuilder.make(ui)
    .parent(panel.content).name("cropPage").autoSize().build();

  auto swSys = new SwitcherSystem();
  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.root = panel.root;
  swSys.preLayout(ctx);
  assert(page0.visible && !page1.visible);

  ui.focusWidget(focusChild);
  auto ctrlTab = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.tab, Scancode.tab, Keymod.lctrl, false)
  );
  ui.sentEvents = null;
  assert(keySys.handleEvent(ctrlTab, ctx).consumed);
  assert(ui.sentEvents.length == 1);
  assert(ctrl.handleEvent(ui.sentEvents[0]).consume);
  assert(panel.tabsTracker.getModel().activeTab == 1);
  assert(panel.switcherTracker.getModel().activeIndex == 1);
  assert(ui.sentEvents.length == 2);
  assert(ui.sentEvents[1].getView().id == customEv);
  assert(ui.sentEvents[1].getView().payload.get!TabIndex().index == 1);

  ctrl.updateView();
  swSys.preLayout(ctx);
  assert(!page0.visible && page1.visible);

  // The focused page is hidden now: the panel is found without focus.
  ui.clearFocus();
  ctx.visibleWidgets = [VisibleWidget(panel.root, panel.root.rect)];
  auto ctrlShiftTab = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(
      1, Keycode.tab, Scancode.tab, Keymod.lctrl | Keymod.lshift, false
    )
  );
  ui.sentEvents = null;
  assert(keySys.handleEvent(ctrlShiftTab, ctx).consumed);
  assert(ctrl.handleEvent(ui.sentEvents[0]).consume);
  assert(panel.tabsTracker.getModel().activeTab == 0);
  ctrl.updateView();
  swSys.preLayout(ctx);
  assert(page0.visible && !page1.visible);

  ui.releaseWidget(panel.root);
}

// Joined tabs: only the active tab reaches the panel and covers the baseline;
// switching tabs moves neither the strip nor the panel. Panels without a frame
// or with a gap keep the button look.
unittest {
  import yguilib.controls.tabcontrol : registerTabControl,
    TabControlWidgetView, tabControlWidgetViewName;
  import yguilib.style : tabActiveColors;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.internal.data_system : DataSystem;
  import yguilib.widgets.internal.layout_system : LayoutSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.widgets.widget_view : findWidgetView;

  auto ui = new RecordingUiSystem();
  auto ctrl = registerTabControl(ui);
  auto view = findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName);
  auto collector = new VisibleWidgetsCollector();
  auto dataSys = new DataSystem();
  auto layoutSys = new LayoutSystem();

  /// Runs data sync and layout of one frame.
  void layoutTree(Widget root) {
    WidgetSystemContext ctx;
    ctx.root = root;
    ctx.visibleWidgets = collector.collectVisibleWithViewport(
      root, 600, 400, false
    );
    ctx.unclippedWidgets = collector.collectVisibleWithViewport(
      root, 600, 400, true
    ).dup;
    dataSys.preLayout(ctx);
    ctx.unclippedWidgets = collector.collectVisibleWithViewport(
      root, 600, 400, true
    );
    layoutSys.layout(ctx);
  }

  /// Checks the shapes with tab `active` selected.
  void check(ref TabbedPanel p, bool isRow, size_t active) {
    const TabControlStyle st = TabbedPanelStyle.init.joinedTabs();
    const RectF strip = p.tabControl.rect;
    const float depth = isRow ? st.button.height : st.button.width;
    const float line = st.button.borderWidth;
    assert((isRow ? strip.height : strip.width) == depth);
    assert(isRow
      ? p.content.rect.y == strip.y + strip.height
      : p.content.rect.x == strip.x + strip.width);

    assert(isRow
      ? p.content.rect.width == strip.width
      : p.content.rect.height == strip.height);

    const Widget baseline = p.tabControl.getChildren()[0];
    assert(baseline.rect == (isRow
      ? RectF(0, depth - line, strip.width, line)
      : RectF(depth - line, 0, line, strip.height)));

    auto tabs = view.tabsContainer(p.tabControl).getChildren();
    assert(tabs.length == 3);
    const RectF caption = tabs[active].getContentArea();
    foreach (i, tab; tabs) {
      const float from = isRow ? tab.rect.y : tab.rect.x;
      const float to = from + (isRow ? tab.rect.height : tab.rect.width);
      const bool isActive = i == active;
      assert(from == (isActive ? 0.0f : st.inactiveInset));
      assert(to == (isActive ? depth : depth - line));
      // The caption keeps its place and room.
      const RectF area = tab.getContentArea();
      assert(area.width == caption.width && area.height == caption.height);
      assert(isRow ? tab.rect.y + area.y == caption.y
        : tab.rect.x + area.x == caption.x);
      assert(tab.components.border.openSide ==
        (isRow ? OpenSide.bottom : OpenSide.right));
      import yguilib.style : reliefFlat;

      const look = tab.components.stateLook;
      assert(look.style.normal ==
        (isActive ? st.button.active : st.button.inactive));
      assert((look.style.pressed == st.button.active) == isActive);
      assert(look.style.relief ==
        (isActive ? reliefFlat : st.button.press.relief));
      assert(look.style.pressedRelief ==
        (isActive ? reliefFlat : st.button.press.pressedRelief));
      assert(tab.components.background.relief ==
        (isActive ? reliefFlat : st.button.press.relief));
    }
    assert(tabs[active].components.background.color ==
      p.content.components.background.color);
  }

  foreach (isRow; [true, false]) {
    auto root = WidgetBuilder.make(ui)
      .name("root").rect(RectF(0, 0, 600, 400)).build();
    TabbedPanelBuilder b;
    auto p = b.tabs(["A", "B", "C"])
      .direction(isRow ? FlexDirection.row : FlexDirection.column)
      .sizing(SizeOptions.fixed(560.0f, 300.0f))
      .build(ui, root, RectF(0, 0, 560, 300));
    layoutTree(root);
    check(p, isRow, 0);
    const RectF strip = p.tabControl.rect;
    const RectF content = p.content.rect;
    assert(p.selectTab(2));
    ctrl.updateView();
    layoutTree(root);
    check(p, isRow, 2);
    assert(p.tabControl.rect == strip && p.content.rect == content);
    ui.releaseWidget(root);
  }

  foreach (framed; [true, false]) {
    auto root = WidgetBuilder.make(ui)
      .name("root").rect(RectF(0, 0, 600, 400)).build();
    TabbedPanelBuilder b;
    auto p = b.tabs(["A", "B"]).framed(framed).panelGap(framed ? 6.0f : 0.0f)
      .build(ui, root, RectF(0, 0, 560, 300));
    layoutTree(root);
    auto tab = view.tabsContainer(p.tabControl).getChildren()[0];
    assert(tab.components.stateLook.style.normal == tabActiveColors);
    assert(tab.components.border.openSide == OpenSide.none);
    assert(!framed ||
      p.content.components.border.openSide == OpenSide.none);
    ui.releaseWidget(root);
  }
}

// Row tabs with a non-auto root height stretch the content panel vertically.
unittest {
  import yguilib.controls.tabcontrol : registerTabControl;
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  registerTabControl(ui);

  TabbedPanelBuilder b;
  auto p = b.tabs(["One", "Two"])
    .direction(FlexDirection.row)
    .sizing(SizeOptions().withFractionWidth(1.0f).withFractionHeight(1.0f))
    .build(ui, null, RectF(0, 0, 500, 300));
  assert(p.content.components.size.height.mode == SizingMode.fraction);
}

// selectTab() posts zero Kind.update events and updates TabControl +
// SwitcherModel via ModelStore and runQueuedEvents().
unittest {
  import yguilib.controls.tabcontrol : registerTabControl,
    TabControlWidgetView, tabControlWidgetViewName;
  import yguilib.events.app_event : AppEvent;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.uisystem : runQueuedEvents;
  import yguilib.widgets.widget_view : findWidgetView;

  auto ui = new UiSystemImpl(null);
  auto ctrl = registerTabControl(ui);
  ui.pushController(ctrl);
  auto view = findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName);

  TabbedPanelBuilder b;
  auto panel = b
    .tabs(["One", "Two", "Three"])
    .build(ui, null, RectF(0, 0, 500, 300));
  Widget tc = view.tabsContainer(panel.tabControl);
  tc.components.widgetArray.modelChanged = false;
  ui.takeQueuedForTest();

  assert(panel.selectTab(2));
  foreach (ev; ui.takeQueuedForTest()) {
    assert(ev.getKind() != AppEvent.Kind.update);
  }
  runQueuedEvents(ui);
  assert(tc.components.widgetArray.modelChanged);
  assert(panel.switcherTracker.getModel().activeIndex == 2);

  ui.releaseWidget(panel.root);
}
