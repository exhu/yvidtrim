module yguilib.widgets.internal.input_system;

package(yguilib):

import yguilib.internal.allochelpers : ReusableArray;
import yguilib.clibs.sdl3 : yguilib_sdl3_capture_mouse,
  yguilib_sdl3_set_relative_mouse_mode, yguilib_sdl3_warp_mouse_in_window;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId, nullEventId;
import yguilib.render.render_types : PointF, RectF;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget;
import yguilib.widgets.input_comp : CursorCapture, MouseEvent;
import yguilib.widgets.internal.press_action_system : PressActionSystem,
  PressSource;
import yguilib.widgets.internal.press_support : HoverMark,
  hoverStateFromWidget, PressMark, pressStateFromWidget;
import yguilib.widgets.system : SystemEventResult, SystemPhase,
  WidgetSystem, WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidget, VisibleWidgets;
import yguilib.widgets.widget_view : passViewEvent;
import yguilib.window : Window;

enum maxMouseButtons = 8;

struct HoverEntry {
  Widget widget;
  RectF absRect;
}

// TODO support multiple windows
final class InputSystem : WidgetSystem {
  this(WidgetSystemHost host) {
    assert(host !is null);
    this.host = host;
  }

  /// Reports primary button presses to `system`; without it, `PressAction`
  /// has no effect here.
  void setPressActions(PressActionSystem system) {
    assert(system !is null, "system must not be null");
    fPressActions = system;
  }

  override int getPriority() const nothrow @safe {
    return inputSystemPriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.event | SystemPhase.preLayout | SystemPhase.postLayout;
  }

  override void onRegister(WidgetSystemHost newHost) {
    if (newHost !is null) {
      super.onRegister(newHost);
    }
  }

  override void onUnregister() {
    clearInputState();
    super.onUnregister();
  }

  override void onWindowClosed(Window window) {
    clearInputState();
    fWindow = null;
  }

  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    fWindow = ctx.window;
    const bool updateView = handleEventAndUpdateView(
      event,
      ctx.visibleWidgets
    );
    return SystemEventResult(false, updateView);
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    leaveIfPersistentCaptureInactive();
    dropStalePressMark();
  }

  override void postLayout(ref WidgetSystemContext ctx) {
    leaveIfPersistentCaptureInactive();
    syncCursorCapture();
    refreshHover(ctx.visibleWidgets);
  }

  override void onWidgetReleased(Widget w) {
    if (w is null) {
      return;
    }
    if (fPersistentCapture is w) {
      fPersistentCapture = null;
    }
    hoveredWidgets.compact((const ref HoverEntry e) => e.widget !is w);
    hoverScratch.compact((const ref HoverEntry e) => e.widget !is w);
    foreach (ref pw; pressedWidgets) {
      if (pw is w) {
        pw = null;
      }
    }
    dropStalePressMark();
    if (fHoverMark.isAt(w.components.hoverState)) {
      fHoverMark.moveTo(null, host);
    }
    syncCursorCapture();
  }

  /// Engages persistent relative mouse capture for `w` (must not be null).
  void setPersistentCapture(Widget w) {
    assert(w !is null);
    fPersistentCapture = w;
    fPersistentWindowId = lastWindowId;
    fPersistentOrigin = hasLastMousePos ? lastMousePos : lastPressPos;
    // The release goes to the captured widget only.
    endPrimaryPress(pressedWidgets[1], false);
    fPressMark.moveTo(null, host);
    syncCursorCapture();
  }

  /// Disengages persistent relative mouse capture (no-op if not active).
  void clearPersistentCapture() {
    if (fPersistentCapture is null) {
      return;
    }
    fPersistentCapture = null;
    pressedWidgets[] = null;
    syncCursorCapture();
  }

  /// Returns true if cursor capture is currently active on the window
  /// (for both `CursorCapture.capture` and `CursorCapture.lock`).
  bool isCursorCaptured() const nothrow @safe {
    return hasCursorCapture;
  }

  /// Returns true if the cursor is currently locked (hidden, relative mouse
  /// mode) by a pressed widget with `CursorCapture.lock`.
  bool isCursorLocked() const nothrow @safe {
    return hasCursorLock;
  }

  /// Handles incoming input events.
  /// Returns true if the view needs updating (e.g. when focus changes).
  bool handleEventAndUpdateView(in AppEvent event, VisibleWidgets widgets) {
    if (event.getKind() == AppEvent.Kind.windowMouseLeave) {
      handleWindowMouseLeave(widgets);
      return false;
    }
    if (event.getKind() == AppEvent.Kind.windowMouseEnter) {
      return false;
    }
    if (!event.isKeyboardEvent() && !event.isMouseEvent())
      return false;
    // TODO call to focus system
    if (event.isMouseEvent()) {
      if (event.getKind() == AppEvent.Kind.mouseMotion ||
          event.getKind() == AppEvent.Kind.mouseButtonDown ||
          event.getKind() == AppEvent.Kind.mouseButtonUp) {
        lastWindowId = event.getMouse().windowId;
      }
      if (event.getKind() == AppEvent.Kind.mouseMotion) {
        handleMouseMotion(event, widgets);
        syncPressMark(event, widgets);
        return false;
      }
      if (event.getKind() == AppEvent.Kind.mouseButtonDown ||
          event.getKind() == AppEvent.Kind.mouseButtonUp) {
        handleMouseButton(event, widgets);
        syncPressMark(event, widgets);
        return false;
      }
      if (event.getKind() == AppEvent.Kind.mouseWheel) {
        handleMouseWheel(event, widgets);
        return false;
      }
      if (event.getKind() == AppEvent.Kind.pinch) {
        handlePinch(event, widgets);
        return false;
      }
    }
    return false;
  }

  /// Re-evaluates hover states after tree layout or geometry changes.
  /// Dispatches mouseEnter and mouseLeave events when hover targets shift
  /// without triggering mouseMove.
  void refreshHover(VisibleWidgets widgets) {
    if (hasCursorLock || !hasLastMousePos)
      return;
    updateHoverState(lastMousePos, widgets, false);
  }

