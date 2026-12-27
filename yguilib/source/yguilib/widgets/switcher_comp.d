/**
 * switcher_comp.d - Built-in model-driven `SwitcherComponent` and
 * `SwitcherModel` showing at most one direct child `Widget` at a time,
 * driven by `SwitcherSystem`.
 */
module yguilib.widgets.switcher_comp;

import yguilib.model : VersionedModel;
import yguilib.model_store : ModelHandle, ModelReader;
import yguilib.internal.serhelpers : SerIgnore;
import yguilib.widgets.widget : Widget, WidgetComponent;

/**
 * Model driving a `SwitcherComponent`: selects at most one direct child
 * widget by `activeName` (when non-empty) or by `activeIndex` (0..n-1),
 * or selects none when `selectNone` is true or no matching child exists.
 */
final class SwitcherModel : VersionedModel {
  /// Direct child index (0..n-1) used when `selectNone` is false and
  /// `activeName` is null or empty. Out-of-range selects none.
  size_t activeIndex = 0;
  /// Direct child widget name used when `selectNone` is false and non-empty.
  /// Takes precedence over `activeIndex`; no match selects none.
  string activeName = null;
  /// Forces no child to be selected regardless of `activeIndex` and
  /// `activeName` (e.g. when `activeName` is null and index 0 must not be
  /// selected).
  bool selectNone = false;

  /// Selects the child at `index` (call between `edit()` and `commit()`).
  void selectIndex(size_t index) nothrow @safe @nogc {
    activeIndex = index;
    activeName = null;
    selectNone = false;
  }

  /// Selects the child named `name`, or none when `name` is empty
  /// (call between `edit()` and `commit()`).
  void selectName(string name) nothrow @safe @nogc {
    activeName = name;
    selectNone = (name.length == 0);
  }

  /// Selects no child (call between `edit()` and `commit()`).
  void clearSelection() nothrow @safe @nogc {
    activeName = null;
    selectNone = true;
  }
}

/**
 * Built-in component for a container that displays at most one direct child
 * widget at a time according to its tracked `SwitcherModel`. When
 * `hideWhenEmpty` is true, the container itself is hidden while no valid
 * child is selected and shown when one is selected.
 */
final class SwitcherComponent : WidgetComponent {
  /// Handle of the `SwitcherModel` driving this switcher.
  @SerIgnore ModelHandle!SwitcherModel modelHandle;
  /// Reader tracking changes of `modelHandle`.
  @SerIgnore ModelReader!SwitcherModel reader;
  /// When true, hides the container when no valid child is selected and
  /// shows it when one is selected.
  bool hideWhenEmpty = false;
  /// When true, the container's auto size covers its largest
  /// non-anchored child, hidden ones included, so switching children
  /// does not resize it. Hidden children are measured bottom-up only:
  /// text that wraps only at the stretched width counts as one line.
  bool sizeToLargest = false;

  @disable this();

  this(ModelHandle!SwitcherModel handle) {
    modelHandle = handle;
    reader = handle.reader();
  }

  /// Resolves the active direct child of `container` from `modelHandle`,
  /// or returns null when `selectNone` is true or no matching live child
  /// exists.
  inout(Widget) activeChild(inout Widget container) const {
    return activeChildExcluding(container, null);
  }

package(yguilib):
  /// Resolves the active direct child of `container`, ignoring `excluded`
  /// (allowed to be null, used during `onWidgetReleased` before detach).
  inout(Widget) activeChildExcluding(
    inout Widget container,
    const Widget excluded
  ) const {
    assert(container !is null, "container must not be null");
    const auto m = reader.get();
    if (m.selectNone) {
      return null;
    }
    if (m.activeName.length > 0) {
      foreach (child; container.getChildren()) {
        if (child !is excluded && !child.getReleased() &&
            child.name == m.activeName) {
          return child;
        }
      }
      return null;
    }
    if (excluded is null) {
      if (m.activeIndex < container.getChildren().length) {
        auto child = container.getChildren()[m.activeIndex];
        if (!child.getReleased()) {
          return child;
        }
      }
      return null;
    }
    size_t idx = 0;
    foreach (child; container.getChildren()) {
      if (child is excluded) {
        continue;
      }
      if (idx == m.activeIndex) {
        return child.getReleased() ? null : child;
      }
      ++idx;
    }
    return null;
  }
}

////// TESTS /////

// Selection precedence: selectNone > activeName > activeIndex; invalid hides.
unittest {
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto root = fix.makeRootWithRect(RectF(0, 0, 200, 100));
  auto a = fix.makeChildWithRect(root, RectF(0, 0, 100, 50));
  auto b = fix.makeChildWithRect(root, RectF(0, 0, 100, 50));
  a.name = "first";
  b.name = "second";

  auto model = new SwitcherModel();
  auto handle = ModelHandle!SwitcherModel(model);
  auto comp = new SwitcherComponent(handle);

  // Default: activeIndex = 0, activeName = null, selectNone = false -> first.
  assert(comp.activeChild(root) is a);

  // Switch by index.
  auto m = handle.edit();
  m.selectIndex(1);
  handle.commit(m);
  assert(comp.activeChild(root) is b);

  // Out-of-range index selects none.
  m = handle.edit();
  m.selectIndex(5);
  handle.commit(m);
  assert(comp.activeChild(root) is null);

  // Switch by name (takes precedence over activeIndex).
  m = handle.edit();
  m.activeIndex = 0;
  m.activeName = "second";
  m.selectNone = false;
  handle.commit(m);
  assert(comp.activeChild(root) is b);

  // Unknown name selects none (does not fall back to activeIndex = 0).
  m = handle.edit();
  m.activeName = "missing";
  handle.commit(m);
  assert(comp.activeChild(root) is null);

  // selectNone forces none even when activeIndex = 0 and activeName matches.
  m = handle.edit();
  m.activeIndex = 0;
  m.activeName = "first";
  m.selectNone = true;
  handle.commit(m);
  assert(comp.activeChild(root) is null);

  // selectName with empty string sets selectNone so index 0 is not selected.
  m = handle.edit();
  m.selectName("");
  handle.commit(m);
  assert(handle.get().selectNone);
  assert(comp.activeChild(root) is null);

  // selectName with valid name clears selectNone; clearSelection restores it.
  m = handle.edit();
  m.selectName("first");
  handle.commit(m);
  assert(!handle.get().selectNone);
  assert(comp.activeChild(root) is a);

  m = handle.edit();
  m.clearSelection();
  handle.commit(m);
  assert(handle.get().selectNone);
  assert(comp.activeChild(root) is null);
}
