/**
 * guidemoapp.d - Interactive GUI feature showcase and testbed for yguilib.
 *
 * PURPOSE:
 * This optional demo application serves as a visual verification tool and
 * interactive playground to test new GUI features as they are implemented
 * in yguilib (and eventually yvidtrim, such as video playback components).
 *
 * CURRENT FEATURE COVERAGE:
 * 1. widget_painter.d & drawing_comp.d:
 *    - Background styles: Style.rect, Style.round, Style.none.
 *    - Border styles: Style.rect, Style.dashed, Style.round, Style.roundDashed,
 *      and Style.none.
 *    - TextLabel: text rendering, custom colors, auto-measurement.
 *    - TextLabel options: multiline wrapping, explicit newlines, overflow
 *      ellipsis, horizontal alignment (left, center, right), live playground.
 *    - Alpha transparency: animated alpha blending.
 *    - Clipping: Widget.clipChildren and Widget.clipContents scissoring.
 *    - Visibility culling: toggling Widget.visible dynamically.
 * 2. layout_system.d (and flex/anchor/dimension subsystems):
 *    - SizingMode: fixed, auto_ (content-driven), and fraction (flex-grow).
 *    - Size bounds: minWidth, maxWidth, minHeight, maxHeight constraints.
 *    - Insets: Size.padding (inner) and Size.margin (outer clearance).
 *    - FlexContainer: FlexDirection (row, column), gap spacing.
 *    - JustifyContent: start, end, center, spaceBetween.
 *    - AlignItems: start, end, center, stretch.
 *    - Anchor: out-of-flow pinning (top, bottom, left, right) relative to
 *      parent bounds, including out-of-flow anchors inside flex containers.
 * 3. controls/button.d:
 *    - Plain push Button: press fade + caption sink animation, drag-off
 *      cancel, release-inside click, disabled state, fixed/auto sizing.
 * 4. render/canvas.d (via CustomDraw / WidgetBuilder.onDraw):
 *    - Path2d curves, arcs, ellipses, round rects; nonZero/evenOdd fills;
 *      caps, joins, miter limit, animated dashes; transforms; clips;
 *      linear/radial gradients; Canvas + Renderer interop.
 * 5. render/image.d & render/texture.d:
 *    - Embedded PNG decoded to Image; Texture drawn 1:1, 2x, as a src
 *      sub-rect and tinted (Canvas page slot 7, [I]); F12 screenshots.
 * 6. widget/video_comp.d & video/:
 *    - VideoSurface fed by a synthetic I420 producer thread; play/pause,
 *      seek, frame step, scrollbar scrubbing (drag events), timecode;
 *      a tinted mirror view (VideoFit.cover) of the same VideoStream.
 * 7. controls/text_input.d:
 *    - Single-line TextInput: draft editing, commit on Enter / focus loss,
 *      controller validation (reject, sanitise), selection events.
 * 8. controls/popup_menu.d:
 *    - PopupMenu opened on a right press: shortcut hints, separators,
 *      disabled items (toggled from the model), keyboard navigation,
 *      click-outside close, placement clamped to the window edges; all
 *      menus share the popup menu layer (one open menu at a time).
 * 9. controls/dialog.d & controls/ui_layers.d:
 *    - Nested modal dialogs on the shared dialog layer: dialog B hides
 *      dialog A and restates its context; closing B shows A again; Esc or
 *      Close closes the top dialog; backdrop click closes or is ignored.
 * 10. commands/context.d, commands/registry.d, commands/bindings_json.d &
 *     ViewportCapture:
 *    - Game-like arena (Page 16): persistent captured viewport mode,
 *      relative mouse aim, WASD + gamepad movement, spell/mouse/gamepad
 *      bindings, blocking "inventory"/"spells" contexts, live InputMode &
 *      InputContextStack HUD, interactive key rebinding & JSON export/import.
 *
 * MAINTENANCE NOTE:
 * When adding new layout modes, drawing primitives, widgets, or components
 * to yguilib or yvidtrim (e.g. video rendering surfaces, timeline scrubbers),
 * update this demo with dedicated visual sections and interactive controls.
 *
 * KEYBOARD CONTROLS:
 *   [1-9,0]       Switch demo page (Page 1: Layout, Page 2: TextLabel,
 *                 Page 3: Hover Ctrl, Page 4: Hover System,
 *                 Page 5: TabControl, Page 6: Scrollbars, Page 7: VirtList,
 *                 Page 8: Knob / cursor lock, Page 9: Button,
 *                 Page 10 ([0]): Canvas, Page 11: Gamepad,
 *                 Page 12: Video, Page 13: Text Edit,
 *                 Page 14: Popup Menu, Page 15: Dialogs,
 *                 Page 16: Input Modes via Ctrl+Tab)
 *   [Ctrl+Tab]/[Ctrl+Shift+Tab] Next / previous demo page (wraps)
 *   While a text edit has focus, [Q]/[Esc] and [1-9,0] type into it.
 *   While a popup menu is open it takes every key ([Esc] closes it).
 *   While a Page 15 dialog is open, [Esc] closes the top dialog.
 *   [Tab]/[Shift+Tab] Move focus inside the focus group
 *   [F6]/[Shift+F6] Move focus to the next / previous focus group
 *                 ("pages" tab bar, page "content", Page 9 button cards)
 *   [Enter]/[Space] Press the focused button
 *   [Space]       Toggle Canvas page animation (Page 10)
 *   [I]           Swap Canvas interop / image section (Page 10)
 *   [M]           Toggle multiline on interactive TextLabel
 *   [E]           Toggle overflow ellipsis on interactive TextLabel
 *   [L]           Cycle horizontal alignment (left -> center -> right)
 *   [D]           Toggle FlexDirection (row <-> column)
 *   [J]           Cycle JustifyContent (start -> end -> center -> spaceBetween)
 *   [A]           Cycle AlignItems (stretch -> start -> end -> center)
 *   [G]           Cycle flex gap (0, 8, 16, 24 px)
 *   [V]           Toggle child widget visibility (demonstrates flex re-flow)
 *   [T]           Cycle text sample (auto-sizing / playground caption)
 *   [Alt+F12]     Cycle debug draw mode (off, all, page; +hidden)
 *   [F12]         Save screenshot-YYYYMMDD-HHMMSS.png to current directory
 *   [Ctrl+=]/[Ctrl+-] Enlarge / shrink the UI; [Ctrl+0] resets it
 *   [Q]/[Esc]     Quit demo
 */
