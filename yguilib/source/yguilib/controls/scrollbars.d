/**
 * scrollbars.d - Reusable composite vertical and horizontal Scrollbar widget,
 * WidgetView, and WidgetViewController.
 */
module yguilib.controls.scrollbars;

import std.algorithm.comparison : clamp, max, min;
import std.math.rounding : round;
import std.typecons : Nullable, nullable;
import yguilib.controller : HandleResult;
import yguilib.controls.button : ArrowButtonSpec, buildArrowButton;
import yguilib.controls.options : SizeOptions;
import yguilib.controls.internal.common : ControlBase, FaceSpec, applyFace,
  assertEventRegistered, decArrowIcon, emitViewPayloadEvent,
  findArrowComposite, firstPositive, identityEventMap, incArrowIcon,
  registerWidgetViewPair;
import yguilib.controls.internal.composite_view : ModelHandleBinding,
  bindCompositeModel, ensureViewWidgetRegistered, entryField, findBuilderView,
  findEntry, findOwningView;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId, EventIdMap, EventRegistry,
  nullEventId;
import yguilib.events.payload : ViewEventDef;
import yguilib.model : ModelTracker, VersionedModel;
import yguilib.model_store : ModelHandle, ModelReader;
import yguilib.render.render_types : PointF, RectF, ReliefFill;
import yguilib.style : ButtonStyle, reliefRaised, reliefSunken,
  ScrollbarStyle;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : applyBgAndBorderColors, applyRelief;
import yguilib.widgets.icon_comp : VectorIcon;
import yguilib.widgets.input_comp : CursorCapture, MouseEvent, PressRepeat;
import yguilib.widgets.internal.layout_axis : Axis;
import yguilib.widgets.layout_comp : AlignItems, Dimension, FlexDirection,
  Insets, JustifyContent, Size, SizingMode;
import yguilib.widgets.scroll_comp : ScrollableArea;
import yguilib.widgets.widget_sync : assignIfChanged, updateInputEnabled;
import yguilib.widgets.widget_view : WidgetViewBase,
  WidgetViewControllerBase;

/// Scrollbar position payload emitted on `changed` (or configured `event`).
struct ScrollPos {
  long offset;
}

/// Drag active/inactive payload emitted on a scrollbar's `dragEvent`.
struct DragState {
  bool active;
}

/// Event set of the scrollbar control (prefix `"yguilib.scrollbar"`),
/// registered by `registerControlEvents`.
struct ScrollbarEvents {
  /// Clicking the decrement arrow button.
  EventId dec;
  /// Clicking the increment arrow button.
  EventId inc;
  /// Clicking on the free track area.
  EventId trackDown;
  /// Track ScrollableArea resize.
  EventId trackChanged;
  /// Track mouseDrag (jump-mode scrub).
  EventId trackDrag;
  /// Track mouseUp (ends a jump-mode scrub).
  EventId trackUp;
  /// Thumb mouseDown.
  EventId thumbDown;
  /// Thumb mouseDrag.
  EventId thumbDrag;
  /// Thumb mouseUp.
  EventId thumbUp;
  /// Default event emitted when the scrollbar position changes.
  ViewEventDef!ScrollPos changed;
}

/// Registered name of ScrollbarWidgetView in UiRegistry.
enum scrollbarWidgetViewName = "ScrollbarWidgetView";

/// Registered name of ScrollbarWidgetViewController in UiRegistry.
enum scrollbarWidgetViewControllerName = "ScrollbarWidgetViewController";

/// Behavior of a mouse-down on the free track area (outside the thumb).
enum ScrollbarTrackClick {
  /// Pages the value by `visibleSize` towards the click point.
  page,
  /// Centres the thumb on the click point, then drags the thumb while the
  /// button is held (scrub).
  jump,
}

/**
 * Versioned model tracking scrollbar bounds, position, visible window size,
 * step increment, reporting mode, and track click behavior.
 */
final class ScrollbarModel : VersionedModel {
  /// Minimum value (inclusive).
  long min = 0;
  /// Maximum value (inclusive).
  long max = 100;
  /// Current scroll value in `[min, max]`.
  long value = 0;
  /// Visible window size in units of `min`/`max`/`value` (also page step).
  long visibleSize = 20;
  /// Step increment for arrow button clicks.
  long stepSize = 5;
  /// When true, dragging updates visuals smoothly and emits the position
  /// change event only after the mouse button is released.
  bool reportOnReleaseOnly = false;
  /// What a mouse-down on the free track area does (page or jump).
  ScrollbarTrackClick trackClick = ScrollbarTrackClick.page;

  /// Constructs a ScrollbarModel with default state.
  this() {
  }

  /// Returns effective upper bound (`max` clamped to `>= min`).
  long getEffMax() const nothrow @safe @nogc {
    return (max < min) ? min : max;
  }

  /// Returns non-negative value span `getEffMax() - min`.
  long getRange() const nothrow @safe @nogc {
    const long top = getEffMax();
    return (top > min) ? (top - min) : 0;
  }

  /// Clamps `v` into `[min, getEffMax()]`.
  long clampValue(long v) const nothrow @safe @nogc {
    const long top = getEffMax();
    if (v < min) {
      return min;
    }
    if (v > top) {
      return top;
    }
    return v;
  }

  /// Updates bounds, window, step, and clamped value; returns true if changed.
  bool updateMetrics(
    long minVal,
    long maxVal,
    long vis,
    long step,
    long val
  ) {
    const long normMax = (maxVal < minVal) ? minVal : maxVal;
    const long normVis = (vis < 1) ? 1 : vis;
    const long normStep = (step < 1) ? 1 : step;
    const long normVal = (val < minVal)
      ? minVal
      : ((val > normMax) ? normMax : val);

    if (
      min == minVal &&
      max == normMax &&
      visibleSize == normVis &&
      stepSize == normStep &&
      value == normVal
    ) {
      return false;
    }

    min = minVal;
    max = normMax;
    visibleSize = normVis;
    stepSize = normStep;
    value = normVal;
    return true;
  }

  /// Sets [min, max] range and clamps `value`.
  ScrollbarModel withRange(long minVal, long maxVal) {
    this.min = minVal;
    this.max = (maxVal < minVal) ? minVal : maxVal;
    this.value = clampValue(this.value);
    return this;
  }

  /// Sets and clamps `value` to [min, max].
  ScrollbarModel withValue(long val) {
    this.value = clampValue(val);
    return this;
  }

  /// Sets visible window size (clamped >= 1).
  ScrollbarModel withVisibleSize(long vis) {
    this.visibleSize = (vis < 1) ? 1 : vis;
    return this;
  }

  /// Sets arrow step increment (clamped >= 1).
  ScrollbarModel withStepSize(long step) {
    this.stepSize = (step < 1) ? 1 : step;
    return this;
  }

  /// Sets whether drag events are emitted only on release.
  ScrollbarModel withReportOnReleaseOnly(bool releaseOnly) {
    this.reportOnReleaseOnly = releaseOnly;
    return this;
  }

  /// Sets the free track area click behavior.
  ScrollbarModel withTrackClick(ScrollbarTrackClick mode) {
    this.trackClick = mode;
    return this;
  }
}

/// Returns a tracker of a new, empty `ScrollbarModel` stepping by `step`.
package(yguilib) ModelTracker!ScrollbarModel makeScrollTracker(long step) {
  auto m = new ScrollbarModel()
    .withRange(0, 0)
    .withValue(0)
    .withVisibleSize(1)
    .withStepSize(step);
  return ModelTracker!ScrollbarModel(m);
}

/// Parameters for registering a constructed Scrollbar with
/// `ScrollbarWidgetView`. Part widgets may be null in minimal configurations.
struct ScrollbarRegistration {
  Widget decBtn = null;
  Widget track = null;
  Widget thumb = null;
  Widget incBtn = null;
  ScrollbarStyle style;
  FlexDirection direction = FlexDirection.row;
  /// Position-change event; null = `ScrollbarEvents.changed`.
  EventId event;
  /// Thumb drag start/end event; null emits no drag events.
  EventId dragEvent;

  /// Sets the decrement arrow button.
  ref ScrollbarRegistration withDecButton(Widget btn) return {
    decBtn = btn;
    return this;
  }

  /// Sets the track widget.
  ref ScrollbarRegistration withTrack(Widget t) return {
    track = t;
    return this;
  }

  /// Sets the thumb widget.
  ref ScrollbarRegistration withThumb(Widget t) return {
    thumb = t;
    return this;
  }

  /// Sets the increment arrow button.
  ref ScrollbarRegistration withIncButton(Widget btn) return {
    incBtn = btn;
    return this;
  }

  /// Sets the scrollbar style.
  ref ScrollbarRegistration withStyle(in ScrollbarStyle s) return {
    style = s;
    return this;
  }

  /// Sets the flex layout direction.
  ref ScrollbarRegistration withDirection(FlexDirection dir) return {
    direction = dir;
    return this;
  }

  /// Sets the emitted position-change event (null =
  /// `ScrollbarEvents.changed`).
  ref ScrollbarRegistration withEvent(EventId id) return {
    event = id;
    return this;
  }

  /**
   * Sets the view event emitted with `value[0] = 1` when a thumb drag
   * starts and `value[0] = 0` when it ends (thumb up, zero range or widget
   * release). Null disables drag events.
   */
  ref ScrollbarRegistration withDragEvent(EventId id) return {
    dragEvent = id;
    return this;
  }
}

/// Thumb drag state change of one scrollbar, reported by
/// `ScrollbarWidgetView.takeDragChanges`.
struct ScrollbarDragChange {
  /// Scrollbar root widget (may be released for a release-ended drag).
  Widget viewWidget;
  /// Configured drag event (not null).
  EventId event;
  /// True when the drag started, false when it ended.
  bool dragging;
}

