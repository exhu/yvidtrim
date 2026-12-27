/**
 * state_look_system.d - `StateLookSystem`: shows the state of widgets carrying
 * a `StateLook` and animates their hover and press.
 */
module yguilib.widgets.internal.state_look_system;

import yguilib.timers : displayFps, FrameTime;
import yguilib.widgets.input_comp : HoverState, PressState;
import yguilib.widgets.internal.press_support : ActiveWidgets,
  hasVisibleFocus, hoverStateFromWidget, pressStateFromWidget;
import yguilib.widgets.state_look_comp : StateLook;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidgets;
import yguilib.widgets.widget : isEffectivelyEnabled, Widget;

package(yguilib):

/**
 * Compares the enabled, checked, focused, hovered and pressed state of every
 * visible widget carrying a `StateLook` with what it shows, and applies the
 * difference.
 *
 * - `update` notices a hover or press: a changed `HoverState` or `PressState`
 *   calls `requestSystemUpdate()`, which wakes `SystemPhase.update` without
 *   waking controllers or running the layout phases while nothing is dirty.
 * - `preLayout` and `postLayout` notice the other changes, and widgets that
 *   have just appeared.
 * - Frames are requested while some widget animates (0% CPU when idle).
 */
final class StateLookSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.update | SystemPhase.preLayout |
      SystemPhase.postLayout;
  }

  override void onRegister(WidgetSystemHost newHost) {
    super.onRegister(newHost);
    if (!anim.empty) {
      requestFrame(displayFps);
    }
  }

  override void update(ref WidgetSystemContext ctx) {
    syncLooks(ctx.visibleWidgets);
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    syncLooks(ctx.getPreLayoutWidgets());
  }

  override void postLayout(ref WidgetSystemContext ctx) {
    syncLooks(ctx.visibleWidgets);
    anim.removeInvisible((Widget w) {});
    lit.removeInvisible((Widget w) {
      if (w.components.stateLook !is null) {
        w.components.stateLook.reset(w);
      }
    });
  }

  override void onFrame(ref WidgetSystemContext ctx, in FrameTime time) {
    anim.step((Widget w) {
      auto look = w.components.stateLook;
      const bool running = look !is null && isEffectivelyEnabled(w) &&
        look.step(w, time.dtSec, ctx.getPalette());
      if (!running && (look is null || look.isAtRest())) {
        lit.remove(w);
      }
      return running;
    });
    if (!anim.empty) {
      requestFrame(displayFps);
    }
  }

  /// Mixes running fades from the colors of the new theme. Settled looks keep
  /// color references and need nothing.
  override void onThemeChanged(ref WidgetSystemContext ctx) {
    foreach (i; 0 .. lit.length) {
      Widget w = lit[i];
      auto look = w.components.stateLook;
      if (look !is null && isEffectivelyEnabled(w)) {
        look.showAnimatedColors(w, ctx.getPalette());
      }
    }
  }

  override void onWidgetReleased(Widget w) {
    anim.remove(w);
    lit.remove(w);
  }

  /// Returns true while some hover or press animation is running.
  bool isAnyAnimating() const nothrow @safe {
    return !anim.empty;
  }

private:
  /// Widgets with a running hover or press animation.
  ActiveWidgets anim;
  /// Widgets that show a hover or press, animating or not; reset when hidden.
  ActiveWidgets lit;

  void syncLooks(VisibleWidgets widgets) {
    foreach (ref vw; widgets) {
      if (vw.widget !is null && vw.widget.components.stateLook !is null) {
        syncLook(vw.widget, vw.widget.components.stateLook);
      }
    }
    // Only now: several looks can share one `HoverState`.
    foreach (ref vw; widgets) {
      if (vw.widget !is null && vw.widget.components.stateLook !is null) {
        if (auto hover = hoverStateFromWidget(vw.widget)) {
          hover.wasEntered = false;
        }
      }
    }
  }

  void syncLook(Widget w, StateLook look) {
    if (look.syncEnabled(w)) {
      anim.remove(w);
      lit.remove(w);
    }
    look.syncChecked(w);
    look.syncFocused(w, look.appliedEnabled && hasVisibleFocus(w));
    const PressState press = pressStateFromWidget(w);
    const bool pressed = press !is null && press.isPressed() &&
      look.appliedEnabled;
    const HoverState hover = hoverStateFromWidget(w);
    const bool canHover = hover !is null && look.appliedEnabled &&
      !look.isChecked;
    const bool hovered = canHover && hover.isHovered;
    const bool entered = canHover && hover.wasEntered;
    if (pressed != look.isPressed || hovered != look.isHovered || entered) {
      look.isPressed = pressed;
      look.isHovered = hovered;
      look.isPulsePending = look.isPulsePending || entered;
      lit.track(w);
      anim.track(w);
      requestFrame(displayFps);
    }
  }
}

