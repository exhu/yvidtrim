/**
 * view.d - Shell view for guidemo header and footer status bar.
 */
module guidemo.view;

import guidemo.demo_model_helpers : formatGlobalHints, getHeaderTabNames;
import guidemo.model : DemoModel;
import yguilib.controls.tabcontrol : TabControlBuilder, TabIndex, TabsModel;
import yguilib.controls.options : SizeOptions;
import yguilib.controls.ui_layers : UiLayers, UiLayersBuilder;
import yguilib.events.event_id : EventId;
import yguilib.events.payload : ViewEventDef;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.layout_comp : AlignItems, FlexDirection,
  JustifyContent, SizingMode;
import yguilib.widgets.switcher_comp : SwitcherModel;

/// Event ids of the guidemo shell (`DemoView`).
struct DemoEvents {
  /// Emitted by the header TabControl on tab switch.
  ViewEventDef!TabIndex headerTabSwitch;
}

/// Focus group name of the header page tab bar.
enum string pagesFocusGroupName = "pages";

/// Factory creating a TabsModel initialized with header tab names and
/// `activeTab` selected.
TabsModel createHeaderTabsModel(size_t activeTab) {
  return new TabsModel(getHeaderTabNames(), activeTab);
}

/// Shell view building and updating the shared demo frame (header and footer).
final class DemoView {
  @disable this();

  /// Constructs DemoView with non-null `ui` and external trackers.
  this(
    UiSystem ui,
    ref ModelTracker!DemoModel modelTracker,
    ref ModelTracker!TabsModel tabsModelTracker
  ) {
    assert(ui !is null, "UiSystem must not be null");
    this.ui = ui;
    fEvents = ui.getEvents().registerSet!DemoEvents("guidemo.shell");
    tracker = ModelTracker!DemoModel.from(modelTracker);
    tabsTracker = ModelTracker!TabsModel.from(tabsModelTracker);
    auto swModel = new SwitcherModel();
    swModel.activeIndex = tracker.getModel().activePage;
    pagesTracker = ModelTracker!SwitcherModel(swModel);

    // Default root -> content | dialogLayer | popupMenuLayer | tooltipLayer.
    UiLayersBuilder layersBuilder;
    layersBuilder
      .rootName("demoRoot")
      .rootRect(RectF(0, 0, 1280, 720));
    layersBuilder.content
      .name("demoContent")
      .bgColor(ColorF(0.08f, 0.09f, 0.11f, 1.0f));
    layersBuilder.tooltip.name("demoTooltipLayer");
    UiLayers layers = layersBuilder.build(this.ui);
    view = layers.root;
    content = layers.content;

    buildHeader(this.ui);
    buildStatusBar();
    buildPagesContainer();
  }

  invariant {
    assert(ui !is null);
    assert(view !is null);
    assert(content !is null);
    assert(pages !is null);
    assert(tabControl !is null);
    assert(statusLabel !is null);
    assert(hintLabel !is null);
  }

  /// Syncs widgets from the demo model when it changed.
  void update() {
    if (tracker.update()) {
      const auto m = tracker.getModel();
      updateStatusBar(m.statusText);
      updateHints(m.debugDrawLabel);
      updateActivePage(m.activePage);
    }
  }

  /// Returns the demo shell root widget.
  Widget getRootWidget() {
    return view;
  }

  /// Returns the full-window content container.
  Widget getContentWidget() {
    return content;
  }

  /// Returns the switcher container where demo pages belong.
  Widget getPagesWidget() {
    return pages;
  }

  /// Returns the header tab control widget.
  Widget getHeaderTabControl() {
    return tabControl;
  }

private:
  void updateStatusBar(string statusText) {
    if (statusLabel.components.textLabel !is null &&
        statusLabel.components.textLabel.caption != statusText) {
      statusLabel.components.textLabel.caption = statusText;
      statusLabel.update(WidgetUpdateScope.content);
    }
  }

