/**
 * tabcontrol_page.d - Page 5 showcase for TabControl, TabControlWidgetView,
 * and TabControlWidgetViewController.
 */
module guidemo.pages.tabcontrol_page;

import guidemo.common : makeSectionCard;
import guidemo.hover_button_system : AnimatedHoverButtonBuilder,
  HoverAnimConfig;
import guidemo.model : TabControlPageModel;
import yguilib.controls.tabcontrol : TabControlBuilder, TabsModel;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.style : TabControlStyle;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.layout_comp : AlignItems, Dimension, FlexDirection,
  JustifyContent, SizingMode;
import yguilib.widgets.switcher_comp : SwitcherModel;

/// Event ids emitted by Page 5 TabControls and mutation buttons.
struct TabControlPageEvents {
  EventId pageTabSwitch;
  EventId dynamicTabSwitch;
  EventId verticalTabSwitch;
  EventId addTab;
  EventId removeTab;
  EventId resetTabs;
  EventId narrowViewport;
  EventId widenViewport;
}

/// Returns the default dynamic tab names (6 clips).
string[] getDefaultDynamicTabNames() {
  return [
    "Clip 1",
    "Clip 2",
    "Clip 3",
    "Clip 4",
    "Clip 5",
    "Clip 6",
  ];
}

/// Trackers shared between TabControlPage and TabControlPageController.
struct TabControlPageTrackers {
  ModelTracker!TabControlPageModel page;
  ModelTracker!TabsModel dynamicTabs;

  /// Creates trackers with default models.
  static TabControlPageTrackers make() {
    return TabControlPageTrackers(
      ModelTracker!TabControlPageModel(new TabControlPageModel()),
      ModelTracker!TabsModel(
        new TabsModel(getDefaultDynamicTabNames(), 0)
      )
    );
  }

  /// Copies `other` with independent per-holder versions.
  static TabControlPageTrackers from(ref TabControlPageTrackers other) {
    return TabControlPageTrackers(
      ModelTracker!TabControlPageModel.from(other.page),
      ModelTracker!TabsModel.from(other.dynamicTabs)
    );
  }
}

/// Page 5 widget container showcasing reusable TabControl instances.
final class TabControlPage {
  @disable this();

  /// Constructs TabControlPage sharing models with `trackers`.
  this(UiSystem ui, Widget parent, ref TabControlPageTrackers trackers) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    this.ui = ui;
    fEvents = ui.getEvents().registerSet!TabControlPageEvents(
      "guidemo.tabControl"
    );
    tracker = ModelTracker!TabControlPageModel.from(trackers.page);
    dynamicTabsTracker = ModelTracker!TabsModel.from(trackers.dynamicTabs);
    root = new Widget(ui.nextWidgetId());
    root.name = "tabControlPage";
    root.rect = RectF(0, 0, 1280, 720);
    parent.addChild(root);

    subTabsTracker = ModelTracker!TabsModel(
      new TabsModel(["Overview", "Telemetry", "Settings"], 0)
    );
    verticalTabsTracker = ModelTracker!TabsModel(
      new TabsModel(
        ["Video Track", "Audio Track", "Subtitles", "Chapters"],
        0
      )
    );
    subPanelTracker = ModelTracker!SwitcherModel(new SwitcherModel());

