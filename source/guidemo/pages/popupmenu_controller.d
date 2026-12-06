/**
 * popupmenu_controller.d - Page 14 controller opening the popup menus on a
 * right press and logging their actions.
 */
module guidemo.pages.popupmenu_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, PopupMenuPageModel;
import guidemo.pages.popupmenu_page : PopupMenuPage,
  popupMenuClipboardToggleEvent, popupMenuEditActionEvent,
  popupMenuEditAreaDownEvent, popupMenuEditClosedEvent,
  popupMenuFileActionEvent, popupMenuFileAreaDownEvent,
  popupMenuFileClosedEvent;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.controls.popup_menu : PopupMenu;
import yguilib.events : AppEvent;
import yguilib.events.event_id : EventRegistry;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : PointF;
import yguilib.widget.input_components : MouseEvent;

/// Parameters for constructing PopupMenuPageController.
alias PopupMenuPageControllerParams =
  PageControllerParams!(PopupMenuPage, ModelTracker!PopupMenuPageModel);

/// Mouse button that opens the menus (right).
enum ubyte menuMouseButton = 3;

/// Controller opening the Page 14 menus and logging their events.
final class PopupMenuPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref PopupMenuPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    this.demoTracker = ModelTracker!DemoModel.from(params.demoTracker);
    this.tracker = ModelTracker!PopupMenuPageModel.from(params.trackers);
    this.page = params.page;
    syncPageStatus(this.demoTracker, DemoPage.popupMenu, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override bool update() {
    const bool demoChanged = demoTracker.update();
    const bool pageChanged = tracker.update();
    if (!isPageActive(demoTracker.model, DemoPage.popupMenu)) {
      // An open menu keeps its controller on the stack: close it with the
      // page.
      page.editMenu().close();
      page.fileMenu().close();
    }
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.popupMenu,
      page.formatStatus()
    );
    if (statusChanged) {
      demoTracker.update();
    }
    return demoChanged || pageChanged || statusChanged;
  }

  override bool updateView() {
    page.update();
    return true;
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.kind != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }
    switch (ev.view.eventName) {
    case popupMenuEditAreaDownEvent:
      return openOnRightPress(page.editMenu(), "edit", ev);
    case popupMenuFileAreaDownEvent:
      return openOnRightPress(page.fileMenu(), "file", ev);
    case popupMenuEditActionEvent:
      return logAction(page.editMenu(), "edit", ev);
    case popupMenuFileActionEvent:
      return logAction(page.fileMenu(), "file", ev);
    case popupMenuEditClosedEvent:
      return logClosed("edit");
    case popupMenuFileClosedEvent:
      return logClosed("file");
    case popupMenuClipboardToggleEvent:
      return toggleClipboard();
    default:
      return super.handleEvent(ev);
    }
  }

private:
  /// Opens `menu` at the pointer on a right press; other buttons are
  /// consumed without effect.
  HandleResult openOnRightPress(
    PopupMenu menu,
    string menuName,
    in AppEvent ev
  ) {
    const auto val = MouseEvent.AppEventViewValue.fromRaw(ev.view.value);
    if (val.buttons != menuMouseButton) {
      return HandleResult(HandleResult.Result.nothing, true);
    }
    menu.open(PointF(val.windowX, val.windowY));
    actedSinceOpen = false;
    logEvent(menuName ~ ": opened", false);
    return updated();
  }

  HandleResult logAction(PopupMenu menu, string menuName, in AppEvent ev) {
    const size_t index = cast(size_t) ev.view.value[0];
    actedSinceOpen = true;
    logEvent(menuName ~ ": " ~ menu.itemId(index), true);
    return updated();
  }

  /// Logs a close without an activation (the action is kept otherwise).
  HandleResult logClosed(string menuName) {
    if (actedSinceOpen) {
      actedSinceOpen = false;
      return HandleResult(HandleResult.Result.nothing, true);
    }
    logEvent(menuName ~ ": closed", false);
    return updated();
  }

  HandleResult toggleClipboard() {
    auto m = tracker.edit();
    m.clipboardHasText = !m.clipboardHasText;
    m.lastEvent = m.clipboardHasText
      ? "clipboard: has text"
      : "clipboard: empty";
    tracker.commit(m);
    return updated();
  }

  /// Records `description` as the last event; counts it when `activation`.
  void logEvent(string description, bool activation) {
    auto m = tracker.edit();
    m.lastEvent = description;
    if (activation) {
      m.activations++;
    }
    tracker.commit(m);
  }

  static HandleResult updated() {
    return HandleResult(HandleResult.Result.update, true);
  }

  ModelTracker!DemoModel demoTracker;
  ModelTracker!PopupMenuPageModel tracker;
  PopupMenuPage page;
  /// True after an activation until the following closed event.
  bool actedSinceOpen;
}

