/**
 * controller.d - Shared application controller for guidemo.
 */
module guidemo.controller;

import std.logger : tracef;

import yguilib.controller : DefaultController, HandleResult;
import yguilib.events : AppEvent;
import yguilib.events.keyboard : KeyShortcut, Keycode, Keymod, Scancode;
import yguilib.model : ModelTracker;
import yguilib.uisystem : UiSystem;

import guidemo.common : isKey;
import guidemo.demo_model_helpers : pageCount;
import guidemo.model : DemoModel;
import yguilib.controls.tabcontrol : TabsModel;
import guidemo.view : DemoView, headerTabSwitchEvent;

/// Ctrl+Tab: next demo page (wraps).
enum nextPageShortcut = KeyShortcut(Keycode.tab, Scancode.tab, Keymod.ctrl);
/// Ctrl+Shift+Tab: previous demo page (wraps).
enum prevPageShortcut = KeyShortcut(
  Keycode.tab, Scancode.tab, Keymod.ctrl | Keymod.shift
);

/// Parameters for constructing DemoController.
struct DemoControllerParams {
  UiSystem ui;
  DemoView view;

  /// Returns the shared demo model tracker (must be set via `withTracker`).
  @property ref ModelTracker!DemoModel tracker() return {
    return fTracker.get;
  }

  /// Returns the header tab control model tracker.
  @property ref ModelTracker!TabsModel tabsTracker() return {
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
    this.view = params.view;
    this.tracker = ModelTracker!DemoModel.from(params.tracker);
    this.tabsTracker = ModelTracker!TabsModel.from(params.tabsTracker);
  }

  invariant {
    assert(view !is null);
  }

  override bool updateView() {
    view.update();
    return true;
  }

  override bool update() {
    if (tracker.model.quitRequested) {
      sendQuit();
      return false;
    }
    return tracker.update();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.kind == AppEvent.Kind.view) {
      if (handleHeaderTabEvent(ev)) {
        return HandleResult(HandleResult.Result.update, false);
      }
    }

    if (ev.kind == AppEvent.Kind.keyDown) {
      tracef("DemoController keyDown: key=0x%x scancode=%d",
        cast(uint) ev.keyData.key, cast(int) ev.keyData.scancode);
      // A focused text edit types Q, Esc and digits instead.
      const bool typing = uiSystem().textInputActive();
      if (!typing && (isKey(ev, Keycode.q, Scancode.q) ||
          isKey(ev, Keycode.escape, Scancode.escape))) {
        auto model = tracker.edit();
        model.quitRequested = true;
        tracker.commit(model);
        sendQuit();
        return HandleResult(HandleResult.Result.quit, true);
      }
      if (handleGlobalKeyDown(ev, typing)) {
        return HandleResult(HandleResult.Result.update, true);
      }
    }

    return super.handleEvent(ev);
  }

private:
  bool handleHeaderTabEvent(in AppEvent ev) {
    if (ev.view.eventName != headerTabSwitchEvent) {
      return false;
    }
    auto model = tracker.edit();
    const size_t prevPage = model.activePage;
    const size_t idx = cast(size_t) ev.view.value[0];
    if (idx < pageCount()) {
      model.activePage = idx;
    }
    const size_t newPage = model.activePage;
    tracker.commit(model);
    if (newPage != prevPage) {
      syncActiveTab(newPage);
    }
    return true;
  }

  /// Handles page switching keys; digit keys are skipped while `typing`
  /// (a text edit has focus). Returns true if the key was consumed.
  bool handleGlobalKeyDown(in AppEvent ev, bool typing) {
    bool consumed = false;
    auto model = tracker.edit();
    const size_t prevPage = model.activePage;

    // Plain Tab / Shift+Tab and F6 are left to the yguilib FocusSystem.
    if (nextPageShortcut.matches(ev)) {
      model.activePage = (model.activePage + 1) % pageCount();
      consumed = true;
    } else if (prevPageShortcut.matches(ev)) {
      model.activePage = (model.activePage + pageCount() - 1) % pageCount();
      consumed = true;
    } else if (!typing) {
      // [0] selects page 10
      static immutable Keycode[10] keycodes = [
        Keycode.key1, Keycode.key2, Keycode.key3,
        Keycode.key4, Keycode.key5, Keycode.key6,
        Keycode.key7, Keycode.key8, Keycode.key9,
        Keycode.key0,
      ];
      static immutable Scancode[10] scancodes = [
        Scancode.key1, Scancode.key2, Scancode.key3,
        Scancode.key4, Scancode.key5, Scancode.key6,
        Scancode.key7, Scancode.key8, Scancode.key9,
        Scancode.key0,
      ];
      const size_t count = pageCount() < keycodes.length
        ? pageCount()
        : keycodes.length;
      foreach (i; 0 .. count) {
        if (isKey(ev, keycodes[i], scancodes[i])) {
          model.activePage = i;
          consumed = true;
          break;
        }
      }
    }

    const size_t newPage = model.activePage;
    tracker.commit(model);
    if (newPage != prevPage) {
      syncActiveTab(newPage);
    }
    return consumed;
  }

  void syncActiveTab(size_t pageIdx) {
    if (tabsTracker.model.activeTab != pageIdx) {
      auto tabsModel = tabsTracker.edit();
      tabsModel.activeTab = pageIdx;
      tabsTracker.commit(tabsModel);
    }
  }

  DemoView view;
  ModelTracker!DemoModel tracker;
  ModelTracker!TabsModel tabsTracker;
}

