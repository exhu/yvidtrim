/**
 * dialog_layer_system.d - Built-in `WidgetSystem` dropping released dialogs
 * from the dialog layer stack (`DialogLayerComponent`), plus the shared
 * visibility sync used by `yguilib.controls.dialog`.
 */
module yguilib.widget.internal.dialog_layer_system;

import yguilib.widget : Widget;
import yguilib.widget.dialog_layer_comp : DialogLayerComponent;
import yguilib.widget.internal.switcher_system : selectSwitcherChild;
import yguilib.widget.system : WidgetSystem;

package(yguilib):

/**
 * Makes only the top stacked dialog of `layer` visible and shows `layer`
 * while the stack is non-empty (hides it when empty) via `layer`'s
 * `SwitcherComponent`. `excluded` (allowed to be null) is ignored when
 * computing a fallback index during `onWidgetReleased`.
 */
void syncDialogLayer(
  Widget layer,
  DialogLayerComponent comp,
  const Widget excluded
) {
  assert(layer !is null, "layer must not be null");
  assert(comp !is null, "comp must not be null");
  selectSwitcherChild(layer, comp.top(), excluded);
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
    syncDialogLayer(layer, comp, w);
  }
}

////// TESTS /////

// syncDialogLayer shows only the top dialog and the layer while non-empty.
unittest {
  import yguilib.model : ModelTracker;
  import yguilib.render.render_types : RectF;
  import yguilib.widget.switcher_comp : SwitcherComponent, SwitcherModel;
  import yguilib.widget.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto layer = fix.makeRootWithRect(RectF(0, 0, 400, 300));
  auto a = fix.makeChildWithRect(layer, RectF(0, 0, 100, 80));
  auto b = fix.makeChildWithRect(layer, RectF(0, 0, 100, 80));
  layer.visible = false;
  auto comp = new DialogLayerComponent();
  layer.components.dialogLayer = comp;
  auto swModel = new SwitcherModel();
  swModel.selectNone = true;
  auto sw = new SwitcherComponent(ModelTracker!SwitcherModel(swModel));
  sw.hideWhenEmpty = true;
  layer.components.switcher = sw;

  comp.push(a);
  comp.push(b);
  syncDialogLayer(layer, comp, null);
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