private:
  /// Marks the `PressState` of the widget pressed by the primary button while
  /// the pointer of mouse event `event` is over it.
  void syncPressMark(in AppEvent event, VisibleWidgets widgets) {
    Widget target = fPersistentCapture is null ? pressedWidgets[1] : null;
    auto state = pressStateFromWidget(target);
    if (state !is null) {
      const PointF p = hasCursorLock
        ? lockOrigin : PointF(event.getMouse().x, event.getMouse().y);
      if (!isPressable(target) || !isTopmostHit(widgets, target, p)) {
        state = null;
      }
    }
    fPressMark.moveTo(state, host);
  }

  /// Clears the press mark if the pressed widget can no longer be pressed.
  void dropStalePressMark() {
    if (fPressMark.isActive() && !isPressable(pressedWidgets[1])) {
      fPressMark.moveTo(null, host);
    }
  }

  /// `w` is allowed to be null (returns false).
  static bool isPressable(const Widget w) {
    return w !is null && !w.getReleased() && isEffectivelyEnabled(w) &&
      isEffectivelyVisible(w);
  }

  /// A press or a release of a mouse button.
  struct ButtonInput {
    ubyte button;
    /// Clicks in a row, see `MouseEvent.AppEventViewValue.clicks`.
    ubyte clicks;
    PointF pos;
  }

  void handleMouseButton(in AppEvent event, VisibleWidgets widgets) {
    const mouse = event.getMouse();
    const input = ButtonInput(
      mouse.button, mouse.clicks, PointF(mouse.x, mouse.y)
    );

    if (fPersistentCapture !is null) {
      dispatchPersistentMouseButton(event.getKind(), input, widgets);
      return;
    }
    if (event.getKind() == AppEvent.Kind.mouseButtonDown) {
      handleMouseDown(input, widgets);
    } else if (event.getKind() == AppEvent.Kind.mouseButtonUp) {
      handleMouseUp(input, widgets);
    }
  }

  void handleMouseDown(in ButtonInput input, VisibleWidgets widgets) {
    if (hasCursorLock)
      return;
    const PointF p = input.pos;
    const ubyte btn = input.button;
    foreach_reverse (ref VisibleWidget vw; widgets) {
      if (!vw.containsPoint(p))
        continue;

      Widget w = vw.widget;
      // Widgets without `handleInput` are transparent to the pointer.
      if (!w.handleInput)
        continue;

      if (btn == 1 && isEffectivelyEnabled(w) &&
          w.components.viewportCapture !is null &&
          w.components.viewportCapture.captureOnClick &&
          host !is null) {
        lastPressPos = p;
        host.enterCapturedMode(w);
        return;
      }

      // The first hittable widget is the target and always blocks; a
      // disabled one (or one without press handling) swallows the press.
      if (hasPressHandling(w) && isEffectivelyEnabled(w)) {
        if (btn < maxMouseButtons) {
          pressedWidgets[btn] = w;
          lastPressPos = p;
          syncCursorCapture();
        }

        if (w.components.mouseEvent !is null &&
            !w.components.mouseEvent.mouseDown.isNull) {
          const float lx = p.x - vw.absRect.x;
          const float ly = p.y - vw.absRect.y;
          auto val = MouseEvent.AppEventViewValue.pack(
            MouseEvent.PackParams(
              lx, ly, btn, true, 0.0f, 0.0f, p.x, p.y, input.clicks
            )
          );
          sendMouseEvent(w, w.components.mouseEvent.mouseDown, val);
        }
        if (btn == 1 && fPressActions !is null) {
          fPressActions.beginPress(w, PressSource.mouse);
        }
      }
      return;
    }
  }

  static bool hasPressHandling(const Widget w) {
    return w.components.mouseEvent !is null ||
      w.components.pressAction !is null;
  }

  /// Reports the end of a primary button press of `w` (null = no press).
  void endPrimaryPress(Widget w, bool activated) {
    if (w !is null && fPressActions !is null) {
      fPressActions.endPress(w, PressSource.mouse, activated);
    }
  }

  void handleMouseUp(in ButtonInput input, VisibleWidgets widgets) {
    const ubyte btn = input.button;
    if (btn >= maxMouseButtons || pressedWidgets[btn] is null)
      return;

    // While locked the reported pointer position is meaningless; the cursor
    // is restored to the press point, so report mouseUp there.
    const PointF p = hasCursorLock ? lockOrigin : input.pos;
    Widget target = pressedWidgets[btn];
    pressedWidgets[btn] = null;
    syncCursorCapture();

    if (!isPressable(target)) {
      if (btn == 1) {
        endPrimaryPress(target, false);
      }
      return;
    }
    const bool isClick = btn == 1 && isTopmostHit(widgets, target, p);
    sendMouseUp(
      target, ButtonInput(btn, input.clicks, p), isClick, widgets
    );
    if (btn == 1) {
      endPrimaryPress(target, isClick);
    }
  }

  /// Sends `mouseUp` and, if `isClick`, `click` of `target`.
  void sendMouseUp(
    Widget target,
    in ButtonInput input,
    bool isClick,
    VisibleWidgets widgets
  ) {
    MouseEvent me = target.components.mouseEvent;
    if (me is null || (me.mouseUp.isNull && me.click.isNull))
      return;

    const PointF p = input.pos;
    const WidgetHitInfo hit = resolveWidgetRectAndHit(widgets, target, p);

    const float lx = p.x - hit.targetRect.x;
    const float ly = p.y - hit.targetRect.y;
    auto val = MouseEvent.AppEventViewValue.pack(
      MouseEvent.PackParams(
        lx, ly, input.button, hit.inside, 0.0f, 0.0f, p.x, p.y, input.clicks
      )
    );
    sendMouseEvent(target, me.mouseUp, val);
    if (isClick) {
      sendMouseEvent(target, me.click, val);
    }
  }

  /// A wheel step or a pinch: where it points and what it carries.
  struct Gesture {
    bool isPinch;
    PointF pos;
    PointF rel;
    float scale = 1.0f;
  }

  void handleMouseWheel(in AppEvent event, VisibleWidgets widgets) {
    const wheel = event.getWheel();
    dispatchGesture(
      Gesture(
        false, PointF(wheel.mouseX, wheel.mouseY), PointF(wheel.x, wheel.y)
      ),
      widgets
    );
  }

  void handlePinch(in AppEvent event, VisibleWidgets widgets) {
    const pinch = event.getPinch();
    // A touchpad pinch happens where the pointer is.
    if (!pinch.hasPosition && !hasLastMousePos) {
      return;
    }
    const PointF pos =
      pinch.hasPosition ? PointF(pinch.x, pinch.y) : lastMousePos;
    dispatchGesture(
      Gesture(true, pos, PointF(pinch.dx, pinch.dy), pinch.scale), widgets
    );
  }

  static EventId gestureEventOf(Widget w, in Gesture g) {
    MouseEvent me = w.components.mouseEvent;
    if (me is null) {
      return EventId.init;
    }
    return g.isPinch ? me.pinch : me.mouseWheel;
  }

  void sendGesture(
    Widget target, PointF p, bool inside, PointF targetPos, in Gesture g
  ) {
    auto val = MouseEvent.AppEventViewValue.pack(
      MouseEvent.PackParams(
        p.x - targetPos.x, p.y - targetPos.y, 0, inside, g.rel.x, g.rel.y,
          p.x, p.y
      )
    );
    val.pinchScale = g.scale;
    sendMouseEvent(target, gestureEventOf(target, g), val);
  }

  void dispatchGesture(in Gesture g, VisibleWidgets widgets) {
    if (fPersistentCapture !is null) {
      dispatchPersistentGesture(g, widgets);
      return;
    }
    if (hasCursorLock)
      return;
    const p = g.pos;
    foreach_reverse (ref VisibleWidget vw; widgets) {
      if (!vw.containsPoint(p))
        continue;

      Widget w = vw.widget;
      if (!w.handleInput)
        continue;

      // First hittable widget blocks anything behind it (e.g. dialogLayer);
      // bubble up `parent` to find the nearest enabled handler.
      Widget cur = w;
      while (cur !is null) {
        if (isEffectivelyEnabled(cur) && !cur.getReleased() &&
            !gestureEventOf(cur, g).isNull) {
          const WidgetHitInfo hit = resolveWidgetRectAndHit(widgets, cur, p);
          sendGesture(
            cur, p, hit.inside,
            PointF(hit.targetRect.x, hit.targetRect.y), g
          );
          return;
        }
        cur = cur.getParent();
      }
      return;
    }
  }

  // NOTE: possible future optimizations (not needed at current widget counts):
  // - skip hit testing when cursor position and the widgets slice
  //   (ptr, length) are unchanged since the last motion event;
  // - build a uniform-grid spatial index in collectVisible for O(1)
  //   hit-test candidates when thousands of widgets are visible.
  void handleMouseMotion(in AppEvent event, VisibleWidgets widgets) {
    const rel = PointF(event.getMouse().xrel, event.getMouse().yrel);
    if (fPersistentCapture !is null) {
      dispatchPersistentMouseMotion(rel, widgets);
      return;
    }
    if (hasCursorLock) {
      // Locked: position stays at the press point, only deltas matter;
      // hover state is frozen. Each motion event is dispatched on its own.
      dispatchMouseDrag(lockOrigin, rel, widgets);
      return;
    }
    const p = PointF(event.getMouse().x, event.getMouse().y);
    lastMousePos = p;
    hasLastMousePos = true;
    updateHoverState(p, widgets, true);
    dispatchMouseDrag(p, rel, widgets);
  }

  void dispatchMouseDrag(
    PointF p,
    PointF rel,
    VisibleWidgets widgets
  ) {
    bool hasStale = false;
    foreach (size_t i, ref Widget target; pressedWidgets) {
      if (target is null) {
        continue;
      }
      if (target.getReleased() || !isEffectivelyEnabled(target) ||
          !isEffectivelyVisible(target)) {
        target = null;
        hasStale = true;
        continue;
      }
      auto me = target.components.mouseEvent;
      if (me is null || me.mouseDrag.isNull) {
        continue;
      }

      const WidgetHitInfo hit = resolveWidgetRectAndHit(widgets, target, p);

      const float lx = p.x - hit.targetRect.x;
      const float ly = p.y - hit.targetRect.y;
      auto val = MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(
          lx, ly, cast(ubyte) i, hit.inside, rel.x, rel.y, p.x, p.y
        )
      );
      sendMouseEvent(target, me.mouseDrag, val);
    }
    // Drop a lock (or capture) held by a widget that became inactive.
    if (hasStale && hasCursorCapture) {
      syncCursorCapture();
    }
  }

  struct WidgetHitInfo {
    RectF targetRect;
    bool inside;
  }

  static WidgetHitInfo resolveWidgetRectAndHit(
    VisibleWidgets widgets,
    Widget target,
    PointF p
  ) {
    const idx = findVisibleWidgetIndex(widgets, target);
    if (idx >= 0) {
      return WidgetHitInfo(
        widgets[idx].absRect, widgets[idx].containsPoint(p)
      );
    }
    const RectF targetRect = computeWidgetAbsRect(target);
    return WidgetHitInfo(targetRect, targetRect.contains(p));
  }

  bool isPersistentCaptureActive() const {
    return fPersistentCapture !is null &&
      !fPersistentCapture.getReleased() &&
      isEffectivelyEnabled(fPersistentCapture) &&
      isEffectivelyVisible(fPersistentCapture);
  }

  void leaveIfPersistentCaptureInactive() {
    if (fPersistentCapture !is null && !isPersistentCaptureActive()) {
      if (host !is null) {
        host.leaveCapturedMode();
      } else {
        clearPersistentCapture();
      }
    }
  }

  void dispatchPersistentMouseMotion(PointF rel, VisibleWidgets widgets) {
    if (!isPersistentCaptureActive()) {
      return;
    }
    auto me = fPersistentCapture.components.mouseEvent;
    if (me is null || me.mouseMove.isNull) {
      return;
    }
    const PointF p = fPersistentOrigin;
    const WidgetHitInfo hit = resolveWidgetRectAndHit(
      widgets, fPersistentCapture, p
    );
    const float lx = p.x - hit.targetRect.x;
    const float ly = p.y - hit.targetRect.y;
    auto val = MouseEvent.AppEventViewValue.pack(
      MouseEvent.PackParams(lx, ly, 0, true, rel.x, rel.y, p.x, p.y)
    );
    sendMouseEvent(fPersistentCapture, me.mouseMove, val);
  }

  void dispatchPersistentMouseButton(
    AppEvent.Kind kind,
    in ButtonInput input,
    VisibleWidgets widgets
  ) {
    if (!isPersistentCaptureActive()) {
      return;
    }
    auto me = fPersistentCapture.components.mouseEvent;
    if (me is null) {
      return;
    }
    const EventId evId = kind == AppEvent.Kind.mouseButtonDown
      ? me.mouseDown
      : me.mouseUp;
    if (evId.isNull) {
      return;
    }
    const PointF p = fPersistentOrigin;
    const WidgetHitInfo hit = resolveWidgetRectAndHit(
      widgets, fPersistentCapture, p
    );
    const float lx = p.x - hit.targetRect.x;
    const float ly = p.y - hit.targetRect.y;
    auto val = MouseEvent.AppEventViewValue.pack(
      MouseEvent.PackParams(
        lx, ly, input.button, true, 0.0f, 0.0f, p.x, p.y, input.clicks
      )
    );
    sendMouseEvent(fPersistentCapture, evId, val);
  }

  void dispatchPersistentGesture(in Gesture g, VisibleWidgets widgets) {
    if (!isPersistentCaptureActive() ||
        gestureEventOf(fPersistentCapture, g).isNull) {
      return;
    }
    const PointF p = fPersistentOrigin;
    const WidgetHitInfo hit = resolveWidgetRectAndHit(
      widgets, fPersistentCapture, p
    );
    sendGesture(
      fPersistentCapture, p, true,
      PointF(hit.targetRect.x, hit.targetRect.y), g
    );
  }

  // Applies the strongest CursorCapture mode wanted by active pressed
  // widgets or persistent viewport capture. SDL return values are ignored
  // (they fail in headless tests).
  void syncCursorCapture() {
    CursorCapture wanted = fPersistentCapture !is null
      ? CursorCapture.lock
      : CursorCapture.none;
    foreach (ref pw; pressedWidgets) {
      if (pw is null) {
        continue;
      }
      if (pw.getReleased() || !isEffectivelyEnabled(pw) ||
          !isEffectivelyVisible(pw)) {
        pw = null;
        continue;
      }
      if (pw.components.mouseEvent !is null &&
          pw.components.mouseEvent.cursorCapture > wanted) {
        wanted = pw.components.mouseEvent.cursorCapture;
      }
    }
    const bool shouldCapture = wanted >= CursorCapture.capture;
    const bool shouldLock = wanted >= CursorCapture.lock;
    if (shouldCapture != hasCursorCapture) {
      hasCursorCapture = shouldCapture;
      yguilib_sdl3_capture_mouse(shouldCapture ? 1 : 0);
    }
    if (shouldLock && !hasCursorLock) {
      hasCursorLock = true;
      lockWindowId = fPersistentCapture !is null
        ? fPersistentWindowId
        : lastWindowId;
      lockOrigin = fPersistentCapture !is null
        ? fPersistentOrigin
        : lastPressPos;
      yguilib_sdl3_set_relative_mouse_mode(lockWindowId, 1);
    } else if (!shouldLock && hasCursorLock) {
      hasCursorLock = false;
      yguilib_sdl3_set_relative_mouse_mode(lockWindowId, 0);
      const float k = fWindow !is null ? fWindow.getPointsPerUnit() : 1.0f;
      yguilib_sdl3_warp_mouse_in_window(
        lockWindowId, lockOrigin.x * k, lockOrigin.y * k
      );
      lastMousePos = lockOrigin;
    }
  }

  void handleWindowMouseLeave(VisibleWidgets widgets) {
    hasLastMousePos = false;
    // Stops a repeat: the release may never arrive. The widget stays pressed,
    // so returning and releasing over it is still a click.
    endPrimaryPress(pressedWidgets[1], false);
    fPressMark.moveTo(null, host);
    updateHoverState(lastMousePos, widgets, false);
  }

  // NOTE: when cursor leaves the window (windowMouseLeave), hasLastMousePos
  // is cleared and updateHoverState sends mouseLeave to all hovered widgets.
  // NOTE: a widget disabled while hovered does not receive mouseLeave;
  // its controller should clear hover visuals upon disabling.
  void updateHoverState(PointF p, VisibleWidgets widgets, bool sendMove) {
    collectHovered(widgets, p);
    notifyDepartedWidgets(p);
    notifyEnteredAndMovedWidgets(p, sendMove);
    hoveredWidgets.swapWith(hoverScratch);
    syncHoverMark(widgets, p);
  }

  /// Marks the `HoverState` of the topmost input widget at `p`.
  void syncHoverMark(VisibleWidgets widgets, PointF p) {
    const topIdx = hasLastMousePos ? findHoverTargetIndex(widgets, p) : -1;
    Widget target = topIdx >= 0 ? widgets[topIdx].widget : null;
    if (target !is null && !isEffectivelyEnabled(target)) {
      target = null;
    }
    fHoverMark.moveTo(hoverStateFromWidget(target), host);
  }

  void collectHovered(VisibleWidgets widgets, PointF p) {
    hoverScratch.clear();

    if (!hasLastMousePos)
      return;

    const topIdx = findHoverTargetIndex(widgets, p);
    if (topIdx < 0)
      return;

    Widget want = widgets[topIdx].widget;
    foreach_reverse (i; 0 .. topIdx + 1) {
      if (widgets[i].widget !is want)
        continue;
      if (want.handleInput && widgets[i].containsPoint(p)) {
        if (isEffectivelyEnabled(want) && want.components.mouseEvent !is null) {
          hoverScratch.push(HoverEntry(want, widgets[i].absRect));
        }
      }
      want = want.getParent();
      if (want is null)
        break;
    }
  }

  void notifyDepartedWidgets(PointF p) {
    foreach (ref entry; hoveredWidgets[]) {
      if (!containsWidget(hoverScratch[], entry.widget)) {
        if (isEffectivelyEnabled(entry.widget) && !entry.widget.getReleased() &&
            entry.widget.components.mouseEvent !is null &&
            !entry.widget.components.mouseEvent.mouseLeave.isNull) {
          const float lx = p.x - entry.absRect.x;
          const float ly = p.y - entry.absRect.y;
          auto val = MouseEvent.AppEventViewValue.pack(
            MouseEvent.PackParams(lx, ly, 0, false, 0.0f, 0.0f, p.x, p.y)
          );
          sendMouseEvent(
            entry.widget, entry.widget.components.mouseEvent.mouseLeave, val
          );
        }
      }
    }
  }

  void notifyEnteredAndMovedWidgets(PointF p, bool sendMove) {
    foreach (ref entry; hoverScratch[]) {
      if (entry.widget.components.mouseEvent is null)
        continue;

      const wasHovered = containsWidget(hoveredWidgets[], entry.widget);
      const float lx = p.x - entry.absRect.x;
      const float ly = p.y - entry.absRect.y;
      auto val = MouseEvent.AppEventViewValue.pack(
        MouseEvent.PackParams(lx, ly, 0, true, 0.0f, 0.0f, p.x, p.y)
      );

      if (!wasHovered &&
          !entry.widget.components.mouseEvent.mouseEnter.isNull) {
        sendMouseEvent(
          entry.widget, entry.widget.components.mouseEvent.mouseEnter, val
        );
      }
      if (sendMove &&
          !entry.widget.components.mouseEvent.mouseMove.isNull) {
        sendMouseEvent(
          entry.widget, entry.widget.components.mouseEvent.mouseMove, val
        );
      }
    }
  }

  void sendMouseEvent(
    Widget w,
    EventId eventId,
    in MouseEvent.AppEventViewValue val
  ) {
    if (eventId.isNull || host is null)
      return;
    auto ev = ViewAppEventBuilder(eventId)
      .widget(w)
      .payload(val)
      .build();
    passViewEvent(host, w, ev);
  }

  void clearInputState() {
    fPersistentCapture = null;
    hoveredWidgets.clear();
    hoverScratch.clear();
    endPrimaryPress(pressedWidgets[1], false);
    pressedWidgets[] = null;
    hasLastMousePos = false;
    fPressMark.moveTo(null, host);
    fHoverMark.moveTo(null, host);
    syncCursorCapture();
  }

  Widget fPersistentCapture;
  PointF fPersistentOrigin;
  uint fPersistentWindowId = 0;
  ReusableArray!HoverEntry hoveredWidgets;
  ReusableArray!HoverEntry hoverScratch;
  Widget[maxMouseButtons] pressedWidgets;
  PressMark!"byMouse" fPressMark;
  HoverMark fHoverMark;
  /// Null until `setPressActions`.
  PressActionSystem fPressActions;
  bool hasCursorCapture = false;
  bool hasCursorLock = false;
  uint lockWindowId = 0;
  PointF lockOrigin;
  PointF lastPressPos;
  uint lastWindowId = 0;
  /// Window of the last event; null before one, or in headless use.
  Window fWindow;
  PointF lastMousePos;
  bool hasLastMousePos = false;
}