unittest {
  import guidemo.view : createHeaderTabsModel;
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto tabsTracker = ModelTracker!TabsModel(createHeaderTabsModel(0));
  auto demoView = new DemoView(ui, demoTracker, tabsTracker);

  DemoControllerParams params;
  params.withUi(ui)
    .withTracker(demoTracker)
    .withView(demoView)
    .withTabsTracker(tabsTracker);
  auto demoCtrl = new DemoController(params);

  AppEvent makeKeyDown(Keycode k, Scancode sc) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, k, sc)
    );
  }

  // Page-specific view events must not be consumed by DemoController
  auto evSub = ViewAppEventBuilder("pageTabSwitch").value(2).build();
  auto hrSub = demoCtrl.handleEvent(evSub);
  assert(hrSub.result == HandleResult.Result.nothing);
  assert(!hrSub.consume);

  // Page-specific key events must not be consumed by DemoController
  auto hrD = demoCtrl.handleEvent(makeKeyDown(Keycode.d, Scancode.d));
  assert(hrD.result == HandleResult.Result.nothing);
  assert(!hrD.consume);

  // F1/F12 are left to the yguilib.utils debug draw/screenshot controllers
  assert(!demoCtrl.handleEvent(makeKeyDown(Keycode.f1, Scancode.f1)).consume);
  assert(
    !demoCtrl.handleEvent(makeKeyDown(Keycode.f12, Scancode.f12)).consume
  );

  // Header TabControl switch event verification
  auto evHeader = ViewAppEventBuilder(headerTabSwitchEvent).value(3).build();
  auto hrHeader = demoCtrl.handleEvent(evHeader);
  assert(hrHeader.result == HandleResult.Result.update);
  assert(!hrHeader.consume);
  assert(demoCtrl.tracker.model.activePage == 3);
  assert(demoCtrl.tabsTracker.model.activeTab == 3);
  assert(demoCtrl.update());
  assert(!demoCtrl.update());

  // Page 6 key switch
  auto evKey6 = makeKeyDown(Keycode.key6, Scancode.key6);
  auto hrPage6 = demoCtrl.handleEvent(evKey6);
  assert(hrPage6.consume);
  assert(demoCtrl.tracker.model.activePage == 5);
  assert(demoCtrl.tabsTracker.model.activeTab == 5);

  // Page 7 key switch
  auto evKey7 = makeKeyDown(Keycode.key7, Scancode.key7);
  auto hrPage7 = demoCtrl.handleEvent(evKey7);
  assert(hrPage7.consume);
  assert(demoCtrl.tracker.model.activePage == 6);
  assert(demoCtrl.tabsTracker.model.activeTab == 6);

  // [0] selects page 10
  auto evKey0 = makeKeyDown(Keycode.key0, Scancode.key0);
  assert(demoCtrl.handleEvent(evKey0).consume);
  assert(demoCtrl.tracker.model.activePage == 9);
  assert(demoCtrl.tabsTracker.model.activeTab == 9);

  // Plain Tab / Shift+Tab and F6 are left to the FocusSystem
  AppEvent makeModKeyDown(Keycode k, Scancode sc, ushort mod) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, k, sc, mod, false)
    );
  }

  assert(!demoCtrl.handleEvent(makeKeyDown(Keycode.tab, Scancode.tab))
    .consume);
  assert(!demoCtrl.handleEvent(
    makeModKeyDown(Keycode.tab, Scancode.tab, Keymod.lshift)
  ).consume);
  assert(!demoCtrl.handleEvent(makeKeyDown(Keycode.f6, Scancode.f6))
    .consume);
  assert(demoCtrl.tracker.model.activePage == 9);

  // Ctrl+Tab / Ctrl+Shift+Tab switch pages, wrapping both ways
  const size_t last = pageCount() - 1;
  auto ctrlTab =
    makeModKeyDown(Keycode.tab, Scancode.tab, Keymod.lctrl);
  auto ctrlShiftTab = makeModKeyDown(
    Keycode.tab, Scancode.tab, Keymod.rctrl | Keymod.lshift
  );
  assert(demoCtrl.handleEvent(ctrlTab).consume);
  assert(demoCtrl.tracker.model.activePage == 10);
  assert(demoCtrl.tabsTracker.model.activeTab == 10);
  assert(demoCtrl.handleEvent(ctrlShiftTab).consume);
  assert(demoCtrl.tracker.model.activePage == 9);
  demoCtrl.handleEvent(makeKeyDown(Keycode.key1, Scancode.key1));
  assert(demoCtrl.tracker.model.activePage == 0);
  assert(demoCtrl.handleEvent(ctrlShiftTab).consume);
  assert(demoCtrl.tracker.model.activePage == last);
  assert(demoCtrl.tabsTracker.model.activeTab == last);
  assert(demoCtrl.handleEvent(ctrlTab).consume);
  assert(demoCtrl.tracker.model.activePage == 0);
}

