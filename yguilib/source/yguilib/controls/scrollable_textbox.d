/**
 * scrollable_textbox.d - Reusable model-driven composite ScrollableTextBox
 * control combining a ScrollableArea, a selectable wrapping text view and a
 * vertical Scrollbar, with mouse wheel and keyboard scrolling, copying to the
 * clipboard and an optional right-click menu (see
 * `ScrollableTextBoxMenuLayerBuilder`).
 */
module yguilib.controls.scrollable_textbox;

import yguilib.controller : Effects, HandleResult;
import yguilib.controls.internal.common : ControlBase, EventChoice, FaceSpec,
  applyFace, emitViewPayloadEvent, identityEventMap, registerWidgetViewPair;
import yguilib.controls.internal.composite_view : ModelHandleBinding,
  bindCompositeModel, ensureViewWidgetRegistered, entryField, findBuilderView,
  findEntry, findOwningView;
import yguilib.controls.options : SizeOptions;
import yguilib.controls.popup_menu : MenuItem, PopupMenu, PopupMenuBuilder;
import yguilib.controls.scrollbars : AttachedScrollbarSpec,
  buildAttachedScrollbar, makeScrollTracker, ScrollbarModel,
  ScrollbarWidgetView, ScrollPos, scrollbarWidgetViewName;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId, EventIdMap, EventRegistry;
import yguilib.events.payload : ViewEventDef;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.model : ModelTracker, VersionedModel;
import yguilib.model_store : ModelHandle, ModelReader;
import yguilib.render.render_types : PointF, RectF;
import yguilib.style : PopupMenuStyle, reliefSunken,
  ScrollableTextBoxStyle;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.text_view_comp : TextViewComponent;
import yguilib.widgets.input_comp : KeyEvents, MouseEvent;
import yguilib.widgets.layout_comp : AlignItems, Dimension, JustifyContent,
  Size, SizingMode;
import yguilib.widgets.scroll_comp : ScrollableArea;
import yguilib.widgets.widget_sync : assignIfChanged;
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
  /// Internal event of the keys `j` and Down.
  EventId lineDown;
  /// Internal event of the keys `k` and Up.
  EventId lineUp;
  /// Internal event of the Page Down key.
  EventId pageDown;
  /// Internal event of the Page Up key.
  EventId pageUp;
  /// Internal event of the keys Ctrl+Home.
  EventId toTop;
  /// Internal event of the keys Ctrl+End.
  EventId toBottom;
  /// Internal event of the keys Ctrl+A.
  EventId selectAll;
  /// Internal event of the keys Ctrl+C and Ctrl+Insert.
  EventId copy;
  /// Context menu action handled by the controller.
  EventId menuAction;
  /// Context menu closed, handled by the controller.
  EventId menuClosed;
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
    setScrollRequest(ScrollableTextBoxScrollRequest(
      ScrollableTextBoxScrollRequest.Kind.top, 0.0f
    ));
  }

  /// Requests scrolling to the bottom (last page).
  void requestScrollToBottom() {
    setScrollRequest(ScrollableTextBoxScrollRequest(
      ScrollableTextBoxScrollRequest.Kind.bottom, 0.0f
    ));
  }

  /// Requests scrolling to vertical offset `offsetY` in logical points.
  void requestScrollOffset(float offsetY) {
    setScrollRequest(ScrollableTextBoxScrollRequest(
      ScrollableTextBoxScrollRequest.Kind.offset, offsetY
    ));
  }

package(yguilib):
  /// Number of scroll requests made so far. A view keeps the value it has
  /// applied and compares it later; it does not clear the request.
  size_t getScrollRequestsCount() const nothrow @safe @nogc {
    return fScrollRequestsCount;
  }

  /// The last scroll request, of kind `none` if there was none.
  ScrollableTextBoxScrollRequest getScrollRequest()
  const nothrow @safe @nogc {
    return fScrollRequest;
  }

private:
  void setScrollRequest(in ScrollableTextBoxScrollRequest req) {
    fScrollRequest = req;
    fScrollRequestsCount += 1;
  }

  ScrollableTextBoxScrollRequest fScrollRequest;
  size_t fScrollRequestsCount = 0;
}

/// Parameters for registering a constructed `ScrollableTextBox` with
/// `ScrollableTextBoxWidgetView`. Part widgets may be null in minimal tests.
struct ScrollableTextBoxRegistration {
  Widget scrollArea = null;
  Widget textView = null;
  Widget scrollbar = null;
  ScrollableTextBoxStyle style;
  /// External view event emitted on scroll changes; null emits none.
  EventId event;
  bool keyboardScrollEnabled = true;
  bool followTail = false;
  bool contextMenuEnabled = true;

  /// Sets the `ScrollableArea` viewport widget (`@nullable`).
  ref ScrollableTextBoxRegistration withScrollArea(Widget sa) return {
    scrollArea = sa;
    return this;
  }

