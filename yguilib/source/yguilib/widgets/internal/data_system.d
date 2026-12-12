module yguilib.widgets.internal.data_system;

package(yguilib):
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.system;
import yguilib.widgets.data_comp;

/// Handles WidgetArrayComponent and other from data_components.
final class DataSystem : WidgetSystem {
  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.preLayout;
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    foreach (vw; ctx.getPreLayoutWidgets()) {
      if (vw.widget !is null && vw.widget.components.widgetArray !is null) {
        if (handleWidgetArray(vw.widget)) {
          ctx.unclippedDirty = true;
        }
      }
    }
  }

private:
  bool handleWidgetArray(Widget w) {
    WidgetArrayComponent c = w.components.widgetArray;
    if (c is null || c.provider is null) {
      return false;
    }

    size_t visibleCount = 0;
    foreach (uw; w.getChildren()) {
      if (uw.visible) {
        ++visibleCount;
      }
    }

    const size_t availableWidgets = w.getChildren().length;
    const bool layoutChanged = visibleCount != c.itemsCount;
    const bool shouldUpdateWidgets = layoutChanged || c.modelChanged;

    if (layoutChanged) {
      const size_t newWidgets = c.itemsCount <= availableWidgets ? 0 :
        c.itemsCount - availableWidgets;
      for (size_t n = 0; n < newWidgets; ++n) {
        c.provider.addWidget(w);
      }

      foreach (i, uw; w.getChildren()) {
        const bool vis = (i < c.itemsCount);
        if (uw.visible != vis) {
          uw.visible = vis;
          uw.update(WidgetUpdateScope.layout);
        }
      }
      w.update(WidgetUpdateScope.layout);
    }

    if (shouldUpdateWidgets) {
      const size_t updateCount = c.itemsCount < w.getChildren().length
        ? c.itemsCount
        : w.getChildren().length;
      for (size_t i = 0; i < updateCount; ++i) {
        c.provider.updateWidgetAt(w.getChildren()[i], i);
      }
      c.modelChanged = false;
    }
    return layoutChanged;
  }
}

version (unittest) {
private:
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.visible : VisibleWidget;

  final class MockWidgetArrayProvider : WidgetArrayProvider {
    size_t addWidgetCalls;
    size_t updateWidgetCalls;
    size_t[] updatedIndices;
    Widget[] updatedWidgets;
    uint nextId = 1000;

    override void addWidget(Widget parent) {
      ++addWidgetCalls;
      auto w = new Widget(nextId++);
      w.rect = RectF(0, 0, 50, 20);
      if (parent !is null) {
        parent.addChild(w);
      }
    }

    override void updateWidgetAt(Widget w, size_t index) {
      ++updateWidgetCalls;
      updatedIndices ~= index;
      updatedWidgets ~= w;
    }

    void reset() {
      addWidgetCalls = 0;
      updateWidgetCalls = 0;
      updatedIndices = null;
      updatedWidgets = null;
    }
  }
}

unittest {
  auto ds = new DataSystem();
  assert(ds.getPhases() == SystemPhase.preLayout);
  assert(ds.getPriority() == WidgetSystem.defaultPriority);
}

unittest {
  auto ds = new DataSystem();
  WidgetSystemContext ctx;

  // Empty visible widgets should not crash
  ds.preLayout(ctx);

  // Widget without widgetArray component should be ignored
  auto plainWidget = new Widget(1);
  plainWidget.rect = RectF(0, 0, 100, 100);
  ctx.visibleWidgets = [VisibleWidget(plainWidget, RectF(0, 0, 100, 100))];
  ds.preLayout(ctx);
  assert(plainWidget.getChildren().length == 0);

  // Widget with widgetArray but null provider should safely do nothing
  auto arrWidget = new Widget(2);
  arrWidget.rect = RectF(0, 0, 100, 100);
  arrWidget.components.widgetArray = new WidgetArrayComponent();
  arrWidget.components.widgetArray.itemsCount = 3;
  ctx.visibleWidgets = [VisibleWidget(arrWidget, RectF(0, 0, 100, 100))];
  ds.preLayout(ctx);
  assert(arrWidget.getChildren().length == 0);
}

