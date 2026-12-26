/**
 * register.d - One-call registration of the standard composite control
 * controllers (`TabControl`, `Scrollbars`, `VirtList`, `ScrollableTextBox`,
 * `TextInput`, `ComboBox`, `Checkbox`, message box, file dialog).
 */
module yguilib.controls.register;

import yguilib.controls.checkbox_view : CheckboxWidgetViewController,
  registerCheckbox;
import yguilib.controls.combobox : ComboBoxWidgetViewController,
  registerComboBox;
import yguilib.controls.file_dialog : registerFileDialog;
import yguilib.controls.file_dialog_controller :
  FileDialogWidgetViewController;
import yguilib.controls.message_box : MessageBoxWidgetViewController,
  registerMessageBox;
import yguilib.controls.resize_grip : registerResizeGrip,
  ResizeGripWidgetViewController;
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
  CheckboxWidgetViewController checkbox;
  MessageBoxWidgetViewController messageBox;
  FileDialogWidgetViewController fileDialog;
  ResizeGripWidgetViewController resizeGrip;
}

/**
 * Registers the widget views and controllers of the standard composite
 * controls in `ui` and pushes the controllers in this order:
 * `TabControl`, `Scrollbars`, `VirtList`, `ScrollableTextBox`, `TextInput`,
 * `ComboBox`, `Checkbox`, `MessageBox`, `FileDialog`. Call once at startup.
 * Returns the pushed controllers.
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
  res.checkbox = registerCheckbox(ui);
  ui.pushController(res.checkbox);
  res.messageBox = registerMessageBox(ui);
  ui.pushController(res.messageBox);
  res.fileDialog = registerFileDialog(ui);
  ui.pushController(res.fileDialog);
  res.resizeGrip = registerResizeGrip(ui);
  ui.pushController(res.resizeGrip);
  return res;
}

// Every standard view and controller is registered; the controllers are
// pushed newest last.
unittest {
  import yguilib.controls.checkbox_view : checkboxWidgetViewName;
  import yguilib.controls.combobox : comboBoxWidgetViewName;
  import yguilib.controls.file_dialog : fileDialogWidgetViewName;
  import yguilib.controls.message_box : messageBoxWidgetViewName;
  import yguilib.controls.resize_grip : resizeGripWidgetViewName;
  import yguilib.controls.scrollable_textbox :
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
  assert(c.checkbox !is null && c.messageBox !is null);
  assert(c.fileDialog !is null && c.resizeGrip !is null);
  foreach (name; [
    tabControlWidgetViewName, scrollbarWidgetViewName,
    virtListWidgetViewName, scrollableTextBoxWidgetViewName,
    textInputWidgetViewName, comboBoxWidgetViewName,
    checkboxWidgetViewName, messageBoxWidgetViewName,
    fileDialogWidgetViewName, resizeGripWidgetViewName,
  ]) {
    assert(ui.getWidgetViews().findByName(name) !is null);
  }
  assert(ui.getActiveControllerOrNull() is c.resizeGrip);
}
