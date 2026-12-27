module yguilib.widgets.test_fixture;

import yguilib.widgets.widget : Widget;

// Outside `version (unittest)`: the tests of an application link a library
// built without its own unit tests.

/**
 * Returns the widgets in the tree of `root`, hidden ones included, with a color
 * that is the same in all themes: a literal `ColorF` that was not replaced by
 * a role or a pair. Checks background, shadow, border, text label, text edit
 * and all states of a `StateLook`.
 *
 * Fully transparent colors and black shadows are not reported. What
 * `CustomDraw`, video surfaces and custom components draw is not checked.
 */
Widget[] fixedColorWidgets(Widget root) {
  assert(root !is null, "root must not be null");
  Widget[] found;
  if (hasFixedColor(root)) {
    found ~= root;
  }
  foreach (child; root.getChildren()) {
    found ~= fixedColorWidgets(child);
  }
  return found;
}

private:

bool hasFixedColor(const Widget w) {
  import yguilib.render.render_types : ColorF;
  import yguilib.style : BoxShadow, darkPalette;
  import yguilib.theme : ThemeColor;
  import yguilib.widgets.drawing_comp : Background, Border;

  static bool isLiteral(in ThemeColor c) {
    return c.isFixed() && c.isVisible();
  }

  static bool isLiteralShadow(in BoxShadow s) {
    const ColorF c = s.color.resolve(darkPalette);
    return s.isVisible() && isLiteral(s.color) &&
      (c.r > 0.0f || c.g > 0.0f || c.b > 0.0f);
  }

  const c = &w.components;
  const bool hasBg = c.background !is null &&
    c.background.style != Background.Style.none;
  const bool hasBorder = c.border !is null &&
    c.border.style != Border.Style.none && c.border.width > 0.0f;
  const bool hasText = c.textLabel !is null;

  if (hasBg && isLiteralShadow(c.background.shadow)) {
    return true;
  }
  if (c.textEdit !is null) {
    foreach (ref field; c.textEdit.style.tupleof) {
      static if (is(immutable typeof(field) == immutable ThemeColor)) {
        if (isLiteral(field)) {
          return true;
        }
      }
    }
  }
  if (c.stateLook is null) {
    return hasBg && isLiteral(c.background.color) ||
      hasBorder && isLiteral(c.border.color) ||
      hasText && isLiteral(c.textLabel.color);
  }
  // The look sets the component colors; during a fade they are literals.
  const s = &c.stateLook.style;
  foreach (ref state; [
    s.normal, s.hovered, s.pressed, s.checked, s.disabled,
    s.focused.get(s.normal)
  ]) {
    if (hasBg && isLiteral(state.bg) ||
        hasBorder && isLiteral(state.border) ||
        hasText && isLiteral(state.text)) {
      return true;
    }
  }
  return false;
}

version (unittest):
package(yguilib):

import yguilib.controller : Controller;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId, EventIdMap, EventRegistry,
  nullEventId;
import yguilib.internal.uisystem_impl : UiSystemImpl;
import yguilib.model_store : ModelStore;
import yguilib.object_registry : ObjectRegistry;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.style : makeThemeModel;
import yguilib.theme : isThemeColorArg, ThemeModel;
import yguilib.timers : TimerId, TimerMode;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : ViewComponent, WidgetComponent;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : Background, Border, TextLabel;
import yguilib.widgets.input_comp : MouseEvent;
import yguilib.widgets.layout_comp : AlignItems, FlexContainer,
  FlexDirection, Insets, JustifyContent, Size;
import yguilib.widgets.scroll_comp : ScrollableArea;
import yguilib.widgets.system : WidgetSystem, WidgetSystemHost;
import yguilib.widgets.widget_view : WidgetView, WidgetViewController;

