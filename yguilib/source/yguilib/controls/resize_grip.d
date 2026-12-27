/**
 * resize_grip.d - Draggable bottom-right corner handle that resizes its
 * target widget (typically a modal dialog card): `ResizeGripBuilder`,
 * `ResizeGripWidgetView`, and `ResizeGripWidgetViewController`.
 *
 * The grip is anchored to the bottom-right corner of its parent (out-of-flow
 * of any parent `FlexContainer`), drawn as a 3-stripe diagonal vector icon
 * with hover/press colour feedback (`StateLook`) and an OS diagonal resize
 * cursor (`SystemCursor.nwseResize`). Dragging captures the mouse
 * (`CursorCapture.capture`), multiplies deltas by 2 on axes where the target's
 * parent centers it so the grip stays 1:1 under the pointer, clamps to
 * min/max and parent bounds, and emits `ResizeGripEvents.resized`.
 */
module yguilib.controls.resize_grip;

import std.algorithm.comparison : clamp, max, min;
import yguilib.controller : HandleResult;
import yguilib.controls.internal.common : EventChoice, orDefault,
  registerWidgetViewPair;
import yguilib.controls.internal.composite_view : ensureViewWidgetRegistered,
  findBuilderView, findEntry, findOwningView;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId;
import yguilib.events.payload : ViewEventDef;
import yguilib.render.render_types : RectF;
import yguilib.style : DialogStyle, IconStyle, ResizeGripStyle;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.icon_comp : IconComponent, VectorIcon;
import yguilib.widgets.input_comp : CursorCapture, HoverState, MouseEvent,
  PressState;
import yguilib.widgets.layout_comp : AlignItems, Anchor, Dimension,
  FlexDirection, Insets, JustifyContent, Size, SizingMode;
import yguilib.widgets.state_look_comp : StateLook;
import yguilib.widgets.widget : isEffectivelyVisible, ViewArguments,
  ViewComponent, Widget, WidgetUpdateScope;
import yguilib.widgets.widget_sync : assignIfChanged;
import yguilib.widgets.widget_view : passViewEvent, WidgetViewBase,
  WidgetViewControllerBase;
import yguilib.window : SystemCursor;

/// Registered name of `ResizeGripWidgetView` in `UiRegistry`.
enum resizeGripWidgetViewName = "ResizeGripWidgetView";

/// Diagonal 3-stripe corner grip icon in a 24x24 viewBox.
enum resizeGripIcon = VectorIcon(
  "", "M19 7L7 19M19 13L13 19M19 18L18 19"
);

/// Payload of `ResizeGripEvents.resized`: the target's new size.
struct ResizeGripSize {
  float width = 0.0f;
  float height = 0.0f;
}

/// Event set of `ResizeGrip` (prefix `"yguilib.resizegrip"`), registered by
/// `registerControlEvents`.
struct ResizeGripEvents {
  /// Internal: mouse events on the grip widget.
  EventId mouseDown;
  EventId mouseDrag; /// ditto
  EventId mouseUp; /// ditto
  EventId mouseEnter; /// ditto
  EventId mouseLeave; /// ditto
  /// Declared event: the target was resized, sent from the grip widget.
  ViewEventDef!ResizeGripSize resized;
}

/// WidgetView holding the bound resize grips.
final class ResizeGripWidgetView : WidgetViewBase {
  override void unregisterViewWidget(Widget viewWidget) {
    entries.remove(viewWidget);
    super.unregisterViewWidget(viewWidget);
  }

  /// True if `w` (allowed to be null) is a bound resize grip.
  bool isBound(Widget w) {
    return findEntry(entries, w) !is null;
  }

package(yguilib):
  ResizeGripEntry[Widget] entries;

  void bindGrip(Widget grip, ResizeGripEntry entry) {
    ensureViewWidgetRegistered(this, grip);
    entries[grip] = entry;
  }
}

/// Handles drag resizing, OS cursor updates, and window-resize clamping for
/// all bound `ResizeGrip` controls.
final class ResizeGripWidgetViewController : WidgetViewControllerBase {
  @disable this();

