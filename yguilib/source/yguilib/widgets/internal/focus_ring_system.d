module yguilib.widgets.internal.focus_ring_system;

package(yguilib):

import yguilib.render.renderer : Renderer;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.internal.focus_system : FocusSystem;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext;
import yguilib.widgets.visible : VisibleWidget, VisibleWidgets;

/**
 * Render-phase system that outlines the focused widget while
 * `FocusSystem.getFocusVisible()` is true (keyboard or API focus; mouse focus
 * draws nothing).
 *
 * Runs after WidgetPainterSystem and before DebugDrawSystem
 * (`focusRingSystemPriority`) and is registered in release builds too. The
 * ring is drawn inside the widget's `VisibleWidget.absRect` (shrunk by
 * `inset`), clipped to its ancestor `clipRect`; a focused widget that is not
 * in `ctx.visibleWidgets` (culled or hidden) gets no ring. FocusSystem marks
 * the widgets for redraw when focus or focus-visible changes.
 */
final class FocusRingSystem : WidgetSystem {
  /// Creates the system reading focus state from `focusSystem`.
  this(FocusSystem focusSystem) {
    assert(focusSystem !is null, "focusSystem must not be null");
    fFocus = focusSystem;
  }

  invariant {
    assert(fFocus !is null);
  }

  override int getPriority() const nothrow @safe {
    return focusRingSystemPriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.render;
  }

  override void render(ref WidgetSystemContext ctx) {
    if (ctx.renderer is null) {
      return;
    }
    const ptrdiff_t idx = ringTargetIndex(ctx.visibleWidgets);
    if (idx < 0) {
      return;
    }
    drawRing(ctx.visibleWidgets[idx], ctx.renderer);
  }

  /// Returns the index in `widgets` of the widget to outline, or -1 when
  /// nothing is focused, focus is not visible (mouse focus) or the focused
  /// widget is not in `widgets`.
  ptrdiff_t ringTargetIndex(VisibleWidgets widgets) {
    if (!fFocus.getFocusVisible()) {
      return -1;
    }
    const Widget focused = fFocus.getFocusedWidget();
    if (focused is null) {
      return -1;
    }
    foreach (i, ref vw; widgets) {
      if (vw.widget is focused) {
        return i;
      }
    }
    return -1;
  }

  /// Returns the outer ring rectangle for a widget at `absRect` (`absRect`
  /// shrunk by `inset` on each side; a negative inset grows it).
  RectF ringRectFromAbsRect(in RectF absRect) const {
    return RectF(
      absRect.x + inset,
      absRect.y + inset,
      absRect.width - 2.0f * inset,
      absRect.height - 2.0f * inset
    );
  }

  /// Ring colour: a saturated mid-blue that reads on dark and light
  /// backgrounds.
  ColorF color = ColorF(0.25f, 0.62f, 1.0f, 1.0f);
  /// Ring thickness in logic points (grows inwards from the ring rect).
  float lineWidth = 2.0f;
  /// Distance from the widget edge to the ring's outer edge (positive =
  /// inside the widget, so ancestor clipping does not cut it).
  float inset = 1.0f;
  /// Corner radius of the ring (0 draws a square outline).
  float cornerRadius = 3.0f;

private:
  void drawRing(in VisibleWidget vw, Renderer r) {
    const RectF ring = ringRectFromAbsRect(vw.absRect);
    if (ring.width <= 0.0f || ring.height <= 0.0f || lineWidth <= 0.0f) {
      return;
    }
    if (vw.hasClip) {
      r.pushClipRect(vw.clipRect);
    }
    scope (exit) {
      if (vw.hasClip) {
        r.popClipRect();
      }
    }
    if (cornerRadius > 0.0f) {
      r.drawRoundRect(ring, cornerRadius, lineWidth, color);
    } else {
      r.drawRectWithWidth(ring, lineWidth, color);
    }
  }

  FocusSystem fFocus;
}

version (unittest) {
  import yguilib.events.app_event : AppEvent;
  import yguilib.events.keyboard : Keycode, Scancode;
  import yguilib.widgets.input_comp : Focus;
  import yguilib.widgets.system : SystemEventResult;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost, WidgetFixture;

  /// Ring test harness: a FocusSystem with two focusable children of a
  /// 200x100 root, both visible (`b` clipped).
  final class RingTestBed {
    this() {
      fix = new WidgetFixture();
      host = new MockWidgetSystemHost();
      focus = new FocusSystem();
      focus.onRegister(host);
      ring = new FocusRingSystem(focus);
      root = fix.makeRootWithSize(200, 100);
      a = fix.makeChildWithRect(root, RectF(10, 10, 40, 20));
      a.components.focus = new Focus();
      a.handleInput = true;
      b = fix.makeChildWithRect(root, RectF(60, 10, 40, 20));
      b.components.focus = new Focus();
      visible = [
        VisibleWidget(root, RectF(0, 0, 200, 100), false, RectF.init),
        VisibleWidget(a, RectF(10, 10, 40, 20), false, RectF.init),
        VisibleWidget(b, RectF(60, 10, 40, 20), true,
          RectF(60, 10, 20, 20)),
      ];
    }

    void send(AppEvent ev) {
      WidgetSystemContext ctx;
      ctx.host = host;
      ctx.root = root;
      ctx.visibleWidgets = visible;
      if (!focus.handleCaptureEvent(ev, ctx).consumed) {
        focus.handleEvent(ev, ctx);
      }
    }

    void tab() {
      send(AppEvent.keyEvent(AppEvent.Kind.keyDown,
        AppEvent.KeyData(1, Keycode.tab, Scancode.tab, 0, false)));
    }

    void clickA() {
      send(AppEvent.mouseEvent(AppEvent.Kind.mouseButtonDown,
        AppEvent.MouseData(1, 20, 20, 0, 0, 0, 1, true, 1)));
    }

    WidgetFixture fix;
    MockWidgetSystemHost host;
    FocusSystem focus;
    FocusRingSystem ring;
    Widget root;
    Widget a;
    Widget b;
    VisibleWidget[] visible;
  }
}

