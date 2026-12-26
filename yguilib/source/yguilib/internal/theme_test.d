/**
 * Tests of the theme in a running `UiSystemImpl`: painting of `ThemeColor`s
 * and switching the theme (GL).
 */
module yguilib.internal.theme_test;

version (unittest):

package(yguilib):

import std.math : round;
import yguilib.internal.uisystem_impl : UiSystemImpl;
import yguilib.render.internal.gl_test_util : GlTestWindow, near;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.style : darkPalette, lightContrastPalette, lightPalette;
import yguilib.theme : ColorRole, ControlLook, ThemeColor, ThemeKind;
import yguilib.timers : FrameTime;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;

enum red = ColorF(1, 0, 0, 1);
enum green = ColorF(0, 1, 0, 1);
enum blue = ColorF(0, 0, 1, 1);

/// Every theme, for tests that switch through all and end in the default one.
immutable ThemeKind[] switchKinds = [
  ThemeKind.dark, ThemeKind.light, ThemeKind.lightContrast
];

/// Counts layouts, renders and theme changes.
final class CountingSystem : WidgetSystem {
  int layouts;
  int renders;
  int themeChanges;

  this() nothrow @safe {
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.layout | SystemPhase.render;
  }

  override void layout(ref WidgetSystemContext ctx) {
    layouts++;
  }

  override void render(ref WidgetSystemContext ctx) {
    renders++;
  }

  override void onThemeChanged(ref WidgetSystemContext ctx) {
    assert(ctx.getPalette().kind == ctx.host.getTheme().getKind());
    themeChanges++;
  }
}

/// A window with a root in the `surface` role.
struct ThemeTestBed {
  GlTestWindow window;
  UiSystemImpl ui;
  Widget root;
  CountingSystem counter;

  @disable this();
  @disable this(this);

  this(string title) {
    window = GlTestWindow(title);
    ui = new UiSystemImpl(window.getWindow());
    counter = new CountingSystem();
    ui.registerWidgetSystem(counter);
    root = WidgetBuilder.make(ui)
      .name("root")
      .rect(RectF(0, 0, 320, 240))
      .bg(ThemeColor.fromRole(ColorRole.surface))
      .build();
    window.getWindow().rootWidget = root;
  }

  /// Runs event loop steps without waiting; a dirty tree is rendered.
  void step() {
    ui.runQueuedSteps();
  }

  void switchTo(ThemeKind kind) {
    ui.getTheme().setKind(kind);
    step();
  }

  void destroy() {
    window.endTargets();
    window.destroy();
  }
}

bool isColorAt(int x, int y, ColorF c) {
  return near(
    x, y, cast(int) round(c.r * 255), cast(int) round(c.g * 255),
    cast(int) round(c.b * 255), 3
  );
}

// A switch repaints with the new colors, once and without a layout. The
// update checker of debug builds asserts that no update was missed.
unittest {
  auto t = ThemeTestBed("test_theme_switch");
  scope (exit) t.destroy();
  t.step();
  const light = lightContrastPalette.colorFromRole(ColorRole.surface);
  assert(isColorAt(5, 5, light));
  const int layouts = t.counter.layouts;
  const int renders = t.counter.renders;
  assert(layouts > 0 && renders > 0 && t.counter.themeChanges == 0);

  t.switchTo(ThemeKind.dark);
  assert(isColorAt(5, 5, darkPalette.colorFromRole(ColorRole.surface)));
  assert(t.counter.themeChanges == 1);
  assert(t.counter.renders == renders + 1 && t.counter.layouts == layouts);
  assert(!t.root.isTreeDirty() && !t.root.isTreeLayoutDirty());

  // The same theme again changes nothing.
  t.switchTo(ThemeKind.dark);
  assert(t.counter.themeChanges == 1 && t.counter.renders == renders + 1);

  t.switchTo(ThemeKind.lightContrast);
  assert(isColorAt(5, 5, light));
  assert(t.counter.layouts == layouts);
}

