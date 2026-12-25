/**
 * Helpers for views that copy model state into widget fields.
 */
module yguilib.widgets.widget_sync;

import yguilib.widgets.widget : Widget, WidgetUpdateScope;

/**
 * Assigns `value` to `field` and returns true if it differed.
 *
 * It does not mark any widget: call `Widget.update` once after a batch of
 * assignments. Collect the results with `|=`, since `||` skips the later
 * assignments.
 */
bool assignIfChanged(T, V)(ref T field, V value) if (is(V : T)) {
  if (field == value) {
    return false;
  }
  field = value;
  return true;
}

/// Shows `caption` in the text label of `w` and marks the widget when the
/// text differs. Does nothing if `w` is null or has no text label.
void updateCaption(Widget w, string caption) {
  if (w is null || w.components.textLabel is null) {
    return;
  }
  if (assignIfChanged(w.components.textLabel.caption, caption)) {
    w.update(WidgetUpdateScope.content);
  }
}

// Verifies assignIfChanged reports only real changes.
unittest {
  int number = 1;
  assert(!assignIfChanged(number, 1));
  assert(assignIfChanged(number, 2));
  assert(number == 2);

  string text = "a";
  const string next = "b";
  bool changed = assignIfChanged(text, next);
  changed |= assignIfChanged(number, 2);
  assert(changed && text == "b");
}

// Verifies updateCaption marks the widget only when the text changes, and
// ignores null widgets and widgets without a label.
unittest {
  import yguilib.render.render_types : ColorF;
  import yguilib.widgets.drawing_comp : TextLabel;

  updateCaption(null, "x");

  auto w = new Widget(1);
  w.setDirty(false);
  updateCaption(w, "x");
  assert(!w.isTreeDirty());

  w.components.textLabel = new TextLabel("old", ColorF(1, 1, 1, 1));
  updateCaption(w, "old");
  assert(!w.isTreeDirty());

  updateCaption(w, "new");
  assert(w.components.textLabel.caption == "new");
  assert(w.isTreeDirty());
}
