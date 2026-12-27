/**
 * view.d - Shell view for guidemo header and footer status bar.
 */
module guidemo.view;

import guidemo.commands : GuidemoCommands;
import guidemo.common : bodyTextColor, cardBgColor, cardBorderColor,
  highlightTextColor, hintTextColor;
import guidemo.demo_model_helpers : formatGlobalHints, getHeaderTabNames;
import guidemo.model : DemoModel;
import yguilib.commands.registry : CommandDef;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.tabcontrol : TabControlBuilder, TabIndex, TabsModel;
import yguilib.controls.options : ActivationOptions, SizeOptions;
import yguilib.controls.ui_layers : UiLayers, UiLayersBuilder;
import yguilib.events.payload : ViewEventDef;
import yguilib.model : ModelTracker;
import yguilib.model_store : ModelHandle, ModelReader;
import yguilib.render.render_types : RectF;
import yguilib.theme : ColorRole, ThemeColor;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_sync : updateCaption;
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

/// Parameters for constructing `DemoView`.
struct DemoViewParams {
  UiSystem ui;
  SwitcherModel pagesModel;

  /// Returns the read-only demo model handle.
  ModelReader!DemoModel getDemoReader() {
    return fDemoReader.get;
  }

  /// Returns the header tab control model handle.
  ModelHandle!TabsModel getTabsHandle() {
    return fTabsHandle.get;
  }

  /// Sets the UI system.
  ref DemoViewParams withUi(UiSystem ui) return {
    this.ui = ui;
    return this;
  }

  /// Sets the read-only demo model handle.
  ref DemoViewParams withDemoReader(ModelReader!DemoModel reader) return {
    fDemoReader = reader;
    return this;
  }

  /// Sets the header tab control model handle.
  ref DemoViewParams withTabsHandle(ModelHandle!TabsModel handle) return {
    fTabsHandle = handle;
    return this;
  }

  /// Sets the page switcher model (registered in `ModelStore` by caller).
  ref DemoViewParams withPagesModel(SwitcherModel model) return {
    pagesModel = model;
    return this;
  }

private:
  import std.typecons : Nullable;

  Nullable!(ModelReader!DemoModel) fDemoReader;
  Nullable!(ModelHandle!TabsModel) fTabsHandle;
}

/// Shell view building and updating the shared demo frame (header and footer).
final class DemoView {
  @disable this();