// Custom background, border and text colors set by the builder or by
// assignment look the same in all themes; a pair follows the theme.
unittest {
  import yguilib.widgets.icon_comp : IconComponent, VectorIcon;

  auto t = ThemeTestBed("test_theme_custom_colors");
  scope (exit) t.destroy();

  // The icon is painted in the text color, over solid pixels.
  Widget make(float x, ThemeColor bg, ThemeColor border, ThemeColor text) {
    auto icon = new IconComponent();
    icon.style.size = 24;
    icon.setIcon(VectorIcon("M2 2H22V22H2Z", ""));
    return WidgetBuilder.make(t.ui)
      .parent(t.root)
      .name("box")
      .rect(RectF(x, 20, 60, 60))
      .fixedSize(60, 60)
      .bg(bg)
      .border(border)
      .borderWidth(4)
      .text("")
      .textColor(text)
      .component(icon)
      .build();
  }

  void check(int x, ColorF bg, ColorF border, ColorF text) {
    assert(isColorAt(x + 1, 50, border));
    assert(isColorAt(x + 10, 50, bg));
    assert(isColorAt(x + 30, 50, text));
  }

  const role = ThemeColor.fromRole(ColorRole.accent);
  auto built = make(20, ThemeColor(red), ThemeColor(green), ThemeColor(blue));
  auto assigned = make(100, role, role, role);
  assigned.components.background.color = red;
  assigned.components.border.color = green;
  assigned.components.textLabel.color = blue;
  assigned.update(WidgetUpdateScope.visuals);
  make(
    180, ThemeColor.fromPair(red, green), ThemeColor.fromPair(green, blue),
    ThemeColor.fromPair(blue, red)
  );
  // The setters take a plain ColorF as well.
  auto plain = WidgetBuilder.make(t.ui).bg(red).border(green).text("")
    .textColor(blue).build();
  assert(plain.components.background.color ==
    built.components.background.color);
  assert(plain.components.border.color == built.components.border.color);
  assert(plain.components.textLabel.color ==
    built.components.textLabel.color);

  t.switchTo(ThemeKind.dark);
  foreach (x; [20, 100, 180]) {
    check(x, red, green, blue);
  }
  t.switchTo(ThemeKind.light);
  check(20, red, green, blue);
  check(100, red, green, blue);
  check(180, green, blue, red);

  // Assignment while the light theme is on.
  assigned.components.background.color = blue;
  assigned.update(WidgetUpdateScope.visuals);
  t.step();
  check(100, blue, green, blue);
}

// The drop shadow is looked up in the palette, too.
unittest {
  auto t = ThemeTestBed("test_theme_shadow");
  scope (exit) t.destroy();
  WidgetBuilder.make(t.ui)
    .parent(t.root)
    .name("box")
    .rect(RectF(50, 50, 60, 60))
    .fixedSize(60, 60)
    .bg(blue)
    .boxShadow(PointF(20, 0), 0, ThemeColor.fromPair(red, green))
    .build();
  t.switchTo(ThemeKind.dark);
  assert(isColorAt(120, 80, red));
  t.switchTo(ThemeKind.light);
  assert(isColorAt(120, 80, green));
}

/// Channel sum of the pixel at (`x`, `y`).
int brightnessAt(int x, int y) {
  import yguilib.render.internal.gl_test_util : readAt;

  const p = readAt(x, y);
  return p[0] + p[1] + p[2];
}