unittest {
  auto ds = new DataSystem();
  auto container = new Widget(1);
  container.rect = RectF(0, 0, 200, 200);
  auto comp = new WidgetArrayComponent();
  auto provider = new MockWidgetArrayProvider();
  comp.provider = provider;
  comp.itemsCount = 3;
  comp.modelChanged = false;
  container.components.widgetArray = comp;

  WidgetSystemContext ctx;
  ctx.visibleWidgets = [VisibleWidget(container, RectF(0, 0, 200, 200))];

  // Initial creation: 3 widgets added and updated
  ds.preLayout(ctx);
  assert(provider.addWidgetCalls == 3);
  assert(container.getChildren().length == 3);
  assert(provider.updateWidgetCalls == 3);
  assert(provider.updatedIndices == [0, 1, 2]);
  assert(provider.updatedWidgets == container.getChildren());
  foreach (child; container.getChildren()) {
    assert(child.visible);
  }
  assert(!comp.modelChanged);

  // Second pass with same itemsCount and no model change: no-op
  provider.reset();
  ds.preLayout(ctx);
  assert(provider.addWidgetCalls == 0);
  assert(provider.updateWidgetCalls == 0);
  assert(container.getChildren().length == 3);

  // Model changed flag triggers update without adding new widgets
  provider.reset();
  comp.modelChanged = true;
  ds.preLayout(ctx);
  assert(provider.addWidgetCalls == 0);
  assert(provider.updateWidgetCalls == 3);
  assert(provider.updatedIndices == [0, 1, 2]);
  assert(provider.updatedWidgets == container.getChildren());
  assert(!comp.modelChanged);
}

unittest {
  auto ds = new DataSystem();
  auto container = new Widget(1);
  container.rect = RectF(0, 0, 200, 200);
  auto comp = new WidgetArrayComponent();
  auto provider = new MockWidgetArrayProvider();
  comp.provider = provider;
  comp.itemsCount = 3;
  container.components.widgetArray = comp;

  WidgetSystemContext ctx;
  ctx.visibleWidgets = [VisibleWidget(container, RectF(0, 0, 200, 200))];

  // Initial populate to 3 items
  ds.preLayout(ctx);
  assert(container.getChildren().length == 3);

  // Grow itemsCount from 3 to 5: allocates 2 additional widgets
  provider.reset();
  comp.itemsCount = 5;
  ds.preLayout(ctx);
  assert(provider.addWidgetCalls == 2);
  assert(container.getChildren().length == 5);
  assert(provider.updateWidgetCalls == 5);
  assert(provider.updatedIndices == [0, 1, 2, 3, 4]);
  foreach (child; container.getChildren()) {
    assert(child.visible);
  }

  // Shrink itemsCount from 5 to 2: pool retains 5, hides excess, updates 2
  provider.reset();
  comp.itemsCount = 2;
  ds.preLayout(ctx);
  assert(provider.addWidgetCalls == 0);
  assert(container.getChildren().length == 5);
  assert(container.getChildren()[0].visible);
  assert(container.getChildren()[1].visible);
  assert(!container.getChildren()[2].visible);
  assert(!container.getChildren()[3].visible);
  assert(!container.getChildren()[4].visible);
  assert(provider.updateWidgetCalls == 2);
  assert(provider.updatedIndices == [0, 1]);

  // Next pass with itemsCount = 2: no repeated update or visibility toggling
  provider.reset();
  ds.preLayout(ctx);
  assert(provider.addWidgetCalls == 0);
  assert(provider.updateWidgetCalls == 0);

  // Grow from 2 to 4: reuse widgets already in pool, no new allocation
  provider.reset();
  comp.itemsCount = 4;
  ds.preLayout(ctx);
  assert(provider.addWidgetCalls == 0);
  assert(container.getChildren().length == 5);
  assert(container.getChildren()[0].visible);
  assert(container.getChildren()[1].visible);
  assert(container.getChildren()[2].visible);
  assert(container.getChildren()[3].visible);
  assert(!container.getChildren()[4].visible);
  assert(provider.updateWidgetCalls == 4);
  assert(provider.updatedIndices == [0, 1, 2, 3]);

  // Shrink to 0: all widgets hidden, 0 updateWidgetAt calls,
  // modelChanged cleared
  provider.reset();
  comp.itemsCount = 0;
  comp.modelChanged = true;
  ds.preLayout(ctx);
  assert(provider.addWidgetCalls == 0);
  assert(container.getChildren().length == 5);
  foreach (child; container.getChildren()) {
    assert(!child.visible);
  }
  assert(provider.updateWidgetCalls == 0);
  assert(!comp.modelChanged);

  // Stable at 0
  provider.reset();
  ds.preLayout(ctx);
  assert(provider.addWidgetCalls == 0);
  assert(provider.updateWidgetCalls == 0);
}

