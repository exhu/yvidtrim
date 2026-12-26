module yguilib.widgets.widget_view;
import yguilib.widgets.widget : Widget, ViewComponent;
import yguilib.widgets.system : WidgetSystemHost;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId, nullEventId;
import yguilib.controller : DefaultController, Effects;
import yguilib.uisystem : UiRegistry, UiSystem;

// TODO implement code first approach, without symbolic bindings

/*
  uisystem.dispatchEvent():
    - WidgetViewController
      - for each registeredWidgetView:
        isWidgetRegistered(event.widget)
    - WidgetView
    - Widget with ViewComponent
 */

/// This reacts to top view events (after translation). Requests
/// `Effects.view` in `update()` and calls `WidgetView.update()`.
interface WidgetViewController {
  string getControllerName();
  void registerWidgetView(WidgetView v);
  void unregisterWidgetView(WidgetView v);
  void unregisterViewWidget(Widget viewWidget);
}

/// Base `WidgetViewController`: composite controllers rely on
/// `AppEvent.Kind.view` events (which bypass blocking input contexts) and
/// `WidgetSystem`s for raw input.
abstract class WidgetViewControllerBase :
  DefaultController, WidgetViewController {
  @disable this();
  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    super(uiSystem);
  }
  override void registerWidgetView(WidgetView view) {
    assert(view !is null, "view must not be null");
    import std.algorithm.searching : canFind;
    if (!canFind(views, view)) {
      views ~= view;
    }
  }
  override void unregisterWidgetView(WidgetView view) {
    import std.algorithm.mutation : remove;
    views = views.remove!(a => a is view);
  }

  override void unregisterViewWidget(Widget viewWidget) {
    foreach (v; views) {
      if (v !is null) {
        v.unregisterViewWidget(viewWidget);
      }
    }
  }

  override void onWidgetReleased(Widget w) {
    unregisterViewWidget(w);
  }

  override string getControllerName() {
    import yguilib.internal.serhelpers : shortTypeName;
    return shortTypeName(this);
  }

  override Effects update() {
    // WidgetView will check models
    return Effects.withView();
  }

  override bool updateView() {
    bool shouldUpdate = false;
    foreach(v; views) {
      shouldUpdate = v.update() || shouldUpdate;
    }
    return shouldUpdate;
  }
protected:
  WidgetView[] views;
}

/// This translates the event for ViewComponent and fetches data from model
/// into widgets of the view.
interface WidgetView {
  bool isWidgetRegistered(Widget viewWidget);
  string getWidgetViewName();
  void registerViewWidget(Widget viewWidget);
  void unregisterViewWidget(Widget viewWidget);
  /// Called by the system if the event id is in renameIds.
  /// `viewWidget` is the Widget with `ViewComponent`. Translators may rewrite
  /// `sourceEvent.view.id`, `sourceEvent.view.viewWidget`, and
  /// `sourceEvent.view.payload` in place.
  void translateEventForViewWidget(ref AppEvent sourceEvent, Widget viewWidget);
  /// Populate widgets with data; must be called by any controller in its
  /// updateView method.
  /// Controller.updateView is only called for the controller whose
  /// `handleEvent`, `update`, or `onTimer` requested `Effects.view`.
  /// `WidgetViewController`s are the exception: while any controller is dirty,
  /// all of them are called, after the others, so that they show the models
  /// those set in `updateView()`.
  /// Shared models need no extra wakeup: any `Effects.update` or
  /// `requestUpdate()` runs `update()` on all active controllers, so every
  /// controller syncs its views.
  /// See UiSystemImpl.dispatchEvent for events, controller and view updates.
  bool update();
}

/// Renames `event` to `newId` and sets its view widget.
void renameViewWidgetEvent(
  ref AppEvent event,
  EventId newId,
  Widget viewWidget
) {
  event.getView().id = newId;
  event.getView().viewWidget = viewWidget;
}

abstract class WidgetViewBase : WidgetView {
public:
  override void registerViewWidget(Widget viewWidget) {
    assert(viewWidget !is null, "viewWidget must not be null");
    if (!isWidgetRegistered(viewWidget)) {
      viewWidgets ~= viewWidget;
    }
  }
  override void unregisterViewWidget(Widget viewWidget) {
    import std.algorithm.mutation : remove;
    viewWidgets = viewWidgets.remove!(a => a is viewWidget);
  }

