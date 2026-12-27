/**
 * dialog_layer_system.d - Built-in `WidgetSystem` dropping released dialogs
 * from the dialog layer stack (`DialogLayerComponent`) and turning Esc into
 * `dialogCancelEvent` from the top dialog, plus the shared visibility sync
 * used by `yguilib.controls.dialog`.
 */
module yguilib.widgets.internal.dialog_layer_system;

import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventRegistry;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.internal.common : isShownModalRoot;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.dialog_layer_comp : DialogLayerComponent,
  DialogLayerEvents;
import yguilib.widgets.internal.switcher_system : selectSwitcherChild;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext;
import yguilib.widgets.widget_view : passViewEvent;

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
  selectSwitcherChild(layer, comp.getTop(), excluded);
}

/// Returns the shared dialog layer, or null when none exists.
alias DialogLayerSource = Widget delegate();

/// Invoked when releasing a dialog empties the dialog stack.
alias DialogEmptyCallback = void delegate();

/**
 * Drops a released dialog from its parent layer's dialog stack and shows
 * the new top dialog (or hides the layer when the stack becomes empty).
 *
 * Bubble pass (after the controllers, so a focused text edit's capture of
 * Esc wins): turns an unconsumed, non-repeat Esc key down without
 * modifiers into a `dialogCancelEvent` view event sent from the top
 * visible dialog (event widget = the dialog) and consumes the key. Dialogs
 * never close themselves: the dialog's owner decides. Esc with no dialog
 * shown is left untouched.
 */
final class DialogLayerSystem : WidgetSystem {
  @disable this();

  /// `layerSource` returns the shared dialog layer, or null when none
  /// exists (e.g. `UiSystem.getDialogLayer`). `onEmpty` is called when
  /// releasing a dialog empties the stack. Registers `DialogLayerEvents` in
  /// `registry`.
  this(
    EventRegistry registry,
    DialogLayerSource layerSource,
    DialogEmptyCallback onEmpty
  ) {
    assert(registry !is null);
    assert(layerSource !is null, "layerSource must not be null");
    assert(onEmpty !is null, "onEmpty must not be null");
    fLayerSource = layerSource;
    fOnEmpty = onEmpty;
    fEvents = registry.registerSet!DialogLayerEvents("yguilib.dialog");
  }

  invariant {
    assert(fLayerSource !is null);
    assert(fOnEmpty !is null);
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.event;
  }

  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    const KeyChord esc = KeyChord(
      Keycode.escape, Scancode.escape, Keymod.none
    );
    if (host is null || !esc.matchesKeyDown(event)) {
      return SystemEventResult(false, false);
    }
    Widget layer = fLayerSource();
    if (!isShownModalRoot(layer)) {
      return SystemEventResult(false, false);
    }
    auto comp = layer.components.dialogLayer;
    Widget dialog = comp is null ? null : comp.getTop();
    if (dialog is null || !dialog.visible) {
      return SystemEventResult(false, false);
    }
    passViewEvent(
      host,
      dialog,
      ViewAppEventBuilder(fEvents.cancel).widget(dialog).build()
    );
    return SystemEventResult(true, false);
  }

  override void onWidgetReleased(Widget w) {
    // Called before `w` is detached, so its parent is still the layer.
    Widget layer = w.getParent();
    if (layer is null || layer.getReleased()) {
      return;
    }
    auto comp = layer.components.dialogLayer;
    if (comp is null || !comp.remove(w)) {
      return;
    }
    syncDialogLayer(layer, comp, w);
    if (comp.getTop() is null) {
      fOnEmpty();
    }
  }

private:
  DialogLayerSource fLayerSource;
  DialogEmptyCallback fOnEmpty;
  DialogLayerEvents fEvents;
}

////// TESTS /////

// syncDialogLayer shows only the top dialog and the layer while non-empty.
unittest {
  import yguilib.model_store : ModelHandle;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.switcher_comp : SwitcherComponent, SwitcherModel;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto layer = fix.makeRootWithRect(RectF(0, 0, 400, 300));
  auto a = fix.makeChildWithRect(layer, RectF(0, 0, 100, 80));
  auto b = fix.makeChildWithRect(layer, RectF(0, 0, 100, 80));
  layer.visible = false;
  auto comp = new DialogLayerComponent();
  layer.components.dialogLayer = comp;
  auto swModel = new SwitcherModel();
  swModel.selectNone = true;
  auto sw = new SwitcherComponent(ModelHandle!SwitcherModel(swModel));
  sw.hideWhenEmpty = true;
  layer.components.switcher = sw;

  comp.push(a);
  comp.push(b);
  syncDialogLayer(layer, comp, null);
  assert(layer.visible && !a.visible && b.visible);

  uint emptyCalls = 0;
  auto sys = new DialogLayerSystem(
    new EventRegistry(),
    delegate Widget() { return layer; },
    () { emptyCalls++; }
  );
  sys.onWidgetReleased(b);
  assert(!comp.contains(b));
  assert(comp.getTop() is a);
  assert(layer.visible && a.visible);
  assert(emptyCalls == 0);

  // A widget that is not stacked changes nothing.
  sys.onWidgetReleased(b);
  sys.onWidgetReleased(layer);
  assert(layer.visible && a.visible);
  assert(emptyCalls == 0);

  sys.onWidgetReleased(a);
  assert(comp.getTop() is null);
  assert(!layer.visible);
  assert(emptyCalls == 1);
}