/// Internal bookkeeping entry tracking a registered Scrollbar composite.
private final class ScrollbarEntry {
  ModelHandle!ScrollbarModel handle;
  ModelReader!ScrollbarModel reader;
  /// Owning UiSystem; allowed to be null in isolated non-UiSystem tests.
  UiSystem ui;
  Widget viewWidget;
  Widget decBtn;
  Widget track;
  Widget thumb;
  Widget incBtn;
  ScrollbarStyle style;
  FlexDirection direction;
  EventId event;
  EventId dragEvent;
  /// `isDragging` as last reported through the drag event.
  bool reportedDragging = false;

  PointF lastTrackViewportSize = PointF(0.0f, 0.0f);
  float currentThumbLen = 20.0f;
  float currentThumbOffset = 0.0f;

  bool isDragging = false;
  float dragStartWindowPos = 0.0f;
  float dragStartThumbOffset = 0.0f;
  long dragStartValue = 0;
  long pendingValue = 0;

  bool viewDirty = false;

  this(ModelHandle!ScrollbarModel handle, Widget viewWidget, UiSystem ui) {
    assert(viewWidget !is null, "viewWidget must not be null");
    this.handle = handle;
    this.reader = handle.reader();
    this.viewWidget = viewWidget;
    this.ui = ui;
  }

  void syncFromModel() {
    if (!reader.changed()) {
      return;
    }
    const bool wasDragging = isDragging;
    ScrollbarWidgetView.syncEntryVisuals(this);
    if (wasDragging && !isDragging && !dragEvent.isNull && ui !is null) {
      reportedDragging = false;
      emitViewPayloadEvent(ui, dragEvent, viewWidget, DragState(false));
    }
  }
}

/**
 * WidgetView managing registered Scrollbar root widgets, computing
 * proportional thumb sizes and positions, handling arrow/track/drag
 * interactions, and synchronizing visuals with `ScrollbarModel`.
 */
final class ScrollbarWidgetView : WidgetViewBase {
  /// Registers a fully constructed Scrollbar composite with its parts.
  void registerScrollbar(
    Widget viewWidget,
    ref ModelTracker!ScrollbarModel tracker,
    ScrollbarRegistration reg
  ) {
    auto handle = handleFromModel(viewWidget, tracker.getSharedModel());
    registerScrollbarWithHandle(viewWidget, handle, reg);
  }

  /// Registers a fully constructed Scrollbar composite with a `ModelHandle`.
  void registerScrollbarWithHandle(
    Widget viewWidget,
    ModelHandle!ScrollbarModel handle,
    ScrollbarRegistration reg
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    ensureViewWidgetRegistered(this, viewWidget);
    auto entry = new ScrollbarEntry(handle, viewWidget, ui);
    entry.decBtn = reg.decBtn;
    entry.track = reg.track;
    entry.thumb = reg.thumb;
    entry.incBtn = reg.incBtn;
    entry.style = reg.style;
    entry.direction = reg.direction;
    entry.event = reg.event;
    entry.dragEvent = reg.dragEvent;
    entries[viewWidget] = entry;
    watchEntry(viewWidget, entry);
    ScrollbarWidgetView.syncEntryVisuals(entry);
    entry.reader.changed();
  }

  /// Associates a `ScrollbarModel` with a registered or newly built root.
  void bindModel(Widget viewWidget, ref ModelTracker!ScrollbarModel tracker) {
    assert(viewWidget !is null, "viewWidget must not be null");
    ensureViewWidgetRegistered(this, viewWidget);
    auto handle = handleFromModel(viewWidget, tracker.getSharedModel());
    if (auto entry = findEntry(entries, viewWidget)) {
      entry.handle = handle;
      entry.reader = handle.reader();
      watchEntry(viewWidget, entry);
      ScrollbarWidgetView.syncEntryVisuals(entry);
      entry.reader.changed();
    } else {
      auto found = findArrowComposite(viewWidget);
      ScrollbarRegistration reg;
      if (!found.isNull) {
        auto parts = found.get();
        reg.decBtn = parts.dec;
        reg.track = parts.middle;
        reg.thumb = parts.inner;
        reg.incBtn = parts.inc;
      }
      if (viewWidget.components.flexContainer !is null) {
        reg.direction = viewWidget.components.flexContainer.direction;
      }
      registerScrollbarWithHandle(viewWidget, handle, reg);
    }
  }

  /// Associates a `ScrollbarModel` instance with `viewWidget`.
  void bindModelWithModel(Widget viewWidget, ScrollbarModel model) {
    bindCompositeModel(this, viewWidget, model);
  }

  override void unregisterViewWidget(Widget viewWidget) {
    if (auto entry = findEntry(entries, viewWidget)) {
      if (entry.reportedDragging && !entry.dragEvent.isNull) {
        endedDrags ~= ScrollbarDragChange(
          viewWidget, entry.dragEvent, false
        );
      }
    }
    entries.remove(viewWidget);
    super.unregisterViewWidget(viewWidget);
  }

  /**
   * Returns the drag state changes not reported yet (drag starts and ends
   * of scrollbars with a drag event, including drags ended by
   * unregistering) and marks them reported.
   */
  ScrollbarDragChange[] takeDragChanges() {
    ScrollbarDragChange[] changes = endedDrags;
    endedDrags = null;
    foreach (viewWidget, entry; entries) {
      if (entry.dragEvent.isNull ||
          entry.isDragging == entry.reportedDragging) {
        continue;
      }
      entry.reportedDragging = entry.isDragging;
      changes ~= ScrollbarDragChange(
        viewWidget, entry.dragEvent, entry.isDragging
      );
    }
    return changes;
  }

  /// Returns the configured drag event, or the null id.
  EventId dragEvent(Widget viewWidget) {
    return entryField!"dragEvent"(entries, viewWidget);
  }

  /// Returns the decrement arrow button for `viewWidget`, or null.
  Widget decButton(Widget viewWidget) {
    return entryField!"decBtn"(entries, viewWidget);
  }

  /// Returns the increment arrow button for `viewWidget`, or null.
  Widget incButton(Widget viewWidget) {
    return entryField!"incBtn"(entries, viewWidget);
  }

  /// Returns the track widget for `viewWidget`, or null.
  Widget track(Widget viewWidget) {
    return entryField!"track"(entries, viewWidget);
  }

  /// Returns the thumb widget for `viewWidget`, or null.
  Widget thumb(Widget viewWidget) {
    return entryField!"thumb"(entries, viewWidget);
  }

  /// Returns the configured position-change event, or the null id (also
  /// when the default `ScrollbarEvents.changed` applies).
  EventId event(Widget viewWidget) {
    return entryField!"event"(entries, viewWidget);
  }

  /// Steps scrollbar value by `dir * stepSize` (arrow click).
  /// Returns the new value when changed, or null `Nullable` when unchanged.
  Nullable!long stepBy(Widget viewWidget, int dir) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null) {
      return Nullable!long.init;
    }
    const auto m = entry.handle.get();
    const long step = max(1L, m.stepSize);
    return applyModelValue(entry, m.value + cast(long) dir * step);
  }

  /// Steps scrollbar value by `-stepSize` (arrow click).
  /// Returns the new value when changed, or null `Nullable` when unchanged.
  Nullable!long stepDecrement(Widget viewWidget) {
    return stepBy(viewWidget, -1);
  }

  /// Steps scrollbar value by `+stepSize` (arrow click).
  /// Returns the new value when changed, or null `Nullable` when unchanged.
  Nullable!long stepIncrement(Widget viewWidget) {
    return stepBy(viewWidget, 1);
  }

  /**
   * Handles a mouse-down on the track free area. In `page` mode pages by
   * `visibleSize` towards the click. In `jump` mode centres the thumb on the
   * click (clamped to the track) and starts a thumb drag that continues
   * with track drag events until track up; clicks on the thumb or during a
   * drag are ignored.
   * Returns the new value when an event should be emitted now, or null
   * `Nullable` otherwise.
   */
  Nullable!long handleTrackClick(
    Widget viewWidget,
    in MouseEvent.AppEventViewValue mouseVal
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null || entry.track is null) {
      return Nullable!long.init;
    }
    const auto m = entry.handle.get();
    if (m.getRange() <= 0) {
      return Nullable!long.init;
    }

    const Axis ax = Axis.of(entry.direction);
    const RectF ca = entry.track.getContentArea();
    const float clickLocal = ax.mainCoord(
      PointF(mouseVal.localX, mouseVal.localY)
    );
    const float clickInContent = clickLocal - ax.mainPos(ca);
    const float thumbStart = entry.currentThumbOffset;
    const float thumbEnd = thumbStart + entry.currentThumbLen;
    const long page = max(1L, m.visibleSize);

    if (m.trackClick == ScrollbarTrackClick.jump) {
      if (entry.isDragging ||
          (clickInContent >= thumbStart && clickInContent <= thumbEnd)) {
        return Nullable!long.init;
      }
      return jumpToTrackClick(viewWidget, entry, mouseVal, clickInContent);
    }
    if (clickInContent < thumbStart) {
      return applyModelValue(entry, m.value - page);
    } else if (clickInContent > thumbEnd) {
      return applyModelValue(entry, m.value + page);
    }
    return Nullable!long.init;
  }

  /// Begins a thumb drag interaction on `mouseDown`.
  bool beginThumbDrag(
    Widget viewWidget,
    in MouseEvent.AppEventViewValue mouseVal
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null) {
      return false;
    }
    const auto m = entry.handle.get();
    if (m.getRange() <= 0) {
      return false;
    }

    startDrag(entry, mouseVal, entry.currentThumbOffset);
    return true;
  }

  /// Updates thumb position (and model value if live) during `mouseDrag`.
  /// Returns the new value if an event should be emitted now, or null
  /// `Nullable` otherwise.
  Nullable!long updateThumbDrag(
    Widget viewWidget,
    in MouseEvent.AppEventViewValue mouseVal
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null || !entry.isDragging) {
      return Nullable!long.init;
    }
    const auto m = entry.handle.get();
    const ThumbMetrics tm = computeThumbMetrics(entry);
    const float draggedOffset = computeDraggedOffset(
      entry, mouseVal, tm.maxTravel
    );

    long computedVal = tm.effMin;
    if (tm.range > 0 && tm.maxTravel > 0.0f) {
      const double norm =
        cast(double) draggedOffset / cast(double) tm.maxTravel;
      const long offsetUnits = cast(long) round(norm * cast(double) tm.range);
      computedVal = m.clampValue(tm.effMin + offsetUnits);
    }

    entry.pendingValue = computedVal;

    if (m.reportOnReleaseOnly) {
      applyThumbGeometry(entry, tm, draggedOffset);
      entry.viewDirty = true;
      return Nullable!long.init;
    }

    return applyModelValue(entry, computedVal);
  }

  /// Ends a thumb drag interaction on `mouseUp`.
  /// Returns the new value if a deferred event should be emitted now, or null
  /// `Nullable` otherwise.
  Nullable!long endThumbDrag(Widget viewWidget) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null || !entry.isDragging) {
      return Nullable!long.init;
    }
    entry.isDragging = false;
    const bool reportOnRelease = entry.handle.get().reportOnReleaseOnly;
    const long targetVal = entry.pendingValue;

    Nullable!long newValue = Nullable!long.init;
    if (reportOnRelease) {
      newValue = applyModelValue(entry, targetVal);
    }
    syncEntryVisuals(entry);
    entry.viewDirty = true;
    return newValue;
  }

  /// Handles layout feedback from `track`'s `ScrollableArea` when resized.
  bool handleTrackChanged(
    Widget viewWidget,
    in ScrollableArea.AppEventViewValue val
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null) {
      return false;
    }
    entry.lastTrackViewportSize = val.viewportSize;
    syncEntryVisuals(entry);
    return true;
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
  UiSystem ui = null;

