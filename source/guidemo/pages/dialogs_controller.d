/**
 * dialogs_controller.d - Page 15 controller opening the nested dialogs,
 * closing the top one on Esc, Close or (optionally) a backdrop click, and
 * logging the events.
 */
module guidemo.pages.dialogs_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, DialogsPageModel;
import guidemo.pages.dialogs_page : DialogsPage, DialogsPageEvents,
  dialogsSampleFileName;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.controls.dialog : activeDialog, closeDialog, showDialog;
import yguilib.controls.ui_layers : UiLayerEvents;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.dialog_layer_comp : DialogLayerEvents;
import yguilib.widgets.text_edit_comp : TextEditPayload;

/// Parameters for constructing DialogsPageController.
alias DialogsPageControllerParams =
  PageControllerParams!(DialogsPage, ModelHandle!DialogsPageModel);

/// Controller driving the Page 15 dialogs and logging their events.
final class DialogsPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref DialogsPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!DialogsPageEvents();
    fDialogCancelEvent = params.ui.getEvents().set!DialogLayerEvents().cancel;
    fBackdropDownEvent =
      params.ui.getEvents().set!UiLayerEvents().dialogBackdropDown;
    fDemo = params.getDemo();
    fModel = params.getModels();
    page = params.page;
    auto store = params.ui.getModelStore();
    if (!fDemo.getSlotId().isNull) {
      store.watchController(fDemo.getSlotId(), this);
    }
    if (!fModel.getSlotId().isNull) {
      store.watchController(fModel.getSlotId(), this);
    }
    syncPageStatus(fDemo, DemoPage.dialogs, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    page.syncControlModels();
    if (!isPageActive(fDemo.get(), DemoPage.dialogs)) {
      // The dialog layer is shared: close this page's dialogs with it.
      closeDialog(getUiSystem(), page.getFileDialog());
      closeDialog(getUiSystem(), page.getExportDialog());
    }
    syncPageStatus(fDemo, DemoPage.dialogs, page.formatStatus());
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }
    const EventId id = ev.getView().id;
    if (id == fEvents.openExport) {
      return openDialog(page.getExportDialog(), "A: opened");
    }
    if (id == fEvents.openFile) {
      return openDialog(page.getFileDialog(), "B: opened (A hidden)");
    }
    if (id == fEvents.chooseFile) {
      return chooseFile();
    }
    if (id == fEvents.close) {
      return closeTop("Close");
    }
    if (id == fDialogCancelEvent) {
      return cancelDialog(ev);
    }
    if (id == fBackdropDownEvent) {
      return backdropDown(ev);
    }
    if (id == fEvents.backdropToggle) {
      return toggleBackdrop();
    }
    return handleExportControl(ev);
  }

