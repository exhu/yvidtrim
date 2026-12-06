module yguilib.widget.test_fixture;

version (unittest):
package(yguilib):

import yguilib.controller : Controller;
import yguilib.events : AppEvent;
import yguilib.events.event_id : EventId, EventRegistry, nullEventId;
import yguilib.internal.uisystem_impl : UiSystemImpl;
import yguilib.object_registry : ObjectRegistry;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.timercontrol : TimerId, invalidTimerId;
import yguilib.timers : TimerMode;
import yguilib.uisystem : UiSystem;
import yguilib.widget : ViewComponent, Widget;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.component : WidgetComponent;
import yguilib.widget.drawing_components : Background, Border, TextLabel;
import yguilib.widget.input_components : MouseEvent;
import yguilib.widget.layout_components : AlignItems, FlexContainer,
  FlexDirection, Insets, JustifyContent, Size;
import yguilib.widget.scroll_components : ScrollableArea;
import yguilib.widget.system : WidgetSystem, WidgetSystemHost;
import yguilib.widget.widget_view : WidgetView, WidgetViewController;

/// Shared headless `WidgetSystemHost` test double for widget system tests.
class MockWidgetSystemHost : WidgetSystemHost {
  AppEvent[] sentEvents;
  ObjectRegistry!WidgetViewController controllers;
  ObjectRegistry!WidgetView views;
  /// Registry of the ids made by `evId`.
  EventRegistry registry;

  this() {
    controllers = new ObjectRegistry!WidgetViewController();
    views = new ObjectRegistry!WidgetView();
    registry = new EventRegistry();
  }

  /// Returns the id of the test event `name`, registering it on first use.
  EventId evId(string name) {
    return registry.register(name);
  }

  override void sendAppEvent(AppEvent ev) {
    sentEvents ~= ev;
  }

  override TimerId startControllerTimer(
    Controller target,
    uint intervalMs,
    TimerMode mode
  ) {
    return invalidTimerId;
  }

  override TimerId startSystemTimer(
    WidgetSystem target,
    uint intervalMs,
    TimerMode mode
  ) {
    return invalidTimerId;
  }

  override void stopTimer(TimerId id) {}

  override bool isTimerActive(TimerId id) const {
    return false;
  }

  override @property
  ObjectRegistry!WidgetViewController widgetViewControllers() {
    return controllers;
  }

  override @property ObjectRegistry!WidgetView widgetViews() {
    return views;
  }

  override void focusWidget(Widget w) {
    focused = w;
  }

  override bool focusGroupWithName(string name) {
    return false;
  }

  /// Returns the widget last passed to `focusWidget` (null when none).
  override Widget focusedWidget() {
    return focused;
  }

  override void clearFocus() {
    focused = null;
  }

  /// Widget recorded by `focusWidget`; null when none.
  Widget focused;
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
  @property UiSystem ui() {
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
    return WidgetBuilder.make(ui).rect(rect);
  }

  /// Creates a WidgetBuilder attached to `parent` (`parent` may be null).
  WidgetBuilder childBuilder(Widget parent, RectF rect) {
    return WidgetBuilder.make(ui).parent(parent).rect(rect);
  }

  /// Attaches a background component to widget and returns the widget.
  Widget withBackground(
    Widget w,
    ColorF color,
    Background.Style style,
    float cornerRadius
  ) {
    assert(w !is null);
    w.components.background = new Background(color, style, cornerRadius);
    return w;
  }

  /// Attaches a solid border component to widget and returns the widget.
  Widget withBorder(Widget w, ColorF color, float width) {
    assert(w !is null);
    w.components.border = new Border(color, width, Border.Style.rect);
    return w;
  }

  /// Attaches a TextLabel component to widget and returns the widget.
  Widget withText(Widget w, string text, ColorF color) {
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
    me.mouseDown = ui.events().register(onClick);
    w.components.mouseEvent = me;
    w.handleInput = true;
    return w;
  }

  /// Attaches a ViewComponent with an optional event rename map; the names
  /// are registered in the fixture's `ui` (an empty target suppresses).
  Widget withView(Widget w, string[string] renameEvents) {
    assert(w !is null);
    auto v = new ViewComponent();
    foreach (from, to; renameEvents) {
      const fromId = ui.events().register(from);
      const toId = to.length == 0 ? nullEventId : ui.events().register(to);
      v.renameIds.set(fromId, toId);
    }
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
    foreach (child; root.children) {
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
    foreach (child; root.children) {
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
  assert(root.parent is null);
  assert(root.rect == RectF(0, 0, 800, 600));

  auto child1 = fix.makeChildWithRect(root, RectF(10, 10, 100, 50));
  assert(child1.uId == 4);
  assert(child1.parent is root);
  assert(root.children.length == 1);
  assert(root.children[0] is child1);

  auto child2 = fix.makeChildWithBounds(root, 50, 60, 200, 100);
  assert(child2.uId == 5);
  assert(root.children.length == 2);

  auto grandChild = fix.makeChildWithBounds(child1, 5, 5, 20, 20);
  assert(grandChild.parent is child1);
  assert(child1.children.length == 1);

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
    fix.ui.events().find("customClick"));
  assert(child2.handleInput);

  fix.withView(root, ["btn": "action"]);
  assert(root.components.view !is null);
  assert(*root.components.view.renameIds.lookup(
    fix.ui.events().find("btn")
  ) == fix.ui.events().find("action"));

  fix.withScrollable(child2);
  assert(child2.components.scrollableArea !is null);

  // Builder integration
  auto built = fix.builder(RectF(0, 0, 50, 50))
    .fixedSize(50, 50)
    .build();
  assert(built !is null);
  assert(built.uId >= 1);

  // UiSystem binding test
  auto uiFix = new WidgetFixture().withUi(fix.ui);
  assert(uiFix.ui !is null);
  auto uiWidget = uiFix.makeStandaloneWidget(RectF(0, 0, 10, 10));
  assert(uiWidget !is null);
  assert(uiWidget.uId >= 1);
}