private:

bool containsWidget(in HoverEntry[] list, Widget w) {
  foreach (ref entry; list) {
    if (entry.widget is w)
      return true;
  }
  return false;
}

ptrdiff_t findVisibleWidgetIndex(VisibleWidgets widgets, Widget w) {
  foreach (idx, ref VisibleWidget vw; widgets) {
    if (vw.widget is w)
      return idx;
  }
  return -1;
}

/// True if `w` is the topmost hittable widget at `p`.
bool isTopmostHit(VisibleWidgets widgets, const Widget w, PointF p) {
  const idx = findHoverTargetIndex(widgets, p);
  return idx >= 0 && widgets[idx].widget is w;
}

ptrdiff_t findHoverTargetIndex(VisibleWidgets widgets, PointF p) {
  foreach_reverse (idx, ref VisibleWidget vw; widgets) {
    if (!vw.containsPoint(p))
      continue;
    if (vw.widget.handleInput)
      return idx;
  }
  return -1;
}

RectF computeWidgetAbsRect(Widget w) {
  if (w is null)
    return RectF(0, 0, 0, 0);
  float x = 0.0f;
  float y = 0.0f;
  for (Widget cur = w; cur !is null; cur = cur.getParent()) {
    x += cur.rect.x;
    y += cur.rect.y;
  }
  return RectF(x, y, w.rect.width, w.rect.height);
}

version (unittest) {
  import yguilib.widgets.widget : ViewComponent, WidgetUpdateScope;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost, WidgetFixture;
}

// Tests 1-3: Direct passthrough, single view renaming, and event suppression.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto rootNoView = fix.makeRootWithRect(RectF(0, 0, 200, 200));
  auto childNoView = fix.makeChildWithRect(rootNoView, RectF(0, 0, 50, 50));
  auto ev1 = ViewAppEventBuilder(testUi.evId("rawClick"))
    .widget(childNoView)
    .build();
  passViewEvent(testUi, childNoView, ev1);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("rawClick"));
  assert(testUi.sentEvents[0].getView().widget is childNoView);
  assert(testUi.sentEvents[0].getView().viewWidget is null);

  testUi.sentEvents = null;
  auto rootView = fix.makeRootWithRect(RectF(0, 0, 200, 200));
  rootView.components.view = new ViewComponent;
  rootView.components.view.renameIds.set(
    testUi.evId("btnClick"),
    testUi.evId("playVideo")
  );
  auto childBtn = fix.makeChildWithRect(rootView, RectF(0, 0, 50, 50));
  auto ev2 = ViewAppEventBuilder(testUi.evId("btnClick"))
    .widget(childBtn)
    .build();
  passViewEvent(testUi, childBtn, ev2);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("playVideo"));
  assert(testUi.sentEvents[0].getView().widget is childBtn);
  assert(testUi.sentEvents[0].getView().viewWidget is rootView);

  testUi.sentEvents = null;
  rootView.components.view.renameIds.set(
    testUi.evId("suppressMe"), nullEventId
  );
  auto ev3 = ViewAppEventBuilder(testUi.evId("suppressMe"))
    .widget(childBtn)
    .build();
  passViewEvent(testUi, childBtn, ev3);
  assert(testUi.sentEvents.length == 0);
}

// Tests 4-6: Nested views chaining, unmapped passthrough, and self view.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto outerView = fix.makeRootWithRect(RectF(0, 0, 400, 400));
  outerView.components.view = new ViewComponent;
  outerView.components.view.renameIds.set(
    testUi.evId("itemSelected"),
    testUi.evId("orderUpdated")
  );

  auto innerView = fix.makeChildWithRect(outerView, RectF(0, 0, 200, 200));
  innerView.components.view = new ViewComponent;
  innerView.components.view.renameIds.set(
    testUi.evId("click"),
    testUi.evId("itemSelected")
  );

  auto nestedBtn = fix.makeChildWithRect(innerView, RectF(0, 0, 50, 50));
  auto ev4 = ViewAppEventBuilder(testUi.evId("click"))
    .widget(nestedBtn)
    .build();
  passViewEvent(testUi, nestedBtn, ev4);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("orderUpdated"));
  assert(testUi.sentEvents[0].getView().viewWidget is outerView);

  testUi.sentEvents = null;
  auto ev5 = ViewAppEventBuilder(testUi.evId("unmappedInInner"))
    .widget(nestedBtn)
    .build();
  outerView.components.view.renameIds.set(
    testUi.evId("unmappedInInner"),
    testUi.evId("handledByOuter")
  );
  passViewEvent(testUi, nestedBtn, ev5);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("handledByOuter"));

  testUi.sentEvents = null;
  auto selfView = fix.makeRootWithRect(RectF(0, 0, 100, 100));
  selfView.components.view = new ViewComponent;
  selfView.components.view.renameIds.set(
    testUi.evId("panelClick"),
    testUi.evId("openPanel")
  );
  auto ev6 = ViewAppEventBuilder(testUi.evId("panelClick"))
    .widget(selfView)
    .build();
  passViewEvent(testUi, selfView, ev6);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("openPanel"));
}

// Tests 7-8: Mouse down and up with local coords and inputEnabled check.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto btnWidget = fix.makeRootWithRect(RectF(10, 10, 100, 50));
  btnWidget.handleInput = true;
  btnWidget.components.mouseEvent = new MouseEvent;
  btnWidget.components.mouseEvent.mouseDown = testUi.evId("btnDown");
  btnWidget.components.mouseEvent.mouseUp = testUi.evId("btnUp");

  VisibleWidgets visBtn = [
    VisibleWidget(btnWidget, RectF(10, 10, 100, 50), false, RectF.init)
  ];

  auto downEv = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 20.0f, 30.0f, 0, 0, 0, 1, true, 1)
  );
  inputSys.handleEventAndUpdateView(downEv, visBtn);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("btnDown"));
  auto downVal =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(downVal.buttons == 1);
  assert(downVal.localX == 10.0f);
  assert(downVal.localY == 20.0f);
  assert(downVal.inside);

  testUi.sentEvents = null;
  auto upEv = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonUp,
    AppEvent.MouseData(1, 25.0f, 35.0f, 0, 0, 0, 1, false, 1)
  );
  inputSys.handleEventAndUpdateView(upEv, visBtn);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("btnUp"));
  auto upVal =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(upVal.buttons == 1);
  assert(upVal.localX == 15.0f);
  assert(upVal.localY == 25.0f);
  assert(upVal.inside);

  testUi.sentEvents = null;
  btnWidget.inputEnabled = false;
  inputSys.handleEventAndUpdateView(downEv, visBtn);
  inputSys.handleEventAndUpdateView(upEv, visBtn);
  assert(testUi.sentEvents.length == 0);
}

