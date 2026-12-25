module yguilib.widgets.internal.debug_draw_system;

package(yguilib):

import yguilib.internal.frame_stats : FrameStats, getFrameStats,
  hasFrameTelemetry;
import yguilib.render.renderer : Renderer;
import yguilib.render.font : Font;
import yguilib.render.render_types : ColorF, DashPattern, PointF, RectF;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.drawing_comp : DebugDrawComponent;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext;

/**
 * Render-phase system that draws debug outlines and widget labels over the
 * rendered widget tree.
 *
 * Registered only in debug builds and scheduled after WidgetPainterSystem
 * (`debugDrawSystemPriority`). Traverses `ctx.root` directly without clipping
 * so that hidden (`!w.visible`), off-screen, and parent-clipped widgets are
 * still visualized.
 */
final class DebugDrawSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override int getPriority() const nothrow @safe {
    return debugDrawSystemPriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.render;
  }

  override void render(ref WidgetSystemContext ctx) {
    if (ctx.renderer is null || ctx.root is null) {
      return;
    }
    // Taken before the outlines, which are draw calls too.
    ctx.renderer.flush();
    const FrameStats stats = getFrameStats();
    if (drawTree(ctx.root, 0.0f, 0.0f, null, ctx.renderer) &&
        hasFrameTelemetry) {
      drawStats(stats, ctx.renderer);
    }
  }

package(yguilib):
  static string formatLabel(const Widget w) {
    import std.conv : to;

    const string idStr = to!string(w.uId);
    if (w.name.length > 0) {
      return w.visible
        ? idStr ~ " " ~ w.name
        : idStr ~ " " ~ w.name ~ " [hidden]";
    }
    return w.visible ? idStr : idStr ~ " [hidden]";
  }

  static DebugDrawComponent resolveEffectiveComp(
    Widget w,
    DebugDrawComponent inheritedComp
  ) {
    if (w.components.debugDraw !is null) {
      return w.components.debugDraw;
    }
    return inheritedComp;
  }

  static DebugDrawComponent resolveNextInherited(
    Widget w,
    DebugDrawComponent inheritedComp
  ) {
    if (w.components.debugDraw !is null) {
      auto own = w.components.debugDraw;
      if (own.enabled && own.recursive) {
        return own;
      }
      return null;
    }
    return inheritedComp;
  }

private:
  /// Returns true if debug draw is on for any widget of the tree.
  static bool drawTree(
    Widget w,
    float parentX,
    float parentY,
    DebugDrawComponent inheritedComp,
    Renderer r
  ) {
    if (w is null) {
      return false;
    }

    const RectF absRect = RectF(
      parentX + w.rect.x,
      parentY + w.rect.y,
      w.rect.width,
      w.rect.height
    );

    bool active = false;
    DebugDrawComponent effective = resolveEffectiveComp(w, inheritedComp);
    if (effective !is null && effective.enabled) {
      drawWidgetDebug(w, absRect, effective, r);
      active = true;
    }

    DebugDrawComponent nextInherited = resolveNextInherited(w, inheritedComp);
    foreach (child; w.getChildren()) {
      active |= drawTree(child, absRect.x, absRect.y, nextInherited, r);
    }
    return active;
  }

  /// Writes the counters of this frame into the top right corner.
  static void drawStats(in FrameStats stats, Renderer r) {
    Font font = r.getDefaultFont();
    if (font is null) {
      return;
    }
    const string text = stats.describe();
    const PointF size = r.measureTextWithFont(text, font);
    const PointF pos = PointF(r.getLogicWidth() - size.x, 0);
    r.drawFillRect(
      RectF(pos.x, pos.y, size.x, size.y), ColorF(0, 0, 0, 0.8f)
    );
    r.drawTextWithFont(text, pos, ColorF(1, 1, 0, 1), font);
  }

  static void drawWidgetDebug(
    const Widget w,
    in RectF absRect,
    const DebugDrawComponent comp,
    Renderer r
  ) {

    if (!w.visible && !comp.drawHidden)
      return;

    ColorF fgColor = w.visible ? comp.fgColor : comp.hiddenFgColor;
    ColorF bgColor = w.visible ? comp.bgColor : comp.hiddenBgColor;

    if (w.visible) {
      r.drawRectWithWidth(absRect, 1.0f, fgColor);
    } else {
      r.drawRectDashed(absRect, 1.0f, DashPattern(4.0f, 3.0f), fgColor);
    }

    Font font = r.getDefaultFont();
    if (font is null) {
      return;
    }
    const string label = formatLabel(w);
    const PointF textExtent = r.measureTextWithFont(label, font);
    r.drawFillRect(
      RectF(absRect.x, absRect.y, textExtent.x, textExtent.y),
      bgColor
    );
    r.drawTextWithFont(label, PointF(absRect.x, absRect.y), fgColor, font);
  }
}

unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.widgets.test_fixture : WidgetFixture;
  import yguilib.window : Window;

  auto sys = new DebugDrawSystem();
  assert(sys.getPriority() == WidgetSystem.debugDrawSystemPriority);
  assert(sys.getPriority() > WidgetSystem.painterSystemPriority);
  assert(sys.getPhases() == SystemPhase.render);

  auto fix = new WidgetFixture();
  auto root = fix.makeRootWithRect(RectF(0, 0, 320, 240));
  root.name = "rootBox";
  auto child = fix.makeChildWithRect(root, RectF(10, 20, 80, 40));
  child.name = "childBtn";
  auto hidden = fix.makeChildWithRect(root, RectF(100, 20, 60, 30));
  hidden.name = "hiddenPanel";
  hidden.visible = false;
  auto offscreen = fix.makeChildWithRect(root, RectF(500, 10, 50, 50));

  assert(DebugDrawSystem.formatLabel(root) == "1 rootBox");
  assert(DebugDrawSystem.formatLabel(hidden) == "3 hiddenPanel [hidden]");
  assert(DebugDrawSystem.formatLabel(offscreen) == "4");

  auto rootComp = new DebugDrawComponent();
  rootComp.recursive = true;
  root.components.debugDraw = rootComp;

  // Child inherits recursive DebugDrawComponent
  assert(DebugDrawSystem.resolveEffectiveComp(child, rootComp) is rootComp);
  assert(DebugDrawSystem.resolveNextInherited(root, null) is rootComp);

  // Child with own disabled DebugDrawComponent overrides parent recursive
  auto childDisable = new DebugDrawComponent();
  childDisable.enabled = false;
  child.components.debugDraw = childDisable;
  assert(DebugDrawSystem.resolveEffectiveComp(child, rootComp) is childDisable);
  assert(DebugDrawSystem.resolveNextInherited(child, rootComp) is null);

  // Render pass with real Window/Renderer exercises visible, hidden, offscreen
  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_debug_draw_system");
  win.create();
  scope(exit) win.destroy();

  auto renderer = new Renderer(320, 240, 1.0f);
  scope(exit) renderer.destroy();

  WidgetSystemContext ctx;
  ctx.root = root;
  ctx.renderer = renderer;
  sys.render(ctx);

  // Non-recursive DebugDrawComponent with drawHidden = true
  auto nonRec = new DebugDrawComponent();
  nonRec.recursive = false;
  nonRec.drawHidden = true;
  hidden.components.debugDraw = nonRec;
  assert(DebugDrawSystem.resolveEffectiveComp(hidden, null) is nonRec);
  assert(DebugDrawSystem.resolveNextInherited(hidden, rootComp) is null);
  sys.render(ctx);
}
