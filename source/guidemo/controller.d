/**
 * controller.d - Shared application controller for guidemo.
 */
module guidemo.controller;

import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.model : ModelTracker;
import yguilib.uisystem : UiSystem;

import guidemo.commands : GuidemoCommands, pageKeyCount;
import guidemo.demo_model_helpers : getPageCount;
import guidemo.model : DemoModel;
import yguilib.controls.tabcontrol : TabsModel;
import guidemo.view : DemoEvents, DemoView;

/// Parameters for constructing DemoController.
struct DemoControllerParams {
  UiSystem ui;
  const DemoEvents fEvents;
  DemoView view;

  /// Returns the shared demo model tracker (must be set via `withTracker`).
  ref ModelTracker!DemoModel getTracker() return {
    return fTracker.get;
  }

  /// Returns the header tab control model tracker.
  ref ModelTracker!TabsModel getTabsTracker() return {
    return fTabsTracker.get;
  }

  /// Sets the UI system.
  ref DemoControllerParams withUi(UiSystem ui) return {
    this.ui = ui;
    return this;
  }

  /// Sets the shared demo model tracker.
  ref DemoControllerParams withTracker(
    ref ModelTracker!DemoModel otherTracker
  ) return {
    fTracker = ModelTracker!DemoModel.from(otherTracker);
    return this;
  }

  /// Sets the demo shell view.
  ref DemoControllerParams withView(DemoView view) return {
    this.view = view;
    return this;
  }

  /// Sets the header tab control model tracker.
  ref DemoControllerParams withTabsTracker(
    ref ModelTracker!TabsModel otherTabsTracker
  ) return {
    fTabsTracker = ModelTracker!TabsModel.from(otherTabsTracker);
    return this;
  }

private:
  import std.typecons : Nullable;

  Nullable!(ModelTracker!DemoModel) fTracker;
  Nullable!(ModelTracker!TabsModel) fTabsTracker;
}

/// Shared controller handling quit and page switching across guidemo
/// (debug draw and screenshots live in `yguilib.utils` controllers).
final class DemoController : DefaultController {
  @disable this();

  /// Constructs DemoController from fluent `params`.
  this(ref DemoControllerParams params) {
    assert(params.ui !is null, "UiSystem must not be null");
    assert(params.view !is null, "DemoView must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!DemoEvents();
    fCommands =
      params.ui.getCommands().getEventRegistry().set!GuidemoCommands();
    this.view = params.view;
    this.tracker = ModelTracker!DemoModel.from(params.getTracker());
    this.tabsTracker = ModelTracker!TabsModel.from(params.getTabsTracker());
  }

  invariant {
    assert(view !is null);
  }

  override bool updateView() {
    view.update();
    return true;
  }

  override Effects update() {
    if (tracker.getModel().quitRequested) {
      return Effects.withQuit();
    }
    return tracker.update() ? Effects.withView() : Effects();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.view) {
      if (handleHeaderTabEvent(ev)) {
        return HandleResult.consumedUpdate();
      }
      if (fCommands.quit.matches(ev)) {
        return handleQuit();
      }
      if (handlePageCommand(ev)) {
        return HandleResult.update();
      }
    }

    return super.handleEvent(ev);
  }

private:
  bool handleHeaderTabEvent(in AppEvent ev) {
    if (!fEvents.headerTabSwitch.matches(ev)) {
      return false;
    }
    auto model = tracker.edit();
    const size_t prevPage = model.activePage;
    const size_t idx = fEvents.headerTabSwitch.payload(ev).index;
    if (idx < getPageCount()) {
      model.activePage = idx;
    }
    const size_t newPage = model.activePage;
    tracker.commit(model);
    if (newPage != prevPage) {
      syncActiveTab(newPage);
      requestUpdate();
    }
    return true;
  }

  /// Handles the quit command: flags the model and quits.
  HandleResult handleQuit() {
    auto model = tracker.edit();
    model.quitRequested = true;
    tracker.commit(model);
    sendQuit();
    return HandleResult.consumedQuit();
  }

  /// Handles the page switching commands (go to page N).
  /// Returns true if `ev` was one of them.
  bool handlePageCommand(in AppEvent ev) {
    auto model = tracker.edit();
    const size_t prevPage = model.activePage;
    bool handled = false;

    const size_t count = getPageCount() < pageKeyCount
      ? getPageCount()
      : pageKeyCount;
    foreach (i; 0 .. count) {
      if (fCommands.goPage(i).matches(ev)) {
        model.activePage = i;
        handled = true;
        break;
      }
    }

    const size_t newPage = model.activePage;
    tracker.commit(model);
    if (newPage != prevPage) {
      syncActiveTab(newPage);
      requestUpdate();
    }
    return handled;
  }

