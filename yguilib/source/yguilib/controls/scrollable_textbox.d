/**
 * scrollable_textbox.d - Reusable model-driven composite ScrollableTextBox
 * control combining a ScrollableArea, wrapping multiline TextLabel, and
 * vertical Scrollbar with mouse wheel and keyboard scrolling.
 */
module yguilib.controls.scrollable_textbox;

import std.typecons : Nullable;
import yguilib.controller : Effects, HandleResult;
import yguilib.controls.internal.common : EventChoice, emitViewPayloadEvent,
  orDefault, registerWidgetViewPair;
import yguilib.controls.internal.composite_view : assignBuilderModel,
  assignBuilderTracker, bindCompositeModel, ensureDefaultModelTracker,
  ensureViewWidgetRegistered, entryField, findEntry, findOwningView,
  resolveBuilderRegistry, updateCompositeEntries;
import yguilib.controls.scrollbars : ScrollbarBuilder, ScrollbarModel,
  ScrollbarWidgetView, ScrollPos, scrollbarWidgetViewName;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId, EventIdMap, EventRegistry;
import yguilib.events.payload : ViewEventDef;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.internal.common : scopeRootFromRoot;
import yguilib.model : ModelTracker, VersionedModel;
import yguilib.render.render_types : PointF, RectF;
import yguilib.style : ScrollableTextBoxStyle;
import yguilib.uisystem : FocusControl, UiRegistry, UiSystem;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : Border, TextLabel;
import yguilib.widgets.input_comp : MouseEvent;
import yguilib.widgets.layout_comp : AlignItems, BuilderSizeSpec, Dimension,
  FlexDirection, FluentBuilderSizing, JustifyContent, Size, SizingMode;
import yguilib.widgets.scroll_comp : ScrollableArea;
import yguilib.widgets.internal.scroll_textbox_key_system :
  ScrollableTextBoxKeySystem;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidget, VisibleWidgets;
import yguilib.widgets.widget_view : findWidgetView, WidgetViewBase,
  WidgetViewControllerBase;

/// Event set of the scrollable text box (prefix
/// `"yguilib.scrollabletextbox"`), registered by `registerControlEvents`.
struct ScrollableTextBoxEvents {
  /// Internal event emitted by `ScrollableArea` when layout/offset changes.
  EventId areaChanged;
  /// Internal event emitted by the vertical `Scrollbar`.
  EventId scroll;
  /// Internal event emitted on mouse press over the text box.
  EventId mouseDown;
  /// Internal event emitted on mouse wheel over the text box.
  EventId mouseWheel;
  /// Default external event emitted when the scroll offset changes.
  ViewEventDef!ScrollPos scrolled;
}

/// Registered name of `ScrollableTextBoxWidgetView` in `UiRegistry`.
enum scrollableTextBoxWidgetViewName = "ScrollableTextBoxWidgetView";

/// Registered name of `ScrollableTextBoxWidgetViewController` in `UiRegistry`.
enum scrollableTextBoxWidgetViewControllerName =
  "ScrollableTextBoxWidgetViewController";

/// Programmatic scroll request stored in `ScrollableTextBoxModel`.
struct ScrollableTextBoxScrollRequest {
  enum Kind {
    none,
    top,
    bottom,
    offset,
  }

  Kind kind = Kind.none;
  float offsetY = 0.0f;
}

/**
 * Versioned model holding displayed text, vertical scroll metrics, and
 * programmatic scroll requests (`requestScrollToTop`,
 * `requestScrollToBottom`, `requestScrollOffset`).
 */
final class ScrollableTextBoxModel : VersionedModel {
public:
  /// Text displayed in the wrapped multiline label.
  string text;
  /// Current vertical scroll offset in logical points.
  float scrollOffsetY = 0.0f;
  /// Measured content height in logical points.
  float contentHeight = 0.0f;
  /// Measured viewport height in logical points.
  float viewportHeight = 0.0f;

  /// Constructs an empty `ScrollableTextBoxModel`.
  this() {
  }

  /// Returns a `ScrollableTextBoxModel` initialized with `initialText`.
  static ScrollableTextBoxModel withText(string initialText) {
    auto m = new ScrollableTextBoxModel();
    m.text = initialText;
    return m;
  }

  /// Requests scrolling to the top (first page).
  void requestScrollToTop() {
    fPendingScroll = ScrollableTextBoxScrollRequest(
      ScrollableTextBoxScrollRequest.Kind.top, 0.0f
    );
  }

  /// Requests scrolling to the bottom (last page).
  void requestScrollToBottom() {
    fPendingScroll = ScrollableTextBoxScrollRequest(
      ScrollableTextBoxScrollRequest.Kind.bottom, 0.0f
    );
  }

  /// Requests scrolling to vertical offset `offsetY` in logical points.
  void requestScrollOffset(float offsetY) {
    fPendingScroll = ScrollableTextBoxScrollRequest(
      ScrollableTextBoxScrollRequest.Kind.offset, offsetY
    );
  }

package(yguilib):
  bool hasPendingScroll() const nothrow @safe @nogc {
    return fPendingScroll.kind != ScrollableTextBoxScrollRequest.Kind.none;
  }

  ScrollableTextBoxScrollRequest takePendingScroll() nothrow @safe @nogc {
    const ScrollableTextBoxScrollRequest req = fPendingScroll;
    fPendingScroll = ScrollableTextBoxScrollRequest.init;
    return req;
  }

private:
  ScrollableTextBoxScrollRequest fPendingScroll;
}

/// Parameters for registering a constructed `ScrollableTextBox` with
/// `ScrollableTextBoxWidgetView`. Part widgets may be null in minimal tests.
struct ScrollableTextBoxRegistration {
  Widget scrollArea = null;
  Widget textLabel = null;
  Widget scrollbar = null;
  ScrollableTextBoxStyle style;
  /// External view event emitted on scroll changes; null emits none.
  EventId event;
  bool keyboardScrollEnabled = true;

  /// Sets the `ScrollableArea` viewport widget (`@nullable`).
  ref ScrollableTextBoxRegistration withScrollArea(Widget sa) return {
    scrollArea = sa;
    return this;
  }

  /// Sets the wrapped multiline `TextLabel` widget (`@nullable`).
  ref ScrollableTextBoxRegistration withTextLabel(Widget tl) return {
    textLabel = tl;
    return this;
  }

  /// Sets the vertical `Scrollbar` widget (`@nullable`).
  ref ScrollableTextBoxRegistration withScrollbar(Widget sb) return {
    scrollbar = sb;
    return this;
  }

  /// Sets the visual and scroll configuration.
  ref ScrollableTextBoxRegistration withStyle(
    in ScrollableTextBoxStyle s
  ) return {
    style = s;
    return this;
  }

  /// Sets the external view event emitted on scroll changes (null emits
  /// none).
  ref ScrollableTextBoxRegistration withEvent(EventId id) return {
    event = id;
    return this;
  }

  /// Enables or disables keyboard scroll shortcuts for this instance.
  ref ScrollableTextBoxRegistration withKeyboardScroll(bool enabled) return {
    keyboardScrollEnabled = enabled;
    return this;
  }
}

/**
 * WidgetView managing registered `ScrollableTextBox` composites, syncing
 * `ScrollableTextBoxModel` text and scroll requests to widgets, auto-fitting
 * wrap width to the viewport, and keeping the vertical `Scrollbar` synced.
 */
final class ScrollableTextBoxWidgetView : WidgetViewBase {
public:
  /// Registers a constructed `ScrollableTextBox` composite and its parts.
  void registerTextBox(
    Widget viewWidget,
    ref ModelTracker!ScrollableTextBoxModel tracker,
    ref ModelTracker!ScrollbarModel scrollbarTracker,
    in ScrollableTextBoxRegistration reg
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    ensureViewWidgetRegistered(this, viewWidget);
    removeScrollbarMapping(viewWidget);

    auto entry = new ScrollableTextBoxEntry(tracker, scrollbarTracker);
    entry.scrollArea = cast(Widget) reg.scrollArea;
    entry.textLabel = cast(Widget) reg.textLabel;
    entry.scrollbar = cast(Widget) reg.scrollbar;
    entry.style = reg.style;
    entry.event = reg.event;
    entry.keyboardScrollEnabled = reg.keyboardScrollEnabled;
    entries[viewWidget] = entry;
    if (entry.scrollbar !is null) {
      scrollbarToRoot[entry.scrollbar] = viewWidget;
    }
    syncModelToWidgets(entry);
  }