  this(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    super(ui);
    fEvents = ui.getEvents().set!ResizeGripEvents();
    if (auto store = ui.getModelStore()) {
      auto slot = ui.getWindowMetrics().getSlotId();
      if (!slot.isNull) {
        store.watchController(slot, this);
      }
    }
  }

  override void onModelsChanged() {
    pruneStaleState();
    clampAllToParentBounds();
  }

  override HandleResult handleEvent(AppEvent ev) {
    pruneStaleState();
    if (ev.getKind() == AppEvent.Kind.windowResized) {
      clampAllToParentBounds();
      return super.handleEvent(ev);
    }
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }
    const EventId id = ev.getView().id;
    if (!isOwnEvent(id)) {
      return super.handleEvent(ev);
    }
    ResizeGripEntry e = entryOf(ev.getView().widget);
    if (e is null || e.target.getReleased()) {
      return super.handleEvent(ev);
    }
    handleGripEvent(e, id, ev);
    return HandleResult.consumed();
  }

private:
  const ResizeGripEvents fEvents;
  ResizeGripEntry fHovered;
  ResizeGripEntry fDragging;
  bool fCursorActive = false;

  bool isOwnEvent(EventId id) const nothrow @safe @nogc {
    return id == fEvents.mouseDown || id == fEvents.mouseDrag ||
      id == fEvents.mouseUp || id == fEvents.mouseEnter ||
      id == fEvents.mouseLeave;
  }

  ResizeGripEntry entryOf(Widget w) {
    auto view = findOwningView!ResizeGripWidgetView(views, w);
    if (view !is null && view.isBound(w)) {
      return findEntry(view.entries, w);
    }
    return null;
  }

  void handleGripEvent(ResizeGripEntry e, EventId id, in AppEvent ev) {
    if (id == fEvents.mouseEnter) {
      fHovered = e;
      syncCursor();
      return;
    }
    if (id == fEvents.mouseLeave) {
      if (fHovered is e) {
        fHovered = null;
      }
      syncCursor();
      return;
    }
    const auto val = ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
    if (id == fEvents.mouseDown) {
      if (val.buttons != 1) {
        return;
      }
      startDrag(e, val);
    } else if (id == fEvents.mouseDrag) {
      if (fDragging is e) {
        continueDrag(e, val);
      }
    } else if (id == fEvents.mouseUp) {
      if (fDragging is e) {
        fDragging = null;
        syncCursor();
      }
    }
  }

  void startDrag(ResizeGripEntry e, in MouseEvent.AppEventViewValue val) {
    e.startWindowX = val.windowX;
    e.startWindowY = val.windowY;
    e.startWidth = e.target.rect.width;
    e.startHeight = e.target.rect.height;
    if (e.minFromInitial && !e.hasLatchedMin &&
        e.startWidth > 1.0f && e.startHeight > 1.0f) {
      e.latchedMinWidth = e.startWidth;
      e.latchedMinHeight = e.startHeight;
      e.hasLatchedMin = true;
    }
    fDragging = e;
    syncCursor();
  }

  static void applyStretchHeight(ResizeGripEntry e) {
    if (e.hasStretchedHeight) {
      return;
    }
    e.hasStretchedHeight = true;
    foreach (w; e.stretchHeightWidgets) {
      if (w is null || w.getReleased()) {
        continue;
      }
      if (w.components.size is null) {
        w.components.size = new Size();
      }
      w.components.size.height = Dimension(1.0f, SizingMode.fraction);
      if (w.components.size.minHeight <= 0.0f) {
        w.components.size.minHeight = 1.0f;
      }
      w.update(WidgetUpdateScope.layout);
    }
  }

  void continueDrag(ResizeGripEntry e, in MouseEvent.AppEventViewValue val) {
    const float dx = val.windowX - e.startWindowX;
    const float dy = val.windowY - e.startWindowY;
    const float sx = axisScale(e.target, true);
    const float sy = axisScale(e.target, false);
    const float rawW = e.startWidth + sx * dx;
    const float rawH = e.startHeight + sy * dy;
    applyTargetSize(e, rawW, rawH);
  }

  void applyTargetSize(ResizeGripEntry e, float rawW, float rawH) {
    const SizeBounds bounds = resolveBounds(e);
    const float newW = clamp(rawW, bounds.minW, bounds.maxW);
    const float newH = clamp(rawH, bounds.minH, bounds.maxH);

    if (e.target.components.size is null) {
      e.target.components.size = new Size();
    }
    Size sz = e.target.components.size;
    const bool wChanged = assignIfChanged(
      sz.width, Dimension(newW, SizingMode.fixed)
    );
    const bool hChanged = assignIfChanged(
      sz.height, Dimension(newH, SizingMode.fixed)
    );
    e.hasUserResized = true;
    applyStretchHeight(e);
    if (wChanged || hChanged) {
      e.target.update(WidgetUpdateScope.layout);
      passViewEvent(
        getUiSystem(),
        e.grip,
        ViewAppEventBuilder(fEvents.resized.id)
          .widget(e.grip)
          .viewWidget(e.grip)
          .payload(ResizeGripSize(newW, newH))
          .build()
      );
    }
  }

  void clampAllToParentBounds() {
    foreach (v; views) {
      auto view = cast(ResizeGripWidgetView) v;
      if (view is null) {
        continue;
      }
      foreach (e; view.entries) {
        if (!e.hasUserResized || e.target.getReleased() ||
            e.target.components.size is null) {
          continue;
        }
        const Size sz = e.target.components.size;
        if (sz.width.mode != SizingMode.fixed ||
            sz.height.mode != SizingMode.fixed) {
          continue;
        }
        applyTargetSize(e, sz.width.value, sz.height.value);
      }
    }
  }

  void pruneStaleState() {
    if (fDragging !is null && isInactive(fDragging)) {
      fDragging = null;
    }
    if (fHovered !is null && isInactive(fHovered)) {
      fHovered = null;
    }
    syncCursor();
  }

  static bool isInactive(const ResizeGripEntry e) {
    return e.grip.getReleased() || e.target.getReleased() ||
      !isEffectivelyVisible(e.grip);
  }

  void syncCursor() {
    const bool wantResize = fDragging !is null || fHovered !is null;
    if (wantResize) {
      getUiSystem().setSystemCursor(SystemCursor.nwseResize);
      fCursorActive = true;
    } else if (fCursorActive) {
      getUiSystem().setSystemCursor(SystemCursor.default_);
      fCursorActive = false;
    }
  }
}

