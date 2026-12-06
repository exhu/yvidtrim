module yguilib.controls.control_events;

import yguilib.controls.dialog : registerDialogEvents;
import yguilib.controls.popup_menu : registerPopupMenuEvents;
import yguilib.controls.scrollable_textbox : registerScrollableTextBoxEvents;
import yguilib.controls.scrollbars : registerScrollbarEvents;
import yguilib.controls.tabcontrol : registerTabControlEvents;
import yguilib.controls.text_input : registerTextInputEvents;
import yguilib.controls.ui_layers : registerUiLayerEvents;
import yguilib.controls.virtlist : registerVirtListEvents;
import yguilib.events.event_id : EventId, EventRegistry;

/**
 * Registers the event sets of yguilib control modules that have no widget
 * system of their own (`EventRegistry.registerSet`, prefix
 * `"yguilib.<group>"`), plus the temporary aliases of their old string
 * constants. Called once by `UiSystemImpl`'s constructor right after the
 * widget systems are registered (those register their own sets in their
 * constructors). Main-thread only.
 */
void registerControlEvents(EventRegistry registry) {
  assert(registry !is null);
  registerDialogEvents(registry);
  registerPopupMenuEvents(registry);
  registerScrollableTextBoxEvents(registry);
  registerScrollbarEvents(registry);
  registerTabControlEvents(registry);
  registerTextInputEvents(registry);
  registerUiLayerEvents(registry);
  registerVirtListEvents(registry);
}

// A fresh registry has every control set and the old names as aliases.
unittest {
  import yguilib.controls.dialog : DialogEvents;
  import yguilib.controls.popup_menu : PopupMenuEvents;
  import yguilib.controls.scrollable_textbox : ScrollableTextBoxEvents;
  import yguilib.controls.scrollbars : ScrollbarEvents, scrollbarIncEvent;
  import yguilib.controls.tabcontrol : TabControlEvents;
  import yguilib.controls.text_input : TextInputEvents;
  import yguilib.controls.ui_layers : UiLayerEvents;
  import yguilib.controls.virtlist : VirtListEvents;

  auto registry = new EventRegistry();
  registerControlEvents(registry);
  assert(registry.hasSet!DialogEvents());
  assert(registry.hasSet!PopupMenuEvents());
  assert(registry.hasSet!ScrollableTextBoxEvents());
  assert(registry.hasSet!ScrollbarEvents());
  assert(registry.hasSet!TabControlEvents());
  assert(registry.hasSet!TextInputEvents());
  assert(registry.hasSet!UiLayerEvents());
  assert(registry.hasSet!VirtListEvents());

  const sb = registry.set!ScrollbarEvents();
  assert(registry.name(sb.inc) == scrollbarIncEvent);
  assert(registry.find(scrollbarIncEvent) == sb.inc);
  assert(registry.find("yguilib.scrollbar.inc") == sb.inc);
}

// A fresh UiSystem has every yguilib event set; two UiSystems are
// independent registries.
unittest {
  import yguilib.controls.dialog : DialogEvents;
  import yguilib.controls.popup_menu : PopupMenuEvents;
  import yguilib.controls.scrollable_textbox : ScrollableTextBoxEvents;
  import yguilib.controls.scrollbars : ScrollbarEvents;
  import yguilib.controls.tabcontrol : TabControlEvents;
  import yguilib.controls.text_input : TextInputEvents;
  import yguilib.controls.ui_layers : UiLayerEvents;
  import yguilib.controls.virtlist : VirtListEvents;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widget.dialog_layer_comp : DialogLayerEvents;
  import yguilib.widget.text_edit_comp : TextEditEvents;

  auto one = new UiSystemImpl(null);
  auto two = new UiSystemImpl(null);
  foreach (ui; [one, two]) {
    auto reg = ui.events();
    assert(reg.hasSet!DialogEvents() && reg.hasSet!PopupMenuEvents());
    assert(reg.hasSet!ScrollableTextBoxEvents());
    assert(reg.hasSet!ScrollbarEvents() && reg.hasSet!TabControlEvents());
    assert(reg.hasSet!TextInputEvents() && reg.hasSet!UiLayerEvents());
    assert(reg.hasSet!VirtListEvents());
    assert(reg.hasSet!DialogLayerEvents() && reg.hasSet!TextEditEvents());
  }
  const extra = one.events().register("only.one");
  assert(two.events().find("only.one").isNull);
  assert(!two.events().isRegistered(EventId(extra.index + 1000)));
}

// A builder given an unregistered id asserts.
unittest {
  import core.exception : AssertError;
  import yguilib.events.event_id : EventId;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.render.render_types : RectF;
  import yguilib.widget.builder : WidgetBuilder;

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
