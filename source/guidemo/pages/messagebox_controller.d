/**
 * messagebox_controller.d - Page 17 controller: stores the picked options,
 * shows the message box and logs its result.
 */
module guidemo.pages.messagebox_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, MessageBoxPageModel;
import guidemo.pages.messagebox_page : MessageBoxPage, MessageBoxPageEvents;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.controls.combobox : ComboBoxSelection;
import yguilib.controls.dialog : closeDialog, showDialog;
import yguilib.controls.message_box : MessageBoxButtons, MessageBoxEvents,
  MessageBoxIcon;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.widgets.widget : Widget;

/// Parameters for constructing MessageBoxPageController.
alias MessageBoxPageControllerParams =
  PageControllerParams!(MessageBoxPage, ModelTracker!MessageBoxPageModel);

/// Controller driving the Page 17 options and message box.
final class MessageBoxPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref MessageBoxPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!MessageBoxPageEvents();
    fBoxEvents = params.ui.getEvents().set!MessageBoxEvents();
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.tracker =
      ModelTracker!MessageBoxPageModel.from(params.getTrackers());
    this.page = params.page;
    syncPageStatus(
      this.demoTracker, DemoPage.messageBox, page.formatStatus()
    );
  }

  invariant {
    assert(page !is null);
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    const bool pageChanged = tracker.update();
    if (pageChanged) {
      page.syncModels();
    }
    Widget box = page.getBox();
    if (box !is null &&
        !isPageActive(demoTracker.getModel(), DemoPage.messageBox)) {
      // The dialog layer is shared: close this page's box with it.
      closeDialog(getUiSystem(), box);
    }
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.messageBox,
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
    if (id == fEvents.show) {
      showDialog(getUiSystem(), page.rebuildBox());
      return HandleResult.consumedUpdate();
    }
    if (id == fEvents.buttonsChanged || id == fEvents.iconChanged ||
        id == fEvents.defaultChanged) {
      return pick(id, ev.getView().payload.get!ComboBoxSelection().index);
    }
    if (id == fEvents.helpToggle || id == fEvents.longToggle) {
      return toggle(id);
    }
    // Other owners' message boxes send the same event.
    if (fBoxEvents.result.matches(ev) && page.getBox() !is null &&
        ev.getView().widget is page.getBox()) {
      return logResult(ev);
    }
    return super.handleEvent(ev);
  }

private:
  HandleResult pick(EventId id, size_t index) {
    auto m = tracker.edit();
    if (id == fEvents.buttonsChanged) {
      m.buttons = cast(MessageBoxButtons) index;
    } else if (id == fEvents.iconChanged) {
      m.icon = cast(MessageBoxIcon) index;
    } else {
      m.defaultButton = cast(int) index + 1;
    }
    tracker.commit(m);
    return HandleResult.consumedUpdate();
  }

  HandleResult toggle(EventId id) {
    auto m = tracker.edit();
    if (id == fEvents.helpToggle) {
      m.helpButton = !m.helpButton;
    } else {
      m.longMessage = !m.longMessage;
    }
    tracker.commit(m);
    return HandleResult.consumedUpdate();
  }

  HandleResult logResult(AppEvent ev) {
    import std.conv : to;

    const string result = fBoxEvents.result.payload(ev).to!string;
    if (tracker.getModel().lastResult == result) {
      return HandleResult.consumed();
    }
    auto m = tracker.edit();
    m.lastResult = result;
    tracker.commit(m);
    return HandleResult.consumedUpdate();
  }

  const MessageBoxPageEvents fEvents;
  const MessageBoxEvents fBoxEvents;
  ModelTracker!DemoModel demoTracker;
  ModelTracker!MessageBoxPageModel tracker;
  MessageBoxPage page;
}

////// TESTS /////

