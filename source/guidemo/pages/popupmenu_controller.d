/**
 * popupmenu_controller.d - Page 14 controller opening the popup menus on a
 * right press and logging their actions.
 */
module guidemo.pages.popupmenu_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, PopupMenuPageModel;
import guidemo.pages.popupmenu_page : PopupMenuDemoCommands, PopupMenuPage,
  PopupMenuPageEvents;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.controls.popup_menu : MenuItem, PopupMenu;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId, EventRegistry;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : PointF;
import yguilib.widgets.input_comp : MouseEvent;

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
    fEvents = params.ui.getEvents().set!PopupMenuPageEvents();
    fCommands =
      params.ui.getCommands().getEventRegistry().set!PopupMenuDemoCommands();
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.tracker = ModelTracker!PopupMenuPageModel.from(params.getTrackers());
    this.page = params.page;
    params.ui.getCommands().getStateModel().setChecked(
      fCommands.wordWrap.id, this.tracker.getModel().wordWrap
    );
    syncPageStatus(this.demoTracker, DemoPage.popupMenu, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    const bool pageChanged = tracker.update();
    if (!isPageActive(demoTracker.getModel(), DemoPage.popupMenu)) {
      // An open menu keeps its controller on the stack: close it with the
      // page.
      page.getEditMenu().close();
      page.getFileMenu().close();
    }
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.popupMenu,
      page.formatStatus()
    );
    if (statusChanged) {
      demoTracker.update();
      requestUpdate();
    }
    return (demoChanged || pageChanged || statusChanged)
      ? Effects.withView()
      : Effects();
  }

  override void updateView() {
    page.update();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }
    const EventId id = ev.getView().id;
    if (id == fEvents.editAreaDown) {
      return openOnRightPress(page.getEditMenu(), "edit", ev);
    }
    if (id == fEvents.fileAreaDown) {
      return openOnRightPress(page.getFileMenu(), "file", ev);
    }
    if (id == fEvents.editAction) {
      return logAction(page.getEditMenu(), "edit", ev);
    }
    if (id == fEvents.fileAction) {
      return logAction(page.getFileMenu(), "file", ev);
    }
    if (id == fEvents.editClosed) {
      return logClosed("edit");
    }
    if (id == fEvents.fileClosed) {
      return logClosed("file");
    }
    if (id == fEvents.clipboardToggle) {
      return toggleClipboard();
    }
    if (id == fCommands.wordWrap.id) {
      return toggleWordWrap();
    }
    return super.handleEvent(ev);
  }

