/**
 * demo_ui.d - Builds the complete guidemo UI: the shell view, all pages and
 * their controllers.
 */
module guidemo.demo_ui;

import yguilib.controls.register : registerStandardControls;
import yguilib.controls.scrollable_textbox :
  ScrollableTextBoxMenuLayerBuilder;
import yguilib.controls.text_input : TextInputMenuLayerBuilder;
import yguilib.model_store : ModelHandle;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.switcher_comp : SwitcherModel;
import yguilib.widgets.widget : Widget;

import guidemo.commands : registerGuidemoCommands;
import guidemo.controller : DemoController, DemoControllerParams;
import guidemo.hover_button : HoverButtonController;
import guidemo.model : ButtonPageModel, ButtonSystemPageModel,
  CanvasPageModel, DemoModel, DemoPage, DialogsPageModel,
  FileDialogsPageModel, GamepadPageModel, KnobPageModel,
  LayoutPainterPageModel, MessageBoxPageModel, PopupMenuPageModel,
  SimpleButtonPageModel, TextLabelPageModel;
import guidemo.pages.button_controller : ButtonPageController;
import guidemo.pages.button_page : ButtonPage;
import guidemo.pages.button_system_controller : ButtonSystemPageController;
import guidemo.pages.button_system_page : ButtonSystemPage;
import guidemo.pages.canvas_controller : CanvasPageController;
import guidemo.pages.canvas_page : CanvasPage;
import guidemo.pages.dialogs_controller : DialogsPageController;
import guidemo.pages.dialogs_page : DialogsPage;
import guidemo.pages.filedialog_controller : FileDialogsPageController;
import guidemo.pages.filedialog_page : FileDialogsPage;
import guidemo.pages.gamepad_controller : GamepadPageController;
import guidemo.pages.gamepad_page : GamepadPage;
import guidemo.pages.input_modes_controller : InputModesPageController;
import guidemo.pages.input_modes_page : InputModesPage, InputModesPageModel;
import guidemo.pages.knob_controller : KnobPageController;
import guidemo.pages.knob_page : KnobPage;
import guidemo.pages.layout_painter_controller : LayoutPainterPageController;
import guidemo.pages.layout_painter_page : LayoutPainterPage;
import guidemo.pages.messagebox_controller : MessageBoxPageController;
import guidemo.pages.messagebox_page : MessageBoxPage;
import guidemo.pages.popupmenu_controller : PopupMenuPageController;
import guidemo.pages.popupmenu_page : PopupMenuPage;
import guidemo.pages.scrollbars_controller : ScrollbarsPageController;
import guidemo.pages.scrollbars_page : ScrollbarsPage,
  ScrollbarsPageModels;
import guidemo.pages.simple_button_controller :
  SimpleButtonPageController;
import guidemo.pages.simple_button_page : SimpleButtonPage;
import guidemo.pages.tabcontrol_controller : TabControlPageController;
import guidemo.pages.tabcontrol_page : TabControlPage,
  TabControlPageModels;
import guidemo.pages.textedit_controller : TextEditPageController;
import guidemo.pages.textedit_page : TextEditPage, TextEditPageModels;
import guidemo.pages.textlabel_controller : TextLabelPageController;
import guidemo.pages.textlabel_page : TextLabelPage;
import guidemo.pages.video_controller : VideoPageController,
  VideoPageControllerParams;
import guidemo.pages.video_page : VideoPage, VideoPageModels;
import guidemo.pages.virtlist_controller : VirtListPageController;
import guidemo.pages.virtlist_page : VirtListPage, VirtListPageModels;
import guidemo.shimmer_system : ShimmerSystem;
import guidemo.view : DemoView, DemoViewParams, createHeaderTabsModel;

/// The built guidemo UI.
struct DemoUi {
  DemoView view;
  DemoModel model;
  /// Handle to the registered `DemoModel`.
  ModelHandle!DemoModel modelHandle;
  /// Page root widgets indexed by `DemoPage`.
  Widget[] pageRoots;
}

/**
 * Builds the shell view and all pages in `ui`, showing `startPage`, and pushes
 * their controllers. Call once per `UiSystem`.
 */
DemoUi buildDemoUi(UiSystem ui, DemoPage startPage) {
  assert(ui !is null, "UiSystem must not be null");
  // Register systems and reusable composite widget controllers.
  ui.registerWidgetSystem(new ShimmerSystem());
  registerStandardControls(ui);
  auto hoverBtnController = new HoverButtonController(ui);
  ui.pushController(hoverBtnController);

  // Commands and their keys come before the views that show them.
  registerGuidemoCommands(ui);

  // Create models and shell view before DemoController.
  auto store = ui.getModelStore();
  auto demoModel = new DemoModel();
  demoModel.activePage = startPage;
  auto demoHandle = store.registerShared(demoModel);
  auto tabsHandle = store.registerShared(createHeaderTabsModel(startPage));
  auto pagesModel = new SwitcherModel();
  pagesModel.activeIndex = startPage;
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
  ui.pushController(new DemoController(params));

  Widget[] pageRoots = registerDemoPages(
    ui, demoHandle, demoView.getPagesWidget(), hoverBtnController
  );
  TextInputMenuLayerBuilder textInputMenuBuilder;
  textInputMenuBuilder.name("demoTextInputMenu").build(ui);
  ScrollableTextBoxMenuLayerBuilder().name("demoTextBoxMenu").build(ui);
  return DemoUi(demoView, demoModel, demoHandle, pageRoots);
}

