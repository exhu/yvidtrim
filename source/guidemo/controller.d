/**
 * controller.d - Shared application controller for guidemo.
 */
module guidemo.controller;

import yguilib.controller : DefaultController, HandleResult;
import yguilib.controls.tabcontrol : TabsModel;
import yguilib.events.app_event : AppEvent;
import yguilib.model_store : ModelHandle;
import yguilib.theme : ControlLook, ThemeKind;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.switcher_comp : SwitcherModel;

import guidemo.commands : GuidemoCommands, pageKeyCount;
import guidemo.demo_model_helpers : getPageCount;
import guidemo.model : DemoModel;
import guidemo.view : DemoEvents;

/// Parameters for constructing DemoController.
struct DemoControllerParams {
  UiSystem ui;

  /// Returns the shared demo model handle.
  ModelHandle!DemoModel getDemoHandle() {
    return fDemo.get;
  }

  /// Returns the header tab control model handle.
  ModelHandle!TabsModel getTabsHandle() {
    return fTabs.get;
  }

  /// Returns the page switcher model handle.
  ModelHandle!SwitcherModel getPagesHandle() {
    return fPages.get;
  }

  /// Sets the UI system.
  ref DemoControllerParams withUi(UiSystem ui) return {
    this.ui = ui;
    return this;
  }

  /// Sets the shared demo model handle.
  ref DemoControllerParams withDemoHandle(ModelHandle!DemoModel handle) return {
    fDemo = handle;
    return this;
  }

  /// Sets the header tab control model handle.
  ref DemoControllerParams withTabsHandle(ModelHandle!TabsModel handle) return {
    fTabs = handle;
    return this;
  }

  /// Sets the page switcher model handle.
  ref DemoControllerParams withPagesHandle(
    ModelHandle!SwitcherModel handle
  ) return {
    fPages = handle;
    return this;
  }

private:
  import std.typecons : Nullable;

  Nullable!(ModelHandle!DemoModel) fDemo;
  Nullable!(ModelHandle!TabsModel) fTabs;
  Nullable!(ModelHandle!SwitcherModel) fPages;
}

/// Shared controller handling quit, theme and page switching across guidemo
/// (debug draw and screenshots live in `yguilib.utils` controllers).
final class DemoController : DefaultController {
  @disable this();