// A button in both looks: flat is one plain color, relief shades it around
// that color. A switch of the look repaints once, without a layout.
unittest {
  import yguilib.controls.button : ButtonBuilder;
  import yguilib.widgets.internal.state_look_system : StateLookSystem;

  auto t = ThemeTestBed("test_control_look_button");
  scope (exit) t.destroy();
  ButtonBuilder b;
  Widget btn = b.text("").build(t.ui, t.root, RectF(20, 20, 80, 40));
  t.step();
  foreach (kind; switchKinds) {
    t.ui.getTheme().setLook(ControlLook.relief);
    t.switchTo(kind);
    const palette = t.ui.getTheme().getPalette();
    const ColorF face = palette.colorFromRole(ColorRole.controlBg);

    assert(isColorAt(60, 40, face));
    assert(brightnessAt(60, 23) > brightnessAt(60, 40));
    assert(brightnessAt(60, 57) < brightnessAt(60, 40));
    // The outline is darker below.
    assert(brightnessAt(60, 59) < brightnessAt(60, 20));

    const int layouts = t.counter.layouts;
    const int renders = t.counter.renders;
    t.ui.getTheme().setLook(ControlLook.flat);
    t.step();
    assert(t.counter.layouts == layouts && t.counter.renders == renders + 1);
    foreach (y; 23 .. 58) {
      assert(isColorAt(60, y, face));
    }
    assert(brightnessAt(60, 20) == brightnessAt(60, 59));
    assert(brightnessAt(21, 40) == brightnessAt(98, 40));
  }

  // Pressed: the lit edge turns dark.
  t.ui.getTheme().setLook(ControlLook.relief);
  btn.components.pressState.byMouse = true;
  btn.update(WidgetUpdateScope.visuals);
  t.step();
  auto looks = t.ui.findWidgetSystem!StateLookSystem();
  WidgetSystemContext ctx;
  ctx.host = t.ui;
  foreach (_; 0 .. 30) {
    looks.onFrame(ctx, FrameTime(0, 0.02f));
  }
  t.step();
  assert(btn.components.background.relief == -1.0f);
  assert(brightnessAt(60, 22) < brightnessAt(60, 40));
  assert(brightnessAt(60, 57) == brightnessAt(60, 40));
}

// A sunken face has a shadow at the top only and its plain color below.
unittest {
  import yguilib.render.render_types : ReliefFill;

  auto t = ThemeTestBed("test_control_look_sunken");
  scope (exit) t.destroy();
  WidgetBuilder.make(t.ui)
    .parent(t.root)
    .name("field")
    .rect(RectF(20, 20, 80, 40))
    .fixedSize(80, 40)
    .roundBg(ThemeColor.fromRole(ColorRole.accent))
    .relief(-1.0f, ReliefFill.vertical)
    .build();
  t.step();
  foreach (kind; switchKinds) {
    t.switchTo(kind);
    const ColorF face =
      t.ui.getTheme().getPalette().colorFromRole(ColorRole.accent);
    assert(brightnessAt(60, 21) < brightnessAt(60, 40) - 10);
    assert(isColorAt(60, 40, face) && isColorAt(60, 55, face));
  }
}

// The active joined tab continues into its page without a seam.
unittest {
  import yguilib.controls.options : SizeOptions;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.tabbed_panel : TabbedPanelBuilder;
  import yguilib.widgets.test_fixture : calcAbsRect;

  auto t = ThemeTestBed("test_control_look_tabs");
  scope (exit) t.destroy();
  registerStandardControls(t.ui);
  TabbedPanelBuilder tb;
  // Wide enough for both tabs, so that no scroll arrows show.
  auto panel = tb.tabs(["", ""])
    .buttonSize(80.0f, 30.0f)
    .sizing(SizeOptions.fixed(280.0f, 200.0f))
    .build(t.ui, t.root, RectF(20, 20, 280, 200));
  t.step();
  const page = calcAbsRect(panel.content);
  foreach (look; [ControlLook.relief, ControlLook.flat]) {
    t.ui.getTheme().setLook(look);
    foreach (kind; switchKinds) {
      t.switchTo(kind);
      const ColorF surface =
        t.ui.getTheme().getPalette().colorFromRole(ColorRole.surface);
      const ColorF border =
        t.ui.getTheme().getPalette().colorFromRole(ColorRole.border);
      const x = cast(int) page.x + 12;
      const y = cast(int) page.y;
      // The active tab fill matches its page seamlessly in both looks.
      foreach (dy; -28 .. 6) {
        assert(isColorAt(x, y + dy, surface));
      }
      // The active tab's rounded left border matches the panel's square
      // left border across the join.
      const leftX = cast(int) page.x;
      foreach (dy; -24 .. 6) {
        assert(isColorAt(leftX, y + dy, border));
      }
      // Only inactive relief tabs are shaded.
      const bool shaded = look == ControlLook.relief;
      const x2 = x + 100;
      assert((brightnessAt(x2, y - 23) > brightnessAt(x2, y - 13)) == shaded);
      assert((brightnessAt(x2, y - 13) > brightnessAt(x2, y - 4)) == shaded);
    }
  }
}

