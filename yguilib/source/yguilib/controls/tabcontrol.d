/**
 * tabcontrol.d - Reusable model-driven TabControl widget tree, view, and
 * controller.
 */
module yguilib.controls.tabcontrol;

import std.algorithm.comparison : clamp, max, min;
import std.math.algebraic : abs;
import std.typecons : Nullable;
import yguilib.controller : HandleResult;
import yguilib.controls.button : ArrowButtonSpec, buildArrowButton,
  ButtonBuilder;
import yguilib.controls.options : ActivationOptions, ControlOptions,
  SizeOptions;
import yguilib.controls.internal.common : ControlBase, EventChoice,
  decArrowIcon, firstPositive, identityEventMap, incArrowIcon,
  registerWidgetViewPair;
import yguilib.controls.internal.composite_view : ModelHandleBinding,
  ensureViewWidgetRegistered, findBuilderView, findEntry, findOwningView,
  entryField;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId, EventIdMap, EventRegistry;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.events.payload : ViewEventDef;
import yguilib.model : ModelTracker, VersionedModel;
import yguilib.model_store : ModelHandle, ModelReader, ModelSlotId;
import yguilib.render.render_types : PointF, RectF;
import yguilib.style : defaultTabGap, reliefFlat, TabButtonStyle,
  TabControlStyle;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.widget : isEffectivelyEnabled, ViewArguments, Widget,
  WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.input_comp : KeyEvents, PressTrigger;
import yguilib.widgets.state_look_comp : applyRestColors;
import yguilib.widgets.drawing_comp : applyBgAndBorderColors, applyOpenSide,
  applyRelief, OpenSide;
import yguilib.widgets.data_comp : WidgetArrayProvider;
import yguilib.widgets.icon_comp : VectorIcon;
import yguilib.widgets.internal.layout_axis : Axis;
import yguilib.widgets.layout_comp : AlignItems, Dimension, FlexDirection,
  Insets, JustifyContent, Size, SizingMode;
import yguilib.widgets.scroll_comp : ScrollableArea;
import yguilib.widgets.switcher_comp : SwitcherModel;
import yguilib.widgets.system : WidgetSystemHost;
import yguilib.widgets.widget_sync : updateCaption, updateInputEnabled,
  updateVisibility;
import yguilib.widgets.widget_view : findWidgetView, passViewEvent,
  WidgetViewBase, WidgetViewControllerBase;

/// Payload emitted when a tab is selected in `TabControl`.
struct TabIndex {
  size_t index;
}

/// Event set of the tab control (prefix `"yguilib.tabcontrol"`), registered
/// by `registerControlEvents`.
struct TabControlEvents {
  /// Internal press event emitted by individual tab button children before
  /// translation by `TabControlWidgetView`.
  EventId buttonPress;
  /// Internal event emitted when clicking the left scroll button.
  EventId scrollLeft;
  /// Internal event emitted when clicking the right scroll button.
  EventId scrollRight;
  /// Internal event emitted by ScrollableArea on scroll/layout changes.
  EventId scrollChanged;
  /// Internal event of `Ctrl+Tab`: select the next tab.
  EventId nextTab;
  /// Internal event of `Ctrl+Shift+Tab`: select the previous tab.
  EventId prevTab;
  /// Declared event: a tab was selected. `ViewArguments.events` maps it to
  /// the user's event.
  ViewEventDef!TabIndex switched;
}

/// Registered name of TabControlWidgetView in UiRegistry.
enum tabControlWidgetViewName = "TabControlWidgetView";

/// Registered name of TabControlWidgetViewController in UiRegistry.
enum tabControlWidgetViewControllerName = "TabControlWidgetViewController";

/// `ViewArguments.models` name of the `TabsModel`.
enum tabControlTabsParam = "tabs";

/// `ViewArguments.models` name of the optional linked `SwitcherModel`.
enum tabControlSwitcherParam = "switcher";

/// Versioned model holding tab button captions and the currently active tab.
final class TabsModel : VersionedModel {
  string[] tabNames;
  size_t activeTab = 0;

  /// Constructs TabsModel with initial tab captions (`names` allowed to be
  /// null/empty) and active index.
  this(string[] names, size_t initialActiveTab) {
    this.tabNames = names.dup;
    this.activeTab = initialActiveTab;
  }
}

/**
 * WidgetArrayProvider creating and updating styled tab buttons synchronized
 * with a TabsModel.
 */
final class TabButtonsProvider : WidgetArrayProvider {
  this(
    UiSystem ui,
    const(TabsModel) model,
    in TabControlStyle style
  ) {
    assert(ui !is null, "ui must not be null");
    assert(model !is null, "model must not be null");
    this.ui = ui;
    this.model = model;
    this.style = style;
  }

  invariant {
    assert(model !is null);
    assert(ui !is null);
  }

  /// Sets the direction of the tab strip (default `row`).
  TabButtonsProvider withDirection(FlexDirection dir) {
    direction = dir;
    return this;
  }

  override void addWidget(Widget parent) {
    assert(parent !is null, "parent must not be null");
    const TabButtonStyle bs = style.button;
    const bool useAutoWidth = bs.autoWidth && direction == FlexDirection.row;
    SizeOptions sz = useAutoWidth
      ? SizeOptions().withAutoWidth().withFixedHeight(bs.height)
      : SizeOptions.fixed(bs.width, bs.height);
    if (useAutoWidth && bs.minWidth > 0.0f) {
      sz = sz.withMinWidth(bs.minWidth);
    }
    const float initW = useAutoWidth ? bs.minWidth : bs.width;
    ButtonBuilder b;
    b.name("tabButton")
      .text("")
      .sizing(sz)
      .radius(bs.cornerRadius)
      .fontSize(bs.fontSize)
      .padding(bs.padding.top, bs.padding.left)
      .style(bs.pressStyleWith(bs.inactive))
      .border(bs.inactive.border, bs.borderWidth)
      .disabledColors(style.disabled)
      .options(ControlOptions().withCaptionTooltip())
      .trigger(PressTrigger.press)
      .activation(ActivationOptions.fromAction(
        ui.getEvents().set!TabControlEvents().buttonPress))
      .build(ui, parent, RectF(0, 0, initW, bs.height));
  }

  override void updateWidgetAt(Widget w, size_t index) {
    import std.format : format;

    assert(w !is null, "w must not be null");
    assert(index < model.tabNames.length, "tab index out of bounds");

    const bool isActive = (index == model.activeTab);
    if (!hasIndexedTabName(w.name, index)) {
      w.name = format("tabButton_%d", index);
    }
    updateCaption(w, model.tabNames[index]);
    if (style.joined) {
      applyJoinedShape(w, isActive);
    }
    applyRestColors(
      w,
      isActive ? style.button.active : style.button.inactive
    );
  }

private:
  /**
   * Shapes a tab of a joined strip. The active one covers the baseline and has
   * no pressed colours, which would show a seam. An inactive one is shorter:
   * its margins leave the baseline free and fill up the strip, and its padding
   * is smaller by them, so that the caption keeps its place and room.
   */
  void applyJoinedShape(Widget w, bool isActive) {
    const bool isRow = direction == FlexDirection.row;
    auto look = w.components.stateLook;
    look.style.pressed = isActive
      ? style.button.active : style.button.press.pressed;
    look.style.relief = isActive
      ? reliefFlat : style.button.press.relief;
    look.style.pressedRelief = isActive
      ? reliefFlat : style.button.press.pressedRelief;
    look.style.disabledRelief = isActive
      ? reliefFlat : style.button.press.disabledRelief;
    if (look.getPressProgress() == 0.0f && isEffectivelyEnabled(w)) {
      applyRelief(w, look.restRelief(true));
    }
    applyOpenSide(w, isRow ? OpenSide.bottom : OpenSide.right);

    const float outer = isActive ? 0.0f : style.inactiveInset;
    const float inner = isActive ? 0.0f : style.button.borderWidth;
    const Insets margin = isRow
      ? Insets(outer, 0.0f, inner, 0.0f)
      : Insets(0.0f, inner, 0.0f, outer);
    const float cross = isRow ? style.button.height : style.button.width;
    const dim = Dimension(cross - outer - inner, SizingMode.fixed);
    Size size = w.ensureSize();
    const Dimension oldDim = isRow ? size.height : size.width;
    const float padV = style.button.padding.top;
    const float padH = style.button.padding.left;
    const Insets padding = Insets(
      max(0.0f, padV - margin.top), max(0.0f, padH - margin.right),
      max(0.0f, padV - margin.bottom), max(0.0f, padH - margin.left)
    );
    if (size.margin == margin && size.padding == padding && oldDim == dim) {
      return;
    }
    size.margin = margin;
    size.padding = padding;
    if (isRow) {
      size.height = dim;
    } else {
      size.width = dim;
    }
    w.update(WidgetUpdateScope.layout);
  }

  static bool hasIndexedTabName(string name, size_t index) {
    enum prefix = "tabButton_";
    if (name.length <= prefix.length || name[0 .. prefix.length] != prefix) {
      return false;
    }
    size_t parsed = 0;
    foreach (char c; name[prefix.length .. $]) {
      if (c < '0' || c > '9') {
        return false;
      }
      parsed = parsed * 10 + cast(size_t) (c - '0');
    }
    return parsed == index;
  }

  UiSystem ui;
  const TabsModel model;
  TabControlStyle style;
  FlexDirection direction = FlexDirection.row;
}

/// Parameters for registering a constructed TabControl with
/// `TabControlWidgetView`. Part widgets may be null in minimal configurations.
struct TabControlRegistration {
  Widget leftBtn = null;
  Widget scrollViewport = null;
  Widget tabsContainer = null;
  Widget rightBtn = null;
  TabControlStyle style;
  FlexDirection direction = FlexDirection.row;
  /// Internal button-press event id translated by `TabControlWidgetView`.
  EventId pressEvent;
  /// Keys cycling this `TabControl` (null = none). The view disables them
  /// while there is no other tab to switch to.
  KeyEvents keys = null;

  /// Sets the left/decrement scroll button.
  ref TabControlRegistration withLeftButton(Widget btn) return {
    leftBtn = btn;
    return this;
  }

  /// Sets the scroll viewport widget.
  ref TabControlRegistration withScrollViewport(Widget vp) return {
    scrollViewport = vp;
    return this;
  }

  /// Sets the tabs container widget.
  ref TabControlRegistration withTabsContainer(Widget tc) return {
    tabsContainer = tc;
    return this;
  }

  /// Sets the right/increment scroll button.
  ref TabControlRegistration withRightButton(Widget btn) return {
    rightBtn = btn;
    return this;
  }

  /// Sets the control style.
  ref TabControlRegistration withStyle(in TabControlStyle s) return {
    style = s;
    return this;
  }

  /// Sets the flex layout direction.
  ref TabControlRegistration withDirection(FlexDirection dir) return {
    direction = dir;
    return this;
  }

  /// Sets the internal tab button press event id.
  ref TabControlRegistration withPressEvent(EventId id) return {
    pressEvent = id;
    return this;
  }

  /// Sets the keys cycling the tabs (may be null).
  ref TabControlRegistration withKeys(KeyEvents k) return {
    keys = k;
    return this;
  }
}

/// Internal bookkeeping entry tracking composite TabControl parts.
private final class TabControlEntry {
  ModelHandle!TabsModel handle;
  ModelReader!TabsModel reader;
  /// Watches the same model for the controller, which syncs the switcher.
  ModelReader!TabsModel switcherSource;
  Nullable!(ModelHandle!SwitcherModel) switcherHandle;
  Widget leftBtn;
  Widget scrollViewport;
  Widget tabsContainer;
  Widget rightBtn;
  TabControlStyle style;
  FlexDirection direction;
  EventId pressEvent;
  KeyEvents keys;
  float lastViewportMain = -1.0f;
  PointF lastContentSize = PointF(0.0f, 0.0f);
  PointF lastViewportSize = PointF(0.0f, 0.0f);
  bool viewDirty = false;
  /// Last `activeTab` observed from the model, used to detect changes.
  size_t lastActiveTab = size_t.max;
  /// True when the active tab must be scrolled into view as soon as tab
  /// button rects and viewport metrics are available.
  bool revealPending = false;
  /// True when the last reported viewport size is final, so that a reveal
  /// may use it.
  bool layoutSettled = false;

