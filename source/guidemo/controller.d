/**
 * controller.d - Shared application controller for guidemo.
 */
module guidemo.controller;

import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.model : ModelTracker;
import yguilib.theme : ControlLook, ThemeKind;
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

/// Shared controller handling quit, theme and page switching across guidemo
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
    view.syncModels();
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
      if (fCommands.toggleTheme.matches(ev)) {
        toggleTheme();
        return HandleResult.consumed();
      }
      if (fCommands.toggleControlLook.matches(ev)) {
        toggleControlLook();
        return HandleResult.consumed();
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

  /// Switches to the next theme, after the last one to the first.
  void toggleTheme() {
    auto theme = getUiSystem().getTheme();
    theme.setKind(
      cast(ThemeKind) ((theme.getKind() + 1) % (ThemeKind.max + 1))
    );
  }

  void toggleControlLook() {
    auto theme = getUiSystem().getTheme();
    theme.setLook(theme.getLook() == ControlLook.relief
      ? ControlLook.flat
      : ControlLook.relief);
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
  import yguilib.controls.tabcontrol : registerTabControl;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
  import yguilib.uisystem : keyEventsSystem, makeHeadlessUiSystem,
    runQueuedEvents;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerTabControl(ui));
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

  ui.pushController(demoCtrl);
  WidgetSystemContext tabCtx;
  tabCtx.root = demoView.getRootWidget();
  tabCtx.host = ui;
  void collect(Widget w) {
    tabCtx.visibleWidgets ~= VisibleWidget(w, w.rect);
    foreach (child; w.getChildren()) {
      collect(child);
    }
  }
  collect(tabCtx.root);
  auto keySys = keyEventsSystem(ui);
  void dispatchCtrlTab(ushort mod) {
    assert(keySys.handleEvent(
      makeModKeyDown(Keycode.tab, Scancode.tab, mod), tabCtx
    ).consumed);
    runQueuedEvents(ui);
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

  // Ctrl+T cycles the themes.
  assert(bound(
    makeModKeyDown(Keycode.t, Scancode.t, Keymod.lctrl), cmds.toggleTheme
  ));
  assert(!bound(makeKeyDown(Keycode.t, Scancode.t), cmds.toggleTheme));
  assert(ui.getTheme().getKind() == ThemeKind.lightContrast);
  assert(demoCtrl.handleEvent(fire(cmds.toggleTheme)).consume);
  assert(ui.getTheme().getKind() == ThemeKind.dark);
  assert(demoCtrl.handleEvent(fire(cmds.toggleTheme)).consume);
  assert(ui.getTheme().getKind() == ThemeKind.light);
  assert(demoCtrl.handleEvent(fire(cmds.toggleTheme)).consume);
  assert(ui.getTheme().getKind() == ThemeKind.lightContrast);

  // Ctrl+Shift+T switches the look of the controls, not the theme.
  const lookKey = makeModKeyDown(
    Keycode.t, Scancode.t, Keymod.lctrl | Keymod.lshift
  );
  assert(bound(lookKey, cmds.toggleControlLook));
  assert(!bound(lookKey, cmds.toggleTheme));
  assert(ui.getTheme().getLook() == ControlLook.relief);
  assert(demoCtrl.handleEvent(fire(cmds.toggleControlLook)).consume);
  assert(ui.getTheme().getLook() == ControlLook.flat);
  assert(demoCtrl.handleEvent(fire(cmds.toggleControlLook)).consume);
  assert(ui.getTheme().getLook() == ControlLook.relief);
  assert(ui.getTheme().getKind() == ThemeKind.lightContrast);

  // Quit: Q and Esc are bound; the command quits
  assert(bound(makeKeyDown(Keycode.q, Scancode.q), cmds.quit));
  assert(bound(makeKeyDown(Keycode.escape, Scancode.escape), cmds.quit));
  assert(!demoCtrl.tracker.getModel().quitRequested);
  assert(demoCtrl.handleEvent(fire(cmds.quit)) == HandleResult.consumedQuit());
  assert(demoCtrl.tracker.getModel().quitRequested);
}