/// Registers the resize grip view and controller in `ui` and returns the
/// controller; the caller pushes it (`UiSystem.pushController`).
ResizeGripWidgetViewController registerResizeGrip(UiSystem ui) {
  return registerWidgetViewPair!(
    ResizeGripWidgetView,
    ResizeGripWidgetViewController
  )(ui);
}

/// Fluent builder of a bottom-right corner resize grip. `registerResizeGrip`
/// (or `registerStandardControls`) must have been called.
struct ResizeGripBuilder {
  /// Sets the grip widget name (default `<targetName>ResizeGrip` or
  /// `"resizeGrip"`).
  ref ResizeGripBuilder name(string gripName) return {
    fName = gripName;
    return this;
  }

  /// Sets the widget resized by dragging (default: the `parent` passed to
  /// `build`).
  ref ResizeGripBuilder target(Widget targetWidget) return {
    fTarget = targetWidget;
    return this;
  }

  /// Sets the visual style of the grip.
  ref ResizeGripBuilder style(in ResizeGripStyle s) return {
    fStyle = s;
    return this;
  }

  /// Sets minimum width and height constraints (0 leaves an axis to the
  /// target's `Size` or default floor).
  ref ResizeGripBuilder minSize(float minW, float minH) return {
    fMinWidth = minW;
    fMinHeight = minH;
    return this;
  }

  /// Sets maximum width and height constraints (`float.infinity` leaves an
  /// axis to the target's `Size` and parent bounds).
  ref ResizeGripBuilder maxSize(float maxW, float maxH) return {
    fMaxWidth = maxW;
    fMaxHeight = maxH;
    return this;
  }

