/**
 * register.d - One-call registration of the standard composite control
 * controllers (`TabControl`, `Scrollbars`, `VirtList`, `ScrollableTextBox`,
 * `TextInput`).
 */
module yguilib.controls.register;

import yguilib.controls.combobox : ComboBoxWidgetViewController,
  registerComboBox;
import yguilib.controls.scrollable_textbox :
  ScrollableTextBoxWidgetViewController, registerScrollableTextBox;
import yguilib.controls.scrollbars : ScrollbarWidgetViewController,
  registerScrollbars;
import yguilib.controls.tabcontrol : TabControlWidgetViewController,
  registerTabControl;
import yguilib.controls.text_input : TextInputWidgetViewController,
  registerTextInput;
import yguilib.controls.virtlist : VirtListWidgetViewController,
  registerVirtList;
import yguilib.uisystem : UiSystem;

/// Controllers registered and pushed by `registerStandardControls` (never
/// null).
struct StandardControls {
  TabControlWidgetViewController tabControl;
  ScrollbarWidgetViewController scrollbars;
  VirtListWidgetViewController virtList;
  ScrollableTextBoxWidgetViewController scrollableTextBox;
  TextInputWidgetViewController textInput;
  ComboBoxWidgetViewController comboBox;
}

/**
 * Registers the widget views, controllers and key systems of the standard
 * composite controls in `ui` and pushes the controllers in this order:
 * `TabControl`, `Scrollbars`, `VirtList`, `ScrollableTextBox`, `TextInput`,
 * `ComboBox`. Call once at startup. Returns the pushed controllers.
 */
StandardControls registerStandardControls(UiSystem ui) {
  assert(ui !is null, "ui must not be null");
  StandardControls res;
  res.tabControl = registerTabControl(ui);
  ui.pushController(res.tabControl);
  res.scrollbars = registerScrollbars(ui);
  ui.pushController(res.scrollbars);
  res.virtList = registerVirtList(ui);
  ui.pushController(res.virtList);
  res.scrollableTextBox = registerScrollableTextBox(ui);
  ui.pushController(res.scrollableTextBox);
  res.textInput = registerTextInput(ui);
  ui.pushController(res.textInput);
  res.comboBox = registerComboBox(ui);
  ui.pushController(res.comboBox);
  return res;
}

// Every standard view and controller is registered; the controllers are
// pushed newest last; the scrollable text box key system is registered.
unittest {
  import yguilib.controls.combobox : comboBoxWidgetViewName;
  import yguilib.controls.scrollable_textbox : scrollableTextBoxKeySystem,
    scrollableTextBoxWidgetViewName;
  import yguilib.controls.scrollbars : scrollbarWidgetViewName;
  import yguilib.controls.tabcontrol : tabControlWidgetViewName;
  import yguilib.controls.text_input : textInputWidgetViewName;
  import yguilib.controls.virtlist : virtListWidgetViewName;
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  const StandardControls c = registerStandardControls(ui);
  assert(c.tabControl !is null && c.scrollbars !is null);
  assert(c.virtList !is null && c.scrollableTextBox !is null);
  assert(c.textInput !is null && c.comboBox !is null);
  foreach (name; [
    tabControlWidgetViewName, scrollbarWidgetViewName,
    virtListWidgetViewName, scrollableTextBoxWidgetViewName,
    textInputWidgetViewName, comboBoxWidgetViewName,
  ]) {
    assert(ui.getWidgetViews().findByName(name) !is null);
  }
  assert(ui.getActiveControllerOrNull() is c.comboBox);
  assert(scrollableTextBoxKeySystem(ui) !is null);
}
