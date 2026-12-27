/**
 * virtlist.d - Reusable model-driven composite VirtList control combining a
 * VirtListComponent viewport with main-axis and cross-axis Scrollbars.
 */
module yguilib.controls.virtlist;

import std.algorithm.comparison : clamp, max, min;
import std.math.rounding : round;
import std.typecons : Nullable;
import yguilib.controller : Effects, HandleResult;
import yguilib.controls.internal.common : ControlBase, FaceSpec, applyFace,
  emitViewPayloadEvent, identityEventMap, registerWidgetViewPair,
  resolveOptionalEvent;
import yguilib.controls.internal.composite_view : ModelHandleBinding,
  bindCompositeModel, ensureViewWidgetRegistered, entryField, findBuilderView,
  findEntry, findOwningView;
import yguilib.controls.options : SizeOptions;
import yguilib.controls.scrollbars : AttachedScrollbarSpec,
  buildAttachedScrollbar, makeScrollTracker, ScrollbarModel,
  ScrollbarWidgetView, ScrollPos, scrollbarWidgetViewName;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId, EventIdMap, EventRegistry;
import yguilib.events.payload : ViewEventDef;
import yguilib.model : ModelTracker, VersionedModel;
import yguilib.model_store : ModelHandle, ModelReader;
import yguilib.render.render_types : RectF;
import yguilib.style : defaultVirtListItemMainSize, reliefSunken,
  VirtListStyle;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.layout_comp : AlignItems, FlexDirection,
  JustifyContent, Size;
import yguilib.widgets.virtlist_comp : VirtListChange, VirtListComponent,
  VirtListProvider;
import yguilib.widgets.widget_view : findWidgetView, WidgetViewBase,
  WidgetViewControllerBase;

/// Event set of the virtual list control (prefix `"yguilib.virtlist"`),
/// registered by `registerControlEvents`.
struct VirtListEvents {
  /// Internal event emitted by `VirtListSystem` when metrics change.
  EventId metricsChanged;
  /// Internal event emitted by the main-axis `Scrollbar`.
  EventId mainScroll;
  /// Internal event emitted by the cross-axis `Scrollbar`.
  EventId crossScroll;
  /// Default external event emitted when visible position/count changes.
  ViewEventDef!ScrollPos changed;
}

/// Registered name of `VirtListWidgetView` in `UiRegistry`.
enum virtListWidgetViewName = "VirtListWidgetView";

/// Registered name of `VirtListWidgetViewController` in `UiRegistry`.
enum virtListWidgetViewControllerName = "VirtListWidgetViewController";

/// Default step increment in logical points for the cross-axis scrollbar.
enum defaultVirtListCrossStep = 24.0f;

/**
 * Versioned model tracking item count, visible window metrics, and incremental
 * dataset mutations (`insertItems`, `removeItems`, `updateItems`,
 * `updateItem`) plus `requestScrollToIndex`.
 */
final class VirtListModel : VersionedModel {
  /// Total number of logical items in the dataset.
  size_t itemsCount = 0;
  /// Index of the first currently visible item.
  size_t firstVisibleIndex = 0;
  /// Number of currently visible items.
  size_t visibleItemsCount = 0;
  /// Current effective main-axis scroll offset in logical points.
  float scrollOffsetMain = 0.0f;
  /// Current effective cross-axis scroll offset in logical points.
  float scrollOffsetCross = 0.0f;

  /// Constructs an empty `VirtListModel`.
  this() {
  }

  /// Returns a `VirtListModel` initialized with `initialItemsCount` items.
  static VirtListModel withCount(size_t initialItemsCount) {
    auto m = new VirtListModel();
    m.itemsCount = initialItemsCount;
    return m;
  }

  /// Inserts `count` items at `index` (clamped to `itemsCount`) and records an
  /// incremental insert change.
  void insertItems(size_t index, size_t count) {
    if (count == 0) {
      return;
    }
    const size_t clampedIdx = min(index, itemsCount);
    itemsCount += count;
    recordChange(VirtListChange(
      VirtListChange.Kind.insert, clampedIdx, count
    ));
  }

  /// Removes up to `count` items starting at `index` and records an
  /// incremental remove change.
  void removeItems(size_t index, size_t count) {
    if (count == 0 || index >= itemsCount) {
      return;
    }
    const size_t actual = min(count, itemsCount - index);
    itemsCount -= actual;
    recordChange(VirtListChange(
      VirtListChange.Kind.remove, index, actual
    ));
  }

  /// Marks up to `count` existing items starting at `index` dirty for re-bind
  /// and dynamic re-measurement.
  void updateItems(size_t index, size_t count) {
    if (count == 0 || index >= itemsCount) {
      return;
    }
    const size_t actual = min(count, itemsCount - index);
    recordChange(VirtListChange(
      VirtListChange.Kind.update, index, actual
    ));
  }

  /// Marks a single item at `index` dirty for re-bind and re-measurement.
  void updateItem(size_t index) {
    updateItems(index, 1);
  }

  /// Requests scrolling so `index` becomes the first visible item.
  void requestScrollToIndex(size_t index) {
    fScrollRequestsCount += 1;
    fScrollRequestIndex = index;
  }

package(yguilib):
  /// Number of changes that a view may be behind and still apply one by one.
  enum size_t keptChanges = 1024;

  /// Number of changes recorded so far. A view keeps the value it has applied
  /// and later asks for the newer ones; it does not remove them.
  size_t getChangesCount() const nothrow @safe @nogc {
    return fDroppedChanges + fChanges.length;
  }

  /// Returns the changes recorded after the first `appliedCount` ones, or null
  /// when some of them are no longer kept.
  Nullable!(const(VirtListChange)[]) getChangesAfter(
    size_t appliedCount
  ) const {
    assert(appliedCount <= getChangesCount(), "changes of another model");
    if (appliedCount < fDroppedChanges) {
      return typeof(return).init;
    }
    return typeof(return)(fChanges[appliedCount - fDroppedChanges .. $]);
  }

  /// Number of scroll requests made so far.
  size_t getScrollRequestsCount() const nothrow @safe @nogc {
    return fScrollRequestsCount;
  }

  /// Item index of the last scroll request.
  size_t getScrollRequestIndex() const nothrow @safe @nogc {
    return fScrollRequestIndex;
  }

private:
  void recordChange(in VirtListChange change) {
    if (fChanges.length >= 2 * keptChanges) {
      const size_t dropped = fChanges.length - keptChanges;
      fChanges = fChanges[dropped .. $].dup;
      fDroppedChanges += dropped;
    }
    fChanges ~= change;
  }

  VirtListChange[] fChanges;
  size_t fDroppedChanges = 0;
  size_t fScrollRequestsCount = 0;
  size_t fScrollRequestIndex = 0;
}

/// Main and cross scrollbar trackers passed when registering a `VirtList`.
struct VirtListScrollTrackers {
  ModelTracker!ScrollbarModel main;
  ModelTracker!ScrollbarModel cross;
}

/// Parameters for registering a constructed `VirtList` with
/// `VirtListWidgetView`. `crossScrollbar` and `cornerBox` are null in a list
/// without a cross scrollbar; `mainScrollbar` too in minimal test
/// configurations.
struct VirtListRegistration {
  Widget viewport = null;
  Widget mainScrollbar = null;
  Widget crossScrollbar = null;
  Widget cornerBox = null;
  FlexDirection direction = FlexDirection.column;
  /// External position-change event; null = `VirtListEvents.changed`.
  EventId event;

  /// Sets the viewport widget.
  ref VirtListRegistration withViewport(Widget vp) return {
    viewport = vp;
    return this;
  }

  /// Sets the main-axis scrollbar widget.
  ref VirtListRegistration withMainScrollbar(Widget sb) return {
    mainScrollbar = sb;
    return this;
  }

  /// Sets the cross-axis scrollbar widget.
  ref VirtListRegistration withCrossScrollbar(Widget sb) return {
    crossScrollbar = sb;
    return this;
  }