/// Asserts that `w` and every descendant in its subtree have non-empty names.
void verifyAllNamed(const Widget w) {
  assert(w !is null, "Widget must not be null");
  assert(w.name.length > 0, "Widget missing name");
  foreach (child; w.getChildren()) {
    verifyAllNamed(child);
  }
}

/// Computes `w`'s absolute rectangle by summing ancestor `rect.x`/`rect.y`
/// offsets up the parent chain.
RectF calcAbsRect(const Widget w) {
  assert(w !is null, "Widget must not be null");
  if (w.getParent() is null) {
    return w.rect;
  }
  const RectF parentAbs = calcAbsRect(w.getParent());
  return RectF(
    parentAbs.x + w.rect.x,
    parentAbs.y + w.rect.y,
    w.rect.width,
    w.rect.height
  );
}

/// Headless `UiSystemImpl` subclass that records all `sendAppEvent` calls.
final class RecordingUiSystem : UiSystemImpl {
  AppEvent[] sentEvents;

  /// Constructs a headless `RecordingUiSystem`.
  this() {
    super(null);
  }

  /// Returns the id of the test event `name`, registering it on first use.
  EventId evId(string name) {
    return getEvents().register(name);
  }

  override void sendAppEvent(AppEvent ev) {
    sentEvents ~= ev;
    super.sendAppEvent(ev);
  }
}

/// Shared headless `WidgetSystemHost` test double recording sent events
/// and active timers without creating a window or event loop.
class MockWidgetSystemHost : WidgetSystemHost {
  /// Interval and mode of a started timer.
  struct TimerRecord {
    uint intervalMs;
    TimerMode mode;
  }

  AppEvent[] sentEvents;
  size_t systemUpdateRequests = 0;
  ObjectRegistry!WidgetViewController controllers;
  ObjectRegistry!WidgetView views;
  /// Registry of the ids made by `evId`.
  EventRegistry registry;
  /// Theme returned by `getTheme`; starts with `defaultThemeKind`.
  ThemeModel theme;
  /// ModelStore returned by `getModelStore`.
  ModelStore modelStore;

  this() {
    controllers = new ObjectRegistry!WidgetViewController();
    views = new ObjectRegistry!WidgetView();
    registry = new EventRegistry();
    theme = makeThemeModel();
    modelStore = new ModelStore();
  }

  /// Returns the id of the test event `name`, registering it on first use.
  EventId evId(string name) {
    return registry.register(name);
  }

  invariant {
    assert(controllers !is null);
    assert(views !is null);
    assert(theme !is null);
    assert(modelStore !is null);
  }

  override void sendAppEvent(AppEvent ev) {
    sentEvents ~= ev;
  }

  override void requestSystemUpdate() {
    systemUpdateRequests++;
  }

  override ThemeModel getTheme() {
    return theme;
  }

  override ModelStore getModelStore() {
    return modelStore;
  }

  override void setClipboardText(string text) {
    clipboard = text.length > 0 ? text : null;
  }

  override string getClipboardText() {
    return clipboard;
  }

  override TimerId startControllerTimer(
    Controller target,
    uint intervalMs,
    TimerMode mode
  ) {
    return nextActiveTimer(intervalMs, mode);
  }

  override TimerId startSystemTimer(
    WidgetSystem target,
    uint intervalMs,
    TimerMode mode
  ) {
    return nextActiveTimer(intervalMs, mode);
  }

  override void stopTimer(TimerId id) {
    activeTimers.remove(id);
  }

  override bool isTimerActive(TimerId id) const {
    return (id in activeTimers) !is null;
  }

  override void requestControllerFrame(Controller target, uint maxFps) {
    addFrameRequest(cast(Object) target);
  }

  override void requestSystemFrame(WidgetSystem target, uint maxFps) {
    addFrameRequest(target);
  }

  override bool isFrameRequested(const Object owner) const {
    foreach (o; frameRequests) {
      if (o is owner) {
        return true;
      }
    }
    return false;
  }