// Tests 9-10: Mouse enter, move, leave, and inputEnabled gating on hover.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto hoverWidget = fix.makeRootWithRect(RectF(50, 50, 100, 100));
  hoverWidget.handleInput = true;
  hoverWidget.components.mouseEvent = new MouseEvent;
  hoverWidget.components.mouseEvent.mouseEnter = testUi.evId("hoverEnter");
  hoverWidget.components.mouseEvent.mouseMove = testUi.evId("hoverMove");
  hoverWidget.components.mouseEvent.mouseLeave = testUi.evId("hoverLeave");

  VisibleWidgets visHover = [
    VisibleWidget(hoverWidget, RectF(50, 50, 100, 100), false, RectF.init)
  ];

  auto motionIn = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 60.0f, 70.0f, 0, 0, 0, 0, false, 0)
  );
  inputSys.handleEventAndUpdateView(motionIn, visHover);
  assert(testUi.sentEvents.length == 2);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("hoverEnter"));
  assert(testUi.sentEvents[1].getView().id == testUi.evId("hoverMove"));
  auto enterVal =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(enterVal.localX == 10.0f);
  assert(enterVal.localY == 20.0f);

  testUi.sentEvents = null;
  auto motionInside = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 80.0f, 90.0f, 0, 0, 0, 0, false, 0)
  );
  inputSys.handleEventAndUpdateView(motionInside, visHover);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("hoverMove"));

  testUi.sentEvents = null;
  auto motionOut = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 200.0f, 200.0f, 0, 0, 0, 0, false, 0)
  );
  inputSys.handleEventAndUpdateView(motionOut, visHover);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("hoverLeave"));

  // Disabled hover widget does NOT handle mouse motion
  testUi.sentEvents = null;
  hoverWidget.inputEnabled = false;
  inputSys.handleEventAndUpdateView(motionIn, visHover);
  inputSys.handleEventAndUpdateView(motionOut, visHover);
  assert(testUi.sentEvents.length == 0);
}

// A double click: `clicks` of mouseDown, mouseUp and click; 0 for a motion.
unittest {
  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto row = fix.makeRootWithRect(RectF(0, 0, 100, 50));
  row.handleInput = true;
  auto me = new MouseEvent;
  me.mouseDown = testUi.evId("rowDown");
  me.mouseUp = testUi.evId("rowUp");
  me.click = testUi.evId("rowClick");
  me.mouseMove = testUi.evId("rowMove");
  row.components.mouseEvent = me;
  VisibleWidgets vis = [
    VisibleWidget(row, RectF(0, 0, 100, 50), false, RectF.init)
  ];

  /// Asserts that `kind` with `clicks` sends `ids` with the same count.
  void check(AppEvent.Kind kind, ubyte clicks, EventId[] ids) {
    const bool isButton = kind != AppEvent.Kind.mouseMotion;
    testUi.sentEvents = null;
    inputSys.handleEventAndUpdateView(AppEvent.mouseEvent(
      kind, AppEvent.MouseData(
        1, 20.0f, 20.0f, 0, 0, 0, isButton ? 1 : 0,
        kind == AppEvent.Kind.mouseButtonDown, clicks
      )
    ), vis);
    assert(testUi.sentEvents.length == ids.length);
    foreach (i, id; ids) {
      const view = testUi.sentEvents[i].getView();
      assert(view.id == id);
      assert(
        view.payload.get!(MouseEvent.AppEventViewValue)().clicks == clicks
      );
    }
  }

  check(AppEvent.Kind.mouseMotion, 0, [me.mouseMove]);
  foreach (ubyte clicks; 1 .. 3) {
    check(AppEvent.Kind.mouseButtonDown, clicks, [me.mouseDown]);
    check(AppEvent.Kind.mouseButtonUp, clicks, [me.mouseUp, me.click]);
  }

  // A captured viewport gets the count as well.
  inputSys.setPersistentCapture(row);
  check(AppEvent.Kind.mouseButtonDown, 2, [me.mouseDown]);
  check(AppEvent.Kind.mouseButtonUp, 2, [me.mouseUp]);
  inputSys.clearPersistentCapture();
}

// Tests 11-12: Nested widgets hover hierarchy and clip rect exclusion.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto parentBox = fix.makeRootWithRect(RectF(0, 0, 200, 200));
  parentBox.handleInput = true;
  parentBox.components.mouseEvent = new MouseEvent;
  parentBox.components.mouseEvent.mouseEnter = testUi.evId("parentEnter");
  parentBox.components.mouseEvent.mouseMove = testUi.evId("parentMove");
  parentBox.components.mouseEvent.mouseLeave = testUi.evId("parentLeave");

  auto childBox = fix.makeChildWithRect(parentBox, RectF(50, 50, 50, 50));
  childBox.handleInput = true;
  childBox.components.mouseEvent = new MouseEvent;
  childBox.components.mouseEvent.mouseEnter = testUi.evId("childEnter");
  childBox.components.mouseEvent.mouseMove = testUi.evId("childMove");
  childBox.components.mouseEvent.mouseLeave = testUi.evId("childLeave");

  VisibleWidgets visNested = [
    VisibleWidget(parentBox, RectF(0, 0, 200, 200), false, RectF.init),
    VisibleWidget(childBox, RectF(50, 50, 50, 50), false, RectF.init)
  ];

  auto motionParent = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 20.0f, 20.0f, 0, 0, 0, 0, false, 0)
  );
  inputSys.handleEventAndUpdateView(motionParent, visNested);
  assert(testUi.sentEvents.length == 2);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("parentEnter"));

  testUi.sentEvents = null;
  auto motionChild = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 60.0f, 60.0f, 0, 0, 0, 0, false, 0)
  );
  inputSys.handleEventAndUpdateView(motionChild, visNested);
  assert(testUi.sentEvents.length == 3);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("childEnter"));
  assert(testUi.sentEvents[1].getView().id == testUi.evId("childMove"));
  assert(testUi.sentEvents[2].getView().id == testUi.evId("parentMove"));

  testUi.sentEvents = null;
  auto motionOut = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 400.0f, 400.0f, 0, 0, 0, 0, false, 0)
  );
  inputSys.handleEventAndUpdateView(motionOut, visNested);
  assert(testUi.sentEvents.length == 2);
}

// Test 12: Clipped widget hit test exclusion.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto clippedWidget = fix.makeRootWithRect(RectF(0, 0, 100, 100));
  clippedWidget.handleInput = true;
  clippedWidget.components.mouseEvent = new MouseEvent;
  clippedWidget.components.mouseEvent.mouseEnter = testUi.evId("clipEnter");

  VisibleWidgets visClipped = [
    VisibleWidget(
      clippedWidget, RectF(0, 0, 100, 100), true, RectF(0, 0, 50, 50)
    )
  ];
  auto motionOutsideClip = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 80.0f, 80.0f, 0, 0, 0, 0, false, 0)
  );
  inputSys.handleEventAndUpdateView(motionOutsideClip, visClipped);
  assert(testUi.sentEvents.length == 0);
}

// Tests 13-16: Z-order fall-through rules and mouse capture.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto underBtn = fix.makeRootWithRect(RectF(0, 0, 100, 50));
  underBtn.handleInput = true;
  underBtn.components.mouseEvent = new MouseEvent;
  underBtn.components.mouseEvent.mouseDown = testUi.evId("underDown");
  underBtn.components.mouseEvent.mouseUp = testUi.evId("underUp");

  auto plainPanel = fix.makeRootWithRect(RectF(0, 0, 100, 50));
  plainPanel.handleInput = true; // no *Event components

  VisibleWidgets visPanelOverBtn = [
    VisibleWidget(underBtn, RectF(0, 0, 100, 50), false, RectF.init),
    VisibleWidget(plainPanel, RectF(0, 0, 100, 50), false, RectF.init)
  ];

  auto downEv = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 20.0f, 20.0f, 0, 0, 0, 1, true, 1)
  );

  // T13: Plain enabled panel over button consumes silently
  inputSys.handleEventAndUpdateView(downEv, visPanelOverBtn);
  assert(testUi.sentEvents.length == 0);

  // T14: Disabled MouseEvent over enabled button consumes silently
  auto disabledBtn = fix.makeRootWithRect(RectF(0, 0, 100, 50));
  disabledBtn.handleInput = true;
  disabledBtn.inputEnabled = false;
  disabledBtn.components.mouseEvent = new MouseEvent;
  disabledBtn.components.mouseEvent.mouseDown = testUi.evId("disabledDown");
  VisibleWidgets visDisOverBtn = [
    VisibleWidget(underBtn, RectF(0, 0, 100, 50), false, RectF.init),
    VisibleWidget(disabledBtn, RectF(0, 0, 100, 50), false, RectF.init)
  ];
  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(downEv, visDisOverBtn);
  assert(testUi.sentEvents.length == 0);

  // T15: Transparent child label (handleInput == false) inside button
  auto btnWithLabel = fix.makeRootWithRect(RectF(0, 0, 100, 50));
  btnWithLabel.handleInput = true;
  btnWithLabel.components.mouseEvent = new MouseEvent;
  btnWithLabel.components.mouseEvent.mouseDown = testUi.evId("labelParentDown");
  auto childLabel = fix.makeChildWithRect(btnWithLabel, RectF(10, 10, 30, 20));
  VisibleWidgets visLabelInBtn = [
    VisibleWidget(btnWithLabel, RectF(0, 0, 100, 50), false, RectF.init),
    VisibleWidget(childLabel, RectF(10, 10, 30, 20), false, RectF.init)
  ];
  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(downEv, visLabelInBtn);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("labelParentDown"));

  // T16: Down inside, up outside captured to pressed widget with inside=false
  testUi.sentEvents = null;
  VisibleWidgets visUnderOnly = [
    VisibleWidget(underBtn, RectF(0, 0, 100, 50), false, RectF.init)
  ];
  inputSys.handleEventAndUpdateView(downEv, visUnderOnly);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("underDown"));

  testUi.sentEvents = null;
  auto upOutside = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonUp,
    AppEvent.MouseData(1, 300.0f, 300.0f, 0, 0, 0, 1, false, 1)
  );
  inputSys.handleEventAndUpdateView(upOutside, visUnderOnly);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("underUp"));
  auto upVal =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(!upVal.inside);
  assert(upVal.localX == 300.0f);
}

// Verifies a disabled plain panel with handleInput over a button blocks the
// click: no events reach the button or the panel.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto underBtn = fix.makeRootWithRect(RectF(0, 0, 100, 50));
  underBtn.handleInput = true;
  underBtn.components.mouseEvent = new MouseEvent;
  underBtn.components.mouseEvent.mouseDown = testUi.evId("underDown");
  underBtn.components.mouseEvent.mouseUp = testUi.evId("underUp");
  underBtn.components.mouseEvent.mouseEnter = testUi.evId("underEnter");

  auto panel = fix.makeRootWithRect(RectF(0, 0, 100, 50));
  panel.handleInput = true;
  panel.inputEnabled = false;

  VisibleWidgets vis = [
    VisibleWidget(underBtn, RectF(0, 0, 100, 50), false, RectF.init),
    VisibleWidget(panel, RectF(0, 0, 100, 50), false, RectF.init)
  ];

  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, 20.0f, 20.0f, 0, 0, 0, 0, false, 0)
    ),
    vis
  );
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 20.0f, 20.0f, 0, 0, 0, 1, true, 1)
    ),
    vis
  );
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonUp,
      AppEvent.MouseData(1, 20.0f, 20.0f, 0, 0, 0, 1, false, 1)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 0);
}