  /// Sets the widget with the `TextViewComponent` (`@nullable`).
  ref ScrollableTextBoxRegistration withTextView(Widget tv) return {
    textView = tv;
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

  /// Keeps the end in view while text is appended to a box showing it.
  ref ScrollableTextBoxRegistration withFollowTail(bool enabled) return {
    followTail = enabled;
    return this;
  }

  /// Enables or disables the right-click menu for this instance.
  ref ScrollableTextBoxRegistration withContextMenu(bool enabled) return {
    contextMenuEnabled = enabled;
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
    auto handle = handleFromModel(viewWidget, tracker.getSharedModel());
    auto sbHandle = handleFromScrollbarModel(
      viewWidget, scrollbarTracker.getSharedModel()
    );
    registerTextBoxWithHandles(viewWidget, handle, sbHandle, reg);
  }

  /// Registers a constructed `ScrollableTextBox` using `ModelHandle`s.
  void registerTextBoxWithHandles(
    Widget viewWidget,
    ModelHandle!ScrollableTextBoxModel handle,
    ModelHandle!ScrollbarModel scrollbarHandle,
    in ScrollableTextBoxRegistration reg
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    ensureViewWidgetRegistered(this, viewWidget);
    removeScrollbarMapping(viewWidget);

    auto entry = new ScrollableTextBoxEntry(handle, scrollbarHandle);
    entry.scrollArea = cast(Widget) reg.scrollArea;
    entry.textView = cast(Widget) reg.textView;
    entry.followTail = reg.followTail;
    entry.contextMenuEnabled = reg.contextMenuEnabled;
    entry.scrollbar = cast(Widget) reg.scrollbar;
    entry.style = reg.style;
    entry.event = reg.event;
    entry.keyboardScrollEnabled = reg.keyboardScrollEnabled;
    entries[viewWidget] = entry;
    if (auto keys = viewWidget.components.keyEvents) {
      keys.isActive = entry.keyboardScrollEnabled;
    }
    if (entry.scrollbar !is null) {
      scrollbarToRoot[entry.scrollbar] = viewWidget;
    }
    watchEntry(viewWidget, entry);
    syncModelToWidgets(entry);
    entry.reader.changed();
  }

  /// Associates a `ModelTracker!ScrollableTextBoxModel` with `viewWidget`.
  void bindModel(
    Widget viewWidget,
    ref ModelTracker!ScrollableTextBoxModel tracker
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    ensureViewWidgetRegistered(this, viewWidget);
    auto handle = handleFromModel(viewWidget, tracker.getSharedModel());
    if (auto entry = findEntry(entries, viewWidget)) {
      if (handle.get() !is entry.handle.get()) {
        entry.appliedScrollRequests = 0;
      }
      entry.handle = handle;
      entry.reader = handle.reader();
      watchEntry(viewWidget, entry);
      syncModelToWidgets(entry);
      entry.reader.changed();
      entry.viewDirty = true;
      return;
    }
    bindNewEntryFromTree(viewWidget, handle);
  }

  /// Associates a `ScrollableTextBoxModel` instance with `viewWidget`.
  void bindModelWithModel(Widget viewWidget, ScrollableTextBoxModel model) {
    bindCompositeModel(this, viewWidget, model);
  }

  override void unregisterViewWidget(Widget viewWidget) {
    if (fActiveWidget is viewWidget) {
      activateWidget(null);
    }
    removeScrollbarMapping(viewWidget);
    entries.remove(viewWidget);
    super.unregisterViewWidget(viewWidget);
  }

  /// Returns the `ScrollableArea` widget for `viewWidget`, or null.
  Widget scrollArea(Widget viewWidget) {
    return entryField!"scrollArea"(entries, viewWidget);
  }

  /// Returns the text view widget for `viewWidget`, or null.
  Widget textView(Widget viewWidget) {
    return entryField!"textView"(entries, viewWidget);
  }

  /// Returns the selected text of `viewWidget`, empty without a selection.
  string selectedText(Widget viewWidget) {
    auto view = textComponentOf(viewWidget);
    return view is null ? "" : view.getSelectedText();
  }

  /// Selects the whole text of `viewWidget`. Returns true when the selection
  /// changed.
  bool selectAll(Widget viewWidget) {
    auto view = textComponentOf(viewWidget);
    if (view is null || !view.selectAll()) {
      return false;
    }
    entryField!"textView"(entries, viewWidget)
      .update(WidgetUpdateScope.visuals);
    return true;
  }

  /// True when the right-click menu is enabled for `viewWidget`.
  bool hasContextMenu(Widget viewWidget) {
    auto entry = findEntry(entries, viewWidget);
    return entry !is null && entry.contextMenuEnabled;
  }

  /// Attaches the shared context `menu` built by
  /// `ScrollableTextBoxMenuLayerBuilder`.
  void attachMenu(PopupMenu menu) {
    assert(menu !is null, "menu must not be null");
    fMenu = menu;
  }

  /// Returns the attached context menu, or null if none was built.
  PopupMenu getContextMenu() {
    return fMenu;
  }

  /// Detaches the menu if `w` (allowed to be null) is its root (panel).
  void detachMenuIfRoot(Widget w) {
    if (fMenu !is null && w !is null && fMenu.getRootWidget() is w) {
      fMenu = null;
    }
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
      setPreferred(fActiveWidget, false);
      fActiveWidget = viewWidget;
      setPreferred(fActiveWidget, true);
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
    syncWrapWidth(entry.textView, val.viewportSize.x);
    entry.lastContentHeight = val.contentSize.y;
    entry.lastViewportHeight = val.viewportSize.y;

    const float effY = resolveAreaOffsetY(entry, val);
    syncScrollbarMetrics(
      entry.scrollbarHandle, val.contentSize.y, val.viewportSize.y,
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
  ModelHandle!ScrollableTextBoxModel handleFromModel(
    Widget viewWidget, ScrollableTextBoxModel model
  ) {
    if (ui !is null) {
      if (auto store = ui.getModelStore()) {
        return store.ensureRegisteredForWidget(viewWidget, model);
      }
    }
    return ModelHandle!ScrollableTextBoxModel(model);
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

  void watchEntry(Widget viewWidget, ScrollableTextBoxEntry entry) {
    if (ui is null || entry.handle.getSlotId().isNull) {
      return;
    }
    if (auto store = ui.getModelStore()) {
      store.watchWidgetView(
        entry.handle.getSlotId(), viewWidget, &entry.syncFromModel
      );
    }
  }
  ScrollableTextBoxEntry[Widget] entries;
  Widget[Widget] scrollbarToRoot;
  Widget fActiveWidget;
  PopupMenu fMenu;

  TextViewComponent textComponentOf(Widget viewWidget) {
    Widget w = entryField!"textView"(entries, viewWidget);
    return w is null ? null : w.components.textView;
  }

  /// Marks the `KeyEvents` of `w` (allowed to be null) as preferred or not.
  static void setPreferred(Widget w, bool preferred) {
    if (w !is null && w.components.keyEvents !is null) {
      w.components.keyEvents.isPreferred = preferred;
    }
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
    ModelHandle!ScrollableTextBoxModel handle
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
    auto sbModel = new ScrollbarModel();
    auto sbHandle = handleFromScrollbarModel(viewWidget, sbModel);
    auto sbTracker = ModelTracker!ScrollbarModel(sbModel);
    if (sbWidget !is null) {
      if (auto sbv = findWidgetView!ScrollbarWidgetView(
          registry, scrollbarWidgetViewName
        )) {
        sbv.bindModel(sbWidget, sbTracker);
      }
    }
    auto reg = ScrollableTextBoxRegistration()
      .withScrollArea(scrollAreaWidget)
      .withTextView(labelWidget)
      .withScrollbar(sbWidget);
    registerTextBoxWithHandles(viewWidget, handle, sbHandle, reg);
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

  /// Shows the text, then applies a new scroll request, which so overrides
  /// `followTail`. Only reads the model: `handleScrollChanged` writes the
  /// metrics when the layout reports the new offset.
  static bool syncModelToWidgets(ScrollableTextBoxEntry entry) {
    const auto m = entry.handle.get();
    bool updated = syncText(entry, m.text);
    if (m.getScrollRequestsCount() != entry.appliedScrollRequests) {
      entry.appliedScrollRequests = m.getScrollRequestsCount();
      updated = applyScrollRequest(entry, m.getScrollRequest()) || updated;
    }
    return updated;
  }

  /// Shows `text`, staying at the end of a followed box.
  static bool syncText(ScrollableTextBoxEntry entry, string text) {
    import std.algorithm.searching : startsWith;

    if (entry.textView is null ||
        entry.textView.components.textView is null) {
      return false;
    }
    auto view = entry.textView.components.textView;
    const bool follow = entry.followTail &&
      (!text.startsWith(view.getText()) || isAtBottom(entry));
    if (!view.setText(text)) {
      return false;
    }
    entry.pendingScrollToBottom = entry.pendingScrollToBottom || follow;
    entry.textView.update(WidgetUpdateScope.content);
    return true;
  }

  /// True when the last layout showed the end of the text.
  static bool isAtBottom(ScrollableTextBoxEntry entry) {
    if (entry.scrollArea is null ||
        entry.scrollArea.components.scrollableArea is null) {
      return false;
    }
    const sa = entry.scrollArea.components.scrollableArea;
    return sa.offset.y >= effectiveContentHeight(entry) -
      effectiveViewportHeight(entry) - bottomSlack;
  }

  static bool applyScrollRequest(
    ScrollableTextBoxEntry entry,
    in ScrollableTextBoxScrollRequest req
  ) {
    final switch (req.kind) {
    case ScrollableTextBoxScrollRequest.Kind.none:
      return false;
    case ScrollableTextBoxScrollRequest.Kind.top:
      entry.pendingScrollToBottom = false;
      return setAreaOffset(entry, 0.0f);
    case ScrollableTextBoxScrollRequest.Kind.bottom:
      const float contentH = effectiveContentHeight(entry);
      const float vpH = effectiveViewportHeight(entry);
      if (contentH <= 0.0f && vpH <= 0.0f) {
        entry.pendingScrollToBottom = true;
        return false;
      }
      entry.pendingScrollToBottom = false;
      return setAreaOffset(entry, contentH - vpH);
    case ScrollableTextBoxScrollRequest.Kind.offset:
      entry.pendingScrollToBottom = false;
      return setAreaOffset(entry, req.offsetY);
    }
  }

  /// Scrolls to `candidateY` (clamped) and writes the new offset to the text
  /// box and scrollbar models. Only for event handlers. Returns true if the
  /// offset changed.
  static bool applyOffsetToEntry(
    ScrollableTextBoxEntry entry,
    float candidateY
  ) {
    if (entry.scrollArea is null ||
        entry.scrollArea.components.scrollableArea is null) {
      return false;
    }
    const bool changed = setAreaOffset(entry, candidateY);
    const float offsetY =
      entry.scrollArea.components.scrollableArea.offset.y;
    syncScrollbarMetrics(
      entry.scrollbarHandle, effectiveContentHeight(entry),
      effectiveViewportHeight(entry), entry.style.lineStep, offsetY
    );
    updateModelOffsetOnly(entry, offsetY);
    return changed;
  }

  /// Scrolls the area to `candidateY` (clamped) without writing models.
  /// Returns true if the offset changed.
  static bool setAreaOffset(ScrollableTextBoxEntry entry, float candidateY) {
    import std.algorithm.comparison : clamp, max;

    if (entry.scrollArea is null ||
        entry.scrollArea.components.scrollableArea is null) {
      return false;
    }
    const float maxY = max(
      0.0f, effectiveContentHeight(entry) - effectiveViewportHeight(entry)
    );
    const float clampedY = clamp(candidateY, 0.0f, maxY);
    auto sa = entry.scrollArea.components.scrollableArea;
    if (sa.offset.y == clampedY) {
      return false;
    }
    sa.offset.y = clampedY;
    entry.scrollArea.update(WidgetUpdateScope.layout);
    entry.viewDirty = true;
    return true;
  }

  static void syncScrollbarMetrics(
    ref ModelHandle!ScrollbarModel sbHandle,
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

    const auto cur = sbHandle.get();
    if (cur.min == 0 && cur.max == maxScroll && cur.visibleSize == visSize &&
        cur.stepSize == step && cur.value == curVal) {
      return;
    }
    auto edit = sbHandle.edit();
    edit.updateMetrics(0, maxScroll, visSize, step, curVal);
    sbHandle.commit(edit);
  }

  static bool updateModelMetrics(
    ScrollableTextBoxEntry entry,
    float offsetY,
    float contentH,
    float vpH
  ) {
    const auto m = entry.handle.get();
    const bool offsetChanged = (m.scrollOffsetY != offsetY);
    if (!offsetChanged && m.contentHeight == contentH &&
        m.viewportHeight == vpH) {
      return false;
    }
    auto edit = entry.handle.edit();
    edit.scrollOffsetY = offsetY;
    edit.contentHeight = contentH;
    edit.viewportHeight = vpH;
    entry.handle.commit(edit);
    return offsetChanged;
  }

  static void updateModelOffsetOnly(
    ScrollableTextBoxEntry entry,
    float offsetY
  ) {
    if (entry.handle.get().scrollOffsetY == offsetY) {
      return;
    }
    auto edit = entry.handle.edit();
    edit.scrollOffsetY = offsetY;
    entry.handle.commit(edit);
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
    return entry.textView !is null ? entry.textView.rect.height : 0.0f;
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

  override void onWidgetReleased(Widget w) {
    if (w !is null && w is menuTarget) {
      if (PopupMenu menu = findContextMenu()) {
        menu.close();
      }
      menuTarget = null;
    }
    foreach (v; views) {
      if (auto stbv = cast(ScrollableTextBoxWidgetView) v) {
        stbv.detachMenuIfRoot(w);
      }
    }
    super.onWidgetReleased(w);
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

private:
  ScrollableTextBoxEvents fEvents;
  /// Box the context menu was opened for, or null.
  Widget menuTarget;

  HandleResult handleViewEvent(AppEvent ev) {
    if (auto stbv = findOwningView!ScrollableTextBoxWidgetView(
        views, ev.getView().viewWidget
      )) {
      if (ev.getView().id == fEvents.areaChanged) {
        return handleAreaChangedEvent(stbv, ev);
      }
      if (ev.getView().id == fEvents.mouseDown) {
        return handleMouseDown(stbv, ev);
      }
      if (ev.getView().id == fEvents.mouseWheel) {
        return handleMouseWheelViewEvent(stbv, ev);
      }
      if (ev.getView().id == fEvents.selectAll) {
        stbv.selectAll(ev.getView().viewWidget);
        return HandleResult.consumed();
      }
      if (ev.getView().id == fEvents.copy) {
        copySelection(stbv, ev.getView().viewWidget);
        return HandleResult.consumed();
      }
      return handleScrollKeyViewEvent(stbv, ev);
    }
    if (ev.getView().id == fEvents.menuAction) {
      return handleMenuAction(ev);
    }
    if (ev.getView().id == fEvents.menuClosed) {
      menuTarget = null;
      return HandleResult.consumed();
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
          return HandleResult.consumed();
        }
      }
    }
    return HandleResult.nothing();
  }

  /// Activates the box; a right press also opens the context menu.
  HandleResult handleMouseDown(
    ScrollableTextBoxWidgetView stbv,
    AppEvent ev
  ) {
    Widget root = ev.getView().viewWidget;
    stbv.activateWidget(root);
    const val = ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
    PopupMenu menu = findContextMenu();
    if (val.buttons != rightMouseButton || menu is null ||
        !stbv.hasContextMenu(root)) {
      return HandleResult.consumed();
    }
    menu.setItemEnabled(copyMenuIndex, stbv.selectedText(root).length > 0);
    menuTarget = root;
    menu.open(PointF(val.windowX, val.windowY));
    return HandleResult.consumed();
  }

  HandleResult handleMenuAction(AppEvent ev) {
    PopupMenu menu = findContextMenu();
    if (menu is null || ev.getView().viewWidget !is menu.getRootWidget()) {
      return HandleResult.nothing();
    }
    const size_t idx = ev.getView().payload.get!MenuItem().index;
    auto stbv = findOwningView!ScrollableTextBoxWidgetView(views, menuTarget);
    if (stbv is null || idx >= menu.getItemCount()) {
      return HandleResult.consumed();
    }
    if (idx == copyMenuIndex) {
      copySelection(stbv, menuTarget);
      return HandleResult.consumed();
    }
    stbv.selectAll(menuTarget);
    return HandleResult.consumed();
  }

  /// Copies the selection of `root`; without one the clipboard is kept.
  void copySelection(ScrollableTextBoxWidgetView stbv, Widget root) {
    const string text = stbv.selectedText(root);
    if (text.length > 0) {
      getUiSystem().setClipboardText(text);
    }
  }

  /// Returns the first attached context menu of the views, or null.
  PopupMenu findContextMenu() {
    foreach (v; views) {
      if (auto stbv = cast(ScrollableTextBoxWidgetView) v) {
        if (PopupMenu m = stbv.getContextMenu()) {
          return m;
        }
      }
    }
    return null;
  }

  HandleResult handleAreaChangedEvent(
    ScrollableTextBoxWidgetView stbv,
    AppEvent ev
  ) {
    auto val = ev.getView().payload.get!(ScrollableArea.AppEventViewValue)();
    if (stbv.handleScrollChanged(ev.getView().viewWidget, val)) {
      emitScrolledEvent(stbv, ev.getView().viewWidget);
    }
    return HandleResult.consumed();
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
    return HandleResult.consumed();
  }

  /// Scrolls for the event of a scroll key; nothing for other events.
  HandleResult handleScrollKeyViewEvent(
    ScrollableTextBoxWidgetView stbv,
    AppEvent ev
  ) {
    Widget root = ev.getView().viewWidget;
    const EventId id = ev.getView().id;
    bool changed = false;
    if (id == fEvents.lineDown) {
      changed = stbv.scrollByLines(root, 1);
    } else if (id == fEvents.lineUp) {
      changed = stbv.scrollByLines(root, -1);
    } else if (id == fEvents.pageDown) {
      changed = stbv.scrollByPages(root, 1);
    } else if (id == fEvents.pageUp) {
      changed = stbv.scrollByPages(root, -1);
    } else if (id == fEvents.toTop) {
      changed = stbv.scrollToTop(root);
    } else if (id == fEvents.toBottom) {
      changed = stbv.scrollToBottom(root);
    } else {
      return HandleResult.nothing();
    }
    if (!changed) {
      return HandleResult.consumed();
    }
    emitScrolledEvent(stbv, root);
    return HandleResult.consumed();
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
    fBase.setName(controlName);
    return this;
  }

  /// Sets the sizing; unset axes take the build rectangle's size.
  ref ScrollableTextBoxBuilder sizing(SizeOptions s) return {
    fBase.setSizing(s);
    return this;
  }

  /// Binds a `ScrollableTextBoxModel` instance.
  ref ScrollableTextBoxBuilder model(ScrollableTextBoxModel m) return {
    fModel.setModel(m);
    return this;
  }

  /// Binds an existing `ModelHandle!ScrollableTextBoxModel`.
  ref ScrollableTextBoxBuilder modelHandle(
    ModelHandle!ScrollableTextBoxModel h
  ) return {
    fModel.setHandle(h);
    return this;
  }

  /// Binds an existing `ModelTracker!ScrollableTextBoxModel`.
  ref ScrollableTextBoxBuilder modelTracker(
    ref ModelTracker!ScrollableTextBoxModel tracker
  ) return {
    fModel.setTracker(tracker);
    return this;
  }

  /// Sets the registry used to look up `ScrollableTextBoxWidgetView` and
  /// `ScrollbarWidgetView` (null = the `UiSystem` passed to `build`).
  ref ScrollableTextBoxBuilder registry(UiRegistry reg) return {
    fRegistry = reg;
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

  /// Keeps the end in view while text is appended to a box showing it, and
  /// shows the end of replaced text (default off).
  ref ScrollableTextBoxBuilder followTail(bool enabled) return {
    fFollowTail = enabled;
    return this;
  }

  /// Enables or disables the right-click menu (default on; it needs
  /// `ScrollableTextBoxMenuLayerBuilder`).
  ref ScrollableTextBoxBuilder contextMenu(bool enabled) return {
    fContextMenu = enabled;
    return this;
  }

  /**
   * Builds the `ScrollableTextBox` composite widget tree.
   *
   * Params:
   *   ui = Active `UiSystem` (must not be null).
   *   parent = Parent widget (`@nullable`, allowed to be null in tests).
   *   rect = Initial rectangle of the root container.
   */
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");

    const string rootName = fBase.resolvedName();
    const ev = ui.getEvents().set!ScrollableTextBoxEvents();
    const targetEv = fEvent.resolve(ui.getEvents(), ev.scrolled.id);
    const EventIdMap renameMap = identityEventMap([
      ev.areaChanged, ev.mouseDown, ev.mouseWheel, ev.lineDown, ev.lineUp,
      ev.pageDown, ev.pageUp, ev.toTop, ev.toBottom, ev.selectAll, ev.copy
    ]);

    Size rootSize = fBase.sizing.resolveFromRect(rect);
    auto rootParts = fBase.startRoot(ui, parent, rect, rootSize);
    const RectF initRect = rootParts.rect;

    Widget root = rootParts.builder
      .flexRow()
      .gap(cfg.scrollbarGap)
      .justify(JustifyContent.start)
      .alignItems(AlignItems.stretch)
      .onMouseDown(ev.mouseDown)
      .onMouseWheel(ev.mouseWheel)
      .viewEvents(renameMap)
      .viewName(scrollableTextBoxWidgetViewName)
      .component(makeScrollKeys(ev, fKeyboardScroll))
      .focus(false)
      .build();

    buildAndRegisterParts(
      BuildParams(ui, root, rootName, initRect, targetEv, ev)
    );
    return root;
  }

private:
  struct BuildParams {
    UiSystem ui;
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
    auto handle = fModel.resolveOrCreateForWidget(
      p.ui, p.root, () => ScrollableTextBoxModel.withText(fInitialText)
    );
    Widget textView = buildTextView(
      p, scrollArea, initWrapW, handle.get().text
    );

    auto sbTracker = makeScrollTracker(max(1L, cast(long) round(cfg.lineStep)));
    auto sbModel = sbTracker.getSharedModel();
    ModelHandle!ScrollbarModel sbHandle = ModelHandle!ScrollbarModel(sbModel);
    if (auto store = p.ui.getModelStore()) {
      sbHandle = store.registerForWidget(p.root, sbModel);
    }
    AttachedScrollbarSpec sbSpec;
    sbSpec.name = p.rootName ~ "VScroll";
    sbSpec.thickness = thickness;
    sbSpec.mainLength = vpH;
    sbSpec.event = p.ev.scroll;
    sbSpec.style = cfg.scrollbarStyle;
    sbSpec.registry = fRegistry;
    Widget vScroll = buildAttachedScrollbar(p.ui, p.root, sbTracker, sbSpec);

    p.root.update(WidgetUpdateScope.parentView);
    auto reg = ScrollableTextBoxRegistration()
      .withScrollArea(scrollArea)
      .withTextView(textView)
      .withFollowTail(fFollowTail)
      .withContextMenu(fContextMenu)
      .withScrollbar(vScroll)
      .withStyle(cfg)
      .withEvent(p.targetEvent)
      .withKeyboardScroll(fKeyboardScroll);
    if (auto stbv = findBuilderView!ScrollableTextBoxWidgetView(
        p.ui, fRegistry, scrollableTextBoxWidgetViewName
      )) {
      stbv.registerTextBoxWithHandles(p.root, handle, sbHandle, reg);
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
    applyFace(b, FaceSpec(
      cfg.viewportBg, cfg.viewportBorder,
      cfg.borderWidth, cfg.cornerRadius, reliefSunken
    ));
    return b.build();
  }

  Widget buildTextView(
    BuildParams p,
    Widget scrollArea,
    float wrapW,
    string initialText
  ) {
    auto view = new TextViewComponent();
    view.color = cfg.textColor;
    view.selectionBg = cfg.selectionBg;
    view.fontSize = cfg.fontSize;
    view.alignment = cfg.textAlign;
    view.pressTarget = p.root;
    view.setText(initialText);
    return WidgetBuilder.make(p.ui)
      .parent(scrollArea)
      .name(p.rootName ~ "TextView")
      .rect(RectF(0, 0, wrapW, 100.0f))
      .fixedWidth(wrapW)
      .autoHeight()
      .component(view)
      .build();
  }

  /// Returns the scroll keys of a text box.
  static KeyEvents makeScrollKeys(in ScrollableTextBoxEvents ev, bool active) {
    static KeyEvents.Binding bind(
      Keycode key, Scancode scancode, ushort mods, EventId event
    ) {
      return KeyEvents.Binding(KeyChord(key, scancode, mods), event, true);
    }

    auto keys = new KeyEvents();
    keys.bindings = [
      bind(Keycode.j, Scancode.j, Keymod.none, ev.lineDown),
      bind(Keycode.down, Scancode.down, Keymod.none, ev.lineDown),
      bind(Keycode.k, Scancode.k, Keymod.none, ev.lineUp),
      bind(Keycode.up, Scancode.up, Keymod.none, ev.lineUp),
      bind(Keycode.pagedown, Scancode.pagedown, Keymod.none, ev.pageDown),
      bind(Keycode.pageup, Scancode.pageup, Keymod.none, ev.pageUp),
      bind(Keycode.home, Scancode.home, Keymod.ctrl, ev.toTop),
      bind(Keycode.end, Scancode.end, Keymod.ctrl, ev.toBottom),
      bind(Keycode.a, Scancode.a, Keymod.ctrl, ev.selectAll),
      bind(Keycode.c, Scancode.c, Keymod.ctrl, ev.copy),
      bind(Keycode.insert, Scancode.insert, Keymod.ctrl, ev.copy),
    ];
    keys.capturesFocused = true;
    keys.worksUnfocused = true;
    keys.isActive = active;
    return keys;
  }

  ControlBase fBase = ControlBase.withDefaultName("scrollableTextBox");
  ModelHandleBinding!ScrollableTextBoxModel fModel;
  UiRegistry fRegistry;
  string fInitialText = "";
  EventChoice fEvent;
  bool fKeyboardScroll = true;
  bool fFollowTail = false;
  bool fContextMenu = true;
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
    stbv.ui = ui;
  }
  return ctrl;
}

/// Fluent builder for the shared Copy/Select all context menu of
/// `ScrollableTextBox` widgets, built on the shared popup menu layer.
struct ScrollableTextBoxMenuLayerBuilder {
  /// Sets the menu panel widget name (default `"textBoxMenu"`).
  ref ScrollableTextBoxMenuLayerBuilder name(string menuName) return {
    fName = menuName;
    return this;
  }

  /// Sets the popup menu visual style.
  ref ScrollableTextBoxMenuLayerBuilder style(
    in PopupMenuStyle menuStyle
  ) return {
    fStyle = menuStyle;
    return this;
  }

  /// Sets an optional `UiRegistry` override; null falls back to `ui`.
  ref ScrollableTextBoxMenuLayerBuilder registry(UiRegistry reg) return {
    fRegistry = reg;
    return this;
  }

  /// Builds the hidden menu on the shared popup menu layer
  /// `ui.getPopupMenuLayer()` (which must exist) and attaches it to
  /// `ScrollableTextBoxWidgetView`.
  PopupMenu build(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    const ev = ui.getEvents().set!ScrollableTextBoxEvents();
    PopupMenuBuilder b;
    PopupMenu menu = b
      .name(fName)
      .style(fStyle)
      .item("copy", "Copy", "Ctrl+C")
      .item("selectAll", "Select all", "Ctrl+A")
      .actionEvent(ev.menuAction)
      .closedEvent(ev.menuClosed)
      .build(ui);

    if (auto view = findBuilderView!ScrollableTextBoxWidgetView(
        ui, fRegistry, scrollableTextBoxWidgetViewName
      )) {
      view.attachMenu(menu);
    }
    return menu;
  }

private:
  PopupMenuStyle fStyle;
  string fName = "textBoxMenu";
  UiRegistry fRegistry;
}

private:

/// Right mouse button index in SDL / `MouseEvent`.
enum ubyte rightMouseButton = 3;
/// Index of Copy in the context menu.
enum size_t copyMenuIndex = 0;
/// Distance from the end still counting as showing it.
enum float bottomSlack = 2.0f;

final class ScrollableTextBoxEntry {
  ModelHandle!ScrollableTextBoxModel handle;
  ModelReader!ScrollableTextBoxModel reader;
  ModelHandle!ScrollbarModel scrollbarHandle;
  Widget scrollArea;
  Widget textView;
  Widget scrollbar;
  ScrollableTextBoxStyle style;
  bool followTail = false;
  bool contextMenuEnabled = true;
  EventId event;
  bool keyboardScrollEnabled = true;
  bool pendingScrollToBottom = false;
  /// `getScrollRequestsCount()` of the model when last synced.
  size_t appliedScrollRequests = 0;
  float lastContentHeight = 0.0f;
  float lastViewportHeight = 0.0f;
  bool viewDirty = false;

  this(
    ModelHandle!ScrollableTextBoxModel handle,
    ModelHandle!ScrollbarModel scrollbarHandle
  ) {
    this.handle = handle;
    this.reader = handle.reader();
    this.scrollbarHandle = scrollbarHandle;
  }

  void syncFromModel() {
    if (reader.changed()) {
      ScrollableTextBoxWidgetView.syncModelToWidgets(this);
    }
  }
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
    .build(ui, null, RectF(0, 0, 500, 300));

  assert(box !is null);
  assert(box.name == "helpBox");
  verifyAllNamed(box);
  assert(box.components.view !is null);
  assert(box.components.view.widgetViewName ==
    scrollableTextBoxWidgetViewName);

  Widget area = stbv.scrollArea(box);
  Widget label = stbv.textView(box);
  Widget sb = stbv.scrollbar(box);
  assert(area !is null && area.components.scrollableArea !is null);
  assert(label !is null && label.components.textView !is null);
  assert(label.components.textView.pressTarget is box);
  assert(label.components.textView.getText() == "Line 1\nLine 2");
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

  // Re-binding a new model updates TextLabel caption on view update().
  auto m2 = ScrollableTextBoxModel.withText("Updated content");
  stbv.bindModelWithModel(box, m2);
  stbv.update();
  assert(label.components.textView.getText() == "Updated content");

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
  import yguilib.uisystem : keyEventsSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget, VisibleWidgets;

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
    .build(ui, null, RectF(10, 20, 400, 200));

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

  auto keySys = keyEventsSystem(ui);
  WidgetSystemContext keyCtx;
  keyCtx.host = ui;
  keyCtx.visibleWidgets = [VisibleWidget(box, RectF(10, 20, 400, 200))];

  bool pressKey(Keycode kc, Scancode sc, ushort mod, bool rep) {
    ui.sentEvents = null;
    const bool consumed =
      keySys.handleEvent(keyDown(kc, sc, mod, rep), keyCtx).consumed;
    foreach (sent; ui.sentEvents) {
      ctrl.handleEvent(sent);
    }
    return consumed;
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
  // The key is consumed at the end of the box as well.
  assert(pressKey(Keycode.k, Scancode.k, 0, false));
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
  stbv.update();
  assert(area.components.scrollableArea.offset.y == 600.0f);

  auto ed2 = tracker.edit();
  ed2.requestScrollOffset(150.0f);
  tracker.commit(ed2);
  stbv.update();
  assert(area.components.scrollableArea.offset.y == 150.0f);

  auto ed3 = tracker.edit();
  ed3.requestScrollToTop();
  tracker.commit(ed3);
  stbv.update();
  assert(area.components.scrollableArea.offset.y == 0.0f);
}

unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.internal.input_system : InputSystem;
  import yguilib.uisystem : keyEventsSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget, VisibleWidgets;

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
    .build(ui, null, RectF(0, 0, 200, 150));
  Widget box2 = ScrollableTextBoxBuilder()
    .name("boxTwo")
    .text("B")
    .build(ui, null, RectF(220, 0, 200, 150));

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
    VisibleWidget(stbv.textView(box1), RectF(0, 0, 180, 500)),
    VisibleWidget(box2, RectF(220, 0, 200, 150)),
  ];

  // Click on box1 (via InputSystem -> view event) activates box1.
  pumpInput(AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 20.0f, 20.0f, 1, 0.0f, 0.0f, 1, true, 1)
  ), visBoxes);
  assert(stbv.getActiveWidget() is box1);
  assert(box1.components.keyEvents.isPreferred);
  assert(!box2.components.keyEvents.isPreferred);

  auto keySys = keyEventsSystem(ui);
  WidgetSystemContext keyCtx;
  keyCtx.host = ui;
  keyCtx.visibleWidgets = visBoxes;
  ui.sentEvents = null;
  assert(keySys.handleEvent(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, false)
  ), keyCtx).consumed);
  foreach (sent; ui.sentEvents) {
    ctrl.handleEvent(sent);
  }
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
    .build(ui, dialogLayer, RectF(100, 50, 200, 150));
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
    VisibleWidget(stbv.textView(dlgBox), RectF(100, 50, 180, 500)),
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
  assert(!box1.components.keyEvents.isPreferred);