    buildSwitcherSection();
    buildDynamicSection();
    buildVerticalSection();
    buildArchitectureSection();
  }

  invariant {
    assert(root !is null);
  }

  /// Syncs widgets from the page and dynamic tabs models when they changed.
  void update() {
    import std.format : format;

    const bool pageChanged = tracker.update();
    const bool tabsChanged = dynamicTabsTracker.update();
    if (!pageChanged && !tabsChanged) {
      return;
    }

    const auto m = tracker.getModel();
    updateSubPanels(m.subTab);

    updateCaption(
      eventLogLabel,
      format(
        "Last Event: \"%s\" | TabIndex.index = %d",
        m.lastEventName,
        m.lastEventIndex
      )
    );

    applyDynamicViewportWidth(m.viewportWidth);
    updateDynamicStatus(m.viewportWidth);
    updateVerticalInspector(m.verticalTab);
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    import std.format : format;

    const auto m = tracker.getModel();
    return format(
      "SubTab: %d | VertTab: %d | DynTabs: %d | LastEv: %s(%d)",
      m.subTab,
      m.verticalTab,
      m.dynamicTabCount,
      m.lastEventName,
      m.lastEventIndex
    );
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Shows or hides the page.
  void setVisible(bool visible) {
    if (root.visible != visible) {
      root.visible = visible;
      root.update(WidgetUpdateScope.layout);
    }
  }

  /// Returns whether the page is visible.
  bool getVisible() const {
    return root.visible;
  }

private:
  static void updateCaption(Widget w, string text) {
    if (w !is null && w.components.textLabel !is null &&
        w.components.textLabel.caption != text) {
      w.components.textLabel.caption = text;
      w.update(WidgetUpdateScope.content);
    }
  }

  void applyDynamicViewportWidth(float width) {
    if (dynamicTabControl is null ||
        dynamicTabControl.rect.width == width) {
      return;
    }
    dynamicTabControl.ensureSize().width = Dimension(width, SizingMode.fixed);
    dynamicTabControl.rect.width = width;
    dynamicTabControl.update(WidgetUpdateScope.layout);
  }

  void updateDynamicStatus(float viewportWidth) {
    import std.format : format;

    const auto dm = dynamicTabsTracker.getModel();
    updateCaption(
      dynamicStatusLabel,
      format(
        "Model Tabs: %d / 10 | Width: %.0fpx | Active: %d (%s)",
        dm.tabNames.length,
        viewportWidth,
        dm.activeTab,
        dm.activeTab < dm.tabNames.length
          ? dm.tabNames[dm.activeTab]
          : "none"
      )
    );
  }

  void updateSubPanels(size_t activeIdx) {
    const size_t targetIdx = activeIdx < 2 ? activeIdx : 2;
    if (subPanelTracker.getModel().activeIndex != targetIdx ||
        subPanelTracker.getModel().selectNone ||
        subPanelTracker.getModel().activeName.length > 0) {
      auto sm = subPanelTracker.edit();
      sm.selectIndex(targetIdx);
      subPanelTracker.commit(sm);
    }
  }

  void updateVerticalInspector(size_t trackIdx) {
    import std.format : format;

    static immutable string[4] trackTitles = [
      "Track 0: Video Stream (H.264 / 60 FPS)",
      "Track 1: Stereo Audio (AAC 48 kHz)",
      "Track 2: Subtitle Overlay (UTF-8 ASS)",
      "Track 3: GOP Chapter Markers",
    ];
    static immutable string[4] trackDetails = [
      "Resolution: 1920x1080 | Keyframe interval: 2.0s\n" ~
        "Smart cut re-encodes only boundary GOP segments.",
      "Channels: 2.0 L/R | Bitrate: 192 kbps\n" ~
        "Frame-aligned audio stream copy without re-encoding.",
      "Format: SubStation Alpha | Active cues: 42\n" ~
        "Timestamps shifted automatically to trim in/out points.",
      "Markers: 6 chapters defined\n" ~
        "Click vertical tabs on the left to inspect each track.",
    ];

    const size_t safeIdx = trackIdx < 4 ? trackIdx : 0;
    updateCaption(verticalTitleLabel, trackTitles[safeIdx]);
    updateCaption(verticalDescLabel, trackDetails[safeIdx]);
    updateCaption(
      verticalIndexLabel,
      format("Selected Vertical Tab Index (value[0]): %d", safeIdx)
    );
  }

  void buildSwitcherSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 605, 280),
      "1. Interactive Sub-Panel Switcher (Event: \"pageTabSwitch\")",
      "subTabCard"
    );

    WidgetBuilder.make(ui)
      .parent(card)
      .name("subTabDescLabel")
      .rect(RectF(16, 36, 570, 20))
      .text(
        "Clicking a tab translates mouseDown into \"pageTabSwitch\" with " ~
          "tab index in value[0]."
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(12.0f)
      .build();

    TabControlBuilder b;
    b.name("subTabControl")
      .modelTracker(subTabsTracker)
      .event(fEvents.pageTabSwitch)
      .buttonSize(160.0f, 30.0f)
      .gap(10.0f)
      .build(ui, card, RectF(16, 62, 570, 32), ui);

    buildSubPanels(card);

    eventLogLabel = WidgetBuilder.make(ui)
      .parent(card)
      .name("subTabEventLogLabel")
      .rect(RectF(16, 246, 570, 22))
      .text("Last Event: \"none\" | TabIndex.index = 0")
      .textColor(ColorF(0.95f, 0.90f, 0.40f, 1.0f))
      .fontSize(13.0f)
      .build();
  }

  void buildSubPanels(Widget card) {
    subPanelSwitcher = WidgetBuilder.make(ui)
      .parent(card)
      .name("subPanelSwitcher")
      .rect(RectF(16, 104, 573, 130))
      .switcher(subPanelTracker)
      .build();

    makeSubPanelBox(
      subPanelSwitcher,
      "subPanelOverview",
      ColorF(0.10f, 0.14f, 0.20f, 1.0f),
      ColorF(0.28f, 0.45f, 0.75f, 1.0f),
      "Overview Panel (Tab Index 0)",
      "TabControl synchronizes its button children from TabsModel.\n" ~
        "TabControlWidgetView translates child button mouseDown events\n" ~
        "and populates ViewData.payload with TabIndex."
    );

    makeSubPanelBox(
      subPanelSwitcher,
      "subPanelTelemetry",
      ColorF(0.10f, 0.18f, 0.16f, 1.0f),
      ColorF(0.25f, 0.65f, 0.50f, 1.0f),
      "Telemetry Panel (Tab Index 1)",
      "Zero heap allocations during event translation:\n" ~
        "- Event id mapped via ViewComponent.renameIds\n" ~
        "- Tab index stored inline in ViewData.payload as TabIndex."
    );

    makeSubPanelBox(
      subPanelSwitcher,
      "subPanelSettings",
      ColorF(0.18f, 0.13f, 0.20f, 1.0f),
      ColorF(0.60f, 0.38f, 0.78f, 1.0f),
      "Settings Panel (Tab Index 2)",
      "TabControlWidgetViewController updates TabsModel.activeTab\n" ~
        "without consuming the event, allowing DemoController to switch\n" ~
        "these content panels in response to the same event."
    );
  }

  Widget makeSubPanelBox(
    Widget parent,
    string panelName,
    ColorF bgCol,
    ColorF borderCol,
    string title,
    string bodyText
  ) {
    auto box = WidgetBuilder.make(ui)
      .parent(parent)
      .name(panelName)
      .rect(RectF(0, 0, 573, 130))
      .roundBg(bgCol)
      .bgRadius(6.0f)
      .border(borderCol)
      .borderWidth(1.0f)
      .paddingVh(10, 12)
      .build();

    WidgetBuilder.make(ui)
      .parent(box)
      .name(panelName ~ "Title")
      .rect(RectF(14, 10, 540, 22))
      .text(title)
      .textColor(ColorF(0.95f, 0.98f, 1.0f, 1.0f))
      .fontSize(14.0f)
      .build();

    WidgetBuilder.make(ui)
      .parent(box)
      .name(panelName ~ "Body")
      .rect(RectF(14, 38, 540, 78))
      .text(bodyText)
      .textColor(ColorF(0.75f, 0.82f, 0.92f, 1.0f))
      .fontSize(12.0f)
      .build();

    return box;
  }

  void buildDynamicSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(645, 68, 615, 280),
      "2. Dynamic TabsModel & WidgetArray Sync (Event: \"dynamicTabSwitch\")",
      "dynamicTabCard"
    );

    WidgetBuilder.make(ui)
      .parent(card)
      .name("dynamicTabDescLabel")
      .rect(RectF(16, 36, 580, 20))
      .text(
        "Mutate TabsModel at runtime: DataSystem pools & reuses tab buttons."
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(12.0f)
      .build();

    TabControlBuilder b;
    dynamicTabControl = b
      .name("dynamicTabControl")
      .modelTracker(dynamicTabsTracker)
      .event(fEvents.dynamicTabSwitch)
      .buttonSize(108.0f, 30.0f)
      .gap(8.0f)
      .build(ui, card, RectF(16, 62, 580, 32), ui);

    buildDynamicMutationButtons(card);
    buildDynamicInfoBox(card);
  }

  void buildDynamicMutationButtons(Widget card) {
    auto btnRow = WidgetBuilder.make(ui)
      .parent(card)
      .name("dynamicMutationBtnRow")
      .rect(RectF(16, 108, 580, 42))
      .flexRow()
      .gap(10.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    buildTabCountButtons(btnRow);
    buildViewportSizeButtons(btnRow);
  }

  void buildTabCountButtons(Widget btnRow) {
    HoverAnimConfig addCfg;
    addCfg.hoverBg = ColorF(0.18f, 0.55f, 0.35f, 1.0f);
    addCfg.pressBg = ColorF(0.08f, 0.35f, 0.20f, 1.0f);
    addCfg.hoverBorder = ColorF(0.35f, 0.85f, 0.55f, 1.0f);
    addCfg.actionEventId = fEvents.addTab;
    makeMutationButton(
      btnRow,
      "addTabBtn",
      "+ Add",
      85.0f,
      ColorF(0.12f, 0.24f, 0.18f, 1.0f),
      addCfg
    );

    HoverAnimConfig remCfg;
    remCfg.hoverBg = ColorF(0.65f, 0.20f, 0.25f, 1.0f);
    remCfg.pressBg = ColorF(0.40f, 0.10f, 0.15f, 1.0f);
    remCfg.hoverBorder = ColorF(0.95f, 0.40f, 0.45f, 1.0f);
    remCfg.actionEventId = fEvents.removeTab;
    makeMutationButton(
      btnRow,
      "removeTabBtn",
      "- Rem",
      85.0f,
      ColorF(0.26f, 0.12f, 0.14f, 1.0f),
      remCfg
    );

    HoverAnimConfig rstCfg;
    rstCfg.hoverBg = ColorF(0.28f, 0.38f, 0.55f, 1.0f);
    rstCfg.pressBg = ColorF(0.12f, 0.18f, 0.30f, 1.0f);
    rstCfg.hoverBorder = ColorF(0.50f, 0.70f, 1.0f, 1.0f);
    rstCfg.actionEventId = fEvents.resetTabs;
    makeMutationButton(
      btnRow,
      "resetTabsBtn",
      "Reset (6)",
      100.0f,
      ColorF(0.18f, 0.20f, 0.25f, 1.0f),
      rstCfg
    );
  }

  void buildViewportSizeButtons(Widget btnRow) {
    HoverAnimConfig narCfg;
    narCfg.hoverBg = ColorF(0.55f, 0.40f, 0.18f, 1.0f);
    narCfg.pressBg = ColorF(0.35f, 0.25f, 0.08f, 1.0f);
    narCfg.hoverBorder = ColorF(0.85f, 0.65f, 0.35f, 1.0f);
    narCfg.actionEventId = fEvents.narrowViewport;
    makeMutationButton(
      btnRow,
      "narrowViewportBtn",
      "- Narrow",
      115.0f,
      ColorF(0.24f, 0.18f, 0.10f, 1.0f),
      narCfg
    );

    HoverAnimConfig widCfg;
    widCfg.hoverBg = ColorF(0.35f, 0.30f, 0.55f, 1.0f);
    widCfg.pressBg = ColorF(0.20f, 0.15f, 0.35f, 1.0f);
    widCfg.hoverBorder = ColorF(0.65f, 0.55f, 0.90f, 1.0f);
    widCfg.actionEventId = fEvents.widenViewport;
    makeMutationButton(
      btnRow,
      "widenViewportBtn",
      "+ Widen",
      115.0f,
      ColorF(0.18f, 0.14f, 0.26f, 1.0f),
      widCfg
    );
  }

  void makeMutationButton(
    Widget parent,
    string btnName,
    string caption,
    float width,
    ColorF bgCol,
    in HoverAnimConfig cfg
  ) {
    AnimatedHoverButtonBuilder b;
    b.name(btnName)
      .text(caption)
      .bg(bgCol)
      .border(cfg.hoverBorder, 1.0f)
      .fixedSize(width, 34.0f)
      .anim(cfg)
      .captionTooltip()
      .build(ui, parent, RectF(0, 0, width, 34));
  }

  void buildDynamicInfoBox(Widget card) {
    auto infoBox = WidgetBuilder.make(ui)
      .parent(card)
      .name("dynamicInfoBox")
      .rect(RectF(16, 162, 583, 102))
      .roundBg(ColorF(0.09f, 0.11f, 0.14f, 1.0f))
      .bgRadius(6.0f)
      .border(ColorF(0.20f, 0.23f, 0.28f, 1.0f))
      .borderWidth(1.0f)
      .paddingVh(10, 12)
      .build();

    dynamicStatusLabel = WidgetBuilder.make(ui)
      .parent(infoBox)
      .name("dynamicStatusLabel")
      .rect(RectF(12, 10, 555, 22))
      .text("Model Tabs: 6 / 10 | Width: 580px | Active: 0 (Clip 1)")
      .textColor(ColorF(0.45f, 0.90f, 0.65f, 1.0f))
      .fontSize(13.0f)
      .build();

    WidgetBuilder.make(ui)
      .parent(infoBox)
      .name("dynamicInfoBody")
      .rect(RectF(12, 38, 555, 52))
      .text(
        "- Adding tabs beyond 5 displays < and > scroll arrow buttons\n" ~
          "- Pressing < and > jumps scroll offset by tab button origins\n" ~
          "- Resizing viewport (- Narrow / + Widen) snaps to nearest tab"
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(12.0f)
      .build();
  }

  void buildVerticalSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 360, 605, 284),
      "3. Vertical TabControl & Custom Style (Event: \"verticalTabSwitch\")",
      "verticalTabCard"
    );

    WidgetBuilder.make(ui)
      .parent(card)
      .name("verticalTabDescLabel")
      .rect(RectF(16, 36, 570, 20))
      .text(
        "FlexDirection.column TabControl with custom emerald active styling."
      )
      .textColor(ColorF(0.70f, 0.75f, 0.85f, 1.0f))
      .fontSize(12.0f)
      .build();

    TabControlStyle emeraldStyle;
    emeraldStyle.button.width = 155.0f;
    emeraldStyle.button.height = 34.0f;
    emeraldStyle.button.active.bg = ColorF(0.16f, 0.52f, 0.36f, 1.0f);
    emeraldStyle.button.active.border = ColorF(0.35f, 0.85f, 0.60f, 1.0f);

    TabControlBuilder b;
    b.name("verticalTabControl")
      .modelTracker(verticalTabsTracker)
      .event(fEvents.verticalTabSwitch)
      .direction(FlexDirection.column)
      .alignItems(AlignItems.start)
      .gap(8.0f)
      .style(emeraldStyle)
      .build(ui, card, RectF(16, 66, 165, 190), ui);

    buildVerticalInspectorBox(card);
  }

  void buildVerticalInspectorBox(Widget card) {
    auto inspector = WidgetBuilder.make(ui)
      .parent(card)
      .name("verticalInspectorBox")
      .rect(RectF(192, 66, 396, 196))
      .roundBg(ColorF(0.09f, 0.12f, 0.15f, 1.0f))
      .bgRadius(6.0f)
      .border(ColorF(0.22f, 0.32f, 0.40f, 1.0f))
      .borderWidth(1.0f)
      .paddingVh(12, 14)
      .build();

    verticalTitleLabel = WidgetBuilder.make(ui)
      .parent(inspector)
      .name("verticalTitleLabel")
      .rect(RectF(14, 14, 368, 24))
      .text("Track 0: Video Stream (H.264 / 60 FPS)")
      .textColor(ColorF(0.45f, 0.95f, 0.70f, 1.0f))
      .fontSize(14.0f)
      .build();

    verticalDescLabel = WidgetBuilder.make(ui)
      .parent(inspector)
      .name("verticalDescLabel")
      .rect(RectF(14, 48, 368, 90))
      .text(
        "Resolution: 1920x1080 | Keyframe interval: 2.0s\n" ~
          "Smart cut re-encodes only boundary GOP segments."
      )
      .textColor(ColorF(0.78f, 0.84f, 0.92f, 1.0f))
      .fontSize(12.0f)
      .build();

    verticalIndexLabel = WidgetBuilder.make(ui)
      .parent(inspector)
      .name("verticalIndexLabel")
      .rect(RectF(14, 156, 368, 22))
      .text("Selected Vertical Tab Index (value[0]): 0")
      .textColor(ColorF(0.95f, 0.90f, 0.40f, 1.0f))
      .fontSize(12.0f)
      .build();
  }

  void buildArchitectureSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(645, 360, 615, 284),
      "4. TabControl WidgetView & WidgetViewController Architecture",
      "tabArchCard"
    );

    auto archBox = WidgetBuilder.make(ui)
      .parent(card)
      .name("tabArchBox")
      .rect(RectF(16, 40, 583, 224))
      .roundBg(ColorF(0.09f, 0.11f, 0.14f, 1.0f))
      .bgRadius(6.0f)
      .border(ColorF(0.20f, 0.23f, 0.28f, 1.0f))
      .borderWidth(1.0f)
      .paddingVh(12, 14)
      .build();

    WidgetBuilder.make(ui)
      .parent(archBox)
      .name("tabArchTitle")
      .rect(RectF(14, 12, 555, 22))
      .text("End-to-End Event & Model Synchronization Pipeline:")
      .textColor(ColorF(0.45f, 0.80f, 1.0f, 1.0f))
      .fontSize(13.0f)
      .build();

    WidgetBuilder.make(ui)
      .parent(archBox)
      .name("tabArchBody")
      .rect(RectF(14, 40, 555, 172))
      .text(
        "1. Registration: TabControlWidgetView & Controller are registered\n" ~
          "   once in UiSystem's UiRegistry at startup.\n" ~
          "2. Construction: TabControlBuilder creates a Flex + WidgetArray\n" ~
          "   root Widget with ViewComponent (\"TabControlWidgetView\")\n" ~
          "   and binds its TabsModel in TabControlWidgetView.\n" ~
          "3. Event Translation: Pressing a tab fires \"tabBtnPress\";\n" ~
          "   translateEventForViewWidget() renames the event and writes\n" ~
          "   the clicked button's TabIndex to ViewData.payload.\n" ~
          "4. Controller Update: TabControlWidgetViewController updates\n" ~
          "   activeTab in TabsModel and runs TabControlWidgetView.update()."
      )
      .textColor(ColorF(0.75f, 0.80f, 0.88f, 1.0f))
      .fontSize(12.0f)
      .build();
  }

  UiSystem ui;
  const TabControlPageEvents fEvents;
  ModelTracker!TabControlPageModel tracker;
  Widget root;

  ModelTracker!TabsModel subTabsTracker;
  ModelTracker!TabsModel dynamicTabsTracker;
  ModelTracker!TabsModel verticalTabsTracker;
  ModelTracker!SwitcherModel subPanelTracker;

  Widget subPanelSwitcher;
  Widget dynamicTabControl;
  Widget eventLogLabel;
  Widget dynamicStatusLabel;
  Widget verticalTitleLabel;
  Widget verticalDescLabel;
  Widget verticalIndexLabel;
}

