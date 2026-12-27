/**
 * virtlist_page.d - Page 7 showcase for vertical (10,000-item) and horizontal
 * (1,200-item) heterogeneous VirtList composite controls.
 */
module guidemo.pages.virtlist_page;

import guidemo.common : highlightTextColor, hintTextColor, makeSectionCard,
  noteBgColor, noteBorderColor, positiveTextColor, tintBg, tintHoverBg,
  tintLine, tintPressBg, tintText;
import guidemo.model : VirtListPageModel;
import guidemo.pages.virtlist_items : HorizontalItemsModel,
  VerticalItemsModel;
import guidemo.pages.virtlist_providers : HorizontalStripProvider,
  VerticalMediaProvider;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.options : ActivationOptions, SizeOptions;
import yguilib.controls.virtlist : VirtListBuilder, VirtListModel,
  VirtListWidgetView, virtListWidgetViewName;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle, ModelReader, ModelStore;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.widget_sync : updateCaption, updateVisibility;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.layout_comp : AlignItems, Dimension, FlexDirection,
  JustifyContent, SizingMode;
import yguilib.widgets.virtlist_comp : VirtListComponent;

/// Event ids emitted by Page 7 VirtLists and action buttons.
struct VirtListPageEvents {
  EventId vertChanged;
  EventId horizChanged;
  EventId expandRow;
  EventId insertAbove;
  EventId insertHere;
  EventId removeHere;
  EventId toggleCount;
  EventId jump5000;
  EventId horizResize;
  EventId horizInsert;
  EventId horizRemove;
  EventId horizNarrow;
  EventId horizWiden;
  EventId horizReset;
}

/// Initial vertical VirtList item count.
enum size_t vListDefaultCount = 10000;
/// Initial horizontal VirtList item count.
enum size_t hListDefaultCount = 1200;
/// Default (and maximum) horizontal VirtList viewport width in pixels.
enum float hViewportDefaultWidth = 583.0f;

/// Live widget/provider counters read by the controller for telemetry sync.
struct VirtListWidgetCounts {
  size_t vActiveWidgets = 0;
  size_t vPooledWidgets = 0;
  size_t hActiveWidgets = 0;
  size_t hPooledWidgets = 0;
  size_t recycledStopsCount = 0;
  size_t activeVideosCount = 0;
}

/// Models shared between VirtListPage and VirtListPageController.
struct VirtListPageModels {
  ModelHandle!VirtListPageModel page;
  ModelHandle!VirtListModel vList;
  ModelHandle!VirtListModel hList;
  ModelHandle!VerticalItemsModel vItems;
  ModelHandle!HorizontalItemsModel hItems;

  /// Creates and registers default models in `store`.
  static VirtListPageModels make(ModelStore store) {
    assert(store !is null, "store must not be null");
    auto vItems = new VerticalItemsModel();
    vItems.resetItems(vListDefaultCount);
    auto hItems = new HorizontalItemsModel();
    hItems.resetItems(hListDefaultCount);
    return VirtListPageModels(
      store.createShared!VirtListPageModel(),
      store.registerShared(VirtListModel.withCount(vListDefaultCount)),
      store.registerShared(VirtListModel.withCount(hListDefaultCount)),
      store.registerShared(vItems),
      store.registerShared(hItems)
    );
  }
}

/// Page 7 widget container showcasing vertical and horizontal VirtLists.
final class VirtListPage {
  @disable this();

  /// Constructs VirtListPage sharing models with `models`.
  this(UiSystem ui, Widget parent, VirtListPageModels models) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    this.ui = ui;
    fEvents = ui.getEvents().registerSet!VirtListPageEvents("guidemo.virtList");
    fPageReader = models.page.reader();
    fVListHandle = models.vList;
    fHListHandle = models.hList;
    root = new Widget(ui.nextWidgetId());
    root.name = "virtListPage";
    root.rect = RectF(0, 0, 1280, 720);
    parent.addChild(root);

    vProvider = new VerticalMediaProvider(ui, models.vItems.reader());
    hProvider = new HorizontalStripProvider(ui, models.hItems.reader());