private:
  ModelHandle!ScrollbarModel handleFromModel(
    Widget viewWidget, ScrollbarModel model
  ) {
    if (ui !is null) {
      if (auto store = ui.getModelStore()) {
        return store.ensureRegisteredForWidget(viewWidget, model);
      }
    }
    return ModelHandle!ScrollbarModel(model);
  }

  static void watchEntry(Widget viewWidget, ScrollbarEntry entry) {
    if (entry.ui is null || entry.handle.getSlotId().isNull) {
      return;
    }
    if (auto store = entry.ui.getModelStore()) {
      store.watchWidgetView(
        entry.handle.getSlotId(), viewWidget, &entry.syncFromModel
      );
    }
  }
  struct ThumbMetrics {
    long effMin;
    long effMax;
    long range;
    float trackLen;
    float thumbLen;
    float maxTravel;
  }

  ScrollbarEntry[Widget] entries;
  /// Drag ends of unregistered scrollbars, drained by `takeDragChanges`.
  ScrollbarDragChange[] endedDrags;

  static ThumbMetrics computeThumbMetrics(ScrollbarEntry entry) {
    assert(entry !is null, "entry must not be null");
    const auto m = entry.handle.get();
    const long effMin = m.min;
    const long effMax = m.getEffMax();
    const long range = m.getRange();
    const float trackLen = trackMainLength(entry);
    const float thumbLen = computeThumbLength(
      trackLen,
      range,
      m.visibleSize,
      entry.style.minThumbSize
    );
    const float maxTravel = max(0.0f, trackLen - thumbLen);
    return ThumbMetrics(
      effMin, effMax, range, trackLen, thumbLen, maxTravel
    );
  }

  /// Starts a thumb drag from `startOffset` at the cursor of `mouseVal`.
  static void startDrag(
    ScrollbarEntry entry,
    in MouseEvent.AppEventViewValue mouseVal,
    float startOffset
  ) {
    const auto m = entry.handle.get();
    const Axis ax = Axis.of(entry.direction);
    entry.isDragging = true;
    entry.dragStartWindowPos = ax.mainCoord(
      PointF(mouseVal.windowX, mouseVal.windowY)
    );
    entry.dragStartThumbOffset = startOffset;
    entry.dragStartValue = m.clampValue(m.value);
    entry.pendingValue = entry.dragStartValue;
    updateThumbColors(entry, false);
    entry.viewDirty = true;
  }

  /// Jump mode: centres the thumb on `clickInContent` and starts a drag
  /// there. Returns the value to emit now, or null `Nullable`.
  Nullable!long jumpToTrackClick(
    Widget viewWidget,
    ScrollbarEntry entry,
    in MouseEvent.AppEventViewValue mouseVal,
    float clickInContent
  ) {
    const ThumbMetrics tm = computeThumbMetrics(entry);
    const float target = clamp(
      clickInContent - tm.thumbLen / 2.0f, 0.0f, tm.maxTravel
    );
    startDrag(entry, mouseVal, target);
    // Zero delta from the drag start: the dragged offset equals `target`.
    return updateThumbDrag(viewWidget, mouseVal);
  }

  static float computeDraggedOffset(
    const ref ScrollbarEntry entry,
    const ref MouseEvent.AppEventViewValue mouseVal,
    float maxTravel
  ) {
    const Axis ax = Axis.of(entry.direction);
    const float curPos = ax.mainCoord(
      PointF(mouseVal.windowX, mouseVal.windowY)
    );
    const float deltaPx = curPos - entry.dragStartWindowPos;
    return clamp(entry.dragStartThumbOffset + deltaPx, 0.0f, maxTravel);
  }

  Nullable!long applyModelValue(ScrollbarEntry entry, long candidateVal) {
    auto m = entry.handle.get();
    const long clamped = m.clampValue(candidateVal);
    if (clamped == m.value) {
      return Nullable!long.init;
    }

    auto editable = entry.handle.edit();
    editable.value = clamped;
    entry.handle.commit(editable);
    syncEntryVisuals(entry);
    entry.viewDirty = true;
    return Nullable!long(clamped);
  }

  static void syncEntryVisuals(ScrollbarEntry entry) {
    assert(entry !is null, "entry must not be null");
    const auto m = entry.handle.get();
    const ThumbMetrics tm = computeThumbMetrics(entry);
    const long val = m.clampValue(m.value);
    if (tm.range == 0) {
      entry.isDragging = false;
    }

    float thumbOffset = 0.0f;
    if (entry.isDragging && m.reportOnReleaseOnly) {
      thumbOffset = clamp(entry.currentThumbOffset, 0.0f, tm.maxTravel);
    } else if (tm.range > 0 && tm.maxTravel > 0.0f) {
      const double norm =
        cast(double) (val - tm.effMin) / cast(double) tm.range;
      thumbOffset = clamp(
        cast(float) (tm.maxTravel * norm), 0.0f, tm.maxTravel
      );
    }

    applyThumbGeometry(entry, tm, thumbOffset);
    updateThumbColors(entry, tm.range == 0);
    updateArrowStates(entry, val, tm.effMin, tm.effMax);
  }

  static float trackMainLength(ScrollbarEntry entry) {
    const Axis ax = Axis.of(entry.direction);
    const float cachedLen = ax.mainCoord(entry.lastTrackViewportSize);
    if (cachedLen > 0.0f) {
      return cachedLen;
    }
    if (entry.track !is null) {
      const float caLen = ax.mainSize(entry.track.getContentArea());
      const float rawLen = ax.mainSize(entry.track.rect);
      return firstPositive(caLen, rawLen, 0.0f);
    }
    return 0.0f;
  }

  static float computeThumbLength(
    float trackLen,
    long range,
    long visibleSize,
    float minThumbSize
  ) {
    if (trackLen <= 0.0f) {
      return 0.0f;
    }
    if (range <= 0) {
      return trackLen;
    }
    const long vis = max(1L, visibleSize);
    const double ratio =
      cast(double) vis / (cast(double) range + cast(double) vis);
    float thumbLen = cast(float) (trackLen * ratio);
    const float effMinLen = min(trackLen, max(1.0f, minThumbSize));
    if (thumbLen < effMinLen) {
      thumbLen = effMinLen;
    }
    if (thumbLen > trackLen) {
      thumbLen = trackLen;
    }
    return thumbLen;
  }

  /**
   * Offset at which to show a thumb that is at `exactOffset`: a whole logical
   * pixel, so that slow movement, e.g. of a playback position, needs a layout
   * only once per pixel. The end stays exact, so that the thumb touches it.
   */
  static float shownThumbOffset(float exactOffset, float maxTravel) {
    return exactOffset >= maxTravel
      ? maxTravel : min(round(exactOffset), maxTravel);
  }

  static void applyThumbGeometry(
    ScrollbarEntry entry,
    in ThumbMetrics tm,
    float exactOffset
  ) {
    const float thumbLen = tm.thumbLen;
    entry.currentThumbLen = thumbLen;
    // Exact: a drag starts from it, and must not change the value by itself.
    entry.currentThumbOffset = exactOffset;
    if (entry.thumb is null) {
      return;
    }
    // A dragged thumb follows the pointer.
    const float thumbOffset = entry.isDragging
      ? exactOffset : shownThumbOffset(exactOffset, tm.maxTravel);
    const Axis ax = Axis.of(entry.direction);
    const bool changed = applyThumbSizeAndAnchor(
      entry, ax, thumbLen, thumbOffset
    );

    const RectF trackCa = (entry.track !is null)
      ? entry.track.getContentArea()
      : RectF(0, 0, 0, 0);
    if (ax.isRow) {
      entry.thumb.rect.x = trackCa.x + thumbOffset;
      entry.thumb.rect.y = trackCa.y;
      entry.thumb.rect.width = thumbLen;
      if (trackCa.height > 0.0f) {
        entry.thumb.rect.height = trackCa.height;
      }
    } else {
      entry.thumb.rect.x = trackCa.x;
      entry.thumb.rect.y = trackCa.y + thumbOffset;
      if (trackCa.width > 0.0f) {
        entry.thumb.rect.width = trackCa.width;
      }
      entry.thumb.rect.height = thumbLen;
    }

    if (changed) {
      entry.thumb.update(WidgetUpdateScope.layout);
    }
  }

  static bool applyThumbSizeAndAnchor(
    ScrollbarEntry entry,
    Axis ax,
    float thumbLen,
    float thumbOffset
  ) {
    bool changed = false;
    if (entry.thumb.components.size !is null) {
      auto sz = entry.thumb.components.size;
      if (ax.isRow && sz.width.value != thumbLen) {
        sz.width = Dimension(thumbLen, SizingMode.fixed);
        changed = true;
      } else if (!ax.isRow && sz.height.value != thumbLen) {
        sz.height = Dimension(thumbLen, SizingMode.fixed);
        changed = true;
      }
    }
    if (entry.thumb.components.anchor !is null) {
      auto anc = entry.thumb.components.anchor;
      if (ax.isRow && (anc.left.isNull || anc.left.get != thumbOffset)) {
        anc.left = nullable(thumbOffset);
        changed = true;
      } else if (!ax.isRow &&
          (anc.top.isNull || anc.top.get != thumbOffset)) {
        anc.top = nullable(thumbOffset);
        changed = true;
      }
    }
    return changed;
  }

  static void updateThumbColors(ScrollbarEntry entry, bool disabled) {
    if (entry.thumb is null) {
      return;
    }
    const bool enabledChanged = assignIfChanged(
      entry.thumb.inputEnabled, !disabled
    );
    applyRelief(
      entry.thumb, disabled ? ButtonStyle.init.disabledRelief : reliefRaised
    );
    if (disabled) {
      applyBgAndBorderColors(
        entry.thumb, entry.style.disabled.bg, entry.style.disabled.border
      );
    } else if (entry.isDragging) {
      applyBgAndBorderColors(
        entry.thumb, entry.style.thumbDrag.bg, entry.style.thumbDrag.border
      );
    } else {
      applyBgAndBorderColors(
        entry.thumb, entry.style.thumb.bg, entry.style.thumb.border
      );
    }
    if (enabledChanged && !entry.thumb.getDirty()) {
      entry.thumb.update(WidgetUpdateScope.visuals);
    }
  }

  static void updateArrowStates(
    ScrollbarEntry entry,
    long val,
    long effMin,
    long effMax
  ) {
    const bool canDec = (effMax > effMin && val > effMin);
    const bool canInc = (effMax > effMin && val < effMax);
    // StateLookSystem applies normal/disabled colours in postLayout.
    updateInputEnabled(entry.decBtn, canDec);
    updateInputEnabled(entry.incBtn, canInc);
  }
}

