module yguilib.widgets.internal.focus_system;

package(yguilib):

import yguilib.internal.allochelpers : ReusableArray;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.render.render_types : PointF;
import yguilib.internal.common : scopeRootFromRoot;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.input_comp : Focus;
import yguilib.widgets.internal.key_events_system : capturesAnyKey;
import yguilib.widgets.system : SystemEventResult, SystemPhase,
  WidgetSystem, WidgetSystemContext;
import yguilib.widgets.visible : VisibleWidget, VisibleWidgets;
import yguilib.widgets.widget_view : passViewEvent;

/**
 * Keyboard focus. The focus tree comes from the widget tree: `Focus`
 * components mark focusable widgets, `Focus.focusRoot` starts a group and
 * the last active `Focus.modalRoot` sets the scope (see `Focus`).
 *
 * - Tab / Shift+Tab (repeats allowed) cycle inside the focused group.
 * - F6 / Shift+F6 move to the next/previous non-empty group and restore
 *   its last focused member.
 * - Members with `Focus.noTabStop` are left out of both cycles.
 * - These keys are handled in the capture pass (before controllers), unless
 *   the focus is inside a `KeyEvents` that captures `KeyEvents.anyKey`.
 * - A mouse button press focuses the nearest focusable ancestor-or-self
 *   of the topmost hit widget (not consumed).
 *
 * Focus changes keep `Focus.focused` in sync, send `Focus.focusIn` /
 * `Focus.focusOut` view events and mark both widgets for redraw. Key events
 * are not routed to the focused widget here: consumers
 * (`KeyActivationSystem`, `ScrollableTextBox`) read `getFocusedWidget()`, and
 * `FocusRingSystem` draws the ring while `getFocusVisible()`.
 * `Widget.handleInput` (hittable/blocking) affects pointer input only.
 */
final class FocusSystem : WidgetSystem {
  // TODO needs to cache widgets to map distance, detect which widget is
  // next/prev in focusing for convenient arrow/gamepad navigation

  this() nothrow @safe {
  }

  override int getPriority() const nothrow @safe {
    return focusSystemPriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.capture | SystemPhase.event | SystemPhase.preLayout;
  }

  /// Capture pass: Tab/Shift+Tab/F6/Shift+F6 (consumed, before app
  /// shortcuts); other keyboard events only drop a stale focus first.
  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (!event.isKeyboardEvent()) {
      return SystemEventResult(false, false);
    }
    rememberRoot(ctx.root);
    if (host !is null && host.getCapturedWidget() !is null) {
      return handleCapturedKeyEvent(event);
    }
    const FocusKeyAction action = focusKeyActionFromEvent(event);
    if (fFocused is null && action == FocusKeyAction.none) {
      return SystemEventResult(false, false);
    }
    tree.rebuildFromRoot(treeRootForWidget(fFocused));
    bool changed = dropInvalidFocus();
    if (action != FocusKeyAction.none && !isAnyKeyCaptured()) {
      changed = runKeyAction(action) || changed;
      return SystemEventResult(true, changed);
    }
    return SystemEventResult(false, changed);
  }

  /// Bubble pass: a mouse button press focuses the hit widget (not
  /// consumed).
  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (event.getKind() != AppEvent.Kind.mouseButtonDown) {
      return SystemEventResult(false, false);
    }
    if (host !is null && host.getCapturedWidget() !is null) {
      return SystemEventResult(false, false);
    }
    rememberRoot(ctx.root);
    tree.rebuildFromRoot(treeRootForWidget(fFocused));
    bool changed = dropInvalidFocus();
    changed = focusFromPointer(event, ctx.visibleWidgets) || changed;
    return SystemEventResult(false, changed);
  }

  /// Clears focus from a widget that stopped being focusable or left the
  /// scope since the last event.
  override void preLayout(ref WidgetSystemContext ctx) {
    rememberRoot(ctx.root);
    if (fFocused is null) {
      return;
    }
    tree.rebuildFromRoot(treeRootForWidget(fFocused));
    dropInvalidFocus();
  }

  /// Forgets `w` (focus, group memory, stored root). No focusOut event is
  /// sent for a released widget.
  override void onWidgetReleased(Widget w) {
    if (w is null) {
      return;
    }
    memory.compact((const ref GroupMemory m) =>
      m.groupRoot !is w && m.member !is w);
    tree.clear();
    if (w is fLastRoot) {
      fLastRoot = null;
    }
    if (w is fFocused) {
      if (w.components.focus !is null) {
        w.components.focus.focused = false;
        w.components.focus.focusVisible = false;
      }
      fFocused = null;
      fFocusVisible = false;
      markForRepaint(w);
      if (onFocusChanged !is null) {
        onFocusChanged();
      }
    }
  }

  /// Focuses `w` as focus-visible. A no-op with a trace log when `w` is not
  /// focusable in the current scope.
  void focusWidget(Widget w) {
    assert(w !is null);
    tree.rebuildFromRoot(treeRootForWidget(w));
    const ptrdiff_t idx = tree.memberIndexOf(w);
    if (idx < 0) {
      import std.logger : tracef;

      tracef("focusWidget: '%s' (uId %d) is not focusable in scope",
        w.name, w.uId);
      return;
    }
    focusMemberAt(idx, true);
  }

  /// Focuses the remembered or first member of the group named `name`.
  /// Returns false if the group is not in scope or has no members, or when
  /// no window root is known yet (no event or frame and no focus so far).
  bool focusGroupWithName(string name) {
    tree.rebuildFromRoot(treeRootForWidget(fFocused));
    const ptrdiff_t g = tree.groupIndexWithName(name);
    if (g < 0 || tree.groups[g].memberCount == 0) {
      return false;
    }
    focusMemberAt(rememberedOrFirstMember(g), true);
    return true;
  }

  /// Returns the focused widget, or null when none is focused.
  Widget getFocusedWidget() {
    return fFocused;
  }

  /// Removes focus (sends focusOut). No-op when nothing is focused.
  void clearFocus() {
    changeFocus(null, null, false);
  }

  /// True after keyboard or API focus, false after mouse focus or when
  /// nothing is focused.
  bool getFocusVisible() const nothrow @safe {
    return fFocusVisible;
  }