  // A released box is forgotten.
  ui.releaseWidget(dlgBox);
  assert(stbv.getActiveWidget() is null);
}

// The keyboard scroll target follows focus (the focused box or the nearest
// box ancestor of the focused widget) before the clicked-box fallback.
unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.internal.input_system : InputSystem;
  import yguilib.widgets.input_comp : Focus;
  import yguilib.uisystem : keyEventsSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;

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
    .build(ui, null, RectF(0, 0, 200, 150));
  Widget box2 = ScrollableTextBoxBuilder()
    .name("boxTwo")
    .text("B")
    .build(ui, null, RectF(220, 0, 200, 150));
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

  auto keySys = keyEventsSystem(ui);
  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.visibleWidgets = [
    VisibleWidget(box1, RectF(0, 0, 200, 150)),
    VisibleWidget(box2, RectF(220, 0, 200, 150)),
  ];

  const AppEvent jDown = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, false)
  );

  /// Sends `j` to one pass and delivers the view event to the controller.
  bool pressJ(bool isCapture) {
    ui.sentEvents = null;
    const bool consumed = (isCapture
      ? keySys.handleCaptureEvent(jDown, ctx)
      : keySys.handleEvent(jDown, ctx)).consumed;
    foreach (sent; ui.sentEvents) {
      assert(ctrl.handleEvent(sent).consume);
    }
    return consumed;
  }

  // Capture pass: box1 is the clicked (active) box, but focused box2 scrolls
  // before any controller.
  stbv.activateWidget(box1);
  ui.focusWidget(box2);
  assert(ui.getFocusedWidget() is box2);
  assert(pressJ(true));
  assert(offsetOf(box2) == 24.0f && offsetOf(box1) == 0.0f);

  // A focused descendant resolves to its box.
  Widget label2 = stbv.textView(box2);
  label2.components.focus = new Focus();
  ui.focusWidget(label2);
  assert(ui.getFocusedWidget() is label2);
  assert(pressJ(true));
  assert(offsetOf(box2) == 48.0f && offsetOf(box1) == 0.0f);
  assert(!keySys.handleCaptureEvent(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.q, Scancode.q, 0, false)
  ), ctx).consumed);

  // Without focus the clicked box is used again; capture passes.
  ui.clearFocus();
  assert(!pressJ(true));
  assert(pressJ(false));
  assert(offsetOf(box1) == 24.0f && offsetOf(box2) == 48.0f);

  // A disabled focused box falls back as well.
  ui.focusWidget(box2);
  box2.inputEnabled = false;
  assert(!pressJ(true));
  assert(pressJ(false));
  assert(offsetOf(box1) == 48.0f && offsetOf(box2) == 48.0f);
}