  /// Sets the corner box widget.
  ref VirtListRegistration withCornerBox(Widget cb) return {
    cornerBox = cb;
    return this;
  }

  /// Sets the main-axis layout direction.
  ref VirtListRegistration withDirection(FlexDirection dir) return {
    direction = dir;
    return this;
  }

  /// Sets the emitted position-change event (null =
  /// `VirtListEvents.changed`).
  ref VirtListRegistration withEvent(EventId id) return {
    event = id;
    return this;
  }
}

/// Internal bookkeeping entry tracking one composite `VirtList` instance.
private final class VirtListEntry {
  ModelHandle!VirtListModel handle;
  ModelReader!VirtListModel reader;
  ModelHandle!ScrollbarModel mainScrollbarHandle;
  ModelHandle!ScrollbarModel crossScrollbarHandle;
  Widget viewport;
  Widget mainScrollbar;
  Widget crossScrollbar;
  Widget cornerBox;
  FlexDirection direction;
  EventId event;
  bool viewDirty = false;
  /// `getChangesCount()` of the model when the viewport was last synced.
  size_t appliedChanges = 0;
  /// `getScrollRequestsCount()` of the model at that time.
  size_t appliedScrollRequests = 0;

  /// Constructs an entry from handles for the list and its two scrollbars.
  this(
    ModelHandle!VirtListModel handle,
    ModelHandle!ScrollbarModel mainScrollbarHandle,
    ModelHandle!ScrollbarModel crossScrollbarHandle
  ) {
    this.handle = handle;
    this.reader = handle.reader();
    startWithModel();
    this.mainScrollbarHandle = mainScrollbarHandle;
    this.crossScrollbarHandle = crossScrollbarHandle;
  }

  /// Binds another model; binding the same one again changes nothing.
  void rebind(ModelHandle!VirtListModel newHandle) {
    const bool sameModel = newHandle.get() is handle.get();
    handle = newHandle;
    reader = handle.reader();
    if (!sameModel) {
      startWithModel();
    }
  }

  void syncFromModel() {
    if (reader.changed()) {
      VirtListWidgetView.syncModelToViewport(this);
    }
  }

private:
  /// The item count already includes the earlier changes; the last scroll
  /// request still applies.
  void startWithModel() {
    appliedChanges = handle.get().getChangesCount();
    appliedScrollRequests = 0;
  }
}

/**
 * WidgetView managing registered `VirtList` root widgets, synchronizing
 * `VirtListModel` mutations to `VirtListComponent`, updating main/cross
 * `ScrollbarModel` trackers on layout metrics feedback, and applying scrollbar
 * offsets back to the viewport.
 */
final class VirtListWidgetView : WidgetViewBase {
  /// Registers a fully constructed `VirtList` composite and its subparts.
  void registerVirtList(
    Widget viewWidget,
    ref ModelTracker!VirtListModel tracker,
    ref VirtListScrollTrackers scrollTrackers,
    in VirtListRegistration reg
  ) {
    auto handle = handleFromModel(viewWidget, tracker.getSharedModel());
    auto mainHandle = handleFromScrollbarModel(
      viewWidget, scrollTrackers.main.getSharedModel()
    );
    auto crossHandle = handleFromScrollbarModel(
      viewWidget, scrollTrackers.cross.getSharedModel()
    );
    registerVirtListWithHandles(
      viewWidget, handle, mainHandle, crossHandle, reg
    );
  }

  /// Registers a constructed `VirtList` composite using `ModelHandle`s.
  void registerVirtListWithHandles(
    Widget viewWidget,
    ModelHandle!VirtListModel handle,
    ModelHandle!ScrollbarModel mainScrollbarHandle,
    ModelHandle!ScrollbarModel crossScrollbarHandle,
    in VirtListRegistration reg
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    ensureViewWidgetRegistered(this, viewWidget);
    removeScrollbarMappings(viewWidget);
    auto entry = new VirtListEntry(
      handle, mainScrollbarHandle, crossScrollbarHandle
    );
    entry.viewport = cast(Widget) reg.viewport;
    entry.mainScrollbar = cast(Widget) reg.mainScrollbar;
    entry.crossScrollbar = cast(Widget) reg.crossScrollbar;
    entry.cornerBox = cast(Widget) reg.cornerBox;
    entry.direction = reg.direction;
    entry.event = reg.event;
    entries[viewWidget] = entry;
    addScrollbarMappings(viewWidget, entry);
    watchEntry(viewWidget, entry);
    syncModelToViewport(entry);
    entry.reader.changed();
  }

  /// Associates a `ModelTracker!VirtListModel` with a registered or newly built
  /// `VirtList` root widget.
  void bindModel(Widget viewWidget, ref ModelTracker!VirtListModel tracker) {
    assert(viewWidget !is null, "viewWidget must not be null");
    ensureViewWidgetRegistered(this, viewWidget);
    auto handle = handleFromModel(viewWidget, tracker.getSharedModel());
    if (auto entry = findEntry(entries, viewWidget)) {
      entry.rebind(handle);
      watchEntry(viewWidget, entry);
      syncModelToViewport(entry);
      entry.reader.changed();
      entry.viewDirty = true;
      return;
    }
    bindNewEntryFromTree(viewWidget, handle);
  }

  /// Associates a `VirtListModel` instance with `viewWidget`.
  void bindModelWithModel(Widget viewWidget, VirtListModel model) {
    bindCompositeModel(this, viewWidget, model);
  }

  override void unregisterViewWidget(Widget viewWidget) {
    removeScrollbarMappings(viewWidget);
    entries.remove(viewWidget);
    super.unregisterViewWidget(viewWidget);
  }

  /// Returns the `VirtListComponent` viewport widget for `viewWidget`, or null
  /// if not registered.
  Widget viewport(Widget viewWidget) {
    return entryField!"viewport"(entries, viewWidget);
  }

  /// Returns the main-axis `Scrollbar` widget for `viewWidget`, or null.
  Widget mainScrollbar(Widget viewWidget) {
    return entryField!"mainScrollbar"(entries, viewWidget);
  }

  /// Returns the cross-axis `Scrollbar` widget for `viewWidget`, or null if
  /// not registered or built without one.
  Widget crossScrollbar(Widget viewWidget) {
    return entryField!"crossScrollbar"(entries, viewWidget);
  }

  /// Returns the configured external view event for `viewWidget`, or the
  /// null id if not registered (or the default applies).
  EventId event(Widget viewWidget) {
    return entryField!"event"(entries, viewWidget);
  }

  /// Looks up the owning `VirtList` root widget for `scrollbarWidget`, or
  /// returns null if not owned by any registered `VirtList`.
  Widget findRootForScrollbar(Widget scrollbarWidget) {
    if (scrollbarWidget is null) {
      return null;
    }
    if (auto pRoot = scrollbarWidget in scrollbarToRoot) {
      return *pRoot;
    }
    return null;
  }

  /// Returns true if `scrollbarWidget` is the main-axis scrollbar of
  /// `viewWidget`.
  bool isMainScrollbar(Widget viewWidget, Widget scrollbarWidget) {
    auto entry = findEntry(entries, viewWidget);
    return entry !is null && entry.mainScrollbar is scrollbarWidget;
  }