private:
  SystemEventResult handleCapturedKeyEvent(in AppEvent event) {
    if (event.getKind() != AppEvent.Kind.keyDown || event.getKeyData().repeat) {
      return SystemEventResult(false, false);
    }
    const KeyChord plainEsc = KeyChord(
      Keycode.escape, Scancode.escape, Keymod.none
    );
    if (plainEsc.matchesKeyDown(event)) {
      host.leaveCapturedMode();
      return SystemEventResult(true, true);
    }
    const FocusKeyAction action = focusKeyActionFromEvent(event);
    if (action == FocusKeyAction.nextGroup ||
        action == FocusKeyAction.prevGroup) {
      host.leaveCapturedMode();
      tree.rebuildFromRoot(treeRootForWidget(fFocused));
      dropInvalidFocus();
      runKeyAction(action);
      return SystemEventResult(true, true);
    }
    return SystemEventResult(false, false);
  }

  /// True if the `KeyEvents` around the focused widget take every key.
  bool isAnyKeyCaptured() {
    return fFocused !is null && capturesAnyKey(
      fFocused, scopeRootFromRoot(treeRootForWidget(fFocused))
    );
  }

  void rememberRoot(Widget root) {
    if (root !is null) {
      fLastRoot = root;
    }
  }

  /// Returns the last event root, else the top ancestor of `w`; null when
  /// both are unknown. `w` is allowed to be null.
  Widget treeRootForWidget(Widget w) {
    if (fLastRoot !is null || w is null) {
      return fLastRoot;
    }
    Widget top = w;
    while (top.getParent() !is null) {
      top = top.getParent();
    }
    return top;
  }

  /// Clears focus if the focused widget is not a member of `tree`.
  bool dropInvalidFocus() {
    if (fFocused is null || tree.memberIndexOf(fFocused) >= 0) {
      return false;
    }
    return changeFocus(null, null, false);
  }

  bool runKeyAction(FocusKeyAction action) {
    final switch (action) {
    case FocusKeyAction.none:
      return false;
    case FocusKeyAction.nextMember:
      return stepMember(true);
    case FocusKeyAction.prevMember:
      return stepMember(false);
    case FocusKeyAction.nextGroup:
      return stepGroup(true);
    case FocusKeyAction.prevGroup:
      return stepGroup(false);
    }
  }

  bool stepMember(bool forward) {
    const ptrdiff_t cur = getFocusedMemberIndex();
    const ptrdiff_t next = cur < 0
      ? tree.getInitialMemberIndex()
      : tree.memberStepInGroup(cur, forward);
    if (next < 0) {
      return false;
    }
    return focusMemberAt(next, true);
  }

  bool stepGroup(bool forward) {
    const ptrdiff_t cur = getFocusedMemberIndex();
    const ptrdiff_t curGroup = cur < 0
      ? -1
      : cast(ptrdiff_t) tree.members[cur].groupIndex;
    const ptrdiff_t g = tree.groupStep(curGroup, forward);
    if (g < 0) {
      return false;
    }
    return focusMemberAt(rememberedOrFirstMember(g), true);
  }

  bool focusFromPointer(in AppEvent event, VisibleWidgets widgets) {
    const PointF p = PointF(event.getMouse().x, event.getMouse().y);
    for (Widget w = topmostHitWidget(widgets, p); w !is null; w =
        w.getParent()) {
      const ptrdiff_t idx = tree.memberIndexOf(w);
      if (idx >= 0) {
        return focusMemberAt(idx, false);
      }
    }
    return false;
  }

  ptrdiff_t getFocusedMemberIndex() {
    return fFocused is null ? -1 : tree.memberIndexOf(fFocused);
  }

  ptrdiff_t rememberedOrFirstMember(size_t g) {
    Widget remembered = rememberedMember(tree.groups[g].root);
    if (remembered !is null) {
      const ptrdiff_t idx = tree.memberIndexOf(remembered);
      if (idx >= 0 && tree.members[idx].groupIndex == g) {
        return idx;
      }
    }
    return tree.firstMemberInGroup(g);
  }

  bool focusMemberAt(size_t idx, bool visible) {
    Widget w = tree.members[idx].widget;
    Widget groupRoot = tree.groups[tree.members[idx].groupIndex].root;
    return changeFocus(w, groupRoot, visible);
  }

  /// Moves focus to `w` (null clears it) remembered for `groupRoot` (null
  /// when `w` is null). Returns true if focus or its visibility changed.
  bool changeFocus(Widget w, Widget groupRoot, bool visible) {
    const bool newVisible = w !is null && visible;
    if (w is fFocused) {
      if (newVisible == fFocusVisible) {
        return false;
      }
      fFocusVisible = newVisible;
      showFocusVisible(w);
      markForRepaint(w);
      return true;
    }
    Widget old = fFocused;
    fFocused = w;
    fFocusVisible = newVisible;
    if (old !is null) {
      notifyFocusChange(old, false);
      showFocusVisible(old);
      markForRepaint(old);
    }
    if (w !is null) {
      if (w.components.focus is null || !w.components.focus.noTabStop) {
        rememberMember(groupRoot, w);
      }
      notifyFocusChange(w, true);
      showFocusVisible(w);
      markForRepaint(w);
    }
    if (onFocusChanged !is null) {
      onFocusChanged();
    }
    return true;
  }

  /// Optional callback invoked whenever `fFocused` changes. Allowed to be
  /// null for standalone tests.
  package(yguilib) void delegate() onFocusChanged;

  /// Copies the focus visibility of `w` to its `Focus`.
  void showFocusVisible(Widget w) {
    if (w.components.focus !is null) {
      w.components.focus.focusVisible = w is fFocused && fFocusVisible;
    }
  }

  void notifyFocusChange(Widget w, bool focusIn) {
    Focus f = w.components.focus;
    if (w.getReleased() || f is null) {
      return;
    }
    f.focused = focusIn;
    const EventId eventId = focusIn ? f.focusIn : f.focusOut;
    if (!eventId.isNull && host !is null) {
      passViewEvent(host, w, ViewAppEventBuilder(eventId).widget(w).build());
    }
  }

  /// Marks `w` (allowed to be null) for redraw so the focus ring follows
  /// the change; marks the last root instead when `w` is released or
  /// detached from it (its ring must still be erased).
  void markForRepaint(Widget w) {
    if (w is null) {
      return;
    }
    if (!w.getReleased()) {
      w.update(WidgetUpdateScope.visuals);
    }
    if (fLastRoot !is null && fLastRoot !is w &&
        (w.getReleased() || !w.isChildOf(fLastRoot))) {
      fLastRoot.update(WidgetUpdateScope.visuals);
    }
  }

  void rememberMember(Widget groupRoot, Widget member) {
    assert(groupRoot !is null);
    foreach (ref m; memory[]) {
      if (m.groupRoot is groupRoot) {
        m.member = member;
        return;
      }
    }
    memory.push(GroupMemory(groupRoot, member));
  }

  /// Returns the last focused member of `groupRoot`'s group, or null.
  Widget rememberedMember(Widget groupRoot) {
    foreach (ref m; memory[]) {
      if (m.groupRoot is groupRoot) {
        return m.member;
      }
    }
    return null;
  }

  /// Focused widget; null when none.
  Widget fFocused;
  bool fFocusVisible = false;
  /// Root of the last event or preLayout context; null when unknown.
  Widget fLastRoot;
  FocusTree tree;
  ReusableArray!GroupMemory memory;
}