// A box built without keyboard scrolling takes no keys.
unittest {
  import yguilib.uisystem : keyEventsSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.widgets.visible : VisibleWidget;

  auto ui = new RecordingUiSystem();
  auto ctrl = registerScrollableTextBox(ui);
  ui.pushController(ctrl);
  ScrollableTextBoxBuilder b;
  Widget box = b
    .keyboardScroll(false)
    .build(ui, null, RectF(0, 0, 200, 150));
  assert(!box.components.keyEvents.isActive);

  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.visibleWidgets = [VisibleWidget(box, box.rect)];
  const AppEvent jDown = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, false)
  );
  auto keySys = keyEventsSystem(ui);
  assert(!keySys.handleEvent(jDown, ctx).consumed);
  ui.focusWidget(box);
  assert(!keySys.handleCaptureEvent(jDown, ctx).consumed);
}

// Modal dialog scoping: scroll keys do not scroll a background
// ScrollableTextBox when a modal dialog is open, and do scroll a
// ScrollableTextBox inside the open dialog.
unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.input_comp : Focus;
  import yguilib.uisystem : keyEventsSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;

  auto ui = new RecordingUiSystem();
  const tbEv = ui.getEvents().set!ScrollableTextBoxEvents();
  ui.pushController(registerScrollbars(ui));
  auto ctrl = registerScrollableTextBox(ui);
  ui.pushController(ctrl);
  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );
  auto keySys = keyEventsSystem(ui);

  Widget root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 500, 300))
    .build();
  Widget bgBox = ScrollableTextBoxBuilder()
    .name("bgBox")
    .text("Background")
    .build(ui, root, RectF(0, 0, 200, 150));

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
    .build(ui, dialogLayer, RectF(100, 50, 200, 150));
  seedBox(dlgBox);
  ctx.visibleWidgets ~= VisibleWidget(dlgBox, RectF(100, 50, 200, 150));

  /// Sends `j` and delivers the view event to the controller.
  void pressJ() {
    ui.sentEvents = null;
    assert(keySys.handleEvent(jDown, ctx).consumed);
    foreach (sent; ui.sentEvents) {
      ctrl.handleEvent(sent);
    }
  }

  pressJ();
  assert(offsetOf(dlgBox) == 24.0f);
  assert(offsetOf(bgBox) == 0.0f);

  // Closing the modal dialog restores scroll keys to bgBox.
  dialogLayer.visible = false;
  pressJ();
  assert(offsetOf(bgBox) == 24.0f);
}

