/**
 * Finds widget fields that were changed without the matching
 * `Widget.update(scope)` call.
 *
 * Debug builds run it on every event loop step. View tests can use it too:
 *
 * ---
 * auto checker = new UpdateChecker();
 * checker.settle(root);   // as if the tree was just rendered
 * view.update();
 * checker.assertNoneMissed(root);
 * ---
 */
module yguilib.widgets.update_checker;

import std.typecons : Nullable;
import yguilib.widgets.layout_comp : AttachedTo;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;

/// A widget changed without the `Widget.update` call that shows the change.
struct MissedUpdate {
  Widget widget;
  /// Changed field groups that were not marked, e.g. "size, background".
  string groups;
  /// Narrowest scope that covers all of `groups`.
  WidgetUpdateScope neededScope;

  /// Returns the message for a log or an assert.
  string describe() const {
    import std.format : format;

    assert(widget !is null);
    return format!("Widget '%s' (uId %d): changed %s without " ~
      "update(WidgetUpdateScope.%s)")(
      widget.name, widget.uId, groups, neededScope
    );
  }
}

/**
 * Compares hashes of the layout and paint inputs of the visible widgets with
 * those of the last render.
 *
 * Not covered: `Widget.rect` (written by layout), widgets inside a hidden
 * parent (showing it marks them), state that `CustomDraw` delegates read, and
 * state kept by widget systems and models (text edit, press, hover, scroll
 * sizes).
 */
final class UpdateChecker {
  /// Remembers the state of the tree of `root`; call it after a render.
  void takeSnapshot(Widget root) {
    assert(root !is null);
    ++fGeneration;
    fVisited = 0;
    snapshotTree(root);
    if (fEntries.length != fVisited) {
      removeStale();
    }
  }

  /// Clears the dirty flags as a render does, and takes a snapshot.
  void settle(Widget root) {
    assert(root !is null);
    clearFlags(root);
    takeSnapshot(root);
  }

  /// Returns the unmarked changes since the snapshot. Each one is returned
  /// once, so an error does not repeat on every loop step.
  MissedUpdate[] takeMissed(Widget root) {
    assert(root !is null);
    MissedUpdate[] missed;
    checkTree(root, missed);
    return missed;
  }

  /// Asserts that `takeMissed` finds nothing.
  void assertNoneMissed(Widget root) {
    foreach (ref m; takeMissed(root)) {
      assert(false, m.describe());
    }
  }

  /// Drops the state of a released widget.
  void removeWidget(Widget w) {
    assert(w !is null);
    fEntries.remove(w);
  }

private:
  static struct Entry {
    uint generation;
    bool visible;
    size_t[groupCount] hashes;
  }

  void snapshotTree(Widget w) {
    ++fVisited;
    Entry entry;
    entry.generation = fGeneration;
    entry.visible = w.visible;
    if (w.visible) {
      entry.hashes = hashesFromWidget(w);
    }
    fEntries[w] = entry;
    if (w.visible) {
      foreach (child; w.getChildren()) {
        snapshotTree(child);
      }
    }
  }

  void checkTree(Widget w, ref MissedUpdate[] missed) {
    Entry* entry = w in fEntries;
    if (entry !is null && entry.generation == fGeneration) {
      checkWidget(w, *entry, missed);
    }
    if (w.visible) {
      foreach (child; w.getChildren()) {
        checkTree(child, missed);
      }
    }
  }

  static void checkWidget(
    Widget w,
    ref Entry entry,
    ref MissedUpdate[] missed
  ) {
    // The layout runs only if the mark reached the ancestors.
    const bool layoutMarked = w.getLayoutDirty() &&
      (w.getParent() is null || w.getParent().getLayoutDirty());
    if (w.visible != entry.visible) {
      if (!layoutMarked) {
        missed ~= MissedUpdate(w, "visible", WidgetUpdateScope.layout);
        entry.visible = w.visible;
        // The rest was not compared: skip it until the next snapshot.
        entry.generation = 0;
      }
      return;
    }
    if (!w.visible) {
      return;
    }

    const size_t[groupCount] hashes = hashesFromWidget(w);
    MissedUpdate found = MissedUpdate(w, null, WidgetUpdateScope.visuals);
    foreach (i; 0 .. groupCount) {
      if (hashes[i] == entry.hashes[i]) {
        continue;
      }
      const bool isLayout = i < layoutGroupCount;
      if (isLayout ? layoutMarked : w.getDirty()) {
        continue;
      }
      if (isLayout && i != autoSizeTextGroup) {
        found.neededScope = WidgetUpdateScope.layout;
      } else if (i == autoSizeTextGroup &&
          found.neededScope == WidgetUpdateScope.visuals) {
        found.neededScope = WidgetUpdateScope.content;
      }
      found.groups ~= (found.groups.length > 0 ? ", " : "") ~ groupNames[i];
      entry.hashes[i] = hashes[i];
    }
    if (found.groups.length > 0) {
      missed ~= found;
    }
  }