// Verifies a widget with a MouseEvent but handleInput == false is not hit:
// the click and hover reach the hittable widget below it.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto underBtn = fix.makeRootWithRect(RectF(0, 0, 100, 50));
  underBtn.handleInput = true;
  underBtn.components.mouseEvent = new MouseEvent;
  underBtn.components.mouseEvent.mouseDown = testUi.evId("underDown");
  underBtn.components.mouseEvent.mouseEnter = testUi.evId("underEnter");

  auto overW = fix.makeRootWithRect(RectF(0, 0, 100, 50));
  assert(!overW.handleInput);
  overW.components.mouseEvent = new MouseEvent;
  overW.components.mouseEvent.mouseDown = testUi.evId("overDown");
  overW.components.mouseEvent.mouseEnter = testUi.evId("overEnter");

  VisibleWidgets vis = [
    VisibleWidget(underBtn, RectF(0, 0, 100, 50), false, RectF.init),
    VisibleWidget(overW, RectF(0, 0, 100, 50), false, RectF.init)
  ];

  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, 20.0f, 20.0f, 0, 0, 0, 0, false, 0)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("underEnter"));

  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 20.0f, 20.0f, 0, 0, 0, 1, true, 1)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("underDown"));
}

// Tests 17-20: Up without down, down on A up on B, and updateParentViews.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto btnA = fix.makeRootWithRect(RectF(0, 0, 50, 50));
  btnA.handleInput = true;
  btnA.components.mouseEvent = new MouseEvent;
  btnA.components.mouseEvent.mouseDown = testUi.evId("aDown");
  btnA.components.mouseEvent.mouseUp = testUi.evId("aUp");

  auto btnB = fix.makeRootWithRect(RectF(60, 0, 50, 50));
  btnB.handleInput = true;
  btnB.components.mouseEvent = new MouseEvent;
  btnB.components.mouseEvent.mouseDown = testUi.evId("bDown");
  btnB.components.mouseEvent.mouseUp = testUi.evId("bUp");

  VisibleWidgets visAB = [
    VisibleWidget(btnA, RectF(0, 0, 50, 50), false, RectF.init),
    VisibleWidget(btnB, RectF(60, 0, 50, 50), false, RectF.init)
  ];

  // T17: Up without prior down produces nothing
  auto upEvA = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonUp,
    AppEvent.MouseData(1, 10.0f, 10.0f, 0, 0, 0, 1, false, 1)
  );
  inputSys.handleEventAndUpdateView(upEvA, visAB);
  assert(testUi.sentEvents.length == 0);

  // T18: Down on A, up over B routes up to A
  auto downEvA = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 10.0f, 10.0f, 0, 0, 0, 1, true, 1)
  );
  inputSys.handleEventAndUpdateView(downEvA, visAB);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("aDown"));

  testUi.sentEvents = null;
  auto upEvOverB = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonUp,
    AppEvent.MouseData(1, 70.0f, 10.0f, 0, 0, 0, 1, false, 1)
  );
  inputSys.handleEventAndUpdateView(upEvOverB, visAB);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("aUp"));

  // T20: View attached after child creation + update(parentView) works
  testUi.sentEvents = null;
  auto fix2 = new WidgetFixture();
  auto parentRoot = fix2.makeRootWithRect(RectF(0, 0, 200, 200));
  auto childW = fix2.makeChildWithRect(parentRoot, RectF(10, 10, 50, 50));
  parentRoot.components.view = new ViewComponent;
  parentRoot.components.view.renameIds.set(
    testUi.evId("childClick"),
    testUi.evId("renamedClick")
  );
  parentRoot.update(WidgetUpdateScope.parentView);

  auto childEv = ViewAppEventBuilder(testUi.evId("childClick"))
    .widget(childW)
    .build();
  passViewEvent(testUi, childW, childEv);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("renamedClick"));
}

// Tests 21-25: refreshHover, transparent overlay, and KeyboardEvent-only
// widget transparency (no handleInput).
unittest {
  import yguilib.widgets.input_comp : KeyboardEvent;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto movingBtn = fix.makeRootWithRect(RectF(0, 0, 100, 100));
  movingBtn.handleInput = true;
  movingBtn.components.mouseEvent = new MouseEvent;
  movingBtn.components.mouseEvent.mouseEnter = testUi.evId("btnEnter");
  movingBtn.components.mouseEvent.mouseLeave = testUi.evId("btnLeave");

  VisibleWidgets visInitial = [
    VisibleWidget(movingBtn, RectF(0, 0, 100, 100), false, RectF.init)
  ];

  auto motion = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 50.0f, 50.0f, 0, 0, 0, 0, false, 0)
  );
  inputSys.handleEventAndUpdateView(motion, visInitial);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("btnEnter"));

  // T22: refreshHover dispatches mouseLeave when widget moves away
  testUi.sentEvents = null;
  VisibleWidgets visMovedAway = [
    VisibleWidget(movingBtn, RectF(200, 200, 100, 100), false, RectF.init)
  ];
  inputSys.refreshHover(visMovedAway);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("btnLeave"));

  // T24: Transparent overlay passes hover through to underlying widget
  testUi.sentEvents = null;
  auto overlay = fix.makeRootWithRect(RectF(0, 0, 100, 100));
  // transparent: handleInput is false by default
  VisibleWidgets visOverlay = [
    VisibleWidget(movingBtn, RectF(0, 0, 100, 100), false, RectF.init),
    VisibleWidget(overlay, RectF(0, 0, 100, 100), false, RectF.init)
  ];
  inputSys.handleEventAndUpdateView(motion, visOverlay);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("btnEnter"));

  // T25: KeyboardEvent-only widget over button passes clicks through
  // because it is not hittable (handleInput == false); handleInput covers
  // pointer input only.
  testUi.sentEvents = null;
  auto kbWidget = fix.makeRootWithRect(RectF(0, 0, 100, 100));
  kbWidget.components.keyboardEvent = new KeyboardEvent;
  movingBtn.components.mouseEvent.mouseDown = testUi.evId("btnDown");

  VisibleWidgets visKbOverBtn = [
    VisibleWidget(movingBtn, RectF(0, 0, 100, 100), false, RectF.init),
    VisibleWidget(kbWidget, RectF(0, 0, 100, 100), false, RectF.init)
  ];
  auto downEv = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 50.0f, 50.0f, 0, 0, 0, 1, true, 1)
  );
  inputSys.handleEventAndUpdateView(downEv, visKbOverBtn);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("btnDown"));
}

// Verifies InputSystem WidgetSystem priority, phases, and phase entry points.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  assert(inputSys.getPriority() == WidgetSystem.inputSystemPriority);
  assert(inputSys.getPhases() == (
    SystemPhase.event | SystemPhase.preLayout | SystemPhase.postLayout
  ));

  WidgetSystemContext ctx;
  ctx.host = testUi;
  auto btn = fix.makeRootWithRect(RectF(0, 0, 100, 100));
  btn.handleInput = true;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(0, 0, 100, 100), false, RectF.init)
  ];

  auto motion = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(0, 50.0f, 50.0f, 0, 0, 0, 0, false, 0)
  );

  auto res = inputSys.handleEvent(motion, ctx);
  assert(!res.consumed);
  assert(!res.requestPipelinePass);

  // postLayout triggers refreshHover
  inputSys.postLayout(ctx);
}

// Verifies windowMouseLeave dispatches mouseLeave and clears hover state.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto parentBox = fix.makeRootWithRect(RectF(0, 0, 200, 200));
  parentBox.handleInput = true;
  parentBox.components.mouseEvent = new MouseEvent;
  parentBox.components.mouseEvent.mouseEnter = testUi.evId("parentEnter");
  parentBox.components.mouseEvent.mouseLeave = testUi.evId("parentLeave");

  auto childBox = fix.makeChildWithRect(parentBox, RectF(50, 50, 50, 50));
  childBox.handleInput = true;
  childBox.components.mouseEvent = new MouseEvent;
  childBox.components.mouseEvent.mouseEnter = testUi.evId("childEnter");
  childBox.components.mouseEvent.mouseLeave = testUi.evId("childLeave");

  VisibleWidgets vis = [
    VisibleWidget(parentBox, RectF(0, 0, 200, 200), false, RectF.init),
    VisibleWidget(childBox, RectF(50, 50, 50, 50), false, RectF.init)
  ];

  auto motionIn = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 60.0f, 70.0f, 0, 0, 0, 0, false, 0)
  );
  inputSys.handleEventAndUpdateView(motionIn, vis);
  assert(testUi.sentEvents.length == 2);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("childEnter"));
  assert(testUi.sentEvents[1].getView().id == testUi.evId("parentEnter"));

  testUi.sentEvents = null;
  auto winLeave = AppEvent.windowEvent(
    AppEvent.Kind.windowMouseLeave,
    AppEvent.WindowData(1)
  );
  inputSys.handleEventAndUpdateView(winLeave, vis);
  assert(testUi.sentEvents.length == 2);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("childLeave"));
  assert(testUi.sentEvents[1].getView().id == testUi.evId("parentLeave"));
  auto childLeaveVal =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(!childLeaveVal.inside);
  assert(childLeaveVal.localX == 10.0f);
  assert(childLeaveVal.localY == 20.0f);

  // refreshHover while outside window should not re-hover
  testUi.sentEvents = null;
  inputSys.refreshHover(vis);
  assert(testUi.sentEvents.length == 0);

  // windowMouseEnter does not re-hover at stale position before mouseMotion
  auto winEnter = AppEvent.windowEvent(
    AppEvent.Kind.windowMouseEnter,
    AppEvent.WindowData(1)
  );
  inputSys.handleEventAndUpdateView(winEnter, vis);
  assert(testUi.sentEvents.length == 0);

  // Re-entering with mouseMotion dispatches mouseEnter again
  inputSys.handleEventAndUpdateView(motionIn, vis);
  assert(testUi.sentEvents.length == 2);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("childEnter"));
  assert(testUi.sentEvents[1].getView().id == testUi.evId("parentEnter"));
}

// Verifies mouseDrag delivery inside/outside bounds and cursor capture state.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto dragBox = fix.makeRootWithRect(RectF(20, 30, 80, 40));
  dragBox.handleInput = true;
  dragBox.components.mouseEvent = new MouseEvent;
  dragBox.components.mouseEvent.mouseDown = testUi.evId("dragDown");
  dragBox.components.mouseEvent.mouseDrag = testUi.evId("dragMove");
  dragBox.components.mouseEvent.mouseUp = testUi.evId("dragUp");
  dragBox.components.mouseEvent.cursorCapture = CursorCapture.capture;

  VisibleWidgets vis = [
    VisibleWidget(dragBox, RectF(20, 30, 80, 40), false, RectF.init)
  ];

  // Press inside dragBox activates cursor capture
  assert(!inputSys.isCursorCaptured);
  auto downEv = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 50.0f, 45.0f, 0, 0, 0, 1, true, 1)
  );
  inputSys.handleEventAndUpdateView(downEv, vis);
  assert(inputSys.isCursorCaptured);
  assert(!inputSys.isCursorLocked);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("dragDown"));
  auto downVal =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(downVal.windowX == 50.0f);
  assert(downVal.windowY == 45.0f);

  // Dragging outside widget bounds still emits mouseDrag with window & rel
  testUi.sentEvents = null;
  auto dragOutsideEv = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 220.0f, 15.0f, 1, 170.0f, -30.0f, 0, false, 0)
  );
  inputSys.handleEventAndUpdateView(dragOutsideEv, vis);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("dragMove"));
  auto dragVal =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(dragVal.buttons == 1);
  assert(!dragVal.inside);
  assert(dragVal.localX == 200.0f);
  assert(dragVal.localY == -15.0f);
  assert(dragVal.relX == 170.0f);
  assert(dragVal.relY == -30.0f);
  assert(dragVal.windowX == 220.0f);
  assert(dragVal.windowY == 15.0f);

  // Releasing outside releases cursor capture and fires mouseUp
  testUi.sentEvents = null;
  auto upOutsideEv = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonUp,
    AppEvent.MouseData(1, 220.0f, 15.0f, 0, 0, 0, 1, false, 1)
  );
  inputSys.handleEventAndUpdateView(upOutsideEv, vis);
  assert(!inputSys.isCursorCaptured);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("dragUp"));

  // Releasing widget mid-drag also clears cursor capture
  inputSys.handleEventAndUpdateView(downEv, vis);
  assert(inputSys.isCursorCaptured);
  inputSys.onWidgetReleased(dragBox);
  assert(!inputSys.isCursorCaptured);
}