// While a text edit has focus, Q, Esc and digit keys are left to it;
// Ctrl+Tab still switches pages.
unittest {
  import guidemo.view : createHeaderTabsModel;
  import yguilib.controls.text_edit : TextEditBuilder;
  import yguilib.widget.text_edit_comp : TextEditModel;
  import yguilib.render.render_types : RectF;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto tabsTracker = ModelTracker!TabsModel(createHeaderTabsModel(0));
  auto demoView = new DemoView(ui, demoTracker, tabsTracker);
  DemoControllerParams params;
  params.withUi(ui)
    .withTracker(demoTracker)
    .withView(demoView)
    .withTabsTracker(tabsTracker);
  auto demoCtrl = new DemoController(params);

  auto editTracker = ModelTracker!TextEditModel(new TextEditModel());
  TextEditBuilder b;
  auto edit = b.tracker(editTracker)
    .build(ui, demoView.contentWidget(), RectF(10, 10, 100, 28));

  AppEvent keyDown(Keycode k, Scancode sc, ushort mod) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, k, sc, mod, false)
    );
  }

  ui.focusWidget(edit);
  assert(ui.textInputActive());
  assert(!demoCtrl.handleEvent(keyDown(Keycode.q, Scancode.q, 0)).consume);
  assert(!demoCtrl.handleEvent(keyDown(Keycode.escape, Scancode.escape, 0))
    .consume);
  assert(!demoCtrl.handleEvent(keyDown(Keycode.key3, Scancode.key3, 0))
    .consume);
  assert(!demoCtrl.tracker.model.quitRequested);
  assert(demoCtrl.tracker.model.activePage == 0);
  assert(demoCtrl.handleEvent(
    keyDown(Keycode.tab, Scancode.tab, Keymod.lctrl)
  ).consume);
  assert(demoCtrl.tracker.model.activePage == 1);

  // Without a focused text edit the digit keys switch pages again.
  ui.clearFocus();
  assert(!ui.textInputActive());
  assert(demoCtrl.handleEvent(keyDown(Keycode.key3, Scancode.key3, 0))
    .consume);
  assert(demoCtrl.tracker.model.activePage == 2);
}