version (unittest) {
  import yguilib.render.render_types : ColorF, RectF;
  import yguilib.theme : ThemeColor;
  import yguilib.widgets.drawing_comp : Background;
  import yguilib.widgets.layout_comp : Insets, Size;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.widgets.visible : VisibleWidget;

  /// A plain widget (not a button) with a `StateLook` below a parent with a
  /// `PressState`.
  final class LookFixture {
    MockWidgetSystemHost host;
    StateLookSystem sys;
    WidgetSystemContext ctx;
    Widget root;
    Widget w;
    StateLook look;

    this() {
      host = new MockWidgetSystemHost();
      sys = new StateLookSystem();
      sys.onRegister(host);
      root = new Widget(1);
      root.components.pressState = new PressState();
      root.components.hoverState = new HoverState();
      w = new Widget(2);
      root.addChild(w);
      look = new StateLook();
      w.components.stateLook = look;
      w.components.background = Background.rect(ColorF(0, 0, 0, 1));
      w.components.size = new Size();
      w.components.size.padding = Insets.vh(4.0f, 4.0f);
      look.reset(w);
      ctx.host = host;
      ctx.visibleWidgets = [
        VisibleWidget(w, RectF(0, 0, 50, 20), false, RectF.init),
      ];
      clearDirty();
    }

    void clearDirty() {
      foreach (x; [root, w]) {
        x.setDirty(false);
        x.setLayoutDirty(false);
      }
    }

    void setPressed(bool on) {
      root.components.pressState.byMouse = on;
      sys.update(ctx);
    }

    void setHovered(bool on) {
      root.components.hoverState.isHovered = on;
      root.components.hoverState.wasEntered = on;
      sys.update(ctx);
    }

    void tick() {
      if (host.takeFrameRequest(sys)) {
        sys.onFrame(ctx, FrameTime(0, 0.016f));
      }
    }

    /// Runs the animation to its end; no frame may be requested after it.
    void settle() {
      foreach (_; 0 .. 30) {
        tick();
      }
      assert(!sys.isAnyAnimating());
      assert(!host.isFrameRequested(sys));
    }

    ThemeColor bg() {
      return w.components.background.color;
    }
  }
}

// A press fades without a layout; frames are requested only meanwhile.
unittest {
  auto f = new LookFixture();
  assert(f.bg() == f.look.style.normal.bg);
  f.sys.update(f.ctx);
  assert(!f.sys.isAnyAnimating());

  f.setPressed(true);
  assert(f.host.isFrameRequested(f.sys));
  f.tick();
  assert(f.look.getPressProgress() > 0.0f);
  assert(f.look.getPressProgress() < 1.0f);
  assert(f.w.getDirty());
  f.settle();
  assert(f.look.getPressProgress() == 1.0f);
  assert(f.w.contentOffset.y == 2.0f);

  f.setPressed(false);
  f.settle();
  assert(f.bg() == f.look.style.normal.bg);
  assert(f.w.contentOffset.y == 0.0f);
  assert(!f.w.getLayoutDirty() && !f.root.getLayoutDirty());
  assert(f.w.components.size.padding == Insets.vh(4.0f, 4.0f));
}

