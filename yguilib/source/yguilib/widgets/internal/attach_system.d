/**
 * attach_system.d - Places `AttachedTo` widgets over the widgets named by an
 * `AttachId`, after all other layout systems.
 */
module yguilib.widgets.internal.attach_system;

package(yguilib):

import yguilib.render.render_types : PointF, RectF;
import yguilib.widgets.layout_comp : AttachedTo;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext;
import yguilib.widgets.visible : VisibleWidgets;
import yguilib.widgets.widget : Widget;

/// Sets `rect.x` and `rect.y` of the attached widgets, in tree order.
final class AttachSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override int getPriority() const nothrow @safe {
    return attachSystemPriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.layout;
  }

  override void layout(ref WidgetSystemContext ctx) {
    if (!resetResolved(ctx.unclippedWidgets)) {
      return;
    }
    foreach (ref vw; ctx.unclippedWidgets) {
      AttachedTo attached = vw.widget.components.attachedTo;
      if (attached is null) {
        continue;
      }
      const Widget target = findTarget(ctx.unclippedWidgets, attached.target);
      if (target !is null) {
        placeOverTarget(vw.widget, attached, target);
        attached.isResolved = true;
      }
    }
  }

private:
  /// Clears the results of the last layout, so that a widget attached later
  /// in the tree is not used as a target. Returns false if none is attached.
  static bool resetResolved(VisibleWidgets widgets) {
    bool hasAttached = false;
    foreach (ref vw; widgets) {
      if (auto attached = vw.widget.components.attachedTo) {
        attached.isResolved = false;
        hasAttached = true;
      }
    }
    return hasAttached;
  }

  /// Returns the first shown widget with the `AttachId` `name`, or null.
  static const(Widget) findTarget(VisibleWidgets widgets, string name) {
    foreach (ref vw; widgets) {
      const id = vw.widget.components.attachId;
      if (id !is null && id.name == name && isPlaced(vw.widget)) {
        return vw.widget;
      }
    }
    return null;
  }

  /// Returns false if `w` or an ancestor is attached and has no position yet.
  /// This also excludes the widget being placed and its descendants.
  static bool isPlaced(const Widget w) {
    const attached = w.components.attachedTo;
    if (attached !is null && !attached.isResolved) {
      return false;
    }
    return w.getParent() is null || isPlaced(w.getParent());
  }

  static void placeOverTarget(
    Widget w,
    const AttachedTo attached,
    const Widget target
  ) {
    const PointF targetPos = absolutePosFromWidget(target);
    const PointF parentPos = absolutePosFromWidget(w.getParent());
    w.rect.x = targetPos.x + attached.targetPoint.x * target.rect.width -
      attached.pivot.x * w.rect.width - parentPos.x;
    w.rect.y = targetPos.y + attached.targetPoint.y * target.rect.height -
      attached.pivot.y * w.rect.height - parentPos.y;

    if (attached.keepInParent && w.getParent() !is null) {
      const RectF area = w.getParent().getContentArea();
      w.rect.x = posInRange(w.rect.x, w.rect.width, area.x, area.width);
      w.rect.y = posInRange(w.rect.y, w.rect.height, area.y, area.height);
    }
  }

  /// Left top corner of `w` in the window. `VisibleWidget.absRect` cannot be
  /// used: it was collected before this layout. `w` may be null (returns 0, 0).
  static PointF absolutePosFromWidget(const Widget w) {
    if (w is null) {
      return PointF(0.0f, 0.0f);
    }
    const PointF parentPos = absolutePosFromWidget(w.getParent());
    return PointF(parentPos.x + w.rect.x, parentPos.y + w.rect.y);
  }

  /// Returns `pos` shifted so that `pos .. pos + size` is within the range of
  /// `rangeSize` at `rangePos`; the start wins if it does not fit.
  static float posInRange(
    float pos,
    float size,
    float rangePos,
    float rangeSize
  ) {
    import std.algorithm.comparison : max, min;

    return max(rangePos, min(pos, rangePos + rangeSize - size));
  }
}

