/**
 * tabcontrol.d - Reusable model-driven TabControl widget tree, view, and
 * controller.
 */
module yguilib.controls.tabcontrol;

import std.algorithm.comparison : clamp, max, min;
import std.math.algebraic : abs;
import std.typecons : Nullable, Rebindable, rebindable;
import yguilib.controller : HandleResult;
import yguilib.controls.button : ButtonBuilder, ButtonRepeat, ButtonStyle,
  ButtonTrigger, applyButtonRestColors;
import yguilib.common : WidgetColors;
import yguilib.controls.common : applyWidgetInputEnabled,
  defaultDisabledColors, findArrowComposite, findWidgetView, firstPositive,
  orDefault, registerWidgetViewPair;
import yguilib.controls.composite_view : bindCompositeModel,
  ensureDefaultModelTracker, ensureViewWidgetRegistered, findEntry,
  findOwningView, entryField, resolveBuilderRegistry, assignBuilderModel,
  assignBuilderTracker, updateCompositeEntries;
import yguilib.controls.internal.axis : Axis;
import yguilib.events : AppEvent;
import yguilib.events.event_id : EventId, EventIdMap, EventRegistry;
import yguilib.model : ModelTracker, VersionedModel;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.data_components : WidgetArrayProvider;
import yguilib.widget.layout_components : AlignItems, FlexDirection, Insets,
  JustifyContent;
import yguilib.widget.scroll_components : ScrollableArea;
import yguilib.widget.widget_view : WidgetViewBase, WidgetViewControllerBase;

/// Internal press event name emitted by individual tab button children
/// before translation by TabControlWidgetView.
enum tabButtonPressEvent = "tabBtnPress";

/// Internal view event emitted when clicking the left scroll button.
enum tabScrollLeftEvent = "tabScrollLeft";

/// Internal view event emitted when clicking the right scroll button.
enum tabScrollRightEvent = "tabScrollRight";

/// Internal view event emitted by ScrollableArea on scroll/layout changes.
enum tabScrollChangedEvent = "tabScrollChanged";

/// Temporary old name of `TabControlEvents.switched` (alias; removed with
/// the string names).
enum defaultTabControlEventName = "pageTabSwitch";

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
  EventId switched;
}