  this(ModelHandle!TabsModel handle) {
    this.handle = handle;
    this.reader = handle.reader();
    this.switcherSource = handle.reader();
  }

  void syncView() {
    if (reader.changed()) {
      TabControlWidgetView.syncTabsCount(this);
      const size_t active = reader.get().activeTab;
      if (active != lastActiveTab) {
        lastActiveTab = active;
        revealPending = true;
      }
      if (revealPending && layoutSettled) {
        TabControlWidgetView.revealActiveTabForEntry(this);
      }
    }
    viewDirty = false;
  }
}

/**
 * WidgetView managing registered TabControl root widgets, translating child
 * button press events to carry the clicked tab index in
 * `sourceEvent.view.payload` with `TabIndex(i)`, driving scroll navigation
 * buttons, and
 * synchronizing `WidgetArrayComponent` when bound `TabsModel` changes.
 */
final class TabControlWidgetView : WidgetViewBase {
  /**
   * Registers a fully constructed TabControl with its arrow buttons and
   * viewport containers. `viewWidget` must be built with its
   * `ViewArguments`: the model `tabControlTabsParam` and, optionally,
   * `tabControlSwitcherParam`.
   */
  void registerTabControl(Widget viewWidget, TabControlRegistration reg) {
    assert(viewWidget !is null, "viewWidget must not be null");
    ViewArguments args = viewWidget.components.viewArgs;
    assert(args !is null, "a tab control needs ViewArguments");
    assert(tabControlTabsParam in args.models, "missing tabs model");
    auto model = cast(TabsModel) args.models[tabControlTabsParam];
    assert(model !is null, "model argument is not a TabsModel");
    ensureViewWidgetRegistered(this, viewWidget);
    auto entry = new TabControlEntry(ModelHandle!TabsModel(model));
    entry.leftBtn = reg.leftBtn;
    entry.scrollViewport = reg.scrollViewport;
    entry.tabsContainer = reg.tabsContainer;
    entry.rightBtn = reg.rightBtn;
    entry.style = reg.style;
    entry.direction = reg.direction;
    entry.pressEvent = reg.pressEvent;
    entry.keys = reg.keys;
    if (auto arg = tabControlSwitcherParam in args.models) {
      auto switcher = cast(SwitcherModel) *arg;
      assert(switcher !is null, "model argument is not a SwitcherModel");
      entry.switcherHandle = ModelHandle!SwitcherModel(switcher);
    }
    entry.reader.changed();
    entry.switcherSource.changed();
    entry.lastActiveTab = entry.handle.get().activeTab;
    entry.revealPending = true;
    tabEntries[viewWidget] = entry;
    syncTabsCount(entry);
    syncLinkedSwitcher(entry);
    if (fUi !is null) {
      if (auto store = fUi.getModelStore()) {
        const ModelSlotId slot = entry.handle.getSlotId();
        if (!slot.isNull) {
          store.watchWidgetView(slot, viewWidget, &entry.syncView);
          if (!entry.switcherHandle.isNull && fController !is null) {
            store.watchController(slot, fController);
          }
        }
      }
    }
  }

  override void unregisterViewWidget(Widget viewWidget) {
    ModelSlotId tabsSlot;
    if (auto entry = findEntry(tabEntries, viewWidget)) {
      tabsSlot = entry.handle.getSlotId();
    }
    tabEntries.remove(viewWidget);
    if (fUi !is null && fController !is null && !tabsSlot.isNull) {
      if (auto store = fUi.getModelStore()) {
        if (store.isAlive(tabsSlot) && !hasSwitcherWatchFor(tabsSlot)) {
          store.unwatchController(tabsSlot, fController);
        }
      }
    }
    super.unregisterViewWidget(viewWidget);
  }

  /// Returns the left/decrement scroll button for `viewWidget`, or null.
  Widget leftButton(Widget viewWidget) {
    return entryField!"leftBtn"(tabEntries, viewWidget);
  }

  /// Returns the right/increment scroll button for `viewWidget`, or null.
  Widget rightButton(Widget viewWidget) {
    return entryField!"rightBtn"(tabEntries, viewWidget);
  }

  /// Returns the scroll viewport widget for `viewWidget`, or null.
  Widget scrollViewport(Widget viewWidget) {
    return entryField!"scrollViewport"(tabEntries, viewWidget);
  }

  /// Returns the tabs container widget for `viewWidget`, or null.
  Widget tabsContainer(Widget viewWidget) {
    return entryField!"tabsContainer"(tabEntries, viewWidget);
  }

  /// Returns the number of tabs in the model bound to `viewWidget`, or 0.
  size_t tabsCount(Widget viewWidget) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(tabEntries, viewWidget);
    return (entry !is null) ? entry.handle.get().tabNames.length : 0;
  }

  /**
   * Translates a child tab button's internal press event for `viewWidget` and
   * puts the clicked button's tab index into `sourceEvent.view.payload` as
   * `TabIndex`.
   */
  override void translateEventForViewWidget(
    ref AppEvent sourceEvent,
    Widget viewWidget
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    if (isTabPress(sourceEvent, viewWidget)) {
      bool found = false;
      size_t tabIndex = 0;
      const Widget clickedBtn = sourceEvent.getView().widget;
      auto entry = findEntry(tabEntries, viewWidget);
      Widget container = (entry !is null && entry.tabsContainer !is null)
        ? entry.tabsContainer
        : viewWidget;

      foreach (i, child; container.getChildren()) {
        if (child is clickedBtn) {
          tabIndex = i;
          found = true;
          break;
        }
      }

      if (!found) {
        return;
      }
      super.translateEventForViewWidget(sourceEvent, viewWidget);
      sourceEvent.getView().payload.set(TabIndex(tabIndex));
      return;
    }

    super.translateEventForViewWidget(sourceEvent, viewWidget);
  }

  /**
   * Updates `activeTab` in the model bound to `viewWidget`.
   * Returns true if the active tab changed.
   */
  bool selectTab(Widget viewWidget, size_t tabIndex) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(tabEntries, viewWidget);
    if (entry is null) {
      return false;
    }
    if (tabIndex >= entry.handle.get().tabNames.length) {
      return false;
    }
    if (entry.handle.get().activeTab == tabIndex) {
      return false;
    }

    auto m = entry.handle.edit();
    m.activeTab = tabIndex;
    entry.handle.commit(m);
    syncLinkedSwitcher(entry);
    entry.viewDirty = true;
    return true;
  }

  /**
   * Advances (`step >= 0`) or rewinds (`step < 0`) `activeTab` of `viewWidget`
   * with wrap-around. Returns the new active tab index when changed, else null.
   */
  Nullable!size_t cycleTab(Widget viewWidget, int step) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(tabEntries, viewWidget);
    if (entry is null) {
      return Nullable!size_t.init;
    }
    const size_t count = entry.handle.get().tabNames.length;
    if (count <= 1) {
      return Nullable!size_t.init;
    }
    const size_t cur = entry.handle.get().activeTab % count;
    const size_t nextIdx = (step < 0)
      ? (cur + count - 1) % count
      : (cur + 1) % count;
    if (!selectTab(viewWidget, nextIdx)) {
      return Nullable!size_t.init;
    }
    return Nullable!size_t(nextIdx);
  }

  /**
   * Jumps the viewport scroll offset to the next tab button origin,
   * clamped to maxScroll.
   */
  bool scrollNext(Widget viewWidget) {
    return scrollStep(viewWidget, 1);
  }

  /**
   * Jumps the viewport scroll offset to the previous tab button origin,
   * clamped to 0.
   */
  bool scrollPrev(Widget viewWidget) {
    return scrollStep(viewWidget, -1);
  }

  /**
   * Handles layout feedback from ScrollableArea: auto-hides arrow buttons
   * when tabs fit, enables/disables arrows based on scroll bounds, snaps
   * the scroll offset to the nearest tab left edge on viewport resize, and
   * completes a pending scroll of the active tab into view.
   */
  bool handleScrollChanged(
    Widget viewWidget,
    in ScrollableArea.AppEventViewValue val
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(tabEntries, viewWidget);
    if (entry is null || entry.scrollViewport is null ||
        entry.tabsContainer is null) {
      return false;
    }
    const Axis ax = Axis.of(entry.direction);
    const float contentMain = ax.mainCoord(val.contentSize);
    const float viewportMain = ax.mainCoord(val.viewportSize);

    entry.lastContentSize = val.contentSize;
    entry.lastViewportSize = val.viewportSize;

    const float fullAvailable = calcFullAvailableMain(
      viewWidget,
      viewportMain,
      entry,
      ax
    );

    if (contentMain <= fullAvailable + 0.5f) {
      applyFittingScrollState(entry, viewportMain);
      entry.layoutSettled = true;
      if (entry.revealPending && activeTabSpan(entry).valid) {
        // Every tab is visible while the content fits.
        entry.revealPending = false;
      }
      return true;
    }

    applyOverflowScrollState(entry, ax, val, contentMain, viewportMain);
    return true;
  }

  /**
   * Scrolls the viewport of `viewWidget` so that the active tab button is
   * fully visible. Returns true if the scroll offset changed.
   */
  bool revealActiveTab(Widget viewWidget) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(tabEntries, viewWidget);
    return (entry !is null) && revealActiveTabForEntry(entry);
  }

  override void update() {
    foreach (entry; tabEntries) {
      entry.syncView();
    }
  }

package(yguilib):
  UiSystem fUi;
  TabControlWidgetViewController fController;