private:

/// Focus navigation requested by a key event.
enum FocusKeyAction {
  none,
  nextMember,
  prevMember,
  nextGroup,
  prevGroup,
}

/// Returns the action of a Tab/F6 key down (with optional Shift only).
FocusKeyAction focusKeyActionFromEvent(in AppEvent event) {
  if (event.getKind() != AppEvent.Kind.keyDown) {
    return FocusKeyAction.none;
  }
  const AppEvent.KeyData k = event.getKeyData();
  if ((k.mod & (Keymod.ctrl | Keymod.alt | Keymod.gui)) != 0) {
    return FocusKeyAction.none;
  }
  const bool shift = (k.mod & Keymod.shift) != 0;
  if (k.key == Keycode.tab || k.scancode == Scancode.tab) {
    return shift ? FocusKeyAction.prevMember : FocusKeyAction.nextMember;
  }
  if (k.key == Keycode.f6 || k.scancode == Scancode.f6) {
    return shift ? FocusKeyAction.prevGroup : FocusKeyAction.nextGroup;
  }
  return FocusKeyAction.none;
}

/// Returns the topmost widget with `handleInput` containing `p` (the
/// InputSystem hit rule), or null.
Widget topmostHitWidget(VisibleWidgets widgets, PointF p) {
  foreach_reverse (ref VisibleWidget vw; widgets) {
    if (vw.widget.handleInput && vw.containsPoint(p)) {
      return vw.widget;
    }
  }
  return null;
}

/// Last focused member of a group, keyed by the group root widget.
struct GroupMemory {
  Widget groupRoot;
  Widget member;
}

/// One focus group: its root widget and its number of focusable members.
struct FocusGroup {
  Widget root;
  size_t memberCount;
}

/// True when the focus cycles stop at `w`, which must have a `Focus`.
bool isTabStop(const Widget w) {
  return !w.components.focus.noTabStop;
}

/// A focusable widget and the index of its group in `FocusTree.groups`.
struct FocusMember {
  Widget widget;
  size_t groupIndex;
}

/**
 * Focus groups and focusable members of one scope, both in pre-order.
 * Buffers are reused between rebuilds (no GC allocations once warmed up).
 */
struct FocusTree {
  ReusableArray!FocusGroup groups;
  ReusableArray!FocusMember members;

  /// Rebuilds from the scope of window root `root` (allowed to be null:
  /// the tree becomes empty).
  void rebuildFromRoot(Widget root) {
    clear();
    Widget scopeRoot = scopeRootFromRoot(root);
    if (scopeRoot !is null) {
      visit(scopeRoot, 0, true);
    }
  }

  void clear() {
    groups.clear();
    members.clear();
  }