/**
 * WidgetViewController reacting to internal Scrollbar child events, updating
 * `ScrollbarModel`, and dispatching position-change `AppEvent` notifications.
 */
final class ScrollbarWidgetViewController : WidgetViewControllerBase {
  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    super(uiSystem);
    fEvents = getUiSystem().getEvents().set!ScrollbarEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view || ev.getView().viewWidget is null) {
      return super.handleEvent(ev);
    }

    auto sbv =
      findOwningView!ScrollbarWidgetView(views, ev.getView().viewWidget);
    if (sbv !is null && handleScrollbarViewEvent(sbv, ev)) {
      emitDragChanges();
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

  /// Unregisters `viewWidget` (also on release), emitting the drag end
  /// if it was mid-drag.
  override void unregisterViewWidget(Widget viewWidget) {
    super.unregisterViewWidget(viewWidget);
    emitDragChanges();
  }

private:
  ScrollbarEvents fEvents;

  /// Sends the drag event of every unreported thumb drag start or end.
  void emitDragChanges() {
    foreach (v; views) {
      auto sbv = cast(ScrollbarWidgetView) v;
      if (sbv is null) {
        continue;
      }
      foreach (ch; sbv.takeDragChanges()) {
        emitViewPayloadEvent(
          getUiSystem(), ch.event, ch.viewWidget, DragState(ch.dragging)
        );
      }
    }
  }

  bool handleScrollbarViewEvent(ScrollbarWidgetView sbv, AppEvent ev) {
    Widget viewWidget = ev.getView().viewWidget;
    const id = ev.getView().id;
    Nullable!long newValue = Nullable!long.init;

    if (id == fEvents.dec) {
      newValue = sbv.stepDecrement(viewWidget);
    } else if (id == fEvents.inc) {
      newValue = sbv.stepIncrement(viewWidget);
    } else if (id == fEvents.trackDown) {
      const mouseVal =
        ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
      newValue = sbv.handleTrackClick(viewWidget, mouseVal);
      // A jump-mode scrub reports its drag start before the jump value, as
      // a thumb drag does, so listeners treat the jump as part of the drag.
      emitDragChanges();
    } else if (id == fEvents.thumbDown) {
      const mouseVal =
        ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
      sbv.beginThumbDrag(viewWidget, mouseVal);
    } else if (id == fEvents.thumbDrag || id == fEvents.trackDrag) {
      // Track drags only act during a jump-mode scrub (no-op otherwise).
      const mouseVal =
        ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
      newValue = sbv.updateThumbDrag(viewWidget, mouseVal);
    } else if (id == fEvents.thumbUp || id == fEvents.trackUp) {
      newValue = sbv.endThumbDrag(viewWidget);
    } else if (id == fEvents.trackChanged) {
      const scrollVal =
        ev.getView().payload.get!(ScrollableArea.AppEventViewValue)();
      sbv.handleTrackChanged(viewWidget, scrollVal);
    } else {
      return false;
    }

    if (!newValue.isNull) {
      const configured = sbv.event(viewWidget);
      emitViewPayloadEvent(
        getUiSystem(), configured.isNull ? fEvents.changed.id : configured,
        viewWidget, ScrollPos(newValue.get())
      );
    }
    return true;
  }
}

/**
 * Fluent builder constructing a horizontal or vertical Scrollbar widget tree
 * and registering it with `ScrollbarWidgetView` via `UiRegistry`.
 */
struct ScrollbarBuilder {
  /// Sets the root widget name (a default is used when empty).
  ref ScrollbarBuilder name(string controlName) return {
    fBase.setName(controlName);
    return this;
  }

  /// Sets the sizing; unset axes take the thickness or the build rectangle.
  ref ScrollbarBuilder sizing(SizeOptions s) return {
    fBase.setSizing(s);
    return this;
  }

  /// Binds a `ScrollbarModel` instance.
  ref ScrollbarBuilder model(ScrollbarModel m) return {
    fModel.setModel(m);
    return this;
  }

  /// Binds an existing `ModelHandle!ScrollbarModel`.
  ref ScrollbarBuilder modelHandle(ModelHandle!ScrollbarModel h) return {
    fModel.setHandle(h);
    return this;
  }

  /// Binds an existing `ModelTracker!ScrollbarModel`.
  ref ScrollbarBuilder modelTracker(
    ref ModelTracker!ScrollbarModel tracker
  ) return {
    fModel.setTracker(tracker);
    return this;
  }

  /// Sets the registry used to look up `ScrollbarWidgetView` (null = the
  /// `UiSystem` passed to `build`).
  ref ScrollbarBuilder registry(UiRegistry reg) return {
    fRegistry = reg;
    return this;
  }

  /// Sets the position-change event (default `ScrollbarEvents.changed`).
  ref ScrollbarBuilder event(EventId id) return {
    fEventId = id;
    return this;
  }

  /// Sets the thumb drag start/end event (see
  /// `ScrollbarRegistration.withDragEvent`).
  ref ScrollbarBuilder dragEvent(EventId id) return {
    fDragEventId = id;
    return this;
  }

  ref ScrollbarBuilder direction(FlexDirection dir) return {
    flexDir = dir;
    return this;
  }

  ref ScrollbarBuilder style(in ScrollbarStyle s) return {
    cfg = s;
    return this;
  }

  ref ScrollbarBuilder thickness(float t) return {
    customThickness = t;
    return this;
  }

  /**
   * Builds the Scrollbar composite Widget tree.
   *
   * Params:
   *   ui = Active UiSystem (must not be null).
   *   parent = Parent widget (allowed to be null in isolated tests).
   *   rect = Initial rectangle of the Scrollbar root container.
   */
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");

    const string rootName = fBase.resolvedName();
    const Axis ax = Axis.of(flexDir);
    const float barThickness = firstPositive(
      customThickness, cfg.thickness, 0.0f
    );

    const ev = ui.getEvents().set!ScrollbarEvents();
    const EventIdMap renameMap = identityEventMap([
      ev.dec, ev.inc, ev.trackDown, ev.trackDrag, ev.trackUp,
      ev.trackChanged, ev.thumbDown, ev.thumbDrag, ev.thumbUp
    ]);

    const Dimension mainDim = SizeOptions.fixedOrAuto(
      ax.isRow ? rect.width : rect.height
    );
    const Dimension crossDim = barThickness > 0.0f
      ? Dimension(barThickness, SizingMode.fixed)
      : SizeOptions.fixedOrAuto(ax.isRow ? rect.height : rect.width);
    Size rootSize = fBase.sizing.resolve(
      ax.isRow ? mainDim : crossDim,
      ax.isRow ? crossDim : mainDim
    );
    auto rootParts = fBase.startRoot(ui, parent, rect, rootSize);
    const RectF initRect = rootParts.rect;

    Widget root = rootParts.builder
      .flexDirection(flexDir)
      .gap(cfg.gap)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.stretch)
      .viewEvents(renameMap)
      .viewName(scrollbarWidgetViewName)
      .build();

    buildAndRegisterParts(BuildPartsParams(
      ui, root, rootName, initRect, ax, barThickness, ev
    ));
    return root;
  }