  /// Consumes the frame request of `owner`, as the event loop does before
  /// `onFrame`. Returns false if there was none.
  bool takeFrameRequest(const Object owner) {
    import std.algorithm.mutation : remove;

    const bool requested = isFrameRequested(owner);
    frameRequests = frameRequests.remove!(o => o is owner);
    return requested;
  }

  override
  ObjectRegistry!WidgetViewController getWidgetViewControllers() {
    return controllers;
  }

  override ObjectRegistry!WidgetView getWidgetViews() {
    return views;
  }

  override void focusWidget(Widget w) {
    focused = w;
  }

  override bool focusGroupWithName(string name) {
    return false;
  }

  /// Returns the widget last passed to `focusWidget` (null when none).
  override Widget getFocusedWidget() {
    return focused;
  }

  /// True while a widget is focused (`focusWidget` focuses visibly).
  override bool getFocusVisible() {
    return focused !is null;
  }

  override void clearFocus() {
    focused = null;
  }

  override void enterCapturedMode(Widget target) {
    capturedWidget = target;
  }

  override void leaveCapturedMode() {
    capturedWidget = null;
  }

  /// Returns the widget last passed to `enterCapturedMode` (null when none).
  override Widget getCapturedWidget() {
    return capturedWidget;
  }

  /// Widget recorded by `focusWidget`; null when none.
  Widget focused;
  /// Widget recorded by `enterCapturedMode`; null when none.
  Widget capturedWidget;
  /// In-process clipboard text; null when empty.
  string clipboard;
  /// Ids of the started, not yet stopped timers.
  bool[TimerId] activeTimers;
  /// Interval and mode of every timer started so far.
  TimerRecord[TimerId] timerMeta;
  /// Id the next started timer gets.
  TimerId nextTimerId = 1;
  /// Owners waiting for a requested frame.
  Object[] frameRequests;

private:
  void addFrameRequest(Object owner) {
    if (!isFrameRequested(owner)) {
      frameRequests ~= owner;
    }
  }

  TimerId nextActiveTimer(uint intervalMs, TimerMode mode) {
    const TimerId id = nextTimerId++;
    activeTimers[id] = true;
    timerMeta[id] = TimerRecord(intervalMs, mode);
    return id;
  }
}

/**
 * Reusable test fixture for Widget construction, hierarchy building, and
 * component setup in headless unit tests.
 *
 * Insulates tests from Widget constructor signature changes (e.g. uId,
 * addChild refactoring, name fields).
 */
class WidgetFixture {
  /// Constructs a fixture starting widget IDs at 1.
  this() {
  }

  /// Binds the fixture to an existing UiSystem (`ui` is allowed to be null).
  WidgetFixture withUi(UiSystem ui) {
    fUi = ui;
    return this;
  }

  /// Returns the next unique widget ID.
  uint nextId() {
    if (fUi !is null) {
      return fUi.nextWidgetId();
    }
    return fNextId++;
  }

  /// Gets the underlying UiSystem, creating a headless instance if null.
  UiSystem getUi() {
    if (fUi is null) {
      fUi = new UiSystemImpl(null);
    }
    return fUi;
  }

  /// Creates a Widget with the given parent (`parent` is allowed to be null)
  /// and rect.
  Widget makeWidget(Widget parent, RectF rect) {
    auto w = new Widget(nextId());
    w.rect = rect;
    if (parent !is null) {
      parent.addChild(w);
    }
    return w;
  }

  /// Creates a Widget with explicit ID, parent (`parent` is allowed to be
  /// null), and rect.
  Widget makeWidgetWithId(uint uId, Widget parent, RectF rect) {
    auto w = new Widget(uId);
    w.rect = rect;
    if (parent !is null) {
      parent.addChild(w);
    }
    return w;
  }

  /// Creates a root or standalone Widget with no parent.
  Widget makeStandaloneWidget(RectF rect) {
    return makeWidget(null, rect);
  }