  /**
   * Synchronizes main/cross `ScrollbarModel` trackers and `VirtListModel`
   * visible metrics from a `virtListMetricsChanged` event payload.
   * Returns true if `firstVisibleIndex` or `visibleItemsCount` changed.
   */
  bool handleMetricsChanged(
    Widget viewWidget,
    in VirtListComponent.AppEventViewValue val
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null) {
      return false;
    }
    const float defMain = defaultItemMainSize(entry);
    syncScrollbarHandle(
      entry.mainScrollbarHandle,
      val.totalMainSize,
      val.viewportMainSize,
      val.mainOffset,
      defMain
    );
    syncScrollbarHandle(
      entry.crossScrollbarHandle,
      val.maxCrossSize,
      val.viewportCrossSize,
      val.crossOffset,
      defaultVirtListCrossStep
    );
    return updateModelMetrics(entry, val);
  }

  /// Applies a main-axis scroll offset emitted by the main `Scrollbar`.
  bool applyMainScrollOffset(Widget viewWidget, long value) {
    return applyScrollOffset(viewWidget, value, true);
  }

  /// Applies a cross-axis scroll offset emitted by the cross `Scrollbar`.
  bool applyCrossScrollOffset(Widget viewWidget, long value) {
    return applyScrollOffset(viewWidget, value, false);
  }

  override void update() {
    foreach (entry; entries) {
      entry.syncFromModel();
      if (entry.viewDirty) {
        entry.viewDirty = false;
      }
    }
  }

package(yguilib):
  UiRegistry registry = null;
  UiSystem ui = null;

private:
  ModelHandle!VirtListModel handleFromModel(
    Widget viewWidget, VirtListModel model
  ) {
    if (ui !is null) {
      if (auto store = ui.getModelStore()) {
        return store.ensureRegisteredForWidget(viewWidget, model);
      }
    }
    return ModelHandle!VirtListModel(model);
  }

  ModelHandle!ScrollbarModel handleFromScrollbarModel(
    Widget viewWidget, ScrollbarModel model
  ) {
    if (ui !is null) {
      if (auto store = ui.getModelStore()) {
        return store.ensureRegisteredForWidget(viewWidget, model);
      }
    }
    return ModelHandle!ScrollbarModel(model);
  }

  void watchEntry(Widget viewWidget, VirtListEntry entry) {
    if (ui is null || entry.handle.getSlotId().isNull) {
      return;
    }
    if (auto store = ui.getModelStore()) {
      store.watchWidgetView(
        entry.handle.getSlotId(), viewWidget, &entry.syncFromModel
      );
    }
  }
  struct VirtListParts {
    Widget viewport;
    Widget mainScrollbar;
    Widget crossScrollbar;
    Widget cornerBox;
    FlexDirection dir = FlexDirection.column;
  }

  VirtListEntry[Widget] entries;
  Widget[Widget] scrollbarToRoot;

  bool applyScrollOffset(Widget viewWidget, long value, bool isMain) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null || entry.viewport is null ||
        entry.viewport.components.virtList is null) {
      return false;
    }
    auto vc = entry.viewport.components.virtList;
    if (isMain) {
      vc.scrollToMainOffset(cast(float) value);
    } else {
      vc.requestCrossOffset(cast(float) value);
    }
    entry.viewport.update(WidgetUpdateScope.layout);
    entry.viewDirty = true;
    return true;
  }

  void addScrollbarMappings(Widget viewWidget, VirtListEntry entry) {
    if (entry.mainScrollbar !is null) {
      scrollbarToRoot[entry.mainScrollbar] = viewWidget;
    }
    if (entry.crossScrollbar !is null) {
      scrollbarToRoot[entry.crossScrollbar] = viewWidget;
    }
  }

  void removeScrollbarMappings(Widget viewWidget) {
    if (auto entry = findEntry(entries, viewWidget)) {
      if (entry.mainScrollbar !is null) {
        scrollbarToRoot.remove(entry.mainScrollbar);
      }
      if (entry.crossScrollbar !is null) {
        scrollbarToRoot.remove(entry.crossScrollbar);
      }
    }
  }

  void bindNewEntryFromTree(
    Widget viewWidget,
    ModelHandle!VirtListModel handle
  ) {
    auto parts = findVirtListParts(viewWidget);
    auto mainModel = new ScrollbarModel();
    auto crossModel = new ScrollbarModel();
    auto mainHandle = handleFromScrollbarModel(viewWidget, mainModel);
    auto crossHandle = handleFromScrollbarModel(viewWidget, crossModel);
    auto mainTracker = ModelTracker!ScrollbarModel(mainModel);
    auto crossTracker = ModelTracker!ScrollbarModel(crossModel);
    if (auto sbv = findWidgetView!ScrollbarWidgetView(
        registry, scrollbarWidgetViewName
      )) {
      if (parts.mainScrollbar !is null) {
        sbv.bindModel(parts.mainScrollbar, mainTracker);
      }
      if (parts.crossScrollbar !is null) {
        sbv.bindModel(parts.crossScrollbar, crossTracker);
      }
    }
    auto reg = VirtListRegistration()
      .withViewport(parts.viewport)
      .withMainScrollbar(parts.mainScrollbar)
      .withCrossScrollbar(parts.crossScrollbar)
      .withCornerBox(parts.cornerBox)
      .withDirection(parts.dir);
    registerVirtListWithHandles(
      viewWidget, handle, mainHandle, crossHandle, reg
    );
  }

  static float defaultItemMainSize(VirtListEntry entry) {
    if (entry.viewport !is null &&
        entry.viewport.components.virtList !is null) {
      return entry.viewport.components.virtList.defaultItemMainSize;
    }
    return defaultVirtListItemMainSize;
  }

  static void syncScrollbarHandle(
    ref ModelHandle!ScrollbarModel sbHandle,
    float contentExtent,
    float viewportExtent,
    float offset,
    float stepFloat
  ) {
    const long newMax = max(
      0L, cast(long) round(contentExtent - viewportExtent)
    );
    const long newVis = max(1L, cast(long) round(viewportExtent));
    const long newStep = max(1L, cast(long) round(stepFloat));
    const long newVal = clamp(cast(long) round(offset), 0L, newMax);

    const auto m = sbHandle.get();
    if (m.min == 0 && m.max == newMax && m.visibleSize == newVis &&
        m.stepSize == newStep && m.value == newVal) {
      return;
    }
    auto editable = sbHandle.edit();
    editable.updateMetrics(0, newMax, newVis, newStep, newVal);
    sbHandle.commit(editable);
  }

  static bool updateModelMetrics(
    VirtListEntry entry,
    in VirtListComponent.AppEventViewValue val
  ) {
    const size_t newFirst = cast(size_t) val.firstVisibleIndex;
    const size_t newVisCount = cast(size_t) val.visibleCount;
    const float newMainOff = val.mainOffset;
    const float newCrossOff = val.crossOffset;
    const auto m = entry.handle.get();
    const bool visibleChanged = (
      m.firstVisibleIndex != newFirst ||
      m.visibleItemsCount != newVisCount
    );
    if (!visibleChanged && m.scrollOffsetMain == newMainOff &&
        m.scrollOffsetCross == newCrossOff) {
      return false;
    }
    auto editable = entry.handle.edit();
    editable.firstVisibleIndex = newFirst;
    editable.visibleItemsCount = newVisCount;
    editable.scrollOffsetMain = newMainOff;
    editable.scrollOffsetCross = newCrossOff;
    entry.handle.commit(editable);
    return visibleChanged;
  }

  static bool syncModelToViewport(VirtListEntry entry) {
    if (entry.viewport is null ||
        entry.viewport.components.virtList is null) {
      return false;
    }
    auto vc = entry.viewport.components.virtList;
    const auto m = entry.handle.get();
    const bool hasChanges = m.getChangesCount() != entry.appliedChanges;
    const bool hasScroll =
      m.getScrollRequestsCount() != entry.appliedScrollRequests;
    const size_t targetCount = m.itemsCount;
    const bool countChanged = (vc.itemsCount != targetCount);
    if (!hasChanges && !hasScroll && !countChanged) {
      return false;
    }

    const changes = m.getChangesAfter(entry.appliedChanges);
    if (changes.isNull) {
      // Too far behind: measure and bind all items again.
      vc.itemsCount = targetCount;
      vc.modelChanged = true;
    } else {
      applyChangesToComponent(vc, changes.get, targetCount, countChanged);
    }
    if (hasScroll) {
      vc.scrollToIndex(m.getScrollRequestIndex());
    }
    entry.appliedChanges = m.getChangesCount();
    entry.appliedScrollRequests = m.getScrollRequestsCount();
    entry.viewport.update(WidgetUpdateScope.layout);
    return true;
  }

  static void applyChangesToComponent(
    VirtListComponent vc,
    in VirtListChange[] changes,
    size_t itemsCount,
    bool countChanged
  ) {
    foreach (ref ch; changes) {
      final switch (ch.kind) {
      case VirtListChange.Kind.insert:
        vc.recordInsert(ch.index, ch.count);
        break;
      case VirtListChange.Kind.remove:
        vc.recordRemove(ch.index, ch.count);
        break;
      case VirtListChange.Kind.update:
        vc.recordUpdate(ch.index, ch.count);
        break;
      }
    }
    if (countChanged) {
      vc.itemsCount = itemsCount;
      if (changes.length == 0) {
        vc.modelChanged = true;
      }
    }
  }

  /// Finds the parts that `VirtListBuilder` has built; without a cross
  /// scrollbar a row, a bar or the corner box is missing. `viewWidget` is
  /// allowed to be null.
  static VirtListParts findVirtListParts(Widget viewWidget) {
    /// `parent` is allowed to be null; returns null if there is no such child.
    static Widget childAt(Widget parent, size_t index) {
      return parent !is null && index < parent.getChildren().length
        ? parent.getChildren()[index] : null;
    }

    VirtListParts parts;
    Widget topRow = childAt(viewWidget, 0);
    Widget bottomRow = childAt(viewWidget, 1);
    Widget rightBar = childAt(topRow, 1);
    Widget bottomBar = childAt(bottomRow, 0);
    parts.viewport = childAt(topRow, 0);
    parts.cornerBox = childAt(bottomRow, 1);
    if (parts.viewport !is null &&
        parts.viewport.components.virtList !is null) {
      parts.dir = parts.viewport.components.virtList.direction;
    }
    parts.mainScrollbar =
      (parts.dir == FlexDirection.column) ? rightBar : bottomBar;
    parts.crossScrollbar =
      (parts.dir == FlexDirection.column) ? bottomBar : rightBar;
    return parts;
  }
}