  override bool isWidgetRegistered(Widget viewWidget) {
    import std.algorithm.searching : canFind;
    return canFind(viewWidgets, viewWidget);
  }

  override string getWidgetViewName() {
    import yguilib.internal.serhelpers : shortTypeName;
    return shortTypeName(this);
  }

  override void translateEventForViewWidget(
    ref AppEvent sourceEvent,
    Widget viewWidget
  ) {
    assert(viewWidget !is null, "viewWidget must not be null");
    auto view = viewWidget.components.view;
    if (view is null) {
      return;
    }
    if (auto pNewId = view.renameIds.lookup(sourceEvent.getView().id)) {
      renameViewWidgetEvent(sourceEvent, *pNewId, viewWidget);
    }
  }

  override bool update() {
    return false;
  }

protected:
  Widget[] viewWidgets;
}

/// Looks up a registered `WidgetView` by `name` and casts it to `V`.
/// `registry` is allowed to be null (returns null).
V findWidgetView(V)(UiRegistry registry, string name) {
  if (registry is null) {
    return null;
  }
  return cast(V) registry.getWidgetViews().findByName(name);
}

/**
 * Bubbles a view event through the widget hierarchy, renaming or suppressing
 * it when passing through ViewComponents, and finally delivering it to host.
 * At each view `ViewComponent.renameIds` is applied first, then
 * `ViewArguments.events`.
 * Custom `WidgetSystem`s use it to send widget-originated view events.
 * `w` is allowed to be null (the event goes straight to `host`).
 */
void passViewEvent(WidgetSystemHost host, Widget w, AppEvent event) {
  assert(host !is null);
  if (w !is null && w.components.view !is null) {
    if (applyViewRenaming(host, w, event)) {
      return;
    }
  }

  for (Widget pv = (w !is null ? w.getParentView() : null);
    pv !is null;
    pv = pv.getParentView()) {
    if (applyViewRenaming(host, pv, event)) {
      return;
    }
  }

  host.sendAppEvent(event);
}

package(yguilib):

/// Returns true if the event should be suppressed (skipped).
bool applyViewRenaming(
  WidgetSystemHost host,
  Widget viewWidget,
  ref AppEvent event
) {
  assert(host !is null);
  ViewComponent view = viewWidget.components.view;
  if (view is null) {
    return false;
  }

  if (const pNewId = view.renameIds.lookup(event.getView().id)) {
    if ((*pNewId).isNull) {
      return true;
    }
    translateRenamed(host, viewWidget, event, *pNewId);
  }
  return applyViewArguments(viewWidget, event);
}

private:

/// Renames a declared event to the user's one from the `ViewArguments` of
/// `viewWidget`, if any. Returns true if the event should be suppressed.
bool applyViewArguments(Widget viewWidget, ref AppEvent event) {
  const args = viewWidget.components.viewArgs;
  if (args is null) {
    return false;
  }
  const pUserId = args.events.lookup(event.getView().id);
  if (pUserId is null) {
    return false;
  }
  if ((*pUserId).isNull) {
    return true;
  }
  renameViewWidgetEvent(event, *pUserId, viewWidget);
  return false;
}

/// Renames `event` at `viewWidget`, via its named `WidgetView` when set.
void translateRenamed(
  WidgetSystemHost host,
  Widget viewWidget,
  ref AppEvent event,
  EventId newId
) {
  ViewComponent view = viewWidget.components.view;
  if (view.widgetViewName.length != 0) {
    if (WidgetView wv = host.getWidgetViews().findByName(view.widgetViewName)) {
      wv.translateEventForViewWidget(event, viewWidget);
    } else {
      import std.logger : errorf;
      errorf("WidgetView not registered: %s", view.widgetViewName);
    }
  } else {
    renameViewWidgetEvent(event, newId, viewWidget);
  }
}