version (unittest) {
  import yguilib.controller : Controller;
  import yguilib.events.keyboard : Keycode, Scancode;
  import yguilib.object_registry : ObjectRegistry;
  import yguilib.timercontrol : TimerId;
  import yguilib.timers : TimerMode;
  import yguilib.uisystem : UiSystem;
  import yguilib.widget : Widget;
  import yguilib.widget.system : WidgetSystem;
  import yguilib.widget.widget_view : WidgetView, WidgetViewController;
  import std.traits : ReturnType;

  /// The main window type, named without importing the window module.
  alias MainWindowType = ReturnType!(UiSystem.mainWindow);

  /**
   * Headless `UiSystem` mirroring the controller stack and queueing sent
   * events, so a test can dispatch like the event loop (newest controller
   * first). Everything else is forwarded to `makeHeadlessUiSystem()`.
   */
  final class StackUi : UiSystem {
    Controller[] stack;
    AppEvent[] queue;
    /// True once a controller returned `Result.quit`.
    bool quitSeen;

    this() {
      import yguilib.uisystem : makeHeadlessUiSystem;

      inner = makeHeadlessUiSystem();
    }

    /// Queues `ev` and dispatches every queued event.
    void send(AppEvent ev) {
      queue ~= ev;
      size_t guard = 0;
      while (queue.length > 0) {
        assert(++guard < 1000, "event storm");
        AppEvent next = queue[0];
        queue = queue[1 .. $];
        if (next.kind == AppEvent.Kind.view && next.view.eventName.length == 0
            && !next.view.id.isNull) {
          // Transition bridge, as `UiSystemImpl.idFromName` does.
          next.view.eventName = events().name(next.view.id);
        }
        foreach_reverse (c; stack.dup) {
          const HandleResult r = c.handleEvent(next);
          quitSeen = quitSeen || r.isQuit();
          if (r.consume) {
            break;
          }
        }
      }
    }

    override void popController() {
      assert(stack.length > 0, "controller stack is empty");
      stack = stack[0 .. $ - 1];
    }

    override void pushController(Controller c) {
      stack ~= c;
    }

    override void sendAppEvent(AppEvent ev) {
      queue ~= ev;
    }

    override TimerId startControllerTimer(
      Controller target,
      uint intervalMs,
      TimerMode mode
    ) {
      return inner.startControllerTimer(target, intervalMs, mode);
    }

    override TimerId startSystemTimer(
      WidgetSystem target,
      uint intervalMs,
      TimerMode mode
    ) {
      return inner.startSystemTimer(target, intervalMs, mode);
    }

    override void stopTimer(TimerId id) {
      inner.stopTimer(id);
    }

    override bool isTimerActive(TimerId id) const {
      return inner.isTimerActive(id);
    }

    override @property
    ObjectRegistry!WidgetViewController widgetViewControllers() {
      return inner.widgetViewControllers;
    }

    override @property ObjectRegistry!WidgetView widgetViews() {
      return inner.widgetViews;
    }

    override void focusWidget(Widget w) {
      inner.focusWidget(w);
    }

    override bool focusGroupWithName(string name) {
      return inner.focusGroupWithName(name);
    }

    override Widget focusedWidget() {
      return inner.focusedWidget();
    }

    override void clearFocus() {
      inner.clearFocus();
    }

    override void clipboardText(string text) {
      inner.clipboardText(text);
    }

    override string clipboardText() {
      return inner.clipboardText();
    }

    override void registerWidgetSystem(WidgetSystem system) {
      inner.registerWidgetSystem(system);
    }

    override void unregisterWidgetSystem(WidgetSystem system) {
      inner.unregisterWidgetSystem(system);
    }

    override @property MainWindowType mainWindow() {
      return null;
    }

    override EventRegistry events() {
      return inner.events();
    }

    override void mainEventLoop() {
    }

    override uint nextWidgetId() {
      return inner.nextWidgetId();
    }

    override Widget makeWidget() {
      return inner.makeWidget();
    }

    override void releaseWidget(Widget w) {
      inner.releaseWidget(w);
    }

    override @property void eventStatsEnabled(bool enabled) {
      inner.eventStatsEnabled(enabled);
    }

    override @property bool eventStatsEnabled() const {
      return inner.eventStatsEnabled();
    }

    override bool isFullscreen() const {
      return inner.isFullscreen();
    }

    override void fullscreen(bool enabled) {
      inner.fullscreen(enabled);
    }

    override void requestScreenshot(string path) {
    }

    override bool textInputActive() {
      return inner.textInputActive();
    }

    override bool modalActive() {
      return inner.modalActive();
    }

    override string dumpInfo() {
      return inner.dumpInfo();
    }

    override Widget layerWidgetFromType(TypeInfo_Class comp) {
      return inner.layerWidgetFromType(comp);
    }

    override void registerLayerWidgetWithType(Widget w, TypeInfo_Class comp) {
      inner.registerLayerWidgetWithType(w, comp);
    }

  protected:
    override WidgetSystem findWidgetSystemByType(TypeInfo_Class type) {
      // No systems run in this harness.
      return null;
    }

  private:
    UiSystem inner;
  }

  /// Right (or other) mouse press view event `name` at window `(x, y)`.
  AppEvent pressEvent(string name, ubyte button, float x, float y) {
    import yguilib.events.builder : ViewAppEventBuilder;

    MouseEvent.PackParams p;
    p.withButtons(button).withInside(true).withWindowPos(x, y);
    return ViewAppEventBuilder(name)
      .valueArray(MouseEvent.AppEventViewValue.pack(p).raw)
      .build();
  }

  /// Key down event of `key`.
  AppEvent keyDownEvent(Keycode key, Scancode scancode) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, key, scancode, 0, false)
    );
  }
}