private:
  /// Events of the title field, checkbox and "Check" buttons of dialog A.
  HandleResult handleExportControl(AppEvent ev) {
    const EventId id = ev.getView().id;
    if (id == fEvents.titleEdited) {
      const string text = ev.getView().payload.get!TextEditPayload().text;
      fModel.mutate((m) {
        m.title = text;
        m.lastEvent = "A: title \"" ~ text ~ "\"";
      });
      return HandleResult.consumed();
    }
    if (id == fEvents.keepToggle) {
      fModel.mutate((m) {
        m.keepSubtitles = !m.keepSubtitles;
        m.lastEvent = m.keepSubtitles
          ? "A: keep subtitles on" : "A: keep subtitles off";
      });
      return HandleResult.consumed();
    }
    if (id == fEvents.checkAudio || id == fEvents.checkVideo) {
      logEvent(id == fEvents.checkAudio ? "A: check audio" : "A: check video");
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

  /// Dialog cancel (Esc) from one of this page's dialogs closes the top
  /// dialog; other owners' cancels pass through.
  HandleResult cancelDialog(AppEvent ev) {
    Widget from = ev.getView().widget;
    if (from is null ||
        (from !is page.getExportDialog() && from !is page.getFileDialog())) {
      return super.handleEvent(ev);
    }
    return closeTop("Esc");
  }

  /// Returns true if the visible dialog is one of this page's dialogs.
  bool ownsTopDialog() {
    Widget top = activeDialog(getUiSystem());
    return top !is null &&
      (top is page.getExportDialog() || top is page.getFileDialog());
  }

  HandleResult openDialog(Widget dialog, string description) {
    showDialog(getUiSystem(), dialog);
    logEvent(description);
    return updated();
  }

  /// Closes the top dialog (if it is this page's) and logs `how`.
  HandleResult closeTop(string how) {
    if (!ownsTopDialog()) {
      return HandleResult.consumed();
    }
    Widget top = activeDialog(getUiSystem());
    closeDialog(getUiSystem(), top);
    logEvent(dialogLetter(top) ~ ": closed by " ~ how ~ getShownSuffix());
    return updated();
  }

  /// Backdrop mouse-down on the shared dialog layer: other owners' dialogs
  /// are left to their controllers.
  HandleResult backdropDown(AppEvent ev) {
    if (!ownsTopDialog()) {
      return super.handleEvent(ev);
    }
    if (fModel.get().backdropCloses) {
      return closeTop("backdrop");
    }
    logEvent(dialogLetter(activeDialog(getUiSystem())) ~ ": backdrop ignored");
    return updated();
  }

  /// Stores the sample file name and closes dialog B, showing A again.
  HandleResult chooseFile() {
    closeDialog(getUiSystem(), page.getFileDialog());
    const string suffix = getShownSuffix();
    fModel.mutate((m) {
      m.fileName = dialogsSampleFileName;
      m.lastEvent = "B: chose " ~ dialogsSampleFileName ~ suffix;
    });
    return HandleResult.consumed();
  }

  HandleResult toggleBackdrop() {
    fModel.mutate((m) {
      m.backdropCloses = !m.backdropCloses;
      m.lastEvent = m.backdropCloses
        ? "backdrop click closes"
        : "backdrop click ignored";
    });
    return HandleResult.consumed();
  }

  /// Returns "A" or "B" for one of this page's dialogs.
  string dialogLetter(Widget dialog) {
    return dialog is page.getExportDialog() ? "A" : "B";
  }

  /// Returns ", A shown" when dialog A became visible again, else "".
  string getShownSuffix() {
    return activeDialog(getUiSystem())
      is page.getExportDialog() ? ", A shown" : "";
  }

  void logEvent(string description) {
    fModel.mutate((m) { m.lastEvent = description; });
  }

  static HandleResult updated() {
    return HandleResult.consumed();
  }

  const DialogsPageEvents fEvents;
  const EventId fDialogCancelEvent;
  const EventId fBackdropDownEvent;
  ModelHandle!DemoModel fDemo;
  ModelHandle!DialogsPageModel fModel;
  DialogsPage page;
}

////// TESTS /////

// A -> B -> back to A via Close, Esc, "Use" and the backdrop; the backdrop
// toggle; Esc without a dialog quits; switching pages closes the dialogs.
unittest {
  import guidemo.commands : registerGuidemoCommands;
  import guidemo.controller : DemoController, DemoControllerParams;
  import guidemo.view : DemoView, DemoViewParams, createHeaderTabsModel;
  import yguilib.commands.registry : CommandPayload, CommandPhase,
    CommandSource;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.events.keyboard : Keycode, Scancode;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.switcher_comp : SwitcherModel;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  const cmds = registerGuidemoCommands(ui);
  auto store = ui.getModelStore();
  auto demoModel = new DemoModel();
  demoModel.activePage = DemoPage.dialogs;
  auto demoHandle = store.registerShared(demoModel);
  auto tabsHandle =
    store.registerShared(createHeaderTabsModel(DemoPage.dialogs));
  auto pagesModel = new SwitcherModel();
  pagesModel.activeIndex = DemoPage.dialogs;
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

  auto layer = ui.getDialogLayer();
  auto pageHandle = store.createShared!DialogsPageModel();
  auto page = new DialogsPage(
    ui, demoView.getContentWidget(), pageHandle.reader()
  );
  DialogsPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new DialogsPageController(params);
  ui.pushController(ctrl);
  auto a = page.getExportDialog();
  auto b = page.getFileDialog();

  // Dispatches like the event loop: the page controller first; while a
  // dialog is shown the blocking context keeps raw input from both controllers.
  HandleResult dispatch(AppEvent ev) {
    if ((ev.isKeyboardEvent() || ev.isMouseEvent()) &&
        ui.hasBlockingInputContext()) {
      return HandleResult.nothing();
    }
    const HandleResult r = ctrl.handleEvent(ev);
    return r.consume ? r : demoCtrl.handleEvent(ev);
  }

  const events = ui.getEvents().set!DialogsPageEvents();
  const dialogCancelEv = ui.getEvents().set!DialogLayerEvents().cancel;
  const backdropDownEv = ui.getEvents().set!UiLayerEvents().dialogBackdropDown;

  HandleResult view(EventId id) {
    return dispatch(ViewAppEventBuilder(id).build());
  }

  AppEvent esc = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, 0, false)
  );

  // Esc as the event loop delivers it: blocked for the controllers while a
  // dialog is shown, where the dialog layer sends a cancel from the top
  // dialog instead.
  HandleResult pressEsc() {
    const HandleResult r = dispatch(esc);
    if (!ui.hasBlockingInputContext()) {
      return r;
    }
    assert(!r.consume);
    return dispatch(
      ViewAppEventBuilder(dialogCancelEv).widget(activeDialog(ui)).build()
    );
  }

  void assertTop(Widget expected) {
    assert(activeDialog(ui) is expected);
    assert(layer.visible == (expected !is null));
    assert(a.visible == (expected is a));
    assert(b.visible == (expected is b));
  }

  assert(page.getVisible());
  assertTop(null);

  // A -> B (A hidden) -> Close shows A again -> Close hides the layer.
  view(events.openExport);
  assertTop(a);
  assert(pageHandle.get().lastEvent == "A: opened");
  view(events.openFile);
  assertTop(b);
  assert(pageHandle.get().lastEvent == "B: opened (A hidden)");
  view(events.close);
  assertTop(a);
  assert(pageHandle.get().lastEvent == "B: closed by Close, A shown");
  view(events.close);
  assertTop(null);
  assert(pageHandle.get().lastEvent == "A: closed by Close");

  // Esc closes the top dialog only, without quitting.
  view(events.openExport);
  view(events.openFile);
  assert(pressEsc().consume);
  assertTop(a);
  assert(pageHandle.get().lastEvent == "B: closed by Esc, A shown");
  // A cancel that is not from this page's dialogs is left alone.
  assert(!view(dialogCancelEv).consume);
  assertTop(a);
  assert(!demoHandle.get().quitRequested);

  // "Use" stores the file name and returns to A, which shows it.
  view(events.openFile);
  view(events.chooseFile);
  assertTop(a);
  assert(pageHandle.get().fileName == dialogsSampleFileName);
  assert(pageHandle.get().lastEvent == "B: chose clip-001.mp4, A shown");
  runQueuedEvents(ui);
  assert(page.getExportFileLabelWidget().components.textLabel.caption ==
    "Output file: clip-001.mp4");

  // A backdrop click closes the top dialog; when toggled off it is ignored.
  view(events.openFile);
  view(backdropDownEv);
  assertTop(a);
  assert(pageHandle.get().lastEvent == "B: closed by backdrop, A shown");
  view(events.backdropToggle);
  assert(!pageHandle.get().backdropCloses);
  view(backdropDownEv);
  assertTop(a);
  assert(pageHandle.get().lastEvent == "A: backdrop ignored");
  assert(pressEsc().consume);
  assertTop(null);

  runQueuedEvents(ui);
  assert(page.getLogLabelWidget().components.textLabel.caption ==
    "Last event: A: closed by Esc\nBackdrop click: ignored\n" ~
    "File name: clip-001.mp4");
  assert(demoHandle.get().statusText ==
    "Page 15: Dialogs | Last: A: closed by Esc | Backdrop click: ignored");

  // Switching pages closes the page's open dialogs.
  view(events.openExport);
  view(events.openFile);
  demoHandle.mutate((dm) { dm.activePage = DemoPage.popupMenu; });
  runQueuedEvents(ui);
  assertTop(null);

  // Without an open dialog Esc (bound to quit) quits via DemoController.
  assert(!ui.hasBlockingInputContext());
  assert(ui.getCommands().findKeyBinding(
    AppEvent.KeyData(1, Keycode.escape, Scancode.escape, 0, false), false
  ).command == cmds.quit.id);
  assert(dispatch(cmds.quit.make(null, CommandPayload(
    CommandPhase.press, false, CommandSource.key
  ))).consume);
  assert(demoHandle.get().quitRequested);
}