  /// Returns the member index of `w` (allowed to be null), or -1.
  ptrdiff_t memberIndexOf(const Widget w) const {
    foreach (i, ref m; members[]) {
      if (m.widget is w) {
        return i;
      }
    }
    return -1;
  }

  /// Returns the index of the group whose root has `focusGroupName ==
  /// name`, or -1 (also for an empty name).
  ptrdiff_t groupIndexWithName(string name) const {
    if (name.length == 0) {
      return -1;
    }
    foreach (i, ref g; groups[]) {
      const Focus f = g.root.components.focus;
      if (f !is null && f.focusGroupName == name) {
        return i;
      }
    }
    return -1;
  }

  /// Returns the index of the first tab stop of group `g`, or -1.
  ptrdiff_t firstMemberInGroup(size_t g) const {
    foreach (i, ref m; members[]) {
      if (m.groupIndex == g && isTabStop(m.widget)) {
        return i;
      }
    }
    return -1;
  }

  /// Returns the next/previous tab stop of the group of member `idx`,
  /// wrapping (`idx` itself when it is the only one); -1 when there is none.
  ptrdiff_t memberStepInGroup(size_t idx, bool forward) const {
    const size_t n = members.length;
    const size_t g = members[idx].groupIndex;
    size_t i = idx;
    foreach (_; 0 .. n) {
      i = forward ? (i + 1) % n : (i + n - 1) % n;
      if (members[i].groupIndex == g && isTabStop(members[i].widget)) {
        return i;
      }
    }
    return -1;
  }

  /// Returns the next/previous non-empty group after group `g` (-1 = none:
  /// start from the first/last), wrapping; -1 when all groups are empty.
  ptrdiff_t groupStep(ptrdiff_t g, bool forward) const {
    const ptrdiff_t n = groups.length;
    ptrdiff_t i = g >= 0 ? g : (forward ? -1 : n);
    foreach (_; 0 .. n) {
      i = forward ? (i + 1) % n : (i - 1 + n) % n;
      if (groups[i].memberCount > 0) {
        return i;
      }
    }
    return -1;
  }

  /// Returns the member marked `Focus.focused`, else the first member of
  /// the first non-empty group, else -1.
  ptrdiff_t getInitialMemberIndex() const {
    foreach (i, ref m; members[]) {
      if (m.widget.components.focus.focused) {
        return i;
      }
    }
    const ptrdiff_t g = groupStep(-1, true);
    return g < 0 ? -1 : firstMemberInGroup(g);
  }

private:
  /// Adds `w` and its visible, enabled subtree; `groupStart` marks the scope
  /// root.
  void visit(Widget w, size_t groupIndex, bool groupStart) {
    if (w.getReleased() || !w.visible || !w.inputEnabled) {
      return;
    }
    Focus f = w.components.focus;
    size_t g = groupIndex;
    if (groupStart || (f !is null && f.focusRoot)) {
      groups.push(FocusGroup(w, 0));
      g = groups.length - 1;
    }
    if (f !is null && !f.skip) {
      members.push(FocusMember(w, g));
      if (!f.noTabStop) {
        groups[g].memberCount++;
      }
    }
    foreach (child; w.getChildren()) {
      visit(child, g, false);
    }
  }
}

version (unittest) {
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost, WidgetFixture;

  /// Headless FocusSystem harness with a mock host and a 400x400 root.
  final class FocusTestBed {
    this() {
      fix = new WidgetFixture();
      host = new MockWidgetSystemHost();
      fs = new FocusSystem();
      fs.onRegister(host);
      root = fix.makeRootWithSize(400, 400);
    }

    /// Adds a focusable child of `parent` at `rect`.
    Widget focusable(Widget parent, RectF rect) {
      Widget w = fix.makeChildWithRect(parent, rect);
      w.components.focus = new Focus();
      return w;
    }

    /// Adds a skipped `focusRoot` child of `parent` (a group).
    Widget group(Widget parent) {
      Widget w = focusable(parent, RectF(0, 0, 10, 10));
      w.components.focus.focusRoot = true;
      w.components.focus.skip = true;
      return w;
    }

    WidgetSystemContext getContext() {
      WidgetSystemContext ctx;
      ctx.host = host;
      ctx.root = root;
      ctx.visibleWidgets = visible;
      return ctx;
    }

    SystemEventResult send(AppEvent ev) {
      WidgetSystemContext ctx = getContext();
      const SystemEventResult cap = fs.handleCaptureEvent(ev, ctx);
      if (cap.consumed) {
        return cap;
      }
      const SystemEventResult res = fs.handleEvent(ev, ctx);
      return SystemEventResult(
        res.consumed, res.requestPipelinePass || cap.requestPipelinePass
      );
    }

    /// Sends a key down and returns the focused widget afterwards.
    Widget key(Keycode kc, Scancode sc, ushort mod) {
      const SystemEventResult res = send(AppEvent.keyEvent(
        AppEvent.Kind.keyDown, AppEvent.KeyData(1, kc, sc, mod, false)
      ));
      assert(res.consumed);
      return fs.getFocusedWidget();
    }

    Widget tab() {
      return key(Keycode.tab, Scancode.tab, Keymod.none);
    }

    Widget shiftTab() {
      return key(Keycode.tab, Scancode.tab, Keymod.lshift);
    }

    Widget f6() {
      return key(Keycode.f6, Scancode.f6, Keymod.none);
    }

    Widget shiftF6() {
      return key(Keycode.f6, Scancode.f6, Keymod.rshift);
    }

    /// Sends a left button press at (`x`, `y`); returns the focused widget.
    Widget click(float x, float y) {
      const SystemEventResult res = send(AppEvent.mouseEvent(
        AppEvent.Kind.mouseButtonDown,
        AppEvent.MouseData(1, x, y, 0, 0, 0, 1, true, 1)
      ));
      assert(!res.consumed);
      return fs.getFocusedWidget();
    }

    void runPreLayout() {
      WidgetSystemContext ctx = getContext();
      fs.preLayout(ctx);
    }

    EventId[] getSentEventIds() {
      EventId[] ids;
      foreach (ref ev; host.sentEvents) {
        ids ~= ev.getView().id;
      }
      return ids;
    }

    WidgetFixture fix;
    MockWidgetSystemHost host;
    FocusSystem fs;
    Widget root;
    VisibleWidget[] visible;
  }
}

