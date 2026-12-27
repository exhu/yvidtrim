/**
 * filedialog_controller.d - Page 18 controller: stores the picked options,
 * shows the file dialogs and logs their result.
 */
module guidemo.pages.filedialog_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, FileDialogsPageModel;
import guidemo.pages.filedialog_page : FileDialogsPage, FileDialogsPageEvents;
import guidemo.pages.filedialog_preview : safeTextFromPath;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.controls.file_dialog : FileDialogEvents, FileDialogMode,
  FileDialogResult, showFileDialog;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle;
import yguilib.widgets.widget : Widget;

/// Parameters for constructing FileDialogsPageController.
alias FileDialogsPageControllerParams =
  PageControllerParams!(FileDialogsPage, ModelHandle!FileDialogsPageModel);

/// Controller driving the Page 18 options and file dialogs.
final class FileDialogsPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref FileDialogsPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fEvents = params.ui.getEvents().set!FileDialogsPageEvents();
    fDialogEvents = params.ui.getEvents().set!FileDialogEvents();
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
    syncPageStatus(fDemo, DemoPage.fileDialogs, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    page.syncControlModels();
    if (!isPageActive(fDemo.get(), DemoPage.fileDialogs)) {
      // The dialog layer is shared: close this page's dialogs with it.
      page.releaseDialog();
    }
    syncPageStatus(fDemo, DemoPage.fileDialogs, page.formatStatus());
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view) {
      return super.handleEvent(ev);
    }
    const EventId id = ev.getView().id;
    if (id == fEvents.openFile) {
      return showWithMode(FileDialogMode.openFile, null);
    }
    if (id == fEvents.saveFile) {
      return showWithMode(FileDialogMode.saveFile, "untitled");
    }
    if (id == fEvents.selectDirectory) {
      return showWithMode(FileDialogMode.selectDirectory, null);
    }
    if (id == fEvents.newFolderToggle || id == fEvents.previewToggle) {
      return toggle(id);
    }
    // Other owners' file dialogs send the same event.
    if (fDialogEvents.result.matches(ev) && page.getDialog() !is null &&
        ev.getView().widget is page.getDialog()) {
      return logResult(fDialogEvents.result.payload(ev));
    }
    return super.handleEvent(ev);
  }

private:
  /// `fileName` is allowed to be null.
  HandleResult showWithMode(FileDialogMode mode, string fileName) {
    Widget dialog = page.rebuildDialog(mode);
    showFileDialog(
      getUiSystem(), dialog, fModel.get().directory, fileName
    );
    return HandleResult.consumed();
  }

  HandleResult toggle(EventId id) {
    fModel.mutate((m) {
      if (id == fEvents.newFolderToggle) {
        m.newFolderButton = !m.newFolderButton;
      } else {
        m.previewPane = !m.previewPane;
      }
    });
    return HandleResult.consumed();
  }

  HandleResult logResult(in FileDialogResult result) {
    import std.path : dirName;

    const FileDialogMode mode = page.getDialogMode();
    const string text = textFromResult(mode, result);
    const model = fModel.get();
    string directory = model.directory;
    if (result.accepted) {
      directory = mode == FileDialogMode.selectDirectory
        ? result.path : dirName(result.path);
    }
    if (model.lastResult == text && model.directory == directory) {
      return HandleResult.consumed();
    }
    fModel.mutate((m) {
      m.lastResult = text;
      m.directory = directory;
    });
    return HandleResult.consumed();
  }

  /// The path comes first, so that the status bar shows it.
  static string textFromResult(
    FileDialogMode mode, in FileDialogResult result
  ) {
    static immutable string[FileDialogMode.max + 1] names = [
      FileDialogMode.openFile: "Open file",
      FileDialogMode.saveFile: "Save file",
      FileDialogMode.selectDirectory: "Select directory",
    ];
    if (!result.accepted) {
      return names[mode] ~ ": cancelled";
    }
    const string text = names[mode] ~ ": " ~ safeTextFromPath(result.path);
    const filters = FileDialogsPage.filtersFromMode(mode);
    return result.filterIndex < filters.length
      ? text ~ "\nFile type: " ~ filters[result.filterIndex].getCaption()
      : text;
  }

  const FileDialogsPageEvents fEvents;
  const FileDialogEvents fDialogEvents;
  ModelHandle!DemoModel fDemo;
  ModelHandle!FileDialogsPageModel fModel;
  FileDialogsPage page;
}

////// TESTS /////