// Keyboard scrolling (`j`/`k`) moves the vertical scrollbar thumb once the
// controllers run their `update()` + `updateView()` steps.
unittest {
  import yguilib.controls.scrollbars : registerScrollbars, ScrollbarEvents,
    ScrollbarWidgetView, scrollbarWidgetViewName;
  import yguilib.widgets.test_fixture : RecordingUiSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : keyEventsSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;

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
  auto keySys = keyEventsSystem(ui);

  Widget box = ScrollableTextBoxBuilder()
    .name("syncBox")
    .text("Line 1\nLine 2\nLine 3")
    .build(ui, null, RectF(0, 0, 200, 150));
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
  sbv.update();
  const float initialThumbY = thumb.rect.y;

  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.visibleWidgets = [VisibleWidget(box, RectF(0, 0, 200, 150))];

  // Runs the view sync steps.
  void runUpdateStep() {
    stbv.update();
    sbv.update();
  }

  const AppEvent jDown = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.j, Scancode.j, 0, false)
  );
  void press(in AppEvent ev) {
    ui.sentEvents = null;
    assert(keySys.handleEvent(ev, ctx).consumed);
    foreach (sent; ui.sentEvents) {
      ctrl.handleEvent(sent);
    }
  }

  press(jDown);
  runUpdateStep();
  const float scrolledDownThumbY = thumb.rect.y;
  assert(scrolledDownThumbY > initialThumbY);

  const AppEvent kDown = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.k, Scancode.k, 0, false)
  );
  press(kDown);
  runUpdateStep();
  assert(thumb.rect.y < scrolledDownThumbY);
}