  /// Constructs DemoView from fluent `params`.
  this(ref DemoViewParams params) {
    assert(params.ui !is null, "UiSystem must not be null");
    assert(params.pagesModel !is null, "pagesModel must not be null");
    this.ui = params.ui;
    fEvents = ui.getEvents().registerSet!DemoEvents("guidemo.shell");
    fDemoReader = params.getDemoReader();

    // Default root -> content | dialogLayer | popupMenuLayer | tooltipLayer.
    UiLayersBuilder layersBuilder;
    layersBuilder
      .rootName("demoRoot")
      .rootRect(RectF(0, 0, 1280, 720));
    layersBuilder.content
      .name("demoContent")
      .bgColor(ThemeColor.fromRole(ColorRole.windowBg));
    layersBuilder.tooltip.name("demoTooltipLayer");
    UiLayers layers = layersBuilder.build(this.ui);
    view = layers.root;
    content = layers.content;

    buildHeader(this.ui, params.getTabsHandle());
    buildStatusBar();
    buildPagesContainer(params.pagesModel);
    if (!fDemoReader.getSlotId().isNull) {
      ui.getModelStore().watchWidgetView(
        fDemoReader.getSlotId(), view, &update
      );
    }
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
    if (fDemoReader.changed()) {
      const auto m = fDemoReader.get();
      updateStatusBar(m.statusText);
      updateHints(m.debugDrawLabel);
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
    updateCaption(statusLabel, statusText);
  }

  void updateHints(string debugDrawLabel) {
    updateCaption(hintLabel, formatGlobalHints(debugDrawLabel));
  }

  void buildPagesContainer(SwitcherModel pagesModel) {
    auto pagesTracker = ModelTracker!SwitcherModel(pagesModel);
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

  void buildHeader(UiRegistry registry, ModelHandle!TabsModel tabsHandle) {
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
      .roundBg(cardBgColor)
      .bgRadius(6.0f)
      .border(cardBorderColor)
      .borderWidth(1.0f)
      .focusRoot(true)
      .focusSkip(true)
      .focusGroupName(pagesFocusGroupName)
      .build();

    buildHeaderTitleBox(header);

    TabControlBuilder b;
    tabControl = b
      .name("headerTabControl")
      .modelHandle(tabsHandle)
      .event(fEvents.headerTabSwitch.id)
      .ctrlTabSwitch(true)
      .gap(10.0f)
      .sizing(SizeOptions().withFractionWidth(1.0f))
      .registry(registry)
      .build(ui, header, RectF());
    const cmds = ui.getCommands().getEventRegistry().set!GuidemoCommands();
    buildHeaderButton(header, "themeButton", "Theme", cmds.toggleTheme);
    buildHeaderButton(header, "styleButton", "Style", cmds.toggleControlLook);
  }

  void buildHeaderButton(
    Widget header, string name, string caption, in CommandDef command
  ) {
    ButtonBuilder b;
    b.name(name)
      .text(caption)
      .sizing(SizeOptions.fixed(64.0f, 30.0f))
      .radius(4.0f)
      .padding(5.0f, 8.0f)
      .activation(ActivationOptions.fromCommand(command))
      .build(ui, header, RectF(0, 0, 64, 30));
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
      .textColor(bodyTextColor)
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
      .textColor(hintTextColor)
      .build();
  }

  void buildStatusBar() {
    auto footer = WidgetBuilder.make(ui)
      .parent(content)
      .name("footer")
      .rect(RectF(20, 656, 1240, 52))
      .roundBg(cardBgColor)
      .bgRadius(6.0f)
      .border(cardBorderColor)
      .borderWidth(1.0f)
      .build();

    statusLabel = WidgetBuilder.make(ui)
      .parent(footer)
      .name("statusLabel")
      .rect(RectF(14, 6, 1210, 20))
      .text(fDemoReader.get().statusText)
      .textColor(highlightTextColor)
      .build();

    // Global key hints (Alt+F12/F12 etc.) on a second, dimmer line.
    hintLabel = WidgetBuilder.make(ui)
      .parent(footer)
      .name("hintLabel")
      .rect(RectF(14, 27, 1210, 20))
      .text(formatGlobalHints(fDemoReader.get().debugDrawLabel))
      .textColor(hintTextColor)
      .build();
  }

  UiSystem ui;
  const DemoEvents fEvents;
  Widget view;
  Widget content;
  Widget pages;
  ModelReader!DemoModel fDemoReader;

  Widget tabControl;
  Widget statusLabel;
  Widget hintLabel;
}

// View header layout construction test
unittest {
  import guidemo.commands : registerGuidemoCommands;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;

  auto ui = makeHeadlessUiSystem();
  registerGuidemoCommands(ui);
  auto store = ui.getModelStore();
  auto demoHandle = store.createShared!DemoModel();
  auto tabsHandle = store.registerShared(createHeaderTabsModel(0));
  auto pagesModel = new SwitcherModel();
  pagesModel.activeIndex = demoHandle.get().activePage;
  auto pagesHandle = store.registerShared(pagesModel);

  DemoViewParams viewParams;
  viewParams.withUi(ui)
    .withDemoReader(demoHandle.reader())
    .withTabsHandle(tabsHandle)
    .withPagesModel(pagesModel);
  auto demoView = new DemoView(viewParams);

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
  assert(header.getChildren().length == 4);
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

  // Status text, debug draw label, and activePage switcher sync via ModelStore
  auto pages = demoView.getPagesWidget();
  assert(pages !is null && pages.components.switcher !is null);
  auto p0 = WidgetBuilder.make(ui).parent(pages).name("p0")
    .rect(RectF(0, 0, 100, 100)).build();
  auto p1 = WidgetBuilder.make(ui).parent(pages).name("p1")
    .rect(RectF(0, 0, 100, 100)).build();
  assert(pages.components.switcher.activeChild(pages) is p0);

  demoHandle.mutate((m) {
    m.debugDrawLabel = "page+hidden";
    m.statusText = "Page 2 status";
  });
  pagesHandle.mutate((m) { m.selectIndex(1); });
  runQueuedEvents(ui);
  assert(demoView.statusLabel.components.textLabel.caption == "Page 2 status");
  assert(demoView.hintLabel.components.textLabel.caption ==
    formatGlobalHints("page+hidden"));
  assert(pages.components.switcher.activeChild(pages) is p1);
}