/**
 * WidgetViewController reacting to `virtListMetricsChanged`,
 * `virtListMainScroll`, and `virtListCrossScroll` events, synchronizing
 * scrollbars and emitting the configured external `VirtList` event when the
 * visible item range changes.
 */
final class VirtListWidgetViewController : WidgetViewControllerBase {
  /// Constructs `VirtListWidgetViewController`.
  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    super(uiSystem);
    fEvents = getUiSystem().getEvents().set!VirtListEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view || ev.getView().viewWidget is null) {
      return super.handleEvent(ev);
    }

    if (auto vlv = findOwningView!VirtListWidgetView(
        views, ev.getView().viewWidget
      )) {
      const RootEventResult rootRes = handleRootEvent(vlv, ev);
      if (rootRes.handled) {
        return HandleResult.consumed();
      }
      return super.handleEvent(ev);
    }

    foreach (v; views) {
      if (auto vlv = cast(VirtListWidgetView) v) {
        if (handleOwnedScrollbarEvent(vlv, ev)) {
          return HandleResult.consumed();
        }
      }
    }
    return super.handleEvent(ev);
  }

private:
  VirtListEvents fEvents;

  struct RootEventResult {
    bool handled;
    bool needModelUpdate;
  }

  bool routeScrollEvent(
    VirtListWidgetView vlv,
    Widget root,
    AppEvent ev
  ) {
    const id = ev.getView().id;
    if (id == fEvents.mainScroll) {
      vlv.applyMainScrollOffset(root,
        ev.getView().payload.get!ScrollPos().offset);
      return true;
    }
    if (id == fEvents.crossScroll) {
      vlv.applyCrossScrollOffset(
        root, ev.getView().payload.get!ScrollPos().offset
      );
      return true;
    }
    return false;
  }

  RootEventResult handleRootEvent(VirtListWidgetView vlv, AppEvent ev) {
    if (ev.getView().id == fEvents.metricsChanged) {
      const val =
        ev.getView().payload.get!(VirtListComponent.AppEventViewValue)();
      if (vlv.handleMetricsChanged(ev.getView().viewWidget, val)) {
        const configured = vlv.event(ev.getView().viewWidget);
        emitViewPayloadEvent(
          getUiSystem(),
          configured.isNull ? fEvents.changed.id : configured,
          ev.getView().viewWidget,
          ScrollPos(cast(long) val.firstVisibleIndex)
        );
      }
      return RootEventResult(true, true);
    }
    return RootEventResult(
      routeScrollEvent(vlv, ev.getView().viewWidget, ev), false
    );
  }

  bool handleOwnedScrollbarEvent(VirtListWidgetView vlv, AppEvent ev) {
    Widget vlRoot = vlv.findRootForScrollbar(ev.getView().viewWidget);
    if (vlRoot is null) {
      return false;
    }
    return routeScrollEvent(vlv, vlRoot, ev);
  }
}

/**
 * Fluent builder constructing a composite `VirtList` widget tree (viewport +
 * main-axis and cross-axis `Scrollbar`s + corner box) and registering it with
 * `VirtListWidgetView` via `UiRegistry`.
 */
struct VirtListBuilder {
  /// Sets the root widget name.
  ref VirtListBuilder name(string controlName) return {
    fBase.setName(controlName);
    return this;
  }

  /// Sets the sizing; unset axes take the build rectangle's size.
  ref VirtListBuilder sizing(SizeOptions s) return {
    fBase.setSizing(s);
    return this;
  }

  /// Binds a `VirtListModel` instance.
  ref VirtListBuilder model(VirtListModel m) return {
    fModel.setModel(m);
    return this;
  }

  /// Binds an existing `ModelHandle!VirtListModel`.
  ref VirtListBuilder modelHandle(ModelHandle!VirtListModel h) return {
    fModel.setHandle(h);
    return this;
  }

  /// Binds an existing `ModelTracker!VirtListModel`.
  ref VirtListBuilder modelTracker(
    ref ModelTracker!VirtListModel tracker
  ) return {
    fModel.setTracker(tracker);
    return this;
  }

  /// Sets the registry used to look up `VirtListWidgetView` and
  /// `ScrollbarWidgetView` (null = the `UiSystem` passed to `build`).
  ref VirtListBuilder registry(UiRegistry reg) return {
    fRegistry = reg;
    return this;
  }

  /// Sets the item widget provider (`p` is allowed to be null).
  ref VirtListBuilder provider(VirtListProvider p) return {
    listProvider = p;
    return this;
  }

  /// Sets the external view event emitted when the visible range changes
  /// (default `VirtListEvents.changed`).
  ref VirtListBuilder event(EventId id) return {
    fEventId = id;
    return this;
  }

  /// Sets the main-axis layout direction (`column` or `row`).
  ref VirtListBuilder direction(FlexDirection dir) return {
    listDirection = dir;
    return this;
  }

  /// Sets spacing between list items along the main axis.
  ref VirtListBuilder gap(float g) return {
    customItemGap = g;
    return this;
  }

  /// Sets the estimated main-axis size for unmeasured items.
  ref VirtListBuilder defaultItemSize(float sz) return {
    customDefaultItemSize = sz;
    return this;
  }

  /// Enables or disables stretching non-fixed item cross size to viewport.
  ref VirtListBuilder stretchCrossAxis(bool stretch) return {
    stretchCross = stretch;
    return this;
  }

  /// Shows the cross-axis scrollbar (default on). Off: neither the bar nor the
  /// corner box is built or takes space, for a list whose items fit the
  /// viewport across.
  ref VirtListBuilder crossScrollbar(bool shown) return {
    hasCrossScrollbar = shown;
    return this;
  }

  /// Sets visual styling and sizing configuration.
  ref VirtListBuilder style(in VirtListStyle s) return {
    cfg = s;
    return this;
  }