  void updateHints(string debugDrawLabel) {
    const string hints = formatGlobalHints(debugDrawLabel);
    if (hintLabel.components.textLabel !is null &&
        hintLabel.components.textLabel.caption != hints) {
      hintLabel.components.textLabel.caption = hints;
      hintLabel.update(WidgetUpdateScope.content);
    }
  }

  void updateActivePage(size_t pageIdx) {
    if (pagesTracker.getModel().activeIndex != pageIdx ||
        pagesTracker.getModel().selectNone ||
        pagesTracker.getModel().activeName.length > 0) {
      auto sm = pagesTracker.edit();
      sm.selectIndex(pageIdx);
      pagesTracker.commit(sm);
    }
  }

  void buildPagesContainer() {
    pages = WidgetBuilder.make(ui)
      .parent(content)
      .name("pagesContainer")
      .rect(RectF(0, 0, 1280, 720))
      .anchorLeft(0.0f)
      .anchorTop(0.0f)
      .anchorRight(0.0f)
      .anchorBottom(0.0f)
      .switcher(pagesTracker)
      .build();
  }

  void buildHeader(UiRegistry registry) {
    auto header = WidgetBuilder.make(ui)
      .parent(content)
      .name("header")
      .rect(RectF(20, 12, 1240, 48))
      .fixedSize(1240, 48)
      .paddingVh(0, 14)
      .flexRow()
      .gap(12.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .roundBg(ColorF(0.11f, 0.13f, 0.17f, 1.0f))
      .bgRadius(6.0f)
      .border(ColorF(0.22f, 0.25f, 0.32f, 1.0f))
      .borderWidth(1.0f)
      .focusRoot(true)
      .focusSkip(true)
      .focusGroupName(pagesFocusGroupName)
      .build();

    buildHeaderTitleBox(header);

    TabControlBuilder b;
    tabControl = b
      .name("headerTabControl")
      .modelTracker(tabsTracker)
      .event(fEvents.headerTabSwitch.id)
      .ctrlTabSwitch(true)
      .gap(10.0f)
      .sizing(SizeOptions().withFractionWidth(1.0f))
      .registry(registry)
      .build(ui, header, RectF());
  }

  void buildHeaderTitleBox(Widget header) {
    auto titleBox = WidgetBuilder.make(ui)
      .parent(header)
      .name("headerTitleBox")
      .rect(RectF())
      .flexColumn()
      .gap(2.0f)
      .justify(JustifyContent.center)
      .alignItems(AlignItems.start)
      .autoSize()
      .build();

    WidgetBuilder.make(ui)
      .parent(titleBox)
      .name("headerTitle")
      .rect(RectF())
      .autoSize()
      .text("yguilib GUI Feature Demo & Showcase (guidemo)")
      .textColor(ColorF(1.0f, 1.0f, 1.0f, 1.0f))
      .fontSize(16.0f)
      .build();

    WidgetBuilder.make(ui)
      .parent(titleBox)
      .name("headerSubtitle")
      .rect(RectF())
      .autoSize()
      .text(
        "Verification for widget_painter.d, layout_system.d & " ~
          "input_comp.d"
      )
      .textColor(ColorF(0.60f, 0.65f, 0.75f, 1.0f))
      .build();
  }

  void buildStatusBar() {
    auto footer = WidgetBuilder.make(ui)
      .parent(content)
      .name("footer")
      .rect(RectF(20, 656, 1240, 52))
      .roundBg(ColorF(0.12f, 0.14f, 0.18f, 1.0f))
      .bgRadius(6.0f)
      .border(ColorF(0.25f, 0.30f, 0.40f, 1.0f))
      .borderWidth(1.0f)
      .build();

    statusLabel = WidgetBuilder.make(ui)
      .parent(footer)
      .name("statusLabel")
      .rect(RectF(14, 6, 1210, 20))
      .text(tracker.getModel().statusText)
      .textColor(ColorF(0.95f, 0.95f, 0.40f, 1.0f))
      .build();

    // Global key hints (Alt+F12/F12 etc.) on a second, dimmer line.
    hintLabel = WidgetBuilder.make(ui)
      .parent(footer)
      .name("hintLabel")
      .rect(RectF(14, 27, 1210, 20))
      .text(formatGlobalHints(tracker.getModel().debugDrawLabel))
      .textColor(ColorF(0.60f, 0.65f, 0.75f, 1.0f))
      .build();
  }

  UiSystem ui;
  const DemoEvents fEvents;
  Widget view;
  Widget content;
  Widget pages;
  ModelTracker!DemoModel tracker;
  ModelTracker!TabsModel tabsTracker;
  ModelTracker!SwitcherModel pagesTracker;

  Widget tabControl;
  Widget statusLabel;
  Widget hintLabel;
}

// View header layout construction test
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto model = new DemoModel();
  auto tracker = ModelTracker!DemoModel(model);
  auto tabsModel = createHeaderTabsModel(0);
  auto tabsTracker = ModelTracker!TabsModel(tabsModel);
  auto demoView = new DemoView(ui, tracker, tabsTracker);

