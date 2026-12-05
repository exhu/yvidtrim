/**
 * dialogs_controller.d - Page 15 controller opening the nested dialogs,
 * closing the top one on Esc, Close or (optionally) a backdrop click, and
 * logging the events.
 */
module guidemo.pages.dialogs_controller;

import guidemo.common : PageControllerParams, isKey, syncPageShellView,
  syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, DialogsPageModel;
import guidemo.pages.dialogs_page : DialogsPage, dialogsBackdropToggleEvent,
  dialogsChooseFileEvent, dialogsCloseEvent, dialogsOpenExportEvent,
  dialogsOpenFileEvent, dialogsSampleFileName;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.controls.dialog : activeDialog, closeDialog, showDialog;
import yguilib.controls.ui_layers : defaultDialogLayerBackdropEvent;
import yguilib.events : AppEvent;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.model : ModelTracker;
import yguilib.widget : Widget;

/// Parameters for constructing DialogsPageController.
alias DialogsPageControllerParams =
  PageControllerParams!(DialogsPage, ModelTracker!DialogsPageModel);

/// Controller driving the Page 15 dialogs and logging their events.
final class DialogsPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref DialogsPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    this.demoTracker = ModelTracker!DemoModel.from(params.demoTracker);
    this.tracker = ModelTracker!DialogsPageModel.from(params.trackers);
    this.page = params.page;
    syncPageShellView(
      this.demoTracker.model,
      DemoPage.dialogs,
      page.rootWidget()
    );
    syncPageStatus(this.demoTracker, DemoPage.dialogs, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override bool update() {
    const bool demoChanged = demoTracker.update();
    const bool pageChanged = tracker.update();
    if (!isPageActive(demoTracker.model, DemoPage.dialogs)) {
      // The dialog layer is shared: close this page's dialogs with it.
      closeDialog(uiSystem(), page.fileDialog());
      closeDialog(uiSystem(), page.exportDialog());
    }
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.dialogs,
      page.formatStatus()
    );
    if (statusChanged) {
      demoTracker.update();
    }
    return demoChanged || pageChanged || statusChanged;
  }

  override bool updateView() {
    page.update();
    syncPageShellView(
      demoTracker.model,
      DemoPage.dialogs,
      page.rootWidget()
    );
    return true;
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.kind == AppEvent.Kind.keyDown) {
      return handleKeyDown(ev);
    }
    if (ev.kind != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }
    switch (ev.view.eventName) {
    case dialogsOpenExportEvent:
      return openDialog(page.exportDialog(), "A: opened");
    case dialogsOpenFileEvent:
      return openDialog(page.fileDialog(), "B: opened (A hidden)");
    case dialogsChooseFileEvent:
      return chooseFile();
    case dialogsCloseEvent:
      return closeTop("Close");
    case defaultDialogLayerBackdropEvent:
      return backdropDown(ev);
    case dialogsBackdropToggleEvent:
      return toggleBackdrop();
    default:
      return super.handleEvent(ev);
    }
  }

private:
  /// Esc closes the top dialog of this page; other keys pass through.
  HandleResult handleKeyDown(AppEvent ev) {
    if (isKey(ev, Keycode.escape, Scancode.escape) && ownsTopDialog()) {
      return closeTop("Esc");
    }
    return super.handleEvent(ev);
  }

  /// Returns true if the visible dialog is one of this page's dialogs.
  bool ownsTopDialog() {
    Widget top = activeDialog(uiSystem());
    return top !is null &&
      (top is page.exportDialog() || top is page.fileDialog());
  }

  HandleResult openDialog(Widget dialog, string description) {
    showDialog(uiSystem(), dialog);
    logEvent(description);
    return updated();
  }

  /// Closes the top dialog (if it is this page's) and logs `how`.
  HandleResult closeTop(string how) {
    if (!ownsTopDialog()) {
      return HandleResult(HandleResult.Result.nothing, true);
    }
    Widget top = activeDialog(uiSystem());
    closeDialog(uiSystem(), top);
    logEvent(dialogLetter(top) ~ ": closed by " ~ how ~ shownSuffix());
    return updated();
  }

  /// Backdrop mouse-down on the shared dialog layer: other owners' dialogs
  /// are left to their controllers.
  HandleResult backdropDown(AppEvent ev) {
    if (!ownsTopDialog()) {
      return super.handleEvent(ev);
    }
    if (tracker.model.backdropCloses) {
      return closeTop("backdrop");
    }
    logEvent(dialogLetter(activeDialog(uiSystem())) ~ ": backdrop ignored");
    return updated();
  }

  /// Stores the sample file name and closes dialog B, showing A again.
  HandleResult chooseFile() {
    closeDialog(uiSystem(), page.fileDialog());
    auto m = tracker.edit();
    m.fileName = dialogsSampleFileName;
    m.lastEvent = "B: chose " ~ dialogsSampleFileName ~ shownSuffix();
    tracker.commit(m);
    return updated();
  }

  HandleResult toggleBackdrop() {
    auto m = tracker.edit();
    m.backdropCloses = !m.backdropCloses;
    m.lastEvent = m.backdropCloses
      ? "backdrop click closes"
      : "backdrop click ignored";
    tracker.commit(m);
    return updated();
  }

  /// Returns "A" or "B" for one of this page's dialogs.
  string dialogLetter(Widget dialog) {
    return dialog is page.exportDialog() ? "A" : "B";
  }

  /// Returns ", A shown" when dialog A became visible again, else "".
  string shownSuffix() {
    return activeDialog(uiSystem()) is page.exportDialog() ? ", A shown" : "";
  }

  void logEvent(string description) {
    auto m = tracker.edit();
    m.lastEvent = description;
    tracker.commit(m);
  }

  static HandleResult updated() {
    return HandleResult(HandleResult.Result.update, true);
  }

  ModelTracker!DemoModel demoTracker;
  ModelTracker!DialogsPageModel tracker;
  DialogsPage page;
}