  /**
   * Builds the `VirtList` composite widget tree.
   *
   * Params:
   *   ui = Active `UiSystem` (must not be null).
   *   parent = Parent widget (allowed to be null in isolated tests).
   *   rect = Initial rectangle of the `VirtList` root container.
   */
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");

    const string rootName = fBase.resolvedName();
    const ev = ui.getEvents().set!VirtListEvents();
    const targetEvent = resolveOptionalEvent(
      ui.getEvents(), fEventId, ev.changed.id,
      "virtlist event id is not registered in this registry"
    );
    const EventIdMap renameMap = identityEventMap([
      ev.metricsChanged, ev.mainScroll, ev.crossScroll
    ]);

    Size rootSize = fBase.sizing.resolveFromRect(rect);
    auto rootParts = fBase.startRoot(ui, parent, rect, rootSize);
    const RectF initRect = rootParts.rect;

    Widget root = rootParts.builder
      .flexColumn()
      .gap(cfg.scrollbarGap)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.stretch)
      .viewEvents(renameMap)
      .viewName(virtListWidgetViewName)
      .build();

    buildAndRegisterParts(BuildPartsParams(
      ui, root, rootName, initRect, targetEvent, ev
    ));
    return root;
  }

private:
  struct BuildPartsParams {
    UiSystem ui;
    Widget root;
    string rootName;
    RectF rect;
    EventId targetEvent;
    VirtListEvents ev;
  }

  struct RowSpec {
    string suffix;
    float width;
    float height;
    float gap;
    bool fixedHeightMode = false;
  }

  float getEffItemSize() const {
    return (customDefaultItemSize > 0.0f)
      ? customDefaultItemSize
      : cfg.defaultItemMainSize;
  }

  void buildAndRegisterParts(BuildPartsParams p) {
    const float thickness = max(4.0f, cfg.scrollbarThickness);
    const float sbGap = max(0.0f, cfg.scrollbarGap);
    const bool isColumn = (listDirection == FlexDirection.column);
    const bool hasRightBar = isColumn || hasCrossScrollbar;
    const bool hasBottomBar = !isColumn || hasCrossScrollbar;
    const float topH = hasBottomBar
      ? max(1.0f, p.rect.height - thickness - sbGap) : p.rect.height;
    const float vpW = hasRightBar
      ? max(1.0f, p.rect.width - thickness - sbGap) : p.rect.width;

    Widget topRow = buildRow(p.ui, p.root, p.rootName, RowSpec(
      "TopRow", p.rect.width, topH, sbGap, false
    ));
    auto vlHandle = fModel.resolveOrCreateForWidget(
      p.ui, p.root, () => new VirtListModel()
    );
    Widget viewport = buildViewport(
      p.ui, topRow, p.rootName, vpW, topH, vlHandle.get().itemsCount
    );

    const long mainStep = max(1L, cast(long) round(getEffItemSize()));
    auto trackers = VirtListScrollTrackers(
      makeScrollTracker(mainStep),
      makeScrollTracker(cast(long) defaultVirtListCrossStep)
    );
    auto mainModel = trackers.main.getSharedModel();
    auto crossModel = trackers.cross.getSharedModel();
    ModelHandle!ScrollbarModel mainHandle =
      ModelHandle!ScrollbarModel(mainModel);
    ModelHandle!ScrollbarModel crossHandle =
      ModelHandle!ScrollbarModel(crossModel);
    if (auto store = p.ui.getModelStore()) {
      mainHandle = store.registerForWidget(p.root, mainModel);
      crossHandle = store.registerForWidget(p.root, crossModel);
    }
    Widget rightBar = hasRightBar
      ? buildBar(p, topRow, FlexDirection.column, topH, trackers) : null;
    Widget bottomBar = null;
    Widget cornerBox = null;
    if (hasBottomBar) {
      Widget bottomRow = buildRow(p.ui, p.root, p.rootName, RowSpec(
        "BottomRow", p.rect.width, thickness, sbGap, true
      ));
      bottomBar = buildBar(p, bottomRow, FlexDirection.row, vpW, trackers);
      if (hasRightBar) {
        cornerBox = buildCornerBox(p.ui, bottomRow, p.rootName, thickness);
      }
    }

    p.root.update(WidgetUpdateScope.parentView);
    auto reg = VirtListRegistration()
      .withViewport(viewport)
      .withMainScrollbar(isColumn ? rightBar : bottomBar)
      .withCrossScrollbar(isColumn ? bottomBar : rightBar)
      .withCornerBox(cornerBox)
      .withDirection(listDirection)
      .withEvent(p.targetEvent);
    if (auto vlv = findBuilderView!VirtListWidgetView(
        p.ui, fRegistry, virtListWidgetViewName
      )) {
      auto handle = fModel.resolveOrCreateForWidget(
        p.ui, p.root, () => new VirtListModel()
      );
      vlv.registerVirtListWithHandles(
        p.root, handle, mainHandle, crossHandle, reg
      );
    }
  }

  /// Builds the scrollbar along `barDirection` into `row`: the main-axis one
  /// if that is the direction of the list, else the cross-axis one.
  Widget buildBar(
    BuildPartsParams p,
    Widget row,
    FlexDirection barDirection,
    float mainLength,
    ref VirtListScrollTrackers trackers
  ) {
    const bool isMain = barDirection == listDirection;
    AttachedScrollbarSpec spec;
    spec.name = p.rootName ~
      (barDirection == FlexDirection.column ? "VScroll" : "HScroll");
    spec.direction = barDirection;
    spec.thickness = max(4.0f, cfg.scrollbarThickness);
    spec.mainLength = mainLength;
    spec.style = cfg.scrollbarStyle;
    spec.registry = fRegistry;
    spec.event = isMain ? p.ev.mainScroll : p.ev.crossScroll;
    return buildAttachedScrollbar(
      p.ui, row, isMain ? trackers.main : trackers.cross, spec
    );
  }

  Widget buildRow(
    UiSystem ui,
    Widget root,
    string rootName,
    in RowSpec spec
  ) {
    auto b = WidgetBuilder.make(ui)
      .parent(root)
      .name(rootName ~ spec.suffix)
      .rect(RectF(0, 0, spec.width, spec.height))
      .fractionWidth(1.0f)
      .minWidth(1.0f);
    if (spec.fixedHeightMode) {
      b.fixedHeight(spec.height);
    } else {
      b.fractionHeight(1.0f).minHeight(1.0f);
    }
    return b
      .flexRow()
      .gap(spec.gap)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.stretch)
      .build();
  }

  Widget buildViewport(
    UiSystem ui,
    Widget topRow,
    string rootName,
    float w,
    float h,
    size_t initialCount
  ) {
    const float effGap = (customItemGap >= 0.0f) ? customItemGap : cfg.itemGap;
    auto b = WidgetBuilder.make(ui)
      .parent(topRow)
      .name(rootName ~ "Viewport")
      .rect(RectF(0, 0, w, h))
      .fractionWidth(1.0f)
      .fractionHeight(1.0f)
      .minWidth(1.0f)
      .minHeight(1.0f)
      .padding(cfg.viewportPadding)
      .virtList(listProvider)
      .virtListCount(initialCount)
      .virtListDirection(listDirection)
      .virtListGap(effGap)
      .virtListStretchCross(stretchCross)
      .onVirtListMetricsChanged(
        ui.getEvents().set!VirtListEvents().metricsChanged
      );
    // The border stays square-cornered, unlike a `FaceSpec` border.
    applyFace(b, FaceSpec(
      cfg.viewportBg, cfg.viewportBorder, 0.0f, cfg.cornerRadius,
      reliefSunken
    ));
    b.border(cfg.viewportBorder).borderWidth(cfg.viewportBorderWidth);
    Widget vp = b.build();
    vp.components.virtList.defaultItemMainSize = getEffItemSize();
    return vp;
  }

  Widget buildCornerBox(
    UiSystem ui,
    Widget bottomRow,
    string rootName,
    float thickness
  ) {
    auto b = WidgetBuilder.make(ui)
      .parent(bottomRow)
      .name(rootName ~ "Corner")
      .rect(RectF(0, 0, thickness, thickness))
      .fixedSize(thickness, thickness);
    // The border stays square-cornered, unlike a `FaceSpec` border.
    applyFace(b, FaceSpec(
      cfg.cornerBg, cfg.cornerBorder, 0.0f, cfg.scrollbarStyle.cornerRadius
    ));
    b.border(cfg.cornerBorder).borderWidth(cfg.cornerBorderWidth);
    return b.build();
  }

  ControlBase fBase = ControlBase.withDefaultName("virtList");
  ModelHandleBinding!VirtListModel fModel;
  UiRegistry fRegistry;
  VirtListProvider listProvider = null;
  EventId fEventId;
  FlexDirection listDirection = FlexDirection.column;
  float customItemGap = -1.0f;
  float customDefaultItemSize = 0.0f;
  bool stretchCross = false;
  bool hasCrossScrollbar = true;
  VirtListStyle cfg;
}

