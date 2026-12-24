/**
 * state_look_system.d - `StateLookSystem`: shows the state of widgets carrying
 * a `StateLook` and animates their press.
 */
module yguilib.widgets.internal.state_look_system;

import yguilib.timers : invalidTimerId, TimerId;
import yguilib.widgets.input_comp : PressState;
import yguilib.widgets.internal.press_support : pressStateFromWidget,
  WidgetAnimDriver;
import yguilib.widgets.state_look_comp : StateLook;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidgets;
import yguilib.widgets.widget : isEffectivelyEnabled, Widget;

package(yguilib):

/**
 * Compares the enabled, checked and pressed state of every visible widget
 * carrying a `StateLook` with what it shows, and applies the difference.
 *
 * - `update` notices a press: a changed `PressState` requests an update, which
 *   does not run the layout phases while nothing is dirty.
 * - `preLayout` and `postLayout` notice the other changes, and widgets that
 *   have just appeared.
 * - One 60 FPS timer runs while some widget animates (0% CPU when idle).
 */
final class StateLookSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.update | SystemPhase.preLayout |
      SystemPhase.postLayout;
  }

  override void onRegister(WidgetSystemHost newHost) {
    if (host !is null && host !is newHost) {
      anim.stopTimer(host);
    }
    super.onRegister(newHost);
    anim.ensureTimer(this, newHost);
  }

  override void onUnregister() {
    anim.stopTimer(host);
    super.onUnregister();
  }

  override void update(ref WidgetSystemContext ctx) {
    syncLooks(ctx.visibleWidgets);
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    syncLooks(ctx.getPreLayoutWidgets());
  }

  override void postLayout(ref WidgetSystemContext ctx) {
    syncLooks(ctx.visibleWidgets);
    anim.removeInvisible(host, (Widget w) {
      if (w.components.stateLook !is null) {
        w.components.stateLook.reset(w);
      }
    });
  }

  override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
    if (id == invalidTimerId || id != anim.animTimerId) {
      return;
    }
    anim.step(host, (Widget w) {
      auto look = w.components.stateLook;
      return look !is null && isEffectivelyEnabled(w) && look.step(w, dt);
    });
  }

  override void onWidgetReleased(Widget w) {
    anim.remove(w, host);
  }

  /// Returns true while some press animation is running.
  bool isAnyAnimating() const nothrow @safe {
    return !anim.empty;
  }

  /// Current 60 FPS animation timer id (or `invalidTimerId`).
  TimerId getAnimTimerId() const nothrow @safe {
    return anim.animTimerId;
  }

private:
  WidgetAnimDriver anim;

  void syncLooks(VisibleWidgets widgets) {
    foreach (ref vw; widgets) {
      if (vw.widget !is null && vw.widget.components.stateLook !is null) {
        syncLook(vw.widget, vw.widget.components.stateLook);
      }
    }
  }

  void syncLook(Widget w, StateLook look) {
    if (look.syncEnabled(w)) {
      anim.remove(w, host);
    }
    look.syncChecked(w);
    const PressState press = pressStateFromWidget(w);
    const bool pressed = press !is null && press.isPressed() &&
      look.appliedEnabled;
    if (pressed != look.isPressed) {
      look.isPressed = pressed;
      anim.trackAndStart(w, this, host);
    }
  }
}

version (unittest) {
  import yguilib.render.render_types : ColorF, RectF;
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

    void tick() {
      sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
    }

    /// Runs the animation to its end; the timer must stop by then.
    void settle() {
      foreach (_; 0 .. 30) {
        tick();
      }
      assert(!sys.isAnyAnimating());
      assert(sys.getAnimTimerId() == invalidTimerId);
    }

    ColorF bg() {
      return w.components.background.color;
    }
  }
}

// A press fades in and out without a layout; the timer runs only meanwhile.
unittest {
  auto f = new LookFixture();
  assert(f.bg() == f.look.style.normal.bg);
  f.sys.update(f.ctx);
  assert(f.sys.getAnimTimerId() == invalidTimerId);

  f.setPressed(true);
  assert(f.host.isTimerActive(f.sys.getAnimTimerId()));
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

// Hidden or released during the animation; unregistering stops the timer.
unittest {
  auto f = new LookFixture();
  f.setPressed(true);
  f.tick();
  f.root.visible = false;
  f.root.components.pressState.byMouse = false;
  f.ctx.visibleWidgets = null;
  f.sys.postLayout(f.ctx);
  assert(!f.sys.isAnyAnimating());
  assert(f.sys.getAnimTimerId() == invalidTimerId);
  assert(f.bg() == f.look.style.normal.bg);
  assert(f.w.contentOffset.y == 0.0f);

  f = new LookFixture();
  f.setPressed(true);
  f.sys.onWidgetReleased(f.w);
  assert(f.sys.getAnimTimerId() == invalidTimerId);

  f = new LookFixture();
  f.setPressed(true);
  const TimerId id = f.sys.getAnimTimerId();
  assert(f.host.isTimerActive(id));
  f.sys.onUnregister();
  assert(!f.host.isTimerActive(id));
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