  static void clearFlags(Widget w) {
    if (!w.visible) {
      return;
    }
    w.setDirty(false);
    w.setLayoutDirty(false);
    w.subtreeDirty = false;
    w.subtreeLayoutDirty = false;
    foreach (child; w.getChildren()) {
      clearFlags(child);
    }
  }

  void removeStale() {
    Widget[] stale;
    foreach (w, ref entry; fEntries) {
      if (entry.generation != fGeneration) {
        stale ~= w;
      }
    }
    foreach (w; stale) {
      fEntries.remove(w);
    }
  }

  Entry[Widget] fEntries;
  /// Of the last snapshot; 0 is used for entries to skip.
  uint fGeneration;
  size_t fVisited;
}

private:

// Layout groups come first; the order matches hashesFromWidget.
immutable string[] groupNames = [
  "size", "anchor", "attachId", "attachedTo", "flexContainer",
  "border width", "scroll offset", "clipChildren", "auto-sized text",
  "background", "border", "text", "icon", "video surface", "content offset",
  "clipContents", "inputEnabled", "customDraw",
];
enum size_t groupCount = groupNames.length;
enum size_t layoutGroupCount = 9;
enum size_t autoSizeTextGroup = 8;

size_t[groupCount] hashesFromWidget(Widget w) {
  import yguilib.widgets.internal.layout_content_size :
    borderWidthFromComponent;

  auto c = &w.components;
  size_t[groupCount] h = [
    hashFromComponent(c.size),
    hashFromComponent(c.anchor),
    hashFromComponent(c.attachId),
    attachedToHash(c.attachedTo),
    hashFromComponent(c.flexContainer),
    hashOf(borderWidthFromComponent(c.border)),
    c.scrollableArea is null ? 0 : hashOf(c.scrollableArea.offset),
    hashOf(w.clipChildren),
    // Text of a widget with a fixed size is a paint input only.
    w.hasAutoSizing() ? textContentHash(w) : 0,
    hashFromComponent(c.background),
    hashFromComponent(c.border),
    textPaintHash(w),
    c.icon is null ? 0 : hashOf(c.icon.style, hashOf(c.icon.getIcon())),
    videoSurfaceHash(w),
    hashOf(w.contentOffset),
    hashOf(w.clipContents),
    hashOf(w.inputEnabled),
    c.customDraw is null ? 0 : hashOf(
      cast(size_t) c.customDraw.drawFunc.ptr,
      hashOf(cast(size_t) c.customDraw.drawFunc.funcptr)
    ),
  ];
  return h;
}

/// Hashes all fields of `comp`; 0 if `comp` is null.
size_t hashFromComponent(C)(const C comp) if (is(C == class)) {
  if (comp is null) {
    return 0;
  }
  size_t h = 1;
  foreach (ref field; comp.tupleof) {
    h = hashField(field, h);
  }
  return h;
}

size_t hashField(T)(ref const T field, size_t seed) {
  static if (is(T == Nullable!U, U)) {
    return field.isNull ? hashOf(false, seed)
      : hashOf(field.get, hashOf(true, seed));
  } else {
    return hashOf(field, seed);
  }
}

/// Skips `isResolved`, which the layout writes; 0 if `comp` is null.
size_t attachedToHash(const AttachedTo comp) {
  if (comp is null) {
    return 0;
  }
  size_t h = hashOf(comp.target, 1);
  h = hashOf(comp.pivot, h);
  h = hashOf(comp.targetPoint, h);
  return hashOf(comp.keepInParent, h);
}