// Priority, phases, style defaults, and ring rect.
unittest {
  auto ring = new FocusRingSystem(new FocusSystem());
  assert(ring.getPriority() == WidgetSystem.focusRingSystemPriority);
  assert(ring.getPriority() > WidgetSystem.painterSystemPriority);
  assert(ring.getPriority() < WidgetSystem.debugDrawSystemPriority);
  assert(ring.getPhases() == SystemPhase.render);
  assert(ring.lineWidth > 0.0f && ring.color.a == 1.0f);
  assert(ring.ringRectFromAbsRect(RectF(10, 20, 40, 30)) ==
    RectF(11, 21, 38, 28));
  ring.inset = -2.0f;
  assert(ring.ringRectFromAbsRect(RectF(10, 20, 40, 30)) ==
    RectF(8, 18, 44, 34));

  // No renderer, no focus: nothing to do.
  WidgetSystemContext ctx;
  ring.render(ctx);
  assert(ring.ringTargetIndex(null) == -1);
}

// Draw decision follows keyboard vs mouse focus and the visible list.
unittest {
  auto tb = new RingTestBed();
  assert(tb.ring.ringTargetIndex(tb.visible) == -1);

  tb.tab();
  assert(tb.focus.getFocusedWidget() is tb.a);
  assert(tb.ring.ringTargetIndex(tb.visible) == 1);
  tb.tab();
  assert(tb.ring.ringTargetIndex(tb.visible) == 2);

  // Mouse focus hides the ring; keyboard focus shows it again.
  tb.clickA();
  assert(tb.focus.getFocusedWidget() is tb.a);
  assert(!tb.focus.getFocusVisible());
  assert(tb.ring.ringTargetIndex(tb.visible) == -1);
  tb.tab();
  assert(tb.ring.ringTargetIndex(tb.visible) == 2);

  // API focus is visible; a widget missing from the list gets no ring.
  tb.focus.focusWidget(tb.a);
  assert(tb.ring.ringTargetIndex(tb.visible) == 1);
  assert(tb.ring.ringTargetIndex(tb.visible[0 .. 1]) == -1);
  tb.focus.clearFocus();
  assert(tb.ring.ringTargetIndex(tb.visible) == -1);
}

// Focus and focus-visible changes mark widgets (and the root) for redraw.
unittest {
  auto tb = new RingTestBed();
  tb.root.setDirty(false);
  tb.a.setDirty(false);
  tb.b.setDirty(false);
  tb.root.subtreeDirty = false;
  tb.a.subtreeDirty = false;
  tb.b.subtreeDirty = false;
  tb.tab();
  assert(tb.a.getDirty() && tb.root.subtreeDirty);

  // Visible -> mouse focus on the same widget repaints it.
  tb.a.setDirty(false);
  tb.clickA();
  assert(tb.a.getDirty());

  // Releasing the focused widget repaints the root (ring erased).
  tb.tab();
  assert(tb.focus.getFocusedWidget() is tb.b);
  tb.root.setDirty(false);
  tb.root.removeChild(tb.b);
  tb.root.setDirty(false);
  tb.root.subtreeDirty = false;
  tb.focus.onWidgetReleased(tb.b);
  assert(tb.focus.getFocusedWidget() is null);
  assert(tb.root.getDirty());
}

// GL smoke test: draws plain and clipped rings with a real renderer.
unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.window : Window;

  auto tb = new RingTestBed();
  yguilib_sdl3_init();
  scope (exit) yguilib_sdl3_quit();

  auto win = new Window(200, 100, "test_focus_ring_system");
  win.create();
  scope (exit) win.destroy();

  auto r = new Renderer(200, 100, 1.0f);
  scope (exit) r.destroy();
  scope (exit) {
    while (r.inTarget()) {
      r.endTarget();
    }
  }

  WidgetSystemContext ctx;
  ctx.root = tb.root;
  ctx.renderer = r;
  ctx.visibleWidgets = tb.visible;
  tb.tab();
  tb.ring.render(ctx);
  tb.tab();
  tb.ring.render(ctx);
  tb.ring.cornerRadius = 0.0f;
  tb.ring.render(ctx);
  r.flush();
}