////// TESTS /////

// A -> B -> back to A via Close, Esc, "Use" and the backdrop; the backdrop
// toggle; Esc without a dialog quits; switching pages closes the dialogs.
unittest {
  import guidemo.controller : DemoController, DemoControllerParams;
  import guidemo.view : DemoView, createHeaderTabsModel;
  import yguilib.controls.tabcontrol : TabsModel;
  import yguilib.controls.ui_layers : createDialogLayer;
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto demoModel = new DemoModel();
  demoModel.activePage = DemoPage.dialogs;
  auto demoTracker = ModelTracker!DemoModel(demoModel);
  auto tabsTracker = ModelTracker!TabsModel(
    createHeaderTabsModel(DemoPage.dialogs)
  );
  auto demoView = new DemoView(ui, demoTracker, tabsTracker);
  DemoControllerParams demoParams;
  demoParams.withUi(ui)
    .withTracker(demoTracker)
    .withView(demoView)
    .withTabsTracker(tabsTracker);
  auto demoCtrl = new DemoController(demoParams);

  auto layer = createDialogLayer(ui, demoView.rootWidget());
  auto pageTracker = ModelTracker!DialogsPageModel(new DialogsPageModel());
  auto page = new DialogsPage(ui, demoView.rootWidget(), pageTracker);
  DialogsPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker)
    .withPage(page);
  auto ctrl = new DialogsPageController(params);
  auto a = page.exportDialog();
  auto b = page.fileDialog();

  // Dispatches like the event loop: the page controller first.
  HandleResult dispatch(AppEvent ev) {
    const HandleResult r = ctrl.handleEvent(ev);
    return r.consume ? r : demoCtrl.handleEvent(ev);
  }

  HandleResult view(string name) {
    return dispatch(ViewAppEventBuilder(name).build());
  }

  AppEvent esc = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, 0, false)
  );

  void assertTop(Widget expected) {
    assert(activeDialog(ui) is expected);
    assert(layer.visible == (expected !is null));
    assert(a.visible == (expected is a));
    assert(b.visible == (expected is b));
  }

  assert(page.visible());
  assertTop(null);

  // A -> B (A hidden) -> Close shows A again -> Close hides the layer.
  view(dialogsOpenExportEvent);
  assertTop(a);
  assert(pageTracker.model.lastEvent == "A: opened");
  view(dialogsOpenFileEvent);
  assertTop(b);
  assert(pageTracker.model.lastEvent == "B: opened (A hidden)");
  view(dialogsCloseEvent);
  assertTop(a);
  assert(pageTracker.model.lastEvent == "B: closed by Close, A shown");
  view(dialogsCloseEvent);
  assertTop(null);
  assert(pageTracker.model.lastEvent == "A: closed by Close");

  // Esc closes the top dialog only, without quitting.
  view(dialogsOpenExportEvent);
  view(dialogsOpenFileEvent);
  assert(dispatch(esc).consume);
  assertTop(a);
  assert(pageTracker.model.lastEvent == "B: closed by Esc, A shown");
  assert(!demoTracker.model.quitRequested);

  // "Use" stores the file name and returns to A, which shows it.
  view(dialogsOpenFileEvent);
  view(dialogsChooseFileEvent);
  assertTop(a);
  assert(pageTracker.model.fileName == dialogsSampleFileName);
  assert(pageTracker.model.lastEvent == "B: chose clip-001.mp4, A shown");
  assert(ctrl.update());
  ctrl.updateView();
  assert(page.exportFileLabelWidget().components.textLabel.caption ==
    "Output file: clip-001.mp4");

  // A backdrop click closes the top dialog; when toggled off it is ignored.
  view(dialogsOpenFileEvent);
  view(defaultDialogLayerBackdropEvent);
  assertTop(a);
  assert(pageTracker.model.lastEvent == "B: closed by backdrop, A shown");
  view(dialogsBackdropToggleEvent);
  assert(!pageTracker.model.backdropCloses);
  view(defaultDialogLayerBackdropEvent);
  assertTop(a);
  assert(pageTracker.model.lastEvent == "A: backdrop ignored");
  assert(dispatch(esc).consume);
  assertTop(null);

  ctrl.update();
  ctrl.updateView();
  assert(page.logLabelWidget().components.textLabel.caption ==
    "Last event: A: closed by Esc\nBackdrop click: ignored\n" ~
    "File name: clip-001.mp4");
  assert(demoTracker.model.statusText ==
    "Page 15: Dialogs | Last: A: closed by Esc | Backdrop click: ignored");

  // Without an open dialog Esc reaches DemoController and quits.
  assert(dispatch(esc).isQuit());
  assert(demoTracker.model.quitRequested);

  // Switching pages closes the page's open dialogs.
  view(dialogsOpenExportEvent);
  view(dialogsOpenFileEvent);
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.popupMenu;
  demoTracker.commit(dm);
  ctrl.update();
  ctrl.updateView();
  assertTop(null);
  assert(!page.visible());
}