// The window takes its clear color from the theme, also before it exists.
unittest {
  import yguilib.window : Window;

  auto win = new Window(100, 100, "test_theme_clear_color");
  auto ui = new UiSystemImpl(win);
  assert(win.getClearColor() ==
    lightContrastPalette.colorFromRole(ColorRole.windowBg));
  ui.getTheme().setKind(ThemeKind.dark);
  ui.runQueuedSteps();
  assert(win.getClearColor() ==
    darkPalette.colorFromRole(ColorRole.windowBg));
}

// Without a window, systems still hear about the switch.
unittest {
  auto ui = new UiSystemImpl(null);
  auto counter = new CountingSystem();
  ui.registerWidgetSystem(counter);
  ui.getTheme().setKind(ThemeKind.light);
  ui.runQueuedSteps();
  assert(counter.themeChanges == 1);
}

// Keyboard or API focus shows the focused colours of a button.
unittest {
  import yguilib.controls.button : ButtonBuilder;
  import yguilib.style : ButtonStyle;

  auto t = ThemeTestBed("test_theme_button_focus");
  scope (exit) t.destroy();
  const bg = ColorF(0.1f, 0.5f, 0.2f, 1.0f);
  const edge = ColorF(0.2f, 0.9f, 0.4f, 1.0f);
  ButtonBuilder b;
  Widget btn = b.text("").focusedColors(bg, edge)
    .build(t.ui, t.root, RectF(20, 20, 80, 40));
  t.step();

  t.ui.focusWidget(btn);
  t.step();
  assert(btn.components.background.color == bg);
  assert(btn.components.border.color == edge);

  t.ui.clearFocus();
  t.step();
  assert(btn.components.background.color == ButtonStyle.init.normal.bg);
}

// A switch while a button is hovered, pressed or in between.
unittest {
  import yguilib.controls.button : ButtonBuilder;
  import yguilib.render.render_types : lerpColor;
  import yguilib.style : ButtonStyle;
  import yguilib.widgets.internal.state_look_system : StateLookSystem;

  auto t = ThemeTestBed("test_theme_button_states");
  scope (exit) t.destroy();
  const style = ButtonStyle.init;
  ButtonBuilder b;
  Widget btn = b.text("")
    .hoverColors(style.hovered.bg, style.hovered.border)
    .build(t.ui, t.root, RectF(20, 20, 80, 40));
  auto looks = t.ui.findWidgetSystem!StateLookSystem();
  auto look = btn.components.stateLook;

  void setState(bool isHovered, bool isPressed) {
    btn.components.hoverState.isHovered = isHovered;
    btn.components.pressState.byMouse = isPressed;
    btn.update(WidgetUpdateScope.visuals);
    t.step();
  }

  void frame() {
    WidgetSystemContext ctx;
    ctx.host = t.ui;
    looks.onFrame(ctx, FrameTime(0, 0.02f));
    t.step();
  }

  void settle() {
    foreach (_; 0 .. 30) {
      frame();
    }
    assert(!looks.isAnyAnimating());
  }

  // Shows `color` in all themes; ends in the default one.
  void checkAll(ColorF delegate() color) {
    foreach (kind; switchKinds) {
      t.switchTo(kind);
      assert(isColorAt(60, 40, color()));
    }
  }

  ColorF paletteColor(in ThemeColor c) {
    return t.ui.getTheme().colorFrom(c);
  }

  t.step();
  checkAll(() => paletteColor(style.normal.bg));
  setState(true, false);
  frame();
  // The progress is read after the switch: a step can run a frame of the fade.
  checkAll(() => lerpColor(
    paletteColor(style.normal.bg), paletteColor(style.hovered.bg),
    look.getHoverProgress()
  ));
  settle();
  checkAll(() => paletteColor(style.hovered.bg));

  setState(true, true);
  frame();
  checkAll(() => lerpColor(
    paletteColor(style.hovered.bg), paletteColor(style.pressed.bg),
    look.getPressProgress()
  ));
  settle();
  checkAll(() => paletteColor(style.pressed.bg));

  setState(false, false);
  settle();
  t.switchTo(ThemeKind.light);
  assert(isColorAt(60, 40, paletteColor(style.normal.bg)));
}