private:
  enum OriginSearchMode {
    next,
    prev,
    nearest,
  }

  struct ScrollMetrics {
    float currentOffset;
    float contentMain;
    float viewportMain;
    float maxScroll;
  }

  /// Main-axis position and size of the active tab button.
  struct TabSpan {
    bool valid;
    float pos;
    float size;
  }

  TabControlEntry[Widget] tabEntries;

  bool hasSwitcherWatchFor(ModelSlotId slot) {
    foreach (e; tabEntries) {
      if (!e.switcherHandle.isNull && e.handle.getSlotId() == slot) {
        return true;
      }
    }
    return false;
  }

  /// Sends the declared tab-switch event of the TabControl `root`.
  static void passTabSwitched(
    WidgetSystemHost host,
    EventId switched,
    Widget root,
    size_t index
  ) {
    passViewEvent(
      host, root,
      ViewAppEventBuilder(switched)
        .widget(root)
        .viewWidget(root)
        .payload(TabIndex(index))
        .build()
    );
  }

  bool scrollStep(Widget viewWidget, int dir) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(tabEntries, viewWidget);
    if (entry is null || entry.scrollViewport is null ||
        entry.tabsContainer is null) {
      return false;
    }
    auto sa = entry.scrollViewport.components.scrollableArea;
    if (sa is null) {
      return false;
    }

    const ScrollMetrics sm = scrollMetrics(entry);
    const bool forward = (dir >= 0);
    if (forward ? (sm.currentOffset >= sm.maxScroll - 0.5f)
                : (sm.currentOffset <= 0.5f)) {
      return false;
    }

    const Axis ax = Axis.of(entry.direction);
    const OriginSearchMode mode = forward
      ? OriginSearchMode.next
      : OriginSearchMode.prev;
    const float targetOrigin = findOrigin(
      entry.tabsContainer,
      ax,
      sm.currentOffset,
      sm.maxScroll,
      mode
    );

    updateScrollOffset(
      entry.scrollViewport,
      ax.withMainCoord(sa.offset, targetOrigin)
    );
    updateArrowButtonStates(entry, targetOrigin, sm.maxScroll);
    // Explicit user scrolling wins over a not yet completed reveal.
    entry.revealPending = false;
    entry.viewDirty = true;
    return true;
  }

  /**
   * Returns the active tab button span within the tabs container, or an
   * invalid span while the buttons are not created or laid out yet.
   */
  static TabSpan activeTabSpan(TabControlEntry entry) {
    if (entry.tabsContainer is null) {
      return TabSpan.init;
    }
    const size_t idx = entry.handle.get().activeTab;
    auto children = entry.tabsContainer.getChildren();
    if (children.length != entry.handle.get().tabNames.length ||
        idx >= children.length) {
      return TabSpan.init;
    }
    Widget tab = children[idx];
    const Axis ax = Axis.of(entry.direction);
    const float size = ax.mainSize(tab.rect);
    if (!tab.visible || size <= 0.0f) {
      return TabSpan.init;
    }
    return TabSpan(true, ax.mainPos(tab.rect), size);
  }

  /**
   * Scrolls so the active tab is fully visible, keeping the viewport start
   * aligned to a tab origin like arrow navigation does. Clears
   * `revealPending` once tab and viewport metrics are available.
   */
  static bool revealActiveTabForEntry(TabControlEntry entry) {
    if (entry.scrollViewport is null || entry.tabsContainer is null) {
      return false;
    }
    auto sa = entry.scrollViewport.components.scrollableArea;
    if (sa is null) {
      return false;
    }
    const TabSpan span = activeTabSpan(entry);
    const ScrollMetrics sm = scrollMetrics(entry);
    if (!span.valid || sm.viewportMain <= 0.0f) {
      return false;
    }
    entry.revealPending = false;

    const Axis ax = Axis.of(entry.direction);
    const float target = calcRevealOffset(entry.tabsContainer, ax, span, sm);
    if (abs(target - sm.currentOffset) <= 0.5f) {
      return false;
    }
    updateScrollOffset(
      entry.scrollViewport,
      ax.withMainCoord(sa.offset, target)
    );
    updateArrowButtonStates(entry, target, sm.maxScroll);
    entry.viewDirty = true;
    return true;
  }

  /// Computes the scroll offset that makes `span` fully visible with the
  /// smallest movement, snapped to a tab origin when scrolling forward.
  static float calcRevealOffset(
    Widget tabsContainer,
    Axis ax,
    in TabSpan span,
    in ScrollMetrics sm
  ) {
    if (span.pos < sm.currentOffset - 0.5f) {
      return clamp(span.pos, 0.0f, sm.maxScroll);
    }
    const float spanEnd = span.pos + span.size;
    if (spanEnd <= sm.currentOffset + sm.viewportMain + 0.5f) {
      return sm.currentOffset;
    }
    const float minOffset = spanEnd - sm.viewportMain;
    const float snapped = findOrigin(
      tabsContainer,
      ax,
      minOffset - 1.0f,
      sm.maxScroll,
      OriginSearchMode.next
    );
    // A tab wider than the viewport shows its start edge.
    return clamp(min(snapped, span.pos), 0.0f, sm.maxScroll);
  }

  static bool syncTabsCount(TabControlEntry entry) {
    assert(entry !is null, "entry must not be null");
    if (entry.keys !is null) {
      entry.keys.isActive = entry.handle.get().tabNames.length > 1;
    }
    if (
      entry.tabsContainer is null ||
      entry.tabsContainer.components.widgetArray is null
    ) {
      return false;
    }
    auto wa = entry.tabsContainer.components.widgetArray;
    wa.itemsCount = entry.handle.get().tabNames.length;
    wa.modelChanged = true;
    entry.tabsContainer.update(WidgetUpdateScope.layout);
    return true;
  }

  /// Selects the active tab in the linked switcher model. Not for `update()`:
  /// the switcher is shared with the app. Returns true if it changed.
  static bool syncLinkedSwitcher(TabControlEntry entry) {
    assert(entry !is null, "entry must not be null");
    if (entry.switcherHandle.isNull) {
      return false;
    }
    const size_t activeTab = entry.handle.get().activeTab;
    auto swHandle = entry.switcherHandle.get;
    const auto sm = swHandle.get();
    if (!sm.selectNone && sm.activeName.length == 0 &&
        sm.activeIndex == activeTab) {
      return false;
    }
    auto edit = swHandle.edit();
    edit.selectIndex(activeTab);
    swHandle.commit(edit);
    return true;
  }

  /// True when `ev` is an internal tab button press for `viewWidget`.
  bool isTabPress(in AppEvent ev, Widget viewWidget) {
    auto entry = findEntry(tabEntries, viewWidget);
    auto view = viewWidget.components.view;
    if (entry is null || view is null) {
      return false;
    }
    const target = view.renameIds.lookup(ev.getView().id);
    if (target is null) {
      return false;
    }
    if (!entry.pressEvent.isNull) {
      return *target == entry.pressEvent;
    }
    const Widget clickedBtn = ev.getView().widget;
    if (clickedBtn is null) {
      return false;
    }
    Widget container = (entry.tabsContainer !is null)
      ? entry.tabsContainer
      : viewWidget;
    foreach (child; container.getChildren()) {
      if (child is clickedBtn) {
        return true;
      }
    }
    return false;
  }

  static float findOrigin(
    Widget tabsContainer,
    Axis axis,
    float currentOffset,
    float maxScroll,
    OriginSearchMode mode
  ) {
    float best = (mode == OriginSearchMode.next) ? maxScroll : 0.0f;
    float minDiff = float.infinity;
    bool found = false;

    foreach (child; tabsContainer.getChildren()) {
      if (!child.visible) {
        continue;
      }
      const float orig = axis.mainPos(child.rect);
      final switch (mode) {
      case OriginSearchMode.next:
        if (orig > currentOffset + 0.5f && (!found || orig < best)) {
          best = orig;
          found = true;
        }
        break;
      case OriginSearchMode.prev:
        if (orig < currentOffset - 0.5f && (!found || orig > best)) {
          best = orig;
          found = true;
        }
        break;
      case OriginSearchMode.nearest:
        const float diff = abs(orig - currentOffset);
        if (diff < minDiff) {
          minDiff = diff;
          best = orig;
        }
        break;
      }
    }

    if (best > maxScroll) {
      best = maxScroll;
    }
    if (best < 0.0f) {
      best = 0.0f;
    }
    return best;
  }

  static void applyOverflowScrollState(
    TabControlEntry entry,
    Axis ax,
    in ScrollableArea.AppEventViewValue val,
    float contentMain,
    float viewportMain
  ) {
    const bool arrowsAppeared =
      entry.leftBtn !is null && !entry.leftBtn.visible;
    showArrows(entry, true);
    const float maxScroll = max(0.0f, contentMain - viewportMain);
    const float currentOffset = snapOnResize(
      entry,
      ax,
      val.offset,
      viewportMain,
      maxScroll
    );

    entry.lastViewportMain = viewportMain;
    updateArrowButtonStates(entry, currentOffset, maxScroll);

    entry.layoutSettled = !arrowsAppeared;
    if (arrowsAppeared) {
      // Showing the arrows shrinks the viewport on the next layout pass;
      // defer the reveal until that pass reports the final viewport size.
      entry.revealPending = true;
    } else if (entry.revealPending) {
      revealActiveTabForEntry(entry);
    }
  }

  static void applyFittingScrollState(
    TabControlEntry entry,
    float viewportMain
  ) {
    showArrows(entry, false);
    updateScrollOffset(entry.scrollViewport, PointF(0.0f, 0.0f));
    entry.lastViewportMain = viewportMain;
  }

  static void showArrows(TabControlEntry entry, bool visible) {
    updateVisibility(entry.leftBtn, visible);
    updateVisibility(entry.rightBtn, visible);
  }

  static float snapOnResize(
    TabControlEntry entry,
    Axis ax,
    PointF scrollOffset,
    float viewportMain,
    float maxScroll
  ) {
    float currentOffset = ax.mainCoord(scrollOffset);
    const float otherOffset = ax.crossCoord(scrollOffset);
    const bool isResize = (
      entry.lastViewportMain > 0.0f &&
      abs(viewportMain - entry.lastViewportMain) > 0.5f
    );
    if (!isResize) {
      return currentOffset;
    }

    const float nearestOrigin = findOrigin(
      entry.tabsContainer,
      ax,
      currentOffset,
      maxScroll,
      OriginSearchMode.nearest
    );
    if (abs(nearestOrigin - currentOffset) > 0.5f) {
      currentOffset = nearestOrigin;
      updateScrollOffset(
        entry.scrollViewport,
        ax.makePoint(currentOffset, otherOffset)
      );
    }
    return currentOffset;
  }

  static ScrollMetrics scrollMetrics(TabControlEntry entry) {
    auto sa = entry.scrollViewport.components.scrollableArea;
    const Axis ax = Axis.of(entry.direction);
    const float currentOffset = (sa !is null) ? ax.mainCoord(sa.offset) : 0.0f;

    const float contentMain = firstPositive(
      (sa !is null) ? ax.mainCoord(sa.getContentSize()) : 0.0f,
      ax.mainCoord(entry.lastContentSize),
      (entry.tabsContainer !is null)
        ? ax.mainSize(entry.tabsContainer.rect)
        : 0.0f
    );
    const float viewportMain = firstPositive(
      (sa !is null) ? ax.mainCoord(sa.getViewportSize()) : 0.0f,
      ax.mainCoord(entry.lastViewportSize),
      (entry.scrollViewport !is null)
        ? ax.mainSize(entry.scrollViewport.rect)
        : 0.0f
    );
    const float maxScroll = max(0.0f, contentMain - viewportMain);
    return ScrollMetrics(currentOffset, contentMain, viewportMain, maxScroll);
  }

  static float calcFullAvailableMain(
    Widget viewWidget,
    float viewportMain,
    TabControlEntry entry,
    Axis ax
  ) {
    const float caMain = ax.mainSize(viewWidget.getContentArea());
    if (caMain > 0.0f) {
      return caMain;
    }
    float full = viewportMain;
    if (entry.leftBtn !is null && entry.leftBtn.visible) {
      full += ax.mainSize(entry.leftBtn.rect) + entry.style.arrowGap;
    }
    if (entry.rightBtn !is null && entry.rightBtn.visible) {
      full += ax.mainSize(entry.rightBtn.rect) + entry.style.arrowGap;
    }
    return full;
  }

  static void updateArrowButtonStates(
    TabControlEntry entry,
    float currentOffset,
    float maxScroll
  ) {
    const bool canScrollLeft = (currentOffset > 0.5f);
    const bool canScrollRight = (currentOffset < maxScroll - 0.5f);
    // StateLookSystem applies normal/disabled colours in postLayout.
    updateInputEnabled(entry.leftBtn, canScrollLeft);
    updateInputEnabled(entry.rightBtn, canScrollRight);
  }

  static void updateScrollOffset(Widget viewport, PointF offset) {
    if (viewport is null || viewport.components.scrollableArea is null) {
      return;
    }
    if (viewport.components.scrollableArea.offset != offset) {
      viewport.components.scrollableArea.offset = offset;
      viewport.update(WidgetUpdateScope.layout);
    }
  }
}

/**
 * WidgetViewController reacting to translated TabControl view events, updating
 * active tab and driving scroll actions.
 */
final class TabControlWidgetViewController : WidgetViewControllerBase {
  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    super(uiSystem);
    fEvents = getUiSystem().getEvents().set!TabControlEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view || ev.getView().viewWidget is null) {
      return super.handleEvent(ev);
    }

    auto tcv =
      findOwningView!TabControlWidgetView(views, ev.getView().viewWidget);
    if (tcv is null) {
      return super.handleEvent(ev);
    }

    const id = ev.getView().id;
    if (id == fEvents.scrollLeft) {
      tcv.scrollPrev(ev.getView().viewWidget);
      return HandleResult.consumed();
    }
    if (id == fEvents.scrollRight) {
      tcv.scrollNext(ev.getView().viewWidget);
      return HandleResult.consumed();
    }
    if (id == fEvents.scrollChanged) {
      const val = ev.getView().payload.get!(ScrollableArea.AppEventViewValue)();
      tcv.handleScrollChanged(ev.getView().viewWidget, val);
      return HandleResult.consumed();
    }
    if (id == fEvents.nextTab || id == fEvents.prevTab) {
      Widget root = ev.getView().viewWidget;
      const int step = id == fEvents.nextTab ? 1 : -1;
      const auto tabIdx = tcv.cycleTab(root, step);
      if (!tabIdx.isNull) {
        TabControlWidgetView.passTabSwitched(
          getUiSystem(), fEvents.switched.id, root, tabIdx.get()
        );
      }
      return HandleResult.consumed();
    }
    if (id == fEvents.buttonPress) {
      const size_t tabIdx = ev.getView().payload.get!TabIndex().index;
      Widget root = ev.getView().viewWidget;
      if (tabIdx < tcv.tabsCount(root)) {
        tcv.selectTab(root, tabIdx);
        TabControlWidgetView.passTabSwitched(
          getUiSystem(), fEvents.switched.id, root, tabIdx
        );
      }
      return HandleResult.consumed();
    }

    return super.handleEvent(ev);
  }

  /// Selects the active tab of changed `TabsModel`s in their linked
  /// switchers.
  override void onModelsChanged() {
    foreach (v; views) {
      auto tcv = cast(TabControlWidgetView) v;
      if (tcv is null) {
        continue;
      }
      foreach (entry; tcv.tabEntries) {
        if (entry.switcherSource.changed() &&
            TabControlWidgetView.syncLinkedSwitcher(entry)) {
          entry.viewDirty = true;
        }
      }
    }
  }