  /// Constructs DemoController from fluent `params`.
  this(ref DemoControllerParams params) {
    assert(params.ui !is null, "UiSystem must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!DemoEvents();
    fCommands =
      params.ui.getCommands().getEventRegistry().set!GuidemoCommands();
    fDemo = params.getDemoHandle();
    fTabs = params.getTabsHandle();
    fPages = params.getPagesHandle();
    if (!fDemo.getSlotId().isNull) {
      params.ui.getModelStore().watchController(fDemo.getSlotId(), this);
    }
  }

  override void onModelsChanged() {
    const auto dm = fDemo.get();
    if (dm.quitRequested) {
      getUiSystem().requestQuit();
      return;
    }
    const size_t pageIdx = dm.activePage;
    if (fTabs.get().activeTab != pageIdx) {
      fTabs.mutate((tm) { tm.activeTab = pageIdx; });
    }
    const auto pm = fPages.get();
    if (pm.activeIndex != pageIdx ||
        pm.selectNone ||
        pm.activeName.length > 0) {
      fPages.mutate((sm) { sm.selectIndex(pageIdx); });
    }
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.view) {
      if (handleHeaderTabEvent(ev)) {
        return HandleResult.consumed();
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
        return HandleResult.consumed();
      }
    }

    return super.handleEvent(ev);
  }

private:
  bool handleHeaderTabEvent(in AppEvent ev) {
    if (!fEvents.headerTabSwitch.matches(ev)) {
      return false;
    }
    const size_t idx = fEvents.headerTabSwitch.payload(ev).index;
    if (idx < getPageCount() && fDemo.get().activePage != idx) {
      fDemo.mutate((m) { m.activePage = idx; });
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

  /// Handles the quit command: flags the model and requests quit.
  HandleResult handleQuit() {
    fDemo.mutate((m) { m.quitRequested = true; });
    getUiSystem().requestQuit();
    return HandleResult.consumed();
  }

  /// Handles the page switching commands (go to page N).
  /// Returns true if `ev` was one of them.
  bool handlePageCommand(in AppEvent ev) {
    const size_t count = getPageCount() < pageKeyCount
      ? getPageCount()
      : pageKeyCount;
    foreach (i; 0 .. count) {
      if (fCommands.goPage(i).matches(ev)) {
        if (fDemo.get().activePage != i) {
          fDemo.mutate((m) { m.activePage = i; });
        }
        return true;
      }
    }
    return false;
  }

  const DemoEvents fEvents;
  const GuidemoCommands fCommands;
  ModelHandle!DemoModel fDemo;
  ModelHandle!TabsModel fTabs;
  ModelHandle!SwitcherModel fPages;
}

unittest {
  import guidemo.commands : registerGuidemoCommands;
  import guidemo.view : createHeaderTabsModel, DemoView, DemoViewParams;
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
  auto store = ui.getModelStore();
  auto demoHandle = store.createShared!DemoModel();
  auto tabsHandle = store.registerShared(createHeaderTabsModel(0));
  auto pagesModel = new SwitcherModel();
  auto pagesHandle = store.registerShared(pagesModel);

  DemoViewParams viewParams;
  viewParams.withUi(ui)
    .withDemoReader(demoHandle.reader())
    .withTabsHandle(tabsHandle)
    .withPagesModel(pagesModel);
  auto demoView = new DemoView(viewParams);

  DemoControllerParams params;
  params.withUi(ui)
    .withDemoHandle(demoHandle)
    .withTabsHandle(tabsHandle)
    .withPagesHandle(pagesHandle);
  auto demoCtrl = new DemoController(params);
  ui.pushController(demoCtrl);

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
  assert(hrHeader.consume);
  runQueuedEvents(ui);
  assert(demoHandle.get().activePage == 3);
  assert(tabsHandle.get().activeTab == 3);
  assert(pagesHandle.get().activeIndex == 3);

  // Page commands (the key 6 selects page 6, [0] page 10)
  assert(bound(makeKeyDown(Keycode.key6, Scancode.key6), cmds.goPage6));
  assert(demoCtrl.handleEvent(fire(cmds.goPage6)).consume);
  runQueuedEvents(ui);
  assert(demoHandle.get().activePage == 5);
  assert(tabsHandle.get().activeTab == 5);
  assert(pagesHandle.get().activeIndex == 5);
  assert(bound(makeKeyDown(Keycode.key7, Scancode.key7), cmds.goPage7));
  demoCtrl.handleEvent(fire(cmds.goPage7));
  runQueuedEvents(ui);
  assert(demoHandle.get().activePage == 6);
  assert(tabsHandle.get().activeTab == 6);
  assert(bound(makeKeyDown(Keycode.key0, Scancode.key0), cmds.goPage10));
  demoCtrl.handleEvent(fire(cmds.goPage10));
  runQueuedEvents(ui);
  assert(demoHandle.get().activePage == 9);
  assert(tabsHandle.get().activeTab == 9);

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
  assert(demoHandle.get().activePage == 10);
  assert(tabsHandle.get().activeTab == 10);
  dispatchCtrlTab(Keymod.rctrl | Keymod.lshift);
  assert(demoHandle.get().activePage == 9);
  demoCtrl.handleEvent(fire(cmds.goPage1));
  runQueuedEvents(ui);
  assert(demoHandle.get().activePage == 0);
  dispatchCtrlTab(Keymod.rctrl | Keymod.lshift);
  assert(demoHandle.get().activePage == last);
  assert(tabsHandle.get().activeTab == last);
  dispatchCtrlTab(Keymod.lctrl);
  assert(demoHandle.get().activePage == 0);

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

  // Quit: Q and Esc are bound; the command requests quit
  assert(bound(makeKeyDown(Keycode.q, Scancode.q), cmds.quit));
  assert(bound(makeKeyDown(Keycode.escape, Scancode.escape), cmds.quit));
  assert(!demoHandle.get().quitRequested);
  assert(demoCtrl.handleEvent(fire(cmds.quit)) == HandleResult.consumed());
  assert(demoHandle.get().quitRequested);
}
