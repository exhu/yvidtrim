/**
 * dialog_layer_system.d - Built-in `WidgetSystem` dropping released dialogs
 * from the dialog layer stack (`DialogLayerComponent`), plus the shared
 * visibility sync used by `yguilib.controls.dialog`.
 */
module yguilib.widget.internal.dialog_layer_system;

import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.dialog_layer_comp : DialogLayerComponent;
import yguilib.widget.system : WidgetSystem;

package(yguilib):

/**
 * Makes only the top stacked dialog of `layer` visible and shows `layer`
 * while the stack is non-empty (hides it when empty). Visibility changes
 * call `update(WidgetUpdateScope.layout)`.
 */
void syncDialogLayer(Widget layer, DialogLayerComponent comp) {
  assert(layer !is null, "layer must not be null");
  assert(comp !is null, "comp must not be null");
  Widget topDialog = comp.top();
  foreach (dialog; comp.dialogs()) {
    changeVisibility(dialog, dialog is topDialog);
  }
  changeVisibility(layer, topDialog !is null);
}

/// Sets `w.visible` (`w` non-null) and requests a layout update when it
/// changes; released widgets are left untouched.
void changeVisibility(Widget w, bool newVisible) {
  assert(w !is null, "w must not be null");
  if (w.released || w.visible == newVisible) {
    return;
  }
  w.visible = newVisible;
  w.update(WidgetUpdateScope.layout);
}

/// Drops a released dialog from its parent layer's dialog stack and shows
/// the new top dialog (or hides the layer when the stack becomes empty).
final class DialogLayerSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override void onWidgetReleased(Widget w) {
    // Called before `w` is detached, so its parent is still the layer.
    Widget layer = w.parent;
    if (layer is null || layer.released) {
      return;
    }
    auto comp = layer.components.dialogLayer;
    if (comp is null || !comp.remove(w)) {
      return;
    }
    syncDialogLayer(layer, comp);
  }
}

////// TESTS /////

// syncDialogLayer shows only the top dialog and the layer while non-empty.
unittest {
  import yguilib.render.render_types : RectF;
  import yguilib.widget.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto layer = fix.makeRootWithRect(RectF(0, 0, 400, 300));
  auto a = fix.makeChildWithRect(layer, RectF(0, 0, 100, 80));
  auto b = fix.makeChildWithRect(layer, RectF(0, 0, 100, 80));
  layer.visible = false;
  auto comp = new DialogLayerComponent();
  layer.components.dialogLayer = comp;

  comp.push(a);
  comp.push(b);
  syncDialogLayer(layer, comp);
  assert(layer.visible && !a.visible && b.visible);

  auto sys = new DialogLayerSystem();
  sys.onWidgetReleased(b);
  assert(!comp.contains(b));
  assert(comp.top() is a);
  assert(layer.visible && a.visible);

  // A widget that is not stacked changes nothing.
  sys.onWidgetReleased(b);
  sys.onWidgetReleased(layer);
  assert(layer.visible && a.visible);

  sys.onWidgetReleased(a);
  assert(comp.top() is null);
  assert(!layer.visible);
}