  /// Associates a `ModelTracker!ScrollableTextBoxModel` with `viewWidget`.
  void bindModel(
    Widget viewWidget,
    ref ModelTracker!ScrollableTextBoxModel tracker
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    ensureViewWidgetRegistered(this, viewWidget);
    if (auto entry = findEntry(entries, viewWidget)) {
      entry.tracker = ModelTracker!ScrollableTextBoxModel.from(tracker);
      syncModelToWidgets(entry);
      entry.viewDirty = true;
      return;
    }
    bindNewEntryFromTree(viewWidget, tracker);
  }

  /// Associates a `ScrollableTextBoxModel` instance with `viewWidget`.
  void bindModelWithModel(Widget viewWidget, ScrollableTextBoxModel model) {
    bindCompositeModel(this, viewWidget, model);
  }

  override void unregisterViewWidget(Widget viewWidget) {
    if (fActiveWidget is viewWidget) {
      fActiveWidget = null;
    }
    removeScrollbarMapping(viewWidget);
    entries.remove(viewWidget);
    super.unregisterViewWidget(viewWidget);
  }

  /// Returns the `ScrollableArea` widget for `viewWidget`, or null.
  Widget scrollArea(Widget viewWidget) {
    return entryField!"scrollArea"(entries, viewWidget);
  }

  /// Returns the `TextLabel` widget for `viewWidget`, or null.
  Widget textLabel(Widget viewWidget) {
    return entryField!"textLabel"(entries, viewWidget);
  }

  /// Returns the vertical `Scrollbar` widget for `viewWidget`, or null.
  Widget scrollbar(Widget viewWidget) {
    return entryField!"scrollbar"(entries, viewWidget);
  }

  /// Returns the external scroll event for `viewWidget`, or the null id.
  EventId event(Widget viewWidget) {
    return entryField!"event"(entries, viewWidget);
  }

  /// Returns the owning `ScrollableTextBox` root for `scrollbarWidget`, or
  /// null (`scrollbarWidget` is allowed to be null).
  Widget findRootForScrollbar(Widget scrollbarWidget) {
    if (scrollbarWidget is null) {
      return null;
    }
    if (auto pRoot = scrollbarWidget in scrollbarToRoot) {
      return *pRoot;
    }
    return null;
  }

  /// Returns the active keyboard-scroll target root widget, or null.
  Widget getActiveWidget() {
    return fActiveWidget;
  }

  /// Sets the active keyboard-scroll target root (`viewWidget` may be null).
  void activateWidget(Widget viewWidget) {
    if (viewWidget is null || findEntry(entries, viewWidget) !is null) {
      fActiveWidget = viewWidget;
    }
  }

  /**
   * Handles layout/offset feedback from `ScrollableArea`: syncs wrap width to
   * viewport width, resolves pending bottom scrolls, updates the vertical
   * scrollbar, and records `ScrollableTextBoxModel` metrics. Returns true when
   * `scrollOffsetY` changed.
   */
  bool handleScrollChanged(
    Widget viewWidget,
    in ScrollableArea.AppEventViewValue val
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null) {
      return false;
    }
    syncWrapWidth(entry.textLabel, val.viewportSize.x);
    entry.lastContentHeight = val.contentSize.y;
    entry.lastViewportHeight = val.viewportSize.y;

    const float effY = resolveAreaOffsetY(entry, val);
    syncScrollbarMetrics(
      entry.scrollbarTracker, val.contentSize.y, val.viewportSize.y,
      entry.style.lineStep, effY
    );
    return updateModelMetrics(
      entry, effY, val.contentSize.y, val.viewportSize.y
    );
  }

  /// Applies a vertical scroll offset emitted by the owned `Scrollbar`.
  bool applyScrollbarOffset(Widget viewWidget, long value) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null) {
      return false;
    }
    entry.pendingScrollToBottom = false;
    return applyOffsetToEntry(entry, cast(float) value);
  }

  /// Scrolls vertically by `deltaY` logical points (clamped).
  bool scrollBy(Widget viewWidget, float deltaY) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null || entry.scrollArea is null ||
        entry.scrollArea.components.scrollableArea is null) {
      return false;
    }
    entry.pendingScrollToBottom = false;
    const float curY = entry.scrollArea.components.scrollableArea.offset.y;
    return applyOffsetToEntry(entry, curY + deltaY);
  }

  /// Scrolls vertically by `lines * style.lineStep`.
  bool scrollByLines(Widget viewWidget, int lines) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null) {
      return false;
    }
    const float step = positiveOr(entry.style.lineStep, 1.0f);
    return scrollBy(viewWidget, cast(float) lines * step);
  }

  /// Scrolls vertically by `pages` viewport heights.
  bool scrollByPages(Widget viewWidget, int pages) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null) {
      return false;
    }
    const float step = positiveOr(entry.style.lineStep, 1.0f);
    const float vpH = effectiveViewportHeight(entry);
    const float page = vpH > step ? vpH : step;
    return scrollBy(viewWidget, cast(float) pages * page);
  }

  /// Scrolls to the top (first page, `offset.y = 0`).
  bool scrollToTop(Widget viewWidget) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null) {
      return false;
    }
    entry.pendingScrollToBottom = false;
    return applyOffsetToEntry(entry, 0.0f);
  }

  /// Scrolls to the bottom (last page).
  bool scrollToBottom(Widget viewWidget) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null) {
      return false;
    }
    const float contentH = effectiveContentHeight(entry);
    const float vpH = effectiveViewportHeight(entry);
    if (contentH <= 0.0f && vpH <= 0.0f) {
      entry.pendingScrollToBottom = true;
      return false;
    }
    entry.pendingScrollToBottom = false;
    return applyOffsetToEntry(entry, contentH - vpH);
  }

  /// Scrolls vertically from a mouse wheel `wheelY` delta (`+1` = up).
  bool scrollByWheel(Widget viewWidget, float wheelY) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto entry = findEntry(entries, viewWidget);
    if (entry is null) {
      return false;
    }
    const float step = positiveOr(entry.style.wheelStep, 1.0f);
    return scrollBy(viewWidget, -wheelY * step);
  }

  /// Finds the visible enabled `ScrollableTextBox` target for scroll keys:
  /// the focused widget or its nearest textbox ancestor (via `focus`), else
  /// the last clicked box, else the topmost visible one.
  /// `visibleWidgets` and `scopeRoot` are allowed to be null; when `scopeRoot`
  /// is non-null, only boxes inside `scopeRoot`'s subtree are eligible.
  Widget findKeyboardTarget(VisibleWidgets visibleWidgets, Widget scopeRoot) {
    if (Widget focused = focusedTextBox(scopeRoot)) {
      return focused;
    }
    if (isKeyboardEligible(fActiveWidget, scopeRoot)) {
      return fActiveWidget;
    }
    foreach_reverse (i, ref vw; visibleWidgets) {
      if (isKeyboardEligible(vw.widget, scopeRoot)) {
        return vw.widget;
      }
    }
    foreach_reverse (w; viewWidgets) {
      if (isKeyboardEligible(w, scopeRoot)) {
        return w;
      }
    }
    return null;
  }

  override bool update() {
    return updateCompositeEntries(entries, (ScrollableTextBoxEntry entry) {
      return syncModelToWidgets(entry);
    });
  }

package(yguilib):
  UiRegistry registry = null;
  /// Focus source for `findKeyboardTarget`; null skips the focus lookup.
  FocusControl focus = null;