// The relief follows the state, and a press fades to the sunken one.
unittest {
  import std.math : isClose;

  auto f = new LookFixture();
  const style = f.look.style;
  float relief() {
    return f.w.components.background.relief;
  }

  assert(relief() == style.relief && relief() > 0.0f);
  f.setPressed(true);
  f.tick();
  const float t = f.look.getPressProgress();
  assert(t > 0.0f && t < 1.0f);
  assert(isClose(
    relief(), style.relief + (style.pressedRelief - style.relief) * t
  ));
  f.settle();
  assert(relief() == style.pressedRelief && relief() < 0.0f);
  f.setPressed(false);
  f.settle();
  assert(relief() == style.relief);

  f.look.isChecked = true;
  f.sys.preLayout(f.ctx);
  assert(relief() == style.checkedRelief && relief() < 0.0f);
  f.root.inputEnabled = false;
  f.sys.preLayout(f.ctx);
  assert(relief() == style.disabledRelief);
}

// The sink is limited to the bottom padding.
unittest {
  auto f = new LookFixture();
  f.w.components.size.padding = Insets.vh(1.0f, 4.0f);
  f.look.style.sinkPx = 4.0f;
  f.setPressed(true);
  f.settle();
  assert(f.w.contentOffset.y == 1.0f);
}

// Checked and disabled colours, with the parent as the disabled one.
unittest {
  auto f = new LookFixture();
  f.look.isChecked = true;
  f.sys.preLayout(f.ctx);
  assert(f.bg() == f.look.style.checked.bg);

  f.setPressed(true);
  f.tick();
  f.root.inputEnabled = false;
  f.sys.preLayout(f.ctx);
  assert(f.bg() == f.look.style.disabled.bg);
  assert(f.look.getPressProgress() == 0.0f && f.w.contentOffset.y == 0.0f);
  assert(!f.sys.isAnyAnimating());

  f.root.components.pressState.byMouse = false;
  f.root.inputEnabled = true;
  f.sys.postLayout(f.ctx);
  assert(f.bg() == f.look.style.checked.bg);
  f.look.isChecked = false;
  f.sys.preLayout(f.ctx);
  assert(f.bg() == f.look.style.normal.bg);
}

// Hidden or released during the animation; a new host continues it.
unittest {
  auto f = new LookFixture();
  f.setPressed(true);
  f.tick();
  f.root.visible = false;
  f.root.components.pressState.byMouse = false;
  f.ctx.visibleWidgets = null;
  f.sys.postLayout(f.ctx);
  assert(!f.sys.isAnyAnimating());
  assert(!f.sys.isAnyAnimating());
  assert(f.bg() == f.look.style.normal.bg);
  assert(f.w.contentOffset.y == 0.0f);

  f = new LookFixture();
  f.setPressed(true);
  f.sys.onWidgetReleased(f.w);
  assert(!f.sys.isAnyAnimating());

  f = new LookFixture();
  f.setPressed(true);
  auto newHost = new MockWidgetSystemHost();
  f.sys.onRegister(newHost);
  assert(newHost.isFrameRequested(f.sys));
}

// Focused colours: opt-in, from the Focus above, below checked and disabled.
unittest {
  import yguilib.style : WidgetColors;
  import yguilib.widgets.input_comp : Focus;

  const c = WidgetColors(ColorF(0, 0, 1, 1));
  auto f = new LookFixture();
  auto focus = new Focus();
  f.root.components.focus = focus;
  focus.focusVisible = true;
  f.sys.preLayout(f.ctx);
  assert(f.bg() == f.look.style.normal.bg);

  f.look.style.focused = c;
  focus.focusVisible = false;
  f.sys.preLayout(f.ctx);
  focus.focusVisible = true;
  f.sys.preLayout(f.ctx);
  assert(f.bg() == c.bg);

  // A press fades from the focused colours and back to them.
  f.setPressed(true);
  f.settle();
  assert(f.bg() == f.look.style.pressed.bg);
  f.setPressed(false);
  f.settle();
  assert(f.bg() == c.bg);

  f.look.isChecked = true;
  f.sys.preLayout(f.ctx);
  assert(f.bg() == f.look.style.checked.bg);
  f.look.isChecked = false;
  f.w.inputEnabled = false;
  f.sys.preLayout(f.ctx);
  assert(f.bg() == f.look.style.disabled.bg);
  f.w.inputEnabled = true;
  f.sys.preLayout(f.ctx);
  assert(f.bg() == c.bg);

  focus.focusVisible = false;
  f.sys.preLayout(f.ctx);
  assert(f.bg() == f.look.style.normal.bg);
}