  /// When true, latches the target's initial laid-out size on first drag as
  /// its minimum size (useful for `autoSize` dialogs).
  ref ResizeGripBuilder minFromInitialSize(bool on) return {
    fMinFromInitial = on;
    return this;
  }

  /// Registers a child widget whose height switches to `fraction(1.0)` on
  /// first drag, so an initially `autoSize` dialog stretches its body when
  /// resized taller. May be called multiple times.
  ref ResizeGripBuilder stretchHeightOnResize(Widget w) return {
    assert(w !is null, "w must not be null");
    fStretchHeightWidgets ~= w;
    return this;
  }

  /// Sets the view event sent when the target is resized (default
  /// `ResizeGripEvents.resized`); null suppresses it.
  ref ResizeGripBuilder event(EventId id) return {
    fEvent.setId(id);
    return this;
  }

  /**
   * Builds the anchored grip under `parent` (normally a dialog card).
   * Call after adding the card's regular children so the grip stays on top
   * in z-order.
   */
  Widget build(UiSystem ui, Widget parent) {
    assert(ui !is null, "ui must not be null");
    assert(parent !is null, "parent must not be null");
    auto view = findBuilderView!ResizeGripWidgetView(
      ui, null, resizeGripWidgetViewName
    );
    assert(view !is null, "call registerResizeGrip first");

    Widget resizeTarget = fTarget !is null ? fTarget : parent;
    const events = ui.getEvents().set!ResizeGripEvents();
    const string fallbackName = resizeTarget.name.length > 0
      ? resizeTarget.name ~ "ResizeGrip" : "resizeGrip";
    const string gripName = orDefault(fName, fallbackName);

    const Insets pad = parent.components.size !is null
      ? parent.components.size.padding : Insets.init;
    auto anchor = new Anchor()
      .withRight(-(pad.right - fStyle.cornerInset))
      .withBottom(-(pad.bottom - fStyle.cornerInset));

    auto state = new StateLook();
    state.style = fStyle.stateLookStyle();

    auto icon = new IconComponent();
    icon.style = IconStyle(fStyle.iconSize, fStyle.iconStrokeWidth);
    icon.setIcon(resizeGripIcon);

    Widget grip = WidgetBuilder.make(ui)
      .parent(parent)
      .name(gripName)
      .rect(RectF(0, 0, fStyle.size, fStyle.size))
      .fixedSize(fStyle.size, fStyle.size)
      .component(anchor)
      .text("")
      .textColor(fStyle.color)
      .component(icon)
      .component(new HoverState())
      .component(new PressState())
      .component(state)
      .handleInput(true)
      .onMouseDown(events.mouseDown)
      .onMouseDrag(events.mouseDrag, CursorCapture.capture)
      .onMouseUp(events.mouseUp)
      .onMouseEnter(events.mouseEnter)
      .onMouseLeave(events.mouseLeave)
      .build();

    grip.components.view = new ViewComponent();
    grip.components.view.widgetViewName = resizeGripWidgetViewName;
    grip.components.view.declaredEvents ~= events.resized.id;
    grip.components.viewArgs = new ViewArguments();
    grip.components.viewArgs.events.set(
      events.resized.id, fEvent.resolve(ui.getEvents(), events.resized.id)
    );
    state.reset(grip);
    grip.update(WidgetUpdateScope.parentView);

    auto entry = new ResizeGripEntry(grip, resizeTarget);
    entry.minWidth = fMinWidth;
    entry.minHeight = fMinHeight;
    entry.maxWidth = fMaxWidth;
    entry.maxHeight = fMaxHeight;
    entry.minFromInitial = fMinFromInitial;
    entry.stretchHeightWidgets = fStretchHeightWidgets.dup;
    view.bindGrip(grip, entry);
    return grip;
  }

private:
  string fName;
  Widget fTarget;
  ResizeGripStyle fStyle;
  float fMinWidth = 0.0f;
  float fMinHeight = 0.0f;
  float fMaxWidth = float.infinity;
  float fMaxHeight = float.infinity;
  bool fMinFromInitial = false;
  Widget[] fStretchHeightWidgets;
  EventChoice fEvent;
}

private:

/// State of one bound resize grip.
final class ResizeGripEntry {
  @disable this();