private:
  ScrollableTextBoxEntry[Widget] entries;
  Widget[Widget] scrollbarToRoot;
  Widget fActiveWidget;

  /// Returns the keyboard-eligible textbox that is the focused widget or
  /// its nearest ancestor within `scopeRoot` (null = unscoped), or null.
  Widget focusedTextBox(Widget scopeRoot) {
    if (focus is null) {
      return null;
    }
    for (Widget w = focus.getFocusedWidget(); w !is null; w = w.getParent()) {
      if (findEntry(entries, w) !is null) {
        return isKeyboardEligible(w, scopeRoot) ? w : null;
      }
    }
    return null;
  }

  bool isKeyboardEligible(Widget w, Widget scopeRoot) {
    if (w is null || w.getReleased() || !isEffectivelyVisible(w) ||
        !isEffectivelyEnabled(w)) {
      return false;
    }
    if (scopeRoot !is null && w !is scopeRoot && !w.isChildOf(scopeRoot)) {
      return false;
    }
    auto entry = findEntry(entries, w);
    return entry !is null && entry.keyboardScrollEnabled;
  }

  void removeScrollbarMapping(Widget viewWidget) {
    if (auto entry = findEntry(entries, viewWidget)) {
      if (entry.scrollbar !is null) {
        scrollbarToRoot.remove(entry.scrollbar);
      }
    }
  }

  void bindNewEntryFromTree(
    Widget viewWidget,
    ref ModelTracker!ScrollableTextBoxModel tracker
  ) {
    Widget scrollAreaWidget = viewWidget.getChildren().length >= 1
      ? viewWidget.getChildren()[0]
      : null;
    Widget labelWidget = (scrollAreaWidget !is null &&
        scrollAreaWidget.getChildren().length >= 1)
      ? scrollAreaWidget.getChildren()[0]
      : null;
    Widget sbWidget = viewWidget.getChildren().length >= 2
      ? viewWidget.getChildren()[1]
      : null;
    auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
    if (sbWidget !is null) {
      if (auto sbv = findWidgetView!ScrollbarWidgetView(
          registry, scrollbarWidgetViewName
        )) {
        sbv.bindModel(sbWidget, sbTracker);
      }
    }
    auto reg = ScrollableTextBoxRegistration()
      .withScrollArea(scrollAreaWidget)
      .withTextLabel(labelWidget)
      .withScrollbar(sbWidget);
    registerTextBox(viewWidget, tracker, sbTracker, reg);
  }

  static float resolveAreaOffsetY(
    ScrollableTextBoxEntry entry,
    in ScrollableArea.AppEventViewValue val
  ) {
    import std.algorithm.comparison : max;

    if (!entry.pendingScrollToBottom) {
      return val.offset.y;
    }
    if (val.viewportSize.y <= 0.0f && val.contentSize.y <= 0.0f) {
      return val.offset.y;
    }
    entry.pendingScrollToBottom = false;
    const float bottomY = max(0.0f, val.contentSize.y - val.viewportSize.y);
    if (entry.scrollArea !is null &&
        entry.scrollArea.components.scrollableArea !is null) {
      auto sa = entry.scrollArea.components.scrollableArea;
      if (sa.offset.y != bottomY) {
        sa.offset.y = bottomY;
        entry.scrollArea.update(WidgetUpdateScope.layout);
      }
    }
    return bottomY;
  }

  static void syncWrapWidth(Widget label, float rawViewportW) {
    import std.algorithm.comparison : max;

    if (label is null || label.components.size is null ||
        rawViewportW <= 0.0f) {
      return;
    }
    const float wrapW = max(1.0f, rawViewportW);
    auto sz = label.components.size;
    if (sz.width.mode == SizingMode.fixed && sz.width.value == wrapW &&
        label.rect.width == wrapW) {
      return;
    }
    sz.width = Dimension(wrapW, SizingMode.fixed);
    label.rect.width = wrapW;
    label.update(WidgetUpdateScope.layout);
  }

  bool syncModelToWidgets(ScrollableTextBoxEntry entry) {
    bool updated = false;
    const auto m = entry.tracker.getModel();
    if (entry.textLabel !is null &&
        entry.textLabel.components.textLabel !is null &&
        entry.textLabel.components.textLabel.caption != m.text) {
      entry.textLabel.components.textLabel.caption = m.text;
      entry.textLabel.update(WidgetUpdateScope.content);
      updated = true;
    }
    if (m.hasPendingScroll()) {
      auto mut = entry.tracker.edit();
      const auto req = mut.takePendingScroll();
      entry.tracker.commit(mut);
      updated = applyPendingScrollRequest(entry, req) || updated;
    }
    return updated;
  }

  bool applyPendingScrollRequest(
    ScrollableTextBoxEntry entry,
    in ScrollableTextBoxScrollRequest req
  ) {
    final switch (req.kind) {
    case ScrollableTextBoxScrollRequest.Kind.none:
      return false;
    case ScrollableTextBoxScrollRequest.Kind.top:
      entry.pendingScrollToBottom = false;
      return applyOffsetToEntry(entry, 0.0f);
    case ScrollableTextBoxScrollRequest.Kind.bottom:
      const float contentH = effectiveContentHeight(entry);
      const float vpH = effectiveViewportHeight(entry);
      if (contentH <= 0.0f && vpH <= 0.0f) {
        entry.pendingScrollToBottom = true;
        return false;
      }
      entry.pendingScrollToBottom = false;
      return applyOffsetToEntry(entry, contentH - vpH);
    case ScrollableTextBoxScrollRequest.Kind.offset:
      entry.pendingScrollToBottom = false;
      return applyOffsetToEntry(entry, req.offsetY);
    }
  }

  bool applyOffsetToEntry(ScrollableTextBoxEntry entry, float candidateY) {
    import std.algorithm.comparison : clamp, max;

    if (entry.scrollArea is null ||
        entry.scrollArea.components.scrollableArea is null) {
      return false;
    }
    const float contentH = effectiveContentHeight(entry);
    const float vpH = effectiveViewportHeight(entry);
    const float maxY = max(0.0f, contentH - vpH);
    const float clampedY = clamp(candidateY, 0.0f, maxY);

    auto sa = entry.scrollArea.components.scrollableArea;
    const bool changed = (sa.offset.y != clampedY);
    if (changed) {
      sa.offset.y = clampedY;
      entry.scrollArea.update(WidgetUpdateScope.layout);
      entry.viewDirty = true;
    }
    syncScrollbarMetrics(
      entry.scrollbarTracker, contentH, vpH, entry.style.lineStep, clampedY
    );
    updateModelOffsetOnly(entry, clampedY);
    return changed;
  }

  static void syncScrollbarMetrics(
    ref ModelTracker!ScrollbarModel sbTracker,
    float contentH,
    float vpH,
    float lineStep,
    float offsetY
  ) {
    import std.algorithm.comparison : clamp, max;
    import std.math.rounding : ceil, round;

    const long maxScroll = max(0L, cast(long) ceil(contentH - vpH));
    const long visSize = max(1L, cast(long) round(vpH));
    const long step = max(1L, cast(long) round(lineStep));
    const long curVal = clamp(cast(long) round(offsetY), 0L, maxScroll);

    const auto cur = sbTracker.getModel();
    if (cur.min == 0 && cur.max == maxScroll && cur.visibleSize == visSize &&
        cur.stepSize == step && cur.value == curVal) {
      return;
    }
    auto edit = sbTracker.edit();
    edit.updateMetrics(0, maxScroll, visSize, step, curVal);
    sbTracker.commit(edit);
  }

  static bool updateModelMetrics(
    ScrollableTextBoxEntry entry,
    float offsetY,
    float contentH,
    float vpH
  ) {
    const auto m = entry.tracker.getModel();
    const bool offsetChanged = (m.scrollOffsetY != offsetY);
    if (!offsetChanged && m.contentHeight == contentH &&
        m.viewportHeight == vpH) {
      return false;
    }
    auto edit = entry.tracker.edit();
    edit.scrollOffsetY = offsetY;
    edit.contentHeight = contentH;
    edit.viewportHeight = vpH;
    entry.tracker.commit(edit);
    return offsetChanged;
  }

  static void updateModelOffsetOnly(
    ScrollableTextBoxEntry entry,
    float offsetY
  ) {
    if (entry.tracker.getModel().scrollOffsetY == offsetY) {
      return;
    }
    auto edit = entry.tracker.edit();
    edit.scrollOffsetY = offsetY;
    entry.tracker.commit(edit);
  }

  static float effectiveContentHeight(ScrollableTextBoxEntry entry) {
    if (entry.scrollArea !is null &&
        entry.scrollArea.components.scrollableArea !is null) {
      const float saH =
        entry.scrollArea.components.scrollableArea.getContentSize().y;
      if (saH > 0.0f) {
        return saH;
      }
    }
    if (entry.lastContentHeight > 0.0f) {
      return entry.lastContentHeight;
    }
    return entry.textLabel !is null ? entry.textLabel.rect.height : 0.0f;
  }

  static float effectiveViewportHeight(ScrollableTextBoxEntry entry) {
    if (entry.scrollArea !is null &&
        entry.scrollArea.components.scrollableArea !is null) {
      const float saH =
        entry.scrollArea.components.scrollableArea.getViewportSize().y;
      if (saH > 0.0f) {
        return saH;
      }
    }
    if (entry.lastViewportHeight > 0.0f) {
      return entry.lastViewportHeight;
    }
    return entry.scrollArea !is null
      ? entry.scrollArea.getContentArea().height
      : 0.0f;
  }
}

/**
 * WidgetViewController handling `ScrollableArea` layout feedback, vertical
 * `Scrollbar` drags/clicks, mouse wheel scrolling over the text box, and
 * keyboard scrolling (`j`/`k`/`Up`/`Down`/`PageUp`/`PageDown`/
 * `Ctrl+Home`/`Ctrl+End`).
 */