// applyRestColors: at once when idle, with the animation when pressed, and
// after enabling when disabled.
unittest {
  import yguilib.style : WidgetColors;
  import yguilib.widgets.state_look_comp : applyRestColors;

  const a = WidgetColors(ColorF(1, 0, 0, 1));
  const b = WidgetColors(ColorF(0, 1, 0, 1));
  auto f = new LookFixture();
  applyRestColors(f.w, a);
  assert(f.bg() == a.bg);

  f.setPressed(true);
  f.settle();
  applyRestColors(f.w, b);
  assert(f.bg() != b.bg);
  f.setPressed(false);
  f.settle();
  assert(f.bg() == b.bg);

  f.w.inputEnabled = false;
  f.sys.preLayout(f.ctx);
  applyRestColors(f.w, a);
  assert(f.bg() == f.look.style.disabled.bg);
  f.w.inputEnabled = true;
  f.sys.preLayout(f.ctx);
  assert(f.bg() == a.bg);
}

// Hover fades in and out without a layout; two looks share one `HoverState`.
unittest {
  auto f = new LookFixture();
  auto other = new Widget(3);
  f.root.addChild(other);
  f.clearDirty();
  other.setDirty(false);
  other.setLayoutDirty(false);
  other.components.stateLook = new StateLook();
  f.ctx.visibleWidgets ~= VisibleWidget(
    other, RectF(0, 0, 50, 20), false, RectF.init
  );
  f.setHovered(true);
  assert(!f.root.components.hoverState.wasEntered);
  f.tick();
  assert(f.look.getHoverProgress() > 0.0f && f.look.getHoverProgress() < 1.0f);
  assert(other.components.stateLook.getHoverProgress() > 0.0f);
  f.settle();
  assert(f.bg() == f.look.style.hovered.bg);
  assert(f.w.contentOffset.y == 0.0f);
  f.setHovered(false);
  f.settle();
  assert(f.bg() == f.look.style.normal.bg);
  assert(!f.w.getLayoutDirty() && !f.root.getLayoutDirty());
}

// An enter and leave within one step: a long tick does not leave it hovered.
unittest {
  auto f = new LookFixture();
  f.root.components.hoverState.wasEntered = true;
  f.sys.update(f.ctx);
  f.sys.onFrame(f.ctx, FrameTime(0, 1.0f));
  assert(f.look.getHoverProgress() == 1.0f && f.sys.isAnyAnimating());
  f.sys.onFrame(f.ctx, FrameTime(0, 1.0f));
  assert(f.look.getHoverProgress() == 0.0f && !f.sys.isAnyAnimating());
}

// Checked hides hover; disabling and hiding end it at once, also when the
// animation has settled.
unittest {
  auto f = new LookFixture();
  f.setHovered(true);
  f.settle();
  f.look.isChecked = true;
  f.sys.update(f.ctx);
  f.settle();
  assert(f.bg() == f.look.style.checked.bg);
  f.look.isChecked = false;
  f.sys.update(f.ctx);
  f.settle();
  assert(f.bg() == f.look.style.hovered.bg);

  f.root.inputEnabled = false;
  f.sys.preLayout(f.ctx);
  assert(f.bg() == f.look.style.disabled.bg && f.look.isAtRest());
  f.root.inputEnabled = true;
  f.sys.preLayout(f.ctx);
  f.settle();
  assert(f.bg() == f.look.style.hovered.bg);

  f.root.visible = false;
  f.ctx.visibleWidgets = null;
  f.sys.postLayout(f.ctx);
  assert(f.bg() == f.look.style.normal.bg && f.look.isAtRest());
}