  /// Creates a root Widget with specified dimensions.
  Widget makeRootWithRect(RectF rect) {
    return makeWidget(null, rect);
  }

  /// Creates a root Widget with width and height.
  Widget makeRootWithSize(float width, float height) {
    return makeWidget(null, RectF(0, 0, width, height));
  }

  /// Creates a child Widget attached to parent.
  Widget makeChildWithRect(Widget parent, RectF rect) {
    assert(parent !is null, "Parent widget must not be null for makeChild");
    return makeWidget(parent, rect);
  }

  /// Creates a child Widget with width and height.
  Widget makeChildWithSize(Widget parent, float width, float height) {
    return makeChildWithRect(parent, RectF(0, 0, width, height));
  }

  /// Creates a child Widget with explicit coordinates and size.
  Widget makeChildWithBounds(
    Widget parent,
    float x,
    float y,
    float width,
    float height
  ) {
    return makeChildWithRect(parent, RectF(x, y, width, height));
  }

  /// Creates a WidgetBuilder for a root or standalone widget.
  WidgetBuilder builder(RectF rect) {
    return WidgetBuilder.make(getUi()).rect(rect);
  }

  /// Creates a WidgetBuilder attached to `parent` (`parent` may be null).
  WidgetBuilder childBuilder(Widget parent, RectF rect) {
    return WidgetBuilder.make(getUi()).parent(parent).rect(rect);
  }

  /// Attaches a background component to widget and returns the widget.
  Widget withBackground(C)(
    Widget w,
    C color,
    Background.Style style,
    float cornerRadius
  ) if (isThemeColorArg!C) {
    assert(w !is null);
    w.components.background = new Background(color, style, cornerRadius);
    return w;
  }

  /// Attaches a solid border component to widget and returns the widget.
  Widget withBorder(C)(Widget w, C color, float width)
  if (isThemeColorArg!C) {
    assert(w !is null);
    w.components.border = new Border(color, width, Border.Style.rect);
    return w;
  }

  /// Attaches a TextLabel component to widget and returns the widget.
  Widget withText(C)(Widget w, string text, C color) if (isThemeColorArg!C) {
    assert(w !is null);
    w.components.textLabel = new TextLabel(text, color);
    return w;
  }

  /// Attaches a fixed Size component to widget and returns the widget.
  Widget withSize(Widget w, float width, float height) {
    assert(w !is null);
    w.components.size = Size.fixed(width, height);
    return w;
  }

  /// Sets uniform padding on widget's Size component.
  Widget withPaddingAll(Widget w, float all) {
    ensureSize(w).padding = Insets.all(all);
    return w;
  }

  /// Sets vertical and horizontal padding on widget's Size component.
  Widget withPaddingVertHoriz(Widget w, float vertical, float horizontal) {
    ensureSize(w).padding = Insets.vh(vertical, horizontal);
    return w;
  }

  /// Sets explicit padding insets on widget's Size component.
  Widget withPaddingEdges(
    Widget w,
    float top,
    float right,
    float bottom,
    float left
  ) {
    ensureSize(w).padding = Insets(top, right, bottom, left);
    return w;
  }

  /// Sets uniform margin on widget's Size component.
  Widget withMarginAll(Widget w, float all) {
    ensureSize(w).margin = Insets.all(all);
    return w;
  }

  /// Sets vertical and horizontal margin on widget's Size component.
  Widget withMarginVertHoriz(Widget w, float vertical, float horizontal) {
    ensureSize(w).margin = Insets.vh(vertical, horizontal);
    return w;
  }

  /// Sets explicit margin insets on widget's Size component.
  Widget withMarginEdges(
    Widget w,
    float top,
    float right,
    float bottom,
    float left
  ) {
    ensureSize(w).margin = Insets(top, right, bottom, left);
    return w;
  }