// Verifies CursorCapture.lock: frozen position, relative deltas, no hover
// changes while locked, and unlock on mouseUp / widget release.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto knob = fix.makeRootWithRect(RectF(20, 30, 80, 40));
  knob.handleInput = true;
  knob.components.mouseEvent = new MouseEvent;
  knob.components.mouseEvent.mouseDown = testUi.evId("knobDown");
  knob.components.mouseEvent.mouseDrag = testUi.evId("knobDrag");
  knob.components.mouseEvent.mouseUp = testUi.evId("knobUp");
  knob.components.mouseEvent.cursorCapture = CursorCapture.lock;

  auto other = fix.makeRootWithRect(RectF(200, 200, 50, 50));
  other.handleInput = true;
  other.components.mouseEvent = new MouseEvent;
  other.components.mouseEvent.mouseEnter = testUi.evId("otherEnter");

  VisibleWidgets vis = [
    VisibleWidget(knob, RectF(20, 30, 80, 40), false, RectF.init),
    VisibleWidget(other, RectF(200, 200, 50, 50), false, RectF.init)
  ];

  auto downEv = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 50.0f, 45.0f, 0, 0, 0, 1, true, 1)
  );
  assert(!inputSys.isCursorLocked);
  inputSys.handleEventAndUpdateView(downEv, vis);
  assert(inputSys.isCursorLocked);
  assert(inputSys.isCursorCaptured);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("knobDown"));

  // Motion over `other` with deltas: drag stays at press point, no enter
  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, 220.0f, 220.0f, 1, 7.0f, -3.0f, 0, false, 0)
    ),
    vis
  );
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, 900.0f, -50.0f, 1, -2.0f, 11.0f, 0, false, 0)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 2);
  foreach (idx, ref ev; testUi.sentEvents) {
    assert(ev.getView().id == testUi.evId("knobDrag"));
    auto v = ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
    assert(v.windowX == 50.0f && v.windowY == 45.0f);
    assert(v.localX == 30.0f && v.localY == 15.0f);
    assert(v.inside);
    if (idx == 0) {
      assert(v.relX == 7.0f && v.relY == -3.0f);
    } else {
      assert(v.relX == -2.0f && v.relY == 11.0f);
    }
  }

  // mouseUp at an arbitrary position: unlocked, payload at press point
  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonUp,
      AppEvent.MouseData(1, 900.0f, -50.0f, 0, 0, 0, 1, false, 1)
    ),
    vis
  );
  assert(!inputSys.isCursorLocked);
  assert(!inputSys.isCursorCaptured);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("knobUp"));
  auto upVal =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(upVal.windowX == 50.0f && upVal.windowY == 45.0f);
  assert(upVal.localX == 30.0f && upVal.localY == 15.0f);
  assert(upVal.inside);

  // Releasing the locked widget mid-drag clears the lock
  inputSys.handleEventAndUpdateView(downEv, vis);
  assert(inputSys.isCursorLocked);
  inputSys.onWidgetReleased(knob);
  assert(!inputSys.isCursorLocked);
  assert(!inputSys.isCursorCaptured);
}

// Verifies a disabled locked widget drops the lock on the next motion.
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto knob = fix.makeRootWithRect(RectF(0, 0, 50, 50));
  knob.handleInput = true;
  knob.components.mouseEvent = new MouseEvent;
  knob.components.mouseEvent.mouseDrag = testUi.evId("knobDrag");
  knob.components.mouseEvent.cursorCapture = CursorCapture.lock;
  VisibleWidgets vis = [
    VisibleWidget(knob, RectF(0, 0, 50, 50), false, RectF.init)
  ];

  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 10.0f, 10.0f, 0, 0, 0, 1, true, 1)
    ),
    vis
  );
  assert(inputSys.isCursorLocked);
  knob.inputEnabled = false;
  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, 10.0f, 10.0f, 1, 4.0f, 0.0f, 0, false, 0)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 0);
  assert(!inputSys.isCursorLocked);
  assert(!inputSys.isCursorCaptured);
}

// Verifies disable-while-hovered suppresses mouseLeave, and collectHovered
// does not bubble hover to ancestors with handleInput == false.
unittest {
  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto parent = fix.makeRootWithRect(RectF(0, 0, 200, 200));
  // parent.handleInput is false by default
  parent.components.mouseEvent = new MouseEvent;
  parent.components.mouseEvent.mouseEnter = testUi.evId("parentEnter");
  parent.components.mouseEvent.mouseLeave = testUi.evId("parentLeave");

  auto child = fix.makeChildWithRect(parent, RectF(10, 10, 50, 50));
  child.handleInput = true;
  child.components.mouseEvent = new MouseEvent;
  child.components.mouseEvent.mouseEnter = testUi.evId("childEnter");
  child.components.mouseEvent.mouseLeave = testUi.evId("childLeave");

  VisibleWidgets vis = [
    VisibleWidget(parent, RectF(0, 0, 200, 200), false, RectF.init),
    VisibleWidget(child, RectF(10, 10, 50, 50), false, RectF.init)
  ];

  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, 20.0f, 20.0f, 0, 0, 0, 0, false, 0)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("childEnter"));

  // Disable child while hovered, then move mouse out -> no mouseLeave
  child.inputEnabled = false;
  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, 300.0f, 300.0f, 0, 0, 0, 0, false, 0)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 0);
}

// Verifies hiding a captured/locked widget or its ancestor releases capture
// and lock, and re-enabling/re-showing does not revive the aborted press.
unittest {
  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto dialog = fix.makeRootWithRect(RectF(0, 0, 200, 200));
  auto slider = fix.makeChildWithRect(dialog, RectF(10, 10, 80, 30));
  slider.handleInput = true;
  slider.components.mouseEvent = new MouseEvent;
  slider.components.mouseEvent.mouseDown = testUi.evId("sliderDown");
  slider.components.mouseEvent.mouseDrag = testUi.evId("sliderDrag");
  slider.components.mouseEvent.mouseUp = testUi.evId("sliderUp");
  slider.components.mouseEvent.cursorCapture = CursorCapture.lock;

  VisibleWidgets vis = [
    VisibleWidget(dialog, RectF(0, 0, 200, 200), false, RectF.init),
    VisibleWidget(slider, RectF(10, 10, 80, 30), false, RectF.init)
  ];

  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 20.0f, 20.0f, 0, 0, 0, 1, true, 1)
    ),
    vis
  );
  assert(inputSys.isCursorCaptured);
  assert(inputSys.isCursorLocked);

  // Hide ancestor dialog mid-drag -> motion drops lock and clears press
  dialog.visible = false;
  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, 20.0f, 20.0f, 1, 5.0f, 0.0f, 0, false, 0)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 0);
  assert(!inputSys.isCursorLocked);
  assert(!inputSys.isCursorCaptured);

  // Re-showing dialog does not revive the aborted press
  dialog.visible = true;
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonUp,
      AppEvent.MouseData(1, 20.0f, 20.0f, 0, 0, 0, 1, false, 1)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 0);

  // Same for CursorCapture.capture + postLayout when hidden while stationary
  slider.components.mouseEvent.cursorCapture = CursorCapture.capture;
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 20.0f, 20.0f, 0, 0, 0, 1, true, 1)
    ),
    vis
  );
  assert(inputSys.isCursorCaptured);
  slider.visible = false;
  WidgetSystemContext ctx;
  ctx.host = testUi;
  ctx.visibleWidgets = vis;
  inputSys.postLayout(ctx);
  assert(!inputSys.isCursorCaptured);
}

// Verifies postLayout freezes hover while locked, releases lock if disabled
// while stationary, and secondary mouseDown is ignored while locked.
unittest {
  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto knob = fix.makeRootWithRect(RectF(0, 0, 50, 50));
  knob.handleInput = true;
  knob.components.mouseEvent = new MouseEvent;
  knob.components.mouseEvent.mouseDown = testUi.evId("knobDown");
  knob.components.mouseEvent.mouseUp = testUi.evId("knobUp");
  knob.components.mouseEvent.mouseLeave = testUi.evId("knobLeave");
  knob.components.mouseEvent.cursorCapture = CursorCapture.lock;

  auto other = fix.makeRootWithRect(RectF(100, 100, 50, 50));
  other.handleInput = true;
  other.components.mouseEvent = new MouseEvent;
  other.components.mouseEvent.mouseEnter = testUi.evId("otherEnter");
  other.components.mouseEvent.mouseDown = testUi.evId("otherDown");

  VisibleWidgets vis = [
    VisibleWidget(knob, RectF(0, 0, 50, 50), false, RectF.init),
    VisibleWidget(other, RectF(100, 100, 50, 50), false, RectF.init)
  ];

  // Hover knob, then press to lock
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, 25.0f, 25.0f, 0, 0, 0, 0, false, 0)
    ),
    vis
  );
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 25.0f, 25.0f, 0, 0, 0, 1, true, 1)
    ),
    vis
  );
  assert(inputSys.isCursorLocked);

  // postLayout while locked with shifted geometry does not fire hover events
  testUi.sentEvents = null;
  WidgetSystemContext ctx;
  ctx.host = testUi;
  ctx.visibleWidgets = [
    VisibleWidget(other, RectF(0, 0, 50, 50), false, RectF.init)
  ];
  inputSys.postLayout(ctx);
  assert(testUi.sentEvents.length == 0);
  assert(inputSys.isCursorLocked);

  // Secondary mouseDown while locked does not hit-test or overwrite origin
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 10.0f, 10.0f, 0, 0, 0, 2, true, 1)
    ),
    ctx.visibleWidgets
  );
  assert(testUi.sentEvents.length == 0);

  // Release button 1 still reports lockOrigin (25, 25)
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonUp,
      AppEvent.MouseData(1, 900.0f, 900.0f, 0, 0, 0, 1, false, 1)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("knobUp"));
  auto upVal =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(upVal.windowX == 25.0f && upVal.windowY == 25.0f);

  // Disabling locked widget while stationary -> postLayout releases lock
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 25.0f, 25.0f, 0, 0, 0, 1, true, 1)
    ),
    vis
  );
  assert(inputSys.isCursorLocked);
  knob.inputEnabled = false;
  ctx.visibleWidgets = vis;
  inputSys.postLayout(ctx);
  assert(!inputSys.isCursorLocked);
  assert(!inputSys.isCursorCaptured);
}

// Verifies onWindowClosed and onUnregister clear pressed/hovered state and
// release cursor capture/lock.
unittest {
  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto knob = fix.makeRootWithRect(RectF(0, 0, 50, 50));
  knob.handleInput = true;
  knob.components.mouseEvent = new MouseEvent;
  knob.components.mouseEvent.mouseUp = testUi.evId("knobUp");
  knob.components.mouseEvent.cursorCapture = CursorCapture.lock;

  VisibleWidgets vis = [
    VisibleWidget(knob, RectF(0, 0, 50, 50), false, RectF.init)
  ];

  auto downEv = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 10.0f, 10.0f, 0, 0, 0, 1, true, 1)
  );
  inputSys.handleEventAndUpdateView(downEv, vis);
  assert(inputSys.isCursorLocked);
  assert(inputSys.isCursorCaptured);

  inputSys.onWindowClosed(null);
  assert(!inputSys.isCursorLocked);
  assert(!inputSys.isCursorCaptured);

  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonUp,
      AppEvent.MouseData(1, 10.0f, 10.0f, 0, 0, 0, 1, false, 1)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 0);

  // onUnregister also releases capture/lock cleanly
  inputSys.handleEventAndUpdateView(downEv, vis);
  assert(inputSys.isCursorLocked);
  assert(inputSys.isCursorCaptured);
  inputSys.onUnregister();
  assert(!inputSys.isCursorLocked);
  assert(!inputSys.isCursorCaptured);
}