module guidemo.guidemoapp;

import yguilib.app : App;
import yguilib.model : ModelTracker;
import yguilib.uisystem : UiSystem;
import yguilib.utils.debugdraw : DebugDrawControllerBuilder, DebugDrawState;
import yguilib.utils.screenshot : ScreenshotControllerBuilder;
import yguilib.utils.uiscale : UiScaleControllerBuilder;
import yguilib.widgets.widget : Widget;

import guidemo.commands : registerGuidemoCommands;
import guidemo.controller : DemoController, DemoControllerParams;
import guidemo.hover_button : HoverButtonController;
import guidemo.hover_button_system : AnimatedHoverButtonSystem;
import guidemo.model : ButtonPageModel, ButtonSystemPageModel,
  CanvasPageModel, DemoModel, DemoPage, DialogsPageModel, GamepadPageModel,
  KnobPageModel,
  LayoutPainterPageModel, PopupMenuPageModel, SimpleButtonPageModel,
  TextLabelPageModel;
import guidemo.pages.button_controller : ButtonPageController;
import guidemo.pages.button_page : ButtonPage;
import guidemo.pages.button_system_controller : ButtonSystemPageController;
import guidemo.pages.button_system_page : ButtonSystemPage;
import guidemo.pages.canvas_controller : CanvasPageController;
import guidemo.pages.canvas_page : CanvasPage;
import guidemo.pages.dialogs_controller : DialogsPageController;
import guidemo.pages.dialogs_page : DialogsPage;
import guidemo.pages.gamepad_controller : GamepadPageController;
import guidemo.pages.gamepad_page : GamepadPage;
import guidemo.pages.input_modes_controller : InputModesPageController;
import guidemo.pages.input_modes_page : InputModesPage, InputModesPageModel;
import guidemo.pages.knob_controller : KnobPageController;
import guidemo.pages.knob_page : KnobPage;
import guidemo.pages.layout_painter_controller : LayoutPainterPageController;
import guidemo.pages.layout_painter_page : LayoutPainterPage;
import guidemo.pages.popupmenu_controller : PopupMenuPageController;
import guidemo.pages.popupmenu_page : PopupMenuPage;
import guidemo.pages.scrollbars_controller : ScrollbarsPageController;
import guidemo.pages.scrollbars_page : ScrollbarsPage,
  ScrollbarsPageTrackers;