  this(Widget grip, Widget target) {
    assert(grip !is null, "grip must not be null");
    assert(target !is null, "target must not be null");
    this.grip = grip;
    this.target = target;
  }

  Widget grip;
  Widget target;
  float minWidth = 0.0f;
  float minHeight = 0.0f;
  float maxWidth = float.infinity;
  float maxHeight = float.infinity;
  bool minFromInitial = false;
  bool hasLatchedMin = false;
  float latchedMinWidth = 0.0f;
  float latchedMinHeight = 0.0f;
  bool hasUserResized = false;
  bool hasStretchedHeight = false;
  Widget[] stretchHeightWidgets;

  float startWindowX = 0.0f;
  float startWindowY = 0.0f;
  float startWidth = 0.0f;
  float startHeight = 0.0f;
}

struct SizeBounds {
  float minW;
  float maxW;
  float minH;
  float maxH;
}

/// Returns 2.0 when `target`'s parent centers it on the axis, else 1.0.
float axisScale(const Widget target, bool isHorizontal) {
  const Widget parent = target.getParent();
  if (parent is null || parent.components.flexContainer is null) {
    return 1.0f;
  }
  const flex = parent.components.flexContainer;
  const bool centered = isHorizontal
    ? (flex.direction == FlexDirection.row
        ? flex.justify == JustifyContent.center
        : flex.alignItems == AlignItems.center)
    : (flex.direction == FlexDirection.column
        ? flex.justify == JustifyContent.center
        : flex.alignItems == AlignItems.center);
  return centered ? 2.0f : 1.0f;
}

/// Computes effective min/max resize bounds for `e.target`.
SizeBounds resolveBounds(const ResizeGripEntry e) {
  const DialogStyle dlg = DialogStyle.init;
  const Size sz = e.target.components.size;
  const float szMinW = sz !is null ? sz.minWidth : 0.0f;
  const float szMinH = sz !is null ? sz.minHeight : 0.0f;
  const float szMaxW = sz !is null ? sz.maxWidth : float.infinity;
  const float szMaxH = sz !is null ? sz.maxHeight : float.infinity;
  const float latW = e.hasLatchedMin ? e.latchedMinWidth : 0.0f;
  const float latH = e.hasLatchedMin ? e.latchedMinHeight : 0.0f;

  float minW = max(e.minWidth, szMinW, latW);
  if (minW <= 0.0f) {
    minW = dlg.minResizeWidth;
  }
  float minH = max(e.minHeight, szMinH, latH);
  if (minH <= 0.0f) {
    minH = dlg.minResizeHeight;
  }

  float maxW = min(e.maxWidth, szMaxW);
  float maxH = min(e.maxHeight, szMaxH);

  const Widget parent = e.target.getParent();
  if (parent !is null && parent.rect.width > 1.0f &&
      parent.rect.height > 1.0f) {
    const RectF area = parent.getContentArea();
    const Insets m = sz !is null ? sz.margin : Insets.init;
    const float marginH = (m.left > 0.0f || m.right > 0.0f)
      ? (m.left + m.right) : 2.0f * dlg.resizeMargin;
    const float marginV = (m.top > 0.0f || m.bottom > 0.0f)
      ? (m.top + m.bottom) : 2.0f * dlg.resizeMargin;
    maxW = min(maxW, max(1.0f, area.width - marginH));
    maxH = min(maxH, max(1.0f, area.height - marginV));
  }

  minW = min(minW, maxW);
  minH = min(minH, maxH);
  return SizeBounds(minW, maxW, minH, maxH);
}

////// TESTS /////

