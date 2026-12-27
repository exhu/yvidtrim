/**
 * checkbox_model.d - Models of one checkbox: `CheckboxModel` (what a checkbox
 * accepts), `CheckboxStateModel` (owns its values) and `CommandCheckboxModel`
 * (state of a checkable command).
 */
module yguilib.controls.checkbox_model;

import yguilib.commands.registry : CommandRegistry, CommandStateModel;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelVersion, VersionedModel;
import yguilib.model_store : ModelSlotId;

/// Checked and enabled state shown by a checkbox. Registered in
/// `UiSystem.getModels()` as `"yguilib.checkbox"`. Main-thread only.
abstract class CheckboxModel : VersionedModel {
  bool getChecked() const;
  bool getEnabled() const;

  /// Returns the `ModelStore` slot to watch for changes to this checkbox.
  ModelSlotId watchSlotId() const nothrow @safe @nogc {
    return getSlotId();
  }
}

/// A `CheckboxModel` that owns its values; starts unchecked and enabled.
final class CheckboxStateModel : CheckboxModel {
  override bool getChecked() const {
    return fChecked;
  }

  override bool getEnabled() const {
    return fEnabled;
  }

  /// Sets the checked state; the version changes only if the value does.
  void setChecked(bool value) {
    if (fChecked == value) {
      return;
    }
    edit();
    fChecked = value;
    commit();
  }

  /// Sets the enabled state; the version changes only if the value does.
  void setEnabled(bool value) {
    if (fEnabled == value) {
      return;
    }
    edit();
    fEnabled = value;
    commit();
  }

private:
  bool fChecked = false;
  bool fEnabled = true;
}

/**
 * Read-only `CheckboxModel` view of one checkable command: reads the values
 * and the version of `CommandStateModel`, so the version also changes with the
 * state of other commands. Change the state through `CommandStateModel`.
 */
final class CommandCheckboxModel : CheckboxModel {
  @disable this();

  /// `command` must be registered in `registry` and checkable.
  this(CommandRegistry registry, EventId command) {
    assert(registry !is null, "registry must not be null");
    assert(registry.isCheckable(command), "command must be checkable");
    fState = registry.getStateModel();
    fCommand = command;
  }

  invariant {
    assert(fState !is null);
  }

  override bool getChecked() const {
    return fState.getChecked(fCommand);
  }

  override bool getEnabled() const {
    return fState.getEnabled(fCommand);
  }

  override ModelVersion getModelVersion() const {
    return fState.getModelVersion();
  }

  override void edit() {
    assert(false, "read-only: edit CommandStateModel instead");
  }

  override void commit() {
    assert(false, "read-only: edit CommandStateModel instead");
  }

  override ModelSlotId watchSlotId() const nothrow @safe @nogc {
    return fState.getSlotId();
  }

private:
  CommandStateModel fState;
  EventId fCommand;
}

// CheckboxStateModel: the version changes only with a value.
unittest {
  auto m = new CheckboxStateModel();
  assert(!m.getChecked() && m.getEnabled());
  const ModelVersion start = m.getModelVersion();
  m.setChecked(false);
  m.setEnabled(true);
  assert(m.getModelVersion() == start);
  m.setChecked(true);
  assert(m.getChecked() && m.getModelVersion() == start + 1);
  m.setEnabled(false);
  assert(!m.getEnabled() && m.getModelVersion() == start + 2);
}

// CommandCheckboxModel follows its command; both types are accepted where a
// CheckboxModel is declared.
unittest {
  import yguilib.commands.registry : CommandDef, CommandInfo;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.model_store : ModelReader;

  struct Cmds {
    CommandDef first;
    CommandDef second;
  }

  auto ui = new UiSystemImpl(null);
  auto reg = ui.getCommands();
  const cmds = reg.registerSet!Cmds("test.cbmodel", [
    CommandInfo("first", "First", true),
    CommandInfo("second", "Second", true),
  ]);
  auto state = reg.getStateModel();
  auto m = new CommandCheckboxModel(reg, cmds.first.id);
  auto reader = ModelReader!CheckboxModel(m);
  reader.changed();
  assert(!m.getChecked() && m.getEnabled());

  state.setChecked(cmds.first.id, true);
  assert(reader.changed() && m.getChecked());
  state.setEnabled(cmds.first.id, false);
  assert(reader.changed() && !m.getEnabled());
  state.setEnabled(cmds.first.id, false);
  assert(!reader.changed());
  state.setChecked(cmds.second.id, true);
  assert(reader.changed() && m.getChecked() && !m.getEnabled());

  const id = ui.getModels().find("yguilib.checkbox");
  assert(ui.getModels().isInstance(m, id));
  assert(ui.getModels().isInstance(new CheckboxStateModel(), id));
}
