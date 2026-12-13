/**
 * popup_menu_system.d - Built-in layout-phase `WidgetSystem` placing the
 * open menu panel of every visible popup menu layer (the active child of
 * its `SwitcherComponent`): flips left/up when overflowing and clamps into
 * the layer. Its capture pass routes keys, text and wheel to the open menu.
 */
module yguilib.widgets.internal.popup_menu_system;

import yguilib.events.app_event : AppEvent;
import yguilib.internal.common : absOriginOf;
import yguilib.render.render_types : PointF;
import yguilib.widgets.widget : Widget;
import yguilib.style : PopupMenuStyle;
import yguilib.widgets.popup_menu_comp : PopupMenuInputSink,
  PopupMenuLayerComponent;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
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

/**
 * Layout-phase system placing the open panel of every visible popup menu
 * layer (flip and clamp into the layer) after `LayoutSystem` has measured
 * it. In the capture pass it makes the open menu modal for the keyboard:
 * keys, text and wheel go to its `PopupMenuInputSink` (registered with
 * `menuOpened`) before focus keys, text edits and controllers.
 */
final class PopupMenuSystem : WidgetSystem {
  /// Execution priority (after LayoutSystem=0 and ScrollSystem=10).
  enum int popupMenuSystemPriority = 20;
  /// Capture priority: before FocusSystem (-100) and text edits.
  enum int popupMenuCapturePriority = -200;

  this() nothrow @safe {
  }

  override int getPriority() const nothrow @safe {
    return popupMenuSystemPriority;
  }

  override int getCapturePriority() const nothrow @safe {
    return popupMenuCapturePriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.layout | SystemPhase.capture;
  }

  override void onUnregister() {
    fOpenMenu = null;
    super.onUnregister();
  }

  /// Routes captured input to `menu` (the one open menu) until
  /// `menuClosed(menu)`.
  void menuOpened(PopupMenuInputSink menu) {
    assert(menu !is null);
    fOpenMenu = menu;
  }

  /// Stops routing input to `menu`; no-op when another menu is open.
  void menuClosed(PopupMenuInputSink menu) {
    if (fOpenMenu is menu) {
      fOpenMenu = null;
    }
  }

  /// The menu receiving captured input, or null when none is open.
  PopupMenuInputSink getOpenMenu() {
    return fOpenMenu;
  }

  /// Capture pass: keys, text and wheel go to the open menu (consumed).
  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (fOpenMenu is null) {
      return SystemEventResult(false, false);
    }
    switch (event.getKind()) {
    case AppEvent.Kind.keyDown:
    case AppEvent.Kind.keyUp:
    case AppEvent.Kind.textInput:
    case AppEvent.Kind.textEditing:
    case AppEvent.Kind.mouseWheel:
    case AppEvent.Kind.pinch:
      fOpenMenu.handleCapturedInput(event);
      return SystemEventResult(true, true);
    default:
      return SystemEventResult(false, false);
    }
  }

  override void layout(ref WidgetSystemContext ctx) {
    // Layers are looked up in the fresh unclipped list on every layout pass,
    // so no widget references are cached (nothing to drop on release).
    foreach (ref vw; ctx.unclippedWidgets) {
      Widget layer = vw.widget;
      if (layer is null || layer.getReleased()) {
        continue;
      }
      auto comp = layer.components.popupMenuLayer;
      auto sw = layer.components.switcher;
      if (comp is null || sw is null) {
        continue;
      }
      Widget panel = sw.activeChild(layer);
      if (panel is null || panel.getReleased() || !panel.visible ||
          panel.getParent() !is layer) {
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

  /// Menu receiving captured input; null when no menu is open.
  PopupMenuInputSink fOpenMenu;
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
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.switcher_comp : SwitcherComponent, SwitcherModel;
  import yguilib.widgets.test_fixture : WidgetFixture;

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
  assert(sys.getPriority() == PopupMenuSystem.popupMenuSystemPriority);
  assert(sys.getPhases() == (SystemPhase.layout | SystemPhase.capture));
  assert(sys.getCapturePriority() < WidgetSystem.focusSystemPriority);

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

// Capture pass: only while a menu is open, keys/text/wheel go to its sink
// (consumed); other events and closed or foreign menus pass.
unittest {
  final class Sink : PopupMenuInputSink {
    AppEvent.Kind[] kinds;

    override void handleCapturedInput(in AppEvent ev) {
      kinds ~= ev.getKind();
    }
  }

  auto sys = new PopupMenuSystem();
  auto sink = new Sink();
  auto other = new Sink();
  WidgetSystemContext ctx;
  const AppEvent key = AppEvent.keyEvent(
    AppEvent.Kind.keyDown, AppEvent.KeyData.init
  );
  const AppEvent motion = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion, AppEvent.MouseData.init
  );

  assert(sys.getOpenMenu() is null);
  assert(!sys.handleCaptureEvent(key, ctx).consumed);

  sys.menuOpened(sink);
  assert(sys.getOpenMenu() is sink);
  assert(sys.handleCaptureEvent(key, ctx).consumed);
  assert(sys.handleCaptureEvent(
    AppEvent(AppEvent.Kind.mouseWheel), ctx
  ).consumed);
  assert(!sys.handleCaptureEvent(motion, ctx).consumed);
  assert(sink.kinds == [AppEvent.Kind.keyDown, AppEvent.Kind.mouseWheel]);

  sys.menuClosed(other);
  assert(sys.getOpenMenu() is sink);
  sys.menuClosed(sink);
  assert(sys.getOpenMenu() is null);
  assert(!sys.handleCaptureEvent(key, ctx).consumed);
  assert(sink.kinds.length == 2);
}