size_t textContentHash(Widget w) {
  const label = w.components.textLabel;
  if (label is null) {
    return 0;
  }
  size_t h = hashOf(label.caption, 1);
  h = hashOf(label.font, h);
  h = hashOf(label.fontSize, h);
  h = hashOf(label.multiline, h);
  h = hashOf(label.overflowEllipsis, h);
  foreach (caption; label.sizeCaptions) {
    h = hashOf(caption, h);
  }
  return h;
}

size_t textPaintHash(Widget w) {
  const label = w.components.textLabel;
  if (label is null) {
    return 0;
  }
  return hashOf(label.color, hashOf(label.alignment, textContentHash(w)));
}

size_t videoSurfaceHash(Widget w) {
  const surface = w.components.videoSurface;
  if (surface is null) {
    return 0;
  }
  size_t h = hashOf(surface.getPlacement(), 1);
  h = hashOf(surface.transform, h);
  h = hashOf(surface.letterbox, h);
  return hashOf(surface.tint, h);
}

version (unittest) {
  import yguilib.render.render_types : ColorF, PointF, RectF;
  import yguilib.widgets.drawing_comp : Background;
  import yguilib.widgets.layout_comp : Anchor, AttachId, Dimension, Insets,
    Size, SizingMode;
  import yguilib.widgets.test_fixture : WidgetFixture;

  /// Root with a fixed-size text child and a snapshot of both.
  struct CheckedTree {
    WidgetFixture fix;
    Widget root;
    Widget child;
    UpdateChecker checker;

    static CheckedTree make() {
      CheckedTree t;
      t.fix = new WidgetFixture();
      t.root = t.fix.makeRootWithSize(200, 100);
      t.child = t.fix.makeChildWithSize(t.root, 50, 20);
      t.child.name = "child";
      t.fix.withSize(t.child, 50, 20);
      t.fix.withText(t.child, "a", ColorF(1, 1, 1, 1));
      t.checker = new UpdateChecker();
      t.checker.settle(t.root);
      return t;
    }

    /// Asserts one miss on `child`, and that it is not returned again.
    void expectMissed(string groups, WidgetUpdateScope neededScope) {
      const missed = checker.takeMissed(root);
      assert(missed.length == 1);
      assert(missed[0].widget is child);
      assert(missed[0].groups == groups, missed[0].groups);
      assert(missed[0].neededScope == neededScope);
      assert(checker.takeMissed(root).length == 0);
    }
  }
}

// An unchanged tree and marked changes are fine; `rect` is ignored.
unittest {
  auto t = CheckedTree.make();
  t.checker.assertNoneMissed(t.root);

  t.child.rect.x = 5;
  t.checker.assertNoneMissed(t.root);

  t.child.components.textLabel.caption = "b";
  t.child.update(WidgetUpdateScope.content);
  t.child.components.size.padding = Insets.all(2);
  t.child.update(WidgetUpdateScope.layout);
  t.child.visible = false;
  t.child.update(WidgetUpdateScope.layout);
  t.checker.assertNoneMissed(t.root);
}

// Missing paint marks; the text of a fixed-size widget is a paint input.
unittest {
  auto t = CheckedTree.make();
  t.child.components.textLabel.caption = "b";
  t.expectMissed("text", WidgetUpdateScope.visuals);

  t.child.inputEnabled = false;
  t.child.contentOffset = PointF(0, 1);
  t.expectMissed("content offset, inputEnabled", WidgetUpdateScope.visuals);

  t.child.components.background = new Background(
    ColorF(0, 0, 0, 1), Background.Style.rect, 0
  );
  t.expectMissed("background", WidgetUpdateScope.visuals);
}

// The text of an auto-sized widget needs a layout, so `visuals` is too narrow.
unittest {
  auto t = CheckedTree.make();
  t.child.components.size.width = Dimension(0, SizingMode.auto_);
  t.checker.settle(t.root);

  t.child.components.textLabel.caption = "longer";
  t.child.update(WidgetUpdateScope.visuals);
  t.expectMissed("auto-sized text", WidgetUpdateScope.content);
}