/// Registers `TabControlEvents` in `registry` and the temporary aliases of
/// the old string constants (removed with the string names).
void registerTabControlEvents(EventRegistry registry) {
  const ev = registry.registerSet!TabControlEvents("yguilib.tabcontrol");
  registry.registerAlias(tabButtonPressEvent, ev.buttonPress);
  registry.registerAlias(tabScrollLeftEvent, ev.scrollLeft);
  registry.registerAlias(tabScrollRightEvent, ev.scrollRight);
  registry.registerAlias(tabScrollChangedEvent, ev.scrollChanged);
  registry.registerAlias(defaultTabControlEventName, ev.switched);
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

/// Default visual dimensions and font metrics for header tab buttons.
enum defaultTabButtonWidth = 138.0f;
enum defaultTabButtonHeight = 30.0f;
enum defaultTabButtonRadius = 4.0f;
enum defaultTabButtonFontSize = 13.0f;

/// Visual colors for active and inactive tab buttons.
enum tabActiveBg = ColorF(0.20f, 0.45f, 0.85f, 1.0f);
enum tabActiveBorder = ColorF(0.40f, 0.70f, 1.0f, 1.0f);
enum tabActiveText = ColorF(1.0f, 1.0f, 1.0f, 1.0f);

enum tabInactiveBg = ColorF(0.16f, 0.18f, 0.23f, 1.0f);
enum tabInactiveBorder = ColorF(0.30f, 0.35f, 0.45f, 1.0f);
enum tabInactiveText = ColorF(0.80f, 0.85f, 0.95f, 1.0f);

/// Color triplets for active and inactive tab button states.
enum tabActiveColors = WidgetColors(
  tabActiveBg,
  tabActiveBorder,
  tabActiveText
);
enum tabInactiveColors = WidgetColors(
  tabInactiveBg,
  tabInactiveBorder,
  tabInactiveText
);

/// Visual styling and sizing configuration for tab buttons.
struct TabButtonStyle {
  float width = defaultTabButtonWidth;
  float height = defaultTabButtonHeight;
  float cornerRadius = defaultTabButtonRadius;
  float fontSize = defaultTabButtonFontSize;
  Insets padding = Insets(5, 8, 5, 8);
  WidgetColors active = tabActiveColors;
  WidgetColors inactive = tabInactiveColors;
  /// Pressed colours, press timing and caption sink of tab and arrow
  /// buttons (`normal` is replaced by `active` / `inactive`).
  ButtonStyle press = ButtonStyle.init;

  /// Returns `press` with its resting colours replaced by `normal`.
  ButtonStyle pressStyleWith(in WidgetColors normal) const {
    ButtonStyle s = press;
    s.normal = normal;
    return s;
  }
}

/// Visual styling and sizing configuration for buttons inside a TabControl.
struct TabControlStyle {
  TabButtonStyle button;
  WidgetColors disabled = defaultDisabledColors;
  float arrowButtonSize = 26.0f;
  float arrowGap = 6.0f;
  /// Auto-repeat of the scroll arrows while held (tab buttons never repeat).
  ButtonRepeat arrowRepeat = ButtonRepeat(true);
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
      .border(bs.inactive.border, 1.0f)
      .disabledColors(style.disabled)
      .captionTooltip()
      .trigger(ButtonTrigger.press)
      .action(ui.events().set!TabControlEvents().buttonPress)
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
  /// Translated tab switch event; null = `TabControlEvents.switched`.
  EventId event;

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

  /// Sets the translated tab switch event, the target the root's
  /// ViewComponent renames the tab button press to (null =
  /// `TabControlEvents.switched`).
  ref TabControlRegistration withEvent(EventId id) return {
    event = id;
    return this;
  }
}

/// Internal bookkeeping entry tracking composite TabControl parts.
private final class TabControlEntry {
  ModelTracker!TabsModel tracker;
  Widget leftBtn;
  Widget scrollViewport;
  Widget tabsContainer;
  Widget rightBtn;
  TabControlStyle style;
  FlexDirection direction;
  EventId event;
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
 * `AppEvent.view.value[0]`, driving scroll navigation buttons, and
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
    entry.lastActiveTab = entry.tracker.model.activeTab;
    entry.revealPending = true;
    tabEntries[viewWidget] = entry;
    syncTabsCount(entry);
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
      entry.lastActiveTab = entry.tracker.model.activeTab;
      entry.revealPending = true;
      syncTabsCount(entry);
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

  /// Returns the configured tab-switch event for `viewWidget`, or the null
  /// id (also when the default `TabControlEvents.switched` applies).
  EventId event(Widget viewWidget) {
    return entryField!"event"(tabEntries, viewWidget);
  }

  /**
   * Translates a child tab button's press event to the custom event
   * configured on `viewWidget.components.view.renameIds` and puts the
   * clicked button's tab index into `sourceEvent.view.value[0]`. The press
   * is the source event that is renamed to the registered tab-switch event.
   */
  override void translateEventForViewWidget(
    ref AppEvent sourceEvent,
    Widget viewWidget
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    if (isTabPress(sourceEvent, viewWidget)) {
      bool found = false;
      size_t tabIndex = 0;
      const Widget clickedBtn = sourceEvent.view.widget;
      auto entry = findEntry(tabEntries, viewWidget);
      Widget container = (entry !is null && entry.tabsContainer !is null)
        ? entry.tabsContainer
        : viewWidget;

      foreach (i, child; container.children) {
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
      sourceEvent.view.value[0] = cast(ulong) tabIndex;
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
    if (tabIndex >= entry.tracker.model.tabNames.length) {
      return false;
    }
    if (entry.tracker.model.activeTab == tabIndex) {
      return false;
    }

    auto m = entry.tracker.edit();
    m.activeTab = tabIndex;
    entry.tracker.commit(m);
    entry.viewDirty = true;
    return true;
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
      const size_t active = entry.tracker.model.activeTab;
      if (active != entry.lastActiveTab) {
        entry.lastActiveTab = active;
        entry.revealPending = true;
      }
      if (entry.revealPending) {
        revealActiveTabForEntry(entry);
      }
      return synced;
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
    const size_t idx = entry.tracker.model.activeTab;
    auto children = entry.tabsContainer.children;
    if (children.length != entry.tracker.model.tabNames.length ||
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
      prov.bindModel(entry.tracker.model);
    }
    wa.itemsCount = entry.tracker.model.tabNames.length;
    wa.modelChanged = true;
    return true;
  }

  /// True when `ev` is renamed by `viewWidget`'s ViewComponent to the
  /// tab-switch event registered for it.
  bool isTabPress(in AppEvent ev, Widget viewWidget) {
    auto entry = findEntry(tabEntries, viewWidget);
    auto view = viewWidget.components.view;
    if (entry is null || entry.event.isNull || view is null) {
      return false;
    }
    const target = view.renameIds.lookup(ev.view.id);
    return target !is null && *target == entry.event;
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

    foreach (child; tabsContainer.children) {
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
      (sa !is null) ? ax.mainCoord(sa.contentSize) : 0.0f,
      ax.mainCoord(entry.lastContentSize),
      (entry.tabsContainer !is null)
        ? ax.mainSize(entry.tabsContainer.rect)
        : 0.0f
    );
    const float viewportMain = firstPositive(
      (sa !is null) ? ax.mainCoord(sa.viewportSize) : 0.0f,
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
    const float caMain = ax.mainSize(viewWidget.contentArea());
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
    fEvents = uiSystem.events().set!TabControlEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.kind != AppEvent.Kind.view || ev.view.viewWidget is null) {
      return super.handleEvent(ev);
    }

    auto tcv = findOwningView!TabControlWidgetView(views, ev.view.viewWidget);
    if (tcv is null) {
      return super.handleEvent(ev);
    }

    const id = ev.view.id;
    if (id == fEvents.scrollLeft) {
      tcv.scrollPrev(ev.view.viewWidget);
      return HandleResult(HandleResult.Result.updateView, true);
    }
    if (id == fEvents.scrollRight) {
      tcv.scrollNext(ev.view.viewWidget);
      return HandleResult(HandleResult.Result.updateView, true);
    }
    if (id == fEvents.scrollChanged) {
      auto val = ScrollableArea.AppEventViewValue.fromRaw(ev.view.value);
      tcv.handleScrollChanged(ev.view.viewWidget, val);
      return HandleResult(HandleResult.Result.updateView, true);
    }
    const configured = tcv.event(ev.view.viewWidget);
    if (id == (configured.isNull ? fEvents.switched : configured)) {
      const size_t tabIdx = cast(size_t) ev.view.value[0];
      tcv.selectTab(ev.view.viewWidget, tabIdx);
      return HandleResult(HandleResult.Result.updateView, false);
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

  /// Sets the tab switch event (default `TabControlEvents.switched`).
  ref TabControlBuilder event(EventId id) return {
    eventId = id;
    return this;
  }

  /// Temporary string form of `event` (removed with the string names): the
  /// name must be registered when built; empty selects the default.
  ref TabControlBuilder event(string customEventName) return {
    eventName = customEventName;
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

    const ev = ui.events().set!TabControlEvents();
    const targetEvent = ui.events().resolveId(
      eventId, eventName, ev.switched
    );
    EventIdMap renameMap;
    renameMap.set(ev.buttonPress, targetEvent);
    renameMap.set(ev.scrollLeft, ev.scrollLeft);
    renameMap.set(ev.scrollRight, ev.scrollRight);
    renameMap.set(ev.scrollChanged, ev.scrollChanged);

    const Axis ax = Axis.of(flexDir);
    const string rootName = orDefault(widgetName, "tabControl");

    Widget root = WidgetBuilder.make(ui)
      .parent(parent)
      .name(rootName)
      .rect(rect)
      .flexDirection(flexDir)
      .gap(btnStyle.arrowGap)
      .justify(JustifyContent.start)
      .alignItems(flexAlign)
      .viewEvents(renameMap)
      .viewName(tabControlWidgetViewName)
      .build();

    buildAndRegisterParts(BuildPartsParams(
      ui, registry, root, rootName, rect, ax, targetEvent, ev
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
    string label;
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
      p.ax.decArrow(), p.ev.scrollLeft
    ));
    auto vpRes = buildViewport(
      p.ui, p.root, p.rootName, p.rect, p.ax, p.ev
    );
    auto rightBtn = buildArrowButton(p.ui, p.root, ArrowButtonSpec(
      p.rootName ~ "RightBtn", arrowW, arrowH,
      p.ax.incArrow(), p.ev.scrollRight
    ));

    p.root.update(WidgetUpdateScope.parentView);
    auto reg = TabControlRegistration()
      .withLeftButton(leftBtn)
      .withScrollViewport(vpRes.scrollViewport)
      .withTabsContainer(vpRes.tabsContainer)
      .withRightButton(rightBtn)
      .withStyle(btnStyle)
      .withDirection(flexDir)
      .withEvent(p.targetEvent);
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
      .text(spec.label)
      .fixedSize(spec.width, spec.height)
      .radius(bs.cornerRadius)
      .fontSize(bs.fontSize)
      .padding(2.0f, 4.0f)
      .style(bs.pressStyleWith(bs.inactive))
      .border(bs.inactive.border, 1.0f)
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
      .sizeComponent(ax.fillMainFixedCross(crossSize))
      .minWidth(1.0f)
      .minHeight(1.0f)
      .scrollableArea()
      .scrollOffset(0.0f, 0.0f)
      .onScrollChanged(ev.scrollChanged)
      .clipChildren(true)
      .build();

    auto provider = new TabButtonsProvider(ui, tabsTracker.get.model, btnStyle);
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
      .widgetArrayCount(tabsTracker.get.model.tabNames.length)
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
  EventId eventId;
  string eventName = null;
  FlexDirection flexDir = FlexDirection.row;
  float flexGap = 10.0f;
  JustifyContent flexJustify = JustifyContent.start;
  AlignItems flexAlign = AlignItems.center;
  TabControlStyle btnStyle;
  string widgetName = null;
}

/**
 * Registers a shared `TabControlWidgetView` and
 * `TabControlWidgetViewController` into `ui` and links them together.
 */
TabControlWidgetViewController registerTabControl(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  return registerWidgetViewPair!(
    TabControlWidgetView,
    TabControlWidgetViewController
  )(ui);
}

unittest {
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  const tcEv = ui.events().set!TabControlEvents();
  auto ctrl = registerTabControl(ui);
  assert(ctrl !is null);

  auto registeredView = cast(TabControlWidgetView)
    ui.widgetViews.findByName(tabControlWidgetViewName);
  assert(registeredView !is null);
  assert(
    ui.widgetViewControllers.findByName(tabControlWidgetViewControllerName)
      is ctrl
  );

  auto model = new TabsModel(["Overview", "Audio", "Video"], 0);
  auto tracker = ModelTracker!TabsModel(model);

  TabControlBuilder builder;
  Widget tabRoot = builder
    .modelTracker(tracker)
    .event(ui.events().register("customTabSwitch"))
    .buttonSize(120.0f, 28.0f)
    .gap(8.0f)
    .build(ui, null, RectF(0, 0, 400, 32), null);

  assert(tabRoot !is null);
  assert(registeredView.isWidgetRegistered(tabRoot));
  assert(tabRoot.components.view !is null);
  assert(tabRoot.components.view.widgetViewName == tabControlWidgetViewName);
  assert(
    *tabRoot.components.view.renameIds.lookup(tcEv.buttonPress) ==
      ui.events().find("customTabSwitch")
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
  foreach (i, child; tabsContainer.children) {
    provider.updateWidgetAt(child, i);
  }
  assert(tabsContainer.children.length == 3);
  assert(tabsContainer.children[0].components.textLabel.caption == "Overview");
  assert(tabsContainer.children[0].components.background.color == tabActiveBg);
  assert(tabsContainer.children[2].components.textLabel.caption == "Video");
  assert(
    tabsContainer.children[2].components.background.color == tabInactiveBg
  );

  // Layout positions for child tab buttons:
  // Tab 0: x=0, w=120
  // Tab 1: x=128, w=120
  // Tab 2: x=256, w=120 -> content width = 376
  tabsContainer.children[0].rect = RectF(0, 0, 120, 28);
  tabsContainer.children[1].rect = RectF(128, 0, 120, 28);
  tabsContainer.children[2].rect = RectF(256, 0, 120, 28);

  // 1. Verify fitting state: content 376 <= 400 -> buttons remain hidden
  auto fitVal = ScrollableArea.AppEventViewValue.fromRaw(
    ScrollableArea.AppEventViewValue.pack(
      PointF(376, 28),
      PointF(400, 28),
      PointF(0, 0)
    )
  );
  registeredView.handleScrollChanged(tabRoot, fitVal);
  assert(!leftBtn.visible);
  assert(!rightBtn.visible);

  // 2. Translate press event on child button index 2
  AppEvent rawEv = ViewAppEventBuilder(tcEv.buttonPress)
    .widget(tabsContainer.children[2])
    .build();
  registeredView.translateEventForViewWidget(rawEv, tabRoot);
  assert(rawEv.view.id == ui.events().find("customTabSwitch"));
  assert(rawEv.view.viewWidget is tabRoot);
  assert(rawEv.view.value[0] == 2);

  // Controller handles translated event without consuming it, updates model,
  // and requests updateView
  HandleResult hr = ctrl.handleEvent(rawEv);
  assert(hr.result == HandleResult.Result.updateView);
  assert(!hr.consume);
  assert(model.activeTab == 2);

  // View update marks widgetArray.modelChanged
  tabsContainer.components.widgetArray.modelChanged = false;
  assert(ctrl.updateView());
  assert(tabsContainer.components.widgetArray.modelChanged);

  // Re-apply provider update to verify button highlight switched to index 2
  foreach (i, child; tabsContainer.children) {
    provider.updateWidgetAt(child, i);
  }
  assert(
    tabsContainer.children[0].components.background.color == tabInactiveBg
  );
  assert(tabsContainer.children[2].components.background.color == tabActiveBg);

  // 3. Overflow state: tabs exceed container (e.g. content 500 > viewport 336)
  auto overflowVal = ScrollableArea.AppEventViewValue.fromRaw(
    ScrollableArea.AppEventViewValue.pack(
      PointF(500, 28),
      PointF(336, 28),
      PointF(0, 0)
    )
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
  assert(rightEv.view.id == tcEv.scrollRight);
  HandleResult hrRight = ctrl.handleEvent(rightEv);
  assert(hrRight.result == HandleResult.Result.updateView);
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
  assert(hrLeft.result == HandleResult.Result.updateView);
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
    .valueArray(resizeVal)
    .build();
  registeredView.translateEventForViewWidget(changeEv, tabRoot);
  HandleResult hrChange = ctrl.handleEvent(changeEv);
  assert(hrChange.result == HandleResult.Result.updateView);
  assert(hrChange.consume);

  // Tab 0 is at 0 (dist 70), Tab 1 is at 128 (dist 58). Nearest is 128!
  assert(sa.offset.x == 128.0f);

  // 7. Verify releaseWidget unregisters tabRoot from view and releases tree
  ui.releaseWidget(tabRoot);
  assert(!registeredView.isWidgetRegistered(tabRoot));
  assert(registeredView.leftButton(tabRoot) is null);
  assert(tabRoot.released);
  assert(tabsContainer.released);
}

// Active tab changed through the model (e.g. keyboard page switching)
// scrolls the tab strip so the active tab is fully visible.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  const tcEv = ui.events().set!TabControlEvents();
  auto ctrl = registerTabControl(ui);
  auto view = cast(TabControlWidgetView)
    ui.widgetViews.findByName(tabControlWidgetViewName);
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
    provider.updateWidgetAt(tabsContainer.children[i], i);
    // Origins 0, 128, 256, 384, 512 -> content width 632
    tabsContainer.children[i].rect = RectF(i * 128.0f, 0, 120, 28);
  }

  // Overflow: viewport 336 -> maxScroll = 632 - 336 = 296
  void reportLayout() {
    view.handleScrollChanged(
      tabRoot,
      ScrollableArea.AppEventViewValue.fromRaw(
        ScrollableArea.AppEventViewValue.pack(
          PointF(632, 28),
          PointF(336, 28),
          sa.offset
        )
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
  import yguilib.controls.button : ButtonComponent, ButtonSystem;
  import yguilib.controls.testing : DummyWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widget.layout_components : SizingMode;
  import yguilib.widget.system : WidgetSystemContext;
  import yguilib.widget.visible : VisibleWidget;

  auto ui = new UiSystemImpl(null);
  const tcEv = ui.events().set!TabControlEvents();
  auto ctrl = registerTabControl(ui);
  auto view = cast(TabControlWidgetView)
    ui.widgetViews.findByName(tabControlWidgetViewName);
  assert(view !is null);

  auto model = new TabsModel(["One", "Two", "Three"], 1);
  auto tracker = ModelTracker!TabsModel(model);
  TabControlBuilder builder;
  Widget tabRoot = builder
    .modelTracker(tracker)
    .event(ui.events().register("pressTabSwitch"))
    .build(ui, null, RectF(0, 0, 600, 40), null);
  Widget tabsContainer = view.tabsContainer(tabRoot);
  auto provider = tabsContainer.components.widgetArray.provider;
  foreach (i; 0 .. 3) {
    provider.addWidget(tabsContainer);
    assert(tabsContainer.children[i].name == "tabButton");
    provider.updateWidgetAt(tabsContainer.children[i], i);
  }

  // Default size, names, tooltip and press trigger
  foreach (i, tab; tabsContainer.children) {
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
    auto comp = tab.components.get!ButtonComponent();
    assert(comp !is null);
    assert(comp.trigger == ButtonTrigger.press);
    assert(!comp.repeat.enabled);
    assert(comp.actionEvent == tcEv.buttonPress);
    assert(tab.components.focus !is null);
  }

  // Active / inactive colours
  Widget inactiveTab = tabsContainer.children[0];
  Widget activeTab = tabsContainer.children[1];
  assert(activeTab.components.background.color == tabActiveBg);
  assert(activeTab.components.border.color == tabActiveBorder);
  assert(activeTab.components.textLabel.color == tabActiveText);
  assert(inactiveTab.components.background.color == tabInactiveBg);
  assert(inactiveTab.components.border.color == tabInactiveBorder);
  assert(inactiveTab.components.textLabel.color == tabInactiveText);
  assert(activeTab.components.get!ButtonComponent().style.normal ==
    tabActiveColors);

  // Arrow buttons: press trigger with auto-repeat, built disabled and hidden
  foreach (arrow; [view.leftButton(tabRoot), view.rightButton(tabRoot)]) {
    auto comp = arrow.components.get!ButtonComponent();
    assert(comp !is null);
    assert(comp.trigger == ButtonTrigger.press);
    assert(comp.repeat.enabled);
    assert(comp.repeat == TabControlStyle.init.arrowRepeat);
    assert(!arrow.inputEnabled && !arrow.visible);
    // Arrow buttons are not focusable; tabs are.
    assert(arrow.components.focus is null);
    assert(comp.style.normal == tabInactiveColors);
    assert(comp.style.disabled == TabControlStyle.init.disabled);
    assert(arrow.components.background.color ==
      TabControlStyle.init.disabled.bg);
  }
  assert(view.leftButton(tabRoot).components.get!ButtonComponent()
    .actionEvent == tcEv.scrollLeft);
  assert(view.rightButton(tabRoot).components.get!ButtonComponent()
    .actionEvent == tcEv.scrollRight);

  // Headless ButtonSystem: mouseButtonDown over tab 2 sends the renamed
  // event carrying the tab index
  auto host = new DummyWidgetSystemHost();
  host.widgetViews.register(tabControlWidgetViewName, view);
  auto sys = new ButtonSystem();
  sys.onRegister(host);
  // Dynamically added tabs get their parentView on the next update pass.
  tabRoot.update(WidgetUpdateScope.parentView);
  Widget tab2 = tabsContainer.children[2];
  tab2.rect = RectF(296, 0, 138, 30);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(tab2, tab2.rect, false, RectF.init),
  ];
  auto down = AppEvent(AppEvent.Kind.mouseButtonDown);
  down.mouse.x = 350;
  down.mouse.y = 15;
  down.mouse.button = 1;
  sys.handleEvent(down, ctx);
  assert(host.sentEvents.length == 1);
  AppEvent sent = host.sentEvents[0];
  assert(sent.kind == AppEvent.Kind.view);
  assert(sent.view.id == ui.events().find("pressTabSwitch"));
  assert(sent.view.widget is tab2);
  assert(sent.view.viewWidget is tabRoot);
  assert(sent.view.value[0] == 2);
  sys.onWidgetReleased(tab2);
  sys.onUnregister();

  // Controller selects the pressed tab; provider swaps rest colours
  ctrl.handleEvent(sent);
  assert(model.activeTab == 2);
  foreach (i, child; tabsContainer.children) {
    provider.updateWidgetAt(child, i);
  }
  assert(tab2.components.background.color == tabActiveBg);
  assert(activeTab.components.background.color == tabInactiveBg);

  ui.releaseWidget(tabRoot);
}

// Covers bindModel rebinding, unregistered vertical fallback, controller
// super.handleEvent fallback, vertical mode, 0 tabs, and unknown child.
unittest {
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  const tcEv = ui.events().set!TabControlEvents();
  auto ctrl = registerTabControl(ui);
  auto view = cast(TabControlWidgetView)
    ui.widgetViews.findByName(tabControlWidgetViewName);
  assert(view !is null);

  // 1. Rebinding a model with more tabs updates TabButtonsProvider
  auto m1 = new TabsModel(["One", "Two"], 0);
  TabControlBuilder b1;
  Widget root1 = b1
    .model(m1)
    .event(ui.events().register("tabPicked"))
    .build(ui, null, RectF(0, 0, 500, 32), null);
  Widget tc1 = view.tabsContainer(root1);
  auto prov1 = tc1.components.widgetArray.provider;
  foreach (i; 0 .. 2) {
    prov1.addWidget(tc1);
    prov1.updateWidgetAt(tc1.children[i], i);
  }
  assert(tc1.children[0].components.textLabel.caption == "One");

  auto m2 = new TabsModel(["Alpha", "Beta", "Gamma", "Delta"], 2);
  auto t2 = ModelTracker!TabsModel(m2);
  view.bindModel(root1, t2);
  assert(tc1.components.widgetArray.itemsCount == 4);
  foreach (i; 2 .. 4) {
    prov1.addWidget(tc1);
  }
  foreach (i; 0 .. 4) {
    prov1.updateWidgetAt(tc1.children[i], i);
  }
  assert(tc1.children[0].components.textLabel.caption == "Alpha");
  assert(tc1.children[3].components.textLabel.caption == "Delta");
  assert(tc1.children[2].components.background.color == tabActiveBg);

  // 2. Unrecognized view event falls through to super.handleEvent
  AppEvent otherEv = ViewAppEventBuilder("unrelatedEvent")
    .widget(root1)
    .viewWidget(root1)
    .value(0)
    .build();
  HandleResult hrOther = ctrl.handleEvent(otherEv);
  assert(hrOther.result == HandleResult.Result.nothing);
  assert(!hrOther.consume);
  assert(m2.activeTab == 2);

  // 3. Unknown child widget press does not translate to tab 0
  Widget stranger = ui.makeWidget();
  AppEvent unknownChildEv = ViewAppEventBuilder(tcEv.buttonPress)
    .widget(stranger)
    .build();
  view.translateEventForViewWidget(unknownChildEv, root1);
  assert(unknownChildEv.view.id == tcEv.buttonPress);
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
    ScrollableArea.AppEventViewValue.fromRaw(
      ScrollableArea.AppEventViewValue.pack(
        PointF(0, 28), PointF(500, 28), PointF(0, 0)
      )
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
    vProv.updateWidgetAt(vTc.children[i], i);
    vTc.children[i].rect = RectF(0, i * 34.0f, 100, 30);
  }
  view.handleScrollChanged(
    vRoot,
    ScrollableArea.AppEventViewValue.fromRaw(
      ScrollableArea.AppEventViewValue.pack(
        PointF(100, 132), PointF(100, 68), PointF(0, 0)
      )
    )
  );
  assert(view.leftButton(vRoot).visible);
  assert(view.scrollNext(vRoot));
  assert(
    view.scrollViewport(vRoot).components.scrollableArea.offset.y == 34.0f
  );
  ui.releaseWidget(vRoot);
}