// Priority, phases, and ignored events without focus.
unittest {
  auto fs = new FocusSystem();
  assert(fs.getPriority() == WidgetSystem.focusSystemPriority);
  assert(fs.getPhases() == (SystemPhase.capture | SystemPhase.event |
    SystemPhase.preLayout));

  WidgetSystemContext ctx;
  AppEvent ev;
  auto res = fs.handleEvent(ev, ctx);
  assert(!res.consumed);
  assert(!res.requestPipelinePass);
  assert(fs.getFocusedWidget() is null);
  assert(!fs.getFocusVisible());
}

// Key mapping: Tab/F6 with optional Shift; other modifiers are ignored.
unittest {
  AppEvent keyDown(Keycode kc, Scancode sc, ushort mod, bool repeat) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, kc, sc, mod, repeat)
    );
  }

  alias A = FocusKeyAction;
  assert(focusKeyActionFromEvent(keyDown(Keycode.tab, Scancode.tab, 0,
    false)) == A.nextMember);
  assert(focusKeyActionFromEvent(keyDown(Keycode.tab, Scancode.tab,
    Keymod.lshift, true)) == A.prevMember);
  assert(focusKeyActionFromEvent(keyDown(Keycode.tab, Scancode.tab,
    Keymod.lctrl, false)) == A.none);
  assert(focusKeyActionFromEvent(keyDown(Keycode.tab, Scancode.tab,
    Keymod.lalt | Keymod.lshift, false)) == A.none);
  assert(focusKeyActionFromEvent(keyDown(Keycode.f6, Scancode.f6,
    Keymod.num, false)) == A.nextGroup);
  assert(focusKeyActionFromEvent(keyDown(Keycode.f6, Scancode.f6,
    Keymod.rshift, false)) == A.prevGroup);
  assert(focusKeyActionFromEvent(keyDown(Keycode.a, Scancode.a, 0,
    false)) == A.none);
  assert(focusKeyActionFromEvent(AppEvent.keyEvent(AppEvent.Kind.keyUp,
    AppEvent.KeyData(1, Keycode.tab, Scancode.tab, 0, false))) == A.none);
}

// Nested groups, wrapping in both directions, and F6 with group memory.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget a = tb.focusable(tb.root, r);
  Widget g1 = tb.group(tb.root);
  Widget b = tb.focusable(g1, r);
  Widget c = tb.focusable(g1, r);
  Widget g2 = tb.group(g1);
  Widget d = tb.focusable(g2, r);
  Widget e = tb.focusable(g1, r);
  Widget f = tb.focusable(tb.root, r);

  // Root group: a, f; g1: b, c, e; g2: d.
  assert(tb.tab() is a);
  assert(tb.tab() is f);
  assert(tb.tab() is a);
  assert(tb.shiftTab() is f);
  assert(tb.f6() is b);
  assert(tb.tab() is c);
  assert(tb.tab() is e);
  assert(tb.tab() is b);
  assert(tb.shiftTab() is e);
  assert(tb.f6() is d);
  assert(tb.tab() is d);
  assert(tb.shiftTab() is d);
  // Wraps to the root group and restores its last member.
  assert(tb.f6() is f);
  assert(tb.f6() is e);
  assert(tb.shiftF6() is f);
  assert(tb.shiftF6() is d);
  assert(tb.shiftF6() is e);
}

// Pure traversal helpers on a tree without a FocusSystem.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget g1 = tb.group(tb.root);
  Widget emptyGroup = tb.group(tb.root);
  Widget a = tb.focusable(g1, r);
  Widget b = tb.focusable(g1, r);
  Widget c = tb.focusable(tb.root, r);

  FocusTree tree;
  tree.rebuildFromRoot(tb.root);
  assert(tree.groups.length == 3);
  assert(tree.groups[0].root is tb.root);
  assert(tree.groups[1].root is g1);
  assert(tree.groups[2].root is emptyGroup);
  assert(tree.groups[2].memberCount == 0);
  assert(tree.members.length == 3);
  assert(tree.members[0].widget is a);
  assert(tree.members[2].widget is c);
  assert(tree.members[2].groupIndex == 0);
  assert(tree.memberStepInGroup(0, true) == 1);
  assert(tree.memberStepInGroup(0, false) == 1);
  assert(tree.memberStepInGroup(2, true) == 2);
  assert(tree.groupStep(1, true) == 0);
  assert(tree.groupStep(0, false) == 1);
  assert(tree.groupStep(-1, false) == 1);
  assert(tree.getInitialMemberIndex() == 2);
  assert(scopeRootFromRoot(tb.root) is tb.root);
  assert(scopeRootFromRoot(null) is null);
  tree.rebuildFromRoot(null);
  assert(tree.members.length == 0);
  assert(tree.groupStep(-1, true) == -1);
  assert(b !is null);
}

