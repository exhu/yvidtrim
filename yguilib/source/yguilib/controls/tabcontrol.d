/**
 * tabcontrol.d - Reusable model-driven TabControl widget tree, view, and
 * controller.
 */
module yguilib.controls.tabcontrol;

import std.algorithm.comparison : clamp, max, min;
import std.math.algebraic : abs;
import std.typecons : Nullable, Rebindable, rebindable;
import yguilib.controller : HandleResult;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.internal.common : EventChoice, applyWidgetInputEnabled,
  decArrowIcon, emitViewPayloadEvent, findArrowComposite, firstPositive,
  incArrowIcon, orDefault, registerWidgetViewPair;
import yguilib.controls.internal.composite_view : bindCompositeModel,
  ensureDefaultModelTracker, ensureViewWidgetRegistered, findEntry,
  findOwningView, entryField, resolveBuilderRegistry, assignBuilderModel,
  assignBuilderTracker, updateCompositeEntries;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId, EventIdMap, EventRegistry;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.events.payload : ViewEventDef;
import yguilib.internal.common : scopeRootFromRoot;
import yguilib.model : ModelTracker, VersionedModel;
import yguilib.render.render_types : PointF, RectF;
import yguilib.style : defaultTabGap, TabButtonStyle, TabControlStyle;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.button_comp : ButtonTrigger, applyButtonRestColors;
import yguilib.widgets.drawing_comp : applyBgAndBorderColors;
import yguilib.widgets.data_comp : WidgetArrayProvider;
import yguilib.widgets.icon_comp : VectorIcon;
import yguilib.widgets.internal.layout_axis : Axis;
import yguilib.widgets.layout_comp : AlignItems, BuilderSizeSpec, Dimension,
  FlexDirection, FluentBuilderSizing, JustifyContent, Size, SizingMode;
import yguilib.widgets.scroll_comp : ScrollableArea;
import yguilib.widgets.switcher_comp : SwitcherModel;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidgets;
import yguilib.widgets.widget_view : findWidgetView, WidgetViewBase,
  WidgetViewControllerBase;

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
  /// Default event emitted by TabControl when none is specified.
  ViewEventDef!TabIndex switched;
}

/// Registered name of TabControlWidgetView in UiRegistry.
enum tabControlWidgetViewName = "TabControlWidgetView";

/// Registered name of TabControlWidgetViewController in UiRegistry.
enum tabControlWidgetViewControllerName = "TabControlWidgetViewController";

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
    this.model = rebindable(model);
    this.style = style;
  }

  invariant {
    assert(model !is null);
    assert(ui !is null);
  }

  override void addWidget(Widget parent) {
    assert(parent !is null, "parent must not be null");
    const TabButtonStyle bs = style.button;
    ButtonBuilder b;
    b.name("tabButton")
      .text("")
      .fixedSize(bs.width, bs.height)
      .radius(bs.cornerRadius)
      .fontSize(bs.fontSize)
      .padding(bs.padding.top, bs.padding.left)
      .style(bs.pressStyleWith(bs.inactive))
      .border(bs.inactive.border, bs.borderWidth)
      .disabledColors(style.disabled)
      .captionTooltip()
      .trigger(ButtonTrigger.press)
      .action(ui.getEvents().set!TabControlEvents().buttonPress)
      .build(ui, parent, RectF(0, 0, bs.width, bs.height));
  }

  override void updateWidgetAt(Widget w, size_t index) {
    import std.format : format;

    assert(w !is null, "w must not be null");
    assert(index < model.tabNames.length, "tab index out of bounds");

    const bool isActive = (index == model.activeTab);
    if (!hasIndexedTabName(w.name, index)) {
      w.name = format("tabButton_%d", index);
    }
    const string caption = model.tabNames[index];
    if (w.components.textLabel !is null &&
        w.components.textLabel.caption != caption) {
      w.components.textLabel.caption = caption;
      w.update(WidgetUpdateScope.content);
    }
    applyButtonRestColors(
      w,
      isActive ? style.button.active : style.button.inactive
    );
  }

package(yguilib):
  void bindModel(const(TabsModel) newModel) {
    assert(newModel !is null, "newModel must not be null");
    model = rebindable(newModel);
  }

private:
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
  Rebindable!(const(TabsModel)) model;
  TabControlStyle style;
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
  /// Public tab switch event emitted on tab press; null suppresses emission.
  EventId event;
  /// Internal button-press event id translated by `TabControlWidgetView`.
  EventId pressEvent;
  /// Optional `SwitcherModel` tracker kept in sync with `activeTab`.
  Nullable!(ModelTracker!SwitcherModel) switcherTracker;
  /// When true, `Ctrl+Tab` / `Ctrl+Shift+Tab` cycles this `TabControl`.
  bool ctrlTabSwitch = false;
  /// Optional ancestor widget delimiting focus affinity for `Ctrl+Tab`
  /// (defaults to the `TabControl` root widget when null).
  Widget keyScope = null;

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

  /// Sets the public tab switch event emitted on tab press (null emits none).
  ref TabControlRegistration withEvent(EventId id) return {
    event = id;
    return this;
  }

  /// Sets the internal tab button press event id.
  ref TabControlRegistration withPressEvent(EventId id) return {
    pressEvent = id;
    return this;
  }

  /// Sets an optional `SwitcherModel` tracker kept in sync with `activeTab`.
  ref TabControlRegistration withSwitcherTracker(
    ref ModelTracker!SwitcherModel tracker
  ) return {
    assignBuilderTracker(switcherTracker, tracker);
    return this;
  }

  /// Enables or disables `Ctrl+Tab` / `Ctrl+Shift+Tab` tab cycling.
  ref TabControlRegistration withCtrlTabSwitch(bool enabled) return {
    ctrlTabSwitch = enabled;
    return this;
  }

  /// Sets the focus-affinity scope widget for `Ctrl+Tab` (may be null).
  ref TabControlRegistration withKeyScope(Widget scopeWidget) return {
    keyScope = scopeWidget;
    return this;
  }
}