unittest {
  // Test multiple visible widgets processed in single preLayout pass
  auto ds = new DataSystem();
  auto cont1 = new Widget(1);
  cont1.rect = RectF(0, 0, 100, 100);
  auto comp1 = new WidgetArrayComponent();
  auto prov1 = new MockWidgetArrayProvider();
  comp1.provider = prov1;
  comp1.itemsCount = 2;
  cont1.components.widgetArray = comp1;

  auto cont2 = new Widget(2);
  cont2.rect = RectF(100, 0, 100, 100);
  auto comp2 = new WidgetArrayComponent();
  auto prov2 = new MockWidgetArrayProvider();
  comp2.provider = prov2;
  comp2.itemsCount = 1;
  cont2.components.widgetArray = comp2;

  WidgetSystemContext ctx;
  ctx.visibleWidgets = [
    VisibleWidget(cont1, RectF(0, 0, 100, 100)),
    VisibleWidget(cont2, RectF(100, 0, 100, 100)),
  ];

  ds.preLayout(ctx);
  assert(cont1.getChildren().length == 2);
  assert(prov1.addWidgetCalls == 2);
  assert(prov1.updateWidgetCalls == 2);

  assert(cont2.getChildren().length == 1);
  assert(prov2.addWidgetCalls == 1);
  assert(prov2.updateWidgetCalls == 1);
}

unittest {
  // Verifies layoutDirty flags on DataSystem updates and bounds safety when
  // provider.addWidget does not add a child.
  final class NoOpAddProvider : WidgetArrayProvider {
    size_t updateCalls = 0;
    override void addWidget(Widget parent) {}
    override void updateWidgetAt(Widget w, size_t index) {
      updateCalls++;
    }
  }

  auto ds = new DataSystem();
  auto container = new Widget(1);
  container.rect = RectF(0, 0, 100, 100);
  container.setLayoutDirty(false);
  auto comp = new WidgetArrayComponent();
  auto noOpProv = new NoOpAddProvider();
  comp.provider = noOpProv;
  comp.itemsCount = 3;
  container.components.widgetArray = comp;

  WidgetSystemContext ctx;
  ctx.visibleWidgets = [VisibleWidget(container, RectF(0, 0, 100, 100))];
  ds.preLayout(ctx);
  assert(container.getChildren().length == 0);
  assert(noOpProv.updateCalls == 0);
  assert(container.getLayoutDirty());
  assert(ctx.unclippedDirty);
}

// Verifies DataSystem.preLayout prefers ctx.unclippedWidgets (zero-sized
// containers) and flags ctx.unclippedDirty only when child count/visibility
// changes.
unittest {
  auto ds = new DataSystem();
  auto container = new Widget(1);
  container.rect = RectF(0, 0, 0, 0);
  auto comp = new WidgetArrayComponent();
  auto prov = new MockWidgetArrayProvider();
  comp.provider = prov;
  comp.itemsCount = 2;
  container.components.widgetArray = comp;

  WidgetSystemContext ctx;
  ctx.unclippedWidgets = [VisibleWidget(container, RectF(0, 0, 0, 0))];
  ds.preLayout(ctx);
  assert(container.getChildren().length == 2);
  assert(ctx.unclippedDirty);

  ctx.unclippedDirty = false;
  ds.preLayout(ctx);
  assert(!ctx.unclippedDirty);
}