  /// Attaches a row FlexContainer component to widget and returns the widget.
  Widget withFlexRow(
    Widget w,
    float gap,
    JustifyContent justify,
    AlignItems align_
  ) {
    assert(w !is null);
    auto fc = FlexContainer.row(gap)
      .withJustify(justify)
      .withAlign(align_);
    w.components.flexContainer = fc;
    return w;
  }

  /// Attaches a column FlexContainer component to widget.
  Widget withFlexColumn(
    Widget w,
    float gap,
    JustifyContent justify,
    AlignItems align_
  ) {
    assert(w !is null);
    auto fc = FlexContainer.column(gap)
      .withJustify(justify)
      .withAlign(align_);
    w.components.flexContainer = fc;
    return w;
  }

  /// Attaches a MouseEvent component with a mouseDown event (the name is
  /// registered in the fixture's `ui`) and makes the widget hittable
  /// (`handleInput`), like `WidgetBuilder.onMouseDown`.
  Widget withMouseEvent(Widget w, string onClick) {
    assert(w !is null);
    auto me = new MouseEvent();
    me.mouseDown = getUi().getEvents().register(onClick);
    w.components.mouseEvent = me;
    w.handleInput = true;
    return w;
  }

  /// Attaches a ViewComponent with the given event rename map.
  Widget withView(Widget w, ref const EventIdMap renameIds) {
    assert(w !is null);
    auto v = new ViewComponent();
    v.setRenames(renameIds);
    w.components.view = v;
    return w;
  }

  /// Attaches a ScrollableArea component to widget.
  Widget withScrollable(Widget w) {
    assert(w !is null);
    w.components.scrollableArea = new ScrollableArea();
    return w;
  }

  /// Attaches a custom WidgetComponent to widget.
  Widget withComponent(C : WidgetComponent)(Widget w, C component) {
    assert(w !is null);
    w.components.set!C(component);
    return w;
  }

  /// Counts all widgets in the subtree rooted at `root` (including root).
  static size_t countNodes(const Widget root) {
    if (root is null) {
      return 0;
    }
    size_t count = 1;
    foreach (child; root.getChildren()) {
      count += countNodes(child);
    }
    return count;
  }

  /// Collects all widgets in the subtree rooted at `root` into an array.
  static Widget[] collectSubtree(Widget root) {
    if (root is null) {
      return [];
    }
    Widget[] result = [root];
    foreach (child; root.getChildren()) {
      result ~= collectSubtree(child);
    }
    return result;
  }

  /// Finds a widget by uId within the subtree rooted at `root`.
  /// `root` is allowed to be null.
  static Widget findById(Widget root, uint uId) {
    return root is null ? null : root.findByUId(uId);
  }

  /// Returns true if `child` is a descendant of `ancestor`.
  /// `child` and `ancestor` are allowed to be null.
  static bool isChildOf(const Widget child, const Widget ancestor) {
    return child !is null && child.isChildOf(ancestor);
  }

private:
  static Size ensureSize(Widget w) {
    assert(w !is null);
    if (w.components.size is null) {
      w.components.size = new Size();
    }
    return w.components.size;
  }

  uint fNextId = 1;
  UiSystem fUi = null;
}