// applyHoverBg: shown at once only as far as the widget is hovered.
unittest {
  import yguilib.style : darkPalette;
  import yguilib.widgets.state_look_comp : applyHoverBg;

  const red = ColorF(1, 0, 0, 1);
  auto f = new LookFixture();
  applyHoverBg(f.w, red, darkPalette);
  assert(f.bg() == f.look.style.normal.bg);
  f.setHovered(true);
  f.settle();
  assert(f.bg() == red);
  applyHoverBg(f.w, ColorF(0, 0, 1, 1), darkPalette);
  assert(f.bg() == ColorF(0, 0, 1, 1));
}

// Fades mix resolved colors; a settled look keeps the reference, so that it
// follows a theme switch.
unittest {
  import yguilib.theme : ColorRole, ThemeKind;

  const rest = ThemeColor.fromPair(ColorF(0, 0, 0, 1), ColorF(1, 1, 1, 1));
  const hovered = ThemeColor.fromRole(ColorRole.accent);
  auto f = new LookFixture();
  f.look.style.normal.bg = rest;
  f.look.style.hovered.bg = hovered;
  f.look.reset(f.w);
  auto bg = f.w.components.background;
  assert(bg.color == rest);

  f.host.getTheme().setKind(ThemeKind.light);
  f.setHovered(true);
  f.tick();
  assert(bg.color.isFixed());
  // Close to white: the fade starts from the light half of the pair.
  const float r = f.host.getTheme().colorFrom(f.bg()).r;
  assert(r > 0.5f && r < 1.0f);
  f.settle();
  assert(bg.color == hovered);
  f.setHovered(false);
  f.settle();
  assert(bg.color == rest);
}

// A theme switch during a fade, while hovered and while pressed: the fade
// goes on between the new colors, settled looks need no change.
unittest {
  import yguilib.render.render_types : lerpColor;
  import yguilib.theme : ThemeKind, ThemeModel;

  void check(LookFixture f, void delegate(bool) setLit) {
    ThemeModel theme = f.host.getTheme();
    void switchTheme(ThemeKind kind) {
      f.clearDirty();
      theme.setKind(kind);
      f.sys.onThemeChanged(f.ctx);
    }

    void checkFade(float t, in ThemeColor target) {
      assert(t > 0.0f && t < 1.0f);
      assert(f.bg() == lerpColor(
        theme.colorFrom(f.look.style.normal.bg), theme.colorFrom(target), t
      ));
    }

    const bool isPress = f.root.components.hoverState is null;
    const target = isPress ? f.look.style.pressed.bg : f.look.style.hovered.bg;
    float progress() {
      return isPress ? f.look.getPressProgress() : f.look.getHoverProgress();
    }

    setLit(true);
    f.tick();
    checkFade(progress(), target);
    switchTheme(ThemeKind.light);
    checkFade(progress(), target);
    assert(f.w.getDirty() && !f.w.getLayoutDirty());

    f.settle();
    assert(f.bg() == target);
    switchTheme(ThemeKind.dark);
    assert(f.bg() == target && !f.w.getDirty());

    setLit(false);
    f.tick();
    switchTheme(ThemeKind.light);
    checkFade(progress(), target);
    f.settle();
    assert(f.bg() == f.look.style.normal.bg);
  }

  auto hover = new LookFixture();
  check(hover, &hover.setHovered);
  auto press = new LookFixture();
  press.root.components.hoverState = null;
  check(press, &press.setPressed);
}

// The text fades with the face: white on a checked button, dark on the light
// pressed one.
unittest {
  import yguilib.widgets.drawing_comp : TextLabel;

  auto f = new LookFixture();
  f.w.components.textLabel = new TextLabel("a", ColorF(1, 0, 0, 1));
  ThemeColor text() {
    return f.w.components.textLabel.color;
  }

  f.look.isChecked = true;
  f.look.reset(f.w);
  assert(text() == f.look.style.checked.text);
  f.setPressed(true);
  f.tick();
  assert(text() != f.look.style.checked.text);
  f.settle();
  assert(text() == f.look.style.pressed.text);
  f.setPressed(false);
  f.settle();
  assert(text() == f.look.style.checked.text);
}