final class ScrollableTextBoxWidgetViewController : WidgetViewControllerBase {
public:
  /// Constructs `ScrollableTextBoxWidgetViewController`.
  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    super(uiSystem);
    fEvents = getUiSystem().getEvents().set!ScrollableTextBoxEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.view
        && ev.getView().viewWidget !is null) {
      auto viewRes = handleViewEvent(ev);
      if (viewRes.consume || viewRes.effects != Effects()) {
        return viewRes;
      }
    }
    return super.handleEvent(ev);
  }

  /**
   * Scroll key `ev` (a keyDown) for the focused `ScrollableTextBox` (the
   * focused widget or its nearest box ancestor within `scopeRoot`, null =
   * unscoped); used by the capture pass of `ScrollableTextBoxKeySystem`.
   * Not consumed when no box is focused or `ev` is no scroll key.
   */
  HandleResult handleFocusedScrollKey(in AppEvent ev, Widget scopeRoot) {
    foreach_reverse (v; views) {
      if (auto stbv = cast(ScrollableTextBoxWidgetView) v) {
        if (Widget target = stbv.focusedTextBox(scopeRoot)) {
          return dispatchScrollKey(stbv, target, ev);
        }
      }
    }
    return HandleResult.nothing();
  }

  /**
   * Scroll key `ev` (a keyDown) for an unfocused `ScrollableTextBox`
   * within `scopeRoot` (null = unscoped); used by the bubble pass
   * (`SystemPhase.event`) of `ScrollableTextBoxKeySystem`.
   */
  HandleResult handleUnfocusedScrollKey(
    in AppEvent ev,
    VisibleWidgets visible,
    Widget scopeRoot
  ) {
    foreach_reverse (v; views) {
      if (auto stbv = cast(ScrollableTextBoxWidgetView) v) {
        Widget target = stbv.findKeyboardTarget(visible, scopeRoot);
        if (target !is null) {
          return dispatchScrollKey(stbv, target, ev);
        }
      }
    }
    return HandleResult.nothing();
  }

private:
  ScrollableTextBoxEvents fEvents;

  HandleResult handleViewEvent(AppEvent ev) {
    if (auto stbv = findOwningView!ScrollableTextBoxWidgetView(
        views, ev.getView().viewWidget
      )) {
      if (ev.getView().id == fEvents.areaChanged) {
        return handleAreaChangedEvent(stbv, ev);
      }
      if (ev.getView().id == fEvents.mouseDown) {
        stbv.activateWidget(ev.getView().viewWidget);
        return HandleResult.consumedView();
      }
      if (ev.getView().id == fEvents.mouseWheel) {
        return handleMouseWheelViewEvent(stbv, ev);
      }
      return HandleResult.nothing();
    }

    if (ev.getView().id != fEvents.scroll) {
      return HandleResult.nothing();
    }
    foreach (v; views) {
      if (auto stbv = cast(ScrollableTextBoxWidgetView) v) {
        Widget root = stbv.findRootForScrollbar(ev.getView().viewWidget);
        if (root !is null) {
          if (
            stbv.applyScrollbarOffset(
              root, ev.getView().payload.get!ScrollPos().offset
            )
          ) {
            emitScrolledEvent(stbv, root);
          }
          return HandleResult.consumedView();
        }
      }
    }
    return HandleResult.nothing();
  }

  HandleResult handleAreaChangedEvent(
    ScrollableTextBoxWidgetView stbv,
    AppEvent ev
  ) {
    auto val = ev.getView().payload.get!(ScrollableArea.AppEventViewValue)();
    if (stbv.handleScrollChanged(ev.getView().viewWidget, val)) {
      emitScrolledEvent(stbv, ev.getView().viewWidget);
    }
    return HandleResult.consumedUpdate();
  }

  void emitScrolledEvent(ScrollableTextBoxWidgetView stbv, Widget root) {
    import std.math.rounding : round;

    const outEv = stbv.event(root);
    if (outEv.isNull) {
      return;
    }
    Widget area = stbv.scrollArea(root);
    const float offY = (area !is null
      && area.components.scrollableArea !is null)
      ? area.components.scrollableArea.offset.y
      : 0.0f;
    emitViewPayloadEvent(
      getUiSystem(), outEv, root, ScrollPos(cast(long) round(offY))
    );
  }

  HandleResult handleMouseWheelViewEvent(
    ScrollableTextBoxWidgetView stbv,
    AppEvent ev
  ) {
    auto val = ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
    if (val.relY == 0.0f) {
      return HandleResult.nothing();
    }
    Widget root = ev.getView().viewWidget;
    const bool changed = stbv.scrollByWheel(root, val.relY);
    if (changed) {
      emitScrolledEvent(stbv, root);
    }
    return changed
      ? HandleResult.consumedUpdate()
      : HandleResult.consumedView();
  }

  HandleResult dispatchScrollKey(
    ScrollableTextBoxWidgetView stbv,
    Widget target,
    in AppEvent ev
  ) {
    const ushort mods = ev.getKeyData().mod &
      (Keymod.ctrl | Keymod.alt | Keymod.gui | Keymod.shift);
    const bool ctrl = (mods & Keymod.ctrl) != 0;
    const bool otherMod =
      (mods & (Keymod.alt | Keymod.gui | Keymod.shift)) != 0;
    if (otherMod) {
      return HandleResult.nothing();
    }
    bool matched = false;
    bool changed = false;
    if (!ctrl) {
      matched = dispatchUnmodifiedScrollKey(stbv, target, ev, changed);
    } else {
      matched = dispatchCtrlScrollKey(stbv, target, ev, changed);
    }
    if (!matched) {
      return HandleResult.nothing();
    }
    if (changed) {
      emitScrolledEvent(stbv, target);
    }
    return changed ? HandleResult.consumedUpdate() : HandleResult.consumed();
  }

  static bool dispatchUnmodifiedScrollKey(
    ScrollableTextBoxWidgetView stbv,
    Widget target,
    in AppEvent ev,
    ref bool changed
  ) {
    if (isKeyMatch(ev, Keycode.j, Scancode.j) ||
        isKeyMatch(ev, Keycode.down, Scancode.down)) {
      changed = stbv.scrollByLines(target, 1);
      return true;
    }
    if (isKeyMatch(ev, Keycode.k, Scancode.k) ||
        isKeyMatch(ev, Keycode.up, Scancode.up)) {
      changed = stbv.scrollByLines(target, -1);
      return true;
    }
    if (isKeyMatch(ev, Keycode.pagedown, Scancode.pagedown)) {
      changed = stbv.scrollByPages(target, 1);
      return true;
    }
    if (isKeyMatch(ev, Keycode.pageup, Scancode.pageup)) {
      changed = stbv.scrollByPages(target, -1);
      return true;
    }
    return false;
  }

  static bool dispatchCtrlScrollKey(
    ScrollableTextBoxWidgetView stbv,
    Widget target,
    in AppEvent ev,
    ref bool changed
  ) {
    if (isKeyMatch(ev, Keycode.home, Scancode.home)) {
      changed = stbv.scrollToTop(target);
      return true;
    }
    if (isKeyMatch(ev, Keycode.end, Scancode.end)) {
      changed = stbv.scrollToBottom(target);
      return true;
    }
    return false;
  }
}

/**
 * Fluent builder constructing a composite `ScrollableTextBox` widget tree
 * (viewport `ScrollableArea` + wrapped multiline `TextLabel` + vertical
 * `Scrollbar`) and registering it with `ScrollableTextBoxWidgetView`.
 */
struct ScrollableTextBoxBuilder {
public:
  /// Sets the root widget name.
  ref ScrollableTextBoxBuilder name(string controlName) return {
    widgetName = controlName;
    return this;
  }

  /// Binds a `ScrollableTextBoxModel` instance.
  ref ScrollableTextBoxBuilder model(ScrollableTextBoxModel m) return {
    assignBuilderModel(boxTracker, m);
    return this;
  }

  /// Binds an existing `ModelTracker!ScrollableTextBoxModel`.
  ref ScrollableTextBoxBuilder modelTracker(
    ref ModelTracker!ScrollableTextBoxModel tracker
  ) return {
    assignBuilderTracker(boxTracker, tracker);
    return this;
  }

  /// Sets the initial text when no external model or tracker is supplied.
  ref ScrollableTextBoxBuilder text(string initialText) return {
    fInitialText = initialText;
    return this;
  }

  /// Sets the external view event emitted when the scroll offset changes
  /// (default `ScrollableTextBoxEvents.scrolled`); null disables external
  /// notifications.
  ref ScrollableTextBoxBuilder event(EventId id) return {
    fEvent.setId(id);
    return this;
  }

  /// Sets visual styling and scroll step configuration.
  ref ScrollableTextBoxBuilder style(in ScrollableTextBoxStyle s) return {
    cfg = s;
    return this;
  }

  /// Enables or disables keyboard scroll shortcuts for this instance.
  ref ScrollableTextBoxBuilder keyboardScroll(bool enabled) return {
    fKeyboardScroll = enabled;
    return this;
  }

  mixin FluentBuilderSizing!ScrollableTextBoxBuilder;