// Verifies mouseWheel hit-testing, parent bubbling, and occlusion by a
// handleInput overlay (such as dialogLayer).
unittest {
  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto root = fix.makeRootWithRect(RectF(0, 0, 400, 300));
  auto scrollBox = fix.makeChildWithRect(root, RectF(10, 20, 200, 150));
  scrollBox.handleInput = true;
  scrollBox.components.mouseEvent = new MouseEvent;
  scrollBox.components.mouseEvent.mouseWheel = testUi.evId("boxWheel");

  auto innerBtn = fix.makeChildWithRect(scrollBox, RectF(10, 10, 80, 30));
  innerBtn.handleInput = true;
  innerBtn.components.mouseEvent = new MouseEvent;
  innerBtn.components.mouseEvent.mouseDown = testUi.evId("btnDown");

  auto dialogLayer = fix.makeChildWithRect(root, RectF(0, 0, 400, 300));
  dialogLayer.handleInput = true;

  auto dialogBox = fix.makeChildWithRect(dialogLayer, RectF(50, 50, 180, 100));
  dialogBox.handleInput = true;
  dialogBox.components.mouseEvent = new MouseEvent;
  dialogBox.components.mouseEvent.mouseWheel = testUi.evId("dlgWheel");

  // 1. Direct hit on scrollBox delivers wheel payload with relX/relY.
  VisibleWidgets visBase = [
    VisibleWidget(root, RectF(0, 0, 400, 300), false, RectF.init),
    VisibleWidget(scrollBox, RectF(10, 20, 200, 150), false, RectF.init),
    VisibleWidget(innerBtn, RectF(20, 30, 80, 30), false, RectF.init),
  ];
  auto wheelOnBox = AppEvent.wheelEvent(
    AppEvent.WheelData(1, 0.5f, -2.0f, 150.0f, 100.0f, 1, 0, -2)
  );
  inputSys.handleEventAndUpdateView(wheelOnBox, visBase);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("boxWheel"));
  assert(testUi.sentEvents[0].getView().widget is scrollBox);
  auto val =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(val.relX == 0.5f && val.relY == -2.0f);
  assert(val.localX == 140.0f && val.localY == 80.0f);
  assert(val.windowX == 150.0f && val.windowY == 100.0f);
  assert(val.inside);

  // 2. Wheel over innerBtn (no mouseWheel handler) bubbles up to scrollBox.
  testUi.sentEvents = null;
  auto wheelOnBtn = AppEvent.wheelEvent(
    AppEvent.WheelData(1, 0.0f, 1.0f, 40.0f, 45.0f, 1, 0, 1)
  );
  inputSys.handleEventAndUpdateView(wheelOnBtn, visBase);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("boxWheel"));
  assert(testUi.sentEvents[0].getView().widget is scrollBox);
  auto bubbleVal =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(bubbleVal.localX == 30.0f && bubbleVal.localY == 25.0f);
  assert(bubbleVal.relY == 1.0f);

  // 3. dialogLayer (handleInput = true) blocks wheel over scrollBox behind it.
  testUi.sentEvents = null;
  VisibleWidgets visWithDialog = [
    VisibleWidget(root, RectF(0, 0, 400, 300), false, RectF.init),
    VisibleWidget(scrollBox, RectF(10, 20, 200, 150), false, RectF.init),
    VisibleWidget(innerBtn, RectF(20, 30, 80, 30), false, RectF.init),
    VisibleWidget(dialogLayer, RectF(0, 0, 400, 300), false, RectF.init),
    VisibleWidget(dialogBox, RectF(50, 50, 180, 100), false, RectF.init),
  ];
  inputSys.handleEventAndUpdateView(wheelOnBox, visWithDialog);
  // (150, 100) is inside dialogBox, so dialogBox receives it, not scrollBox.
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("dlgWheel"));
  assert(testUi.sentEvents[0].getView().widget is dialogBox);

  // Wheel at (30, 40) is over scrollBox/innerBtn, occluded by dialogLayer.
  testUi.sentEvents = null;
  auto wheelBehindDialog = AppEvent.wheelEvent(
    AppEvent.WheelData(1, 0.0f, -1.0f, 30.0f, 40.0f, 1, 0, -1)
  );
  inputSys.handleEventAndUpdateView(wheelBehindDialog, visWithDialog);
  assert(testUi.sentEvents.length == 0);
}

// Persistent viewport capture: relative motion, direct button/wheel routing,
// no sibling hover leaks, captureOnClick, and postLayout auto-leave.
unittest {
  import yguilib.widgets.input_comp : ViewportCapture;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost();
  auto inputSys = new InputSystem(testUi);

  auto root = fix.makeRootWithRect(RectF(0, 0, 400, 300));
  auto vp = fix.makeChildWithRect(root, RectF(10, 10, 180, 180));
  vp.handleInput = true;
  vp.components.viewportCapture = new ViewportCapture();
  vp.components.viewportCapture.captureOnClick = true;
  vp.components.mouseEvent = new MouseEvent();
  vp.components.mouseEvent.mouseMove = testUi.evId("vpMove");
  vp.components.mouseEvent.mouseDown = testUi.evId("vpDown");
  vp.components.mouseEvent.mouseUp = testUi.evId("vpUp");
  vp.components.mouseEvent.mouseWheel = testUi.evId("vpWheel");

  auto sibling = fix.makeChildWithRect(root, RectF(210, 10, 100, 100));
  sibling.handleInput = true;
  sibling.components.mouseEvent = new MouseEvent();
  sibling.components.mouseEvent.mouseEnter = testUi.evId("sibEnter");
  sibling.components.mouseEvent.mouseMove = testUi.evId("sibMove");
  sibling.components.mouseEvent.mouseDown = testUi.evId("sibDown");
  sibling.components.mouseEvent.mouseWheel = testUi.evId("sibWheel");

  VisibleWidgets vis = [
    VisibleWidget(root, RectF(0, 0, 400, 300), false, RectF.init),
    VisibleWidget(vp, RectF(10, 10, 180, 180), false, RectF.init),
    VisibleWidget(sibling, RectF(210, 10, 100, 100), false, RectF.init),
  ];

  // Right-click does not trigger captureOnClick.
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 50.0f, 50.0f, 0, 0, 0, 3, true, 1)
    ),
    vis
  );
  assert(testUi.capturedWidget is null);

  // Left-click on captureOnClick widget requests enterCapturedMode.
  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 50.0f, 50.0f, 0, 0, 0, 1, true, 1)
    ),
    vis
  );
  assert(testUi.capturedWidget is vp);
  assert(testUi.sentEvents.length == 0);

  // Engage persistent capture on InputSystem.
  inputSys.setPersistentCapture(vp);
  assert(inputSys.isCursorCaptured());
  assert(inputSys.isCursorLocked());

  // Motion over sibling coordinates goes to vp with relX/relY; no hover leak.
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion,
      AppEvent.MouseData(1, 250.0f, 50.0f, 0, 12.5f, -7.5f, 0, false, 0)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("vpMove"));
  assert(testUi.sentEvents[0].getView().widget is vp);
  auto mv = testUi.sentEvents[0].getView()
    .payload.get!(MouseEvent.AppEventViewValue)();
  assert(mv.relX == 12.5f && mv.relY == -7.5f);

  // Button down/up & wheel over sibling coordinates route directly to vp.
  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 250.0f, 50.0f, 0, 0, 0, 1, true, 1)
    ),
    vis
  );
  inputSys.handleEventAndUpdateView(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonUp,
      AppEvent.MouseData(1, 250.0f, 50.0f, 0, 0, 0, 1, false, 1)
    ),
    vis
  );
  inputSys.handleEventAndUpdateView(
    AppEvent.wheelEvent(
      AppEvent.WheelData(1, 0.0f, 3.0f, 250.0f, 50.0f, 1, 0, 3)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 3);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("vpDown"));
  assert(testUi.sentEvents[1].getView().id == testUi.evId("vpUp"));
  assert(testUi.sentEvents[2].getView().id == testUi.evId("vpWheel"));

  // postLayout auto-leaves when captured widget becomes hidden or disabled.
  vp.visible = false;
  WidgetSystemContext ctx;
  ctx.host = testUi;
  ctx.visibleWidgets = vis;
  inputSys.postLayout(ctx);
  assert(testUi.capturedWidget is null);

  vp.visible = true;
  testUi.enterCapturedMode(vp);
  inputSys.setPersistentCapture(vp);
  vp.inputEnabled = false;
  inputSys.postLayout(ctx);
  assert(testUi.capturedWidget is null);

  inputSys.clearPersistentCapture();
  assert(!inputSys.isCursorCaptured());
  assert(!inputSys.isCursorLocked());
}

// A pinch is routed like the wheel; without a position (touchpad) it goes
// to the widget under the pointer.
unittest {
  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  auto root = fix.makeRootWithRect(RectF(0, 0, 400, 300));
  auto view = fix.makeChildWithRect(root, RectF(10, 20, 200, 150));
  view.handleInput = true;
  view.components.mouseEvent = new MouseEvent;
  view.components.mouseEvent.pinch = testUi.evId("viewPinch");
  VisibleWidgets vis = [
    VisibleWidget(root, RectF(0, 0, 400, 300), false, RectF.init),
    VisibleWidget(view, RectF(10, 20, 200, 150), false, RectF.init),
  ];

  AppEvent.PinchData data;
  data.scale = 1.5f;
  // No position and no pointer seen yet: dropped.
  inputSys.handleEventAndUpdateView(AppEvent.pinchEvent(data), vis);
  assert(testUi.sentEvents.length == 0);

  inputSys.handleEventAndUpdateView(AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion, AppEvent.MouseData(1, 60.0f, 50.0f)
  ), vis);
  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(AppEvent.pinchEvent(data), vis);
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("viewPinch"));
  auto val =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(val.pinchScale == 1.5f);
  assert(val.localX == 50.0f && val.localY == 30.0f);

  data.hasPosition = true;
  data.x = 110.0f;
  data.y = 120.0f;
  data.dx = 4.0f;
  testUi.sentEvents = null;
  inputSys.handleEventAndUpdateView(AppEvent.pinchEvent(data), vis);
  val =
    testUi.sentEvents[0].getView().payload.get!(MouseEvent.AppEventViewValue)();
  assert(val.localX == 100.0f && val.localY == 100.0f);
  assert(val.relX == 4.0f);
}

