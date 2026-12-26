module yguilib.controls.internal.control_events;

import yguilib.controls.checkbox_view : CheckboxEvents;
import yguilib.controls.combobox : ComboBoxEvents;
import yguilib.controls.dialog : DialogEvents;
import yguilib.controls.file_dialog : FileDialogEvents;
import yguilib.controls.message_box : MessageBoxEvents;
import yguilib.controls.popup_menu : PopupMenuEvents;
import yguilib.controls.resize_grip : ResizeGripEvents;
import yguilib.controls.scrollable_textbox : ScrollableTextBoxEvents;
import yguilib.controls.scrollbars : ScrollbarEvents;
import yguilib.controls.tabcontrol : TabControlEvents;
import yguilib.controls.text_input : TextInputEvents;
import yguilib.controls.ui_layers : UiLayerEvents;
import yguilib.controls.virtlist : VirtListEvents;
import yguilib.events.event_id : EventId, EventRegistry;

package(yguilib):

/**
 * Registers the event sets of yguilib control modules that have no widget
 * system of their own (`EventRegistry.registerSet`, prefix
 * `"yguilib.<group>"`). Called once by `UiSystemImpl`'s constructor right
 * after the widget systems are registered (those register their own sets in
 * their constructors). Main-thread only.
 */
void registerControlEvents(EventRegistry registry) {
  assert(registry !is null);
  registry.registerSet!CheckboxEvents("yguilib.checkbox");
  registry.registerSet!ComboBoxEvents("yguilib.combobox");
  registry.registerSet!DialogEvents("yguilib.dialog");
  registry.registerSet!FileDialogEvents("yguilib.filedialog");
  registry.registerSet!MessageBoxEvents("yguilib.messagebox");
  registry.registerSet!PopupMenuEvents("yguilib.popupmenu");
  registry.registerSet!ResizeGripEvents("yguilib.resizegrip");
  registry.registerSet!ScrollableTextBoxEvents("yguilib.scrollabletextbox");
  registry.registerSet!ScrollbarEvents("yguilib.scrollbar");
  registry.registerSet!TabControlEvents("yguilib.tabcontrol");
  registry.registerSet!TextInputEvents("yguilib.textinput");
  registry.registerSet!UiLayerEvents("yguilib.uilayer");
  registry.registerSet!VirtListEvents("yguilib.virtlist");
}

// A fresh registry has every control set registered under its prefix.
unittest {
  auto registry = new EventRegistry();
  registerControlEvents(registry);
  assert(registry.hasSet!CheckboxEvents());
  assert(registry.hasSet!DialogEvents());
  assert(registry.hasSet!FileDialogEvents());
  assert(registry.hasSet!MessageBoxEvents());
  assert(registry.hasSet!PopupMenuEvents());
  assert(registry.hasSet!ResizeGripEvents());
  assert(registry.hasSet!ScrollableTextBoxEvents());
  assert(registry.hasSet!ScrollbarEvents());
  assert(registry.hasSet!TabControlEvents());
  assert(registry.hasSet!TextInputEvents());
  assert(registry.hasSet!UiLayerEvents());
  assert(registry.hasSet!VirtListEvents());

  const sb = registry.set!ScrollbarEvents();
  assert(registry.name(sb.inc) == "yguilib.scrollbar.inc");
  assert(registry.find("yguilib.scrollbar.inc") == sb.inc);
}

// A fresh UiSystem has every yguilib event set; two UiSystems are
// independent registries.
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.dialog_layer_comp : DialogLayerEvents;
  import yguilib.widgets.text_edit_comp : TextEditEvents;

  auto one = new UiSystemImpl(null);
  auto two = new UiSystemImpl(null);
  foreach (ui; [one, two]) {
    auto reg = ui.getEvents();
    assert(reg.hasSet!DialogEvents() && reg.hasSet!PopupMenuEvents());
    assert(reg.hasSet!ScrollableTextBoxEvents());
    assert(reg.hasSet!ScrollbarEvents() && reg.hasSet!TabControlEvents());
    assert(reg.hasSet!TextInputEvents() && reg.hasSet!UiLayerEvents());
    assert(reg.hasSet!VirtListEvents());
    assert(reg.hasSet!DialogLayerEvents() && reg.hasSet!TextEditEvents());
  }
  const extra = one.getEvents().register("only.one");
  assert(two.getEvents().find("only.one").isNull);
  assert(!two.getEvents().isRegistered(EventId(extra.index + 1000)));
}

// A builder given an unregistered id asserts.
unittest {
  import core.exception : AssertError;
  import yguilib.events.event_id : EventId;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.builder : WidgetBuilder;

  auto ui = new UiSystemImpl(null);
  bool threw = false;
  try {
    WidgetBuilder.make(ui)
      .rect(RectF(0, 0, 10, 10))
      .onMouseDown(EventId(99_999));
  } catch (AssertError) {
    threw = true;
  }
  assert(threw, "unregistered id must assert");
}