  void syncActiveTab(size_t pageIdx) {
    if (tabsTracker.getModel().activeTab != pageIdx) {
      auto tabsModel = tabsTracker.edit();
      tabsModel.activeTab = pageIdx;
      tabsTracker.commit(tabsModel);
    }
  }

  const DemoEvents fEvents;
  const GuidemoCommands fCommands;
  DemoView view;
  ModelTracker!DemoModel tracker;
  ModelTracker!TabsModel tabsTracker;
}

unittest {
  import guidemo.commands : registerGuidemoCommands;
  import guidemo.view : createHeaderTabsModel;
  import yguilib.commands.registry : CommandDef, CommandPayload, CommandPhase,
    CommandSource;
  import yguilib.controls.tabcontrol : registerTabControl,
    tabControlSyncSystem;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.system : WidgetSystemContext;

  auto ui = makeHeadlessUiSystem();
  registerTabControl(ui);
  const cmds = registerGuidemoCommands(ui);
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto tabsTracker = ModelTracker!TabsModel(createHeaderTabsModel(0));
  auto demoView = new DemoView(ui, demoTracker, tabsTracker);

  DemoControllerParams params;
  params.withUi(ui)
    .withTracker(demoTracker)
    .withView(demoView)
    .withTabsTracker(tabsTracker);
  auto demoCtrl = new DemoController(params);

  AppEvent makeModKeyDown(Keycode k, Scancode sc, ushort mod) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, k, sc, mod, false)
    );
  }

  AppEvent makeKeyDown(Keycode k, Scancode sc) {
    return makeModKeyDown(k, sc, 0);
  }

  AppEvent fire(CommandDef def) {
    return def.make(null, CommandPayload(
      CommandPhase.press, false, CommandSource.key
    ));
  }

  // Key binding of `k` fires command `def`.
  bool bound(AppEvent k, CommandDef def) {
    const b = ui.getCommands().findKeyBinding(k.getKeyData(), false);
    return b !is null && b.command == def.id;
  }

  // Page-specific view events must not be consumed by DemoController
  const otherEv = ui.getEvents().register("test.demo.other");
  auto evSub = ViewAppEventBuilder(otherEv).build();
  auto hrSub = demoCtrl.handleEvent(evSub);
  assert(hrSub == HandleResult.nothing());

  // Page-specific key events must not be consumed by DemoController
  auto hrD = demoCtrl.handleEvent(makeKeyDown(Keycode.d, Scancode.d));
  assert(hrD == HandleResult.nothing());

  // F1/F12 are left to the yguilib.utils debug draw/screenshot controllers
  assert(!demoCtrl.handleEvent(makeKeyDown(Keycode.f1, Scancode.f1)).consume);
  assert(
    !demoCtrl.handleEvent(makeKeyDown(Keycode.f12, Scancode.f12)).consume
  );

  // Header TabControl switch event verification
  import yguilib.controls.tabcontrol : TabIndex;

  const headerEv = ui.getEvents().set!DemoEvents().headerTabSwitch;
  auto evHeader = headerEv.make(null, TabIndex(3));
  auto hrHeader = demoCtrl.handleEvent(evHeader);
  assert(hrHeader.effects.update);
  assert(hrHeader.consume);
  assert(demoCtrl.tracker.getModel().activePage == 3);
  assert(demoCtrl.tabsTracker.getModel().activeTab == 3);
  assert(demoCtrl.update() == Effects.withView());
  assert(demoCtrl.update() == Effects());

  // Page commands (the key 6 selects page 6, [0] page 10)
  assert(bound(makeKeyDown(Keycode.key6, Scancode.key6), cmds.goPage6));
  assert(demoCtrl.handleEvent(fire(cmds.goPage6)).effects.update);
  assert(demoCtrl.tracker.getModel().activePage == 5);
  assert(demoCtrl.tabsTracker.getModel().activeTab == 5);
  assert(bound(makeKeyDown(Keycode.key7, Scancode.key7), cmds.goPage7));
  demoCtrl.handleEvent(fire(cmds.goPage7));
  assert(demoCtrl.tracker.getModel().activePage == 6);
  assert(demoCtrl.tabsTracker.getModel().activeTab == 6);
  assert(bound(makeKeyDown(Keycode.key0, Scancode.key0), cmds.goPage10));
  demoCtrl.handleEvent(fire(cmds.goPage10));
  assert(demoCtrl.tracker.getModel().activePage == 9);
  assert(demoCtrl.tabsTracker.getModel().activeTab == 9);

  // Plain Tab / Shift+Tab and F6 are left to the FocusSystem
  assert(ui.getCommands().findKeyBinding(
    makeKeyDown(Keycode.tab, Scancode.tab).getKeyData(), false) is null);
  assert(ui.getCommands().findKeyBinding(makeModKeyDown(
    Keycode.tab, Scancode.tab, Keymod.lshift).getKeyData(), false) is null);
  assert(ui.getCommands().findKeyBinding(
    makeKeyDown(Keycode.f6, Scancode.f6).getKeyData(), false) is null);

  // Ctrl+Tab / Ctrl+Shift+Tab switch pages via header TabControl, wrapping
  // both ways (not bound in CommandRegistry).
  assert(ui.getCommands().findKeyBinding(makeModKeyDown(
    Keycode.tab, Scancode.tab, Keymod.lctrl).getKeyData(), false) is null);
  assert(ui.getCommands().findKeyBinding(makeModKeyDown(
    Keycode.tab, Scancode.tab, Keymod.rctrl | Keymod.lshift).getKeyData(),
    false) is null);

  import yguilib.controller : Controller;
  import yguilib.object_registry : ObjectRegistry;
  import yguilib.timers : invalidTimerId, TimerId, TimerMode;
  import yguilib.widgets.system : WidgetSystem, WidgetSystemHost;
  import yguilib.widgets.widget : Widget;
  import yguilib.widgets.widget_view : WidgetView, WidgetViewController;

  final class TabTestHost : WidgetSystemHost {
    override void sendAppEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.view) {
        demoCtrl.handleEvent(ev);
      }
    }
    override void setClipboardText(string text) {}
    override string getClipboardText() { return null; }
    override TimerId startControllerTimer(
      Controller t, uint ms, TimerMode m
    ) { return invalidTimerId; }
    override TimerId startSystemTimer(
      WidgetSystem t, uint ms, TimerMode m
    ) { return invalidTimerId; }
    override void stopTimer(TimerId id) {}
    override bool isTimerActive(TimerId id) const { return false; }
    override void enterCapturedMode(Widget t) {}
    override void leaveCapturedMode() {}
    override Widget getCapturedWidget() { return null; }
    override ObjectRegistry!WidgetView getWidgetViews() {
      return ui.getWidgetViews();
    }
    override ObjectRegistry!WidgetViewController getWidgetViewControllers() {
      return ui.getWidgetViewControllers();
    }
    override void focusWidget(Widget w) {}
    override bool focusGroupWithName(string name) { return false; }
    override Widget getFocusedWidget() { return ui.getFocusedWidget(); }
    override void clearFocus() {}
    override bool getFocusVisible() { return false; }
  }

  auto tabSys = tabControlSyncSystem(ui);
  assert(tabSys !is null);
  WidgetSystemContext tabCtx;
  tabCtx.root = demoView.getRootWidget();
  tabCtx.host = new TabTestHost();
  void dispatchCtrlTab(ushort mod) {
    assert(tabSys.handleEvent(
      makeModKeyDown(Keycode.tab, Scancode.tab, mod), tabCtx
    ).consumed);
  }

  const size_t last = getPageCount() - 1;
  dispatchCtrlTab(Keymod.lctrl);
  assert(demoCtrl.tracker.getModel().activePage == 10);
  assert(demoCtrl.tabsTracker.getModel().activeTab == 10);
  dispatchCtrlTab(Keymod.rctrl | Keymod.lshift);
  assert(demoCtrl.tracker.getModel().activePage == 9);
  demoCtrl.handleEvent(fire(cmds.goPage1));
  assert(demoCtrl.tracker.getModel().activePage == 0);
  dispatchCtrlTab(Keymod.rctrl | Keymod.lshift);
  assert(demoCtrl.tracker.getModel().activePage == last);
  assert(demoCtrl.tabsTracker.getModel().activeTab == last);
  dispatchCtrlTab(Keymod.lctrl);
  assert(demoCtrl.tracker.getModel().activePage == 0);

  // Quit: Q and Esc are bound; the command quits
  assert(bound(makeKeyDown(Keycode.q, Scancode.q), cmds.quit));
  assert(bound(makeKeyDown(Keycode.escape, Scancode.escape), cmds.quit));
  assert(!demoCtrl.tracker.getModel().quitRequested);
  assert(demoCtrl.handleEvent(fire(cmds.quit)) == HandleResult.consumedQuit());
  assert(demoCtrl.tracker.getModel().quitRequested);
}