  auto root = demoView.getRootWidget();
  auto content = demoView.getContentWidget();
  assert(root !is null);
  assert(content !is null);
  assert(root.getChildren().length == 4);
  assert(root.getChildren()[0] is content);
  assert(root.getChildren()[1] is ui.getDialogLayer());
  assert(root.getChildren()[2] is ui.getPopupMenuLayer());
  assert(root.getChildren()[3] is ui.getTooltipLayer());
  assert(content.getChildren().length > 0);

  auto header = content.getChildren()[0];
  assert(header.components.size !is null);
  assert(header.components.size.width.mode == SizingMode.fixed);
  assert(header.components.size.width.value == 1240);
  assert(header.components.size.height.mode == SizingMode.fixed);
  assert(header.components.size.height.value == 48);
  assert(header.components.flexContainer !is null);
  assert(header.components.flexContainer.direction == FlexDirection.row);
  assert(header.getChildren().length == 2);
  // The header is the non-focusable root of the "pages" focus group
  assert(header.components.focus !is null);
  assert(header.components.focus.focusRoot);
  assert(header.components.focus.skip);
  assert(header.components.focus.focusGroupName == pagesFocusGroupName);

  auto titleBox = header.getChildren()[0];
  assert(titleBox.components.flexContainer !is null);
  assert(titleBox.components.flexContainer.direction == FlexDirection.column);
  assert(titleBox.getChildren().length == 2);

  auto tabCtrl = demoView.getHeaderTabControl();
  assert(tabCtrl !is null);
  assert(tabCtrl is header.getChildren()[1]);
  assert(tabCtrl.components.size !is null);
  assert(tabCtrl.components.size.width.mode == SizingMode.fraction);

  // Verify every widget in DemoView's tree has a non-empty name.
  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(root);

  // Status text, debug draw label, and activePage switcher sync from DemoModel
  auto pages = demoView.getPagesWidget();
  assert(pages !is null && pages.components.switcher !is null);
  auto p0 = WidgetBuilder.make(ui).parent(pages).name("p0")
    .rect(RectF(0, 0, 100, 100)).build();
  auto p1 = WidgetBuilder.make(ui).parent(pages).name("p1")
    .rect(RectF(0, 0, 100, 100)).build();
  assert(pages.components.switcher.activeChild(pages) is p0);

  auto m = tracker.edit();
  m.debugDrawLabel = "page+hidden";
  m.statusText = "Page 2 status";
  m.activePage = 1;
  tracker.commit(m);
  demoView.update();
  assert(demoView.statusLabel.components.textLabel.caption == "Page 2 status");
  assert(demoView.hintLabel.components.textLabel.caption ==
    formatGlobalHints("page+hidden"));
  assert(pages.components.switcher.activeChild(pages) is p1);
}
