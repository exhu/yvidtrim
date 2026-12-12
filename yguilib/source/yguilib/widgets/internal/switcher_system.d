/**
 * switcher_system.d - Built-in `WidgetSystem` synchronizing visibility of
 * `SwitcherComponent` containers and their direct children from their
 * tracked `SwitcherModel`, plus `onWidgetReleased` cleanup.
 */
module yguilib.widgets.internal.switcher_system;

import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.switcher_comp : SwitcherComponent;
import yguilib.widgets.system : SystemPhase, WidgetSystem, WidgetSystemContext;

package(yguilib):

/// Synchronizes direct children (and container visibility when
/// `hideWhenEmpty` is true) of switcher `container` from its model.
/// Returns true if any widget's visibility changed.
bool syncSwitcher(Widget container) {
  return syncSwitcherExcluding(container, null);
}

/// Synchronizes switcher `container`, treating `excluded` (allowed to be
/// null, used during `onWidgetReleased` before detach) as already removed.
/// Returns true if any widget's visibility changed.
bool syncSwitcherExcluding(Widget container, const Widget excluded) {
  assert(container !is null, "container must not be null");
  if (container.getReleased()) {
    return false;
  }
  auto comp = container.components.switcher;
  if (comp is null) {
    return false;
  }
  comp.tracker.update();
  Widget target = comp.activeChildExcluding(container, excluded);
  bool changed = false;
  foreach (child; container.getChildren()) {
    if (child is excluded || child.getReleased()) {
      continue;
    }
    const bool newVis = (child is target);
    if (child.visible != newVis) {
      child.visible = newVis;
      child.update(WidgetUpdateScope.layout);
      changed = true;
    }
  }
  if (comp.hideWhenEmpty) {
    const bool containerVis = (target !is null);
    if (container.visible != containerVis) {
      container.visible = containerVis;
      container.update(WidgetUpdateScope.layout);
      changed = true;
    }
  }
  return changed;
}

/// Updates `container`'s `SwitcherModel` to select `child` (allowed to be
/// null to clear selection) and syncs visibility immediately. `excluded`
/// (allowed to be null) is ignored when computing a fallback index for an
/// unnamed widget during `onWidgetReleased`.
void selectSwitcherChild(
  Widget container,
  const Widget child,
  const Widget excluded
) {
  assert(container !is null, "container must not be null");
  auto sw = container.components.switcher;
  assert(sw !is null, "container lacks SwitcherComponent");
  auto m = sw.tracker.edit();
  if (child is null) {
    m.clearSelection();
  } else if (child.name.length > 0) {
    m.selectName(child.name);
  } else {
    size_t idx = 0;
    bool found = false;
    foreach (c; container.getChildren()) {
      if (c is excluded) {
        continue;
      }
      if (c is child) {
        found = true;
        break;
      }
      ++idx;
    }
    if (found) {
      m.selectIndex(idx);
    } else {
      m.clearSelection();
    }
  }
  sw.tracker.commit(m);
  syncSwitcherExcluding(container, excluded);
}

/// Built-in system syncing `SwitcherComponent` widgets from their tracked
/// `SwitcherModel` in `update` and `preLayout`, and cleaning up on release.
final class SwitcherSystem : WidgetSystem {
  /// Execution priority (before DataSystem=0 and LayoutSystem=0).
  enum int switcherSystemPriority = -50;

  this() nothrow @safe {
  }

  override int getPriority() const nothrow @safe {
    return switcherSystemPriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.update | SystemPhase.preLayout;
  }

  override void update(ref WidgetSystemContext ctx) {
    syncTree(ctx.root);
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    if (syncTree(ctx.root)) {
      ctx.unclippedDirty = true;
    }
  }

  override void onWidgetReleased(Widget w) {
    if (w is null) {
      return;
    }
    // Called before `w` is detached, so its parent is still the switcher.
    Widget parent = w.getParent();
    if (parent is null || parent.getReleased() ||
        parent.components.switcher is null) {
      return;
    }
    syncSwitcherExcluding(parent, w);
  }

private:
  /// Walks all live widgets from `w` (including hidden `hideWhenEmpty`
  /// switchers) so model changes can reveal a hidden switcher on the same
  /// frame. Returns true if any widget's visibility changed.
  static bool syncTree(Widget w) {
    if (w is null || w.getReleased()) {
      return false;
    }
    bool changed = false;
    if (w.components.switcher !is null) {
      changed = syncSwitcher(w);
    }
    foreach (child; w.getChildren()) {
      if (syncTree(child)) {
        changed = true;
      }
    }
    return changed;
  }
}

////// TESTS /////

// SwitcherSystem syncs children in update/preLayout, supports hideWhenEmpty
// (including waking a hidden container), newly added children, and release.
unittest {
  import yguilib.model : ModelTracker;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.switcher_comp : SwitcherModel;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto root = fix.makeRootWithRect(RectF(0, 0, 400, 300));
  auto box = fix.makeChildWithRect(root, RectF(0, 0, 400, 300));
  auto a = fix.makeChildWithRect(box, RectF(0, 0, 100, 80));
  auto b = fix.makeChildWithRect(box, RectF(0, 0, 100, 80));
  a.name = "alpha";
  b.name = "beta";

  auto model = new SwitcherModel();
  model.selectNone = true;
  auto tracker = ModelTracker!SwitcherModel(model);
  auto comp = new SwitcherComponent(ModelTracker!SwitcherModel.from(tracker));
  comp.hideWhenEmpty = true;
  box.components.switcher = comp;

  auto sys = new SwitcherSystem();
  assert(sys.getPriority() == SwitcherSystem.switcherSystemPriority);
  assert(sys.getPhases() == (SystemPhase.update | SystemPhase.preLayout));

  WidgetSystemContext ctx;
  ctx.root = root;

  // Initial selectNone: hides children and hides container.
  sys.update(ctx);
  assert(!box.visible && !a.visible && !b.visible);

  // Select "beta" while container is hidden -> wakes container and shows b.
  auto m = tracker.edit();
  m.selectName("beta");
  tracker.commit(m);
  sys.update(ctx);
  assert(box.visible && !a.visible && b.visible);

  // Adding a new child later: preLayout hides it automatically and flags
  // unclippedDirty; a no-op preLayout leaves unclippedDirty false.
  auto c = fix.makeChildWithRect(box, RectF(0, 0, 100, 80));
  c.name = "gamma";
  assert(c.visible);
  ctx.unclippedDirty = false;
  sys.preLayout(ctx);
  assert(ctx.unclippedDirty);
  assert(box.visible && !a.visible && b.visible && !c.visible);
  ctx.unclippedDirty = false;
  sys.preLayout(ctx);
  assert(!ctx.unclippedDirty);

  // Releasing the active child hides the container when hideWhenEmpty is true.
  sys.onWidgetReleased(b);
  assert(!box.visible && !a.visible && !c.visible);

  // Switching to index 0 with hideWhenEmpty = false keeps container visible
  // even when selectNone is true.
  comp.hideWhenEmpty = false;
  box.visible = true;
  m = tracker.edit();
  m.clearSelection();
  tracker.commit(m);
  sys.update(ctx);
  assert(box.visible && !a.visible && !c.visible);
}