unittest {
  auto fix = new WidgetFixture();
  assert(fix.nextId() == 1);
  assert(fix.nextId() == 2);

  auto root = fix.makeRootWithRect(RectF(0, 0, 800, 600));
  assert(root !is null);
  assert(root.uId == 3);
  assert(root.getParent() is null);
  assert(root.rect == RectF(0, 0, 800, 600));

  auto child1 = fix.makeChildWithRect(root, RectF(10, 10, 100, 50));
  assert(child1.uId == 4);
  assert(child1.getParent() is root);
  assert(root.getChildren().length == 1);
  assert(root.getChildren()[0] is child1);

  auto child2 = fix.makeChildWithBounds(root, 50, 60, 200, 100);
  assert(child2.uId == 5);
  assert(root.getChildren().length == 2);

  auto grandChild = fix.makeChildWithBounds(child1, 5, 5, 20, 20);
  assert(grandChild.getParent() is child1);
  assert(child1.getChildren().length == 1);

  // Hierarchy utilities
  assert(WidgetFixture.countNodes(root) == 4);
  assert(WidgetFixture.countNodes(child1) == 2);
  assert(WidgetFixture.countNodes(null) == 0);

  auto subtree = WidgetFixture.collectSubtree(root);
  assert(subtree.length == 4);
  assert(subtree[0] is root);
  assert(subtree[1] is child1);
  assert(subtree[2] is grandChild);
  assert(subtree[3] is child2);

  assert(WidgetFixture.findById(root, 3) is root);
  assert(WidgetFixture.findById(root, 4) is child1);
  assert(WidgetFixture.findById(root, 5) is child2);
  assert(WidgetFixture.findById(root, 6) is grandChild);
  assert(WidgetFixture.findById(root, 999) is null);

  assert(WidgetFixture.isChildOf(grandChild, root));
  assert(WidgetFixture.isChildOf(grandChild, child1));
  assert(!WidgetFixture.isChildOf(child2, child1));
  assert(!WidgetFixture.isChildOf(root, child1));

  // Component configuration helpers
  fix.withBackground(
    child1, ColorF(0.2f, 0.4f, 0.6f, 1.0f), Background.Style.rect, 0.0f
  );
  assert(child1.components.background !is null);
  assert(child1.components.background.color == ColorF(0.2f, 0.4f, 0.6f, 1.0f));

  fix.withBorder(child1, ColorF(1, 0, 0, 1), 2.0f);
  assert(child1.components.border !is null);
  assert(child1.components.border.width == 2.0f);

  fix.withText(child1, "Hello Fixture", ColorF(1, 1, 1, 1));
  assert(child1.components.textLabel !is null);
  assert(child1.components.textLabel.caption == "Hello Fixture");

  fix.withSize(child1, 120, 60);
  assert(child1.components.size !is null);
  assert(child1.components.size.width.value == 120);

  fix.withPaddingAll(child1, 8.0f);
  assert(child1.components.size.padding.top == 8.0f);
  assert(child1.components.size.padding.left == 8.0f);

  fix.withMarginVertHoriz(child1, 4.0f, 6.0f);
  assert(child1.components.size.margin.top == 4.0f);
  assert(child1.components.size.margin.left == 6.0f);

  fix.withFlexRow(
    root, 10.0f, JustifyContent.start, AlignItems.stretch
  );
  assert(root.components.flexContainer !is null);
  assert(root.components.flexContainer.direction == FlexDirection.row);
  assert(root.components.flexContainer.gap == 10.0f);

  fix.withMouseEvent(child2, "customClick");
  assert(child2.components.mouseEvent !is null);
  assert(child2.components.mouseEvent.mouseDown ==
    fix.getUi().getEvents().find("customClick"));
  assert(child2.handleInput);

  const btnEv = fix.getUi().getEvents().register("btn");
  const actionEv = fix.getUi().getEvents().register("action");
  EventIdMap viewRenames;
  viewRenames.set(btnEv, actionEv);
  fix.withView(root, viewRenames);
  assert(root.components.view !is null);
  assert(*root.components.view.renameIds.lookup(btnEv) == actionEv);

  fix.withScrollable(child2);
  assert(child2.components.scrollableArea !is null);

  // Builder integration
  auto built = fix.builder(RectF(0, 0, 50, 50))
    .fixedSize(50, 50)
    .build();
  assert(built !is null);
  assert(built.uId >= 1);

  // UiSystem binding test
  auto uiFix = new WidgetFixture().withUi(fix.getUi());
  assert(uiFix.getUi() !is null);
  auto uiWidget = uiFix.makeStandaloneWidget(RectF(0, 0, 10, 10));
  assert(uiWidget !is null);
  assert(uiWidget.uId >= 1);
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;

  auto ui = new RecordingUiSystem();
  auto root = ui.makeWidget();
  root.name = "root";
  root.rect = RectF(10, 20, 200, 100);

  auto child = ui.makeWidget();
  child.name = "child";
  child.rect = RectF(5, 8, 50, 30);
  root.addChild(child);

  verifyAllNamed(root);
  assert(calcAbsRect(root) == RectF(10, 20, 200, 100));
  assert(calcAbsRect(child) == RectF(15, 28, 50, 30));

  auto ev = ViewAppEventBuilder(ui.evId("ping")).widget(child).build();
  ui.sendAppEvent(ev);
  assert(ui.sentEvents.length == 1);
  assert(ui.sentEvents[0].getView().id == ui.evId("ping"));

  auto host = new MockWidgetSystemHost();
  assert(host.getWidgetViewControllers() !is null);
  assert(host.getWidgetViews() !is null);
  host.sendAppEvent(ev);
  assert(host.sentEvents.length == 1);

  class DummySystem : WidgetSystem {}
  auto dummySys = new DummySystem();
  const TimerId tid = host.startSystemTimer(dummySys, 16, TimerMode.repeat);
  assert(host.isTimerActive(tid));
  assert(host.timerMeta[tid].intervalMs == 16);
  assert(host.timerMeta[tid].mode == TimerMode.repeat);
  host.stopTimer(tid);
  assert(!host.isTimerActive(tid));
}