// Skipped, hidden (also through an ancestor), and disabled widgets.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget a = tb.focusable(tb.root, r);
  Widget skipped = tb.focusable(tb.root, r);
  skipped.components.focus.skip = true;
  Widget hidden = tb.focusable(tb.root, r);
  hidden.visible = false;
  Widget disabled = tb.focusable(tb.root, r);
  disabled.inputEnabled = false;
  Widget hiddenParent = tb.fix.makeChildWithRect(tb.root, r);
  hiddenParent.visible = false;
  tb.focusable(hiddenParent, r);
  Widget b = tb.focusable(tb.root, r);

  assert(tb.tab() is a);
  assert(tb.tab() is b);
  assert(tb.tab() is a);
  assert(tb.shiftTab() is b);
}

// `noTabStop`: focused by a press or the API, skipped by Tab and F6.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget g1 = tb.group(tb.root);
  Widget text = tb.focusable(g1, r);
  text.components.focus.noTabStop = true;
  text.handleInput = true;
  Widget a = tb.focusable(g1, r);
  Widget b = tb.focusable(g1, r);
  Widget g2 = tb.group(tb.root);
  Widget c = tb.focusable(g2, r);
  Widget textOnly = tb.group(tb.root);
  Widget lone = tb.focusable(textOnly, r);
  lone.components.focus.noTabStop = true;
  tb.visible = [VisibleWidget(text, r, false, RectF.init)];

  assert(tb.tab() is a);
  assert(tb.tab() is b);
  assert(tb.tab() is a);
  assert(tb.click(5, 5) is text);
  assert(!tb.fs.getFocusVisible());
  assert(tb.tab() is a);
  assert(tb.click(5, 5) is text);
  assert(tb.shiftTab() is b);
  assert(tb.click(5, 5) is text);
  // F6 restores the last tab stop, and skips a group without one.
  assert(tb.f6() is c);
  assert(tb.f6() is b);
  tb.fs.focusWidget(lone);
  assert(tb.fs.getFocusedWidget() is lone);
  assert(tb.tab() is lone);
}

// Initial `Focus.focused` marker and flag sync.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget a = tb.focusable(tb.root, r);
  Widget b = tb.focusable(tb.root, r);
  b.components.focus.focused = true;

  assert(tb.tab() is b);
  assert(tb.tab() is a);
  assert(a.components.focus.focused);
  assert(!b.components.focus.focused);
  tb.fs.clearFocus();
  assert(tb.fs.getFocusedWidget() is null);
  assert(!a.components.focus.focused);
  assert(!tb.fs.getFocusVisible());
}

// Modal scope: showing/hiding or disabling a modalRoot switches the scope.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget a = tb.focusable(tb.root, r);
  Widget dlg = tb.group(tb.root);
  dlg.components.focus.modalRoot = true;
  dlg.visible = false;
  Widget d1 = tb.focusable(dlg, r);
  Widget d2 = tb.focusable(dlg, r);

  assert(tb.tab() is a);
  dlg.visible = true;
  tb.runPreLayout();
  assert(tb.fs.getFocusedWidget() is null);
  assert(tb.tab() is d1);
  assert(tb.tab() is d2);
  assert(tb.tab() is d1);
  assert(tb.f6() is d1);
  // Focusing outside the modal scope is refused.
  tb.fs.focusWidget(a);
  assert(tb.fs.getFocusedWidget() is d1);

  // A disabled modal root is inactive.
  dlg.inputEnabled = false;
  assert(tb.tab() is a);
  dlg.inputEnabled = true;
  assert(tb.tab() is d1);
  dlg.visible = false;
  assert(tb.tab() is a);
}

// A hidden or disabled group root removes its whole subtree.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget a = tb.focusable(tb.root, r);
  Widget g = tb.group(tb.root);
  Widget b = tb.focusable(g, r);
  Widget nested = tb.group(g);
  tb.focusable(nested, r);

  assert(tb.tab() is a);
  assert(tb.f6() is b);
  g.inputEnabled = false;
  assert(tb.f6() is a);
  assert(tb.tab() is a);
  assert(tb.f6() is a);
  g.inputEnabled = true;
  g.visible = false;
  assert(tb.f6() is a);
  assert(tb.shiftF6() is a);
  g.visible = true;
  assert(tb.f6() is b);
}

// Mouse focus via an ancestor; a click on nothing focusable keeps focus.
unittest {
  auto tb = new FocusTestBed();
  Widget a = tb.focusable(tb.root, RectF(0, 0, 50, 50));
  Widget panel = tb.focusable(tb.root, RectF(100, 0, 100, 100));
  Widget inner = tb.fix.makeChildWithRect(panel, RectF(10, 10, 20, 20));
  inner.handleInput = true;
  Widget plain = tb.fix.makeChildWithRect(tb.root, RectF(300, 0, 50, 50));
  plain.handleInput = true;
  tb.visible = [
    VisibleWidget(tb.root, RectF(0, 0, 400, 400), false, RectF.init),
    VisibleWidget(a, RectF(0, 0, 50, 50), false, RectF.init),
    VisibleWidget(panel, RectF(100, 0, 100, 100), false, RectF.init),
    VisibleWidget(inner, RectF(110, 10, 20, 20), false, RectF.init),
    VisibleWidget(plain, RectF(300, 0, 50, 50), false, RectF.init),
  ];

  // `a` and `panel` lack handleInput: only `inner` and `plain` are hit.
  assert(tb.click(115, 15) is panel);
  assert(!tb.fs.getFocusVisible());
  assert(tb.click(310, 10) is panel);
  assert(tb.click(10, 10) is panel);
  a.handleInput = true;
  assert(tb.click(10, 10) is a);

  // Motion is ignored entirely.
  const SystemEventResult res = tb.send(AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 115, 15, 0, 0, 0, 0, false, 0)
  ));
  assert(!res.consumed && !res.requestPipelinePass);
  assert(tb.fs.getFocusedWidget() is a);
}