private:

/// Creates all demo pages and pushes their controllers. Returns the page
/// root widgets indexed by `DemoPage`.
Widget[] registerDemoPages(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget,
  HoverButtonController hoverBtnController
) {
  import guidemo.common : contentFocusGroupName, markFocusGroup;
  import guidemo.demo_model_helpers : getPageCount;

  assert(ui !is null, "UiSystem must not be null");
  assert(rootWidget !is null, "rootWidget must not be null");
  assert(hoverBtnController !is null, "hoverBtnController must not be null");

  auto store = ui.getModelStore();
  Widget[] roots;
  roots ~= registerLayoutPainterPage(ui, demoHandle, rootWidget);
  roots ~= registerTextLabelPage(ui, demoHandle, rootWidget);
  roots ~= registerButtonPage(ui, demoHandle, rootWidget, hoverBtnController);
  roots ~= registerButtonSystemPage(ui, demoHandle, rootWidget);

  auto tabModels = TabControlPageModels.make(store);
  roots ~= registerModelPage!(TabControlPage, TabControlPageController)(
    ui,
    demoHandle,
    rootWidget,
    tabModels
  ).getRootWidget();

  auto scrollModels = ScrollbarsPageModels.make(store);
  roots ~= registerModelPage!(ScrollbarsPage, ScrollbarsPageController)(
    ui,
    demoHandle,
    rootWidget,
    scrollModels
  ).getRootWidget();

  auto virtListModels = VirtListPageModels.make(store);
  roots ~= registerModelPage!(VirtListPage, VirtListPageController)(
    ui,
    demoHandle,
    rootWidget,
    virtListModels
  ).getRootWidget();

  roots ~= registerKnobPage(ui, demoHandle, rootWidget);
  roots ~= registerSimpleButtonPage(ui, demoHandle, rootWidget);
  roots ~= registerCanvasPage(ui, demoHandle, rootWidget);
  roots ~= registerGamepadPage(ui, demoHandle, rootWidget);
  roots ~= registerVideoPage(ui, demoHandle, rootWidget);
  roots ~= registerTextEditPage(ui, demoHandle, rootWidget);
  roots ~= registerPopupMenuPage(ui, demoHandle, rootWidget);
  roots ~= registerDialogsPage(ui, demoHandle, rootWidget);
  roots ~= registerInputModesPage(ui, demoHandle, rootWidget);
  roots ~= registerMessageBoxPage(ui, demoHandle, rootWidget);
  roots ~= registerFileDialogsPage(ui, demoHandle, rootWidget);
  assert(roots.length == getPageCount(), "a demo page is not registered");
  foreach (pageRoot; roots) {
    markFocusGroup(pageRoot, contentFocusGroupName);
  }
  return roots;
}

/**
 * Creates the video page and its controller and pushes the controller. The
 * controller stops its producer thread in `onPop`, which runs when the main
 * loop exits. Returns the page root.
 */
Widget registerVideoPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  assert(ui !is null, "UiSystem must not be null");
  assert(rootWidget !is null, "rootWidget must not be null");
  auto models = VideoPageModels.make(ui.getModelStore());
  auto page = new VideoPage(ui, rootWidget, models);
  VideoPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(models)
    .withPage(page);
  ui.pushController(new VideoPageController(params));
  return page.getRootWidget();
}

/**
 * Creates the view `P(ui, parent, models)`, params and controller `C`
 * sharing `models`, and pushes the controller. Returns the created view.
 */
P registerModelPage(P, C, H)(
  UiSystem ui,
  ModelHandle!DemoModel demo,
  Widget rootWidget,
  H models
) {
  import guidemo.common : PageControllerParams;

  assert(ui !is null, "UiSystem must not be null");
  assert(rootWidget !is null, "rootWidget must not be null");
  auto page = new P(ui, rootWidget, models);
  PageControllerParams!(P, H) params;
  params.withUi(ui)
    .withDemo(demo)
    .withModels(models)
    .withPage(page);
  ui.pushController(new C(params));
  return page;
}

/**
 * Creates a shared `M` in `ModelStore`, view `P(ui, parent, reader)`, params
 * and controller `C` with the handle, and pushes the controller. Returns the
 * created view.
 */