private:
  /// Opens `menu` at the pointer on a right press; other buttons are
  /// consumed without effect.
  HandleResult openOnRightPress(
    PopupMenu menu,
    string menuName,
    in AppEvent ev
  ) {
    const auto val = ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
    if (val.buttons != menuMouseButton) {
      return HandleResult.consumed();
    }
    menu.open(PointF(val.windowX, val.windowY));
    actedSinceOpen = false;
    logEvent(menuName ~ ": opened", false);
    return updated();
  }

  HandleResult logAction(PopupMenu menu, string menuName, in AppEvent ev) {
    const size_t index = ev.getView().payload.get!MenuItem().index;
    actedSinceOpen = true;
    logEvent(menuName ~ ": " ~ menu.itemId(index), true);
    return updated();
  }

  /// Logs a close without an activation (the action is kept otherwise).
  HandleResult logClosed(string menuName) {
    if (actedSinceOpen) {
      actedSinceOpen = false;
      return HandleResult.consumed();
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

  HandleResult toggleWordWrap() {
    auto m = tracker.edit();
    m.wordWrap = !m.wordWrap;
    m.lastEvent = m.wordWrap ? "wordWrap: ON" : "wordWrap: OFF";
    m.activations++;
    tracker.commit(m);
    getUiSystem().getCommands().getStateModel().setChecked(
      fCommands.wordWrap.id, tracker.getModel().wordWrap
    );
    actedSinceOpen = true;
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
    return HandleResult.consumedUpdate();
  }

  const PopupMenuPageEvents fEvents;
  const PopupMenuDemoCommands fCommands;
  ModelTracker!DemoModel demoTracker;
  ModelTracker!PopupMenuPageModel tracker;
  PopupMenuPage page;
  /// True after an activation until the following closed event.
  bool actedSinceOpen;
}

version (unittest) {
  import yguilib.controller : Controller;
  import yguilib.commands.registry : CommandRegistry;
  import yguilib.events.keyboard : Keycode, Scancode;
  import yguilib.model_registry : ModelRegistry;
  import yguilib.model_store : ModelStore;
  import yguilib.object_registry : ObjectRegistry;
  import yguilib.timers : TimerId;
  import yguilib.theme : ThemeModel;
  import yguilib.timers : TimerMode;
  import yguilib.commands.context : InputContext, InputMode, InputStateModel;
  import yguilib.settings : UiSettingsModel;
  import yguilib.uisystem : UiSystem;
  import yguilib.widgets.widget : Widget;
  import yguilib.widgets.system : WidgetSystem;
  import yguilib.widgets.widget_view : WidgetView, WidgetViewController;
  import std.traits : ReturnType;

  /// The main window type, named without importing the window module.
  alias MainWindowType = ReturnType!(UiSystem.getMainWindow);
  /// The system cursor type, named without importing the window module.
  alias SystemCursorType = ReturnType!(UiSystem.getSystemCursor);
  /// The window metrics model type, named without importing the window module.
  alias WindowMetricsModelType = ReturnType!(UiSystem.getWindowMetrics);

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
      import yguilib.controls.checkbox_view : registerCheckbox;
      import yguilib.uisystem : makeHeadlessUiSystem;

      inner = makeHeadlessUiSystem();
      registerCheckbox(inner);
    }

    /// Queues `ev` and dispatches every queued event.
    void send(AppEvent ev) {
      queue ~= ev;
      size_t guard = 0;
      while (queue.length > 0) {
        assert(++guard < 1000, "event storm");
        AppEvent next = queue[0];
        queue = queue[1 .. $];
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

    override bool removeController(Controller c) {
      import std.algorithm.mutation : remove;

      foreach (i, entry; stack) {
        if (entry is c) {
          stack = stack.remove(i);
          return true;
        }
      }
      return false;
    }

    override void pushController(Controller c) {
      stack ~= c;
    }

    override void setSystemCursor(SystemCursorType cursor) {
      inner.setSystemCursor(cursor);
    }

    override SystemCursorType getSystemCursor() const {
      return inner.getSystemCursor();
    }

    override void sendAppEvent(AppEvent ev) {
      queue ~= ev;
    }

    override void requestSystemUpdate() {
      inner.requestSystemUpdate();
    }

    override ThemeModel getTheme() {
      return inner.getTheme();
    }

    override ModelStore getModelStore() {
      return inner.getModelStore();
    }

    override UiSettingsModel getSettings() {
      return inner.getSettings();
    }

    override InputStateModel getInputState() {
      return inner.getInputState();
    }

    override WindowMetricsModelType getWindowMetrics() {
      return inner.getWindowMetrics();
    }

    override void requestQuit() {
      quitSeen = true;
      inner.requestQuit();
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

    override void requestControllerFrame(Controller target, uint maxFps) {
      inner.requestControllerFrame(target, maxFps);
    }

    override void requestSystemFrame(WidgetSystem target, uint maxFps) {
      inner.requestSystemFrame(target, maxFps);
    }

    override bool isFrameRequested(const Object owner) const {
      return inner.isFrameRequested(owner);
    }

    override
    ObjectRegistry!WidgetViewController getWidgetViewControllers() {
      return inner.getWidgetViewControllers();
    }

    override ObjectRegistry!WidgetView getWidgetViews() {
      return inner.getWidgetViews();
    }

    override void focusWidget(Widget w) {
      inner.focusWidget(w);
    }

    override void enterCapturedMode(Widget target) {
      inner.enterCapturedMode(target);
    }

    override void leaveCapturedMode() {
      inner.leaveCapturedMode();
    }

    override Widget getCapturedWidget() {
      return inner.getCapturedWidget();
    }

    override bool focusGroupWithName(string name) {
      return inner.focusGroupWithName(name);
    }

    override Widget getFocusedWidget() {
      return inner.getFocusedWidget();
    }

    override bool getFocusVisible() {
      return inner.getFocusVisible();
    }

    override void clearFocus() {
      inner.clearFocus();
    }

    override void setClipboardText(string text) {
      inner.setClipboardText(text);
    }

    override string getClipboardText() {
      return inner.getClipboardText();
    }

    override void registerWidgetSystem(WidgetSystem system) {
      inner.registerWidgetSystem(system);
    }

    override void unregisterWidgetSystem(WidgetSystem system) {
      inner.unregisterWidgetSystem(system);
    }

    override MainWindowType getMainWindow() {
      return null;
    }

    override ModelRegistry getModels() {
      return inner.getModels();
    }

    override CommandRegistry getCommands() {
      return inner.getCommands();
    }

    override void pushInputContext(string name, bool blocksLower) {
      inner.pushInputContext(name, blocksLower);
    }

    override bool popInputContext(string name) {
      return inner.popInputContext(name);
    }

    override bool hasInputContext(string name) const {
      return inner.hasInputContext(name);
    }

    override bool hasBlockingInputContext() const {
      return inner.hasBlockingInputContext();
    }

    override const(InputContext)[] getInputContexts() const {
      return inner.getInputContexts();
    }

    override InputMode getInputMode() {
      return inner.getInputMode();
    }

    override EventRegistry getEvents() {
      return inner.getEvents();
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

    override float getPixelScaling() const {
      return inner.getPixelScaling();
    }

    override bool isFullscreen() const {
      return inner.isFullscreen();
    }

    override void setFullscreen(bool enabled) {
      inner.setFullscreen(enabled);
    }

    override void setWindowTitle(string title) {
      inner.setWindowTitle(title);
    }

    override void requestScreenshot(string path) {
    }

    override bool getTextInputActive() {
      return inner.getTextInputActive();
    }

    override string dumpInfo() {
      return inner.dumpInfo();
    }

  protected:
    override WidgetSystem findWidgetSystemByType(TypeInfo_Class type) {
      // No systems run in this harness.
      return null;
    }

    override Widget layerWidgetFromType(TypeInfo_Class comp) {
      return inner.layerWidgetFromType(comp);
    }

    override void registerLayerWidgetWithType(Widget w, TypeInfo_Class comp) {
      inner.registerLayerWidgetWithType(w, comp);
    }

  private:
    UiSystem inner;
  }

  /// Right (or other) mouse press view event `id` at window `(x, y)`.
  AppEvent pressEvent(EventId id, ubyte button, float x, float y) {
    import yguilib.events.app_event : ViewAppEventBuilder;

    MouseEvent.PackParams p;
    p.withButtons(button).withInside(true).withWindowPos(x, y);
    return ViewAppEventBuilder(id)
      .payload(MouseEvent.AppEventViewValue.pack(p))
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
  import guidemo.commands : registerGuidemoCommands;
  import guidemo.controller : DemoController, DemoControllerParams;
  import guidemo.view : DemoView, DemoViewParams, createHeaderTabsModel;
  import yguilib.commands.registry : CommandPayload, CommandPhase,
    CommandSource;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.widgets.switcher_comp : SwitcherModel;

  auto ui = new StackUi();
  const cmds = registerGuidemoCommands(ui);
  auto store = ui.getModelStore();
  auto demoModel = new DemoModel();
  demoModel.activePage = DemoPage.popupMenu;
  auto demoHandle = store.registerShared(demoModel);
  auto demoTracker = ModelTracker!DemoModel(demoModel);
  auto tabsHandle =
    store.registerShared(createHeaderTabsModel(DemoPage.popupMenu));
  auto pagesModel = new SwitcherModel();
  pagesModel.activeIndex = DemoPage.popupMenu;
  auto pagesHandle = store.registerShared(pagesModel);

  DemoViewParams viewParams;
  viewParams.withUi(ui)
    .withDemoReader(demoHandle.reader())
    .withTabsHandle(tabsHandle)
    .withPagesModel(pagesModel);
  auto demoView = new DemoView(viewParams);

  DemoControllerParams demoParams;
  demoParams.withUi(ui)
    .withDemoHandle(demoHandle)
    .withTabsHandle(tabsHandle)
    .withPagesHandle(pagesHandle);
  auto demoCtrl = new DemoController(demoParams);
  ui.pushController(demoCtrl);

  auto menuLayer = ui.getPopupMenuLayer();
  auto pageTracker = ModelTracker!PopupMenuPageModel(new PopupMenuPageModel());
  auto page = new PopupMenuPage(ui, demoView.getContentWidget(), pageTracker);
  PopupMenuPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker)
    .withPage(page);
  auto ctrl = new PopupMenuPageController(params);
  ui.pushController(ctrl);
  assert(page.getVisible());
  auto edit = page.getEditMenu();
  assert(!edit.isOpen() && edit.getItemEnabled(2));
  // Both menus' panels live on the shared popup menu layer.
  assert(edit.getRootWidget().getParent() is menuLayer);
  assert(page.getFileMenu().getRootWidget().getParent() is menuLayer);

  // A left press does not open; a right press opens at the pointer.
  const events = ui.getEvents().set!PopupMenuPageEvents();
  ui.send(pressEvent(events.editAreaDown, 1, 100, 150));
  assert(!edit.isOpen() && ui.stack.length == 2);
  ui.send(pressEvent(events.editAreaDown, menuMouseButton, 100, 150));
  assert(edit.isOpen() && ui.stack.length == 3);
  assert(!page.getFileMenu().isOpen());
  assert(pageTracker.getModel().lastEvent == "edit: opened");

  // Down + Enter activates Cut: logged by id and counted.
  ui.send(keyDownEvent(Keycode.down, Scancode.down));
  ui.send(keyDownEvent(Keycode.return_, Scancode.return_));
  assert(!edit.isOpen() && ui.stack.length == 2);
  assert(pageTracker.getModel().lastEvent == "edit: cut");
  assert(pageTracker.getModel().activations == 1);

  // The clipboard toggle disables Paste: Up from End skips it.
  ui.send(ViewAppEventBuilder(events.clipboardToggle).build());
  assert(!pageTracker.getModel().clipboardHasText);
  assert(ctrl.update() == Effects.withView());
  ctrl.updateView();
  assert(!edit.getItemEnabled(2));
  ui.send(pressEvent(events.editAreaDown, menuMouseButton, 90, 90));
  ui.send(keyDownEvent(Keycode.end, Scancode.end));
  assert(edit.getHighlighted().get == 6);
  ui.send(keyDownEvent(Keycode.up, Scancode.up));
  assert(edit.getHighlighted().get == 4);
  ui.send(keyDownEvent(Keycode.up, Scancode.up));
  assert(edit.getHighlighted().get == 1, "disabled Paste must be skipped");

  // Esc while open closes the menu only; guidemo does not quit.
  ui.send(keyDownEvent(Keycode.escape, Scancode.escape));
  assert(!edit.isOpen() && ui.stack.length == 2);
  assert(!ui.quitSeen && !demoTracker.getModel().quitRequested);
  assert(pageTracker.getModel().lastEvent == "edit: closed");
  assert(pageTracker.getModel().activations == 1);

  // The File menu logs its item ids; Save is permanently disabled.
  auto file = page.getFileMenu();
  assert(!file.getItemEnabled(2));
  ui.send(pressEvent(events.fileAreaDown, menuMouseButton, 1200, 600));
  assert(file.isOpen());
  ui.send(keyDownEvent(Keycode.home, Scancode.home));
  ui.send(keyDownEvent(Keycode.down, Scancode.down));
  ui.send(keyDownEvent(Keycode.down, Scancode.down));
  ui.send(keyDownEvent(Keycode.return_, Scancode.return_));
  assert(pageTracker.getModel().lastEvent == "file: saveAs");
  assert(pageTracker.getModel().activations == 2);
  assert(ctrl.update() == Effects.withView());
  ctrl.updateView();
  assert(page.getLogLabelWidget().components.textLabel.caption ==
    "Last event: file: saveAs\nActivations: 2\n" ~
    "Clipboard: empty (Paste disabled)");
  assert(demoTracker.getModel().statusText ==
    "Page 14: Popup Menu | Activations: 2 | Last: file: saveAs");

  // Switching pages while a menu is open closes it with the page.
  ui.send(pressEvent(events.fileAreaDown, menuMouseButton, 50, 50));
  assert(file.isOpen() && ui.stack.length == 3);
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.textEdit;
  demoTracker.commit(dm);
  ctrl.update();
  ctrl.updateView();
  assert(!file.isOpen() && ui.stack.length == 2);
  ui.send(AppEvent(AppEvent.Kind.update));
  assert(pageTracker.getModel().lastEvent == "file: closed");

  // Without an open menu Esc (bound to quit) quits guidemo.
  assert(ui.getCommands().findKeyBinding(
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, 0, false), false
  ).command == cmds.quit.id);
  ui.send(cmds.quit.make(null, CommandPayload(
    CommandPhase.press, false, CommandSource.key
  )));
  assert(ui.quitSeen && demoTracker.getModel().quitRequested);
}