// focusGroupWithName with a known and an unknown name, and group memory.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget a = tb.focusable(tb.root, r);
  Widget tools = tb.group(tb.root);
  tools.components.focus.focusGroupName = "tools";
  Widget t1 = tb.focusable(tools, r);
  Widget t2 = tb.focusable(tools, r);
  Widget empty = tb.group(tb.root);
  empty.components.focus.focusGroupName = "empty";

  // No root is known before the first event or frame.
  assert(!tb.fs.focusGroupWithName("tools"));
  tb.runPreLayout();
  assert(!tb.fs.focusGroupWithName("unknown"));
  assert(!tb.fs.focusGroupWithName("empty"));
  assert(!tb.fs.focusGroupWithName(""));
  assert(tb.fs.getFocusedWidget() is null);
  assert(tb.fs.focusGroupWithName("tools"));
  assert(tb.fs.getFocusedWidget() is t1);
  assert(tb.fs.getFocusVisible());
  assert(tb.tab() is t2);
  tb.fs.focusWidget(a);
  assert(tb.fs.getFocusedWidget() is a);
  assert(tb.fs.focusGroupWithName("tools"));
  assert(tb.fs.getFocusedWidget() is t2);
}

// Release and disable clear focus.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget a = tb.focusable(tb.root, r);
  Widget b = tb.focusable(tb.root, r);
  a.components.focus.focusOut = tb.host.evId("aOut");

  tb.fs.focusWidget(a);
  assert(tb.fs.getFocusedWidget() is a);
  a.inputEnabled = false;
  tb.runPreLayout();
  assert(tb.fs.getFocusedWidget() is null);
  assert(!a.components.focus.focused);
  assert(tb.getSentEventIds() == [tb.host.evId("aOut")]);

  // A disabled widget cannot be focused through the API.
  tb.fs.focusWidget(a);
  assert(tb.fs.getFocusedWidget() is null);

  tb.fs.focusWidget(b);
  assert(tb.fs.getFocusedWidget() is b);
  tb.fs.onWidgetReleased(b);
  assert(tb.fs.getFocusedWidget() is null);
  assert(!tb.fs.getFocusVisible());

  // Hiding the focused widget is noticed on the next event too.
  a.inputEnabled = true;
  assert(tb.tab() is a);
  a.visible = false;
  const SystemEventResult res = tb.send(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.a, Scancode.a, 0, false)
  ));
  assert(!res.consumed && res.requestPipelinePass);
  assert(tb.fs.getFocusedWidget() is null);
}

// focusIn/focusOut view events and redraw marking.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget a = tb.focusable(tb.root, r);
  a.components.focus.focusIn = tb.host.evId("aIn");
  a.components.focus.focusOut = tb.host.evId("aOut");
  Widget b = tb.focusable(tb.root, r);
  b.components.focus.focusIn = tb.host.evId("bIn");

  assert(tb.tab() is a);
  assert(tb.getSentEventIds() == [tb.host.evId("aIn")]);
  assert(tb.host.sentEvents[0].getView().widget is a);
  a.setDirty(false);
  b.setDirty(false);
  assert(tb.tab() is b);
  assert(tb.getSentEventIds() == [
    tb.host.evId("aIn"), tb.host.evId("aOut"), tb.host.evId("bIn")
  ]);
  assert(a.getDirty() && b.getDirty());
  // Refocusing the same widget sends nothing.
  tb.fs.focusWidget(b);
  assert(tb.getSentEventIds().length == 3);
}

// focusVisible after keyboard, mouse, and API focus.
unittest {
  auto tb = new FocusTestBed();
  Widget a = tb.focusable(tb.root, RectF(0, 0, 50, 50));
  a.handleInput = true;
  tb.visible = [
    VisibleWidget(tb.root, RectF(0, 0, 400, 400), false, RectF.init),
    VisibleWidget(a, RectF(0, 0, 50, 50), false, RectF.init),
  ];

  assert(tb.tab() is a);
  assert(tb.fs.getFocusVisible());
  a.setDirty(false);
  const SystemEventResult res = tb.send(AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 10, 10, 0, 0, 0, 1, true, 1)
  ));
  assert(res.requestPipelinePass);
  assert(!tb.fs.getFocusVisible());
  assert(a.getDirty());
  tb.fs.focusWidget(a);
  assert(tb.fs.getFocusVisible());
}

// UiSystem delegates FocusControl to its FocusSystem.
unittest {
  import yguilib.uisystem : UiSystem, makeHeadlessUiSystem;

  UiSystem ui = makeHeadlessUiSystem();
  Widget root = ui.makeWidget();
  Widget a = ui.makeWidget();
  a.components.focus = new Focus();
  root.addChild(a);
  Widget plain = ui.makeWidget();
  root.addChild(plain);

  assert(ui.getFocusedWidget() is null);
  ui.focusWidget(plain);
  assert(ui.getFocusedWidget() is null);
  ui.focusWidget(a);
  assert(ui.getFocusedWidget() is a);
  assert(!ui.focusGroupWithName("none"));
  ui.releaseWidget(a);
  assert(ui.getFocusedWidget() is null);
  ui.focusWidget(root);
  assert(ui.getFocusedWidget() is null);
  ui.clearFocus();
  assert(ui.getFocusedWidget() is null);
}