private:
  struct TrackBuildResult {
    Widget track;
    float estWidth;
    float estHeight;
  }

  struct BuildPartsParams {
    UiSystem ui;
    Widget root;
    string rootName;
    RectF rect;
    Axis ax;
    float barThickness;
    ScrollbarEvents ev;
  }

  struct TrackSpec {
    string rootName;
    RectF rect;
    Axis ax;
    float arrowW;
    float arrowH;
    float barThickness;
    ScrollbarEvents ev;
  }

  struct ThumbSpec {
    string rootName;
    Axis ax;
    float estTrackW;
    float estTrackH;
    ScrollbarEvents ev;
  }

  void buildAndRegisterParts(BuildPartsParams p) {
    const float arrowW = p.ax.isRow ? cfg.arrowButtonSize : p.barThickness;
    const float arrowH = p.ax.isRow ? p.barThickness : cfg.arrowButtonSize;
    auto decBtn = buildArrowButton(p.ui, p.root, makeArrowSpec(
      p.rootName ~ "DecBtn", PointF(arrowW, arrowH),
      p.ax.decArrowIcon(), p.ev.dec
    ));
    auto trackRes = buildTrack(p.ui, p.root, TrackSpec(
      p.rootName, p.rect, p.ax, arrowW, arrowH, p.barThickness, p.ev
    ));
    auto thumb = buildThumb(p.ui, trackRes.track, ThumbSpec(
      p.rootName, p.ax, trackRes.estWidth, trackRes.estHeight, p.ev
    ));
    auto incBtn = buildArrowButton(p.ui, p.root, makeArrowSpec(
      p.rootName ~ "IncBtn", PointF(arrowW, arrowH),
      p.ax.incArrowIcon(), p.ev.inc
    ));

    assertEventRegistered(
      p.ui.getEvents(), fEventId,
      "scrollbar event id is not registered in this registry"
    );
    assertEventRegistered(
      p.ui.getEvents(), fDragEventId,
      "scrollbar dragEvent id is not registered in this registry"
    );
    p.root.update(WidgetUpdateScope.parentView);
    auto reg = ScrollbarRegistration()
      .withDecButton(decBtn)
      .withTrack(trackRes.track)
      .withThumb(thumb)
      .withIncButton(incBtn)
      .withStyle(cfg)
      .withDirection(flexDir)
      .withEvent(fEventId)
      .withDragEvent(fDragEventId);
    if (auto sbv = findBuilderView!ScrollbarWidgetView(
        p.ui, fRegistry, scrollbarWidgetViewName
      )) {
      auto handle = fModel.resolveOrCreateForWidget(
        p.ui, p.root, () => new ScrollbarModel()
      );
      sbv.registerScrollbarWithHandle(p.root, handle, reg);
    }
  }

  /// Returns the spec of an arrow button of `size` showing `icon`.
  ArrowButtonSpec makeArrowSpec(
    string buttonName,
    PointF size,
    VectorIcon icon,
    EventId event
  ) const {
    ArrowButtonSpec spec;
    spec.name = buttonName;
    spec.width = size.x;
    spec.height = size.y;
    spec.icon = icon;
    spec.iconStyle = cfg.arrowIcon;
    spec.cornerRadius = cfg.cornerRadius;
    spec.padding = Insets.vh(cfg.arrowPadding.top, cfg.arrowPadding.left);
    spec.style.normal = cfg.arrow;
    spec.style.disabled = cfg.disabled;
    spec.style.sinkPx = cfg.arrowSinkPx;
    spec.borderWidth = cfg.arrowBorderWidth;
    spec.repeat = cfg.arrowRepeat;
    spec.event = event;
    return spec;
  }

  TrackBuildResult buildTrack(
    UiSystem ui,
    Widget root,
    in TrackSpec spec
  ) {
    const float estTrackW = spec.ax.isRow
      ? max(1.0f, spec.rect.width - 2.0f * (spec.arrowW + cfg.gap))
      : spec.barThickness;
    const float estTrackH = spec.ax.isRow
      ? spec.barThickness
      : max(1.0f, spec.rect.height - 2.0f * (spec.arrowH + cfg.gap));

    auto trackBuilder = WidgetBuilder.make(ui)
      .parent(root)
      .name(spec.rootName ~ "Track")
      .rect(RectF(0, 0, estTrackW, estTrackH))
      .component(
        spec.ax.isRow ? Size.fraction(1.0f, 0.0f) : Size.fraction(0.0f, 1.0f)
      )
      .minWidth(1.0f)
      .minHeight(1.0f)
      .paddingAll(cfg.trackPadding)
      .scrollableArea()
      .scrollClamp(false)
      .onScrollChanged(spec.ev.trackChanged)
      .onMouseDown(spec.ev.trackDown)
      .onMouseDrag(spec.ev.trackDrag, CursorCapture.capture)
      .onMouseUp(spec.ev.trackUp);
    // The border stays square-cornered, unlike a `FaceSpec` border.
    applyFace(trackBuilder, FaceSpec(
      cfg.trackBg, cfg.trackBorder, 0.0f, cfg.cornerRadius,
      reliefSunken, reliefFillFromAxis(spec.ax)
    ));
    trackBuilder.border(cfg.trackBorder).borderWidth(cfg.trackBorderWidth);
    return TrackBuildResult(trackBuilder.build(), estTrackW, estTrackH);
  }

  /// The bar is lit across its length.
  static ReliefFill reliefFillFromAxis(in Axis ax) {
    return ax.isRow ? ReliefFill.vertical : ReliefFill.horizontal;
  }

  Widget buildThumb(
    UiSystem ui,
    Widget track,
    in ThumbSpec spec
  ) {
    auto thumbBuilder = WidgetBuilder.make(ui)
      .parent(track)
      .name(spec.rootName ~ "Thumb")
      .rect(
        RectF(
          0,
          0,
          spec.ax.isRow ? cfg.minThumbSize : max(1.0f, spec.estTrackW - 2.0f),
          spec.ax.isRow ? max(1.0f, spec.estTrackH - 2.0f) : cfg.minThumbSize
        )
      )
      .onMouseDown(spec.ev.thumbDown)
      .onMouseDrag(spec.ev.thumbDrag, CursorCapture.capture)
      .onMouseUp(spec.ev.thumbUp);
    // The border stays square-cornered, unlike a `FaceSpec` border.
    applyFace(thumbBuilder, FaceSpec(
      cfg.thumb.bg, cfg.thumb.border, 0.0f, cfg.thumbCornerRadius,
      reliefRaised, reliefFillFromAxis(spec.ax)
    ));
    thumbBuilder.border(cfg.thumb.border).borderWidth(cfg.thumbBorderWidth);

    if (spec.ax.isRow) {
      thumbBuilder
        .fixedWidth(cfg.minThumbSize)
        .autoHeight()
        .anchorLeft(0.0f)
        .anchorTop(0.0f)
        .anchorBottom(0.0f);
    } else {
      thumbBuilder
        .autoWidth()
        .fixedHeight(cfg.minThumbSize)
        .anchorTop(0.0f)
        .anchorLeft(0.0f)
        .anchorRight(0.0f);
    }
    return thumbBuilder.build();
  }

  ControlBase fBase = ControlBase.withDefaultName("scrollbar");
  ModelHandleBinding!ScrollbarModel fModel;
  UiRegistry fRegistry;
  EventId fEventId;
  EventId fDragEventId;
  FlexDirection flexDir = FlexDirection.row;
  ScrollbarStyle cfg;
  float customThickness = 0.0f;
}

package(yguilib):

/// Parameters for building a flex-attached scrollbar inside a composite.
struct AttachedScrollbarSpec {
  string name;
  FlexDirection direction = FlexDirection.column;
  float thickness = 0.0f;
  float mainLength = 0.0f;
  EventId event;
  ScrollbarStyle style;
  /// Optional registry override; null falls back to `ui`.
  UiRegistry registry;
}

/// Builds a scrollbar sized to fill its main axis (`fraction(1.0f)`,
/// `min = 1.0f`) and fixed to `spec.thickness` on its cross axis. `parent` is
/// allowed to be null.
Widget buildAttachedScrollbar(
  UiSystem ui,
  Widget parent,
  ref ModelTracker!ScrollbarModel tracker,
  AttachedScrollbarSpec spec
) {
  const bool isRow = Axis.of(spec.direction).isRow;
  const RectF rect = isRow
    ? RectF(0, 0, spec.mainLength, spec.thickness)
    : RectF(0, 0, spec.thickness, spec.mainLength);
  SizeOptions sizing = isRow
    ? SizeOptions().withFractionWidth(1.0f).withMinWidth(1.0f)
      .withFixedHeight(spec.thickness)
    : SizeOptions().withFixedWidth(spec.thickness).withFractionHeight(1.0f)
      .withMinHeight(1.0f);
  ScrollbarBuilder sb;
  return sb
    .name(spec.name)
    .modelTracker(tracker)
    .event(spec.event)
    .direction(spec.direction)
    .thickness(spec.thickness)
    .style(spec.style)
    .sizing(sizing)
    .registry(spec.registry)
    .build(ui, parent, rect);
}

public:

/**
 * Registers a shared `ScrollbarWidgetView` and
 * `ScrollbarWidgetViewController` into `ui` and links them together.
 */
ScrollbarWidgetViewController registerScrollbars(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  auto ctrl = registerWidgetViewPair!(
    ScrollbarWidgetView,
    ScrollbarWidgetViewController
  )(ui);
  if (auto sbv = cast(ScrollbarWidgetView)
      ui.getWidgetViews().findByName(scrollbarWidgetViewName)) {
    sbv.ui = ui;
  }
  return ctrl;
}

// ScrollbarModel helpers (effMax, range, clampValue, updateMetrics).
unittest {
  auto metricsModel = new ScrollbarModel();
  assert(metricsModel.getEffMax() == 100);
  assert(metricsModel.getRange() == 100);
  assert(metricsModel.clampValue(-5) == 0);
  assert(metricsModel.clampValue(250) == 100);
  assert(metricsModel.updateMetrics(10, 5, 0, 0, 99));
  assert(metricsModel.min == 10);
  assert(metricsModel.max == 10);
  assert(metricsModel.getEffMax() == 10);
  assert(metricsModel.getRange() == 0);
  assert(metricsModel.visibleSize == 1);
  assert(metricsModel.stepSize == 1);
  assert(metricsModel.value == 10);
  assert(!metricsModel.updateMetrics(10, 5, 0, 0, 99));
}