// Options go to the model and the box; its result is logged; other boxes'
// results pass through; switching pages closes the box.
unittest {
  import guidemo.commands : registerGuidemoCommands;
  import guidemo.view : DemoView, DemoViewParams, createHeaderTabsModel;
  import yguilib.controls.dialog : activeDialog, isDialogOpen;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.icon_comp : VectorIcon;
  import yguilib.widgets.switcher_comp : SwitcherModel;
  import yguilib.widgets.widget_view : passViewEvent;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  registerGuidemoCommands(ui);
  auto store = ui.getModelStore();
  auto demoModel = new DemoModel();
  demoModel.activePage = DemoPage.messageBox;
  auto demoHandle = store.registerShared(demoModel);
  auto demoTracker = ModelTracker!DemoModel(demoModel);
  auto tabsHandle =
    store.registerShared(createHeaderTabsModel(DemoPage.messageBox));
  auto pagesModel = new SwitcherModel();
  pagesModel.activeIndex = DemoPage.messageBox;
  store.registerShared(pagesModel);

  DemoViewParams viewParams;
  viewParams.withUi(ui)
    .withDemoReader(demoHandle.reader())
    .withTabsHandle(tabsHandle)
    .withPagesModel(pagesModel);
  auto demoView = new DemoView(viewParams);
  auto pageTracker =
    ModelTracker!MessageBoxPageModel(new MessageBoxPageModel());
  auto page =
    new MessageBoxPage(ui, demoView.getContentWidget(), pageTracker);
  MessageBoxPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker)
    .withPage(page);
  auto ctrl = new MessageBoxPageController(params);
  ui.pushController(ctrl);

  const events = ui.getEvents().set!MessageBoxPageEvents();

  void send(EventId id) {
    ui.sendAppEvent(ViewAppEventBuilder(id).build());
    runQueuedEvents(ui);
  }

  void pickItem(EventId id, size_t index) {
    ui.sendAppEvent(
      ViewAppEventBuilder(id).payload(ComboBoxSelection(index)).build()
    );
    runQueuedEvents(ui);
  }

  static Widget find(Widget w, string name) {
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

  void press(string name) {
    Widget btn = find(page.getBox(), name);
    assert(btn !is null, name);
    passViewEvent(ui, btn, ViewAppEventBuilder(
      btn.components.pressAction.event
    ).widget(btn).build());
    runQueuedEvents(ui);
  }

  pickItem(events.buttonsChanged, MessageBoxButtons.okCancel);
  pickItem(events.iconChanged, MessageBoxIcon.error);
  pickItem(events.defaultChanged, 1);
  // Each checkbox shows its option right after the change.
  bool hasMark(string name) {
    Widget cb = find(page.getRootWidget(), name);
    return cb.getChildren()[0].components.icon.getIcon() != VectorIcon.init;
  }

  assert(!hasMark("messageBoxHelpCb") && !hasMark("messageBoxLongCb"));
  send(events.helpToggle);
  assert(hasMark("messageBoxHelpCb"));
  send(events.helpToggle);
  assert(!hasMark("messageBoxHelpCb"));
  send(events.helpToggle);
  send(events.longToggle);
  assert(hasMark("messageBoxHelpCb") && hasMark("messageBoxLongCb"));
  const m = pageTracker.getModel();
  assert(m.buttons == MessageBoxButtons.okCancel);
  assert(m.icon == MessageBoxIcon.error && m.defaultButton == 2);
  assert(m.helpButton && m.longMessage);

  send(events.show);
  auto box = page.getBox();
  assert(activeDialog(ui) is box);
  assert(find(box, "demoMessageBoxIcon") !is null);
  assert(find(box, "demoMessageBoxCancelBtn")
    .components.defaultButton !is null);

  // Help is logged and leaves the box open; Cancel closes it.
  press("demoMessageBoxHelpBtn");
  assert(m.lastResult == "help" && activeDialog(ui) is box);
  press("demoMessageBoxCancelBtn");
  assert(m.lastResult == "cancel" && activeDialog(ui) is null);
  ctrl.update();
  ctrl.updateView();
  assert(page.getLogLabelWidget().components.textLabel.caption ==
    "Last result: cancel");
  assert(demoTracker.getModel().statusText ==
    "Page 17: Message Box | Last result: cancel");

  // Another owner's result is left alone.
  const boxEvents = ui.getEvents().set!MessageBoxEvents();
  assert(!ctrl.handleEvent(ViewAppEventBuilder(boxEvents.result.id)
    .widget(demoView.getContentWidget()).build()).consume);

  // "Show" again replaces the box; switching pages closes it.
  send(events.show);
  assert(box.getReleased() && activeDialog(ui) is page.getBox());
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.dialogs;
  demoTracker.commit(dm);
  ctrl.update();
  assert(!isDialogOpen(ui, page.getBox()));
}
