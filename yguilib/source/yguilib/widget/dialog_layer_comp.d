/**
 * dialog_layer_comp.d - Built-in dialog stack component of the shared modal
 * dialog layer (registered under this component type, see
 * `UiSystem.dialogLayer()`), kept in sync by `yguilib.controls.dialog` and
 * `DialogLayerSystem`.
 */
module yguilib.widget.dialog_layer_comp;

import yguilib.events.event_id : EventId, EventName;
import yguilib.serhelpers : SerIgnore;
import yguilib.widget : Widget;
import yguilib.widget.component : WidgetComponent;

/**
 * View event sent from the top visible dialog (event widget = the dialog)
 * when Esc (no modifiers) reaches the bubble pass unconsumed while a dialog
 * is shown. Dialogs never close themselves: the dialog's owner decides
 * (close it, or ignore it, e.g. while a task it shows still runs).
 */
struct DialogLayerEvents {
  /// Esc cancel request of the top dialog (see above).
  @EventName("yguilib.dialog.cancel") EventId cancel;
}

/// Temporary old name of `DialogLayerEvents.cancel` (alias registered by
/// `DialogLayerSystem`); removed with the string names.
enum dialogCancelEvent = "dialogCancel";

/**
 * Dialog stack of the shared dialog layer. Every dialog is a child of the
 * layer; only the top (last) stacked dialog is visible, and the layer is
 * visible only while the stack is non-empty. Released dialogs are dropped
 * by `DialogLayerSystem`.
 */
final class DialogLayerComponent : WidgetComponent {
  /// Returns the top (visible) dialog, or null when the stack is empty.
  Widget top() {
    return stack.length > 0 ? stack[$ - 1] : null;
  }

  /// Returns the stacked dialogs, bottom first (the last one is the top).
  /// The slice is a view of the stack: do not keep it across changes.
  inout(Widget)[] dialogs() inout {
    return stack;
  }

  /// Returns true if `dialog` is on the stack.
  bool contains(const Widget dialog) const {
    foreach (d; stack) {
      if (d is dialog) {
        return true;
      }
    }
    return false;
  }

  /// Pushes `dialog` (non-null) on top, moving it there if already stacked.
  void push(Widget dialog) {
    assert(dialog !is null, "dialog must not be null");
    remove(dialog);
    stack ~= dialog;
  }

  /// Removes `dialog` from the stack; returns false if it was not stacked.
  bool remove(const Widget dialog) {
    import std.algorithm.mutation : removeAt = remove;

    foreach (i, d; stack) {
      if (d is dialog) {
        stack = removeAt(stack, i);
        return true;
      }
    }
    return false;
  }

  /// Empties the stack.
  void clear() {
    stack = null;
  }

private:
  @SerIgnore Widget[] stack;
}