  /**
   * Builds the `ScrollableTextBox` composite widget tree.
   *
   * Params:
   *   ui = Active `UiSystem` (must not be null).
   *   parent = Parent widget (`@nullable`, allowed to be null in tests).
   *   rect = Initial rectangle of the root container.
   *   registry = `UiRegistry` used to look up `ScrollableTextBoxWidgetView`
   *     and `ScrollbarWidgetView` (`@nullable`, defaults to `ui` when null).
   */
  Widget build(
    UiSystem ui,
    Widget parent,
    RectF rect,
    UiRegistry registry
  ) {
    assert(ui !is null, "ui must not be null");
    registry = resolveBuilderRegistry(ui, registry);
    ensureDefaultModelTracker(
      boxTracker, () => ScrollableTextBoxModel.withText(fInitialText)
    );

    const string rootName = orDefault(widgetName, "scrollableTextBox");
    const ev = ui.getEvents().set!ScrollableTextBoxEvents();
    const targetEv = fEvent.resolve(ui.getEvents(), ev.scrolled.id);
    EventIdMap renameMap;
    renameMap.set(ev.areaChanged, ev.areaChanged);
    renameMap.set(ev.mouseDown, ev.mouseDown);
    renameMap.set(ev.mouseWheel, ev.mouseWheel);

    Size rootSize = fSizeSpec.resolve(
      BuilderSizeSpec.fixedOrAuto(rect.width),
      BuilderSizeSpec.fixedOrAuto(rect.height)
    );
    const RectF initRect = BuilderSizeSpec.resolveInitialRect(rect, rootSize);

    Widget root = WidgetBuilder.make(ui)
      .parent(parent)
      .name(rootName)
      .rect(initRect)
      .component(rootSize)
      .flexRow()
      .gap(cfg.scrollbarGap)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.stretch)
      .onMouseDown(ev.mouseDown)
      .onMouseWheel(ev.mouseWheel)
      .viewEvents(renameMap)
      .viewName(scrollableTextBoxWidgetViewName)
      .focus(false)
      .build();

    buildAndRegisterParts(
      BuildParams(ui, registry, root, rootName, initRect, targetEv, ev)
    );
    return root;
  }

private:
  struct BuildParams {
    UiSystem ui;
    UiRegistry registry;
    Widget root;
    string rootName;
    RectF rect;
    EventId targetEvent;
    ScrollableTextBoxEvents ev;
  }

  void buildAndRegisterParts(BuildParams p) {
    import std.algorithm.comparison : max;
    import std.math.rounding : round;

    const float thickness = max(4.0f, cfg.scrollbarThickness);
    const float sbGap = max(0.0f, cfg.scrollbarGap);
    const float vpW = max(1.0f, p.rect.width - thickness - sbGap);
    const float vpH = max(1.0f, p.rect.height);

    Widget scrollArea = buildScrollArea(p, vpW, vpH);
    const float padW = cfg.viewportPadding.left + cfg.viewportPadding.right +
      max(0.0f, cfg.borderWidth) * 2.0f;
    const float initWrapW = max(1.0f, vpW - padW);
    Widget textLabel = buildTextLabel(
      p.ui, scrollArea, p.rootName, initWrapW, boxTracker.get.getModel().text
    );

    auto sbTracker = makeScrollTracker(max(1L, cast(long) round(cfg.lineStep)));
    Widget vScroll = buildScrollbar(
      p.ui, p.registry, p.root, sbTracker, p.rootName, thickness, vpH
    );

    p.root.update(WidgetUpdateScope.parentView);
    auto reg = ScrollableTextBoxRegistration()
      .withScrollArea(scrollArea)
      .withTextLabel(textLabel)
      .withScrollbar(vScroll)
      .withStyle(cfg)
      .withEvent(p.targetEvent)
      .withKeyboardScroll(fKeyboardScroll);
    if (auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
        p.registry, scrollableTextBoxWidgetViewName
      )) {
      stbv.registerTextBox(p.root, boxTracker.get, sbTracker, reg);
    }
  }

  Widget buildScrollArea(BuildParams p, float vpW, float vpH) {
    auto b = WidgetBuilder.make(p.ui)
      .parent(p.root)
      .name(p.rootName ~ "ScrollArea")
      .rect(RectF(0, 0, vpW, vpH))
      .fractionWidth(1.0f)
      .minWidth(1.0f)
      .fractionHeight(1.0f)
      .minHeight(1.0f)
      .padding(cfg.viewportPadding)
      .scrollableArea()
      .onScrollChanged(p.ev.areaChanged);
    if (cfg.cornerRadius > 0.0f) {
      b.roundBg(cfg.viewportBg).bgRadius(cfg.cornerRadius);
    } else {
      b.bg(cfg.viewportBg);
    }
    if (cfg.borderWidth > 0.0f) {
      b.border(cfg.viewportBorder)
        .borderWidth(cfg.borderWidth)
        .borderStyle(
          cfg.cornerRadius > 0.0f ? Border.Style.round : Border.Style.rect
        )
        .borderRadius(cfg.cornerRadius);
    }
    return b.build();
  }

  Widget buildTextLabel(
    UiSystem ui,
    Widget scrollArea,
    string rootName,
    float wrapW,
    string initialText
  ) {
    return WidgetBuilder.make(ui)
      .parent(scrollArea)
      .name(rootName ~ "TextLabel")
      .rect(RectF(0, 0, wrapW, 100.0f))
      .fixedWidth(wrapW)
      .autoHeight()
      .text(initialText)
      .textColor(cfg.textColor)
      .fontSize(cfg.fontSize)
      .textAlign(cfg.textAlign)
      .multiline(true)
      .ellipsis(false)
      .build();
  }

  Widget buildScrollbar(
    UiSystem ui,
    UiRegistry registry,
    Widget root,
    ref ModelTracker!ScrollbarModel sbTracker,
    string rootName,
    float thickness,
    float vpH
  ) {
    ScrollbarBuilder sb;
    return sb
      .name(rootName ~ "VScroll")
      .modelTracker(sbTracker)
      .event(ui.getEvents().set!ScrollableTextBoxEvents().scroll)
      .direction(FlexDirection.column)
      .thickness(thickness)
      .style(cfg.scrollbarStyle)
      .fixedWidth(thickness)
      .fractionHeight(1.0f)
      .minHeight(1.0f)
      .build(ui, root, RectF(0, 0, thickness, vpH), registry);
  }

  static ModelTracker!ScrollbarModel makeScrollTracker(long step) {
    auto m = new ScrollbarModel()
      .withRange(0, 0)
      .withValue(0)
      .withVisibleSize(1)
      .withStepSize(step);
    return ModelTracker!ScrollbarModel(m);
  }

  Nullable!(ModelTracker!ScrollableTextBoxModel) boxTracker;
  string widgetName = null;
  string fInitialText = "";
  EventChoice fEvent;
  bool fKeyboardScroll = true;
  ScrollableTextBoxStyle cfg;
}

/**
 * Instantiates and registers `ScrollableTextBoxWidgetView` and
 * `ScrollableTextBoxWidgetViewController` in `ui`. Returns the controller for
 * pushing onto `ui`.
 */
ScrollableTextBoxWidgetViewController registerScrollableTextBox(UiSystem ui) {
  auto ctrl = registerWidgetViewPair!(
    ScrollableTextBoxWidgetView, ScrollableTextBoxWidgetViewController
  )(ui);
  if (auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
      ui, scrollableTextBoxWidgetViewName
    )) {
    stbv.registry = ui;
    stbv.focus = ui;
  }
  if (auto old = ui.findWidgetSystem!ScrollableTextBoxKeySystem()) {
    ui.unregisterWidgetSystem(old);
  }
  ui.registerWidgetSystem(new ScrollableTextBoxKeySystem(
      &ctrl.handleFocusedScrollKey, &ctrl.handleUnfocusedScrollKey
    ));
  return ctrl;
}

/**
 * Returns the key-dispatch `WidgetSystem` (capture pass: focused box keys;
 * bubble pass: unfocused box fallback) registered by
 * `registerScrollableTextBox` in `ui`, or null when none is registered.
 * Lets tests drive both passes with their own `WidgetSystemContext`.
 */
WidgetSystem scrollableTextBoxKeySystem(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  return ui.findWidgetSystem!ScrollableTextBoxKeySystem();
}

private:

final class ScrollableTextBoxEntry {
  ModelTracker!ScrollableTextBoxModel tracker;
  ModelTracker!ScrollbarModel scrollbarTracker;
  Widget scrollArea;
  Widget textLabel;
  Widget scrollbar;
  ScrollableTextBoxStyle style;
  EventId event;
  bool keyboardScrollEnabled = true;
  bool pendingScrollToBottom = false;
  float lastContentHeight = 0.0f;
  float lastViewportHeight = 0.0f;
  bool viewDirty = false;