private:
  TabControlEvents fEvents;
}

/**
 * Fluent builder constructing a TabControl widget tree and wiring it to
 * `TabControlWidgetView` via `UiRegistry`.
 */
struct TabControlBuilder {
  /// Sets the root widget name (null or empty for default `"tabControl"`).
  ref TabControlBuilder name(string controlName) return {
    fBase.setName(controlName);
    return this;
  }

  /// Replaces the sizing options; unset axes keep the default: the cross axis
  /// fits the buttons, the main axis follows the build rect.
  ref TabControlBuilder sizing(SizeOptions opts) return {
    fBase.setSizing(opts);
    return this;
  }

  /// Binds an explicit `TabsModel`.
  ref TabControlBuilder model(TabsModel m) return {
    fTabs.setModel(m);
    return this;
  }

  /// Binds a `ModelHandle!TabsModel`.
  ref TabControlBuilder modelHandle(ModelHandle!TabsModel h) return {
    fTabs.setHandle(h);
    return this;
  }

  /// Binds an existing `ModelTracker!TabsModel`.
  ref TabControlBuilder modelTracker(
    ref ModelTracker!TabsModel tracker
  ) return {
    fTabs.setTracker(tracker);
    return this;
  }

  /// Binds an optional `SwitcherModel` handle kept in sync with `activeTab`.
  ref TabControlBuilder switcherHandle(ModelHandle!SwitcherModel h) return {
    fSwitcher.setHandle(h);
    return this;
  }

  /// Binds an optional `SwitcherModel` tracker kept in sync with `activeTab`.
  ref TabControlBuilder switcherTracker(
    ref ModelTracker!SwitcherModel tracker
  ) return {
    fSwitcher.setTracker(tracker);
    return this;
  }

  /// Sets the registry used to look up `TabControlWidgetView` (allowed to be
  /// null, defaulting to the `UiSystem` passed to `build`).
  ref TabControlBuilder registry(UiRegistry reg) return {
    fRegistry = reg;
    return this;
  }

  /// Sets the public tab switch event (default `TabControlEvents.switched`);
  /// null suppresses public event emission while still switching tabs.
  ref TabControlBuilder event(EventId id) return {
    fEvent.setId(id);
    return this;
  }

  /// Enables or disables `Ctrl+Tab` / `Ctrl+Shift+Tab` tab cycling (default
  /// `false`).
  ref TabControlBuilder ctrlTabSwitch(bool enabled) return {
    fCtrlTabSwitch = enabled;
    return this;
  }

  /// Sets the focus-affinity scope widget for `Ctrl+Tab` (may be null;
  /// defaults to the built `TabControl` root).
  ref TabControlBuilder keyScope(Widget scopeWidget) return {
    fKeyScope = scopeWidget;
    return this;
  }

  ref TabControlBuilder direction(FlexDirection dir) return {
    flexDir = dir;
    return this;
  }

  ref TabControlBuilder gap(float g) return {
    flexGap = g;
    return this;
  }

  ref TabControlBuilder justify(JustifyContent j) return {
    flexJustify = j;
    return this;
  }

  ref TabControlBuilder alignItems(AlignItems a) return {
    flexAlign = a;
    return this;
  }

  ref TabControlBuilder buttonSize(float width, float height) return {
    btnStyle.button.width = width;
    btnStyle.button.height = height;
    btnStyle.button.autoWidth = false;
    return this;
  }

  /// Sizes horizontal tab buttons to their captions (at least `minWidth`,
  /// 0 for no minimum) with fixed `height`.
  ref TabControlBuilder buttonAutoWidth(float minWidth, float height) return {
    btnStyle.button.autoWidth = true;
    btnStyle.button.minWidth = minWidth;
    btnStyle.button.height = height;
    return this;
  }

  ref TabControlBuilder style(in TabControlStyle s) return {
    btnStyle = s;
    return this;
  }

  /**
   * Builds the TabControl composite Widget tree.
   *
   * Params:
   *   ui = Active UiSystem (must not be null).
   *   parent = Parent widget (allowed to be null for root/test widgets).
   *   rect = Initial rectangle of the TabControl container.
   */
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    if (!fTabs.isBound()) {
      fTabs.setModel(new TabsModel(null, 0));
    }

    const ev = ui.getEvents().set!TabControlEvents();
    const targetEvent = fEvent.resolve(ui.getEvents(), ev.switched.id);
    const EventIdMap renameMap = identityEventMap([
      ev.buttonPress, ev.scrollLeft, ev.scrollRight, ev.scrollChanged,
      ev.nextTab, ev.prevTab
    ]);

    const Axis ax = Axis.of(flexDir);
    const string rootName = fBase.resolvedName();
    const Dimension defaultW = ax.isRow
      ? SizeOptions.fixedOrAuto(rect.width)
      : Dimension(btnStyle.button.width, SizingMode.fixed);
    const Dimension defaultH = ax.isRow
      ? Dimension(btnStyle.button.height, SizingMode.fixed)
      : SizeOptions.fixedOrAuto(rect.height);
    Size rootSize = fBase.sizing().resolve(defaultW, defaultH);
    auto rootParts = fBase.startRoot(ui, parent, rect, rootSize);
    const RectF initRect = rootParts.rect;

    auto rootBuilder = rootParts.builder
      .flexDirection(flexDir)
      .gap(btnStyle.arrowGap)
      .justify(JustifyContent.start)
      .alignItems(flexAlign)
      .viewEvents(renameMap)
      .viewName(tabControlWidgetViewName);
    addViewArguments(ui, rootBuilder, ev, targetEvent);
    Widget root = rootBuilder.build();
    fTabs.requireForWidget(ui, root, "tabs model not bound");
    if (fSwitcher.isBound()) {
      fSwitcher.requireForWidget(ui, root, "switcher model not bound");
    }
    KeyEvents keys = fCtrlTabSwitch
      ? addCtrlTabKeys(fKeyScope !is null ? fKeyScope : root, root, ev)
      : null;

    buildAndRegisterParts(BuildPartsParams(
      ui, root, rootName, initRect, ax, ev, keys
    ));
    return root;
  }

private:
  struct ViewportBuildResult {
    Widget scrollViewport;
    Widget tabsContainer;
  }

  struct BuildPartsParams {
    UiSystem ui;
    Widget root;
    string rootName;
    RectF rect;
    Axis ax;
    TabControlEvents ev;
    /// Null without `ctrlTabSwitch`.
    KeyEvents keys;
  }

  /// Declares the events and models of the view and passes the arguments.
  void addViewArguments(
    UiSystem ui,
    WidgetBuilder b,
    in TabControlEvents ev,
    EventId targetEvent
  ) {
    auto models = ui.getModels();
    b.declareEvent(ev.switched.id)
      .declareModel(tabControlTabsParam, models.idFromType!TabsModel())
      .argModel(
        tabControlTabsParam,
        fTabs.requireRaw("tabs model not bound")
      );
    if (fSwitcher.isBound()) {
      b.declareModel(
          tabControlSwitcherParam, models.idFromType!SwitcherModel()
        )
        .argModel(
          tabControlSwitcherParam,
          fSwitcher.requireRaw("switcher model not bound")
        );
    }
    if (targetEvent != ev.switched.id) {
      b.argEvent(ev.switched.id, targetEvent);
    }
  }

  /**
   * Puts the `Ctrl+Tab` / `Ctrl+Shift+Tab` keys of the tab control `root` on
   * `holder`, appending to its `KeyEvents` if it has one. Returns the
   * component.
   */
  static KeyEvents addCtrlTabKeys(
    Widget holder,
    Widget root,
    in TabControlEvents ev
  ) {
    Widget target = holder is root ? null : root;
    KeyEvents keys = holder.components.keyEvents;
    // A released target leaves dead bindings, e.g. of a rebuilt tab control.
    if (keys is null ||
        (keys.target !is null && keys.target.getReleased())) {
      keys = new KeyEvents();
      keys.target = target;
      holder.components.keyEvents = keys;
    }
    assert(keys.target is target, "KeyEvents bindings need one target");
    keys.worksUnfocused = true;
    keys.bindings ~= [
      KeyEvents.Binding(
        KeyChord(Keycode.tab, Scancode.tab, Keymod.ctrl), ev.nextTab, false
      ),
      KeyEvents.Binding(
        KeyChord(Keycode.tab, Scancode.tab, Keymod.ctrl | Keymod.shift),
        ev.prevTab, false
      ),
    ];
    return keys;
  }

  void buildAndRegisterParts(BuildPartsParams p) {
    // The arrows of a joined strip stay clear of the baseline.
    const float arrowInset = btnStyle.joined
      ? 2.0f * (btnStyle.inactiveInset + btnStyle.button.borderWidth)
      : 0.0f;
    const float arrowW = p.ax.isRow
      ? btnStyle.arrowButtonSize
      : btnStyle.button.width - arrowInset;
    const float arrowH = p.ax.isRow
      ? btnStyle.button.height - arrowInset
      : btnStyle.arrowButtonSize;
    if (btnStyle.joined) {
      buildBaseline(p);
    }
    auto leftBtn = buildArrowButton(p.ui, p.root, makeArrowSpec(
      p.rootName ~ "LeftBtn", PointF(arrowW, arrowH),
      p.ax.decArrowIcon(), p.ev.scrollLeft
    ));
    auto vpRes = buildViewport(
      p.ui, p.root, p.rootName, p.rect, p.ax, p.ev
    );
    auto rightBtn = buildArrowButton(p.ui, p.root, makeArrowSpec(
      p.rootName ~ "RightBtn", PointF(arrowW, arrowH),
      p.ax.incArrowIcon(), p.ev.scrollRight
    ));

    p.root.update(WidgetUpdateScope.parentView);
    auto reg = TabControlRegistration()
      .withLeftButton(leftBtn)
      .withScrollViewport(vpRes.scrollViewport)
      .withTabsContainer(vpRes.tabsContainer)
      .withRightButton(rightBtn)
      .withStyle(btnStyle)
      .withDirection(flexDir)
      .withPressEvent(p.ev.buttonPress)
      .withKeys(p.keys);
    if (auto tcv = findBuilderView!TabControlWidgetView(
        p.ui, fRegistry, tabControlWidgetViewName
      )) {
      tcv.registerTabControl(p.root, reg);
    }
  }

  /// Builds the line along the panel side of a joined strip. As the first
  /// child of the root it is painted below the tabs.
  void buildBaseline(BuildPartsParams p) {
    const float width = btnStyle.button.borderWidth;
    auto b = WidgetBuilder.make(p.ui)
      .parent(p.root)
      .name(p.rootName ~ "Baseline")
      .bg(btnStyle.baseline);
    if (p.ax.isRow) {
      b.rect(RectF(0, 0, p.rect.width, width))
        .fixedHeight(width)
        .anchorLeft(0.0f)
        .anchorRight(0.0f)
        .anchorBottom(0.0f);
    } else {
      b.rect(RectF(0, 0, width, p.rect.height))
        .fixedWidth(width)
        .anchorTop(0.0f)
        .anchorBottom(0.0f)
        .anchorRight(0.0f);
    }
    b.build();
  }

  /// Spec of a scroll arrow button of `size`, initially disabled and hidden.
  ArrowButtonSpec makeArrowSpec(
    string name,
    PointF size,
    VectorIcon icon,
    EventId event
  ) {
    const TabButtonStyle bs = btnStyle.button;
    ArrowButtonSpec spec;
    spec.name = name;
    spec.width = size.x;
    spec.height = size.y;
    spec.icon = icon;
    spec.iconStyle = btnStyle.arrowIcon;
    spec.cornerRadius = bs.cornerRadius;
    spec.padding = Insets.vh(
      btnStyle.arrowPadding.top, btnStyle.arrowPadding.left
    );
    spec.style = bs.pressStyleWith(bs.inactive);
    spec.style.disabled = btnStyle.disabled;
    spec.borderWidth = bs.borderWidth;
    spec.repeat = btnStyle.arrowRepeat;
    spec.event = event;
    spec.enabled = false;
    spec.visible = false;
    return spec;
  }

  ViewportBuildResult buildViewport(
    UiSystem ui,
    Widget root,
    string rootName,
    RectF rect,
    Axis ax,
    in TabControlEvents ev
  ) {
    const float crossSize = ax.isRow
      ? btnStyle.button.height
      : btnStyle.button.width;
    auto scrollViewport = WidgetBuilder.make(ui)
      .parent(root)
      .name(rootName ~ "Viewport")
      .rect(RectF(0, 0, rect.width, rect.height))
      .component(ax.fillMainFixedCross(crossSize))
      .minWidth(1.0f)
      .minHeight(1.0f)
      .scrollableArea()
      .scrollOffset(0.0f, 0.0f)
      .onScrollChanged(ev.scrollChanged)
      .clipChildren(true)
      .build();

    const tabsModel = fTabs.requireRaw("tabs model not bound");
    auto provider = new TabButtonsProvider(ui, tabsModel, btnStyle)
      .withDirection(flexDir);
    auto tabsContainer = WidgetBuilder.make(ui)
      .parent(scrollViewport)
      .name(rootName ~ "Tabs")
      .rect(RectF(0, 0, 1.0f, 1.0f))
      .autoSize()
      .minWidth(1.0f)
      .minHeight(1.0f)
      .flexDirection(flexDir)
      .gap(flexGap)
      .justify(flexJustify)
      .alignItems(flexAlign)
      .widgetArray(provider)
      .widgetArrayCount(tabsModel.tabNames.length)
      .build();
    return ViewportBuildResult(scrollViewport, tabsContainer);
  }

  ControlBase fBase = ControlBase.withDefaultName("tabControl");
  ModelHandleBinding!TabsModel fTabs;
  ModelHandleBinding!SwitcherModel fSwitcher;
  UiRegistry fRegistry;
  EventChoice fEvent;
  bool fCtrlTabSwitch = false;
  Widget fKeyScope = null;
  FlexDirection flexDir = FlexDirection.row;
  float flexGap = defaultTabGap;
  JustifyContent flexJustify = JustifyContent.start;
  AlignItems flexAlign = AlignItems.center;
  TabControlStyle btnStyle;
}