/**
 * Registers a shared `VirtListWidgetView` and `VirtListWidgetViewController`
 * into `ui` and links them together.
 */
VirtListWidgetViewController registerVirtList(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  auto ctrl = registerWidgetViewPair!(
    VirtListWidgetView,
    VirtListWidgetViewController
  )(ui);
  if (auto vlv = findWidgetView!VirtListWidgetView(
      ui, virtListWidgetViewName
    )) {
    vlv.registry = ui;
    vlv.ui = ui;
  }
  return ctrl;
}

version (unittest) {
  import yguilib.app : App;
  import yguilib.controller : DefaultController;
  import yguilib.controls.scrollbars : registerScrollbars,
    ScrollbarWidgetView;
  import yguilib.widgets.test_fixture : calcAbsRect, verifyAllNamed;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.timers : TimerId, invalidTimerId;
  import yguilib.timers : TimerMode;
  import yguilib.widgets.layout_comp : Dimension, SizingMode;

private:
  final class DemoTestRowProvider : VirtListProvider {
    UiSystem ui;
    size_t createCount = 0;
    size_t updateCount = 0;
    size_t recycleCount = 0;
    float[size_t] mainOverrides;
    float[size_t] crossOverrides;
    bool isRow = false;

    this(UiSystem ui) {
      assert(ui !is null, "ui must not be null");
      this.ui = ui;
    }

    invariant {
      assert(ui !is null);
    }

    override Widget createWidget(Widget parent) {
      createCount++;
      return WidgetBuilder.make(ui)
        .parent(parent)
        .name("demoVirtRow")
        .rect(RectF(0, 0, 220, 40))
        .fixedSize(220, 40)
        .text("row")
        .build();
    }

    override void updateWidgetAt(Widget w, size_t index) {
      import std.format : format;
      updateCount++;
      const float mainSz = (index in mainOverrides)
        ? mainOverrides[index]
        : 40.0f;
      const float crossSz = (index in crossOverrides)
        ? crossOverrides[index]
        : 220.0f;
      if (w.components.size !is null) {
        if (isRow) {
          w.components.size.width = Dimension(mainSz, SizingMode.fixed);
          w.components.size.height = Dimension(crossSz, SizingMode.fixed);
        } else {
          w.components.size.width = Dimension(crossSz, SizingMode.fixed);
          w.components.size.height = Dimension(mainSz, SizingMode.fixed);
        }
      }
      if (w.components.textLabel !is null) {
        w.components.textLabel.caption = format("Item #%d", index);
      }
      w.update(WidgetUpdateScope.layout);
    }

    override void onWidgetRecycled(Widget w) {
      recycleCount++;
    }
  }

  void runVirtListPipelineTest() {
    auto app = App.makeAppWithTitleWh("virtlist_test", 400, 300);
    auto ui = app.getUi();
    ui.pushController(registerScrollbars(ui));
    ui.pushController(registerVirtList(ui));

    auto vlView = cast(VirtListWidgetView)
      ui.getWidgetViews().findByName(virtListWidgetViewName);
    auto sbView = cast(ScrollbarWidgetView)
      ui.getWidgetViews().findByName("ScrollbarWidgetView");
    assert(vlView !is null && sbView !is null);

    auto model = VirtListModel.withCount(10000);
    auto tracker = ModelTracker!VirtListModel(model);
    auto provider = new DemoTestRowProvider(ui);
    provider.crossOverrides[0] = 600.0f;

    VirtListBuilder b;
    Widget vlRoot = b
      .name("pipelineList")
      .modelTracker(tracker)
      .provider(provider)
      .event(ui.getEvents().register("myListChanged"))
      .direction(FlexDirection.column)
      .gap(4.0f)
      .defaultItemSize(40.0f)
      .build(ui, null, RectF(0, 0, 400, 300));
    verifyAllNamed(vlRoot);
    app.withRootWidget(vlRoot);

    Widget vp = vlView.viewport(vlRoot);
    Widget mainSb = vlView.mainScrollbar(vlRoot);
    Widget crossSb = vlView.crossScrollbar(vlRoot);
    assert(vp !is null && mainSb !is null && crossSb !is null);

    auto testCtrl = new PipelineTestController(ui, tracker);
    testCtrl.quitEventId = ui.getEvents().register("test.virtlist.quit");
    testCtrl.vlView = vlView;
    testCtrl.sbView = sbView;
    testCtrl.vlRoot = vlRoot;
    testCtrl.vp = vp;
    testCtrl.mainSb = mainSb;
    testCtrl.crossSb = crossSb;
    testCtrl.provider = provider;
    ui.pushController(testCtrl);
    app.run();
    assert(testCtrl.completed);
    ui.releaseWidget(vlRoot);
    assert(!vlView.isWidgetRegistered(vlRoot));
  }

  final class PipelineTestController : DefaultController {
    VirtListWidgetView vlView;
    ScrollbarWidgetView sbView;
    Widget vlRoot;
    Widget vp;
    Widget mainSb;
    Widget crossSb;
    ModelTracker!VirtListModel tracker;
    DemoTestRowProvider provider;
    int stage = 0;
    int retries = 0;
    bool completed = false;
    size_t externalEvents = 0;
    TimerId timerId = invalidTimerId;

    this(UiSystem ui, ref ModelTracker!VirtListModel tracker) {
      assert(ui !is null, "ui must not be null");
      super(ui);
      this.tracker = ModelTracker!VirtListModel.from(tracker);
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.view &&
          ev.getView().id == getUiSystem().getEvents().find("myListChanged")) {
        externalEvents++;
        advanceStage();
        return HandleResult.nothing();
      }
      if (ev.getKind() == AppEvent.Kind.user
          && ev.getUser().id == quitEventId) {
        return HandleResult.consumedQuit();
      }
      return super.handleEvent(ev);
    }

    EventId quitEventId;

    override Effects onTimer(TimerId id, float dt) {
      if (id == invalidTimerId || id != timerId) {
        return Effects();
      }
      if (stage == 2) {
        if (tracker.getModel().scrollOffsetCross <= 0.0f) {
          retries++;
          assert(retries < 30, "Timed out waiting for cross scroll offset");
          return Effects();
        }
        retries = 0;
        const size_t anchorBefore = vp.components.virtList.getAnchorIndex();
        auto m = tracker.edit();
        m.insertItems(0, 5);
        m.removeItems(1, 2);
        m.updateItem(anchorBefore + 3);
        provider.mainOverrides[anchorBefore + 3] = 88.0f;
        tracker.commit(m);
        stage = 3;
        requestUpdate();
        return Effects();
      }
      if (stage == 3) {
        const auto vc = vp.components.virtList;
        if (vc.itemsCount != 10003) {
          retries++;
          assert(retries < 30, "Timed out waiting for VirtList layout update");
          return Effects();
        }
        assert(tracker.getModel().itemsCount == 10003);
        assert(vc.getAnchorIndex() >= 50);
        completed = true;
        stopTimer(timerId);
        getUiSystem().sendAppEvent(
          AppEvent.userEvent(AppEvent.UserData(quitEventId))
        );
      }
      return Effects();
    }

    void advanceStage() {
      if (stage == 0) {
        assert(tracker.getModel().firstVisibleIndex == 0);
        assert(tracker.getModel().visibleItemsCount > 0);
        assert(vp.components.virtList.getActiveWidgetsCount() <= 10);
        assert(provider.createCount <= 10);
        stage = 1;
        dragMainThumb();
      } else if (stage == 1) {
        assert(tracker.getModel().firstVisibleIndex > 50);
        assert(provider.recycleCount > 0);
        assert(provider.createCount <= 12);
        stage = 2;
        testCrossScrollAndMutations();
      }
    }

    void dragMainThumb() {
      Widget thumb = sbView.thumb(mainSb);
      const RectF tr = calcAbsRect(thumb);
      const float sx = tr.x + tr.width * 0.5f;
      const float sy = tr.y + tr.height * 0.5f;
      getUiSystem().sendAppEvent(AppEvent.mouseEvent(
        AppEvent.Kind.mouseButtonDown,
        AppEvent.MouseData(1, sx, sy, 1, 0.0f, 0.0f, 1, true, 1)
      ));
      getUiSystem().sendAppEvent(AppEvent.mouseEvent(
        AppEvent.Kind.mouseMotion,
        AppEvent.MouseData(1, sx, sy + 40.0f, 1, 0.0f, 40.0f, 0, false, 0)
      ));
      getUiSystem().sendAppEvent(AppEvent.mouseEvent(
        AppEvent.Kind.mouseButtonUp,
        AppEvent.MouseData(1, sx, sy + 40.0f, 0, 0.0f, 0.0f, 1, false, 1)
      ));
    }

    void testCrossScrollAndMutations() {
      Widget crossInc = sbView.incButton(crossSb);
      const RectF cr = calcAbsRect(crossInc);
      const float cx = cr.x + cr.width * 0.5f;
      const float cy = cr.y + cr.height * 0.5f;
      getUiSystem().sendAppEvent(AppEvent.mouseEvent(
        AppEvent.Kind.mouseButtonDown,
        AppEvent.MouseData(1, cx, cy, 1, 0.0f, 0.0f, 1, true, 1)
      ));
      getUiSystem().sendAppEvent(AppEvent.mouseEvent(
        AppEvent.Kind.mouseButtonUp,
        AppEvent.MouseData(1, cx, cy, 0, 0.0f, 0.0f, 1, false, 1)
      ));
      timerId = startTimer(1, TimerMode.repeat);
    }
  }
}

