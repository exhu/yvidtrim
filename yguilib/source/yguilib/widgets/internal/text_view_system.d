/**
 * text_view_system.d - `TextViewSystem`: mouse selection and copy keys in
 * `TextViewComponent` texts, scrolling the enclosing `ScrollableArea` while
 * the pointer is dragged above or below it.
 */
module yguilib.widgets.internal.text_view_system;

import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.internal.common : absContentRect, hitTestTopmost;
import yguilib.render.render_types : PointF, RectF;
import yguilib.timers : invalidTimerId, TimerId, TimerMode;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.text_view_comp : TextViewComponent;
import yguilib.widgets.internal.layout_text : TextRange;
import yguilib.widgets.widget : isEffectivelyEnabled, Widget,
  WidgetUpdateScope;

package(yguilib):

/**
 * Selects text with the primary button: drag by characters, double click by
 * words, triple click by lines; Shift extends the selection.
 *
 * Ctrl+A selects all and Ctrl+C or Ctrl+Insert copies the selection while the
 * focused widget itself has the text view. They are taken in the capture
 * pass; a copy without a selection is not consumed.
 */
final class TextViewSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.capture | SystemPhase.event;
  }

  override void onUnregister() {
    endDrag();
    super.onUnregister();
  }

  /// Capture pass: records the modifiers for Shift+click and handles the
  /// keys of a focused text view.
  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (event.getKind() == AppEvent.Kind.keyDown ||
        event.getKind() == AppEvent.Kind.keyUp) {
      fKeyMods = event.getKeyData().mod;
    }
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (event.getKind() == AppEvent.Kind.keyDown && h !is null) {
      return handleKeyDown(event, h);
    }
    return SystemEventResult(false, false);
  }

  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    bool consumed = false;
    switch (event.getKind()) {
    case AppEvent.Kind.mouseButtonDown:
      consumed = handlePress(event.getMouse(), ctx);
      break;
    case AppEvent.Kind.mouseMotion:
      consumed = handleDrag(event.getMouse(), ctx);
      break;
    case AppEvent.Kind.mouseButtonUp:
      if (event.getMouse().button == primaryButton && fDragged !is null) {
        endDrag();
        consumed = true;
      }
      break;
    default:
      break;
    }
    return SystemEventResult(consumed, false);
  }

  override void onTimer(
    ref WidgetSystemContext ctx, TimerId id, float dt
  ) {
    if (id != fScrollTimer || fDragged is null) {
      return;
    }
    if (scrollTowardsPointer()) {
      extendToPointer(ctx);
    }
  }

  override void onWidgetReleased(Widget w) {
    if (w is fDragged) {
      endDrag();
    }
  }