    buildVerticalSection();
    buildHorizontalSection();
    if (!fPageReader.getSlotId().isNull) {
      ui.getModelStore().watchWidgetView(
        fPageReader.getSlotId(), root, &update
      );
    }
  }

  invariant {
    assert(root !is null);
    assert(vProvider !is null);
    assert(hProvider !is null);
  }

  /// Syncs widgets from the page model when it changed.
  void update() {
    if (!fPageReader.changed()) {
      return;
    }
    applyHorizontalViewportWidth(fPageReader.get().hViewportWidth);
    updateTelemetryLabels();
  }

  /// Returns live VirtList widget and provider counters.
  VirtListWidgetCounts getWidgetCounts() {
    const VirtListComponent vComp = findVirtListComponent(vListRoot);
    const VirtListComponent hComp = findVirtListComponent(hListRoot);
    return VirtListWidgetCounts(
      (vComp !is null) ? vComp.getActiveWidgetsCount() : 0,
      (vComp !is null) ? vComp.getPooledWidgetsCount() : 0,
      (hComp !is null) ? hComp.getActiveWidgetsCount() : 0,
      (hComp !is null) ? hComp.getPooledWidgetsCount() : 0,
      vProvider.getRecycledStopCount(),
      vProvider.getActiveVideoCount()
    );
  }

  /// Returns the status bar text for this page.
  string formatStatus() {
    import std.format : format;

    const auto m = fPageReader.get();
    return format(
      "Vert: %d (vis %d) | Horiz: %d (vis %d) | Videos: %d | Stops: %d",
      m.vItemsCount,
      m.vFirstVisible,
      m.hItemsCount,
      m.hFirstVisible,
      m.activeVideosCount,
      m.recycledStopsCount
    );
  }

  /// Returns whether any vertical video row is animating.
  bool hasActiveVideos() const {
    return vProvider.getActiveVideoCount() > 0;
  }

  /// Advances video row animations by `dt`; returns true if changed.
  bool tickAnimations(float dt) {
    return vProvider.tickAnimations(dt);
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Returns the vertical VirtList root widget.
  Widget getVerticalListRoot() {
    return vListRoot;
  }

  /// Returns the horizontal VirtList root widget.
  Widget getHorizontalListRoot() {
    return hListRoot;
  }

  /// Shows or hides the page.
  void setVisible(bool visible) {
    updateVisibility(root, visible);
  }

  /// Returns whether the page is visible.
  bool getVisible() const {
    return root.visible;
  }

private:
  void applyHorizontalViewportWidth(float width) {
    if (hListRoot is null || hListRoot.rect.width == width) {
      return;
    }
    hListRoot.ensureSize().width = Dimension(width, SizingMode.fixed);
    hListRoot.rect.width = width;
    hListRoot.update(WidgetUpdateScope.layout);
  }

  void updateTelemetryLabels() {
    import std.format : format;

    const auto m = fPageReader.get();
    updateCaption(
      vTelemetryLabel,
      format(
        "Items: %d | FirstVis: %d | VisCount: %d | Active: %d | " ~
          "Pooled: %d\n" ~
          "ActiveVideos: %d | AnimsStopped: %d | Expand Row -> 700x400px",
        m.vItemsCount,
        m.vFirstVisible,
        m.vVisibleCount,
        m.vActiveWidgets,
        m.vPooledWidgets,
        m.activeVideosCount,
        m.recycledStopsCount
      )
    );
    const float hw = m.hViewportWidth;
    updateCaption(
      hTelemetryLabel,
      format(
        "Items: %d | FirstVis: %d | VisCount: %d | Active: %d | " ~
          "Pooled: %d\n" ~
          "ViewportWidth: %.0fpx | Resize Item / - Narrow tests overflow",
        m.hItemsCount,
        m.hFirstVisible,
        m.hVisibleCount,
        m.hActiveWidgets,
        m.hPooledWidgets,
        hw
      )
    );
  }

  VirtListComponent findVirtListComponent(Widget listRoot) {
    if (listRoot is null) {
      return null;
    }
    if (auto wv = ui.getWidgetViews().findByName(virtListWidgetViewName)) {
      if (auto vlv = cast(VirtListWidgetView) wv) {
        Widget vp = vlv.viewport(listRoot);
        if (vp !is null) {
          return vp.components.virtList;
        }
      }
    }
    if (listRoot.getChildren().length > 0 &&
        listRoot.getChildren()[0].getChildren().length > 0) {
      return listRoot.getChildren()[0].getChildren()[0].components.virtList;
    }
    return null;
  }

  void buildVerticalSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(20, 68, 605, 576),
      "1. Vertical Media & File Browser (10,000 Heterogeneous Items)",
      "vListCard"
    );

    WidgetBuilder.make(ui)
      .parent(card)
      .name("vListDesc")
      .rect(RectF(16, 34, 573, 18))
      .text(
        "Single template switching 4 subtrees; oversized rows & live pulse."
      )
      .textColor(hintTextColor)
      .fontSize(12.0f)
      .build();

    buildVerticalButtons(card);

    VirtListBuilder vb;
    vListRoot = vb
      .name("verticalMediaVirtList")
      .modelHandle(fVListHandle)
      .provider(vProvider)
      .event(fEvents.vertChanged)
      .direction(FlexDirection.column)
      .gap(6.0f)
      .defaultItemSize(56.0f)
      .stretchCrossAxis(false)
      .build(ui, card, RectF(16, 100, 573, 404));

    buildVerticalTelemetryBox(card);
  }

  void buildVerticalButtons(Widget card) {
    auto row = WidgetBuilder.make(ui)
      .parent(card)
      .name("vListBtnRow")
      .rect(RectF(16, 58, 573, 36))
      .flexRow()
      .gap(6.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    makeActionBtn(
      row, "vExpandRowBtn", "Expand Row", 92.0f,
      ColorF(0.16f, 0.22f, 0.30f, 1.0f),
      ColorF(0.28f, 0.48f, 0.78f, 1.0f), fEvents.expandRow
    );
    makeActionBtn(
      row, "vInsertAboveBtn", "+ Ins Above", 94.0f,
      ColorF(0.12f, 0.24f, 0.18f, 1.0f),
      ColorF(0.20f, 0.56f, 0.36f, 1.0f), fEvents.insertAbove
    );
    makeActionBtn(
      row, "vInsertHereBtn", "+ Ins Here", 88.0f,
      ColorF(0.14f, 0.24f, 0.22f, 1.0f),
      ColorF(0.22f, 0.58f, 0.50f, 1.0f), fEvents.insertHere
    );
    makeActionBtn(
      row, "vRemoveHereBtn", "- Rem Here", 90.0f,
      ColorF(0.26f, 0.13f, 0.15f, 1.0f),
      ColorF(0.66f, 0.22f, 0.26f, 1.0f), fEvents.removeHere
    );
    makeActionBtn(
      row, "vToggleCountBtn", "10K / 50", 78.0f,
      ColorF(0.22f, 0.18f, 0.12f, 1.0f),
      ColorF(0.58f, 0.42f, 0.18f, 1.0f), fEvents.toggleCount
    );
    makeActionBtn(
      row, "vJump5000Btn", "Jump 5000", 96.0f,
      ColorF(0.20f, 0.16f, 0.28f, 1.0f),
      ColorF(0.40f, 0.32f, 0.68f, 1.0f), fEvents.jump5000
    );
  }

  void buildVerticalTelemetryBox(Widget card) {
    auto box = WidgetBuilder.make(ui)
      .parent(card)
      .name("vTelemetryBox")
      .rect(RectF(16, 512, 573, 50))
      .roundBg(noteBgColor)
      .bgRadius(6.0f)
      .border(noteBorderColor)
      .borderWidth(1.0f)
      .build();

    vTelemetryLabel = WidgetBuilder.make(ui)
      .parent(box)
      .name("vTelemetryLabel")
      .rect(RectF(10, 6, 553, 38))
      .text("Items: 10000 | FirstVis: 0 | VisCount: 0 | Active: 0 | Pooled: 0")
      .textColor(positiveTextColor)
      .fontSize(12.0f)
      .multiline(true)
      .build();
  }

  void buildHorizontalSection() {
    auto card = makeSectionCard(
      ui,
      root,
      RectF(645, 68, 615, 576),
      "2. Horizontal Filmstrip & Timeline (1,200 Variable Clips)",
      "hListCard"
    );

    WidgetBuilder.make(ui)
      .parent(card)
      .name("hListDesc")
      .rect(RectF(16, 34, 583, 18))
      .text(
        "Single template switching keyframe, GOP segment & marker cards."
      )
      .textColor(hintTextColor)
      .fontSize(12.0f)
      .build();

    buildHorizontalButtons(card);

    VirtListBuilder hb;
    hListRoot = hb
      .name("horizontalStripVirtList")
      .modelHandle(fHListHandle)
      .provider(hProvider)
      .event(fEvents.horizChanged)
      .direction(FlexDirection.row)
      .gap(8.0f)
      .defaultItemSize(140.0f)
      .stretchCrossAxis(false)
      .build(ui, card, RectF(16, 100, hViewportDefaultWidth, 244));

    buildHorizontalTelemetryBox(card);
    buildArchitectureNotesBox(card);
  }

  void buildHorizontalButtons(Widget card) {
    auto row = WidgetBuilder.make(ui)
      .parent(card)
      .name("hListBtnRow")
      .rect(RectF(16, 58, 583, 36))
      .flexRow()
      .gap(6.0f)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.center)
      .build();

    makeActionBtn(
      row, "hResizeItemBtn", "Resize Item", 98.0f,
      ColorF(0.16f, 0.22f, 0.30f, 1.0f),
      ColorF(0.28f, 0.48f, 0.78f, 1.0f), fEvents.horizResize
    );
    makeActionBtn(
      row, "hInsertClipBtn", "+ Ins Clip", 86.0f,
      ColorF(0.12f, 0.24f, 0.18f, 1.0f),
      ColorF(0.20f, 0.56f, 0.36f, 1.0f), fEvents.horizInsert
    );
    makeActionBtn(
      row, "hRemoveClipBtn", "- Rem Clip", 88.0f,
      ColorF(0.26f, 0.13f, 0.15f, 1.0f),
      ColorF(0.66f, 0.22f, 0.26f, 1.0f), fEvents.horizRemove
    );
    makeActionBtn(
      row, "hNarrowBtn", "- Narrow", 84.0f,
      ColorF(0.24f, 0.18f, 0.10f, 1.0f),
      ColorF(0.55f, 0.40f, 0.18f, 1.0f), fEvents.horizNarrow
    );
    makeActionBtn(
      row, "hWidenBtn", "+ Widen", 84.0f,
      ColorF(0.18f, 0.14f, 0.26f, 1.0f),
      ColorF(0.35f, 0.30f, 0.55f, 1.0f), fEvents.horizWiden
    );
    makeActionBtn(
      row, "hResetBtn", "Reset", 72.0f,
      ColorF(0.18f, 0.20f, 0.25f, 1.0f),
      ColorF(0.34f, 0.40f, 0.52f, 1.0f), fEvents.horizReset
    );
  }

  void buildHorizontalTelemetryBox(Widget card) {
    auto box = WidgetBuilder.make(ui)
      .parent(card)
      .name("hTelemetryBox")
      .rect(RectF(16, 352, 583, 50))
      .roundBg(noteBgColor)
      .bgRadius(6.0f)
      .border(noteBorderColor)
      .borderWidth(1.0f)
      .build();

    hTelemetryLabel = WidgetBuilder.make(ui)
      .parent(box)
      .name("hTelemetryLabel")
      .rect(RectF(10, 6, 563, 38))
      .text("Items: 1200 | FirstVis: 0 | VisCount: 0 | Active: 0 | Pooled: 0")
      .textColor(highlightTextColor)
      .fontSize(12.0f)
      .multiline(true)
      .build();
  }

  void buildArchitectureNotesBox(Widget card) {
    auto box = WidgetBuilder.make(ui)
      .parent(card)
      .name("virtListNotesBox")
      .rect(RectF(16, 412, 583, 150))
      .roundBg(noteBgColor)
      .bgRadius(6.0f)
      .border(noteBorderColor)
      .borderWidth(1.0f)
      .build();

    WidgetBuilder.make(ui)
      .parent(box)
      .name("virtListNotesTitle")
      .rect(RectF(12, 10, 559, 20))
      .text("VirtList Recycling, Subtree Switching & Oversized Item Flow:")
      .textColor(tintText(ColorF(0.45f, 0.80f, 1.0f, 1.0f)))
      .fontSize(13.0f)
      .build();

    WidgetBuilder.make(ui)
      .parent(box)
      .name("virtListNotesBody")
      .rect(RectF(12, 34, 559, 108))
      .text(
        "- Single reusable widget template per VirtListProvider; " ~
          "updateWidgetAt()\n" ~
          "  toggles child subtree visibility (header / video / image / " ~
          "file).\n" ~
          "- onWidgetRecycled(w) stops video pulse timers & increments " ~
          "AnimsStopped.\n" ~
          "- + Ins Above shifts anchor index so visible rows stay locked in " ~
          "place.\n" ~
          "- Oversized items (> viewport width & height) drive both " ~
          "scrollbars."
      )
      .textColor(hintTextColor)
      .fontSize(12.0f)
      .multiline(true)
      .build();
  }

  void makeActionBtn(
    Widget parent,
    string btnName,
    string caption,
    float width,
    ColorF bgCol,
    ColorF hoverBg,
    EventId actionEvent
  ) {
    // The arguments are the colors of the dark theme.
    const pressBg = ColorF(
      hoverBg.r * 0.6f, hoverBg.g * 0.6f, hoverBg.b * 0.6f, 1.0f
    );
    const border = tintLine(ColorF(
      hoverBg.r + 0.18f, hoverBg.g + 0.18f, hoverBg.b + 0.18f, 1.0f
    ));
    ButtonBuilder b;
    b.name(btnName)
      .text(caption)
      .bg(tintBg(bgCol))
      .border(border, 1.0f)
      .sizing(SizeOptions.fixed(width, 32.0f))
      .hoverColors(tintHoverBg(hoverBg), border)
      .pressedColors(tintPressBg(pressBg), border)
      .activation(ActivationOptions.fromAction(actionEvent))
      .build(ui, parent, RectF(0, 0, width, 32));
  }

  UiSystem ui;
  const VirtListPageEvents fEvents;
  Widget root;
  ModelReader!VirtListPageModel fPageReader;
  ModelHandle!VirtListModel fVListHandle;
  ModelHandle!VirtListModel fHListHandle;
  VerticalMediaProvider vProvider;
  HorizontalStripProvider hProvider;
  Widget vListRoot;
  Widget hListRoot;
  Widget vTelemetryLabel;
  Widget hTelemetryLabel;
}