// ScrollableTextBoxBuilder default Size and fluent sizing overrides
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  ScrollableTextBoxBuilder defB;
  Widget defW = defB.build(ui, null, RectF(0, 0, 320, 180));
  assert(defW.components.size !is null);
  assert(defW.components.size.width == Dimension(320.0f, SizingMode.fixed));
  assert(defW.components.size.height == Dimension(180.0f, SizingMode.fixed));

  ScrollableTextBoxBuilder fillB;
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

// Ctrl+A selects all, Ctrl+C copies the source text without wrap breaks, and
// a followed box stays at the end while text is appended.
unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.test_fixture : RecordingUiSystem;

  auto ui = new RecordingUiSystem();
  const tbEv = ui.getEvents().set!ScrollableTextBoxEvents();
  auto ctrl = registerScrollableTextBox(ui);
  ui.pushController(ctrl);
  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );
  auto tracker = ModelTracker!ScrollableTextBoxModel(
    ScrollableTextBoxModel.withText("one two\nthree")
  );
  Widget box = ScrollableTextBoxBuilder()
    .modelTracker(tracker)
    .followTail(true)
    .build(ui, null, RectF(0, 0, 400, 200));

  void send(EventId id) {
    ctrl.handleEvent(
      ViewAppEventBuilder(id).widget(box).viewWidget(box).build()
    );
  }

  ui.setClipboardText("kept");
  send(tbEv.copy);
  assert(ui.getClipboardText() == "kept");
  send(tbEv.selectAll);
  send(tbEv.copy);
  assert(ui.getClipboardText() == "one two\nthree");

  auto area = stbv.scrollArea(box).components.scrollableArea;
  void layout(float contentH, float offsetY) {
    area.offset.y = offsetY;
    ctrl.handleEvent(
      ViewAppEventBuilder(tbEv.areaChanged)
        .widget(stbv.scrollArea(box))
        .viewWidget(box)
        .payload(ScrollableArea.AppEventViewValue.pack(
          PointF(360, contentH), PointF(360, 200), PointF(0, offsetY)
        ))
        .build()
    );
  }

  void append(string more) {
    auto edit = tracker.edit();
    edit.text ~= more;
    tracker.commit(edit);
    stbv.update();
  }

  // At the end: the next layout follows the appended text.
  layout(500, 300);
  append("\nfour");
  layout(520, 300);
  assert(area.offset.y == 320.0f);
  // The selection survives appending.
  assert(stbv.selectedText(box) == "one two\nthree");

  // Scrolled away: the position stays.
  layout(520, 100);
  append("\nfive");
  layout(540, 100);
  assert(area.offset.y == 100.0f);

  // At the end again, a scroll request that comes with new text wins.
  layout(540, 340);
  auto edit = tracker.edit();
  edit.text ~= "\nsix";
  edit.requestScrollToTop();
  tracker.commit(edit);
  stbv.update();
  layout(560, area.offset.y);
  assert(area.offset.y == 0.0f);
}

