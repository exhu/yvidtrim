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
import yguilib.style : darkPalette, lightPalette;
import yguilib.theme : ColorRole, ThemeColor, ThemeKind;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;

enum red = ColorF(1, 0, 0, 1);
enum green = ColorF(0, 1, 0, 1);
enum blue = ColorF(0, 0, 1, 1);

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
  assert(isColorAt(5, 5, darkPalette.colorFromRole(ColorRole.surface)));
  const int layouts = t.counter.layouts;
  const int renders = t.counter.renders;
  assert(layouts > 0 && renders > 0 && t.counter.themeChanges == 0);

  t.switchTo(ThemeKind.light);
  assert(isColorAt(5, 5, lightPalette.colorFromRole(ColorRole.surface)));
  assert(t.counter.themeChanges == 1);
  assert(t.counter.renders == renders + 1 && t.counter.layouts == layouts);
  assert(!t.root.isTreeDirty() && !t.root.isTreeLayoutDirty());

  // The same theme again changes nothing.
  t.switchTo(ThemeKind.light);
  assert(t.counter.themeChanges == 1 && t.counter.renders == renders + 1);

  t.switchTo(ThemeKind.dark);
  assert(isColorAt(5, 5, darkPalette.colorFromRole(ColorRole.surface)));
  assert(t.counter.layouts == layouts);
}

// Custom background, border and text colors set by the builder or by
// assignment look the same in both themes; a pair follows the theme.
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

  t.step();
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
  t.step();
  assert(isColorAt(120, 80, red));
  t.switchTo(ThemeKind.light);
  assert(isColorAt(120, 80, green));
}

// The window takes its clear color from the theme, also before it exists.
unittest {
  import yguilib.window : Window;

  auto win = new Window(100, 100, "test_theme_clear_color");
  auto ui = new UiSystemImpl(win);
  assert(win.getClearColor() == darkPalette.colorFromRole(ColorRole.windowBg));
  ui.getTheme().setKind(ThemeKind.light);
  ui.runQueuedSteps();
  assert(win.getClearColor() ==
    lightPalette.colorFromRole(ColorRole.windowBg));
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