private:
  Widget fDragged;
  /// The range selected by the press; a drag never shrinks below it.
  TextRange fOrigin;
  /// Clicks of the press: 1 characters, 2 words, 3 lines.
  int fClicks;
  PointF fPointer;
  ushort fKeyMods;
  TimerId fScrollTimer = invalidTimerId;

  static SystemEventResult handleKeyDown(
    in AppEvent event, WidgetSystemHost h
  ) {
    Widget w = h.getFocusedWidget();
    if (w is null || w.components.textView is null ||
        !isEffectivelyEnabled(w)) {
      return SystemEventResult(false, false);
    }
    auto comp = w.components.textView;
    if (selectAllChord.matchesKeyDown(event)) {
      const bool changed = comp.selectAll();
      if (changed) {
        w.update(WidgetUpdateScope.visuals);
      }
      return SystemEventResult(true, changed);
    }
    if (comp.hasSelection() && (copyChord.matchesKeyDown(event) ||
        copyInsertChord.matchesKeyDown(event))) {
      h.setClipboardText(comp.getSelectedText());
      return SystemEventResult(true, false);
    }
    return SystemEventResult(false, false);
  }

  bool handlePress(
    in AppEvent.MouseData m, ref WidgetSystemContext ctx
  ) {
    if (m.button != primaryButton) {
      return false;
    }
    fPointer = PointF(m.x, m.y);
    Widget w = textViewAt(fPointer, ctx);
    if (w is null) {
      return false;
    }
    auto comp = w.components.textView;
    const size_t index = indexAt(w, ctx);
    fDragged = w;
    fClicks = m.clicks;
    if ((fKeyMods & Keymod.shift) != 0 && m.clicks < 2) {
      const size_t anchor = comp.getAnchor();
      fOrigin = TextRange(anchor, anchor);
    } else {
      fOrigin = unitAt(comp, index);
    }
    applySelection(index);
    return true;
  }

  /// The text view selected by a press at `p`, or null.
  static Widget textViewAt(PointF p, ref WidgetSystemContext ctx) {
    auto hit = hitTestTopmost(ctx, p);
    if (hit.isNull) {
      return null;
    }
    Widget target = hit.get().widget;
    foreach_reverse (ref vw; ctx.visibleWidgets) {
      auto comp = vw.widget.components.textView;
      if (comp is null || !isEffectivelyEnabled(vw.widget)) {
        continue;
      }
      if ((comp.pressTarget !is null ? comp.pressTarget : vw.widget)
          is target) {
        return vw.widget;
      }
    }
    return null;
  }

  TextRange unitAt(TextViewComponent comp, size_t index) const {
    if (fClicks >= 3) {
      return comp.lineRangeAt(index);
    }
    return fClicks == 2
      ? comp.wordRangeAt(index) : TextRange(index, index);
  }

  /// Selects from the pressed unit to the unit at `index`.
  void applySelection(size_t index) {
    auto comp = fDragged.components.textView;
    const TextRange unit = unitAt(comp, index);
    const bool changed = unit.start < fOrigin.start
      ? comp.select(fOrigin.end, unit.start)
      : comp.select(fOrigin.start, unit.end);
    if (changed) {
      fDragged.update(WidgetUpdateScope.visuals);
    }
  }

  size_t indexAt(Widget w, ref WidgetSystemContext ctx) {
    const RectF content = absContentRect(w);
    return w.components.textView.indexFromPoint(
      ctx.renderer,
      PointF(fPointer.x - content.x, fPointer.y - content.y),
      content.width
    );
  }

  bool handleDrag(
    in AppEvent.MouseData m, ref WidgetSystemContext ctx
  ) {
    if (fDragged is null) {
      return false;
    }
    if ((m.state & primaryButtonMask) == 0 || fDragged.getReleased()) {
      // The release was missed.
      endDrag();
      return false;
    }
    fPointer = PointF(m.x, m.y);
    extendToPointer(ctx);
    updateScrollTimer();
    return true;
  }

  void extendToPointer(ref WidgetSystemContext ctx) {
    applySelection(indexAt(fDragged, ctx));
  }

  /// The closest ancestor of `w` that scrolls, or null.
  static Widget scrollerOf(Widget w) {
    for (Widget p = w.getParent(); p !is null; p = p.getParent()) {
      if (p.components.scrollableArea !is null) {
        return p;
      }
    }
    return null;
  }

  /// Signed distance of the pointer above or below the view `area`.
  float overshoot(Widget area) const {
    const RectF view = absContentRect(area);
    if (fPointer.y < view.y) {
      return fPointer.y - view.y;
    }
    const float bottom = view.y + view.height;
    return fPointer.y > bottom ? fPointer.y - bottom : 0.0f;
  }

  void updateScrollTimer() {
    Widget area = scrollerOf(fDragged);
    if (area is null || overshoot(area) == 0.0f) {
      stopScrollTimer();
    } else if (fScrollTimer == invalidTimerId && host !is null) {
      fScrollTimer = host.startSystemTimer(
        this, scrollIntervalMs, TimerMode.repeat
      );
    }
  }

  /// Scrolls by a step growing with the distance. Returns true if it moved.
  bool scrollTowardsPointer() {
    import std.algorithm.comparison : clamp, max;

    Widget area = scrollerOf(fDragged);
    if (area is null) {
      return false;
    }
    auto sa = area.components.scrollableArea;
    const float maxY = max(
      0.0f, sa.getContentSize().y - sa.getViewportSize().y
    );
    const float y = clamp(
      sa.offset.y + overshoot(area) * scrollGain, 0.0f, maxY
    );
    if (y == sa.offset.y) {
      return false;
    }
    // The text moves now; `ScrollSystem` settles it at the next layout.
    fDragged.rect.y -= y - sa.offset.y;
    sa.offset.y = y;
    area.update(WidgetUpdateScope.layout);
    return true;
  }

  void stopScrollTimer() {
    if (fScrollTimer != invalidTimerId && host !is null) {
      host.stopTimer(fScrollTimer);
    }
    fScrollTimer = invalidTimerId;
  }

  void endDrag() {
    stopScrollTimer();
    fDragged = null;
  }
}

private:

enum selectAllChord = KeyChord(Keycode.a, Scancode.a, Keymod.ctrl);
enum copyChord = KeyChord(Keycode.c, Scancode.c, Keymod.ctrl);
enum copyInsertChord = KeyChord(Keycode.insert, Scancode.insert, Keymod.ctrl);
enum ubyte primaryButton = 1;
enum uint primaryButtonMask = 1;
enum uint scrollIntervalMs = 30;
/// Part of the overshoot scrolled per timer tick.
enum float scrollGain = 0.5f;