// A switch while a popup menu is open, also of its highlighted row.
unittest {
  import std.typecons : nullable;
  import yguilib.controls.popup_menu : PopupMenuBuilder;
  import yguilib.controls.ui_layers : createPopupMenuLayer;
  import yguilib.widgets.test_fixture : calcAbsRect;

  auto t = ThemeTestBed("test_theme_menu");
  scope (exit) t.destroy();
  createPopupMenuLayer(t.ui, t.root);
  PopupMenuBuilder mb;
  auto menu = mb.name("menu").item("a", "A", "").item("b", "B", "")
    .build(t.ui);
  menu.open(PointF(40, 40));
  t.step();
  menu.setHighlighted(nullable(size_t(1)));
  t.step();

  foreach (kind; [
    ThemeKind.light, ThemeKind.dark, ThemeKind.lightContrast
  ]) {
    t.switchTo(kind);
    const palette = t.ui.getTheme().getPalette();
    assert(menu.isOpen());
    foreach (i, role; [ColorRole.surfaceRaised, ColorRole.accent]) {
      // Between the caption at the left and the right end of the row.
      const r = calcAbsRect(menu.getRootWidget().getChildren()[i]);
      const x = cast(int) (r.x + r.width - 8);
      const y = cast(int) (r.y + r.height / 2);
      assert(isColorAt(x, y, palette.colorFromRole(role)));
    }
  }
}

// A switch while a tooltip shows and while it fades.
unittest {
  import yguilib.controls.tooltip : TooltipLayerBuilder;
  import yguilib.events.app_event : AppEvent;
  import yguilib.render.render_types : lerpColor;
  import yguilib.widgets.internal.tooltip_system : TooltipSystem;
  import yguilib.widgets.tooltip_comp : Tooltip;

  auto t = ThemeTestBed("test_theme_tooltip");
  scope (exit) t.destroy();
  WidgetBuilder.make(t.ui)
    .parent(t.root)
    .name("target")
    .rect(RectF(20, 20, 40, 20))
    .fixedSize(40, 20)
    .component(Tooltip.withText("A hint"))
    .build();
  TooltipLayerBuilder lb;
  Widget layer = lb.build(t.ui, t.root);
  Widget popup = layer.getChildren()[0];
  auto tips = t.ui.findWidgetSystem!TooltipSystem();
  t.step();

  WidgetSystemContext ctx;
  ctx.host = t.ui;
  ctx.root = t.root;
  t.ui.sendAppEvent(AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion, AppEvent.MouseData(0, 30, 30, 0, 0, 0, 0)
  ));
  t.step();
  assert(tips.getState() == TooltipSystem.State.waitingDelay);
  tips.onTimer(ctx, tips.getDelayTimerId(), 0);
  t.step();

  // The popup is `alpha` opaque over the `surface` root.
  void checkAll() {
    foreach (kind; switchKinds) {
      t.switchTo(kind);
      const palette = t.ui.getTheme().getPalette();
      assert(popup.visible);
      // Read here: a step can run a frame of the fade.
      const float alpha = tips.getCurrentAlpha();
      // The left padding; the shadow is drawn under the popup, too.
      const ColorF under = palette.colorFromRole(ColorRole.surface);
      const ColorF shadow = palette.colorFromRole(ColorRole.shadow);
      const ColorF dimmed = lerpColor(
        under, ColorF(0, 0, 0, 1), shadow.a * alpha
      );
      const ColorF expected = lerpColor(
        dimmed, palette.colorFromRole(ColorRole.surfaceRaised), alpha
      );
      assert(isColorAt(
        cast(int) popup.rect.x + 6,
        cast(int) (popup.rect.y + popup.rect.height / 2),
        expected
      ));
    }
  }

  tips.onFrame(ctx, FrameTime(0, 0.06f));
  t.step();
  checkAll();
  foreach (_; 0 .. 20) {
    tips.onFrame(ctx, FrameTime(0, 0.06f));
  }
  t.step();
  assert(tips.getState() == TooltipSystem.State.visible);
  assert(tips.getCurrentAlpha() == 1.0f);
  checkAll();
}