// Horizontal scrollbar interaction: arrow steps, track paging, and live drag.
unittest {
  import std.math.algebraic : abs;
  import yguilib.widgets.test_fixture : RecordingUiSystem, verifyAllNamed;
  import yguilib.events.app_event : ViewAppEventBuilder;

  auto ui = new RecordingUiSystem();
  const sbEv = ui.getEvents().set!ScrollbarEvents();
  auto ctrl = registerScrollbars(ui);
  assert(ctrl !is null);

  auto sbView = cast(ScrollbarWidgetView)
    ui.getWidgetViews().findByName(scrollbarWidgetViewName);
  assert(sbView !is null);
  assert(
    ui.getWidgetViewControllers().findByName(scrollbarWidgetViewControllerName)
      is ctrl
  );

  auto model = new ScrollbarModel()
    .withRange(0, 100)
    .withValue(0)
    .withVisibleSize(25)
    .withStepSize(10);
  auto tracker = ModelTracker!ScrollbarModel(model);

  ScrollbarBuilder b;
  Widget sb = b
    .name("hScroll")
    .modelTracker(tracker)
    .event(ui.evId("hScrollPos"))
    .direction(FlexDirection.row)
    .build(ui, null, RectF(0, 0, 248, 22));

  assert(sb !is null);
  assert(sbView.isWidgetRegistered(sb));
  verifyAllNamed(sb);

  Widget decBtn = sbView.decButton(sb);
  Widget track = sbView.track(sb);
  Widget thumb = sbView.thumb(sb);
  Widget incBtn = sbView.incButton(sb);
  assert(
    decBtn !is null && track !is null && thumb !is null && incBtn !is null
  );
  assert(!decBtn.inputEnabled);
  assert(incBtn.inputEnabled);
  assert(decBtn.components.icon.getIcon() == Axis(true).decArrowIcon());
  assert(incBtn.components.icon.getIcon() == Axis(true).incArrowIcon());
  foreach (arrow; [decBtn, incBtn]) {
    auto comp = arrow.components.pressAction;
    assert(comp !is null);
    // Arrow buttons opt out of keyboard focus.
    assert(arrow.components.focus is null);
    assert(comp.repeat.enabled);
    assert(comp.repeat == PressRepeat(true, 400, 50));
    assert(arrow.components.textLabel.caption == "");
    // The style leaves room for a sink of 1 px.
    assert(arrow.components.stateLook.style.sinkPx == 1.0f);
    assert(arrow.components.size.padding.bottom == 1.0f);
  }

  AppEvent translateChildEv(Widget root, AppEvent ev) {
    sbView.translateEventForViewWidget(ev, root);
    return ev;
  }

  // Simulate layout feedback: track viewport width = 200
  auto tcDispatched = translateChildEv(
    sb,
    ViewAppEventBuilder(sbEv.trackChanged)
      .widget(track)
      .payload(
        ScrollableArea.AppEventViewValue.pack(
          PointF(0, 0), PointF(200, 16), PointF(0, 0)
        )
      )
      .build()
  );
  assert(ctrl.handleEvent(tcDispatched).consume);

  // ratio = 25 / (100 + 25) = 0.2 -> thumb width = 200 * 0.2 = 40
  assert(abs(thumb.rect.width - 40.0f) < 0.1f);
  assert(abs(thumb.components.anchor.left.get - 0.0f) < 0.1f);

  // Step increment via arrow button click -> value becomes 10
  ui.sentEvents = null;
  auto incEv = translateChildEv(
    sb,
    ViewAppEventBuilder(sbEv.inc).widget(incBtn).build()
  );
  assert(ctrl.handleEvent(incEv).consume);
  assert(model.value == 10);
  assert(decBtn.inputEnabled);
  assert(ui.sentEvents.length == 1);
  assert(ui.sentEvents[0].getView().id == ui.evId("hScrollPos"));
  assert(ui.sentEvents[0].getView().viewWidget is sb);
  assert(ui.sentEvents[0].getView().payload.get!ScrollPos().offset == 10);

  // Track click after thumb -> page increment (+25 -> 35)
  ui.sentEvents = null;
  auto trackClickRight = translateChildEv(
    sb,
    ViewAppEventBuilder(sbEv.trackDown)
      .widget(track)
      .payload(MouseEvent.AppEventViewValue.packLocal(150.0f, 8.0f, 1, true))
      .build()
  );
  ctrl.handleEvent(trackClickRight);
  assert(model.value == 35);
  assert(ui.sentEvents[$ - 1].getView().payload.get!ScrollPos().offset == 35);

  // Track click before thumb -> page decrement (-25 -> 10)
  ui.sentEvents = null;
  auto trackClickLeft = translateChildEv(
    sb,
    ViewAppEventBuilder(sbEv.trackDown)
      .widget(track)
      .payload(MouseEvent.AppEventViewValue.packLocal(5.0f, 8.0f, 1, true))
      .build()
  );
  ctrl.handleEvent(trackClickLeft);
  assert(model.value == 10);

  // Live thumb drag: travel = 200 - 40 = 160 px. +80 px -> +50 units -> 60.
  ui.sentEvents = null;
  ctrl.handleEvent(translateChildEv(
    sb,
    ViewAppEventBuilder(sbEv.thumbDown)
      .widget(thumb)
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(10, 5, 1, true, 0, 0, 50.0f, 10.0f)
      ))
      .build()
  ));

  ui.sentEvents = null;
  ctrl.handleEvent(translateChildEv(
    sb,
    ViewAppEventBuilder(sbEv.thumbDrag)
      .widget(thumb)
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(90, 5, 1, false, 80, 0, 130.0f, 10.0f)
      ))
      .build()
  ));
  assert(model.value == 60);
  assert(ui.sentEvents.length == 1);
  assert(ui.sentEvents[0].getView().id == ui.evId("hScrollPos"));
  assert(ui.sentEvents[0].getView().payload.get!ScrollPos().offset == 60);

  ctrl.handleEvent(translateChildEv(
    sb,
    ViewAppEventBuilder(sbEv.thumbUp)
      .widget(thumb)
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(90, 5, 1, false, 0, 0, 130.0f, 10.0f)
      ))
      .build()
  ));

  ui.releaseWidget(sb);
  assert(!sbView.isWidgetRegistered(sb));
  assert(sb.getReleased());
}

// Drag events: 1 on thumb down, 0 on thumb up, zero range and release.
unittest {
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;

  auto ui = new RecordingUiSystem();
  const sbEv = ui.getEvents().set!ScrollbarEvents();
  auto ctrl = registerScrollbars(ui);
  auto sbView = cast(ScrollbarWidgetView)
    ui.getWidgetViews().findByName(scrollbarWidgetViewName);

  AppEvent translateChildEv(Widget root, AppEvent ev) {
    sbView.translateEventForViewWidget(ev, root);
    return ev;
  }

  auto tracker = ModelTracker!ScrollbarModel(
    new ScrollbarModel().withRange(0, 100).withVisibleSize(25)
  );
  ScrollbarBuilder b;
  Widget sb = b
    .name("dragScroll")
    .modelTracker(tracker)
    .event(ui.evId("dragScrollPos"))
    .dragEvent(ui.evId("dragScrollDrag"))
    .build(ui, null, RectF(0, 0, 248, 22));
  assert(sbView.dragEvent(sb) == ui.evId("dragScrollDrag"));
  Widget thumb = sbView.thumb(sb);
  ctrl.handleEvent(translateChildEv(
    sb,
    ViewAppEventBuilder(sbEv.trackChanged)
      .widget(sbView.track(sb))
      .payload(ScrollableArea.AppEventViewValue.pack(
        PointF(0, 0), PointF(200, 16), PointF(0, 0)
      ))
      .build()
  ));

  AppEvent thumbEv(EventId name) {
    return translateChildEv(
      sb,
      ViewAppEventBuilder(name)
        .widget(thumb)
        .payload(MouseEvent.AppEventViewValue.pack(
          MouseEvent.PackParams(10, 5, 1, true, 0, 0, 50.0f, 10.0f)
        ))
        .build()
    );
  }

  bool sentDrag(ulong expected) {
    return ui.sentEvents.length == 1 &&
      ui.sentEvents[0].getView().id == ui.evId("dragScrollDrag") &&
      ui.sentEvents[0].getView().viewWidget is sb &&
      ui.sentEvents[0].getView().payload.get!DragState().active
        == (expected != 0);
  }

  // Thumb down -> 1, thumb up -> 0, a second up sends nothing.
  ui.sentEvents = null;
  ctrl.handleEvent(thumbEv(sbEv.thumbDown));
  assert(sentDrag(1));
  ui.sentEvents = null;
  ctrl.handleEvent(thumbEv(sbEv.thumbUp));
  assert(sentDrag(0));
  ui.sentEvents = null;
  ctrl.handleEvent(thumbEv(sbEv.thumbUp));
  assert(ui.sentEvents.length == 0);

  // A drag cancelled by a zero range (disable) ends with 0.
  ctrl.handleEvent(thumbEv(sbEv.thumbDown));
  ui.sentEvents = null;
  auto ed = tracker.edit();
  ed.withRange(0, 0);
  tracker.commit(ed);
  sbView.update();
  assert(sentDrag(0));

  // A drag cancelled by releasing the widget ends with 0.
  ed = tracker.edit();
  ed.withRange(0, 100);
  tracker.commit(ed);
  sbView.update();
  ctrl.handleEvent(thumbEv(sbEv.thumbDown));
  ui.sentEvents = null;
  ui.releaseWidget(sb);
  assert(sentDrag(0));

  // Without a drag event name, thumb down sends no drag event.
  ScrollbarBuilder plain;
  Widget plainSb = plain.name("plainScroll")
    .modelTracker(tracker)
    .build(ui, null, RectF(0, 0, 248, 22));
  assert(sbView.dragEvent(plainSb).isNull);
  ui.sentEvents = null;
  ctrl.handleEvent(translateChildEv(
    plainSb,
    ViewAppEventBuilder(sbEv.thumbDown)
      .widget(sbView.thumb(plainSb))
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(10, 5, 1, true, 0, 0, 50.0f, 10.0f)
      ))
      .build()
  ));
  assert(ui.sentEvents.length == 0);
}