version (unittest) {
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost, WidgetFixture;
  import yguilib.widgets.visible : VisibleWidget;

  AppEvent mouseEv(
    AppEvent.Kind kind, float x, float y, ubyte clicks, uint state
  ) {
    AppEvent.MouseData m;
    m.x = x;
    m.y = y;
    m.button = primaryButton;
    m.clicks = clicks;
    m.state = state;
    return AppEvent.mouseEvent(kind, m);
  }

  /// A 100 x 40 scrolling box over 10 rows of 20, measuring 10 per byte.
  private final class ViewFixture {
    WidgetFixture fix;
    MockWidgetSystemHost host;
    TextViewSystem sys;
    WidgetSystemContext ctx;
    Widget box, area, text;

    this() {
      import yguilib.widgets.scroll_comp : ScrollableArea;

      fix = new WidgetFixture();
      host = new MockWidgetSystemHost();
      sys = new TextViewSystem();
      sys.onRegister(host);
      box = fix.makeWidget(null, RectF(0, 0, 100, 40));
      box.handleInput = true;
      area = fix.makeWidget(box, RectF(0, 0, 100, 40));
      area.components.scrollableArea = new ScrollableArea();
      text = fix.makeWidget(area, RectF(0, 0, 100, 200));
      auto comp = new TextViewComponent();
      comp.measurer = (string s) => s.length * 10.0f;
      comp.pressTarget = box;
      comp.setText("ab cd\nef gh\nij");
      text.components.textView = comp;
      ctx.host = host;
      ctx.visibleWidgets = [
        VisibleWidget(box, RectF(0, 0, 100, 40), false, RectF.init),
        VisibleWidget(text, RectF(0, 0, 100, 40), false, RectF.init)
      ];
    }

    string selected() {
      return text.components.textView.getSelectedText();
    }

    void press(float x, float y, ubyte clicks) {
      sys.handleEvent(mouseEv(
        AppEvent.Kind.mouseButtonDown, x, y, clicks, 0
      ), ctx);
    }

    void drag(float x, float y) {
      sys.handleEvent(mouseEv(
        AppEvent.Kind.mouseMotion, x, y, 0, primaryButtonMask
      ), ctx);
    }

    void release() {
      sys.handleEvent(mouseEv(
        AppEvent.Kind.mouseButtonUp, 0, 0, 1, 0
      ), ctx);
    }
  }
}

unittest {
  auto f = new ViewFixture();

  // Drag by characters, across rows and back before the press.
  f.press(10, 5, 1);
  f.drag(20, 25);
  assert(f.selected() == "b cd\nef");
  f.drag(0, 5);
  assert(f.selected() == "a");
  f.release();
  f.drag(50, 5);
  assert(f.selected() == "a");

  // Words, keeping the pressed one while dragging back.
  f.press(35, 25, 2);
  assert(f.selected() == "gh");
  f.drag(5, 25);
  assert(f.selected() == "ef gh");
  f.release();

  // Lines.
  f.press(10, 5, 3);
  assert(f.selected() == "ab cd");
  f.release();
}

// Ctrl+A and Ctrl+C on a focused text view.
unittest {
  import yguilib.events.keyboard : Keycode, Scancode;

  auto f = new ViewFixture();

  bool key(Keycode kc, Scancode sc, ushort mods) {
    return f.sys.handleCaptureEvent(AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, kc, sc, mods, false)
    ), f.ctx).consumed;
  }

  bool selectAll() {
    return key(Keycode.a, Scancode.a, Keymod.lctrl);
  }

  bool copy() {
    return key(Keycode.c, Scancode.c, Keymod.rctrl);
  }

  // Not focused, or the focus on the box around the text: left alone.
  assert(!selectAll());
  f.host.focusWidget(f.box);
  assert(!selectAll() && !copy());

  f.host.focusWidget(f.text);
  assert(!copy());
  assert(f.host.getClipboardText() is null);
  assert(!key(Keycode.a, Scancode.a, Keymod.none));
  assert(selectAll());
  assert(f.selected() == "ab cd\nef gh\nij");
  assert(copy());
  assert(f.host.getClipboardText() == "ab cd\nef gh\nij");

  f.press(10, 5, 2);
  f.release();
  assert(key(Keycode.insert, Scancode.insert, Keymod.lctrl));
  assert(f.host.getClipboardText() == "ab");
}