// A layout input marked only as `visuals`, and a new component.
unittest {
  auto t = CheckedTree.make();
  t.child.components.size.padding = Insets.all(4);
  t.child.update(WidgetUpdateScope.visuals);
  t.expectMissed("size", WidgetUpdateScope.layout);

  t.child.components.anchor = new Anchor();
  t.expectMissed("anchor", WidgetUpdateScope.layout);

  import std.typecons : nullable;
  t.child.components.anchor.left = nullable(3.0f);
  t.expectMissed("anchor", WidgetUpdateScope.layout);
}

// Attachment fields are layout inputs, except the one the layout writes.
unittest {
  auto t = CheckedTree.make();
  t.child.components.attachId = new AttachId("a");
  t.expectMissed("attachId", WidgetUpdateScope.layout);
  t.child.components.attachId.name = "b";
  t.expectMissed("attachId", WidgetUpdateScope.layout);

  auto attached = new AttachedTo("target");
  t.child.components.attachedTo = attached;
  t.expectMissed("attachedTo", WidgetUpdateScope.layout);
  attached.isResolved = true;
  t.checker.assertNoneMissed(t.root);
  attached.target = "other";
  t.expectMissed("attachedTo", WidgetUpdateScope.layout);
  attached.pivot = PointF(0, 0);
  t.expectMissed("attachedTo", WidgetUpdateScope.layout);
  attached.targetPoint = PointF(1, 1);
  t.expectMissed("attachedTo", WidgetUpdateScope.layout);
  attached.keepInParent = true;
  t.expectMissed("attachedTo", WidgetUpdateScope.layout);
}

// Visibility: hiding and showing without a mark. The flags of a hidden widget
// stay set, so its own flag alone does not count as a mark.
unittest {
  auto t = CheckedTree.make();
  t.child.visible = false;
  t.expectMissed("visible", WidgetUpdateScope.layout);

  t.child.update(WidgetUpdateScope.layout);
  t.checker.settle(t.root);
  assert(t.child.getLayoutDirty());

  // Changes to a hidden widget do not matter until it is shown.
  t.child.components.textLabel.caption = "b";
  t.checker.assertNoneMissed(t.root);

  t.child.visible = true;
  t.expectMissed("visible", WidgetUpdateScope.layout);
}

// Widgets added after the snapshot are skipped; removed ones are dropped.
unittest {
  auto t = CheckedTree.make();
  auto added = t.fix.makeChildWithSize(t.root, 10, 10);
  added.inputEnabled = false;
  t.checker.assertNoneMissed(t.root);

  t.root.removeChild(t.child);
  t.checker.settle(t.root);
  assert(t.child !in t.checker.fEntries);
  t.checker.removeWidget(added);
  assert(added !in t.checker.fEntries);
}

unittest {
  auto t = CheckedTree.make();
  const m = MissedUpdate(t.child, "size", WidgetUpdateScope.layout);
  import std.algorithm.searching : canFind;
  assert(m.describe().canFind("'child'", "size", "WidgetUpdateScope.layout"));
}

// Theme colors: a changed role, alpha factor or half of a pair is noticed.
unittest {
  import yguilib.theme : ColorRole, ThemeColor;

  auto t = CheckedTree.make();
  const red = ColorF(1, 0, 0, 1);
  const role = ThemeColor.fromRole(ColorRole.accent);
  auto bg = new Background(
    ThemeColor.fromRole(ColorRole.surface), Background.Style.rect, 0
  );
  t.child.components.background = bg;
  t.checker.settle(t.root);
  foreach (color; [
    role, role.withAlphaFactor(0.5f), ThemeColor(red),
    ThemeColor.fromPair(red, ColorF(0, 0, 1, 1)),
    ThemeColor.fromPair(red, ColorF(0, 1, 0, 1)),
    ThemeColor.fromPair(ColorF(0, 0, 1, 1), ColorF(0, 1, 0, 1))
  ]) {
    bg.color = color;
    t.expectMissed("background", WidgetUpdateScope.visuals);
    bg.color = color;
    t.checker.assertNoneMissed(t.root);
  }
  bg.shadow.color = role;
  t.expectMissed("background", WidgetUpdateScope.visuals);
  t.child.components.textLabel.color = role;
  t.expectMissed("text", WidgetUpdateScope.visuals);
}