version (unittest) {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  private final class ResizeGripFixture {
    UiSystemImpl ui;
    ResizeGripWidgetViewController ctrl;
    ResizeGripEvents events;
    Widget root;

    this(bool centered) {
      ui = new UiSystemImpl(null);
      ctrl = registerResizeGrip(ui);
      events = ui.getEvents().set!ResizeGripEvents();
      auto rb = WidgetBuilder.make(ui)
        .name("root")
        .rect(RectF(0, 0, 1000, 800));
      if (centered) {
        rb.flexColumn()
          .justify(JustifyContent.center)
          .alignItems(AlignItems.center);
      }
      root = rb.build();
      ui.takeQueuedForTest();
    }

    void sendMouse(
      Widget grip, EventId id, float winX, float winY, ubyte buttons
    ) {
      const val = MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(0, 0, buttons, true, 0, 0, winX, winY)
      );
      ctrl.handleEvent(
        ViewAppEventBuilder(id).widget(grip).payload(val).build()
      );
    }
  }
}

// Centered card: 2x delta, min/max clamping, cursor transitions, and event.
unittest {
  auto f = new ResizeGripFixture(true);
  Widget card = WidgetBuilder.make(f.ui)
    .parent(f.root)
    .name("card")
    .rect(RectF(300, 250, 400, 300))
    .fixedSize(400, 300)
    .paddingAll(16.0f)
    .build();

  ResizeGripBuilder gb;
  Widget grip = gb.minSize(300, 200).maxSize(700, 500).build(f.ui, card);
  assert(grip.name == "cardResizeGrip");
  assert(grip.components.mouseEvent.cursorCapture == CursorCapture.capture);
  assert(grip.components.icon.getIcon() == resizeGripIcon);
  const float expectedOffset = -(16.0f - ResizeGripStyle.init.cornerInset);
  assert(grip.components.anchor.right.get == expectedOffset);
  assert(grip.components.anchor.bottom.get == expectedOffset);

  // Hover switches OS cursor to nwseResize; leave restores default.
  assert(f.ui.getSystemCursor() == SystemCursor.default_);
  f.sendMouse(grip, f.events.mouseEnter, 695, 545, 0);
  assert(f.ui.getSystemCursor() == SystemCursor.nwseResize);
  f.sendMouse(grip, f.events.mouseLeave, 710, 545, 0);
  assert(f.ui.getSystemCursor() == SystemCursor.default_);

  // Dragging +50, +40 on a centered card adds +100, +80.
  f.sendMouse(grip, f.events.mouseEnter, 695, 545, 0);
  f.sendMouse(grip, f.events.mouseDown, 695, 545, 1);
  f.sendMouse(grip, f.events.mouseDrag, 745, 585, 1);
  assert(card.components.size.width.value == 500.0f);
  assert(card.components.size.height.value == 380.0f);

  auto evs = f.ui.takeQueuedForTest();
  assert(evs.length == 1);
  assert(f.events.resized.matches(evs[0]));
  const ResizeGripSize sz = f.events.resized.payload(evs[0]);
  assert(sz.width == 500.0f && sz.height == 380.0f);

  // Drag past max clamps to 700 x 500; drag past min clamps to 300 x 200.
  f.sendMouse(grip, f.events.mouseDrag, 995, 845, 1);
  assert(card.components.size.width.value == 700.0f);
  assert(card.components.size.height.value == 500.0f);
  f.sendMouse(grip, f.events.mouseDrag, 495, 345, 1);
  assert(card.components.size.width.value == 300.0f);
  assert(card.components.size.height.value == 200.0f);

  // Mouse leaves while still dragging: cursor stays nwseResize until mouseUp.
  f.sendMouse(grip, f.events.mouseLeave, 495, 345, 1);
  assert(f.ui.getSystemCursor() == SystemCursor.nwseResize);
  f.sendMouse(grip, f.events.mouseUp, 495, 345, 1);
  assert(f.ui.getSystemCursor() == SystemCursor.default_);
}