// Report-on-release-only vertical mode, mid-drag sync, and min thumb clamping.
unittest {
  import std.math.algebraic : abs;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;

  auto ui = new RecordingUiSystem();
  const sbEv = ui.getEvents().set!ScrollbarEvents();
  auto ctrl = registerScrollbars(ui);
  auto sbView = cast(ScrollbarWidgetView)
    ui.getWidgetViews().findByName(scrollbarWidgetViewName);

  AppEvent translateChildEv(Widget root, AppEvent ev) {
    sbView.translateEventForViewWidget(ev, root);
    return ev;
  }

  auto relModel = new ScrollbarModel()
    .withRange(0, 100)
    .withValue(0)
    .withVisibleSize(25)
    .withStepSize(10)
    .withReportOnReleaseOnly(true);
  auto relTracker = ModelTracker!ScrollbarModel(relModel);
  ScrollbarBuilder relBuilder;
  Widget relSb = relBuilder
    .name("relScroll")
    .modelTracker(relTracker)
    .event(ui.evId("relScrollPos"))
    .direction(FlexDirection.column)
    .build(ui, null, RectF(0, 0, 22, 248));
  Widget relTrack = sbView.track(relSb);
  Widget relThumb = sbView.thumb(relSb);

  ctrl.handleEvent(translateChildEv(
    relSb,
    ViewAppEventBuilder(sbEv.trackChanged)
      .widget(relTrack)
      .payload(ScrollableArea.AppEventViewValue.pack(
        PointF(0, 0), PointF(16, 200), PointF(0, 0)
      ))
      .build()
  ));

  // Drag down by 80px -> thumb moves visually, model stays 0 until release
  ctrl.handleEvent(translateChildEv(
    relSb,
    ViewAppEventBuilder(sbEv.thumbDown)
      .widget(relThumb)
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(5, 10, 1, true, 0, 0, 10.0f, 30.0f)
      ))
      .build()
  ));

  ui.sentEvents = null;
  ctrl.handleEvent(translateChildEv(
    relSb,
    ViewAppEventBuilder(sbEv.thumbDrag)
      .widget(relThumb)
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(5, 90, 1, true, 0, 80, 10.0f, 110.0f)
      ))
      .build()
  ));
  assert(relModel.value == 0);
  assert(abs(relThumb.components.anchor.top.get - 80.0f) < 0.1f);
  assert(ui.sentEvents.length == 0);

  // External model update mid-drag preserves visual drag offset
  auto extEdit = relTracker.edit();
  extEdit.value = 10;
  relTracker.commit(extEdit);
  sbView.update();
  assert(abs(relThumb.components.anchor.top.get - 80.0f) < 0.1f);

  ui.sentEvents = null;
  ctrl.handleEvent(translateChildEv(
    relSb,
    ViewAppEventBuilder(sbEv.thumbUp)
      .widget(relThumb)
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(5, 90, 1, true, 0, 0, 10.0f, 110.0f)
      ))
      .build()
  ));
  assert(relModel.value == 50);
  assert(ui.sentEvents.length == 1);
  assert(ui.sentEvents[0].getView().id == ui.evId("relScrollPos"));
  assert(ui.sentEvents[0].getView().payload.get!ScrollPos().offset == 50);

  // Minimum thumb size clamping when range is huge
  auto hugeModel = new ScrollbarModel()
    .withRange(0, 100000)
    .withValue(0)
    .withVisibleSize(10)
    .withStepSize(10);
  ScrollbarBuilder hugeBuilder;
  Widget hugeSb = hugeBuilder
    .name("hugeScroll")
    .model(hugeModel)
    .build(ui, null, RectF(0, 0, 248, 22));
  ctrl.handleEvent(translateChildEv(
    hugeSb,
    ViewAppEventBuilder(sbEv.trackChanged)
      .widget(sbView.track(hugeSb))
      .payload(ScrollableArea.AppEventViewValue.pack(
        PointF(0, 0), PointF(200, 16), PointF(0, 0)
      ))
      .build()
  ));
  assert(abs(sbView.thumb(hugeSb).rect.width - 20.0f) < 0.1f);
}

// Range == 0 disabled state, drag reset on zero range, and bindModel fallback.
unittest {
  import std.math.algebraic : abs;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;

  auto ui = new RecordingUiSystem();
  const sbEv = ui.getEvents().set!ScrollbarEvents();
  auto ctrl = registerScrollbars(ui);
  auto sbView = cast(ScrollbarWidgetView)
    ui.getWidgetViews().findByName(scrollbarWidgetViewName);

  AppEvent translateChildEv(Widget root, AppEvent ev) {
    sbView.translateEventForViewWidget(ev, root);
    return ev;
  }

  auto model = new ScrollbarModel()
    .withRange(0, 100)
    .withValue(20)
    .withVisibleSize(25);
  auto tracker = ModelTracker!ScrollbarModel(model);
  ScrollbarBuilder vb;
  Widget vSb = vb
    .name("vScroll")
    .modelTracker(tracker)
    .direction(FlexDirection.column)
    .build(ui, null, RectF(0, 0, 22, 248));
  Widget vTrack = sbView.track(vSb);
  Widget vThumb = sbView.thumb(vSb);

  ctrl.handleEvent(translateChildEv(
    vSb,
    ViewAppEventBuilder(sbEv.trackChanged)
      .widget(vTrack)
      .payload(ScrollableArea.AppEventViewValue.pack(
        PointF(0, 0), PointF(16, 200), PointF(0, 0)
      ))
      .build()
  ));
  assert(vThumb.inputEnabled);

  // Start drag, then drop range to 0 mid-drag -> clears isDragging & disables
  ctrl.handleEvent(translateChildEv(
    vSb,
    ViewAppEventBuilder(sbEv.thumbDown)
      .widget(vThumb)
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(5, 10, 1, true, 0, 0, 10.0f, 30.0f)
      ))
      .build()
  ));
  auto ed = tracker.edit();
  ed.withRange(0, 0);
  tracker.commit(ed);
  sbView.update();
  assert(!vThumb.inputEnabled);
  assert(!sbView.decButton(vSb).inputEnabled);
  assert(!sbView.incButton(vSb).inputEnabled);
  assert(abs(vThumb.rect.height - 200.0f) < 0.1f);
  // Subsequent drag event is ignored because isDragging was cleared
  auto dragAfterDisable = translateChildEv(
    vSb,
    ViewAppEventBuilder(sbEv.thumbDrag)
      .widget(vThumb)
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(5, 50, 1, true, 0, 40, 10.0f, 70.0f)
      ))
      .build()
  );
  ctrl.handleEvent(dragAfterDisable);
  assert(model.value == 0);

  // Unregistered vertical tree bindModel infers FlexDirection.column
  sbView.unregisterViewWidget(vSb);
  auto m2 = new ScrollbarModel().withRange(0, 100).withValue(50);
  auto t2 = ModelTracker!ScrollbarModel(m2);
  sbView.bindModel(vSb, t2);
  assert(sbView.isWidgetRegistered(vSb));
  assert(sbView.thumb(vSb) is vThumb);
  ctrl.handleEvent(translateChildEv(
    vSb,
    ViewAppEventBuilder(sbEv.trackChanged)
      .widget(vTrack)
      .payload(ScrollableArea.AppEventViewValue.pack(
        PointF(0, 0), PointF(16, 200), PointF(0, 0)
      ))
      .build()
  ));
  assert(vThumb.inputEnabled);
  assert(vThumb.rect.y > 0.0f);
}