/**
 * Registers a shared `TabControlWidgetView` and
 * `TabControlWidgetViewController` into `ui` and links them together. The
 * caller pushes the returned controller (`UiSystem.pushController`), which
 * also keeps the views in sync and handles the tab keys.
 */
TabControlWidgetViewController registerTabControl(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  auto ctrl = registerWidgetViewPair!(
    TabControlWidgetView,
    TabControlWidgetViewController
  )(ui);
  if (auto view = findWidgetView!TabControlWidgetView(
    ui, tabControlWidgetViewName
  )) {
    view.fUi = ui;
    view.fController = ctrl;
  }
  return ctrl;
}

version (unittest) {
  import yguilib.style : defaultTabButtonHeight, defaultTabButtonWidth,
    tabActiveBg, tabActiveBorder, tabActiveColors, tabActiveText,
    tabInactiveBg, tabInactiveBorder, tabInactiveColors, tabInactiveText;
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.test_fixture : RecordingUiSystem;

  auto ui = new RecordingUiSystem();
  const tcEv = ui.getEvents().set!TabControlEvents();
  auto ctrl = registerTabControl(ui);
  assert(ctrl !is null);

  auto registeredView = cast(TabControlWidgetView)
    ui.getWidgetViews().findByName(tabControlWidgetViewName);
  assert(registeredView !is null);
  assert(
    ui.getWidgetViewControllers().findByName(tabControlWidgetViewControllerName)
      is ctrl
  );

  auto model = new TabsModel(["Overview", "Audio", "Video"], 0);
  auto tracker = ModelTracker!TabsModel(model);

  TabControlBuilder builder;
  Widget tabRoot = builder
    .modelTracker(tracker)
    .event(ui.getEvents().register("customTabSwitch"))
    .buttonSize(120.0f, 28.0f)
    .gap(8.0f)
    .build(ui, null, RectF(0, 0, 400, 32));

  assert(tabRoot !is null);
  assert(registeredView.isWidgetRegistered(tabRoot));
  assert(tabRoot.components.view !is null);
  assert(tabRoot.components.view.widgetViewName == tabControlWidgetViewName);
  assert(
    *tabRoot.components.view.renameIds.lookup(tcEv.buttonPress) ==
      tcEv.buttonPress
  );
  const args = tabRoot.components.viewArgs;
  assert(args.models[tabControlTabsParam] is model);
  assert(tabControlSwitcherParam !in args.models);
  assert(tabRoot.components.view.declaredEvents == [tcEv.switched.id]);
  assert(
    *args.events.lookup(tcEv.switched.id) ==
      ui.getEvents().find("customTabSwitch")
  );
  assert(
    *tabRoot.components.view.renameIds.lookup(tcEv.scrollLeft) ==
      tcEv.scrollLeft
  );
  assert(
    *tabRoot.components.view.renameIds.lookup(tcEv.scrollRight) ==
      tcEv.scrollRight
  );
  assert(
    *tabRoot.components.view.renameIds.lookup(tcEv.scrollChanged) ==
      tcEv.scrollChanged
  );

  Widget leftBtn = registeredView.leftButton(tabRoot);
  Widget scrollViewport = registeredView.scrollViewport(tabRoot);
  Widget tabsContainer = registeredView.tabsContainer(tabRoot);
  Widget rightBtn = registeredView.rightButton(tabRoot);

  assert(leftBtn !is null);
  assert(scrollViewport !is null);
  assert(tabsContainer !is null);
  assert(rightBtn !is null);
  assert(!leftBtn.visible);
  assert(!rightBtn.visible);

  assert(tabsContainer.components.widgetArray !is null);
  assert(tabsContainer.components.widgetArray.itemsCount == 3);

  // Populate child buttons via provider as DataSystem does in preLayout
  auto provider = tabsContainer.components.widgetArray.provider;
  foreach (_; 0 .. 3) {
    provider.addWidget(tabsContainer);
  }
  foreach (i, child; tabsContainer.getChildren()) {
    provider.updateWidgetAt(child, i);
  }
  assert(tabsContainer.getChildren().length == 3);
  assert(tabsContainer.getChildren()[0].components.textLabel.caption
    == "Overview");
  assert(tabsContainer.getChildren()[0].components.background.color
    == tabActiveBg);
  assert(tabsContainer.getChildren()[2].components.textLabel.caption
    == "Video");
  assert(
    tabsContainer.getChildren()[2].components.background.color == tabInactiveBg
  );

  // Layout positions for child tab buttons:
  // Tab 0: x=0, w=120
  // Tab 1: x=128, w=120
  // Tab 2: x=256, w=120 -> content width = 376
  tabsContainer.getChildren()[0].rect = RectF(0, 0, 120, 28);
  tabsContainer.getChildren()[1].rect = RectF(128, 0, 120, 28);
  tabsContainer.getChildren()[2].rect = RectF(256, 0, 120, 28);

  // 1. Verify fitting state: content 376 <= 400 -> buttons remain hidden
  auto fitVal = ScrollableArea.AppEventViewValue.pack(
    PointF(376, 28),
    PointF(400, 28),
    PointF(0, 0)
  );
  registeredView.handleScrollChanged(tabRoot, fitVal);
  assert(!leftBtn.visible);
  assert(!rightBtn.visible);

  // 2. Translate press event on child button index 2
  AppEvent rawEv = ViewAppEventBuilder(tcEv.buttonPress)
    .widget(tabsContainer.getChildren()[2])
    .build();
  registeredView.translateEventForViewWidget(rawEv, tabRoot);
  assert(rawEv.getView().id == tcEv.buttonPress);
  assert(rawEv.getView().viewWidget is tabRoot);
  assert(rawEv.getView().payload.get!TabIndex().index == 2);

  // Controller consumes internal press, updates model, and queues the public
  // tab-switch event on ui
  HandleResult hr = ctrl.handleEvent(rawEv);
  assert(hr.consume);
  assert(model.activeTab == 2);

  assert(ui.sentEvents.length == 1);
  const queuedEv = ui.sentEvents[0];
  assert(queuedEv.getKind() == AppEvent.Kind.view);
  assert(
    queuedEv.getView().id == ui.getEvents().find("customTabSwitch")
  );
  assert(queuedEv.getView().viewWidget is tabRoot);
  assert(queuedEv.getView().payload.get!TabIndex().index == 2);

  // View update marks widgetArray.modelChanged
  tabsContainer.components.widgetArray.modelChanged = false;
  findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName).update();
  assert(tabsContainer.components.widgetArray.modelChanged);

  // Re-apply provider update to verify button highlight switched to index 2
  foreach (i, child; tabsContainer.getChildren()) {
    provider.updateWidgetAt(child, i);
  }
  assert(
    tabsContainer.getChildren()[0].components.background.color == tabInactiveBg
  );
  assert(tabsContainer.getChildren()[2].components.background.color
    == tabActiveBg);

  // 3. Overflow state: tabs exceed container (e.g. content 500 > viewport 336)
  auto overflowVal = ScrollableArea.AppEventViewValue.pack(
    PointF(500, 28),
    PointF(336, 28),
    PointF(0, 0)
  );
  registeredView.handleScrollChanged(tabRoot, overflowVal);
  assert(leftBtn.visible);
  assert(rightBtn.visible);
  assert(!leftBtn.inputEnabled);
  assert(rightBtn.inputEnabled);

  // 4. Scroll right by pressing '>' button
  AppEvent rightEv = ViewAppEventBuilder(tcEv.scrollRight)
    .widget(rightBtn)
    .build();
  registeredView.translateEventForViewWidget(rightEv, tabRoot);
  assert(rightEv.getView().id == tcEv.scrollRight);
  HandleResult hrRight = ctrl.handleEvent(rightEv);
  assert(hrRight.consume);

  auto sa = scrollViewport.components.scrollableArea;
  // Next origin > 0 is Tab 1 at x = 128
  assert(sa.offset.x == 128.0f);
  assert(leftBtn.inputEnabled);

  // Scroll right again -> next origin is Tab 2 at x = 256, clamped to maxScroll
  // maxScroll = 500 - 336 = 164. Since 256 > 164, clamped to 164.
  ctrl.handleEvent(rightEv);
  assert(sa.offset.x == 164.0f);
  assert(!rightBtn.inputEnabled);

  // 5. Scroll left by pressing '<' button
  AppEvent leftEv = ViewAppEventBuilder(tcEv.scrollLeft)
    .widget(leftBtn)
    .build();
  registeredView.translateEventForViewWidget(leftEv, tabRoot);
  HandleResult hrLeft = ctrl.handleEvent(leftEv);
  assert(hrLeft.consume);

  // Origin strictly less than 164 is Tab 1 at x = 128
  assert(sa.offset.x == 128.0f);
  assert(rightBtn.inputEnabled);

  // Scroll left again -> origin strictly less than 128 is Tab 0 at x = 0
  ctrl.handleEvent(leftEv);
  assert(sa.offset.x == 0.0f);
  assert(!leftBtn.inputEnabled);

  // 6. Viewport resize snap-to-left:
  // Manually set offset to 70 (not aligned with any tab)
  sa.offset = PointF(70.0f, 0.0f);
  // Simulate resize: viewport changes from 336 to 280
  auto resizeVal = ScrollableArea.AppEventViewValue.pack(
    PointF(500, 28),
    PointF(280, 28),
    PointF(70, 0)
  );
  AppEvent changeEv = ViewAppEventBuilder(tcEv.scrollChanged)
    .widget(scrollViewport)
    .payload(resizeVal)
    .build();
  registeredView.translateEventForViewWidget(changeEv, tabRoot);
  HandleResult hrChange = ctrl.handleEvent(changeEv);
  assert(hrChange.consume);

  // Tab 0 is at 0 (dist 70), Tab 1 is at 128 (dist 58). Nearest is 128!
  assert(sa.offset.x == 128.0f);

  // 7. Verify releaseWidget unregisters tabRoot from view and releases tree
  ui.releaseWidget(tabRoot);
  assert(!registeredView.isWidgetRegistered(tabRoot));
  assert(registeredView.leftButton(tabRoot) is null);
  assert(tabRoot.getReleased());
  assert(tabsContainer.getReleased());
}