// Right press opens the menu, activation logs the id and counts, the
// clipboard toggle disables Paste, Esc while open only closes the menu,
// and hiding the page closes an open menu.
unittest {
  import guidemo.controller : DemoController, DemoControllerParams;
  import guidemo.view : DemoView, createHeaderTabsModel;
  import yguilib.controls.tabcontrol : TabsModel;
  import yguilib.events.builder : ViewAppEventBuilder;

  auto ui = new StackUi();
  auto demoModel = new DemoModel();
  demoModel.activePage = DemoPage.popupMenu;
  auto demoTracker = ModelTracker!DemoModel(demoModel);
  auto tabsTracker = ModelTracker!TabsModel(
    createHeaderTabsModel(DemoPage.popupMenu)
  );
  auto demoView = new DemoView(ui, demoTracker, tabsTracker);
  DemoControllerParams demoParams;
  demoParams.withUi(ui)
    .withTracker(demoTracker)
    .withView(demoView)
    .withTabsTracker(tabsTracker);
  auto demoCtrl = new DemoController(demoParams);
  ui.pushController(demoCtrl);

  auto menuLayer = ui.popupMenuLayer();
  auto pageTracker = ModelTracker!PopupMenuPageModel(new PopupMenuPageModel());
  auto page = new PopupMenuPage(ui, demoView.contentWidget(), pageTracker);
  PopupMenuPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker)
    .withPage(page);
  auto ctrl = new PopupMenuPageController(params);
  ui.pushController(ctrl);
  assert(page.visible());
  auto edit = page.editMenu();
  assert(!edit.isOpen() && edit.itemEnabled(2));
  // Both menus' panels live on the shared popup menu layer.
  assert(edit.rootWidget().parent is menuLayer);
  assert(page.fileMenu().rootWidget().parent is menuLayer);

  // A left press does not open; a right press opens at the pointer.
  ui.send(pressEvent(popupMenuEditAreaDownEvent, 1, 100, 150));
  assert(!edit.isOpen() && ui.stack.length == 2);
  ui.send(pressEvent(popupMenuEditAreaDownEvent, menuMouseButton, 100, 150));
  assert(edit.isOpen() && ui.stack.length == 3);
  assert(!page.fileMenu().isOpen());
  assert(pageTracker.model.lastEvent == "edit: opened");

  // Down + Enter activates Cut: logged by id and counted.
  ui.send(keyDownEvent(Keycode.down, Scancode.down));
  ui.send(keyDownEvent(Keycode.return_, Scancode.return_));
  assert(!edit.isOpen() && ui.stack.length == 2);
  assert(pageTracker.model.lastEvent == "edit: cut");
  assert(pageTracker.model.activations == 1);

  // The clipboard toggle disables Paste: Up from End skips it.
  ui.send(ViewAppEventBuilder(popupMenuClipboardToggleEvent).build());
  assert(!pageTracker.model.clipboardHasText);
  assert(ctrl.update());
  ctrl.updateView();
  assert(!edit.itemEnabled(2));
  ui.send(pressEvent(popupMenuEditAreaDownEvent, menuMouseButton, 90, 90));
  ui.send(keyDownEvent(Keycode.end, Scancode.end));
  assert(edit.highlighted().get == 4);
  ui.send(keyDownEvent(Keycode.up, Scancode.up));
  assert(edit.highlighted().get == 1, "disabled Paste must be skipped");

  // Esc while open closes the menu only; guidemo does not quit.
  ui.send(keyDownEvent(Keycode.escape, Scancode.escape));
  assert(!edit.isOpen() && ui.stack.length == 2);
  assert(!ui.quitSeen && !demoTracker.model.quitRequested);
  assert(pageTracker.model.lastEvent == "edit: closed");
  assert(pageTracker.model.activations == 1);

  // The File menu logs its item ids; Save is permanently disabled.
  auto file = page.fileMenu();
  assert(!file.itemEnabled(2));
  ui.send(pressEvent(popupMenuFileAreaDownEvent, menuMouseButton, 1200, 600));
  assert(file.isOpen());
  ui.send(keyDownEvent(Keycode.home, Scancode.home));
  ui.send(keyDownEvent(Keycode.down, Scancode.down));
  ui.send(keyDownEvent(Keycode.down, Scancode.down));
  ui.send(keyDownEvent(Keycode.return_, Scancode.return_));
  assert(pageTracker.model.lastEvent == "file: saveAs");
  assert(pageTracker.model.activations == 2);
  assert(ctrl.update());
  ctrl.updateView();
  assert(page.logLabelWidget().components.textLabel.caption ==
    "Last event: file: saveAs\nActivations: 2\n" ~
    "Clipboard: empty (Paste disabled)");
  assert(demoTracker.model.statusText ==
    "Page 14: Popup Menu | Activations: 2 | Last: file: saveAs");

  // Switching pages while a menu is open closes it with the page.
  ui.send(pressEvent(popupMenuFileAreaDownEvent, menuMouseButton, 50, 50));
  assert(file.isOpen() && ui.stack.length == 3);
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.textEdit;
  demoTracker.commit(dm);
  ctrl.update();
  ctrl.updateView();
  assert(!file.isOpen() && ui.stack.length == 2);
  ui.send(AppEvent(AppEvent.Kind.update));
  assert(pageTracker.model.lastEvent == "file: closed");

  // Without an open menu Esc quits guidemo.
  ui.send(keyDownEvent(Keycode.escape, Scancode.escape));
  assert(ui.quitSeen && demoTracker.model.quitRequested);
}