import guidemo.pages.simple_button_controller :
  SimpleButtonPageController;
import guidemo.pages.simple_button_page : SimpleButtonPage;
import guidemo.pages.tabcontrol_controller : TabControlPageController;
import guidemo.pages.tabcontrol_page : TabControlPage,
  TabControlPageTrackers;
import guidemo.pages.textedit_controller : TextEditPageController;
import guidemo.pages.textedit_page : TextEditPage, TextEditPageTrackers;
import guidemo.pages.textlabel_controller : TextLabelPageController;
import guidemo.pages.textlabel_page : TextLabelPage;
import guidemo.pages.video_controller : VideoPageController,
  VideoPageControllerParams;
import guidemo.pages.video_page : VideoPage, VideoPageTrackers;
import guidemo.pages.virtlist_controller : VirtListPageController;
import guidemo.pages.virtlist_page : VirtListPage, VirtListPageTrackers;
import yguilib.controls.register : registerStandardControls;
import yguilib.controls.tabcontrol : TabsModel;
import yguilib.controls.text_input : TextInputMenuLayerBuilder;
import guidemo.view : DemoView, createHeaderTabsModel;

void main() {
  import std.logger : infof;

  auto app = App.makeAppWithTitleWh(
    "yguilib feature demo - guidemo", 1280, 720
  );
  // Register systems and reusable composite widget controllers.
  app.getUi().registerWidgetSystem(new AnimatedHoverButtonSystem());
  registerStandardControls(app.getUi());
  auto hoverBtnController = new HoverButtonController(app.getUi());
  app.getUi().pushController(hoverBtnController);

  // Commands and their keys come before the views that show them.
  registerGuidemoCommands(app.getUi());

  // Create models and shell view before DemoController.
  // guidemo opens on the video playback page.
  auto demoModel = new DemoModel();
  demoModel.activePage = DemoPage.video;
  auto demoTracker = ModelTracker!DemoModel(demoModel);
  auto tabsTracker = ModelTracker!TabsModel(
    createHeaderTabsModel(DemoPage.video)
  );
  auto demoView = new DemoView(app.getUi(), demoTracker, tabsTracker);
  auto rootWidget = demoView.getRootWidget();
  app.withRootWidget(rootWidget);

  DemoControllerParams params;
  params.withUi(app.getUi())
    .withTracker(demoTracker)
    .withView(demoView)
    .withTabsTracker(tabsTracker);
  auto demoController = new DemoController(params);
  app.getUi().pushController(demoController);

  Widget[] pageRoots = registerDemoPages(
    app.getUi(), demoTracker, demoView.getPagesWidget(), hoverBtnController
  );
  TextInputMenuLayerBuilder textInputMenuBuilder;
  textInputMenuBuilder.name("demoTextInputMenu").build(app.getUi());
  // Pushed last, so they see keys before the page controllers.
  pushDebugControllers(app.getUi(), demoTracker, rootWidget, pageRoots);
  demoView.update();

  infof("ui = %s", app.getUi().dumpInfo());
  infof("root = %s", app.getUi().getMainWindow().rootWidget.dumpTree(true));
  infof(
    "root simple = %s",
    app.getUi().getMainWindow().rootWidget.dumpSimpleTree(true)
  );
  app.run();
}

private:

/**
 * Pushes the `UiScaleController`, the F12 `ScreenshotController` and the
 * Alt+F12 `DebugDrawController` with the targets `"all"` (`demoRoot`) and
 * `"page"` (the entry of `pageRoots` for `DemoModel.activePage`). Mode changes
 * are stored in `DemoModel.debugDrawLabel`.
 */