// The access keys of both dialogs in the full demo, through the event loop:
// the controls respond and their events are logged.
unittest {
  import guidemo.demo_ui : buildDemoUi;
  import std.logger : sharedLog;
  import yguilib.app : App;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
  import yguilib.uisystem : runQueuedEvents;
  import yguilib.widgets.input_comp : AccessKey;

  // `App` replaces the logger.
  auto prevLog = sharedLog;
  scope (exit) sharedLog = prevLog;
  // The window is never created: it only gives the systems the widget tree.
  auto app = App.makeAppWithTitleWh("dialogs_access_keys", 1280, 720);
  auto ui = app.getUi();
  auto demo = buildDemoUi(ui, DemoPage.dialogs);
  app.withRootWidget(demo.view.getRootWidget());
  const events = ui.getEvents().set!DialogsPageEvents();

  Widget find(Widget w, string name) {
    if (w.name == name) {
      return w;
    }
    foreach (child; w.getChildren()) {
      if (auto found = find(child, name)) {
        return found;
      }
    }
    return null;
  }

  Widget named(string name) {
    Widget w = find(demo.view.getRootWidget(), name);
    assert(w !is null, name);
    return w;
  }

  void send(AppEvent ev) {
    ui.sendAppEvent(ev);
    runQueuedEvents(ui);
  }

  /// Presses and releases Alt+`key`, a lower-case letter.
  void alt(char key) {
    const k = AppEvent.KeyData(
      1, cast(Keycode) key, cast(Scancode)(Scancode.a + (key - 'a')),
      Keymod.lalt, false
    );
    send(AppEvent.keyEvent(AppEvent.Kind.keyDown, k));
    send(AppEvent.keyEvent(AppEvent.Kind.keyUp, k));
  }

  void assertLogged(string event) {
    import std.algorithm.searching : startsWith;

    const string log =
      named("dialogsLogLabel").components.textLabel.caption;
    assert(log.startsWith("Last event: " ~ event ~ "\n"), log);
  }

  send(ViewAppEventBuilder(events.openExport).build());
  assert(activeDialog(ui).name == "dialogsExportCard");

  // The label focuses the field; its edit is committed by the next key.
  auto field = named("dialogsTitleEdit");
  assert(field.components.textEdit.getDisplayText() == "My clip");
  field.components.textEdit.measurer = (string s) => s.length * 8.0f;
  assert(named("dialogsTitleLabel").components.accessKey.action ==
    AccessKey.Action.focus);
  alt('t');
  assert(ui.getFocusedWidget() is field);
  assertLogged("A: opened");
  send(AppEvent.textEvent(
    AppEvent.Kind.textInput, AppEvent.TextData(1, "!")
  ));
  const string typed = field.components.textEdit.getDisplayText();
  assert(typed != "My clip");

  // Two buttons share C: it moves the focus and presses none.
  alt('c');
  assert(ui.getFocusedWidget() is named("dialogsCheckAudioBtn"));
  assertLogged("A: title \"" ~ typed ~ "\"");
  assert(field.components.textEdit.tracker.getModel().text == typed);
  alt('c');
  assert(ui.getFocusedWidget() is named("dialogsCheckVideoBtn"));
  assertLogged("A: title \"" ~ typed ~ "\"");
  send(ViewAppEventBuilder(events.checkAudio).build());
  assertLogged("A: check audio");
  foreach (kind; [AppEvent.Kind.keyDown, AppEvent.Kind.keyUp]) {
    send(AppEvent.keyEvent(kind, AppEvent.KeyData(
      1, Keycode.return_, Scancode.return_, 0, false
    )));
  }
  assertLogged("A: check video");

  alt('k');
  assertLogged("A: keep subtitles on");
  assert(ui.getFocusedWidget() is named("dialogsKeepCb"));
  alt('k');
  assertLogged("A: keep subtitles off");

  // Dialog B has its own keys; those of A are off while it is hidden.
  alt('f');
  assert(activeDialog(ui).name == "dialogsFileCard");
  alt('k');
  assertLogged("B: opened (A hidden)");
  alt('u');
  assert(activeDialog(ui).name == "dialogsExportCard");
  assertLogged("B: chose " ~ dialogsSampleFileName ~ ", A shown");
}