// Persistent viewport capture: Esc leaves, F6 leaves and jumps group,
// Tab passes through to CommandKeySystem, and clicks do not steal focus.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 50, 50);
  Widget g1 = tb.group(tb.root);
  Widget vp = tb.focusable(g1, r);
  vp.handleInput = true;
  Widget g2 = tb.group(tb.root);
  Widget btn = tb.focusable(g2, RectF(100, 0, 50, 50));
  btn.handleInput = true;

  tb.visible = [
    VisibleWidget(tb.root, RectF(0, 0, 400, 400), false, RectF.init),
    VisibleWidget(vp, r, false, RectF.init),
    VisibleWidget(btn, RectF(100, 0, 50, 50), false, RectF.init),
  ];

  // Enter capture on vp.
  tb.host.enterCapturedMode(vp);
  tb.fs.clearFocus();

  // Tab and Shift+Tab pass through unconsumed while captured.
  const auto tabRes = tb.send(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.tab, Scancode.tab, Keymod.none, false)
  ));
  assert(!tabRes.consumed);
  assert(tb.host.getCapturedWidget() is vp);

  const auto shiftTabRes = tb.send(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.tab, Scancode.tab, Keymod.lshift, false)
  ));
  assert(!shiftTabRes.consumed);
  assert(tb.host.getCapturedWidget() is vp);

  // Repeat Esc or Ctrl+Esc does not leave capture.
  const auto repEsc = tb.send(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, Keymod.none, true)
  ));
  assert(!repEsc.consumed);
  assert(tb.host.getCapturedWidget() is vp);

  const auto ctrlEsc = tb.send(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, Keymod.lctrl, false)
  ));
  assert(!ctrlEsc.consumed);
  assert(tb.host.getCapturedWidget() is vp);

  // Click over sibling btn while captured does not focus btn.
  assert(tb.click(120, 20) is null);
  assert(tb.host.getCapturedWidget() is vp);

  // Plain Esc leaves capture and consumes.
  const auto escRes = tb.send(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, Keymod.none, false)
  ));
  assert(escRes.consumed);
  assert(tb.host.getCapturedWidget() is null);

  // Re-enter capture and press F6: leaves capture and moves to next group.
  tb.fs.focusWidget(vp);
  tb.host.enterCapturedMode(vp);
  const auto f6Res = tb.send(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.f6, Scancode.f6, Keymod.none, false)
  ));
  assert(f6Res.consumed);
  assert(tb.host.getCapturedWidget() is null);
  assert(tb.fs.getFocusedWidget() is btn);
  assert(tb.fs.getFocusVisible());
}

// A disabled plain container (no `Focus`) removes its subtree; a modal root
// under a disabled ancestor is inactive.
unittest {
  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget a = tb.focusable(tb.root, r);
  Widget panel = tb.fix.makeChildWithRect(tb.root, r);
  Widget inner = tb.focusable(panel, r);
  Widget dlg = tb.group(panel);
  dlg.components.focus.modalRoot = true;
  dlg.visible = false;
  Widget d1 = tb.focusable(dlg, r);

  tb.fs.focusWidget(inner);
  assert(tb.fs.getFocusedWidget() is inner);
  panel.inputEnabled = false;
  tb.runPreLayout();
  assert(tb.fs.getFocusedWidget() is null);
  assert(tb.tab() is a);
  assert(tb.tab() is a);
  tb.fs.focusWidget(inner);
  assert(tb.fs.getFocusedWidget() is a);

  dlg.visible = true;
  assert(tb.tab() is a);
  panel.inputEnabled = true;
  assert(tb.tab() is d1);
}

// Tab and F6 are left alone while the focus is inside a capturing `anyKey`.
unittest {
  import yguilib.widgets.input_comp : KeyEvents;

  auto tb = new FocusTestBed();
  const RectF r = RectF(0, 0, 10, 10);
  Widget a = tb.focusable(tb.root, r);
  Widget b = tb.focusable(tb.root, r);
  auto keys = new KeyEvents();
  keys.capturesFocused = true;
  keys.anyKey = EventId(20);
  a.components.keyEvents = keys;

  /// True if the key was consumed; the focus must stay when it was not.
  bool isTaken(Keycode kc, Scancode sc, ushort mod) {
    Widget before = tb.fs.getFocusedWidget();
    const bool consumed = tb.send(AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, kc, sc, mod, false)
    )).consumed;
    assert(consumed || tb.fs.getFocusedWidget() is before);
    return consumed;
  }

  tb.fs.focusWidget(a);
  assert(!isTaken(Keycode.tab, Scancode.tab, 0));
  assert(!isTaken(Keycode.tab, Scancode.tab, Keymod.lshift));
  assert(!isTaken(Keycode.f6, Scancode.f6, 0));

  // Inactive, not capturing, or the focus elsewhere: Tab moves the focus.
  keys.isActive = false;
  assert(tb.tab() is b);
  keys.isActive = true;
  assert(tb.tab() is a);
  keys.capturesFocused = false;
  assert(tb.tab() is b);
}