version (unittest) {
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.internal.layout_system : LayoutSystem;
  import yguilib.widgets.internal.scroll_system : ScrollSystem;
  import yguilib.widgets.layout_comp : AlignItems, Anchor, AttachId, Insets,
    JustifyContent, Size;
  import yguilib.widgets.scroll_comp : ScrollableArea;
  import yguilib.widgets.test_fixture : calcAbsRect, MockWidgetSystemHost,
    WidgetFixture;

  /**
   * Root with two branches: `panel > target` and `overlay > tip`, where `tip`
   * is attached to `target`. The target is at (120, 80, 40, 20) in the window.
   */
  struct AttachTree {
    WidgetFixture fix;
    Widget root;
    Widget panel;
    Widget target;
    Widget overlay;
    Widget tip;

    static AttachTree make() {
      AttachTree t;
      t.fix = new WidgetFixture();
      t.root = t.fix.makeRootWithSize(400, 300);
      t.panel = t.fix.makeChildWithRect(t.root, RectF(100, 50, 200, 150));
      t.target = t.fix.makeChildWithRect(t.panel, RectF(20, 30, 40, 20));
      t.target.components.attachId = new AttachId("target");
      t.overlay = t.fix.makeChildWithRect(t.root, RectF(10, 20, 380, 270));
      t.tip = t.makeAttached(t.overlay, "target");
      return t;
    }

    /// Adds a 30 x 10 child attached to `targetName`.
    Widget makeAttached(Widget parent, string targetName) {
      auto w = fix.makeChildWithSize(parent, 30, 10);
      w.components.attachedTo = new AttachedTo(targetName);
      return w;
    }

    /// Runs the layout systems in the order of their priorities.
    void runLayout() {
      auto collector = new VisibleWidgetsCollector();
      WidgetSystemContext ctx;
      ctx.root = root;
      ctx.unclippedWidgets = collector.collectVisibleWithViewport(
        root, root.rect.width, root.rect.height, true
      );
      new LayoutSystem().layout(ctx);
      new ScrollSystem(new MockWidgetSystemHost()).layout(ctx);
      new AttachSystem().layout(ctx);
    }

    /// Returns true if `w` is painted and hit after `runLayout`.
    bool isShown(Widget w) {
      auto collector = new VisibleWidgetsCollector();
      foreach (ref vw; collector.collectVisibleWithViewport(
        root, root.rect.width, root.rect.height, false
      )) {
        if (vw.widget is w) {
          return true;
        }
      }
      return false;
    }
  }
}

// Center on center by default, corners, target points, and a repeated layout.
// The parents of both widgets have offsets.
unittest {
  auto t = AttachTree.make();
  t.runLayout();
  assert(calcAbsRect(t.tip) == RectF(125, 85, 30, 10));
  assert(t.tip.rect == RectF(115, 65, 30, 10));
  assert(t.isShown(t.tip));

  static struct Case {
    PointF pivot;
    PointF targetPoint;
    PointF expected;
  }
  const PointF center = PointF(0.5f, 0.5f);
  foreach (c; [
    Case(PointF(0, 0), center, PointF(140, 90)),
    Case(PointF(1, 0), center, PointF(110, 90)),
    Case(PointF(0, 1), center, PointF(140, 80)),
    Case(PointF(1, 1), center, PointF(110, 80)),
    Case(center, PointF(0, 0), PointF(105, 75)),
    Case(center, PointF(1, 1), PointF(145, 95)),
    Case(PointF(0.5f, 1), PointF(0.5f, 0), PointF(125, 70)),
    Case(PointF(0, 0.5f), PointF(1, 0.5f), PointF(160, 85)),
  ]) {
    t.tip.components.attachedTo
      .withPivot(c.pivot)
      .withTargetPoint(c.targetPoint);
    foreach (_; 0 .. 2) {
      t.runLayout();
      const RectF abs = calcAbsRect(t.tip);
      assert(PointF(abs.x, abs.y) == c.expected);
      assert(abs.width == 30 && abs.height == 10);
    }
  }
}