  this(
    ref ModelTracker!ScrollableTextBoxModel tracker,
    ref ModelTracker!ScrollbarModel scrollbarTracker
  ) {
    this.tracker = ModelTracker!ScrollableTextBoxModel.from(tracker);
    this.scrollbarTracker =
      ModelTracker!ScrollbarModel.from(scrollbarTracker);
  }
}

bool isKeyMatch(in AppEvent ev, Keycode kc, Scancode sc) {
  return ev.getKeyData().key == kc || ev.getKeyData().scancode == sc;
}

float positiveOr(float v, float fallback) nothrow @safe @nogc {
  return v > 0.0f ? v : fallback;
}

unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.widgets.test_fixture : RecordingUiSystem, verifyAllNamed;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = new RecordingUiSystem();
  const tbEv = ui.getEvents().set!ScrollableTextBoxEvents();
  ui.pushController(registerScrollbars(ui));
  auto ctrl = registerScrollableTextBox(ui);
  ui.pushController(ctrl);

  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );
  assert(stbv !is null);

  ScrollableTextBoxBuilder b;
  Widget box = b
    .name("helpBox")
    .text("Line 1\nLine 2")
    .build(ui, null, RectF(0, 0, 500, 300), ui);

  assert(box !is null);
  assert(box.name == "helpBox");
  verifyAllNamed(box);
  assert(box.components.view !is null);
  assert(box.components.view.widgetViewName ==
    scrollableTextBoxWidgetViewName);

  Widget area = stbv.scrollArea(box);
  Widget label = stbv.textLabel(box);
  Widget sb = stbv.scrollbar(box);
  assert(area !is null && area.components.scrollableArea !is null);
  assert(label !is null && label.components.textLabel !is null);
  assert(label.components.textLabel.multiline);
  assert(!label.components.textLabel.overflowEllipsis);
  assert(label.components.textLabel.caption == "Line 1\nLine 2");
  assert(sb !is null);
  assert(sb.components.size.width.mode == SizingMode.fixed);
  assert(sb.components.size.height.mode == SizingMode.fraction);
  assert(stbv.findRootForScrollbar(sb) is box);
  assert(stbv.findRootForScrollbar(null) is null);

  // Viewport resize auto-updates TextLabel wrap width and ScrollbarModel.
  auto areaEvVal = ScrollableArea.AppEventViewValue.pack(
    PointF(400, 900), PointF(420, 280), PointF(0, 0)
  );
  ctrl.handleEvent(
    ViewAppEventBuilder(tbEv.areaChanged)
      .widget(area)
      .viewWidget(box)
      .payload(areaEvVal)
      .build()
  );
  assert(label.components.size.width.mode == SizingMode.fixed);
  assert(label.components.size.width.value == 420.0f);
  assert(label.rect.width == 420.0f);

  // Scrollbar value event moves ScrollableArea.offset.y.
  ctrl.handleEvent(
    ViewAppEventBuilder(tbEv.scroll)
      .widget(sb)
      .viewWidget(sb)
      .payload(ScrollPos(120))
      .build()
  );
  assert(area.components.scrollableArea.offset.y == 120.0f);

  // Re-binding a new model updates TextLabel caption on updateView().
  auto m2 = ScrollableTextBoxModel.withText("Updated content");
  stbv.bindModelWithModel(box, m2);
  ctrl.updateView();
  assert(label.components.textLabel.caption == "Updated content");

  // Releasing cleans up view registration and scrollbar mapping.
  ui.releaseWidget(box);
  assert(!stbv.isWidgetRegistered(box));
  assert(stbv.findRootForScrollbar(sb) is null);
}

unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.internal.input_system : InputSystem;

  auto ui = new RecordingUiSystem();
  const tbEv = ui.getEvents().set!ScrollableTextBoxEvents();
  ui.pushController(registerScrollbars(ui));
  auto ctrl = registerScrollableTextBox(ui);
  ui.pushController(ctrl);
  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );

  auto tracker = ModelTracker!ScrollableTextBoxModel(
    ScrollableTextBoxModel.withText("Long text")
  );
  ScrollableTextBoxStyle st;
  st.lineStep = 20.0f;
  st.wheelStep = 50.0f;

  ScrollableTextBoxBuilder b;
  Widget box = b
    .name("keyBox")
    .modelTracker(tracker)
    .style(st)
    .build(ui, null, RectF(10, 20, 400, 200), ui);

  Widget area = stbv.scrollArea(box);
  area.rect = RectF(0, 0, 376, 200);
  // Seed scrollable content=800, viewport=200 (max scroll = 600).
  auto initVal = ScrollableArea.AppEventViewValue.pack(
    PointF(350, 800), PointF(350, 200), PointF(0, 0)
  );
  ctrl.handleEvent(
    ViewAppEventBuilder(tbEv.areaChanged)
      .widget(area)
      .viewWidget(box)
      .payload(initVal)
      .build()
  );
  assert(tracker.getModel().contentHeight == 800.0f);
  assert(tracker.getModel().viewportHeight == 200.0f);

  AppEvent keyDown(Keycode kc, Scancode sc, ushort mod, bool rep) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, kc, sc, mod, rep)
    );
  }

  auto keySys = ui.findWidgetSystem!ScrollableTextBoxKeySystem();
  assert(keySys !is null);
  WidgetSystemContext keyCtx;
  keyCtx.host = ui;

  bool pressKey(Keycode kc, Scancode sc, ushort mod, bool rep) {
    return keySys.handleEvent(keyDown(kc, sc, mod, rep), keyCtx).consumed;
  }

  // Controller itself no longer handles raw keyDown events.
  assert(!ctrl.handleEvent(keyDown(Keycode.j, Scancode.j, 0, false)).consume);

  // j and Down scroll down by lineStep (20), including key repeat.
  assert(pressKey(Keycode.j, Scancode.j, 0, false));
  assert(area.components.scrollableArea.offset.y == 20.0f);
  assert(pressKey(Keycode.down, Scancode.down, 0, true));
  assert(area.components.scrollableArea.offset.y == 40.0f);

  // NumLock / CapsLock are ignored for plain scroll keys.
  assert(pressKey(Keycode.j, Scancode.j, Keymod.num | Keymod.caps, false));
  assert(area.components.scrollableArea.offset.y == 60.0f);

  // k and Up scroll up by lineStep (20).
  assert(pressKey(Keycode.k, Scancode.k, 0, false));
  assert(area.components.scrollableArea.offset.y == 40.0f);
  assert(pressKey(Keycode.up, Scancode.up, 0, false));
  assert(area.components.scrollableArea.offset.y == 20.0f);

  // PageDown and PageUp scroll by viewportHeight (200).
  assert(pressKey(Keycode.pagedown, Scancode.pagedown, 0, false));
  assert(area.components.scrollableArea.offset.y == 220.0f);
  assert(pressKey(Keycode.pageup, Scancode.pageup, 0, false));
  assert(area.components.scrollableArea.offset.y == 20.0f);

  // Plain Home/End and modified Alt+j / Shift+Down are ignored.
  assert(!pressKey(Keycode.home, Scancode.home, 0, false));
  assert(!pressKey(Keycode.end, Scancode.end, 0, false));
  assert(!pressKey(Keycode.j, Scancode.j, Keymod.alt, false));
  assert(!pressKey(Keycode.down, Scancode.down, Keymod.shift, false));
  assert(area.components.scrollableArea.offset.y == 20.0f);

  // Ctrl+End jumps to last page (600); Ctrl+Home jumps to first page (0).
  assert(pressKey(Keycode.end, Scancode.end, Keymod.ctrl, false));
  assert(area.components.scrollableArea.offset.y == 600.0f);
  assert(tracker.getModel().scrollOffsetY == 600.0f);
  assert(pressKey(Keycode.home, Scancode.home, Keymod.ctrl, false));
  assert(area.components.scrollableArea.offset.y == 0.0f);

  // Wheel inside box scrolls; wheel outside box is ignored.
  auto inputSys = new InputSystem(ui);
  bool pumpWheel(in AppEvent wheelEv, VisibleWidgets vis) {
    ui.sentEvents = null;
    inputSys.handleEventAndUpdateView(wheelEv, vis);
    bool consumed = false;
    foreach (sent; ui.sentEvents) {
      if (ctrl.handleEvent(sent).consume) {
        consumed = true;
      }
    }
    return consumed;
  }

  VisibleWidget[] visBox = [VisibleWidget(box, RectF(0, 0, 200, 200))];
  auto wheelIn = AppEvent.wheelEvent(
    AppEvent.WheelData(1, 0.0f, -2.0f, 50.0f, 50.0f, 1, 0, -2)
  );
  assert(pumpWheel(wheelIn, visBox));
  assert(area.components.scrollableArea.offset.y == 100.0f);

  auto wheelOut = AppEvent.wheelEvent(
    AppEvent.WheelData(1, 0.0f, -1.0f, 500.0f, 50.0f, 1, 0, -1)
  );
  assert(!pumpWheel(wheelOut, visBox));
  assert(area.components.scrollableArea.offset.y == 100.0f);

  // Hidden or disabled boxes ignore keyboard and wheel events.
  box.visible = false;
  assert(!pressKey(Keycode.j, Scancode.j, 0, false));
  assert(!pumpWheel(wheelIn, null));
  box.visible = true;
  box.inputEnabled = false;
  assert(!pressKey(Keycode.j, Scancode.j, 0, false));
  assert(!pumpWheel(wheelIn, visBox));
  box.inputEnabled = true;

  // Model scroll requests take effect on update().
  auto ed = tracker.edit();
  ed.requestScrollToBottom();
  tracker.commit(ed);
  ctrl.updateView();
  assert(area.components.scrollableArea.offset.y == 600.0f);

  auto ed2 = tracker.edit();
  ed2.requestScrollOffset(150.0f);
  tracker.commit(ed2);
  ctrl.updateView();
  assert(area.components.scrollableArea.offset.y == 150.0f);

  auto ed3 = tracker.edit();
  ed3.requestScrollToTop();
  tracker.commit(ed3);
  ctrl.updateView();
  assert(area.components.scrollableArea.offset.y == 0.0f);
}

unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.internal.input_system : InputSystem;
  import yguilib.widgets.internal.input_system : InputSystem;

  auto ui = new RecordingUiSystem();
  const tbEv = ui.getEvents().set!ScrollableTextBoxEvents();
  ui.pushController(registerScrollbars(ui));
  auto ctrl = registerScrollableTextBox(ui);
  ui.pushController(ctrl);
  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );
  auto inputSys = new InputSystem(ui);

  // Two side-by-side boxes: clicking box1 activates it for keyboard scroll.
  Widget box1 = ScrollableTextBoxBuilder()
    .name("boxOne")
    .text("A")
    .build(ui, null, RectF(0, 0, 200, 150), ui);
  Widget box2 = ScrollableTextBoxBuilder()
    .name("boxTwo")
    .text("B")
    .build(ui, null, RectF(220, 0, 200, 150), ui);

  foreach (b; [box1, box2]) {
    Widget area = stbv.scrollArea(b);
    auto val = ScrollableArea.AppEventViewValue.pack(
      PointF(160, 500), PointF(160, 150), PointF(0, 0)
    );
    ctrl.handleEvent(
      ViewAppEventBuilder(tbEv.areaChanged)
        .widget(area)
        .viewWidget(b)
        .payload(val)
        .build()
    );
  }

  void pumpInput(in AppEvent rawEv, VisibleWidgets vis) {
    ui.sentEvents = null;
    inputSys.handleEventAndUpdateView(rawEv, vis);
    foreach (sent; ui.sentEvents) {
      ctrl.handleEvent(sent);
    }
  }

  VisibleWidget[] visBoxes = [
    VisibleWidget(box1, RectF(0, 0, 200, 150)),
    VisibleWidget(stbv.scrollArea(box1), RectF(0, 0, 180, 150)),
    VisibleWidget(stbv.textLabel(box1), RectF(0, 0, 180, 500)),
    VisibleWidget(box2, RectF(220, 0, 200, 150)),
  ];

  // Click on box1 (via InputSystem -> view event) activates box1.
  pumpInput(AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 20.0f, 20.0f, 1, 0.0f, 0.0f, 1, true, 1)
  ), visBoxes);
  assert(stbv.getActiveWidget() is box1);

  auto keySys = ui.findWidgetSystem!ScrollableTextBoxKeySystem();
  assert(keySys !is null);
  WidgetSystemContext keyCtx;
  keyCtx.host = ui;
  assert(keySys.handleEvent(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, false)
  ), keyCtx).consumed);
  assert(stbv.scrollArea(box1).components.scrollableArea.offset.y == 24.0f);
  assert(stbv.scrollArea(box2).components.scrollableArea.offset.y == 0.0f);

  // Wheel over box2 (even over its textLabel child) scrolls box2.
  pumpInput(AppEvent.wheelEvent(
    AppEvent.WheelData(1, 0.0f, -1.0f, 240.0f, 20.0f, 1, 0, -1)
  ), visBoxes);
  assert(stbv.scrollArea(box2).components.scrollableArea.offset.y == 40.0f);

  // A dialogLayer (handleInput = true) blocks click-activation and wheel
  // behind it while allowing both on a ScrollableTextBox inside the dialog.
  Widget dialogLayer = WidgetBuilder.make(ui)
    .name("dialogLayer")
    .rect(RectF(0, 0, 500, 300))
    .handleInput(true)
    .build();
  Widget dlgBox = ScrollableTextBoxBuilder()
    .name("dlgBox")
    .text("Dialog")
    .build(ui, dialogLayer, RectF(100, 50, 200, 150), ui);
  ctrl.handleEvent(
    ViewAppEventBuilder(tbEv.areaChanged)
      .widget(stbv.scrollArea(dlgBox))
      .viewWidget(dlgBox)
      .payload(ScrollableArea.AppEventViewValue.pack(
        PointF(160, 500), PointF(160, 150), PointF(0, 0)
      ))
      .build()
  );
  VisibleWidget[] visWithDialog = visBoxes ~ [
    VisibleWidget(dialogLayer, RectF(0, 0, 500, 300)),
    VisibleWidget(dlgBox, RectF(100, 50, 200, 150)),
    VisibleWidget(stbv.scrollArea(dlgBox), RectF(100, 50, 180, 150)),
    VisibleWidget(stbv.textLabel(dlgBox), RectF(100, 50, 180, 500)),
  ];

  // Behind dialogLayer over box2: click does not activate box2, wheel blocked.
  pumpInput(AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 350.0f, 20.0f, 1, 0.0f, 0.0f, 1, true, 1)
  ), visWithDialog);
  assert(stbv.getActiveWidget() is box1);
  pumpInput(AppEvent.wheelEvent(
    AppEvent.WheelData(1, 0.0f, -1.0f, 350.0f, 20.0f, 1, 0, -1)
  ), visWithDialog);
  assert(stbv.scrollArea(box2).components.scrollableArea.offset.y == 40.0f);

  // Inside dialogLayer over dlgBox: click activates and wheel scrolls dlgBox.
  pumpInput(AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 120.0f, 80.0f, 1, 0.0f, 0.0f, 1, true, 1)
  ), visWithDialog);
  assert(stbv.getActiveWidget() is dlgBox);
  pumpInput(AppEvent.wheelEvent(
    AppEvent.WheelData(1, 0.0f, -1.0f, 120.0f, 80.0f, 1, 0, -1)
  ), visWithDialog);
  assert(stbv.scrollArea(dlgBox).components.scrollableArea.offset.y == 40.0f);
}

// The keyboard scroll target follows focus (the focused box or the nearest
// box ancestor of the focused widget) before the clicked-box fallback.
unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.internal.input_system : InputSystem;
  import yguilib.widgets.input_comp : Focus;

  auto ui = new RecordingUiSystem();
  const tbEv = ui.getEvents().set!ScrollableTextBoxEvents();
  ui.pushController(registerScrollbars(ui));
  auto ctrl = registerScrollableTextBox(ui);
  ui.pushController(ctrl);
  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );

  Widget box1 = ScrollableTextBoxBuilder()
    .name("boxOne")
    .text("A")
    .build(ui, null, RectF(0, 0, 200, 150), ui);
  Widget box2 = ScrollableTextBoxBuilder()
    .name("boxTwo")
    .text("B")
    .build(ui, null, RectF(220, 0, 200, 150), ui);
  assert(box1.components.focus !is null);
  assert(!box1.components.focus.focused);

  foreach (b; [box1, box2]) {
    auto val = ScrollableArea.AppEventViewValue.pack(
      PointF(160, 500), PointF(160, 150), PointF(0, 0)
    );
    ctrl.handleEvent(
      ViewAppEventBuilder(tbEv.areaChanged)
        .widget(stbv.scrollArea(b))
        .viewWidget(b)
        .payload(val)
        .build()
    );
  }

  float offsetOf(Widget b) {
    return stbv.scrollArea(b).components.scrollableArea.offset.y;
  }

  auto keySys = ui.findWidgetSystem!ScrollableTextBoxKeySystem();
  assert(keySys !is null);
  WidgetSystemContext ctx;
  ctx.host = ui;

  void pressJ() {
    assert(keySys.handleEvent(AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, false)
    ), ctx).consumed);
  }

  // box1 is the clicked (active) box, but focused box2 wins.
  stbv.activateWidget(box1);
  ui.focusWidget(box2);
  assert(ui.getFocusedWidget() is box2);
  assert(stbv.findKeyboardTarget(null, null) is box2);
  pressJ();
  assert(offsetOf(box2) == 24.0f && offsetOf(box1) == 0.0f);

  // A focused descendant resolves to its box.
  Widget label2 = stbv.textLabel(box2);
  label2.components.focus = new Focus();
  ui.focusWidget(label2);
  assert(ui.getFocusedWidget() is label2);
  assert(stbv.findKeyboardTarget(null, null) is box2);

  // Capture pass: the focused box scrolls before any controller; a model
  // sync (update event) is requested.
  const AppEvent jDown = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, false)
  );
  ui.sentEvents = null;
  assert(keySys.handleCaptureEvent(jDown, ctx).consumed);
  assert(offsetOf(box2) == 48.0f);
  assert(ui.sentEvents.length > 0);
  assert(ui.sentEvents[$ - 1].getKind() == AppEvent.Kind.update);
  assert(!keySys.handleCaptureEvent(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.q, Scancode.q, 0, false)
  ), ctx).consumed);

  // Without focus the clicked box is used again; capture passes.
  ui.clearFocus();
  assert(!keySys.handleCaptureEvent(jDown, ctx).consumed);
  assert(stbv.findKeyboardTarget(null, null) is box1);
  pressJ();
  assert(offsetOf(box1) == 24.0f && offsetOf(box2) == 48.0f);

  // A disabled focused box falls back as well.
  ui.focusWidget(box2);
  box2.inputEnabled = false;
  assert(stbv.findKeyboardTarget(null, null) is box1);
}