// No built-in control has a color that ignores the theme.
unittest {
  import yguilib.controls.button : ButtonBuilder;
  import yguilib.controls.checkbox : CheckboxBuilder;
  import yguilib.controls.checkbox_model : CheckboxStateModel;
  import yguilib.controls.combobox : ComboBoxBuilder, ComboBoxModel;
  import yguilib.controls.dialog : TextDialogBuilder;
  import yguilib.controls.popup_menu : PopupMenuBuilder;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.controls.scrollable_textbox : ScrollableTextBoxBuilder;
  import yguilib.controls.scrollbars : ScrollbarBuilder, ScrollbarModel;
  import yguilib.controls.tabbed_panel : TabbedPanelBuilder;
  import yguilib.controls.text_input : TextInputBuilder;
  import yguilib.controls.ui_layers : UiLayersBuilder;
  import yguilib.controls.virtlist : VirtListBuilder, VirtListModel;
  import yguilib.model : ModelTracker;
  import yguilib.widgets.test_fixture : fixedColorWidgets, WidgetFixture;
  import yguilib.widgets.text_edit_comp : TextEditModel;

  auto ui = new UiSystemImpl(null);
  registerStandardControls(ui);
  UiLayersBuilder lb;
  auto layers = lb.rootRect(RectF(0, 0, 640, 480)).build(ui);
  Widget root = layers.root;
  const rect = RectF(0, 0, 200, 100);

  ButtonBuilder button;
  button.build(ui, layers.content, rect);
  CheckboxBuilder checkbox;
  checkbox.model(new CheckboxStateModel()).build(ui, layers.content, rect);
  auto comboTracker = ModelTracker!ComboBoxModel(new ComboBoxModel());
  ComboBoxBuilder combo;
  combo.tracker(comboTracker).build(ui, layers.content, rect);
  ScrollbarBuilder scrollbar;
  scrollbar.model(new ScrollbarModel()).build(ui, layers.content, rect);
  ScrollableTextBoxBuilder textBox;
  textBox.text("a").build(ui, layers.content, rect);
  TabbedPanelBuilder tabs;
  tabs.tabs(["a", "b"]).build(ui, layers.content, rect);
  auto textTracker = ModelTracker!TextEditModel(new TextEditModel());
  TextInputBuilder input;
  input.tracker(textTracker).build(ui, layers.content, rect);
  VirtListBuilder list;
  list.model(new VirtListModel()).build(ui, layers.content, rect);
  WidgetBuilder.make(ui).parent(layers.content).text("a")
    .borderWidth(1.0f).build();
  PopupMenuBuilder menu;
  menu.checkItem("a", "A", "", true).separator().build(ui)
    .open(PointF(0, 0));
  TextDialogBuilder dialog;
  dialog.build(ui, layers.dialogLayer);
  ui.runQueuedSteps();

  assert(WidgetFixture.countNodes(root) > 40);
  foreach (w; fixedColorWidgets(root)) {
    assert(false, w.name);
  }
}