// Non-centered panel uses 1x delta; minFromInitialSize latches first size;
// windowResized clamps oversized targets to parent bounds.
unittest {
  auto f = new ResizeGripFixture(false);
  Widget panel = WidgetBuilder.make(f.ui)
    .parent(f.root)
    .name("panel")
    .rect(RectF(20, 20, 350, 250))
    .autoSize()
    .build();

  ResizeGripBuilder gb;
  Widget grip = gb.minFromInitialSize(true).build(f.ui, panel);

  f.sendMouse(grip, f.events.mouseDown, 365, 265, 1);
  // Shrinking below initial 350x250 is clamped.
  f.sendMouse(grip, f.events.mouseDrag, 300, 200, 1);
  assert(panel.components.size.width.mode == SizingMode.fixed);
  assert(panel.components.size.width.value == 350.0f);
  assert(panel.components.size.height.value == 250.0f);

  // Growing +100, +80 uses 1x delta.
  f.sendMouse(grip, f.events.mouseDrag, 465, 345, 1);
  assert(panel.components.size.width.value == 450.0f);
  assert(panel.components.size.height.value == 330.0f);

  // Grow near parent edge, then shrink window: windowResized clamps it.
  f.sendMouse(grip, f.events.mouseDrag, 900, 700, 1);
  f.sendMouse(grip, f.events.mouseUp, 900, 700, 1);
  assert(panel.components.size.width.value == 885.0f);
  assert(panel.components.size.height.value == 685.0f);

  f.root.rect = RectF(0, 0, 600, 400);
  const res = f.ctrl.handleEvent(
    AppEvent.windowEvent(
      AppEvent.Kind.windowResized, AppEvent.WindowData(1, 600, 400)
    )
  );
  assert(!res.consume);
  const float margin = 2.0f * DialogStyle.init.resizeMargin;
  assert(panel.components.size.width.value == 600.0f - margin);
  assert(panel.components.size.height.value == 400.0f - margin);
}

// Auto-sized card with stretchHeightOnResize must not collapse on mouseDown
// before any drag motion, and must stretch its body once dragged.
unittest {
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.internal.layout_system : LayoutSystem;
  import yguilib.widgets.system : WidgetSystemContext;

  auto f = new ResizeGripFixture(false);
  Widget card = WidgetBuilder.make(f.ui)
    .parent(f.root)
    .name("card")
    .rect(RectF(0, 0, 300, 100))
    .autoSize()
    .flexColumn()
    .gap(10.0f)
    .alignItems(AlignItems.stretch)
    .build();
  WidgetBuilder.make(f.ui)
    .parent(card)
    .name("header")
    .rect(RectF(0, 0, 300, 30))
    .fixedSize(300, 30)
    .build();
  Widget body = WidgetBuilder.make(f.ui)
    .parent(card)
    .name("body")
    .rect(RectF(0, 0, 300, 200))
    .autoSize()
    .flexColumn()
    .build();
  WidgetBuilder.make(f.ui)
    .parent(body)
    .name("content")
    .rect(RectF(0, 0, 300, 200))
    .fixedSize(300, 200)
    .build();

  ResizeGripBuilder gb;
  Widget grip = gb.minFromInitialSize(true)
    .stretchHeightOnResize(body)
    .build(f.ui, card);

  auto ls = new LayoutSystem();
  auto collector = new VisibleWidgetsCollector();
  void doLayout() {
    WidgetSystemContext ctx;
    ctx.root = f.root;
    ctx.unclippedWidgets = collector.collectVisibleWithViewport(
      f.root, 1000, 800, true
    );
    ls.layout(ctx);
  }

  doLayout();
  assert(card.rect.height == 240.0f);
  assert(body.rect.height == 200.0f);

  // Grabbing the grip without moving must not collapse the auto-sized card.
  f.sendMouse(grip, f.events.mouseDown, 295, 235, 1);
  doLayout();
  assert(card.rect.height == 240.0f);
  assert(body.rect.height == 200.0f);
  assert(body.components.size.height.mode == SizingMode.auto_);

  // Releasing without dragging keeps the card intact.
  f.sendMouse(grip, f.events.mouseUp, 295, 235, 1);
  doLayout();
  assert(card.rect.height == 240.0f);
  assert(body.rect.height == 200.0f);

  // Dragging switches the card to fixed size and stretches the body together.
  f.sendMouse(grip, f.events.mouseDown, 295, 235, 1);
  f.sendMouse(grip, f.events.mouseDrag, 295, 315, 1);
  doLayout();
  assert(card.components.size.height.mode == SizingMode.fixed);
  assert(card.rect.height == 320.0f);
  assert(body.components.size.height.mode == SizingMode.fraction);
  assert(body.rect.height == 280.0f);
}