P registerSimpleModelPage(P, C, M)(
  UiSystem ui,
  ModelHandle!DemoModel demo,
  Widget rootWidget
) {
  import guidemo.common : PageControllerParams;

  assert(ui !is null, "UiSystem must not be null");
  assert(rootWidget !is null, "rootWidget must not be null");
  auto handle = ui.getModelStore().createShared!M();
  auto page = new P(ui, rootWidget, handle.reader());
  PageControllerParams!(P, ModelHandle!M) params;
  params.withUi(ui)
    .withDemo(demo)
    .withModels(handle)
    .withPage(page);
  ui.pushController(new C(params));
  return page;
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerLayoutPainterPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    LayoutPainterPage,
    LayoutPainterPageController,
    LayoutPainterPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerTextLabelPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    TextLabelPage,
    TextLabelPageController,
    TextLabelPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerButtonPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget,
  HoverButtonController hoverBtnController
) {
  assert(hoverBtnController !is null, "hoverBtnController must not be null");
  auto page = registerSimpleModelPage!(
    ButtonPage,
    ButtonPageController,
    ButtonPageModel
  )(ui, demoHandle, rootWidget);
  page.registerWithController(hoverBtnController);
  return page.getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerButtonSystemPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    ButtonSystemPage,
    ButtonSystemPageController,
    ButtonSystemPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerKnobPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    KnobPage,
    KnobPageController,
    KnobPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerSimpleButtonPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    SimpleButtonPage,
    SimpleButtonPageController,
    SimpleButtonPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerCanvasPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    CanvasPage,
    CanvasPageController,
    CanvasPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerGamepadPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    GamepadPage,
    GamepadPageController,
    GamepadPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

/// Creates the text edit page and pushes its controller. Returns the page
/// root.
Widget registerTextEditPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  auto models = TextEditPageModels.make(ui.getModelStore());
  return registerModelPage!(TextEditPage, TextEditPageController)(
    ui,
    demoHandle,
    rootWidget,
    models
  ).getRootWidget();
}

/// Creates the popup menu page and pushes its controller. Returns the page
/// root.
Widget registerPopupMenuPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    PopupMenuPage,
    PopupMenuPageController,
    PopupMenuPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

/// Creates the dialogs page (its dialogs go on the shared dialog layer,
/// which must exist) and pushes its controller. Returns the page root.
Widget registerDialogsPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    DialogsPage,
    DialogsPageController,
    DialogsPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

/// Creates Page 16 (Input Modes arena) and pushes its controller. Returns
/// the page root.
Widget registerInputModesPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    InputModesPage,
    InputModesPageController,
    InputModesPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

/// Creates the message box page (its boxes go on the shared dialog layer,
/// which must exist) and pushes its controller. Returns the page root.
Widget registerMessageBoxPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    MessageBoxPage,
    MessageBoxPageController,
    MessageBoxPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

/// Creates the file dialogs page (its dialogs go on the shared dialog layer,
/// which must exist) and pushes its controller. Returns the page root.
Widget registerFileDialogsPage(
  UiSystem ui,
  ModelHandle!DemoModel demoHandle,
  Widget rootWidget
) {
  return registerSimpleModelPage!(
    FileDialogsPage,
    FileDialogsPageController,
    FileDialogsPageModel
  )(ui, demoHandle, rootWidget).getRootWidget();
}

// Every widget follows the theme except the listed artwork and video.
// (List rows: see the test in virtlist_providers.d.)
unittest {
  import std.algorithm.iteration : map;
  import std.algorithm.sorting : sort;
  import std.array : array, join;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.test_fixture : fixedColorWidgets;

  static immutable string[] allowed = [
    "canvasClip", "canvasFillRules", "canvasGradients", "canvasImages",
    "canvasInterop", "canvasOffscreen", "canvasPaths", "canvasPatterns",
    "canvasShadows", "canvasStrokes", "canvasText", "canvasTransforms",
    "videoMirror", "videoSurface",
  ];
  auto ui = makeHeadlessUiSystem();
  auto demo = buildDemoUi(ui, DemoPage.layoutPainter);
  auto names = fixedColorWidgets(demo.view.getRootWidget())
    .map!(w => w.name).array;
  names.sort();
  assert(names == allowed, names.join(", "));
}

// The toggle command cycles the themes of the full demo.
unittest {
  import guidemo.commands : GuidemoCommands;
  import yguilib.commands.registry : CommandPayload, CommandPhase,
    CommandSource;
  import yguilib.theme : ThemeKind;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;

  auto ui = makeHeadlessUiSystem();
  buildDemoUi(ui, DemoPage.layoutPainter);
  const cmds = ui.getCommands().getEventRegistry().set!GuidemoCommands();
  foreach (kind; [
    ThemeKind.dark, ThemeKind.light, ThemeKind.lightContrast, ThemeKind.dark
  ]) {
    ui.sendAppEvent(cmds.toggleTheme.make(null, CommandPayload(
      CommandPhase.press, false, CommandSource.key
    )));
    runQueuedEvents(ui);
    assert(ui.getTheme().getKind() == kind);
  }
}