unittest {
  import yguilib.controls.tabcontrol : registerTabControl;
  import yguilib.uisystem : makeHeadlessUiSystem;

  Widget findByName(Widget node, string targetName) {
    if (node is null) {
      return null;
    }
    if (node.name == targetName) {
      return node;
    }
    foreach (child; node.getChildren()) {
      if (auto found = findByName(child, targetName)) {
        return found;
      }
    }
    return null;
  }

  Widget findWidgetArray(Widget node) {
    if (node is null) {
      return null;
    }
    if (node.components.widgetArray !is null) {
      return node;
    }
    foreach (child; node.getChildren()) {
      if (auto found = findWidgetArray(child)) {
        return found;
      }
    }
    return null;
  }

  auto ui = makeHeadlessUiSystem();
  registerTabControl(ui);
  auto parent = new Widget(ui.nextWidgetId());
  parent.rect = RectF(0, 0, 1280, 720);
  auto trackers = TabControlPageTrackers.make();
  auto page = new TabControlPage(ui, parent, trackers);

  // Verify mutation buttons have Tooltip components
  static immutable string[5] mutNames = [
    "addTabBtn",
    "removeTabBtn",
    "resetTabsBtn",
    "narrowViewportBtn",
    "widenViewportBtn",
  ];
  foreach (btnName; mutNames) {
    auto btn = findByName(page.getRootWidget(), btnName);
    assert(btn !is null);
    assert(btn.components.tooltip !is null);
    assert(btn.components.tooltip.resolveText(btn).length > 0);
  }

  // Materialize TabControl tab buttons via provider and verify Tooltip
  auto subCtrl = findByName(page.getRootWidget(), "subTabControl");
  assert(subCtrl !is null);
  auto tabsContainer = findWidgetArray(subCtrl);
  assert(tabsContainer !is null);
  auto wa = tabsContainer.components.widgetArray;
  assert(wa.itemsCount == 3);
  foreach (_; 0 .. wa.itemsCount) {
    wa.provider.addWidget(tabsContainer);
  }
  foreach (i, child; tabsContainer.getChildren()) {
    wa.provider.updateWidgetAt(child, i);
  }
  assert(tabsContainer.getChildren().length == 3);
  foreach (tabBtn; tabsContainer.getChildren()) {
    assert(tabBtn.components.tooltip !is null);
    assert(tabBtn.components.tooltip.resolveText(tabBtn).length > 0);
  }
  assert(
    tabsContainer.getChildren()[0].components.tooltip.resolveText(
      tabsContainer.getChildren()[0]
    ) == "Overview"
  );
}