void pushDebugControllers(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget demoRoot,
  Widget[] pageRoots
) {
  assert(ui !is null, "UiSystem must not be null");
  assert(demoRoot !is null, "demoRoot must not be null");
  auto tracker = ModelTracker!DemoModel.from(demoTracker);

  Widget getActivePageRoot() {
    const size_t idx = tracker.getModel().activePage;
    return idx < pageRoots.length ? pageRoots[idx] : null;
  }

  void storeLabel(DebugDrawState s) {
    auto m = tracker.edit();
    m.debugDrawLabel = s.getLabel();
    tracker.commit(m);
  }

  ui.pushController(UiScaleControllerBuilder.make(ui).build());
  ui.pushController(ScreenshotControllerBuilder.make(ui).build());
  ui.pushController(
    DebugDrawControllerBuilder.make(ui)
      .withTarget("all", () => demoRoot)
      .withTarget("page", &getActivePageRoot)
      .withChangeCallback(&storeLabel)
      .build()
  );
}

/// Creates all demo pages and pushes their controllers. Returns the page
/// root widgets indexed by `DemoPage`.
Widget[] registerDemoPages(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget,
  HoverButtonController hoverBtnController
) {
  import guidemo.common : contentFocusGroupName, markFocusGroup;
  import guidemo.demo_model_helpers : getPageCount;

  assert(ui !is null, "UiSystem must not be null");
  assert(rootWidget !is null, "rootWidget must not be null");
  assert(hoverBtnController !is null, "hoverBtnController must not be null");

  Widget[] roots;
  roots ~= registerLayoutPainterPage(ui, demoTracker, rootWidget);
  roots ~= registerTextLabelPage(ui, demoTracker, rootWidget);
  roots ~= registerButtonPage(ui, demoTracker, rootWidget, hoverBtnController);
  roots ~= registerButtonSystemPage(ui, demoTracker, rootWidget);

  auto tabTrackers = TabControlPageTrackers.make();
  roots ~= registerTrackedPage!(TabControlPage, TabControlPageController)(
    ui,
    demoTracker,
    rootWidget,
    tabTrackers
  ).getRootWidget();

  auto scrollTrackers = ScrollbarsPageTrackers.make();
  roots ~= registerTrackedPage!(ScrollbarsPage, ScrollbarsPageController)(
    ui,
    demoTracker,
    rootWidget,
    scrollTrackers
  ).getRootWidget();

  auto virtListTrackers = VirtListPageTrackers.make();
  roots ~= registerTrackedPage!(VirtListPage, VirtListPageController)(
    ui,
    demoTracker,
    rootWidget,
    virtListTrackers
  ).getRootWidget();

  roots ~= registerKnobPage(ui, demoTracker, rootWidget);
  roots ~= registerSimpleButtonPage(ui, demoTracker, rootWidget);
  roots ~= registerCanvasPage(ui, demoTracker, rootWidget);
  roots ~= registerGamepadPage(ui, demoTracker, rootWidget);
  roots ~= registerVideoPage(ui, demoTracker, rootWidget);
  roots ~= registerTextEditPage(ui, demoTracker, rootWidget);
  roots ~= registerPopupMenuPage(ui, demoTracker, rootWidget);
  roots ~= registerDialogsPage(ui, demoTracker, rootWidget);
  roots ~= registerInputModesPage(ui, demoTracker, rootWidget);
  assert(roots.length == getPageCount(), "a demo page is not registered");
  foreach (pageRoot; roots) {
    markFocusGroup(pageRoot, contentFocusGroupName);
  }
  return roots;
}

/**
 * Creates the video page and its controller (like `registerTrackedPage`)
 * and pushes the controller. The controller stops its producer thread in
 * `onPop`, which runs when the main loop exits. Returns the page root.
 */
Widget registerVideoPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  assert(ui !is null, "UiSystem must not be null");
  assert(rootWidget !is null, "rootWidget must not be null");
  auto trackers = VideoPageTrackers.make();
  auto page = new VideoPage(ui, rootWidget, trackers);
  VideoPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(trackers)
    .withPage(page);
  ui.pushController(new VideoPageController(params));
  return page.getRootWidget();
}

