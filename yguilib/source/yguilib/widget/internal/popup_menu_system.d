/**
 * popup_menu_system.d - Built-in layout-phase `WidgetSystem` placing the
 * open menu panel of every visible popup menu layer (the active child of
 * its `SwitcherComponent`): flips left/up when overflowing and clamps into
 * the layer.
 */
module yguilib.widget.internal.popup_menu_system;

import yguilib.internal.common : absOriginOf;
import yguilib.render.render_types : PointF;
import yguilib.widget : Widget;
import yguilib.widget.popup_menu_comp : PopupMenuLayerComponent,
  PopupMenuStyle;
import yguilib.widget.system : SystemPhase, WidgetSystem,
  WidgetSystemContext;

package(yguilib):

/**
 * Returns the panel's top-left in layer coordinates for open point `at`
 * (layer coordinates): offset by `style.cursorOffset`, flipped left/up of
 * `at` when it would overflow and the flipped side fits, then clamped into
 * `layer` by `style.edgeMargin`. Sizes are passed as `PointF(width, height)`.
 */
PointF placePopup(
  PointF at,
  PointF panel,
  PointF layer,
  in PopupMenuStyle style
) nothrow @safe @nogc {
  return PointF(
    placeAxis(at.x, panel.x, layer.x, style.cursorOffset.x, style.edgeMargin),
    placeAxis(at.y, panel.y, layer.y, style.cursorOffset.y, style.edgeMargin)
  );
}

/// Layout-phase system placing the open panel of every visible popup menu
/// layer (flip and clamp into the layer) after `LayoutSystem` has measured
/// it.
final class PopupMenuSystem : WidgetSystem {
  /// Execution priority (after LayoutSystem=0 and ScrollSystem=10).
  enum int popupMenuSystemPriority = 20;

  this() nothrow @safe {
  }

  override @property int priority() const nothrow @safe {
    return popupMenuSystemPriority;
  }

  override @property SystemPhase phases() const nothrow @safe {
    return SystemPhase.layout;
  }

  override void layout(ref WidgetSystemContext ctx) {
    // Layers are looked up in the fresh unclipped list on every layout pass,
    // so no widget references are cached (nothing to drop on release).
    foreach (ref vw; ctx.unclippedWidgets) {
      Widget layer = vw.widget;
      if (layer is null || layer.released) {
        continue;
      }
      auto comp = layer.components.popupMenuLayer;
      auto sw = layer.components.switcher;
      if (comp is null || sw is null) {
        continue;
      }
      Widget panel = sw.activeChild(layer);
      if (panel is null || panel.released || !panel.visible ||
          panel.parent !is layer) {
        continue;
      }
      placePanel(layer, panel, comp);
    }
  }

private:
  static void placePanel(
    Widget layer,
    Widget panel,
    PopupMenuLayerComponent comp
  ) {
    const PointF origin = absOriginOf(layer);
    const PointF pos = placePopup(
      PointF(comp.openPos.x - origin.x, comp.openPos.y - origin.y),
      PointF(panel.rect.width, panel.rect.height),
      PointF(layer.rect.width, layer.rect.height),
      comp.style
    );
    panel.rect.x = pos.x;
    panel.rect.y = pos.y;
  }
}

private:

float placeAxis(
  float at,
  float extent,
  float layerExtent,
  float offset,
  float margin
) nothrow @safe @nogc {
  import std.algorithm.comparison : clamp, max;

  float pos = at + offset;
  const float flipped = at - offset - extent;
  // Flip only when the flipped side fits; otherwise shift (clamp) in place.
  if (pos + extent > layerExtent - margin && flipped >= margin) {
    pos = flipped;
  }
  const float maxPos = max(margin, layerExtent - margin - extent);
  return clamp(pos, margin, maxPos);
}

// placePopup: fits, overflow right / bottom (flip), larger than layer.
unittest {
  PopupMenuStyle st;
  st.edgeMargin = 4.0f;
  st.cursorOffset = PointF(1.0f, 1.0f);
  const PointF layer = PointF(400, 300);

  // Fits: offset applied.
  assert(placePopup(PointF(50, 60), PointF(100, 80), layer, st) ==
    PointF(51, 61));
  // Overflow right: flipped left of the point.
  assert(placePopup(PointF(350, 60), PointF(100, 80), layer, st) ==
    PointF(249, 61));
  // Overflow bottom: flipped above the point.
  assert(placePopup(PointF(50, 280), PointF(100, 80), layer, st) ==
    PointF(51, 199));
  // Flip would go past the left edge: not flipped, shifted in instead.
  assert(placePopup(PointF(60, 60), PointF(380, 80), layer, st) ==
    PointF(16, 61));
  // Larger than the layer: pinned at the margin.
  assert(placePopup(PointF(200, 150), PointF(500, 400), layer, st) ==
    PointF(4, 4));
  // Negative point (outside the layer): clamped in.
  assert(placePopup(PointF(-30, -30), PointF(100, 80), layer, st) ==
    PointF(4, 4));
}

// PopupMenuSystem flips/clamps a visible panel using the layer's abs origin.
unittest {
  import yguilib.model : ModelTracker;
  import yguilib.render.render_types : RectF;
  import yguilib.widget.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widget.switcher_comp : SwitcherComponent, SwitcherModel;
  import yguilib.widget.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto root = fix.makeRootWithRect(RectF(10, 20, 400, 300));
  auto layer = fix.makeChildWithRect(root, RectF(0, 0, 400, 300));
  auto panel = fix.makeChildWithRect(layer, RectF(0, 0, 160, 100));
  auto other = fix.makeChildWithRect(layer, RectF(7, 9, 160, 100));
  panel.name = "panel";
  other.name = "other";
  auto swModel = new SwitcherModel();
  swModel.activeName = "panel";
  auto swTracker = ModelTracker!SwitcherModel(swModel);
  layer.components.switcher = new SwitcherComponent(
    ModelTracker!SwitcherModel.from(swTracker)
  );
  auto comp = new PopupMenuLayerComponent();
  comp.openPos = PointF(405, 315);
  layer.components.popupMenuLayer = comp;

  auto collector = new VisibleWidgetsCollector();
  auto sys = new PopupMenuSystem();
  assert(sys.priority == PopupMenuSystem.popupMenuSystemPriority);
  assert(sys.phases == SystemPhase.layout);

  WidgetSystemContext ctx;
  ctx.root = root;
  ctx.unclippedWidgets = collector.collectVisibleWithViewport(
    root, 410, 320, true
  );
  sys.layout(ctx);
  // Layer abs origin is (10, 20), so openPos in layer coords is (395, 295).
  assert(panel.rect.x == 395.0f - 1.0f - 160.0f);
  assert(panel.rect.y == 295.0f - 1.0f - 100.0f);

  comp.openPos = PointF(30, 50);
  sys.layout(ctx);
  assert(panel.rect.x == 21.0f && panel.rect.y == 31.0f);
  // Only the active panel is placed.
  assert(other.rect.x == 7.0f && other.rect.y == 9.0f);

  // No open menu: nothing is placed.
  auto sm = swTracker.edit();
  sm.clearSelection();
  swTracker.commit(sm);
  comp.clearActive();
  comp.openPos = PointF(200, 200);
  sys.layout(ctx);
  assert(panel.rect.x == 21.0f && panel.rect.y == 31.0f);
}