// Deeper nesting on both sides, and children of the attached widget.
unittest {
  auto t = AttachTree.make();
  auto inner = t.fix.makeChildWithRect(t.overlay, RectF(7, 9, 200, 200));
  auto tip = t.makeAttached(inner, "deep");
  auto tipChild = t.fix.makeChildWithRect(tip, RectF(1, 2, 5, 5));
  auto deep = t.fix.makeChildWithRect(t.target, RectF(4, 6, 10, 10));
  deep.components.attachId = new AttachId("deep");

  t.runLayout();
  // The target is at (124, 86, 10, 10).
  assert(calcAbsRect(tip) == RectF(114, 86, 30, 10));
  assert(calcAbsRect(tipChild) == RectF(115, 88, 5, 5));
}

// The position follows the scroll offset of this layout, not of the last one.
unittest {
  auto t = AttachTree.make();
  auto area = new ScrollableArea();
  t.panel.components.scrollableArea = area;
  auto content = t.fix.makeChildWithSize(t.panel, 200, 600);
  content.addChild(t.target);

  t.runLayout();
  assert(calcAbsRect(t.tip) == RectF(125, 85, 30, 10));
  area.offset = PointF(0, 25);
  t.runLayout();
  assert(calcAbsRect(t.target) == RectF(120, 55, 40, 20));
  assert(calcAbsRect(t.tip) == RectF(125, 60, 30, 10));
}

// A chain: the label is attached to the arrow, which is earlier in the tree.
unittest {
  auto t = AttachTree.make();
  t.tip.components.attachId = new AttachId("arrow");
  t.tip.components.attachedTo
    .withPivot(PointF(0.5f, 0))
    .withTargetPoint(PointF(0.5f, 1));
  auto label = t.makeAttached(t.overlay, "arrow");
  label.components.attachedTo
    .withPivot(PointF(0.5f, 0))
    .withTargetPoint(PointF(0.5f, 1));

  t.runLayout();
  assert(calcAbsRect(t.tip) == RectF(125, 100, 30, 10));
  assert(calcAbsRect(label) == RectF(125, 110, 30, 10));

  // Without the target of the arrow the whole chain is gone.
  t.target.visible = false;
  t.runLayout();
  assert(!t.isShown(t.tip) && !t.isShown(label));
}

// A hidden, missing or later shown target; `visible` is not touched.
unittest {
  auto t = AttachTree.make();
  auto tipChild = t.fix.makeChildWithSize(t.tip, 5, 5);
  assert(!t.isShown(t.tip), "no layout yet");

  t.panel.visible = false;
  t.runLayout();
  assert(!t.isShown(t.tip) && !t.isShown(tipChild));
  assert(!t.tip.components.attachedTo.isResolved);
  assert(t.tip.visible);

  t.panel.visible = true;
  t.runLayout();
  assert(t.isShown(t.tip) && t.isShown(tipChild));
  assert(calcAbsRect(t.tip) == RectF(125, 85, 30, 10));

  t.tip.components.attachedTo.target = "missing";
  t.runLayout();
  assert(!t.isShown(t.tip));
}

// The first shown target wins.
unittest {
  auto t = AttachTree.make();
  auto second = t.fix.makeChildWithRect(t.panel, RectF(0, 0, 30, 10));
  second.components.attachId = new AttachId("target");
  t.runLayout();
  assert(calcAbsRect(t.tip) == RectF(125, 85, 30, 10));

  t.target.visible = false;
  t.runLayout();
  assert(calcAbsRect(t.tip) == RectF(100, 50, 30, 10));
}

// The widget itself, its child, and widgets attached later are no targets.
unittest {
  auto t = AttachTree.make();
  t.target.components.attachId = null;
  t.tip.components.attachId = new AttachId("target");
  t.runLayout();
  assert(!t.isShown(t.tip));

  t.tip.components.attachId = null;
  auto child = t.fix.makeChildWithSize(t.tip, 5, 5);
  child.components.attachId = new AttachId("target");
  t.runLayout();
  assert(!t.isShown(t.tip));

  child.components.attachId = null;
  t.target.components.attachId = new AttachId("target");
  auto later = t.makeAttached(t.overlay, "target");
  later.components.attachId = new AttachId("later");
  t.tip.components.attachedTo.target = "later";
  foreach (_; 0 .. 2) {
    t.runLayout();
    assert(t.isShown(later) && !t.isShown(t.tip));
  }
}