/// Internal bookkeeping entry tracking composite TabControl parts.
private final class TabControlEntry {
  ModelTracker!TabsModel tracker;
  Nullable!(ModelTracker!SwitcherModel) switcherTracker;
  Widget leftBtn;
  Widget scrollViewport;
  Widget tabsContainer;
  Widget rightBtn;
  TabControlStyle style;
  FlexDirection direction;
  EventId event;
  EventId pressEvent;
  bool ctrlTabSwitch = false;
  Widget keyScope;
  float lastViewportMain = -1.0f;
  PointF lastContentSize = PointF(0.0f, 0.0f);
  PointF lastViewportSize = PointF(0.0f, 0.0f);
  bool viewDirty = false;
  /// Last `activeTab` observed from the model, used to detect changes.
  size_t lastActiveTab = size_t.max;
  /// True when the active tab must be scrolled into view as soon as tab
  /// button rects and viewport metrics are available.
  bool revealPending = false;

  this(ref ModelTracker!TabsModel tracker) {
    this.tracker = ModelTracker!TabsModel.from(tracker);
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
   * viewport containers.
   */
  void registerTabControl(
    Widget viewWidget,
    ref ModelTracker!TabsModel tracker,
    TabControlRegistration reg
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    ensureViewWidgetRegistered(this, viewWidget);
    auto entry = new TabControlEntry(tracker);
    entry.leftBtn = reg.leftBtn;
    entry.scrollViewport = reg.scrollViewport;
    entry.tabsContainer = reg.tabsContainer;
    entry.rightBtn = reg.rightBtn;
    entry.style = reg.style;
    entry.direction = reg.direction;
    entry.event = reg.event;
    entry.pressEvent = reg.pressEvent;
    entry.ctrlTabSwitch = reg.ctrlTabSwitch;
    entry.keyScope = reg.keyScope;
    if (!reg.switcherTracker.isNull) {
      entry.switcherTracker =
        ModelTracker!SwitcherModel.from(reg.switcherTracker.get);
    }
    entry.lastActiveTab = entry.tracker.getModel().activeTab;
    entry.revealPending = true;
    tabEntries[viewWidget] = entry;
    syncTabsCount(entry);
    syncLinkedSwitcher(entry);
  }

  /// Registers a TabControl with a raw `TabsModel` instance.
  void registerTabControlWithModel(
    Widget viewWidget,
    TabsModel model,
    TabControlRegistration reg
  ) {
    auto tracker = ModelTracker!TabsModel(model);
    registerTabControl(viewWidget, tracker, reg);
  }

  /**
   * Associates a `ModelTracker!TabsModel` with a TabControl root `viewWidget`.
   */
  void bindModel(Widget viewWidget, ref ModelTracker!TabsModel tracker) {
    assert(viewWidget !is null, "viewWidget must not be null");
    ensureViewWidgetRegistered(this, viewWidget);
    if (auto entry = findEntry(tabEntries, viewWidget)) {
      entry.tracker = ModelTracker!TabsModel.from(tracker);
      entry.lastActiveTab = entry.tracker.getModel().activeTab;
      entry.revealPending = true;
      syncTabsCount(entry);
      syncLinkedSwitcher(entry);
      return;
    }

    auto found = findArrowComposite(viewWidget);
    TabControlRegistration reg;
    reg.tabsContainer = viewWidget;
    if (!found.isNull) {
      auto parts = found.get();
      reg.leftBtn = parts.dec;
      reg.scrollViewport = parts.middle;
      reg.tabsContainer = parts.inner;
      reg.rightBtn = parts.inc;
    }
    if (viewWidget.components.flexContainer !is null) {
      reg.direction = viewWidget.components.flexContainer.direction;
    }
    registerTabControl(viewWidget, tracker, reg);
  }

  /**
   * Associates a `TabsModel` instance with a TabControl root `viewWidget`.
   */
  void bindModelWithModel(Widget viewWidget, TabsModel model) {
    bindCompositeModel(this, viewWidget, model);
  }

  override void unregisterViewWidget(Widget viewWidget) {
    tabEntries.remove(viewWidget);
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

  /// Returns the public tab-switch event for `viewWidget`, or the null id
  /// when public event emission is disabled.
  EventId event(Widget viewWidget) {
    return entryField!"event"(tabEntries, viewWidget);
  }

  /// Returns the number of tabs in the model bound to `viewWidget`, or 0.
  size_t tabsCount(Widget viewWidget) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(tabEntries, viewWidget);
    return (entry !is null) ? entry.tracker.getModel().tabNames.length : 0;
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
    if (tabIndex >= entry.tracker.getModel().tabNames.length) {
      return false;
    }
    if (entry.tracker.getModel().activeTab == tabIndex) {
      return false;
    }

    auto m = entry.tracker.edit();
    m.activeTab = tabIndex;
    entry.tracker.commit(m);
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
    const size_t count = entry.tracker.getModel().tabNames.length;
    if (count <= 1) {
      return Nullable!size_t.init;
    }
    const size_t cur = entry.tracker.getModel().activeTab % count;
    const size_t nextIdx = (step < 0)
      ? (cur + count - 1) % count
      : (cur + 1) % count;
    if (!selectTab(viewWidget, nextIdx)) {
      return Nullable!size_t.init;
    }
    return Nullable!size_t(nextIdx);
  }

  /**
   * Finds the eligible `ctrlTabSwitch`-enabled `TabControl` root widget within
   * `scopeRoot` (null = unscoped): first by walking `focused` up its parent
   * chain against each entry's `keyScope`, then topmost in `visibleWidgets`,
   * then last in `viewWidgets`.
   * `visibleWidgets`, `scopeRoot`, and `focused` are allowed to be null.
   */
  Widget findCtrlTabTarget(
    VisibleWidgets visibleWidgets,
    Widget scopeRoot,
    Widget focused
  ) {
    if (Widget byFocus = findCtrlTabByFocus(focused, scopeRoot)) {
      return byFocus;
    }
    foreach_reverse (ref vw; visibleWidgets) {
      if (isCtrlTabEligible(vw.widget, scopeRoot)) {
        return vw.widget;
      }
    }
    foreach_reverse (w; viewWidgets) {
      if (isCtrlTabEligible(w, scopeRoot)) {
        return w;
      }
    }
    return null;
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

  override bool update() {
    return updateCompositeEntries(tabEntries, (TabControlEntry entry) {
      const bool synced = syncTabsCount(entry);
      const bool switcherSynced = syncLinkedSwitcher(entry);
      const size_t active = entry.tracker.getModel().activeTab;
      if (active != entry.lastActiveTab) {
        entry.lastActiveTab = active;
        entry.revealPending = true;
      }
      if (entry.revealPending) {
        revealActiveTabForEntry(entry);
      }
      return synced || switcherSynced;
    });
  }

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

  Widget findCtrlTabByFocus(Widget focused, Widget scopeRoot) {
    for (Widget anc = focused; anc !is null; anc = anc.getParent()) {
      foreach_reverse (w; viewWidgets) {
        if (!isCtrlTabEligible(w, scopeRoot)) {
          continue;
        }
        auto entry = findEntry(tabEntries, w);
        Widget ks = (entry.keyScope !is null && !entry.keyScope.getReleased())
          ? entry.keyScope
          : w;
        if (anc is ks) {
          return w;
        }
      }
    }
    return null;
  }

  bool isCtrlTabEligible(Widget w, Widget scopeRoot) {
    if (w is null || w.getReleased() || !isEffectivelyVisible(w) ||
        !isEffectivelyEnabled(w)) {
      return false;
    }
    if (scopeRoot !is null && w !is scopeRoot && !w.isChildOf(scopeRoot)) {
      return false;
    }
    auto entry = findEntry(tabEntries, w);
    return entry !is null && entry.ctrlTabSwitch &&
      entry.tracker.getModel().tabNames.length > 1;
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
    const size_t idx = entry.tracker.getModel().activeTab;
    auto children = entry.tabsContainer.getChildren();
    if (children.length != entry.tracker.getModel().tabNames.length ||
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
    if (
      entry.tabsContainer is null ||
      entry.tabsContainer.components.widgetArray is null
    ) {
      return false;
    }
    auto wa = entry.tabsContainer.components.widgetArray;
    if (auto prov = cast(TabButtonsProvider) wa.provider) {
      prov.bindModel(entry.tracker.getModel());
    }
    wa.itemsCount = entry.tracker.getModel().tabNames.length;
    wa.modelChanged = true;
    entry.tabsContainer.update(WidgetUpdateScope.layout);
    return true;
  }

  static bool syncLinkedSwitcher(TabControlEntry entry) {
    assert(entry !is null, "entry must not be null");
    if (entry.switcherTracker.isNull) {
      return false;
    }
    const size_t activeTab = entry.tracker.getModel().activeTab;
    const auto sm = entry.switcherTracker.get.getModel();
    if (!sm.selectNone && sm.activeName.length == 0 &&
        sm.activeIndex == activeTab) {
      return false;
    }
    auto edit = entry.switcherTracker.get.edit();
    edit.selectIndex(activeTab);
    entry.switcherTracker.get.commit(edit);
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
    if (entry.leftBtn !is null && entry.leftBtn.visible != visible) {
      entry.leftBtn.visible = visible;
      entry.leftBtn.update(WidgetUpdateScope.layout);
    }
    if (entry.rightBtn !is null && entry.rightBtn.visible != visible) {
      entry.rightBtn.visible = visible;
      entry.rightBtn.update(WidgetUpdateScope.layout);
    }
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
    // ButtonSystem applies normal/disabled colours in postLayout.
    applyWidgetInputEnabled(entry.leftBtn, canScrollLeft);
    applyWidgetInputEnabled(entry.rightBtn, canScrollRight);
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
      return HandleResult.consumedView();
    }
    if (id == fEvents.scrollRight) {
      tcv.scrollNext(ev.getView().viewWidget);
      return HandleResult.consumedView();
    }
    if (id == fEvents.scrollChanged) {
      const val = ev.getView().payload.get!(ScrollableArea.AppEventViewValue)();
      tcv.handleScrollChanged(ev.getView().viewWidget, val);
      return HandleResult.consumedView();
    }
    if (id == fEvents.buttonPress) {
      const size_t tabIdx = ev.getView().payload.get!TabIndex().index;
      Widget root = ev.getView().viewWidget;
      if (tabIdx < tcv.tabsCount(root)) {
        tcv.selectTab(root, tabIdx);
        emitViewPayloadEvent(
          getUiSystem(), tcv.event(root), root, TabIndex(tabIdx)
        );
      }
      return HandleResult.consumedUpdate();
    }

    return super.handleEvent(ev);
  }

private:
  TabControlEvents fEvents;
}

/**
 * Fluent builder constructing a TabControl widget tree and wiring it to
 * `TabControlWidgetView` via `UiRegistry`.
 */
struct TabControlBuilder {
  ref TabControlBuilder name(string controlName) return {
    widgetName = controlName;
    return this;
  }

  ref TabControlBuilder model(TabsModel m) return {
    assignBuilderModel(tabsTracker, m);
    return this;
  }

  ref TabControlBuilder modelTracker(
    ref ModelTracker!TabsModel tracker
  ) return {
    assignBuilderTracker(tabsTracker, tracker);
    return this;
  }

  /// Binds an optional `SwitcherModel` tracker kept in sync with `activeTab`.
  ref TabControlBuilder switcherTracker(
    ref ModelTracker!SwitcherModel tracker
  ) return {
    assignBuilderTracker(fSwitcherTracker, tracker);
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
    return this;
  }

  ref TabControlBuilder style(in TabControlStyle s) return {
    btnStyle = s;
    return this;
  }

  mixin FluentBuilderSizing!TabControlBuilder;

  /**
   * Builds the TabControl composite Widget tree.
   *
   * Params:
   *   ui = Active UiSystem (must not be null).
   *   parent = Parent widget (allowed to be null for root/test widgets).
   *   rect = Initial rectangle of the TabControl container.
   *   registry = UiRegistry used to look up `TabControlWidgetView` (defaults
   *     to `ui` when null).
   */
  Widget build(
    UiSystem ui,
    Widget parent,
    RectF rect,
    UiRegistry registry
  ) {
    assert(ui !is null, "ui must not be null");
    registry = resolveBuilderRegistry(ui, registry);
    ensureDefaultModelTracker(tabsTracker, () => new TabsModel(null, 0));

    const ev = ui.getEvents().set!TabControlEvents();
    const targetEvent = fEvent.resolve(ui.getEvents(), ev.switched.id);
    EventIdMap renameMap;
    renameMap.set(ev.buttonPress, ev.buttonPress);
    renameMap.set(ev.scrollLeft, ev.scrollLeft);
    renameMap.set(ev.scrollRight, ev.scrollRight);
    renameMap.set(ev.scrollChanged, ev.scrollChanged);

    const Axis ax = Axis.of(flexDir);
    const string rootName = orDefault(widgetName, "tabControl");
    const Dimension defaultW = ax.isRow
      ? BuilderSizeSpec.fixedOrAuto(rect.width)
      : Dimension(btnStyle.button.width, SizingMode.fixed);
    const Dimension defaultH = ax.isRow
      ? Dimension(btnStyle.button.height, SizingMode.fixed)
      : BuilderSizeSpec.fixedOrAuto(rect.height);
    Size rootSize = fSizeSpec.resolve(defaultW, defaultH);
    const RectF initRect = BuilderSizeSpec.resolveInitialRect(rect, rootSize);

    Widget root = WidgetBuilder.make(ui)
      .parent(parent)
      .name(rootName)
      .rect(initRect)
      .component(rootSize)
      .flexDirection(flexDir)
      .gap(btnStyle.arrowGap)
      .justify(JustifyContent.start)
      .alignItems(flexAlign)
      .viewEvents(renameMap)
      .viewName(tabControlWidgetViewName)
      .build();

    buildAndRegisterParts(BuildPartsParams(
      ui, registry, root, rootName, initRect, ax, targetEvent, ev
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
    UiRegistry registry;
    Widget root;
    string rootName;
    RectF rect;
    Axis ax;
    EventId targetEvent;
    TabControlEvents ev;
  }

  struct ArrowButtonSpec {
    string name;
    float width;
    float height;
    VectorIcon icon;
    EventId event;
  }

  void buildAndRegisterParts(BuildPartsParams p) {
    const float arrowW = p.ax.isRow
      ? btnStyle.arrowButtonSize
      : btnStyle.button.width;
    const float arrowH = p.ax.isRow
      ? btnStyle.button.height
      : btnStyle.arrowButtonSize;
    auto leftBtn = buildArrowButton(p.ui, p.root, ArrowButtonSpec(
      p.rootName ~ "LeftBtn", arrowW, arrowH,
      p.ax.decArrowIcon(), p.ev.scrollLeft
    ));
    auto vpRes = buildViewport(
      p.ui, p.root, p.rootName, p.rect, p.ax, p.ev
    );
    auto rightBtn = buildArrowButton(p.ui, p.root, ArrowButtonSpec(
      p.rootName ~ "RightBtn", arrowW, arrowH,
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
      .withEvent(p.targetEvent)
      .withPressEvent(p.ev.buttonPress)
      .withCtrlTabSwitch(fCtrlTabSwitch)
      .withKeyScope(fKeyScope);
    if (!fSwitcherTracker.isNull) {
      reg.withSwitcherTracker(fSwitcherTracker.get);
    }
    registerBuiltTabControl(p.registry, p.root, reg);
  }

  Widget buildArrowButton(
    UiSystem ui,
    Widget root,
    in ArrowButtonSpec spec
  ) {
    const TabButtonStyle bs = btnStyle.button;
    ButtonBuilder b;
    return b.name(spec.name)
      .icon(spec.icon, btnStyle.arrowIcon)
      .fixedSize(spec.width, spec.height)
      .radius(bs.cornerRadius)
      .padding(btnStyle.arrowPadding.top, btnStyle.arrowPadding.left)
      .style(bs.pressStyleWith(bs.inactive))
      .border(bs.inactive.border, bs.borderWidth)
      .disabledColors(btnStyle.disabled)
      .trigger(ButtonTrigger.press)
      .repeat(btnStyle.arrowRepeat)
      .action(spec.event)
      .enabled(false)
      .visible(false)
      .focusable(false)
      .build(ui, root, RectF(0, 0, spec.width, spec.height));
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

    auto provider =
      new TabButtonsProvider(ui, tabsTracker.get.getModel(), btnStyle);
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
      .widgetArrayCount(tabsTracker.get.getModel().tabNames.length)
      .build();
    return ViewportBuildResult(scrollViewport, tabsContainer);
  }

  void registerBuiltTabControl(
    UiRegistry registry,
    Widget root,
    TabControlRegistration reg
  ) {
    if (auto tcv = findWidgetView!TabControlWidgetView(
        registry, tabControlWidgetViewName
      )) {
      tcv.registerTabControl(root, tabsTracker.get, reg);
    }
  }

  Nullable!(ModelTracker!TabsModel) tabsTracker;
  Nullable!(ModelTracker!SwitcherModel) fSwitcherTracker;
  EventChoice fEvent;
  bool fCtrlTabSwitch = false;
  Widget fKeyScope = null;
  FlexDirection flexDir = FlexDirection.row;
  float flexGap = defaultTabGap;
  JustifyContent flexJustify = JustifyContent.start;
  AlignItems flexAlign = AlignItems.center;
  TabControlStyle btnStyle;
  string widgetName = null;
}

/**
 * Built-in system synchronizing `TabControlWidgetView` in `update` and
 * `preLayout` (before `SwitcherSystem` and `DataSystem`) so external
 * `TabsModel` edits and linked `SwitcherModel` updates take effect on the
 * same frame.
 */
package(yguilib) final class TabControlSyncSystem : WidgetSystem {
public:
  /// Execution priority (before `SwitcherSystem` at -50 and `DataSystem` at 0).
  enum int tabControlSyncSystemPriority = -60;

  @disable this();

  this(TabControlWidgetView view) {
    assert(view !is null, "view must not be null");
    fView = view;
  }

  invariant {
    assert(fView !is null);
  }

  override int getPriority() const nothrow @safe {
    return tabControlSyncSystemPriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.event | SystemPhase.update | SystemPhase.preLayout;
  }

  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (event.getKind() != AppEvent.Kind.keyDown) {
      return SystemEventResult(false, false);
    }
    const AppEvent.KeyData k = event.getKeyData();
    if (!isCtrlTabKey(k)) {
      return SystemEventResult(false, false);
    }
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (h !is null && h.getCapturedWidget() !is null) {
      return SystemEventResult(false, false);
    }
    Widget scopeRoot = scopeRootFromRoot(ctx.root);
    if (ctx.root !is null && scopeRoot is null) {
      return SystemEventResult(false, false);
    }
    Widget focused = h !is null ? h.getFocusedWidget() : null;
    Widget target = fView.findCtrlTabTarget(
      ctx.visibleWidgets, scopeRoot, focused
    );
    if (target is null) {
      return SystemEventResult(false, false);
    }
    if (k.repeat) {
      return SystemEventResult(true, false);
    }
    const int step = (k.mod & Keymod.shift) != 0 ? -1 : 1;
    const auto nextIdx = fView.cycleTab(target, step);
    if (nextIdx.isNull) {
      return SystemEventResult(false, false);
    }
    if (h !is null) {
      const EventId evId = fView.event(target);
      if (!evId.isNull) {
        auto viewEv = ViewAppEventBuilder(evId)
          .widget(target)
          .viewWidget(target)
          .payload(TabIndex(nextIdx.get()))
          .build();
        h.sendAppEvent(viewEv);
      }
      h.sendAppEvent(AppEvent.makeNoRepeatUpdate());
    }
    return SystemEventResult(true, true);
  }

  override void update(ref WidgetSystemContext ctx) {
    fView.update();
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    if (fView.update()) {
      ctx.unclippedDirty = true;
    }
  }

private:
  static bool isCtrlTabKey(in AppEvent.KeyData k) nothrow @safe @nogc {
    if ((k.mod & Keymod.ctrl) == 0 ||
        (k.mod & (Keymod.alt | Keymod.gui)) != 0) {
      return false;
    }
    return k.key == Keycode.tab || k.scancode == Scancode.tab;
  }

  TabControlWidgetView fView;
}

/**
 * Registers a shared `TabControlWidgetView`,
 * `TabControlWidgetViewController`, and `TabControlSyncSystem` into `ui` and
 * links them together.
 */
TabControlWidgetViewController registerTabControl(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  auto ctrl = registerWidgetViewPair!(
    TabControlWidgetView,
    TabControlWidgetViewController
  )(ui);
  if (auto old = ui.findWidgetSystem!TabControlSyncSystem()) {
    ui.unregisterWidgetSystem(old);
  }
  if (auto tcv = findWidgetView!TabControlWidgetView(
      ui, tabControlWidgetViewName
    )) {
    ui.registerWidgetSystem(new TabControlSyncSystem(tcv));
  }
  return ctrl;
}

/**
 * Returns the sync `WidgetSystem` registered by `registerTabControl` in `ui`,
 * or null when none is registered.
 */
WidgetSystem tabControlSyncSystem(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  return ui.findWidgetSystem!TabControlSyncSystem();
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
    .build(ui, null, RectF(0, 0, 400, 32), null);

  assert(tabRoot !is null);
  assert(registeredView.isWidgetRegistered(tabRoot));
  assert(tabRoot.components.view !is null);
  assert(tabRoot.components.view.widgetViewName == tabControlWidgetViewName);
  assert(
    *tabRoot.components.view.renameIds.lookup(tcEv.buttonPress) ==
      tcEv.buttonPress
  );
  assert(
    registeredView.event(tabRoot) == ui.getEvents().find("customTabSwitch")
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
  assert(hr.effects.update);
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
  assert(ctrl.updateView());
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
  assert(hrRight.effects.view);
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
  assert(hrLeft.effects.view);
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
  assert(hrChange.effects.view);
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
    .build(ui, null, RectF(0, 0, 400, 32), null);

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
    ctrl.updateView();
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

// Tab and arrow buttons are ButtonBuilder buttons firing on press: default
// size, names, caption tooltip, active/inactive colours, and a headless
// ButtonSystem press sending the renamed, index-carrying event.
unittest {
  import yguilib.widgets.button_comp : ButtonComponent;
  import yguilib.widgets.internal.button_system : ButtonSystem;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost, RecordingUiSystem;
  import yguilib.widgets.layout_comp : SizingMode;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;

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
    .build(ui, null, RectF(0, 0, 600, 40), null);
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
    auto comp = tab.components.button;
    assert(comp !is null);
    assert(comp.trigger == ButtonTrigger.press);
    assert(!comp.repeat.enabled);
    assert(comp.actionEvent == tcEv.buttonPress);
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
  assert(activeTab.components.button.style.normal ==
    tabActiveColors);

  // Arrow buttons: press trigger with auto-repeat, built disabled and hidden
  assert(view.leftButton(tabRoot).components.icon.getIcon() ==
    Axis(true).decArrowIcon());
  assert(view.rightButton(tabRoot).components.icon.getIcon() ==
    Axis(true).incArrowIcon());
  foreach (arrow; [view.leftButton(tabRoot), view.rightButton(tabRoot)]) {
    auto comp = arrow.components.button;
    assert(comp !is null);
    assert(comp.trigger == ButtonTrigger.press);
    assert(comp.repeat.enabled);
    assert(comp.repeat == TabControlStyle.init.arrowRepeat);
    assert(arrow.components.textLabel.caption == "");
    assert(!arrow.inputEnabled && !arrow.visible);
    // Arrow buttons are not focusable; tabs are.
    assert(arrow.components.focus is null);
    assert(comp.style.normal == tabInactiveColors);
    assert(comp.style.disabled == TabControlStyle.init.disabled);
    assert(arrow.components.background.color ==
      TabControlStyle.init.disabled.bg);
  }
  assert(view.leftButton(tabRoot).components.button
    .actionEvent == tcEv.scrollLeft);
  assert(view.rightButton(tabRoot).components.button
    .actionEvent == tcEv.scrollRight);

  // Headless ButtonSystem: mouseButtonDown over tab 2 sends internal
  // buttonPress carrying the tab index
  auto host = new MockWidgetSystemHost();
  host.getWidgetViews().register(tabControlWidgetViewName, view);
  auto sys = new ButtonSystem();
  sys.onRegister(host);
  // Dynamically added tabs get their parentView on the next update pass.
  tabRoot.update(WidgetUpdateScope.parentView);
  Widget tab2 = tabsContainer.getChildren()[2];
  tab2.rect = RectF(296, 0, 138, 30);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(tab2, tab2.rect, false, RectF.init),
  ];
  auto down = AppEvent(AppEvent.Kind.mouseButtonDown);
  down.getMouse().x = 350;
  down.getMouse().y = 15;
  down.getMouse().button = 1;
  sys.handleEvent(down, ctx);
  assert(host.sentEvents.length == 1);
  AppEvent sent = host.sentEvents[0];
  assert(sent.getKind() == AppEvent.Kind.view);
  assert(sent.getView().id == tcEv.buttonPress);
  assert(sent.getView().widget is tab2);
  assert(sent.getView().viewWidget is tabRoot);
  assert(sent.getView().payload.get!TabIndex().index == 2);
  sys.onWidgetReleased(tab2);
  sys.onUnregister();

  // Controller consumes buttonPress, updates model, and queues public event;
  // provider swaps rest colours
  HandleResult hr = ctrl.handleEvent(sent);
  assert(hr.consume);
  assert(hr.effects.update);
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

// Covers bindModel rebinding, unregistered vertical fallback, controller
// super.handleEvent fallback, vertical mode, 0 tabs, and unknown child.
unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.test_fixture : RecordingUiSystem;

  auto ui = new RecordingUiSystem();
  const tcEv = ui.getEvents().set!TabControlEvents();
  auto ctrl = registerTabControl(ui);
  auto view = cast(TabControlWidgetView)
    ui.getWidgetViews().findByName(tabControlWidgetViewName);
  assert(view !is null);

  // 1. Rebinding a model with more tabs updates TabButtonsProvider
  auto m1 = new TabsModel(["One", "Two"], 0);
  TabControlBuilder b1;
  Widget root1 = b1
    .model(m1)
    .event(ui.getEvents().register("tabPicked"))
    .build(ui, null, RectF(0, 0, 500, 32), null);
  Widget tc1 = view.tabsContainer(root1);
  auto prov1 = tc1.components.widgetArray.provider;
  foreach (i; 0 .. 2) {
    prov1.addWidget(tc1);
    prov1.updateWidgetAt(tc1.getChildren()[i], i);
  }
  assert(tc1.getChildren()[0].components.textLabel.caption == "One");

  auto m2 = new TabsModel(["Alpha", "Beta", "Gamma", "Delta"], 2);
  auto t2 = ModelTracker!TabsModel(m2);
  view.bindModel(root1, t2);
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
  assert(m2.activeTab == 2);

  // 3. Unknown child widget press does not translate to tab 0
  Widget stranger = ui.makeWidget();
  AppEvent unknownChildEv = ViewAppEventBuilder(tcEv.buttonPress)
    .widget(stranger)
    .build();
  view.translateEventForViewWidget(unknownChildEv, root1);
  assert(unknownChildEv.getView().id == tcEv.buttonPress);
  HandleResult hrUnknown = ctrl.handleEvent(unknownChildEv);
  assert(!hrUnknown.consume);
  assert(m2.activeTab == 2);

  // 4. Zero-tab model safety
  auto emptyModel = new TabsModel([], 0);
  view.bindModelWithModel(root1, emptyModel);
  assert(tc1.components.widgetArray.itemsCount == 0);
  assert(!view.selectTab(root1, 0));
  assert(!view.revealActiveTab(root1));
  view.handleScrollChanged(
    root1,
    ScrollableArea.AppEventViewValue.pack(
      PointF(0, 28), PointF(500, 28), PointF(0, 0)
    )
  );
  ui.releaseWidget(root1);

  // 5. Vertical mode + unregistered fallback bindModel infers FlexDirection
  TabControlBuilder vb;
  Widget vRoot = vb
    .direction(FlexDirection.column)
    .buttonSize(100.0f, 30.0f)
    .gap(4.0f)
    .model(new TabsModel(["V0", "V1", "V2", "V3"], 0))
    .build(ui, null, RectF(0, 0, 100, 110), null);
  view.unregisterViewWidget(vRoot);
  assert(!view.isWidgetRegistered(vRoot));

  auto vm = new TabsModel(["Top", "Mid", "Bot", "End"], 3);
  auto vt = ModelTracker!TabsModel(vm);
  view.bindModel(vRoot, vt);
  assert(view.isWidgetRegistered(vRoot));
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
    .build(ui, null, RectF(0, 0, 400, 0), null);
  assert(rowRoot.components.size !is null);
  assert(rowRoot.components.size.width == Dimension(400.0f, SizingMode.fixed));
  assert(rowRoot.components.size.height == Dimension(28.0f, SizingMode.fixed));
  assert(rowRoot.rect.height == 28.0f);

  TabControlBuilder fracB;
  Widget fracRoot = fracB
    .buttonSize(110.0f, 26.0f)
    .fractionWidth(1.0f)
    .build(ui, null, RectF(), null);
  assert(fracRoot.components.size.width ==
    Dimension(1.0f, SizingMode.fraction));
  assert(fracRoot.components.size.height ==
    Dimension(26.0f, SizingMode.fixed));
  assert(fracRoot.rect.height == 26.0f);

  TabControlBuilder colB;
  Widget colRoot = colB
    .direction(FlexDirection.column)
    .buttonSize(130.0f, 30.0f)
    .build(ui, null, RectF(0, 0, 0, 220), null);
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
    .build(ui, null, RectF(0, 0, 400, 32), null);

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

  // Sync system updates widgetArray and button visuals reflect tab 2.
  WidgetSystemContext ctx;
  tabControlSyncSystem(ui).preLayout(ctx);
  foreach (i, child; tc.getChildren()) {
    prov.updateWidgetAt(child, i);
  }
  assert(tc.getChildren()[0].components.background.color == tabInactiveBg);
  assert(tc.getChildren()[2].components.background.color == tabActiveBg);

  ui.releaseWidget(tabRoot);
}

// External TabsModel edits sync in TabControlSyncSystem.preLayout before
// SwitcherSystem, updating linked SwitcherModel on the same frame.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.internal.switcher_system : SwitcherSystem;
  import yguilib.widgets.switcher_comp : SwitcherComponent;

  auto ui = new UiSystemImpl(null);
  registerTabControl(ui);
  auto syncSys = tabControlSyncSystem(ui);
  assert(syncSys !is null);
  assert(
    syncSys.getPriority() == TabControlSyncSystem.tabControlSyncSystemPriority
  );
  assert(syncSys.getPriority() < SwitcherSystem.switcherSystemPriority);
  assert(
    syncSys.getPhases() ==
      (SystemPhase.event | SystemPhase.update | SystemPhase.preLayout)
  );

  auto tabsModel = new TabsModel(["One", "Two", "Three"], 1);
  auto tabsTracker = ModelTracker!TabsModel(tabsModel);
  auto switcherModel = new SwitcherModel();
  switcherModel.selectNone = true;
  auto switcherTracker = ModelTracker!SwitcherModel(switcherModel);

  TabControlBuilder b;
  Widget tabRoot = b
    .modelTracker(tabsTracker)
    .switcherTracker(switcherTracker)
    .build(ui, null, RectF(0, 0, 400, 32), null);

  // Registration immediately syncs SwitcherModel to initial activeTab = 1.
  assert(!switcherModel.selectNone);
  assert(switcherModel.activeName.length == 0);
  assert(switcherModel.activeIndex == 1);

  Widget switcherBox = WidgetBuilder.make(ui)
    .name("switcherBox")
    .rect(RectF(0, 0, 400, 200))
    .component(new SwitcherComponent(
      ModelTracker!SwitcherModel.from(switcherTracker)
    ))
    .build();
  Widget p0 = WidgetBuilder.make(ui).parent(switcherBox).name("p0").build();
  Widget p1 = WidgetBuilder.make(ui).parent(switcherBox).name("p1").build();
  Widget p2 = WidgetBuilder.make(ui).parent(switcherBox).name("p2").build();

  auto swSys = new SwitcherSystem();
  WidgetSystemContext ctx;
  ctx.root = switcherBox;
  syncSys.preLayout(ctx);
  swSys.preLayout(ctx);
  assert(!p0.visible && p1.visible && !p2.visible);

  // External TabsModel edit -> TabControlSyncSystem.preLayout syncs
  // SwitcherModel and flags unclippedDirty; SwitcherSystem flips visibility
  // on the same frame.
  auto view = findWidgetView!TabControlWidgetView(ui, tabControlWidgetViewName);
  Widget tc = view.tabsContainer(tabRoot);
  tc.components.widgetArray.modelChanged = false;
  auto m = tabsTracker.edit();
  m.activeTab = 2;
  tabsTracker.commit(m);

  ctx.unclippedDirty = false;
  syncSys.preLayout(ctx);
  assert(ctx.unclippedDirty);
  assert(tc.components.widgetArray.modelChanged);
  assert(switcherModel.activeIndex == 2);
  swSys.preLayout(ctx);
  assert(!p0.visible && !p1.visible && p2.visible);

  // No-op preLayout leaves unclippedDirty false.
  ctx.unclippedDirty = false;
  syncSys.preLayout(ctx);
  assert(!ctx.unclippedDirty);

  ui.releaseWidget(switcherBox);
  ui.releaseWidget(tabRoot);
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
    .build(ui, null, RectF(0, 0, 400, 32), null);

  assert(view.event(tabRoot).isNull);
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

  ui.releaseWidget(tabRoot);
}

// Ctrl+Tab / Ctrl+Shift+Tab switching: opt-in default, wrap-around, repeat
// suppression, modifier filtering, modal scoping, captured mode, and keyScope.
unittest {
  import yguilib.widgets.test_fixture : MockWidgetSystemHost,
    RecordingUiSystem;

  auto ui = new RecordingUiSystem();
  const customEv = ui.getEvents().register("test.tabcontrol.ctrlTab");
  registerTabControl(ui);
  auto syncSys = tabControlSyncSystem(ui);
  assert(syncSys !is null);
  auto host = new MockWidgetSystemHost();
  syncSys.onRegister(host);

  AppEvent keyDown(Keycode kc, Scancode sc, ushort mod, bool rep) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, kc, sc, mod, rep)
    );
  }

  auto root = WidgetBuilder.make(ui)
    .name("winRoot")
    .rect(RectF(0, 0, 800, 600))
    .build();

  // Default opt-out TabControl does not consume Ctrl+Tab.
  auto optOutModel = new TabsModel(["A", "B"], 0);
  TabControlBuilder bOut;
  Widget optOut = bOut
    .name("optOut")
    .model(optOutModel)
    .build(ui, root, RectF(0, 0, 200, 32), null);

  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.root = root;
  assert(
    !syncSys.handleEvent(
      keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl, false), ctx
    ).consumed
  );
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
    .build(ui, root, RectF(0, 0, 300, 32), null);

  // Plain Tab, Shift+Tab, Ctrl+Alt+Tab, Ctrl+Gui+Tab are ignored.
  assert(!syncSys.handleEvent(keyDown(Keycode.tab, Scancode.tab, 0, false),
    ctx).consumed);
  assert(!syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lshift, false), ctx).consumed);
  assert(!syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl | Keymod.lalt, false),
    ctx).consumed);
  assert(!syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl | Keymod.lgui, false),
    ctx).consumed);

  // Ctrl+Tab advances 0 -> 1 -> 2 -> 0 and emits public event + update.
  auto r1 = syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl, false), ctx
  );
  assert(r1.consumed && r1.requestUpdateView);
  assert(m1.activeTab == 1 && sw1.activeIndex == 1);
  assert(host.sentEvents.length == 2);
  assert(host.sentEvents[0].getKind() == AppEvent.Kind.view);
  assert(host.sentEvents[0].getView().id == customEv);
  assert(host.sentEvents[0].getView().viewWidget is tc1);
  assert(host.sentEvents[0].getView().payload.get!TabIndex().index == 1);
  assert(host.sentEvents[1].getKind() == AppEvent.Kind.update);
  host.sentEvents = null;

  // Auto-repeat Ctrl+Tab is consumed without switching.
  auto rRep = syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl, true), ctx
  );
  assert(rRep.consumed && !rRep.requestUpdateView);
  assert(m1.activeTab == 1);
  assert(host.sentEvents.length == 0);

  // Ctrl+Shift+Tab rewinds 1 -> 0 -> 2.
  assert(syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.rctrl | Keymod.lshift, false),
    ctx
  ).consumed);
  assert(m1.activeTab == 0 && sw1.activeIndex == 0);
  assert(syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl | Keymod.rshift, false),
    ctx
  ).consumed);
  assert(m1.activeTab == 2 && sw1.activeIndex == 2);
  assert(syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl, false), ctx
  ).consumed);
  assert(m1.activeTab == 0 && sw1.activeIndex == 0);

  // Captured mode suppresses Ctrl+Tab switching.
  host.capturedWidget = optOut;
  assert(!syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl, false), ctx
  ).consumed);
  assert(m1.activeTab == 0);
  host.capturedWidget = null;

  // Modal root blocks background TabControl and routes to modal TabControl.
  auto modal = WidgetBuilder.make(ui)
    .parent(root)
    .name("modalLayer")
    .rect(RectF(0, 0, 800, 600))
    .focusModalRoot(true)
    .build();
  assert(!syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl, false), ctx
  ).consumed);
  assert(m1.activeTab == 0);

  auto mModal = new TabsModel(["Basic", "Crop"], 0);
  TabControlBuilder bModal;
  bModal
    .name("modalTabs")
    .model(mModal)
    .ctrlTabSwitch(true)
    .build(ui, modal, RectF(0, 0, 200, 32), null);
  assert(syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl, false), ctx
  ).consumed);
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
    .build();
  auto mInner = new TabsModel(["I0", "I1"], 0);
  TabControlBuilder bInner;
  bInner
    .name("innerTabs")
    .model(mInner)
    .ctrlTabSwitch(true)
    .keyScope(innerScope)
    .build(ui, innerScope, RectF(0, 0, 200, 32), null);

  host.focusWidget(innerChild);
  assert(syncSys.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl, false), ctx
  ).consumed);
  assert(mInner.activeTab == 1);
  assert(mModal.activeTab == 1);

  syncSys.onUnregister();
  ui.releaseWidget(root);
}