// Active tab changed through the model (e.g. keyboard page switching)
// scrolls the tab strip so the active tab is fully visible.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  const tcEv = ui.getEvents().set!TabControlEvents();
  auto ctrl = registerTabControl(ui);
  auto view = cast(TabControlWidgetView)
    ui.getWidgetViews().findByName(tabControlWidgetViewName);
  assert(view !is null);

  auto model = new TabsModel(["A", "B", "C", "D", "E"], 0);
  auto tracker = ModelTracker!TabsModel(model);
  TabControlBuilder builder;
  Widget tabRoot = builder
    .modelTracker(tracker)
    .buttonSize(120.0f, 28.0f)
    .gap(8.0f)
    .build(ui, null, RectF(0, 0, 400, 32));

  Widget tabsContainer = view.tabsContainer(tabRoot);
  Widget leftBtn = view.leftButton(tabRoot);
  Widget rightBtn = view.rightButton(tabRoot);
  auto sa = view.scrollViewport(tabRoot).components.scrollableArea;
  auto provider = tabsContainer.components.widgetArray.provider;
  foreach (i; 0 .. 5) {
    provider.addWidget(tabsContainer);
    provider.updateWidgetAt(tabsContainer.getChildren()[i], i);
    // Origins 0, 128, 256, 384, 512 -> content width 632
    tabsContainer.getChildren()[i].rect = RectF(i * 128.0f, 0, 120, 28);
  }

  // Overflow: viewport 336 -> maxScroll = 632 - 336 = 296
  void reportLayout() {
    view.handleScrollChanged(
      tabRoot,
      ScrollableArea.AppEventViewValue.pack(
        PointF(632, 28),
        PointF(336, 28),
        sa.offset
      )
    );
  }

  reportLayout();
  assert(leftBtn.visible && rightBtn.visible);
  reportLayout();
  assert(sa.offset.x == 0.0f);

  void activateTab(size_t idx) {
    auto m = tracker.edit();
    m.activeTab = idx;
    tracker.commit(m);
    findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName).update();
  }

  // Tab 2 (256..376) is partially hidden: scroll to the next origin >= 40
  activateTab(2);
  assert(sa.offset.x == 128.0f);
  assert(leftBtn.inputEnabled && rightBtn.inputEnabled);

  // Tab 1 (128..248) is already visible: offset unchanged
  activateTab(1);
  assert(sa.offset.x == 128.0f);

  // Tab 4 (512..632) needs offset 296; origin 384 clamps to maxScroll
  activateTab(4);
  assert(sa.offset.x == 296.0f);
  assert(!rightBtn.inputEnabled);

  // Tab 0 (0..120) lies before the viewport: scroll back to its origin
  activateTab(0);
  assert(sa.offset.x == 0.0f);
  assert(!leftBtn.inputEnabled);

  // Arrow scrolling is not undone by later layout feedback
  view.scrollNext(tabRoot);
  assert(sa.offset.x == 128.0f);
  reportLayout();
  assert(sa.offset.x == 128.0f);

  ui.releaseWidget(tabRoot);
}

// The initial active tab is fully visible once the arrows have appeared, even
// when the views are updated before the narrower viewport is reported.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  auto ctrl = registerTabControl(ui);
  auto view = cast(TabControlWidgetView)
    ui.getWidgetViews().findByName(tabControlWidgetViewName);
  assert(view !is null);

  TabControlBuilder builder;
  Widget tabRoot = builder
    .model(new TabsModel(["A", "B", "C", "D", "E"], 3))
    .buttonSize(120.0f, 28.0f)
    .gap(8.0f)
    .build(ui, null, RectF(0, 0, 400, 32));

  Widget tabsContainer = view.tabsContainer(tabRoot);
  auto sa = view.scrollViewport(tabRoot).components.scrollableArea;
  auto provider = tabsContainer.components.widgetArray.provider;
  foreach (i; 0 .. 5) {
    provider.addWidget(tabsContainer);
    provider.updateWidgetAt(tabsContainer.getChildren()[i], i);
    // Origins 0, 128, 256, 384, 512 -> content width 632
    tabsContainer.getChildren()[i].rect = RectF(i * 128.0f, 0, 120, 28);
  }

  void reportLayout(float viewportWidth) {
    view.handleScrollChanged(
      tabRoot,
      ScrollableArea.AppEventViewValue.pack(
        PointF(632, 28),
        PointF(viewportWidth, 28),
        sa.offset
      )
    );
  }

  reportLayout(400.0f);
  assert(view.leftButton(tabRoot).visible);
  view.update();
  reportLayout(336.0f);
  // Tab 3 (384..504): next origin >= 168
  assert(sa.offset.x == 256.0f);

  ui.releaseWidget(tabRoot);
}

// Tab and arrow buttons are ButtonBuilder buttons firing on press: default
// size, names, caption tooltip, active/inactive colours, and a headless press
// sending the renamed, index-carrying event.
unittest {
  import yguilib.widgets.internal.press_action_system : PressFixture;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost, RecordingUiSystem;
  import yguilib.widgets.layout_comp : SizingMode;

  auto ui = new RecordingUiSystem();
  const tcEv = ui.getEvents().set!TabControlEvents();
  auto ctrl = registerTabControl(ui);
  auto view = cast(TabControlWidgetView)
    ui.getWidgetViews().findByName(tabControlWidgetViewName);
  assert(view !is null);

  auto model = new TabsModel(["One", "Two", "Three"], 1);
  auto tracker = ModelTracker!TabsModel(model);
  TabControlBuilder builder;
  Widget tabRoot = builder
    .modelTracker(tracker)
    .event(ui.getEvents().register("pressTabSwitch"))
    .build(ui, null, RectF(0, 0, 600, 40));
  Widget tabsContainer = view.tabsContainer(tabRoot);
  auto provider = tabsContainer.components.widgetArray.provider;
  foreach (i; 0 .. 3) {
    provider.addWidget(tabsContainer);
    assert(tabsContainer.getChildren()[i].name == "tabButton");
    provider.updateWidgetAt(tabsContainer.getChildren()[i], i);
  }

  // Default size, names, tooltip and press trigger
  foreach (i, tab; tabsContainer.getChildren()) {
    assert(tab.name == (i == 0 ? "tabButton_0"
      : i == 1 ? "tabButton_1" : "tabButton_2"));
    assert(tab.rect.width == defaultTabButtonWidth);
    assert(tab.rect.height == defaultTabButtonHeight);
    assert(tab.components.size.width.mode == SizingMode.fixed);
    assert(tab.components.size.width.value == defaultTabButtonWidth);
    assert(tab.components.size.height.value == defaultTabButtonHeight);
    assert(tab.components.size.padding == TabButtonStyle.init.padding);
    assert(tab.components.tooltip !is null);
    assert(tab.components.tooltip.resolveText(tab) ==
      model.tabNames[i]);
    auto comp = tab.components.pressAction;
    assert(comp !is null);
    assert(comp.trigger == PressTrigger.press);
    assert(!comp.repeat.enabled);
    assert(comp.event == tcEv.buttonPress);
    assert(tab.components.focus !is null);
  }

  // Active / inactive colours
  Widget inactiveTab = tabsContainer.getChildren()[0];
  Widget activeTab = tabsContainer.getChildren()[1];
  assert(activeTab.components.background.color == tabActiveBg);
  assert(activeTab.components.border.color == tabActiveBorder);
  assert(activeTab.components.textLabel.color == tabActiveText);
  assert(inactiveTab.components.background.color == tabInactiveBg);
  assert(inactiveTab.components.border.color == tabInactiveBorder);
  assert(inactiveTab.components.textLabel.color == tabInactiveText);
  assert(activeTab.components.stateLook.style.normal ==
    tabActiveColors);

  // Arrow buttons: press trigger with auto-repeat, built disabled and hidden
  assert(view.leftButton(tabRoot).components.icon.getIcon() ==
    Axis(true).decArrowIcon());
  assert(view.rightButton(tabRoot).components.icon.getIcon() ==
    Axis(true).incArrowIcon());
  foreach (arrow; [view.leftButton(tabRoot), view.rightButton(tabRoot)]) {
    auto comp = arrow.components.pressAction;
    assert(comp !is null);
    assert(comp.trigger == PressTrigger.press);
    assert(comp.repeat.enabled);
    assert(comp.repeat == TabControlStyle.init.arrowRepeat);
    assert(arrow.components.textLabel.caption == "");
    assert(!arrow.inputEnabled && !arrow.visible);
    // Arrow buttons are not focusable; tabs are.
    assert(arrow.components.focus is null);
    const style = arrow.components.stateLook.style;
    assert(style.normal == tabInactiveColors);
    assert(style.disabled == TabControlStyle.init.disabled);
    assert(arrow.components.background.color ==
      TabControlStyle.init.disabled.bg);
  }
  assert(view.leftButton(tabRoot).components.pressAction
    .event == tcEv.scrollLeft);
  assert(view.rightButton(tabRoot).components.pressAction
    .event == tcEv.scrollRight);

  // Headless press: mouseButtonDown over tab 2 sends internal
  // buttonPress carrying the tab index
  auto host = new MockWidgetSystemHost();
  host.getWidgetViews().register(tabControlWidgetViewName, view);
  auto press = new PressFixture(host);
  // Dynamically added tabs get their parentView on the next update pass.
  tabRoot.update(WidgetUpdateScope.parentView);
  Widget tab2 = tabsContainer.getChildren()[2];
  tab2.rect = RectF(296, 0, 138, 30);
  press.show(tab2);
  press.down(350, 15);
  const pressed = press.takeSent();
  assert(pressed.length == 1);
  AppEvent sent = pressed[0];
  assert(sent.getKind() == AppEvent.Kind.view);
  assert(sent.getView().id == tcEv.buttonPress);
  assert(sent.getView().widget is tab2);
  assert(sent.getView().viewWidget is tabRoot);
  assert(sent.getView().payload.get!TabIndex().index == 2);
  press.unregister();

  // Controller consumes buttonPress, updates model, and queues public event;
  // provider swaps rest colours
  HandleResult hr = ctrl.handleEvent(sent);
  assert(hr.consume);
  assert(model.activeTab == 2);
  assert(ui.sentEvents.length == 1);
  const pubEv = ui.sentEvents[0];
  assert(pubEv.getKind() == AppEvent.Kind.view);
  assert(pubEv.getView().id == ui.getEvents().find("pressTabSwitch"));
  assert(pubEv.getView().viewWidget is tabRoot);
  assert(pubEv.getView().payload.get!TabIndex().index == 2);
  foreach (i, child; tabsContainer.getChildren()) {
    provider.updateWidgetAt(child, i);
  }
  assert(tab2.components.background.color == tabActiveBg);
  assert(activeTab.components.background.color == tabInactiveBg);

  ui.releaseWidget(tabRoot);
}