// The view only reads the model for a scroll request; the layout report then
// brings the new offset into the text box and scrollbar models.
unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  const tbEv = ui.getEvents().set!ScrollableTextBoxEvents();
  auto ctrl = registerScrollableTextBox(ui);
  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );
  auto tracker = ModelTracker!ScrollableTextBoxModel(
    ScrollableTextBoxModel.withText("text")
  );
  Widget box = ScrollableTextBoxBuilder()
    .modelTracker(tracker)
    .build(ui, null, RectF(0, 0, 400, 200));
  auto area = stbv.scrollArea(box).components.scrollableArea;
  void reportLayout() {
    ctrl.handleEvent(
      ViewAppEventBuilder(tbEv.areaChanged)
        .widget(stbv.scrollArea(box))
        .viewWidget(box)
        .payload(ScrollableArea.AppEventViewValue.pack(
          PointF(360, 500), PointF(360, 200), area.offset
        ))
        .build()
    );
  }
  reportLayout();

  auto edit = tracker.edit();
  edit.requestScrollOffset(120.0f);
  tracker.commit(edit);
  const requested = tracker.getModel().getModelVersion();
  stbv.update();
  assert(area.offset.y == 120.0f);
  assert(tracker.getModel().getModelVersion() == requested);

  reportLayout();
  assert(tracker.getModel().scrollOffsetY == 120.0f);
  assert(stbv.entries[box].scrollbarHandle.get().value == 120);

  // The request is applied once: a later change keeps the user's position.
  area.offset.y = 40.0f;
  reportLayout();
  stbv.update();
  assert(area.offset.y == 40.0f);
}