// Verifies vertical & horizontal VirtList construction, naming, scrollbar
// routing, model mutations, and clean widget release headlessly.
unittest {
  auto ui = new UiSystemImpl(null);
  ui.pushController(registerScrollbars(ui));
  auto ctrl = registerVirtList(ui);

  auto vlView = cast(VirtListWidgetView)
    ui.getWidgetViews().findByName(virtListWidgetViewName);
  assert(vlView !is null);
  assert(
    ui.getWidgetViewControllers().findByName(virtListWidgetViewControllerName)
      is ctrl
  );

  auto vModel = VirtListModel.withCount(50);
  auto vTracker = ModelTracker!VirtListModel(vModel);
  auto vProvider = new DemoTestRowProvider(ui);

  VirtListBuilder vb;
  Widget vList = vb
    .name("vList")
    .modelTracker(vTracker)
    .provider(vProvider)
    .direction(FlexDirection.column)
    .gap(6.0f)
    .defaultItemSize(52.0f)
    .stretchCrossAxis(true)
    .build(ui, null, RectF(0, 0, 420, 320));
  verifyAllNamed(vList);
  assert(vlView.isWidgetRegistered(vList));
  assert(vlView.viewport(vList).components.virtList.gap == 6.0f);
  assert(
    vlView.viewport(vList).components.virtList.defaultItemMainSize == 52.0f
  );
  assert(vlView.viewport(vList).components.virtList.stretchCrossAxis);

  // Horizontal mode places cross scrollbar in topRow and main in bottomRow
  auto hModel = VirtListModel.withCount(30);
  auto hProvider = new DemoTestRowProvider(ui);
  VirtListBuilder hb;
  Widget hList = hb
    .name("hList")
    .model(hModel)
    .provider(hProvider)
    .direction(FlexDirection.row)
    .build(ui, null, RectF(0, 0, 420, 220));
  verifyAllNamed(hList);
  Widget hMainSb = vlView.mainScrollbar(hList);
  Widget hCrossSb = vlView.crossScrollbar(hList);
  assert(hMainSb.components.flexContainer.direction == FlexDirection.row);
  assert(hCrossSb.components.flexContainer.direction == FlexDirection.column);

  // Scrollbar-emitted scroll event routes to owning VirtList viewport
  auto sbEv =
    ViewAppEventBuilder(ui.getEvents().set!VirtListEvents().mainScroll)
    .widget(hMainSb)
    .viewWidget(hMainSb)
    .payload(ScrollPos(240))
    .build();
  auto hr = ctrl.handleEvent(sbEv);
  assert(hr.consume);

  // Model insert/remove/update/scrollToIndex synchronization
  auto mEdit = vTracker.edit();
  mEdit.insertItems(2, 4);
  mEdit.removeItems(10, 3);
  mEdit.updateItem(5);
  mEdit.requestScrollToIndex(20);
  vTracker.commit(mEdit);
  vlView.update();
  assert(vlView.viewport(vList).components.virtList.itemsCount == 51);

  ui.releaseWidget(vList);
  ui.releaseWidget(hList);
  assert(!vlView.isWidgetRegistered(vList));
  assert(!vlView.isWidgetRegistered(hList));
}

// Full WidgetSystemPipeline test across 10,000 items, thumb drag, cross
// scrollbar click, and incremental insert/remove/update reflow.
unittest {
  runVirtListPipelineTest();
}

// The view only reads the model: two lists of one model both apply its changes
// and scroll requests, and a list that is far behind is reset.
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  registerScrollbars(ui);
  auto ctrl = registerVirtList(ui);
  auto view = findWidgetView!VirtListWidgetView(ui, virtListWidgetViewName);
  auto tracker = ModelTracker!VirtListModel(VirtListModel.withCount(50));
  VirtListComponent[] lists;
  foreach (name; ["listA", "listB"]) {
    VirtListBuilder b;
    Widget root = b.name(name).modelTracker(tracker)
      .build(ui, null, RectF(0, 0, 300, 200));
    lists ~= view.viewport(root).components.virtList;
  }
  view.update();

  auto m = tracker.edit();
  m.insertItems(2, 4);
  m.requestScrollToIndex(20);
  tracker.commit(m);
  const version0 = tracker.getModel().getModelVersion();
  view.update();
  assert(tracker.getModel().getModelVersion() == version0);
  foreach (vc; lists) {
    assert(vc.itemsCount == 54);
    assert(vc.fPendingChanges[] ==
      [VirtListChange(VirtListChange.Kind.insert, 2, 4)]);
    assert(vc.fHasTargetIndex && vc.fTargetIndex == 20);
    vc.fHasTargetIndex = false;
  }

  // Applied once.
  view.update();
  assert(!lists[0].fHasTargetIndex && lists[0].fPendingChanges.length == 1);

  m = tracker.edit();
  foreach (_; 0 .. 3 * VirtListModel.keptChanges) {
    m.insertItems(0, 1);
  }
  tracker.commit(m);
  assert(m is null);
  view.update();
  foreach (vc; lists) {
    assert(vc.itemsCount == 54 + 3 * VirtListModel.keptChanges);
    assert(vc.modelChanged && vc.fPendingChanges.length == 1);
  }
}