// Covers model tab count changes, controller super.handleEvent fallback,
// unknown child, 0 tabs, and vertical mode.
unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.test_fixture : RecordingUiSystem;

  auto ui = new RecordingUiSystem();
  const tcEv = ui.getEvents().set!TabControlEvents();
  auto ctrl = registerTabControl(ui);
  auto view = cast(TabControlWidgetView)
    ui.getWidgetViews().findByName(tabControlWidgetViewName);
  assert(view !is null);

  // 1. A model with more tabs updates the tab buttons
  auto m1 = new TabsModel(["One", "Two"], 0);
  auto t1 = ModelTracker!TabsModel(m1);
  TabControlBuilder b1;
  Widget root1 = b1
    .modelTracker(t1)
    .event(ui.getEvents().register("tabPicked"))
    .build(ui, null, RectF(0, 0, 500, 32));
  Widget tc1 = view.tabsContainer(root1);
  auto prov1 = tc1.components.widgetArray.provider;
  foreach (i; 0 .. 2) {
    prov1.addWidget(tc1);
    prov1.updateWidgetAt(tc1.getChildren()[i], i);
  }
  assert(tc1.getChildren()[0].components.textLabel.caption == "One");

  auto edit = t1.edit();
  edit.tabNames = ["Alpha", "Beta", "Gamma", "Delta"];
  edit.activeTab = 2;
  t1.commit(edit);
  findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName).update();
  assert(tc1.components.widgetArray.itemsCount == 4);
  foreach (i; 2 .. 4) {
    prov1.addWidget(tc1);
  }
  foreach (i; 0 .. 4) {
    prov1.updateWidgetAt(tc1.getChildren()[i], i);
  }
  assert(tc1.getChildren()[0].components.textLabel.caption == "Alpha");
  assert(tc1.getChildren()[3].components.textLabel.caption == "Delta");
  assert(tc1.getChildren()[2].components.background.color == tabActiveBg);

  // 2. Unrecognized view event falls through to super.handleEvent
  const unrelatedEv = ui.getEvents().register("test.tabControl.unrelated");
  AppEvent otherEv = ViewAppEventBuilder(unrelatedEv)
    .widget(root1)
    .viewWidget(root1)
    .build();
  HandleResult hrOther = ctrl.handleEvent(otherEv);
  assert(hrOther == HandleResult.nothing());
  assert(!hrOther.consume);
  assert(m1.activeTab == 2);

  // 3. Unknown child widget press does not translate to tab 0
  Widget stranger = ui.makeWidget();
  AppEvent unknownChildEv = ViewAppEventBuilder(tcEv.buttonPress)
    .widget(stranger)
    .build();
  view.translateEventForViewWidget(unknownChildEv, root1);
  assert(unknownChildEv.getView().id == tcEv.buttonPress);
  HandleResult hrUnknown = ctrl.handleEvent(unknownChildEv);
  assert(!hrUnknown.consume);
  assert(m1.activeTab == 2);
  ui.releaseWidget(root1);

  // 4. Zero-tab model safety
  TabControlBuilder eb;
  Widget eRoot = eb
    .model(new TabsModel([], 0))
    .build(ui, null, RectF(0, 0, 500, 32));
  assert(view.tabsContainer(eRoot).components.widgetArray.itemsCount == 0);
  assert(!view.selectTab(eRoot, 0));
  assert(!view.revealActiveTab(eRoot));
  view.handleScrollChanged(
    eRoot,
    ScrollableArea.AppEventViewValue.pack(
      PointF(0, 28), PointF(500, 28), PointF(0, 0)
    )
  );
  ui.releaseWidget(eRoot);

  // 5. Vertical mode
  TabControlBuilder vb;
  Widget vRoot = vb
    .direction(FlexDirection.column)
    .buttonSize(100.0f, 30.0f)
    .gap(4.0f)
    .model(new TabsModel(["Top", "Mid", "Bot", "End"], 3))
    .build(ui, null, RectF(0, 0, 100, 110));
  Widget vTc = view.tabsContainer(vRoot);
  auto vProv = vTc.components.widgetArray.provider;
  foreach (i; 0 .. 4) {
    vProv.addWidget(vTc);
    vProv.updateWidgetAt(vTc.getChildren()[i], i);
    vTc.getChildren()[i].rect = RectF(0, i * 34.0f, 100, 30);
  }
  view.handleScrollChanged(
    vRoot,
    ScrollableArea.AppEventViewValue.pack(
      PointF(100, 132), PointF(100, 68), PointF(0, 0)
    )
  );
  assert(view.leftButton(vRoot).visible);
  assert(view.scrollNext(vRoot));
  assert(
    view.scrollViewport(vRoot).components.scrollableArea.offset.y == 34.0f
  );
  ui.releaseWidget(vRoot);
}

// TabControlBuilder default cross-axis Size and fluent sizing overrides
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  TabControlBuilder rowB;
  Widget rowRoot = rowB
    .buttonSize(110.0f, 28.0f)
    .build(ui, null, RectF(0, 0, 400, 0));
  assert(rowRoot.components.size !is null);
  assert(rowRoot.components.size.width == Dimension(400.0f, SizingMode.fixed));
  assert(rowRoot.components.size.height == Dimension(28.0f, SizingMode.fixed));
  assert(rowRoot.rect.height == 28.0f);

  TabControlBuilder fracB;
  Widget fracRoot = fracB
    .buttonSize(110.0f, 26.0f)
    .sizing(SizeOptions().withFractionWidth(1.0f))
    .build(ui, null, RectF());
  assert(fracRoot.components.size.width ==
    Dimension(1.0f, SizingMode.fraction));
  assert(fracRoot.components.size.height ==
    Dimension(26.0f, SizingMode.fixed));
  assert(fracRoot.rect.height == 26.0f);

  TabControlBuilder colB;
  Widget colRoot = colB
    .direction(FlexDirection.column)
    .buttonSize(130.0f, 30.0f)
    .build(ui, null, RectF(0, 0, 0, 220));
  assert(colRoot.components.size.width == Dimension(130.0f, SizingMode.fixed));
  assert(colRoot.components.size.height == Dimension(220.0f, SizingMode.fixed));
  assert(colRoot.rect.width == 130.0f);
}

// App controller pushed above TabControlWidgetViewController can consume the
// public tab-switch event while TabsModel and tab button visuals still update.
unittest {
  import yguilib.controller : Controller, DefaultController;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.test_fixture : RecordingUiSystem;

  final class AppTabController : DefaultController {
  public:
    size_t receivedIndex = size_t.max;
    uint handledCount = 0;

    this(UiSystem ui, EventId evId) {
      assert(ui !is null, "ui must not be null");
      super(ui);
      fEvId = evId;
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.view && ev.getView().id == fEvId) {
        receivedIndex = ev.getView().payload.get!TabIndex().index;
        handledCount++;
        return HandleResult.consumedUpdate();
      }
      return super.handleEvent(ev);
    }

  private:
    EventId fEvId;
  }

  void dispatchTopDown(Controller[] stack, AppEvent ev) {
    foreach_reverse (c; stack) {
      if (c.handleEvent(ev).consume) {
        return;
      }
    }
  }

  auto ui = new RecordingUiSystem();
  const tcEv = ui.getEvents().set!TabControlEvents();
  const customEv = ui.getEvents().register("test.tabControl.appSwitched");
  auto tabCtrl = registerTabControl(ui);
  auto appCtrl = new AppTabController(ui, customEv);
  Controller[] stack = [tabCtrl, appCtrl];

  auto view = findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName);
  assert(view !is null);
  auto model = new TabsModel(["A", "B", "C"], 0);
  auto tracker = ModelTracker!TabsModel(model);
  TabControlBuilder b;
  Widget tabRoot = b
    .modelTracker(tracker)
    .event(customEv)
    .build(ui, null, RectF(0, 0, 400, 32));

  Widget tc = view.tabsContainer(tabRoot);
  auto prov = tc.components.widgetArray.provider;
  foreach (i; 0 .. 3) {
    prov.addWidget(tc);
    prov.updateWidgetAt(tc.getChildren()[i], i);
  }

  // Dispatch internal buttonPress top-down: appCtrl ignores it, tabCtrl
  // consumes it, updates model, and queues customEv.
  AppEvent pressEv = ViewAppEventBuilder(tcEv.buttonPress)
    .widget(tc.getChildren()[2])
    .build();
  view.translateEventForViewWidget(pressEv, tabRoot);
  dispatchTopDown(stack, pressEv);
  assert(model.activeTab == 2);

  // Dispatch queued public customEv top-down: appCtrl consumes it above
  // tabCtrl.
  assert(ui.sentEvents.length == 1);
  assert(ui.sentEvents[0].getView().id == customEv);
  dispatchTopDown(stack, ui.sentEvents[0]);
  assert(appCtrl.handledCount == 1);
  assert(appCtrl.receivedIndex == 2);
  assert(model.activeTab == 2);

  // Sync the view: button visuals reflect tab 2.
  findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName).update();
  foreach (i, child; tc.getChildren()) {
    prov.updateWidgetAt(child, i);
  }
  assert(tc.getChildren()[0].components.background.color == tabInactiveBg);
  assert(tc.getChildren()[2].components.background.color == tabActiveBg);

  ui.releaseWidget(tabRoot);
}

// Registration declares the view arguments and syncs the linked SwitcherModel
// at once.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  registerTabControl(ui);

  auto tabsModel = new TabsModel(["One", "Two", "Three"], 1);
  auto switcherModel = new SwitcherModel();
  switcherModel.selectNone = true;
  auto switcherTracker = ModelTracker!SwitcherModel(switcherModel);

  TabControlBuilder b;
  Widget tabRoot = b
    .model(tabsModel)
    .switcherTracker(switcherTracker)
    .build(ui, null, RectF(0, 0, 400, 32));

  assert(!switcherModel.selectNone);
  assert(switcherModel.activeName.length == 0);
  assert(switcherModel.activeIndex == 1);

  const args = tabRoot.components.viewArgs;
  assert(args.models[tabControlTabsParam] is tabsModel);
  assert(args.models[tabControlSwitcherParam] is switcherModel);
  // The default event is not mapped.
  assert(args.events.lookup(
    ui.getEvents().set!TabControlEvents().switched.id) is null);

  ui.releaseWidget(tabRoot);
}

// Each tab control sends its own event, or the declared one when unmapped. An
// outer view may rename it.
unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.widgets.widget : ViewComponent;

  auto ui = new RecordingUiSystem();
  const tcEv = ui.getEvents().set!TabControlEvents();
  auto ctrl = registerTabControl(ui);
  auto view = findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName);
  const first = ui.getEvents().register("test.tabControl.first");
  const second = ui.getEvents().register("test.tabControl.second");
  const outer = ui.getEvents().register("test.tabControl.outer");
  Widget panel = ui.makeWidget();

  Widget make(EventId id) {
    TabControlBuilder b;
    return b.model(new TabsModel(["A", "B"], 0))
      .event(id)
      .build(ui, panel, RectF(0, 0, 400, 32));
  }
  Widget firstRoot = make(first);
  Widget secondRoot = make(second);
  TabControlBuilder plainB;
  Widget plainRoot = plainB
    .model(new TabsModel(["A", "B"], 0))
    .build(ui, panel, RectF(0, 0, 400, 32));

  /// Presses tab 1 of `root` and returns the only event sent.
  AppEvent press(Widget root) {
    Widget tc = view.tabsContainer(root);
    auto prov = tc.components.widgetArray.provider;
    while (tc.getChildren().length < 2) {
      prov.addWidget(tc);
    }
    AppEvent ev = ViewAppEventBuilder(tcEv.buttonPress)
      .widget(tc.getChildren()[1])
      .build();
    view.translateEventForViewWidget(ev, root);
    ui.sentEvents = null;
    assert(ctrl.handleEvent(ev).consume);
    assert(ui.sentEvents.length == 1);
    assert(ui.sentEvents[0].getView().payload.get!TabIndex().index == 1);
    return ui.sentEvents[0];
  }

  assert(press(firstRoot).getView().id == first);
  assert(press(secondRoot).getView().id == second);
  const plain = press(plainRoot);
  assert(plain.getView().id == tcEv.switched.id);
  assert(plain.getView().viewWidget is plainRoot);

  panel.components.view = new ViewComponent();
  panel.components.view.renameIds.set(first, outer);
  panel.update(WidgetUpdateScope.parentView);
  const renamed = press(firstRoot);
  assert(renamed.getView().id == outer);
  assert(renamed.getView().widget is firstRoot);
  assert(renamed.getView().viewWidget is panel);

  ui.releaseWidget(panel);
}