// The right-click menu enables Copy by the selection and copies it.
unittest {
  import yguilib.controls.ui_layers : createPopupMenuLayer;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;

  auto ui = makeHeadlessUiSystem();
  const tbEv = ui.getEvents().set!ScrollableTextBoxEvents();
  auto ctrl = registerScrollableTextBox(ui);
  ui.pushController(ctrl);
  Widget root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 640, 480))
    .build();
  createPopupMenuLayer(ui, root);
  PopupMenu menu = ScrollableTextBoxMenuLayerBuilder().build(ui);
  Widget box = ScrollableTextBoxBuilder()
    .text("copy me")
    .build(ui, root, RectF(0, 0, 400, 200));

  void rightPress() {
    ui.sendAppEvent(ViewAppEventBuilder(tbEv.mouseDown)
      .widget(box)
      .viewWidget(box)
      .payload(MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(5, 5, 3, true, 0, 0, 5, 5)
      ))
      .build());
    runQueuedEvents(ui);
  }

  void choose(size_t index) {
    ui.sendAppEvent(ViewAppEventBuilder(tbEv.menuAction)
      .widget(menu.getRootWidget())
      .viewWidget(menu.getRootWidget())
      .payload(MenuItem(index))
      .build());
    runQueuedEvents(ui);
  }

  rightPress();
  assert(menu.isOpen());
  assert(!menu.getItemEnabled(0));
  menu.close();

  rightPress();
  choose(1);
  menu.close();
  rightPress();
  assert(menu.getItemEnabled(0));
  choose(0);
  assert(ui.getClipboardText() == "copy me");
  menu.close();
}