// Covers bindModel on existing and unregistered trees, VirtListModel boundary
// mutations, and controller super.handleEvent fallback.
unittest {
  auto ui = new UiSystemImpl(null);
  auto sbCtrl = registerScrollbars(ui);
  auto vlCtrl = registerVirtList(ui);
  auto vlView = cast(VirtListWidgetView)
    ui.getWidgetViews().findByName(virtListWidgetViewName);
  auto sbView = cast(ScrollbarWidgetView)
    ui.getWidgetViews().findByName(scrollbarWidgetViewName);
  assert(vlView !is null && sbView !is null);

  // 1. VirtListModel boundary mutations
  auto bm = VirtListModel.withCount(5);
  bm.insertItems(100, 2); // clamps index to 5 -> count 7
  assert(bm.itemsCount == 7);
  bm.insertItems(0, 0); // no-op
  assert(bm.itemsCount == 7);
  bm.removeItems(10, 3); // out of bounds -> no-op
  assert(bm.itemsCount == 7);
  bm.removeItems(5, 10); // clamps to 2 removed -> count 5
  assert(bm.itemsCount == 5);
  bm.updateItems(10, 2); // out of bounds -> no-op
  bm.updateItems(3, 10); // clamps to 2
  assert(bm.getChangesCount() == 3);
  assert(bm.getChangesAfter(2).get ==
    [VirtListChange(VirtListChange.Kind.update, 3, 2)]);

  // 2. Controller super.handleEvent fallback for unrecognized view event
  VirtListBuilder b;
  Widget listRoot = b
    .name("boundList")
    .model(VirtListModel.withCount(10))
    .build(ui, null, RectF(0, 0, 320, 240));
  const unrelatedEv = ui.getEvents().register("test.virtList.unrelated");
  auto unknownEv = ViewAppEventBuilder(unrelatedEv)
    .widget(listRoot)
    .viewWidget(listRoot)
    .build();
  auto hr = vlCtrl.handleEvent(unknownEv);
  assert(hr == HandleResult.nothing());
  assert(!hr.consume);

  // 3. Rebinding existing registered VirtList syncs new model count
  auto reboundModel = VirtListModel.withCount(42);
  auto reboundTracker = ModelTracker!VirtListModel(reboundModel);
  vlView.bindModel(listRoot, reboundTracker);
  assert(vlView.viewport(listRoot).components.virtList.itemsCount == 42);

  // 4. Unregistered tree bindModel binds scrollbar trackers to ScrollbarView
  vlView.unregisterViewWidget(listRoot);
  assert(!vlView.isWidgetRegistered(listRoot));
  auto treeModel = VirtListModel.withCount(25);
  auto treeTracker = ModelTracker!VirtListModel(treeModel);
  vlView.bindModel(listRoot, treeTracker);
  assert(vlView.isWidgetRegistered(listRoot));
  assert(vlView.viewport(listRoot).components.virtList.itemsCount == 25);

  Widget mainSb = vlView.mainScrollbar(listRoot);
  assert(mainSb !is null);
  // Metrics feedback updates the newly bound main scrollbar model & arrow state
  auto metricsEv = ViewAppEventBuilder(
    ui.getEvents().set!VirtListEvents().metricsChanged)
    .widget(listRoot)
    .viewWidget(listRoot)
    .payload(VirtListComponent.AppEventViewValue.pack(
      VirtListComponent.PackParams(1000.0f, 200.0f, 0.0f, 100.0f, 100.0f,
        0.0f, 0, 5)
    ))
    .build();
  vlCtrl.handleEvent(metricsEv);
  sbView.update();
  assert(sbView.incButton(mainSb).inputEnabled);

  ui.releaseWidget(listRoot);
}

version (unittest) {
  /// Lays out `root` and its list, and passes the metrics to `ctrl`.
  void layoutListForTest(
    Widget root,
    VirtListWidgetView view,
    VirtListWidgetViewController ctrl
  ) {
    import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
    import yguilib.widgets.internal.layout_system : LayoutSystem;
    import yguilib.widgets.internal.virtlist_system : VirtListSystem;
    import yguilib.widgets.system : WidgetSystemContext;
    import yguilib.widgets.test_fixture : MockWidgetSystemHost;

    auto host = new MockWidgetSystemHost();
    host.getWidgetViews().register(virtListWidgetViewName, view);
    WidgetSystemContext ctx;
    ctx.host = host;
    ctx.root = root;
    ctx.unclippedWidgets = new VisibleWidgetsCollector()
      .collectVisibleWithViewport(root, 400, 300, true).dup;
    ctx.visibleWidgets = ctx.unclippedWidgets;
    new LayoutSystem().layout(ctx);
    auto listSystem = new VirtListSystem(host);
    listSystem.layout(ctx);
    listSystem.postLayout(ctx);
    foreach (ev; host.sentEvents) {
      ctrl.handleEvent(ev);
    }
    view.update();
  }
}

// Without the cross scrollbar in both directions: the parts, the space of the
// viewport, scrolling, and binding a model to the unregistered tree.
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  registerScrollbars(ui);
  auto ctrl = registerVirtList(ui);
  auto view = findWidgetView!VirtListWidgetView(ui, virtListWidgetViewName);
  const events = ui.getEvents().set!VirtListEvents();

  foreach (dir; [FlexDirection.column, FlexDirection.row]) {
    const bool isColumn = dir == FlexDirection.column;
    auto provider = new DemoTestRowProvider(ui);
    provider.isRow = !isColumn;
    VirtListStyle style;
    VirtListBuilder b;
    Widget root = b
      .name("noCross")
      .model(VirtListModel.withCount(100))
      .provider(provider)
      .direction(dir)
      .crossScrollbar(false)
      .defaultItemSize(40.0f)
      .style(style)
      .build(ui, null, RectF(0, 0, 400, 300));
    verifyAllNamed(root);
    assert(root.getChildren().length == (isColumn ? 1 : 2));

    void check(size_t itemsCount) {
      Widget vp = view.viewport(root);
      Widget bar = view.mainScrollbar(root);
      assert(vp !is null && bar !is null);
      assert(view.crossScrollbar(root) is null);
      assert(bar.components.flexContainer.direction == dir);
      assert(vp.components.virtList.itemsCount == itemsCount);

      layoutListForTest(root, view, ctrl);
      const float taken = style.scrollbarThickness + style.scrollbarGap;
      assert(vp.rect.width == (isColumn ? 400.0f - taken : 400.0f));
      assert(vp.rect.height == (isColumn ? 300.0f : 300.0f - taken));

      const offset = ScrollPos(400);
      ctrl.handleEvent(ViewAppEventBuilder(events.mainScroll)
        .widget(bar).viewWidget(bar).payload(offset).build());
      layoutListForTest(root, view, ctrl);
      assert(view.entries[root].handle.get().firstVisibleIndex > 5);
      assert(view.entries[root].mainScrollbarHandle.get().value == 400);
    }

    check(100);
    view.unregisterViewWidget(root);
    assert(view.mainScrollbar(root) is null);
    view.bindModelWithModel(root, VirtListModel.withCount(70));
    check(70);
    ui.releaseWidget(root);
    assert(!view.isWidgetRegistered(root));
  }
}

// VirtListBuilder default Size and fluent sizing overrides
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  VirtListBuilder defB;
  Widget defW = defB.build(ui, null, RectF(0, 0, 500, 300));
  assert(defW.components.size !is null);
  assert(defW.components.size.width == Dimension(500.0f, SizingMode.fixed));
  assert(defW.components.size.height == Dimension(300.0f, SizingMode.fixed));

  VirtListBuilder fillB;
  Widget fillW = fillB
    .sizing(SizeOptions()
      .withFractionWidth(1.0f)
      .withFractionHeight(1.0f)
      .withMinWidth(1.0f)
      .withMinHeight(1.0f))
    .build(ui, null, RectF());
  assert(fillW.components.size.width == Dimension(1.0f, SizingMode.fraction));
  assert(fillW.components.size.height == Dimension(1.0f, SizingMode.fraction));
  assert(fillW.components.size.minWidth == 1.0f);
  assert(fillW.components.size.minHeight == 1.0f);
}