// keepInParent: each edge of the content area, and a widget larger than it.
unittest {
  auto t = AttachTree.make();
  // The content area is (15, 25) - (385, 285) in the window.
  t.overlay.components.size = Size.fixed(380, 270)
    .withPadding(Insets.all(5));
  auto attached = t.tip.components.attachedTo;

  t.panel.rect = RectF(0, 0, 200, 150);
  t.target.rect = RectF(0, 0, 4, 4);
  t.runLayout();
  assert(calcAbsRect(t.tip) == RectF(-13, -3, 30, 10));
  attached.withKeepInParent(true);
  t.runLayout();
  assert(calcAbsRect(t.tip) == RectF(15, 25, 30, 10));

  t.panel.rect = RectF(396, 296, 200, 150);
  t.runLayout();
  assert(calcAbsRect(t.tip) == RectF(355, 275, 30, 10));

  // Inside the area nothing is shifted.
  t.panel.rect = RectF(200, 100, 200, 150);
  t.runLayout();
  assert(calcAbsRect(t.tip) == RectF(187, 97, 30, 10));

  t.tip.rect.width = 500;
  t.runLayout();
  assert(calcAbsRect(t.tip) == RectF(15, 97, 500, 10));
}

// Attached children take no space: in a flex row, in auto sizes, and as the
// content of a scroll area.
unittest {
  auto t = AttachTree.make();
  t.fix.withFlexRow(t.overlay, 10, JustifyContent.start, AlignItems.start);
  t.overlay.components.size = Size.autoSize();
  auto a = t.fix.makeChildWithSize(t.overlay, 50, 20);
  t.makeAttached(t.overlay, "target");
  auto b = t.fix.makeChildWithSize(t.overlay, 60, 20);
  t.runLayout();
  assert(a.rect.x == 0 && b.rect.x == 60);
  assert(t.overlay.rect.width == 120 && t.overlay.rect.height == 20);
  assert(calcAbsRect(t.tip) == RectF(125, 85, 30, 10));

  auto plain = t.fix.makeChildWithSize(t.root, 0, 0);
  plain.components.size = Size.autoSize();
  t.makeAttached(plain, "target");
  t.fix.makeChildWithSize(plain, 12, 13);
  auto area = new ScrollableArea();
  auto scroll = t.fix.makeChildWithSize(t.root, 100, 100);
  scroll.components.scrollableArea = area;
  t.makeAttached(scroll, "target");
  t.fix.makeChildWithSize(scroll, 100, 250);
  t.runLayout();
  assert(plain.rect.width == 12 && plain.rect.height == 13);
  assert(area.getContentSize() == PointF(100, 250));
}

// A window resize moves the target, whose parent is anchored to the right
// bottom corner.
unittest {
  auto t = AttachTree.make();
  t.panel.components.anchor = new Anchor().withRight(0).withBottom(0);
  t.runLayout();
  assert(calcAbsRect(t.target) == RectF(220, 180, 40, 20));
  assert(calcAbsRect(t.tip) == RectF(225, 185, 30, 10));

  t.root.rect = RectF(0, 0, 500, 260);
  t.runLayout();
  assert(calcAbsRect(t.target) == RectF(320, 140, 40, 20));
  assert(calcAbsRect(t.tip) == RectF(325, 145, 30, 10));
}

// UiSystem runs it after all other layout systems.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.internal.popup_menu_system : PopupMenuSystem;
  import yguilib.widgets.internal.tooltip_system : TooltipSystem;

  auto ui = new UiSystemImpl(null);
  auto sys = ui.findWidgetSystem!AttachSystem();
  assert(sys !is null);
  assert(sys.getPhases() == SystemPhase.layout);
  assert(sys.getPriority() == WidgetSystem.attachSystemPriority);
  assert(sys.getPriority() > WidgetSystem.scrollSystemPriority);
  assert(sys.getPriority() > TooltipSystem.tooltipSystemPriority);
  assert(sys.getPriority() > PopupMenuSystem.popupMenuSystemPriority);
}