// Modal dialog scoping: scroll keys do not scroll a background
// ScrollableTextBox when a modal dialog is open, and do scroll a
// ScrollableTextBox inside the open dialog.
unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.input_comp : Focus;

  auto ui = new RecordingUiSystem();
  const tbEv = ui.getEvents().set!ScrollableTextBoxEvents();
  ui.pushController(registerScrollbars(ui));
  auto ctrl = registerScrollableTextBox(ui);
  ui.pushController(ctrl);
  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );
  auto keySys = ui.findWidgetSystem!ScrollableTextBoxKeySystem();
  assert(keySys !is null);

  Widget root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 500, 300))
    .build();
  Widget bgBox = ScrollableTextBoxBuilder()
    .name("bgBox")
    .text("Background")
    .build(ui, root, RectF(0, 0, 200, 150), ui);

  Widget dialogLayer = WidgetBuilder.make(ui)
    .name("dialogLayer")
    .rect(RectF(0, 0, 500, 300))
    .handleInput(true)
    .build();
  root.addChild(dialogLayer);
  dialogLayer.components.focus = new Focus();
  dialogLayer.components.focus.modalRoot = true;

  auto seedBox = (Widget b) {
    auto val = ScrollableArea.AppEventViewValue.pack(
      PointF(160, 500), PointF(160, 150), PointF(0, 0)
    );
    ctrl.handleEvent(
      ViewAppEventBuilder(tbEv.areaChanged)
        .widget(stbv.scrollArea(b))
        .viewWidget(b)
        .payload(val)
        .build()
    );
  };
  seedBox(bgBox);

  float offsetOf(Widget b) {
    return stbv.scrollArea(b).components.scrollableArea.offset.y;
  }

  const AppEvent jDown = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, false)
  );
  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.root = root;
  ctx.visibleWidgets = [
    VisibleWidget(bgBox, RectF(0, 0, 200, 150)),
    VisibleWidget(dialogLayer, RectF(0, 0, 500, 300)),
  ];

  // With modal dialogLayer open and no box inside it, bgBox is out of scope
  // even when activated or focused.
  stbv.activateWidget(bgBox);
  assert(!keySys.handleEvent(jDown, ctx).consumed);
  assert(offsetOf(bgBox) == 0.0f);

  ui.focusWidget(bgBox);
  assert(!keySys.handleCaptureEvent(jDown, ctx).consumed);
  assert(offsetOf(bgBox) == 0.0f);
  ui.clearFocus();

  // Adding a ScrollableTextBox inside the open modal dialog lets scroll keys
  // scroll the dialog box while leaving bgBox untouched.
  Widget dlgBox = ScrollableTextBoxBuilder()
    .name("dlgBox")
    .text("Dialog")
    .build(ui, dialogLayer, RectF(100, 50, 200, 150), ui);
  seedBox(dlgBox);
  ctx.visibleWidgets ~= VisibleWidget(dlgBox, RectF(100, 50, 200, 150));

  assert(keySys.handleEvent(jDown, ctx).consumed);
  assert(offsetOf(dlgBox) == 24.0f);
  assert(offsetOf(bgBox) == 0.0f);

  // Closing the modal dialog restores scroll keys to bgBox.
  dialogLayer.visible = false;
  assert(keySys.handleEvent(jDown, ctx).consumed);
  assert(offsetOf(bgBox) == 24.0f);
}

// Keyboard scrolling (`j`/`k`) moves the vertical scrollbar thumb once the
// controllers run their `update()` + `updateView()` steps.
unittest {
  import yguilib.controls.scrollbars : registerScrollbars, ScrollbarEvents,
    ScrollbarWidgetView, scrollbarWidgetViewName;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;

  auto ui = new RecordingUiSystem();
  const tbEv = ui.getEvents().set!ScrollableTextBoxEvents();
  const sbEv = ui.getEvents().set!ScrollbarEvents();
  auto sbCtrl = registerScrollbars(ui);
  ui.pushController(sbCtrl);
  auto ctrl = registerScrollableTextBox(ui);
  ui.pushController(ctrl);
  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );
  auto sbv = findWidgetView!ScrollbarWidgetView(ui, scrollbarWidgetViewName);
  auto keySys = ui.findWidgetSystem!ScrollableTextBoxKeySystem();
  assert(keySys !is null);

  Widget box = ScrollableTextBoxBuilder()
    .name("syncBox")
    .text("Line 1\nLine 2\nLine 3")
    .build(ui, null, RectF(0, 0, 200, 150), ui);
  Widget sb = stbv.scrollbar(box);
  assert(sb !is null);
  Widget track = sbv.track(sb);
  Widget thumb = sbv.thumb(sb);
  assert(track !is null && thumb !is null);

  AppEvent trackEv = ViewAppEventBuilder(sbEv.trackChanged)
    .widget(track)
    .payload(ScrollableArea.AppEventViewValue.pack(
      PointF(0, 0), PointF(18, 150), PointF(0, 0)
    ))
    .build();
  sbv.translateEventForViewWidget(trackEv, sb);
  sbCtrl.handleEvent(trackEv);

  ctrl.handleEvent(
    ViewAppEventBuilder(tbEv.areaChanged)
      .widget(stbv.scrollArea(box))
      .viewWidget(box)
      .payload(ScrollableArea.AppEventViewValue.pack(
        PointF(160, 500), PointF(160, 150), PointF(0, 0)
      ))
      .build()
  );
  sbCtrl.update();
  sbCtrl.updateView();
  const float initialThumbY = thumb.rect.y;

  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.visibleWidgets = [VisibleWidget(box, RectF(0, 0, 200, 150))];

  // Runs the controller steps the event loop performs after `Effects.update`.
  void runUpdateStep() {
    ctrl.update();
    sbCtrl.update();
    ctrl.updateView();
    sbCtrl.updateView();
  }

  const AppEvent jDown = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, false)
  );
  assert(keySys.handleEvent(jDown, ctx).consumed);
  runUpdateStep();
  const float scrolledDownThumbY = thumb.rect.y;
  assert(scrolledDownThumbY > initialThumbY);

  const AppEvent kDown = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.k, Scancode.k, 0, false)
  );
  assert(keySys.handleEvent(kDown, ctx).consumed);
  runUpdateStep();
  assert(thumb.rect.y < scrolledDownThumbY);
}

// ScrollableTextBoxBuilder default Size and fluent sizing overrides
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  ScrollableTextBoxBuilder defB;
  Widget defW = defB.build(ui, null, RectF(0, 0, 320, 180), null);
  assert(defW.components.size !is null);
  assert(defW.components.size.width == Dimension(320.0f, SizingMode.fixed));
  assert(defW.components.size.height == Dimension(180.0f, SizingMode.fixed));

  ScrollableTextBoxBuilder fillB;
  Widget fillW = fillB
    .fractionWidth(1.0f)
    .fractionHeight(1.0f)
    .minWidth(1.0f)
    .minHeight(1.0f)
    .build(ui, null, RectF(), null);
  assert(fillW.components.size.width == Dimension(1.0f, SizingMode.fraction));
  assert(fillW.components.size.height == Dimension(1.0f, SizingMode.fraction));
  assert(fillW.components.size.minWidth == 1.0f);
  assert(fillW.components.size.minHeight == 1.0f);
}
