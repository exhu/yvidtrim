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
 *    - Access keys (`AccessKey`): Alt+letter for buttons, a checkbox and
 *      the label of a text field; two buttons share a letter.
 * 10. commands/context.d, commands/registry.d, commands/bindings_json.d &
 *     ViewportCapture:
 *    - Game-like arena (Page 16): persistent captured viewport mode,
 *      relative mouse aim, WASD + gamepad movement, spell/mouse/gamepad
 *      bindings, blocking "inventory"/"spells" contexts, live InputMode &
 *      InputContextStack HUD, interactive key rebinding & JSON export/import.
 * 11. controls/message_box.d & controls/selectable_text.d (Page 17):
 *    - Win32-like message box: button sets, vector icons, default button,
 *      Help, letter keys, Esc/Close rules, selectable message, Ctrl+C.
 * 12. controls/file_dialog.d (Page 18):
 *    - Dialogs that open a file, save a file or select a directory: file type
 *      filters and icons, New folder button, an app-made preview pane
 *      (`FilePreview`). The page only logs the result.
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
 *                 Page 16: Input Modes, Page 17: Message Box,
 *                 Page 18: File Dialogs; from Page 11 on via Ctrl+Tab)
 *   [Ctrl+Tab]/[Ctrl+Shift+Tab] Next / previous demo page (wraps)
 *   While a text edit has focus, [Q]/[Esc] and [1-9,0] type into it.
 *   While a popup menu is open it takes every key ([Esc] closes it).
 *   While a Page 15 dialog is open, [Esc] closes the top dialog.
 *   While a Page 17 message box is open, letter keys press its buttons.
 *   While a Page 18 file dialog is open, its list takes the arrows, [Enter],
 *   [Backspace] and letters; [Ctrl+H] shows hidden files, [Esc] cancels.
 *   In all three, holding [Alt] underlines the letters that work with it.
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
 *   [Ctrl+T]      Next theme (dark, light, high-contrast light)
 *   [Ctrl+Shift+T] Switch between relief and flat controls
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

import guidemo.demo_ui : buildDemoUi;
import guidemo.model : DemoModel, DemoPage;

void main() {
  import std.logger : infof;

  auto app = App.makeAppWithTitleWh(
    "yguilib feature demo - guidemo", 1280, 720
  );
  // guidemo opens on the video playback page.
  auto demo = buildDemoUi(app.getUi(), DemoPage.video);
  auto rootWidget = demo.view.getRootWidget();
  app.withRootWidget(rootWidget);

  // Pushed last, so they see keys before the page controllers.
  auto demoTracker = ModelTracker!DemoModel(demo.model);
  pushDebugControllers(app.getUi(), demoTracker, rootWidget, demo.pageRoots);
  demo.view.update();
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