unittest {
  final class SampleWidgetView : WidgetViewBase {
    override void translateEventForViewWidget(
      ref AppEvent sourceEvent,
      Widget viewWidget
    ) scope return {
    }
  }

  auto view = new SampleWidgetView();
  assert(view.getWidgetViewName() == "SampleWidgetView");
  assert(!view.update());
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;

  final class TestView : WidgetViewBase {
    int updateCalls = 0;

    override bool update() {
      updateCalls++;
      return true;
    }
  }

  final class TestViewController : WidgetViewControllerBase {
    this(UiSystem ui) {
      super(ui);
    }
  }

  auto ui = new UiSystemImpl(null);
  auto ctrl = new TestViewController(ui);
  auto view = new TestView();
  assert(ctrl.getControllerName() == "TestViewController");
  assert(ctrl.update() == Effects.withView());

  // Deduplicated registration on controller and view
  ctrl.registerWidgetView(view);
  ctrl.registerWidgetView(view);
  assert(ctrl.updateView());
  assert(view.updateCalls == 1);

  auto w1 = ui.makeWidget();
  w1.components.view = new ViewComponent();
  const rawClick = ui.getEvents().register("test.rawClick");
  const renamedClick = ui.getEvents().register("test.renamedClick");
  const suppressed = ui.getEvents().register("test.suppressed");
  const unknown = ui.getEvents().register("test.unknown");
  w1.components.view.renameIds.set(rawClick, renamedClick);
  w1.components.view.renameIds.set(suppressed, nullEventId);
  w1.components.view.widgetViewName = "TestView";

  view.registerViewWidget(w1);
  view.registerViewWidget(w1);
  assert(view.isWidgetRegistered(w1));

  // translateEventForViewWidget handles missing key and valid key
  auto missingEv = ViewAppEventBuilder(unknown).widget(w1).build();
  view.translateEventForViewWidget(missingEv, w1);
  assert(missingEv.getView().id == unknown);

  auto validEv = ViewAppEventBuilder(rawClick).widget(w1).build();
  view.translateEventForViewWidget(validEv, w1);
  assert(validEv.getView().id == renamedClick);
  assert(validEv.getView().viewWidget is w1);

  // passViewEvent & applyViewRenaming: bubbles through parentView, suppresses
  // "", and translates via host.widgetViews when widgetViewName is set.
  auto host = new MockWidgetSystemHost();
  host.getWidgetViews().register("TestView", view);

  auto child = ui.makeWidget();
  w1.addChild(child);
  assert(child.getParentView() is w1);

  auto ev1 = ViewAppEventBuilder(rawClick).widget(child).build();
  passViewEvent(host, child, ev1);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getView().id == renamedClick);
  assert(host.sentEvents[0].getView().viewWidget is w1);

  auto evSuppressed = ViewAppEventBuilder(suppressed).widget(child).build();
  passViewEvent(host, child, evSuppressed);
  assert(host.sentEvents.length == 1);

  // onWidgetReleased unregisters view widget; unregisterWidgetView removes view
  ctrl.onWidgetReleased(w1);
  assert(!view.isWidgetRegistered(w1));

  ctrl.unregisterWidgetView(view);
  assert(!ctrl.updateView());
  assert(view.updateCalls == 1);
}

// ViewArguments.events: declared events become user events, both when a child
// event is renamed to a declared one and when the view root sends it itself.
unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.widgets.widget : ViewArguments;

  auto host = new MockWidgetSystemHost();
  const inner = host.evId("inner");
  const declared = host.evId("declared");
  const user = host.evId("user");
  const outerUser = host.evId("outerUser");

  auto outer = new Widget(1);
  outer.components.view = new ViewComponent();
  auto root = new Widget(2);
  root.components.view = new ViewComponent();
  root.components.view.renameIds.set(inner, declared);
  root.components.viewArgs = new ViewArguments();
  root.components.viewArgs.events.set(declared, user);
  auto child = new Widget(3);
  root.addChild(child);
  outer.addChild(root);

  void send(Widget w, EventId id) {
    host.sentEvents = null;
    passViewEvent(host, w, ViewAppEventBuilder(id).widget(w).build());
  }

  // Mirrored: inner -> declared -> user.
  send(child, inner);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getView().id == user);
  assert(host.sentEvents[0].getView().viewWidget is root);
  assert(host.sentEvents[0].getView().widget is child);

  // Sent from the root: `widget` identifies it even after an outer rename.
  outer.components.view.renameIds.set(user, outerUser);
  send(root, declared);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getView().id == outerUser);
  assert(host.sentEvents[0].getView().viewWidget is outer);
  assert(host.sentEvents[0].getView().widget is root);

  // Mapped to the null id: not sent. Unmapped: keeps the declared id.
  root.components.viewArgs.events.set(declared, nullEventId);
  send(root, declared);
  assert(host.sentEvents.length == 0);
  root.components.viewArgs.events.clear();
  send(root, declared);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getView().id == declared);
}