// click: primary press and release on the same, uncovered widget.
unittest {
  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  const up = testUi.evId("up");
  const click = testUi.evId("click");
  auto box = fix.makeRootWithRect(RectF(0, 0, 50, 50));
  box.handleInput = true;
  box.components.mouseEvent = new MouseEvent;
  box.components.mouseEvent.click = click;
  auto cover = fix.makeRootWithRect(RectF(30, 0, 50, 50));
  cover.handleInput = true;
  VisibleWidgets vis = [
    VisibleWidget(box, RectF(0, 0, 50, 50), false, RectF.init),
    VisibleWidget(cover, RectF(30, 0, 50, 50), false, RectF.init),
  ];

  void mouse(AppEvent.Kind kind, float x, ubyte btn) {
    inputSys.handleEventAndUpdateView(
      AppEvent.mouseEvent(
        kind, AppEvent.MouseData(1, x, 10.0f, 0, 0, 0, btn)
      ),
      vis
    );
  }

  /// Ids sent by the events since the last call.
  EventId[] takeIds() {
    EventId[] ids;
    foreach (ref ev; testUi.sentEvents) {
      assert(ev.getView().widget is box);
      ids ~= ev.getView().id;
    }
    testUi.sentEvents = null;
    return ids;
  }

  EventId[] pressAndRelease(float releaseX, ubyte btn) {
    mouse(AppEvent.Kind.mouseButtonDown, 10.0f, btn);
    mouse(AppEvent.Kind.mouseButtonUp, releaseX, btn);
    return takeIds();
  }

  // Without a mouseUp id only the click is sent.
  assert(pressAndRelease(20.0f, 1) == [click]);
  box.components.mouseEvent.mouseUp = up;
  assert(pressAndRelease(20.0f, 1) == [up, click]);

  // Outside, over the covering widget, and other buttons.
  assert(pressAndRelease(200.0f, 1) == [up]);
  assert(pressAndRelease(40.0f, 1) == [up]);
  assert(pressAndRelease(20.0f, 2) == [up]);
  assert(pressAndRelease(20.0f, 3) == [up]);

  // Dragged off and back.
  mouse(AppEvent.Kind.mouseButtonDown, 10.0f, 1);
  mouse(AppEvent.Kind.mouseMotion, 200.0f, 0);
  mouse(AppEvent.Kind.mouseMotion, 10.0f, 0);
  mouse(AppEvent.Kind.mouseButtonUp, 10.0f, 1);
  assert(takeIds() == [up, click]);

  // Pressed elsewhere, released here.
  mouse(AppEvent.Kind.mouseButtonDown, 200.0f, 1);
  mouse(AppEvent.Kind.mouseButtonUp, 10.0f, 1);
  assert(takeIds().length == 0);

  // Disabled or hidden while pressed.
  mouse(AppEvent.Kind.mouseButtonDown, 10.0f, 1);
  box.inputEnabled = false;
  mouse(AppEvent.Kind.mouseButtonUp, 10.0f, 1);
  assert(takeIds().length == 0);
  box.inputEnabled = true;
  mouse(AppEvent.Kind.mouseButtonDown, 10.0f, 1);
  box.visible = false;
  mouse(AppEvent.Kind.mouseButtonUp, 10.0f, 1);
  assert(takeIds().length == 0);
}

// A disabled ancestor disables its subtree: no events reach the child, which
// still blocks what is behind it; gestures bubble to an enabled ancestor.
unittest {
  auto fix = new WidgetFixture();
  auto testUi = new MockWidgetSystemHost;
  auto inputSys = new InputSystem(testUi);

  Widget withAllEvents(Widget w, string prefix) {
    w.handleInput = true;
    auto me = new MouseEvent;
    me.mouseDown = testUi.evId(prefix ~ "Down");
    me.mouseUp = testUi.evId(prefix ~ "Up");
    me.click = testUi.evId(prefix ~ "Click");
    me.mouseEnter = testUi.evId(prefix ~ "Enter");
    me.mouseDrag = testUi.evId(prefix ~ "Drag");
    me.mouseWheel = testUi.evId(prefix ~ "Wheel");
    w.components.mouseEvent = me;
    return w;
  }

  const RectF r = RectF(0, 0, 50, 50);
  auto behind = withAllEvents(fix.makeRootWithRect(r), "behind");
  auto outer = fix.makeRootWithRect(r);
  outer.components.mouseEvent = new MouseEvent;
  outer.components.mouseEvent.mouseWheel = testUi.evId("outerWheel");
  auto panel = fix.makeChildWithRect(outer, r);
  auto child = withAllEvents(fix.makeChildWithRect(panel, r), "child");
  child.components.mouseEvent.cursorCapture = CursorCapture.lock;
  VisibleWidgets vis = [
    VisibleWidget(behind, r, false, RectF.init),
    VisibleWidget(outer, r, false, RectF.init),
    VisibleWidget(panel, r, false, RectF.init),
    VisibleWidget(child, r, false, RectF.init),
  ];

  void mouse(AppEvent.Kind kind, ubyte btn) {
    inputSys.handleEventAndUpdateView(
      AppEvent.mouseEvent(
        kind, AppEvent.MouseData(1, 10.0f, 10.0f, 0, 0, 0, btn)
      ),
      vis
    );
  }

  panel.inputEnabled = false;
  mouse(AppEvent.Kind.mouseMotion, 0);
  mouse(AppEvent.Kind.mouseButtonDown, 1);
  mouse(AppEvent.Kind.mouseButtonUp, 1);
  assert(testUi.sentEvents.length == 0);

  inputSys.handleEventAndUpdateView(
    AppEvent.wheelEvent(
      AppEvent.WheelData(1, 0.0f, -1.0f, 10.0f, 10.0f, 1, 0, -1)
    ),
    vis
  );
  assert(testUi.sentEvents.length == 1);
  assert(testUi.sentEvents[0].getView().id == testUi.evId("outerWheel"));

  // Disabled while the child is pressed: the press and the lock are dropped.
  panel.inputEnabled = true;
  mouse(AppEvent.Kind.mouseButtonDown, 1);
  assert(inputSys.isCursorLocked);
  panel.inputEnabled = false;
  testUi.sentEvents = null;
  mouse(AppEvent.Kind.mouseMotion, 0);
  assert(!inputSys.isCursorLocked);
  panel.inputEnabled = true;
  mouse(AppEvent.Kind.mouseButtonUp, 1);
  foreach (ref ev; testUi.sentEvents) {
    assert(ev.getView().id != testUi.evId("childUp"));
    assert(ev.getView().id != testUi.evId("childClick"));
  }
}

// PressState on the parent of the pressed widget: set while the pointer is
// over it, with one update request per change.
unittest {
  import yguilib.widgets.input_comp : PressState;

  auto fix = new WidgetFixture();
  auto host = new MockWidgetSystemHost;
  auto sys = new InputSystem(host);
  const RectF r = RectF(0, 0, 50, 50);
  auto root = fix.makeRootWithRect(RectF(0, 0, 200, 50));
  root.components.pressState = new PressState();
  auto area = fix.makeChildWithRect(root, r);
  area.handleInput = true;
  area.components.mouseEvent = new MouseEvent;
  auto cover = fix.makeChildWithRect(root, r);
  VisibleWidgets vis = [
    VisibleWidget(root, root.rect, false, RectF.init),
    VisibleWidget(area, r, false, RectF.init),
    VisibleWidget(cover, r, false, RectF.init),
  ];
  auto state = root.components.pressState;

  void mouse(AppEvent.Kind kind, float x, ubyte btn) {
    sys.handleEventAndUpdateView(
      AppEvent.mouseEvent(kind, AppEvent.MouseData(1, x, 10, 0, 0, 0, btn)),
      vis
    );
  }
  void down() {
    mouse(AppEvent.Kind.mouseButtonDown, 10, 1);
    assert(state.byMouse && state.isPressed() && !state.byKey);
  }
  /// Asserts the flag and the number of system update requests since the last
  /// call, with no `AppEvent.Kind.update` posted.
  void check(bool pressed, size_t updates) {
    assert(state.byMouse == pressed);
    assert(host.systemUpdateRequests == updates);
    assert(host.sentEvents.length == 0);
    host.systemUpdateRequests = 0;
  }

  // Drag off, return, release.
  down();
  check(true, 1);
  mouse(AppEvent.Kind.mouseMotion, 12, 0);
  check(true, 0);
  mouse(AppEvent.Kind.mouseMotion, 100, 0);
  check(false, 1);
  mouse(AppEvent.Kind.mouseMotion, 10, 0);
  check(true, 1);
  mouse(AppEvent.Kind.mouseButtonUp, 10, 1);
  check(false, 1);

  // Another button, or a hover without a press, does nothing.
  mouse(AppEvent.Kind.mouseButtonDown, 10, 3);
  mouse(AppEvent.Kind.mouseMotion, 12, 0);
  mouse(AppEvent.Kind.mouseButtonUp, 10, 3);
  check(false, 0);

  // Covered by another widget.
  down();
  cover.handleInput = true;
  mouse(AppEvent.Kind.mouseMotion, 11, 0);
  check(false, 2);
  cover.handleInput = false;
  mouse(AppEvent.Kind.mouseButtonUp, 10, 1);

  // Pointer leaves the window.
  down();
  sys.handleEventAndUpdateView(
    AppEvent(AppEvent.Kind.windowMouseLeave), vis
  );
  check(false, 2);
  mouse(AppEvent.Kind.mouseButtonUp, 10, 1);

  // Disabled or hidden while pressed: cleared before the next layout.
  WidgetSystemContext ctx;
  down();
  root.inputEnabled = false;
  sys.preLayout(ctx);
  check(false, 2);
  root.inputEnabled = true;
  mouse(AppEvent.Kind.mouseButtonUp, 10, 1);
  down();
  root.visible = false;
  sys.preLayout(ctx);
  check(false, 2);
  root.visible = true;
  mouse(AppEvent.Kind.mouseButtonUp, 10, 1);

  // Persistent capture takes over; release of the pressed widget.
  down();
  sys.setPersistentCapture(cover);
  check(false, 2);
  sys.clearPersistentCapture();
  down();
  sys.onWidgetReleased(area);
  check(false, 2);
}

// `HoverState`: of the topmost input widget, which needs no `MouseEvent`.
unittest {
  import yguilib.widgets.input_comp : HoverState;

  auto host = new MockWidgetSystemHost();
  auto input = new InputSystem(host);
  auto root = new Widget(1);
  auto child = new Widget(2);
  auto cover = new Widget(3);
  root.addChild(child);
  root.components.hoverState = new HoverState();
  child.handleInput = true;
  cover.handleInput = true;
  auto state = root.components.hoverState;
  VisibleWidgets both = [
    VisibleWidget(child, RectF(0, 0, 50, 20), false, RectF.init),
    VisibleWidget(cover, RectF(30, 0, 50, 20), false, RectF.init),
  ];
  void move(float x) {
    input.handleEventAndUpdateView(AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion, AppEvent.MouseData(1, x, 10)
    ), both);
  }

  move(10);
  assert(state.isHovered && state.wasEntered);
  assert(host.systemUpdateRequests == 1);
  assert(host.sentEvents.length == 0);
  move(12);
  assert(host.systemUpdateRequests == 1);
  assert(host.sentEvents.length == 0);
  move(40);
  assert(!state.isHovered);
  assert(host.sentEvents.length == 0);

  // Disabled, then enabled again below a resting pointer.
  move(10);
  root.inputEnabled = false;
  input.refreshHover(both);
  assert(!state.isHovered);
  root.inputEnabled = true;
  input.refreshHover(both);
  assert(state.isHovered);

  // Moved away by a layout.
  VisibleWidgets moved = [
    VisibleWidget(child, RectF(100, 0, 50, 20), false, RectF.init),
  ];
  input.refreshHover(moved);
  assert(!state.isHovered);

  move(10);
  input.handleEventAndUpdateView(
    AppEvent(AppEvent.Kind.windowMouseLeave), both
  );
  assert(!state.isHovered);
  move(10);
  input.onWidgetReleased(root);
  assert(!state.isHovered);
}