/**
 * Creates the view `P(ui, parent, trackers)`, params and controller `C`
 * sharing `trackers`, and pushes the controller. Returns the created view.
 */
P registerTrackedPage(P, C, T)(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget,
  ref T trackers
) {
  import guidemo.common : PageControllerParams;

  assert(ui !is null, "UiSystem must not be null");
  assert(rootWidget !is null, "rootWidget must not be null");
  auto page = new P(ui, rootWidget, trackers);
  PageControllerParams!(P, T) params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(trackers)
    .withPage(page);
  ui.pushController(new C(params));
  return page;
}

/**
 * Creates the page tracker, view `P`, params and controller `C` for a page
 * whose view ctor is `P(ui, parent, tracker)`, and pushes the controller.
 * Returns the created view.
 */
P registerSimplePage(P, C, M)(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  auto pageTracker = ModelTracker!M(new M());
  return registerTrackedPage!(P, C, ModelTracker!M)(
    ui,
    demoTracker,
    rootWidget,
    pageTracker
  );
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerLayoutPainterPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  return registerSimplePage!(
    LayoutPainterPage,
    LayoutPainterPageController,
    LayoutPainterPageModel
  )(ui, demoTracker, rootWidget).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerTextLabelPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  return registerSimplePage!(
    TextLabelPage,
    TextLabelPageController,
    TextLabelPageModel
  )(ui, demoTracker, rootWidget).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerButtonPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget,
  HoverButtonController hoverBtnController
) {
  assert(hoverBtnController !is null, "hoverBtnController must not be null");
  auto page = registerSimplePage!(
    ButtonPage,
    ButtonPageController,
    ButtonPageModel
  )(ui, demoTracker, rootWidget);
  page.registerWithController(hoverBtnController);
  return page.getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerButtonSystemPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  return registerSimplePage!(
    ButtonSystemPage,
    ButtonSystemPageController,
    ButtonSystemPageModel
  )(ui, demoTracker, rootWidget).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerKnobPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  return registerSimplePage!(KnobPage, KnobPageController, KnobPageModel)(
    ui,
    demoTracker,
    rootWidget
  ).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerSimpleButtonPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  return registerSimplePage!(
    SimpleButtonPage,
    SimpleButtonPageController,
    SimpleButtonPageModel
  )(ui, demoTracker, rootWidget).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerCanvasPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  return registerSimplePage!(
    CanvasPage,
    CanvasPageController,
    CanvasPageModel
  )(ui, demoTracker, rootWidget).getRootWidget();
}

/// Creates the page and pushes its controller. Returns the page root.
Widget registerGamepadPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  return registerSimplePage!(
    GamepadPage,
    GamepadPageController,
    GamepadPageModel
  )(ui, demoTracker, rootWidget).getRootWidget();
}

/// Creates the text edit page and pushes its controller. Returns the page
/// root.
Widget registerTextEditPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  auto trackers = TextEditPageTrackers.make();
  return registerTrackedPage!(TextEditPage, TextEditPageController)(
    ui,
    demoTracker,
    rootWidget,
    trackers
  ).getRootWidget();
}

/// Creates the popup menu page and pushes its controller. Returns the page
/// root.
Widget registerPopupMenuPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  return registerSimplePage!(
    PopupMenuPage,
    PopupMenuPageController,
    PopupMenuPageModel
  )(ui, demoTracker, rootWidget).getRootWidget();
}

/// Creates the dialogs page (its dialogs go on the shared dialog layer,
/// which must exist) and pushes its controller. Returns the page root.
Widget registerDialogsPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  return registerSimplePage!(
    DialogsPage,
    DialogsPageController,
    DialogsPageModel
  )(ui, demoTracker, rootWidget).getRootWidget();
}

/// Creates Page 16 (Input Modes arena) and pushes its controller. Returns
/// the page root.
Widget registerInputModesPage(
  UiSystem ui,
  ref ModelTracker!DemoModel demoTracker,
  Widget rootWidget
) {
  return registerSimplePage!(
    InputModesPage,
    InputModesPageController,
    InputModesPageModel
  )(ui, demoTracker, rootWidget).getRootWidget();
}