// fixedColorWidgets: literals are found in every checked component, also in
// hidden subtrees; roles, pairs, transparent colors and black shadows are not.
unittest {
  import yguilib.render.render_types : PointF;
  import yguilib.style : BoxShadow;
  import yguilib.theme : ColorRole, ThemeColor;
  import yguilib.model_store : ModelHandle;
  import yguilib.widgets.state_look_comp : StateLook;
  import yguilib.widgets.text_edit_comp : TextEditComponent, TextEditModel;

  const red = ColorF(1, 0, 0, 1);
  const role = ThemeColor.fromRole(ColorRole.accent);
  auto fix = new WidgetFixture();
  auto root = fix.makeRootWithSize(200, 100);
  auto hidden = fix.makeChildWithSize(root, 50, 50);
  hidden.visible = false;
  auto w = fix.makeChildWithSize(hidden, 20, 20);

  void check(bool isFound) {
    assert(fixedColorWidgets(root) == (isFound ? [w] : []));
  }

  check(false);
  fix.withBackground(w, red, Background.Style.none, 0);
  check(false);
  auto bg = new Background(role, Background.Style.rect, 0);
  w.components.background = bg;
  check(false);
  bg.color = red;
  check(true);
  bg.color = ThemeColor.fromPair(red, ColorF(0, 1, 0, 1));
  check(false);
  bg.color = ColorF(1, 1, 1, 0);
  check(false);
  bg.shadow = BoxShadow(PointF(1, 1), 2, ColorF(0, 0, 0, 0.3f));
  check(false);
  bg.shadow.color = red;
  check(true);
  bg.shadow.color = role;

  fix.withBorder(w, red, 0);
  check(false);
  w.components.border.width = 1;
  check(true);
  w.components.border.color = role;
  fix.withText(w, "", red);
  check(true);
  w.components.textLabel.color = role;
  check(false);

  auto edit = new TextEditComponent(
    ModelHandle!TextEditModel(new TextEditModel())
  );
  w.components.textEdit = edit;
  check(false);
  edit.style.caret = red;
  check(true);
  edit.style.caret = role;

  // The states of a look count, not the color shown during a fade.
  auto look = new StateLook();
  w.components.stateLook = look;
  bg.color = red;
  check(false);
  look.style.pressed.text = red;
  check(true);
  w.components.textLabel = null;
  check(false);
}