// Options go to the model and the dialog; results are logged, also with a name
// that is no valid UTF-8; other dialogs' results pass through; switching pages
// closes the dialog.
unittest {
  import core.thread : Thread;
  import core.time : MonoTime, msecs, seconds;
  import guidemo.commands : registerGuidemoCommands;
  import guidemo.view : createHeaderTabsModel, DemoView, DemoViewParams;
  import std.file : exists, mkdir, rmdirRecurse, tempDir;
  import std.path : buildPath;
  import std.uuid : randomUUID;
  import yguilib.controls.dialog : activeDialog;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.switcher_comp : SwitcherModel;
  import yguilib.widgets.widget_view : passViewEvent;

  const string dir =
    buildPath(tempDir(), "guidemo_filedialog_" ~ randomUUID().toString);
  mkdir(dir);
  scope(exit) rmdirRecurse(dir);

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  registerGuidemoCommands(ui);
  auto store = ui.getModelStore();
  auto demoModel = new DemoModel();
  demoModel.activePage = DemoPage.fileDialogs;
  auto demoHandle = store.registerShared(demoModel);
  auto tabsHandle =
    store.registerShared(createHeaderTabsModel(DemoPage.fileDialogs));
  auto pagesModel = new SwitcherModel();
  pagesModel.activeIndex = DemoPage.fileDialogs;
  store.registerShared(pagesModel);

  DemoViewParams viewParams;
  viewParams.withUi(ui)
    .withDemoReader(demoHandle.reader())
    .withTabsHandle(tabsHandle)
    .withPagesModel(pagesModel);
  auto demoView = new DemoView(viewParams);
  auto pageModel = new FileDialogsPageModel();
  pageModel.directory = dir;
  auto pageHandle = store.registerShared(pageModel);
  auto page =
    new FileDialogsPage(ui, demoView.getContentWidget(), pageHandle.reader());
  FileDialogsPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new FileDialogsPageController(params);
  ui.pushController(ctrl);

  const events = ui.getEvents().set!FileDialogsPageEvents();
  const dialogEvents = ui.getEvents().set!FileDialogEvents();
  const m = pageHandle.get();

  void send(EventId id) {
    ui.sendAppEvent(ViewAppEventBuilder(id).build());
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
    Widget btn = find(page.getDialog(), name);
    assert(btn !is null, name);
    passViewEvent(ui, btn, ViewAppEventBuilder(
      btn.components.pressAction.event
    ).widget(btn).build());
    runQueuedEvents(ui);
  }

  void sendResult(FileDialogResult result) {
    ui.sendAppEvent(ViewAppEventBuilder(dialogEvents.result.id)
      .widget(page.getDialog()).payload(result).build());
    runQueuedEvents(ui);
  }

  send(events.newFolderToggle);
  send(events.previewToggle);
  assert(!m.newFolderButton && !m.previewPane);
  send(events.openFile);
  Widget first = page.getDialog();
  assert(activeDialog(ui) is first);
  assert(find(first, "demoFileDialogPreview") is null);
  assert(find(first, "demoFileDialogNewFolderBtn") is null);
  press("demoFileDialogCancelBtn");
  assert(activeDialog(ui) is null && m.lastResult == "Open file: cancelled");
  assert(m.directory == dir);

  // The dialog accepts once the directory was read by its thread.
  send(events.previewToggle);
  send(events.selectDirectory);
  assert(first.getReleased());
  assert(find(page.getDialog(), "demoFileDialogPreview") !is null);
  press("demoFileDialogAcceptBtn");
  const end = MonoTime.currTime + 10.seconds;
  while (activeDialog(ui) !is null) {
    assert(MonoTime.currTime < end, "the directory was not read");
    Thread.sleep(1.msecs);
    runQueuedEvents(ui);
  }
  runQueuedEvents(ui);
  assert(m.lastResult == "Select directory: " ~ dir, m.lastResult);
  assert(page.getLogLabelWidget().components.textLabel.caption ==
    m.lastResult);
  assert(demoHandle.get().statusText ==
    "Page 18: File Dialogs | Last result: " ~ m.lastResult);

  // Saving only logs the path; the bytes of the name are kept for the next
  // dialog, but not shown.
  send(events.saveFile);
  sendResult(FileDialogResult(true, dir ~ "/d\xFF/a\xFF.mov", 0));
  assert(m.lastResult == "Save file: " ~ dir ~ "/d\uFFFD/a\uFFFD.mov\n" ~
    "File type: Video containers (*.mov;*.webm;*.mkv)", m.lastResult);
  assert(m.directory == dir ~ "/d\xFF");
  assert(!exists(dir ~ "/d\xFF"));

  // Another owner's result is left alone.
  assert(!ctrl.handleEvent(ViewAppEventBuilder(dialogEvents.result.id)
    .widget(demoView.getContentWidget())
    .payload(FileDialogResult(false, null, 0)).build()).consume);

  // Switching pages closes the dialog.
  send(events.openFile);
  Widget last = page.getDialog();
  assert(activeDialog(ui) is last);
  demoHandle.mutate((dm) { dm.activePage = DemoPage.dialogs; });
  runQueuedEvents(ui);
  assert(last.getReleased() && activeDialog(ui) is null);
  assert(page.getDialog() is null);
}