// event(nullEventId) suppresses public event emission while still updating
// TabsModel and linked SwitcherModel.
unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.events.event_id : nullEventId;
  import yguilib.widgets.test_fixture : RecordingUiSystem;

  auto ui = new RecordingUiSystem();
  const tcEv = ui.getEvents().set!TabControlEvents();
  auto ctrl = registerTabControl(ui);
  auto view = findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName);
  assert(view !is null);

  auto tabsModel = new TabsModel(["X", "Y", "Z"], 0);
  auto tabsTracker = ModelTracker!TabsModel(tabsModel);
  auto switcherModel = new SwitcherModel();
  auto switcherTracker = ModelTracker!SwitcherModel(switcherModel);

  TabControlBuilder b;
  Widget tabRoot = b
    .modelTracker(tabsTracker)
    .switcherTracker(switcherTracker)
    .event(nullEventId)
    .build(ui, null, RectF(0, 0, 400, 32));

  Widget tc = view.tabsContainer(tabRoot);
  auto prov = tc.components.widgetArray.provider;
  foreach (i; 0 .. 3) {
    prov.addWidget(tc);
    prov.updateWidgetAt(tc.getChildren()[i], i);
  }

  AppEvent pressEv = ViewAppEventBuilder(tcEv.buttonPress)
    .widget(tc.getChildren()[2])
    .build();
  view.translateEventForViewWidget(pressEv, tabRoot);
  assert(pressEv.getView().id == tcEv.buttonPress);
  assert(pressEv.getView().viewWidget is tabRoot);

  HandleResult hr = ctrl.handleEvent(pressEv);
  assert(hr.consume);
  assert(tabsModel.activeTab == 2);
  assert(switcherModel.activeIndex == 2);
  assert(ui.sentEvents.length == 0);

  // A tab set by the app reaches the switcher in onModelsChanged(), not
  // updateView().
  auto edit = tabsTracker.edit();
  edit.activeTab = 1;
  tabsTracker.commit(edit);
  ctrl.updateView();
  assert(switcherModel.activeIndex == 2);
  ctrl.onModelsChanged();
  assert(switcherModel.activeIndex == 1);

  ui.releaseWidget(tabRoot);
}

// Ctrl+Tab / Ctrl+Shift+Tab switching: opt-in default, wrap-around, repeat
// suppression, modifier filtering, one tab, modal scoping and keyScope.
unittest {
  import yguilib.uisystem : keyEventsSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.widgets.visible : VisibleWidget;

  auto ui = new RecordingUiSystem();
  const customEv = ui.getEvents().register("test.tabcontrol.ctrlTab");
  auto ctrl = registerTabControl(ui);
  auto keySys = keyEventsSystem(ui);

  auto root = WidgetBuilder.make(ui)
    .name("winRoot")
    .rect(RectF(0, 0, 800, 600))
    .build();
  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.root = root;

  void collect(Widget w) {
    ctx.visibleWidgets ~= VisibleWidget(w, w.rect);
    foreach (child; w.getChildren()) {
      collect(child);
    }
  }

  /// Sends a Tab key with `mod`; delivers the tab event to the controller.
  /// Returns true if the key was consumed.
  bool pressTab(ushort mod, bool rep) {
    ctx.visibleWidgets = null;
    collect(root);
    ui.sentEvents = null;
    const bool consumed = keySys.handleEvent(
      AppEvent.keyEvent(
        AppEvent.Kind.keyDown,
        AppEvent.KeyData(1, Keycode.tab, Scancode.tab, mod, rep)
      ),
      ctx
    ).consumed;
    if (ui.sentEvents.length > 0) {
      assert(ui.sentEvents.length == 1);
      assert(ctrl.handleEvent(ui.sentEvents[0]).consume);
    }
    return consumed;
  }

  // Default opt-out TabControl does not consume Ctrl+Tab.
  auto optOutModel = new TabsModel(["A", "B"], 0);
  TabControlBuilder bOut;
  Widget optOut = bOut
    .name("optOut")
    .model(optOutModel)
    .build(ui, root, RectF(0, 0, 200, 32));
  assert(optOut.components.keyEvents is null);
  assert(!pressTab(Keymod.lctrl, false));
  assert(optOutModel.activeTab == 0);

  // Opt-in TabControl cycles forward and backward with wrap-around.
  auto m1 = new TabsModel(["One", "Two", "Three"], 0);
  auto sw1 = new SwitcherModel();
  auto sw1Tr = ModelTracker!SwitcherModel(sw1);
  TabControlBuilder b1;
  Widget tc1 = b1
    .name("tc1")
    .model(m1)
    .switcherTracker(sw1Tr)
    .event(customEv)
    .ctrlTabSwitch(true)
    .build(ui, root, RectF(0, 0, 300, 32));

  // Plain Tab, Shift+Tab, Ctrl+Alt+Tab, Ctrl+Gui+Tab are ignored.
  assert(!pressTab(0, false));
  assert(!pressTab(Keymod.lshift, false));
  assert(!pressTab(Keymod.lctrl | Keymod.lalt, false));
  assert(!pressTab(Keymod.lctrl | Keymod.lgui, false));

  // Ctrl+Tab advances 0 -> 1 and emits the public event.
  assert(pressTab(Keymod.lctrl, false));
  assert(m1.activeTab == 1 && sw1.activeIndex == 1);
  assert(ui.sentEvents.length == 2);
  assert(ui.sentEvents[1].getView().id == customEv);
  assert(ui.sentEvents[1].getView().viewWidget is tc1);
  assert(ui.sentEvents[1].getView().payload.get!TabIndex().index == 1);

  // Auto-repeat Ctrl+Tab is consumed without switching.
  assert(pressTab(Keymod.lctrl, true));
  assert(m1.activeTab == 1);
  assert(ui.sentEvents.length == 0);

  // Ctrl+Shift+Tab rewinds 1 -> 0 -> 2.
  assert(pressTab(Keymod.rctrl | Keymod.lshift, false));
  assert(m1.activeTab == 0 && sw1.activeIndex == 0);
  assert(pressTab(Keymod.lctrl | Keymod.rshift, false));
  assert(m1.activeTab == 2 && sw1.activeIndex == 2);
  assert(pressTab(Keymod.lctrl, false));
  assert(m1.activeTab == 0 && sw1.activeIndex == 0);

  // With one tab the key is left alone.
  void setNames(string[] names) {
    auto tracker = ModelTracker!TabsModel(m1);
    auto edit = tracker.edit();
    edit.tabNames = names;
    tracker.commit(edit);
    findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName).update();
  }
  setNames(["One"]);
  assert(!pressTab(Keymod.lctrl, false));
  setNames(["One", "Two", "Three"]);

  // Modal root blocks background TabControl and routes to modal TabControl.
  auto modal = WidgetBuilder.make(ui)
    .parent(root)
    .name("modalLayer")
    .rect(RectF(0, 0, 800, 600))
    .focusModalRoot(true)
    .build();
  assert(!pressTab(Keymod.lctrl, false));
  assert(m1.activeTab == 0);

  auto mModal = new TabsModel(["Basic", "Crop"], 0);
  TabControlBuilder bModal;
  bModal
    .name("modalTabs")
    .model(mModal)
    .ctrlTabSwitch(true)
    .build(ui, modal, RectF(0, 0, 200, 32));
  assert(pressTab(Keymod.lctrl, false));
  assert(mModal.activeTab == 1);
  assert(m1.activeTab == 0);

  // Nested keyScope focus affinity inside modal.
  auto innerScope = WidgetBuilder.make(ui)
    .parent(modal)
    .name("innerScope")
    .rect(RectF(0, 0, 200, 100))
    .build();
  auto innerChild = WidgetBuilder.make(ui)
    .parent(innerScope)
    .name("innerChild")
    .rect(RectF(0, 0, 100, 30))
    .focus(false)
    .build();
  auto mInner = new TabsModel(["I0", "I1"], 0);
  TabControlBuilder bInner;
  Widget innerTabs = bInner
    .name("innerTabs")
    .model(mInner)
    .ctrlTabSwitch(true)
    .keyScope(innerScope)
    .build(ui, innerScope, RectF(0, 0, 200, 32));
  assert(innerScope.components.keyEvents.target is innerTabs);

  ui.focusWidget(innerChild);
  assert(ui.getFocusedWidget() is innerChild);
  assert(pressTab(Keymod.lctrl, false));
  assert(mInner.activeTab == 1);
  assert(mModal.activeTab == 1);

  ui.releaseWidget(root);
}

// Verify buttonAutoWidth sets auto width (with optional minWidth) on horizontal
// strips, keeps it when joined, and falls back to fixed width on column strips.
unittest {
  import yguilib.widgets.test_fixture : RecordingUiSystem;

  auto ui = new RecordingUiSystem();
  registerTabControl(ui);
  auto view = findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName);
  assert(view !is null);

  TabControlStyle joinedStyle;
  joinedStyle.joined = true;
  auto rowModel = new TabsModel(["A", "Long Caption"], 0);
  TabControlBuilder bRow;
  Widget rowRoot = bRow
    .name("autoRowTabs")
    .model(rowModel)
    .style(joinedStyle)
    .buttonAutoWidth(42.0f, 28.0f)
    .build(ui, null, RectF(0, 0, 400, 28));
  Widget rowContainer = view.tabsContainer(rowRoot);
  auto rowProvider = rowContainer.components.widgetArray.provider;
  foreach (i; 0 .. 2) {
    rowProvider.addWidget(rowContainer);
    rowProvider.updateWidgetAt(rowContainer.getChildren()[i], i);
  }
  foreach (tab; rowContainer.getChildren()) {
    assert(tab.components.size.width.mode == SizingMode.auto_);
    assert(tab.components.size.minWidth == 42.0f);
    assert(tab.components.size.height.mode == SizingMode.fixed);
  }

  auto colModel = new TabsModel(["A", "B"], 0);
  TabControlBuilder bCol;
  Widget colRoot = bCol
    .name("autoColTabs")
    .model(colModel)
    .direction(FlexDirection.column)
    .buttonAutoWidth(42.0f, 28.0f)
    .build(ui, null, RectF(0, 0, 140, 200));
  Widget colContainer = view.tabsContainer(colRoot);
  auto colProvider = colContainer.components.widgetArray.provider;
  colProvider.addWidget(colContainer);
  colProvider.updateWidgetAt(colContainer.getChildren()[0], 0);
  auto colTab = colContainer.getChildren()[0];
  assert(colTab.components.size.width.mode == SizingMode.fixed);
  assert(colTab.components.size.height.value == 28.0f);
}

// Committing TabsModel updates TabControl and linked SwitcherModel via
// ModelStore and runQueuedEvents() with zero Kind.update events posted.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.uisystem : runQueuedEvents;

  auto ui = new UiSystemImpl(null);
  auto ctrl = registerTabControl(ui);
  ui.pushController(ctrl);
  auto view = findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName);
  auto tabsModel = new TabsModel(["One", "Two", "Three"], 0);
  auto swModel = new SwitcherModel();
  auto tabsHandle = ui.getModelStore().registerShared(tabsModel);
  auto swHandle = ui.getModelStore().registerShared(swModel);

  TabControlBuilder b;
  Widget tabRoot = b
    .modelHandle(tabsHandle)
    .switcherHandle(swHandle)
    .build(ui, null, RectF(0, 0, 400, 32));
  Widget tc = view.tabsContainer(tabRoot);
  tc.components.widgetArray.modelChanged = false;
  ui.takeQueuedForTest();

  tabsHandle.mutate((TabsModel m) {
    m.activeTab = 2;
  });
  const queued = ui.takeQueuedForTest();
  foreach (ev; queued) {
    assert(ev.getKind() != AppEvent.Kind.update);
  }
  runQueuedEvents(ui);
  assert(tc.components.widgetArray.modelChanged);
  assert(swModel.activeIndex == 2);

  ui.releaseWidget(tabRoot);
}