// Jump track click: centring, clamping, thumb clicks, scrub drag, page mode.
unittest {
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;

  auto ui = new RecordingUiSystem();
  const sbEv = ui.getEvents().set!ScrollbarEvents();
  auto ctrl = registerScrollbars(ui);
  auto sbView = cast(ScrollbarWidgetView)
    ui.getWidgetViews().findByName(scrollbarWidgetViewName);

  AppEvent translateChildEv(Widget root, AppEvent ev) {
    sbView.translateEventForViewWidget(ev, root);
    return ev;
  }

  // Track viewport 200 px, thumb 40 px, travel 160 px over range 0..100.
  Widget makeBar(string name, ScrollbarModel m, FlexDirection dir) {
    const bool isRow = dir == FlexDirection.row;
    ScrollbarBuilder b;
    Widget sb = b.name(name)
      .model(m)
      .event(ui.evId(name ~ "Pos"))
      .dragEvent(ui.evId(name ~ "Drag"))
      .direction(dir)
      .build(
        ui, null, isRow ? RectF(0, 0, 248, 22) : RectF(0, 0, 22, 248)
      );
    ctrl.handleEvent(translateChildEv(
      sb,
      ViewAppEventBuilder(sbEv.trackChanged)
        .widget(sbView.track(sb))
        .payload(ScrollableArea.AppEventViewValue.pack(
          PointF(0, 0), isRow ? PointF(200, 16) : PointF(16, 200),
          PointF(0, 0)
        ))
        .build()
    ));
    return sb;
  }

  // Track mouse event at `pos` px into the track content along the main
  // axis; the window main coordinate is `pos + 1000`.
  void trackEv(Widget sb, EventId name, float pos) {
    Widget track = sbView.track(sb);
    const RectF ca = track.getContentArea();
    const bool isRow =
      sb.components.flexContainer.direction == FlexDirection.row;
    const float lx = isRow ? ca.x + pos : 5.0f;
    const float ly = isRow ? 5.0f : ca.y + pos;
    const float wx = isRow ? 1000.0f + pos : 5.0f;
    const float wy = isRow ? 5.0f : 1000.0f + pos;
    ctrl.handleEvent(translateChildEv(
      sb,
      ViewAppEventBuilder(name)
        .widget(track)
        .payload(MouseEvent.AppEventViewValue.pack(
          MouseEvent.PackParams(lx, ly, 1, true, 0, 0, wx, wy)
        ))
        .build()
    ));
  }

  void click(Widget sb, float pos) {
    trackEv(sb, sbEv.trackDown, pos);
    trackEv(sb, sbEv.trackUp, pos);
  }

  foreach (dir; [FlexDirection.row, FlexDirection.column]) {
    auto m = new ScrollbarModel()
      .withRange(0, 100)
      .withVisibleSize(25)
      .withTrackClick(ScrollbarTrackClick.jump);
    Widget sb = makeBar(dir == FlexDirection.row ? "jumpH" : "jumpV", m, dir);

    // Click at the track centre: thumb offset 100 - 20 = 80 -> value 50.
    click(sb, 100.0f);
    assert(m.value == 50);
    // Clicks near either end clamp to max and min.
    click(sb, 198.0f);
    assert(m.value == 100);
    click(sb, 2.0f);
    assert(m.value == 0);
    // A click on the thumb (0..40 px) changes nothing and starts no drag.
    ui.sentEvents = null;
    click(sb, 20.0f);
    assert(m.value == 0);
    assert(ui.sentEvents.length == 0);
  }

  // Jump + track drag/up: value follows the mouse; drag start/end events.
  auto liveModel = new ScrollbarModel()
    .withRange(0, 100)
    .withVisibleSize(25)
    .withTrackClick(ScrollbarTrackClick.jump);
  Widget live = makeBar("jumpLive", liveModel, FlexDirection.row);
  ui.sentEvents = null;
  trackEv(live, sbEv.trackDown, 100.0f);
  assert(liveModel.value == 50);
  // Drag start precedes the jump value.
  assert(ui.sentEvents.length == 2);
  assert(ui.sentEvents[0].getView().id == ui.evId("jumpLiveDrag"));
  assert(ui.sentEvents[0].getView().payload.get!DragState().active);
  assert(ui.sentEvents[1].getView().id == ui.evId("jumpLivePos"));
  assert(ui.sentEvents[1].getView().payload.get!ScrollPos().offset == 50);
  // +32 px -> offset 112 -> value 70.
  ui.sentEvents = null;
  trackEv(live, sbEv.trackDrag, 132.0f);
  assert(liveModel.value == 70);
  assert(ui.sentEvents.length == 1);
  assert(ui.sentEvents[0].getView().payload.get!ScrollPos().offset == 70);
  ui.sentEvents = null;
  trackEv(live, sbEv.trackUp, 132.0f);
  assert(liveModel.value == 70);
  assert(ui.sentEvents.length == 1);
  assert(ui.sentEvents[0].getView().id == ui.evId("jumpLiveDrag"));
  assert(!ui.sentEvents[0].getView().payload.get!DragState().active);

  // Jump + reportOnReleaseOnly: no value event until track up.
  auto relModel = new ScrollbarModel()
    .withRange(0, 100)
    .withVisibleSize(25)
    .withReportOnReleaseOnly(true)
    .withTrackClick(ScrollbarTrackClick.jump);
  Widget rel = makeBar("jumpRel", relModel, FlexDirection.row);
  ui.sentEvents = null;
  trackEv(rel, sbEv.trackDown, 100.0f);
  trackEv(rel, sbEv.trackDrag, 132.0f);
  assert(relModel.value == 0);
  foreach (ev; ui.sentEvents) {
    assert(ev.getView().id != ui.evId("jumpRelPos"));
  }
  ui.sentEvents = null;
  trackEv(rel, sbEv.trackUp, 132.0f);
  assert(relModel.value == 70);
  assert(ui.sentEvents.length == 2);
  assert(ui.sentEvents[0].getView().id == ui.evId("jumpRelPos"));
  assert(ui.sentEvents[0].getView().payload.get!ScrollPos().offset == 70);
  assert(ui.sentEvents[1].getView().id == ui.evId("jumpRelDrag"));
  assert(!ui.sentEvents[1].getView().payload.get!DragState().active);

  // Page mode: track drag/up events are no-ops.
  auto pageModel = new ScrollbarModel().withRange(0, 100).withVisibleSize(25);
  assert(pageModel.trackClick == ScrollbarTrackClick.page);
  Widget page = makeBar("jumpPage", pageModel, FlexDirection.row);
  ui.sentEvents = null;
  trackEv(page, sbEv.trackDown, 100.0f);
  assert(pageModel.value == 25);
  assert(ui.sentEvents.length == 1);
  ui.sentEvents = null;
  trackEv(page, sbEv.trackDrag, 180.0f);
  trackEv(page, sbEv.trackUp, 180.0f);
  assert(pageModel.value == 25);
  assert(ui.sentEvents.length == 0);
}

// ScrollbarBuilder default Size (cross-axis thickness) and fluent overrides
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  ScrollbarBuilder hb;
  Widget hBar = hb
    .direction(FlexDirection.row)
    .thickness(18.0f)
    .build(ui, null, RectF(0, 0, 240, 0));
  assert(hBar.components.size !is null);
  assert(hBar.components.size.width == Dimension(240.0f, SizingMode.fixed));
  assert(hBar.components.size.height == Dimension(18.0f, SizingMode.fixed));
  assert(hBar.rect.height == 18.0f);

  ScrollbarBuilder vb;
  Widget vBar = vb
    .direction(FlexDirection.column)
    .thickness(16.0f)
    .sizing(SizeOptions().withFractionHeight(1.0f).withMinHeight(1.0f))
    .build(ui, null, RectF());
  assert(vBar.components.size.width == Dimension(16.0f, SizingMode.fixed));
  assert(vBar.components.size.height == Dimension(1.0f, SizingMode.fraction));
  assert(vBar.components.size.minHeight == 1.0f);

  ScrollbarBuilder ab;
  Widget aBar = ab
    .sizing(SizeOptions.autoSize())
    .build(ui, null, RectF());
  assert(aBar.components.size.width.mode == SizingMode.auto_);
  assert(aBar.components.size.height.mode == SizingMode.auto_);
}

// Attached scrollbars fill the main axis; `.registry` picks the view and
// `.sizing` overrides the default size.
unittest {
  import yguilib.object_registry : ObjectRegistry;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget_view : WidgetView, WidgetViewController;

  static final class CustomRegistry : UiRegistry {
    ObjectRegistry!WidgetViewController ctrls;
    ObjectRegistry!WidgetView views;

    this() {
      ctrls = new ObjectRegistry!WidgetViewController();
      views = new ObjectRegistry!WidgetView();
    }

    override ObjectRegistry!WidgetViewController
    getWidgetViewControllers() {
      return ctrls;
    }

    override ObjectRegistry!WidgetView getWidgetViews() {
      return views;
    }
  }

  auto ui = makeHeadlessUiSystem();
  auto custom = new CustomRegistry();
  auto view = new ScrollbarWidgetView();
  custom.getWidgetViews().register(scrollbarWidgetViewName, view);

  auto tracker = makeScrollTracker(1);
  foreach (dir; [FlexDirection.row, FlexDirection.column]) {
    const bool isRow = dir == FlexDirection.row;
    AttachedScrollbarSpec spec;
    spec.name = "attached";
    spec.direction = dir;
    spec.thickness = 14.0f;
    spec.mainLength = 120.0f;
    spec.registry = custom;
    Widget bar = buildAttachedScrollbar(ui, null, tracker, spec);
    auto size = bar.components.size;
    const fill = Dimension(1.0f, SizingMode.fraction);
    const cross = Dimension(14.0f, SizingMode.fixed);
    assert(size.width == (isRow ? fill : cross));
    assert(size.height == (isRow ? cross : fill));
    assert((isRow ? size.minWidth : size.minHeight) == 1.0f);
    assert(bar.components.flexContainer.direction == dir);
    assert((isRow ? bar.rect.height : bar.rect.width) == 14.0f);
    assert(view.isWidgetRegistered(bar));
  }

  ScrollbarBuilder b;
  Widget sized = b
    .registry(custom)
    .sizing(SizeOptions.fixed(100.0f, 12.0f))
    .build(ui, null, RectF(0, 0, 248, 22));
  assert(sized.rect == RectF(0, 0, 100, 12));
  assert(view.isWidgetRegistered(sized));
}

// Outside of a drag the thumb is shown at whole pixels: a smaller movement
// requests no layout. The exact offset is kept, so pressing the thumb and
// dragging by 0 px keeps the value.
unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.widgets.update_checker : UpdateChecker;

  auto ui = new RecordingUiSystem();
  const sbEv = ui.getEvents().set!ScrollbarEvents();
  auto ctrl = registerScrollbars(ui);
  auto sbView = cast(ScrollbarWidgetView)
    ui.getWidgetViews().findByName(scrollbarWidgetViewName);

  // Track 200, thumb 20.5: the thumb travels 179.5 px, 1000 units per pixel.
  auto model = new ScrollbarModel()
    .withRange(0, 179_500)
    .withVisibleSize(20_500);
  auto tracker = ModelTracker!ScrollbarModel(model);
  ScrollbarBuilder b;
  Widget sb = b
    .name("pixelScroll")
    .modelTracker(tracker)
    .build(ui, null, RectF(0, 0, 248, 22));
  Widget thumb = sbView.thumb(sb);

  void send(AppEvent ev) {
    sbView.translateEventForViewWidget(ev, sb);
    ctrl.handleEvent(ev);
  }
  void sendMouse(EventId id) {
    send(ViewAppEventBuilder(id).widget(thumb)
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(5, 5, 1, true, 0, 0, 50.0f, 10.0f)
      )).build());
  }
  send(ViewAppEventBuilder(sbEv.trackChanged)
    .widget(sbView.track(sb))
    .payload(ScrollableArea.AppEventViewValue.pack(
      PointF(0, 0), PointF(200, 16), PointF(0, 0)
    ))
    .build());

  auto checker = new UpdateChecker();
  float shownAt(long value) {
    checker.settle(sb);
    auto m = tracker.edit();
    m.value = value;
    tracker.commit(m);
    sbView.update();
    checker.assertNoneMissed(sb);
    return thumb.components.anchor.left.get;
  }

  assert(shownAt(50_100) == 50.0f);
  assert(sb.isTreeLayoutDirty());
  assert(shownAt(50_300) == 50.0f);
  assert(!sb.isTreeLayoutDirty());
  assert(shownAt(50_600) == 51.0f);
  assert(sb.isTreeLayoutDirty());
  assert(shownAt(179_400) == 179.0f);
  assert(shownAt(179_500) == 179.5f);

  shownAt(50_300);
  sendMouse(sbEv.thumbDown);
  sendMouse(sbEv.thumbDrag);
  sendMouse(sbEv.thumbUp);
  assert(model.value == 50_300);
  assert(thumb.components.anchor.left.get == 50.0f);
}
