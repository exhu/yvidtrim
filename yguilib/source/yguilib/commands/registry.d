/**
 * Command registry: named commands, their key bindings, labels and shortcut
 * text. A command is an event id plus data; firing one posts a view event
 * (`CommandDef`) with a `CommandPayload` to the queue, so a controller
 * handles each action in one branch whatever triggered it. Main-thread only.
 */
module yguilib.commands.registry;

import yguilib.commands.context : globalInputContext, mainInputContext;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId, EventRegistry;
import yguilib.events.gamepad : GamepadButton, gamepadButtonName;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, modGroupsEqual,
  Scancode;
import yguilib.events.mouse : MouseButton, MouseChord, mouseChordName;
import yguilib.events.payload : ViewEventDef;
import yguilib.model : VersionedModel;

/// Sends a queued event; `UiSystem.sendAppEvent` in production.
alias CommandSender = void delegate(AppEvent ev);

/// Whether a command fires when its input goes down or comes back up.
enum CommandPhase {
  press,
  release,
}

/// What triggered a command.
enum CommandSource {
  key,
  mouse,
  gamepad,
  button,
  menu,
  api,
}

/// Payload of every command event.
struct CommandPayload {
  CommandPhase phase;
  /// True when the trigger was an auto-repeat of a held key.
  bool repeat;
  CommandSource source;
}

/// A command field of a command set struct (see `CommandRegistry`).
alias CommandDef = ViewEventDef!CommandPayload;

/// Human-readable data of one command in a set.
struct CommandInfo {
  /// Name of the `CommandDef` member of the set this describes.
  string field;
  /// Text for tooltips and help.
  string label;
  /// Whether this command carries a boolean checked state.
  bool checkable;
}

/// Kind of input trigger bound to a command.
enum InputTriggerKind {
  key,
  mouse,
  gamepad,
}

/// Unified trigger for key, mouse button, or gamepad button command bindings.
struct InputTrigger {
  InputTriggerKind kind;
  KeyChord key;
  MouseChord mouse;
  GamepadButton gamepad = GamepadButton.invalid;

  /// Creates a keyboard trigger from `chord`.
  static InputTrigger fromKey(in KeyChord chord) {
    InputTrigger t;
    t.kind = InputTriggerKind.key;
    t.key = chord;
    return t;
  }

  /// Creates a mouse button trigger from `chord`.
  static InputTrigger fromMouse(in MouseChord chord) {
    InputTrigger t;
    t.kind = InputTriggerKind.mouse;
    t.mouse = chord;
    return t;
  }

  /// Creates a gamepad button trigger from `button`.
  static InputTrigger fromGamepad(GamepadButton button) {
    InputTrigger t;
    t.kind = InputTriggerKind.gamepad;
    t.gamepad = button;
    return t;
  }

  /// True when the active trigger payload is valid.
  bool isValid() const nothrow @safe @nogc {
    final switch (kind) {
    case InputTriggerKind.key:
      return key.key != Keycode.unknown || key.scancode != Scancode.unknown;
    case InputTriggerKind.mouse:
      return mouse.button != MouseButton.none;
    case InputTriggerKind.gamepad:
      return cast(int) gamepad >= 0 &&
        cast(int) gamepad < cast(int) GamepadButton.count;
    }
  }

  /// True when `this` and `other` represent the same input trigger.
  bool sameAs(in InputTrigger other) const nothrow @safe @nogc {
    if (kind != other.kind) {
      return false;
    }
    final switch (kind) {
    case InputTriggerKind.key:
      return key.key == other.key.key &&
        key.scancode == other.key.scancode &&
        modGroupsEqual(key.mods, other.key.mods);
    case InputTriggerKind.mouse:
      return mouse.button == other.mouse.button &&
        modGroupsEqual(mouse.mods, other.mouse.mods);
    case InputTriggerKind.gamepad:
      return gamepad == other.gamepad;
    }
  }

  /// Returns the human-readable trigger label (e.g. `"Ctrl+S"`, `"RMB"`,
  /// `"Pad A"`).
  string displayName() const {
    final switch (kind) {
    case InputTriggerKind.key:
      return chordName(key);
    case InputTriggerKind.mouse:
      return mouseChordName(mouse);
    case InputTriggerKind.gamepad:
      return gamepadButtonName(gamepad);
    }
  }
}

/// A key chord bound to a command.
struct KeyBinding {
  KeyChord chord;
  /// The command fired by the chord.
  EventId command;
  /// Also fire on key auto-repeat (the payload has `repeat` set).
  bool repeat;
  /// Fire on key release (phase `release`) instead of key press.
  bool release;
  /// Input context name this binding belongs to; empty defaults to
  /// `mainInputContext`.
  string context;
}

/// A mouse button chord bound to a command.
struct MouseBinding {
  MouseChord chord;
  /// The command fired by the chord.
  EventId command;
  /// Input context name this binding belongs to; empty defaults to
  /// `mainInputContext`.
  string context;
  /// Fire on mouse release (phase `release`) instead of mouse press.
  bool release;
}

/// A gamepad button bound to a command.
struct GamepadBinding {
  GamepadButton button = GamepadButton.invalid;
  /// The command fired by the button.
  EventId command;
  /// Input context name this binding belongs to; empty defaults to
  /// `mainInputContext`.
  string context;
  /// Fire on button release (phase `release`) instead of button press.
  bool release;
}

/// A unified input binding (key, mouse button, or gamepad button).
struct InputBinding {
  InputTrigger trigger;
  /// The command fired by the trigger.
  EventId command;
  /// Input context name this binding belongs to; empty defaults to
  /// `mainInputContext`.
  string context;
  /// Also fire on key auto-repeat (key triggers only).
  bool repeat;
  /// Fire on release (phase `release`) instead of press.
  bool release;
}

/// Converts a `KeyBinding` into an `InputBinding`.
InputBinding inputBindingFromKey(in KeyBinding b) {
  InputBinding ib;
  ib.trigger = InputTrigger.fromKey(b.chord);
  ib.command = b.command;
  ib.context = b.context;
  ib.repeat = b.repeat;
  ib.release = b.release;
  return ib;
}

/// Converts a `MouseBinding` into an `InputBinding`.
InputBinding inputBindingFromMouse(in MouseBinding b) {
  InputBinding ib;
  ib.trigger = InputTrigger.fromMouse(b.chord);
  ib.command = b.command;
  ib.context = b.context;
  ib.release = b.release;
  return ib;
}

/// Converts a `GamepadBinding` into an `InputBinding`.
InputBinding inputBindingFromGamepad(in GamepadBinding b) {
  InputBinding ib;
  ib.trigger = InputTrigger.fromGamepad(b.button);
  ib.command = b.command;
  ib.context = b.context;
  ib.release = b.release;
  return ib;
}

/**
 * Runtime state of the registered commands, owned by `CommandRegistry`
 * (`CommandRegistry.getStateModel()`); observe it with a `ModelTracker`.
 * Setters edit and commit on their own (do not wrap them in `edit()`) and
 * leave the version unchanged when the value is. Main-thread only.
 */
final class CommandStateModel : VersionedModel {
  /// True when `command` is enabled; commands start enabled.
  bool getEnabled(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    return e.enabled;
  }

  /// Enables or disables `command`.
  void setEnabled(EventId command, bool value) {
    auto e = entryOf(command);
    assert(e !is null, "command is not registered");
    if (e.enabled == value) {
      return;
    }
    edit();
    e.enabled = value;
    commit();
  }

  /// True when `command` is checked; commands start unchecked.
  bool getChecked(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    return e.checked;
  }

  /// Sets the checked state of checkable `command`.
  void setChecked(EventId command, bool value) {
    auto e = entryOf(command);
    assert(e !is null, "command is not registered");
    assert(e.checkable, "command is not checkable");
    if (e.checked == value) {
      return;
    }
    edit();
    e.checked = value;
    commit();
  }

package(yguilib):
  /// Adds the state of `command`; keeps enabled/checked when already added.
  void addCommand(EventId command, bool checkable) {
    if (auto e = entryOf(command)) {
      e.checkable = checkable;
      return;
    }
    fEntries ~= Entry(command, true, checkable, false);
  }

private:
  struct Entry {
    EventId id;
    bool enabled = true;
    bool checkable = false;
    bool checked = false;
  }

  inout(Entry)* entryOf(EventId id) inout {
    foreach (ref inout e; fEntries) {
      if (e.id == id) {
        return &e;
      }
    }
    return null;
  }

  Entry[] fEntries;
}

/**
 * Change-notification model for active command bindings, owned by
 * `CommandRegistry` (`CommandRegistry.getBindingsModel()`); observe it with
 * a `ModelTracker!CommandBindingsModel` to react to binding additions,
 * rebinds, unbinds, resets, or imported overrides. Main-thread only.
 */
final class CommandBindingsModel : VersionedModel {
package(yguilib):
  /// Bumps the model version to notify observers of binding changes.
  void notifyChanged() {
    edit();
    commit();
  }
}

/// Outcome of `CommandRegistry.rebindCommand`.
struct RebindResult {
  /// True when active bindings changed.
  bool applied;
  /// Command whose conflicting binding was removed or swapped, or null id.
  EventId displacedCommand;
}

/**
 * Registry of commands and their key bindings, owned by one `UiSystem`
 * (`UiSystem.getCommands()`). A command may have several bindings; the same
 * chord (with the same `release` flag) cannot be bound twice. Runtime state
 * is in `getStateModel()`. A small table scanned linearly.
 */
final class CommandRegistry {
  /// `events` and `send` must not be null; `send` queues an event
  /// (`UiSystem.sendAppEvent` in production).
  this(EventRegistry events, CommandSender send) {
    assert(events !is null, "events must not be null");
    assert(send !is null, "send must not be null");
    fEvents = events;
    fSend = send;
    fState = new CommandStateModel();
    fBindingsModel = new CommandBindingsModel();
  }

  /// Returns the runtime state of the registered commands.
  CommandStateModel getStateModel() {
    return fState;
  }

  /// Returns the versioned model notified when active bindings change.
  CommandBindingsModel getBindingsModel() {
    return fBindingsModel;
  }

  /// Returns the event registry that command ids come from.
  inout(EventRegistry) getEventRegistry() inout {
    return fEvents;
  }

  /// True when `id` is registered as a command in this registry.
  bool isCommandRegistered(EventId id) const {
    return entryOf(id) !is null;
  }

  /// Registers `id` as a command with `label`. Re-registering keeps its
  /// bindings and state and replaces the label. Prefer
  /// `registerSet`.
  void addCommand(EventId id, string label) {
    addCommandWithCheckable(id, label, false);
  }

  /// Registers `id` as a command with `label` and `checkable` attribute.
  /// Re-registering keeps its bindings and state and replaces label/checkable.
  void addCommandWithCheckable(EventId id, string label, bool checkable) {
    assert(fEvents.isRegistered(id), "command id is not registered");
    if (auto e = entryOf(id)) {
      e.label = label;
      e.checkable = checkable;
      fState.addCommand(id, checkable);
      return;
    }
    fEntries ~= Entry(id, label, checkable);
    fState.addCommand(id, checkable);
  }

  /// True when `command` was registered with `checkable == true`.
  bool isCheckable(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    return e.checkable;
  }

  /// Binds `b.trigger` to the registered command `b.command`. Asserts that
  /// the trigger is valid and not already bound with the same `context` and
  /// `release` flag.
  void bindInput(in InputBinding b) {
    auto e = entryOf(b.command);
    assert(e !is null, "bindInput: command is not registered: " ~
      fEvents.name(b.command));
    assert(b.trigger.isValid(), "bindInput: invalid input trigger");
    InputBinding normalized = b;
    normalized.context = normalizeContext(normalized.context);
    foreach (const other; fEntries) {
      foreach (const ob; other.bindings) {
        assert(
          ob.context != normalized.context ||
            ob.release != normalized.release ||
            !ob.trigger.sameAs(normalized.trigger),
          "bindInput: trigger " ~ normalized.trigger.displayName() ~
            " in context " ~ normalized.context ~
            " is already bound to " ~ fEvents.name(ob.command)
        );
      }
    }
    e.defaultBindings ~= normalized;
    e.bindings ~= normalized;
    fBindingsModel.notifyChanged();
  }

  /// Binds `b.chord` to the registered command `b.command`. Asserts that
  /// the chord is not already bound with the same `context` and `release`
  /// flag.
  void bindKey(in KeyBinding b) {
    bindInput(inputBindingFromKey(b));
  }

  /// Binds `b.chord` to the registered command `b.command`. Asserts that
  /// the mouse chord is not already bound with the same `context` and
  /// `release` flag.
  void bindMouse(in MouseBinding b) {
    bindInput(inputBindingFromMouse(b));
  }

  /// Binds `b.button` to the registered command `b.command`. Asserts that
  /// the gamepad button is not already bound with the same `context` and
  /// `release` flag.
  void bindGamepad(in GamepadBinding b) {
    bindInput(inputBindingFromGamepad(b));
  }

  /// Returns the active bindings of `command` in binding order.
  const(InputBinding)[] bindings(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    return e.bindings;
  }

  /// Returns the default bindings of `command` in registration order.
  const(InputBinding)[] defaultBindingsOf(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    return e.defaultBindings;
  }

  /// Returns all registered command ids in registration order.
  EventId[] registeredCommandIds() const {
    EventId[] ids;
    ids.reserve(fEntries.length);
    foreach (ref const e; fEntries) {
      ids ~= e.id;
    }
    return ids;
  }

  /// True when active bindings of `command` differ from its defaults.
  bool hasCustomBindings(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    return !bindingsEqual(e.bindings, e.defaultBindings);
  }

  /**
   * Rebinds `newBinding.command` in `(context, release)` to
   * `newBinding.trigger`. If another command already uses that trigger in
   * the same `(context, release)`, either swaps the displaced command to
   * `newBinding.command`'s previous trigger (when `swapOnConflict` is true
   * and an existing binding exists in that context/release) or removes the
   * conflicting binding from the other command.
   */
  RebindResult rebindCommand(in InputBinding newBinding, bool swapOnConflict) {
    auto target = entryOf(newBinding.command);
    assert(target !is null, "rebindCommand: command is not registered");
    assert(newBinding.trigger.isValid(), "rebindCommand: invalid trigger");
    InputBinding normalized = newBinding;
    normalized.context = normalizeContext(normalized.context);

    const size_t sameIdx = findSameTrigger(
      target.bindings, normalized.trigger, normalized.context,
      normalized.release
    );
    if (sameIdx != size_t.max) {
      if (target.bindings[sameIdx].repeat == normalized.repeat) {
        return RebindResult(false, EventId(0));
      }
      target.bindings[sameIdx].repeat = normalized.repeat;
      fBindingsModel.notifyChanged();
      return RebindResult(true, EventId(0));
    }

    const size_t ownIdx = findInContextPhase(
      target.bindings, normalized.context, normalized.release
    );
    const EventId displaced = resolveRebindConflict(
      normalized, target, ownIdx, swapOnConflict
    );
    if (ownIdx != size_t.max) {
      target.bindings[ownIdx] = normalized;
    } else {
      target.bindings ~= normalized;
    }
    fBindingsModel.notifyChanged();
    return RebindResult(true, displaced);
  }

  /// Replaces all active bindings of `command` in `context`, removing any
  /// conflicting triggers from other commands in `context`.
  void replaceCommandBindingsInContext(
    EventId command, string context, in InputBinding[] newBindings
  ) {
    auto target = entryOf(command);
    assert(
      target !is null,
      "replaceCommandBindingsInContext: command is not registered"
    );
    const string normCtx = normalizeContext(context);
    InputBinding[] sanitized = sanitizeContextBindings(
      command, normCtx, newBindings
    );
    bool changed = false;
    foreach (const ref b; sanitized) {
      if (removeConflictsFromOthers(command, b)) {
        changed = true;
      }
    }
    InputBinding[] rebuilt;
    foreach (const ref b; target.bindings) {
      if (b.context != normCtx) {
        rebuilt ~= b;
      }
    }
    rebuilt ~= sanitized;
    if (!bindingsEqual(target.bindings, rebuilt)) {
      target.bindings = rebuilt;
      changed = true;
    }
    if (changed) {
      fBindingsModel.notifyChanged();
    }
  }

  /// Removes all active bindings of `command` in `context`. Returns true
  /// if any binding was removed.
  bool unbindCommandInContext(EventId command, string context) {
    auto e = entryOf(command);
    assert(e !is null, "unbindCommandInContext: command is not registered");
    const string normCtx = normalizeContext(context);
    InputBinding[] kept;
    foreach (const ref b; e.bindings) {
      if (b.context != normCtx) {
        kept ~= b;
      }
    }
    if (kept.length == e.bindings.length) {
      return false;
    }
    e.bindings = kept;
    fBindingsModel.notifyChanged();
    return true;
  }

  /// Removes any active binding matching `(trigger, context, release)`.
  /// Returns true if a binding was removed.
  bool unbindTriggerInContext(
    in InputTrigger trigger, string context, bool release
  ) {
    const string normCtx = normalizeContext(context);
    bool removed = false;
    foreach (ref e; fEntries) {
      InputBinding[] kept;
      foreach (const ref b; e.bindings) {
        if (b.context == normCtx && b.release == release &&
            b.trigger.sameAs(trigger)) {
          removed = true;
        } else {
          kept ~= b;
        }
      }
      if (kept.length != e.bindings.length) {
        e.bindings = kept;
      }
    }
    if (removed) {
      fBindingsModel.notifyChanged();
    }
    return removed;
  }

  /// Restores `command`'s active bindings from its defaults, removing any
  /// conflicting bindings on other commands.
  void resetCommandBindings(EventId command) {
    auto e = entryOf(command);
    assert(e !is null, "resetCommandBindings: command is not registered");
    if (bindingsEqual(e.bindings, e.defaultBindings)) {
      return;
    }
    foreach (const ref defB; e.defaultBindings) {
      removeConflictsFromOthers(command, defB);
    }
    e.bindings = e.defaultBindings.dup;
    fBindingsModel.notifyChanged();
  }

  /// Restores every command's active bindings from its defaults.
  void resetAllBindings() {
    bool changed = false;
    foreach (ref e; fEntries) {
      if (!bindingsEqual(e.bindings, e.defaultBindings)) {
        e.bindings = e.defaultBindings.dup;
        changed = true;
      }
    }
    if (changed) {
      fBindingsModel.notifyChanged();
    }
  }

  /// Returns the first key binding of the key press or release `k` (matched
  /// with `KeyChord.matches`), or null. Ignores the enabled, repeat and
  /// modal state: the caller applies them.
  const(InputBinding)* findKeyBinding(
    in AppEvent.KeyData k, bool release
  ) const {
    foreach (ref const e; fEntries) {
      foreach (ref const b; e.bindings) {
        if (b.trigger.kind == InputTriggerKind.key &&
            b.release == release && b.trigger.key.matches(k)) {
          return &b;
        }
      }
    }
    return null;
  }

  /// Returns the first key binding of the key press or release `k` whose
  /// `context` appears in `activeContexts`, searching `activeContexts` in
  /// priority order (index 0 first), or null. Ignores enabled and repeat
  /// state: the caller applies them.
  const(InputBinding)* findKeyBindingInContexts(
    in AppEvent.KeyData k,
    bool release,
    in string[] activeContexts
  ) const {
    foreach (const ctx; activeContexts) {
      foreach (ref const e; fEntries) {
        foreach (ref const b; e.bindings) {
          if (b.trigger.kind == InputTriggerKind.key &&
              b.context == ctx && b.release == release &&
              b.trigger.key.matches(k)) {
            return &b;
          }
        }
      }
    }
    return null;
  }

  /// Returns the first mouse binding matching `(button, mods)` whose
  /// `context` appears in `activeContexts`, searching `activeContexts` in
  /// priority order (index 0 first), or null.
  const(InputBinding)* findMouseBindingInContexts(
    ubyte button,
    ushort mods,
    bool release,
    in string[] activeContexts
  ) const {
    foreach (const ctx; activeContexts) {
      foreach (ref const e; fEntries) {
        foreach (ref const b; e.bindings) {
          if (b.trigger.kind == InputTriggerKind.mouse &&
              b.context == ctx && b.release == release &&
              b.trigger.mouse.matches(button, mods)) {
            return &b;
          }
        }
      }
    }
    return null;
  }

  /// Returns the first gamepad binding matching `button` whose `context`
  /// appears in `activeContexts`, searching `activeContexts` in priority
  /// order (index 0 first), or null.
  const(InputBinding)* findGamepadBindingInContexts(
    GamepadButton button,
    bool release,
    in string[] activeContexts
  ) const {
    foreach (const ctx; activeContexts) {
      foreach (ref const e; fEntries) {
        foreach (ref const b; e.bindings) {
          if (b.trigger.kind == InputTriggerKind.gamepad &&
              b.context == ctx && b.release == release &&
              b.trigger.gamepad == button) {
            return &b;
          }
        }
      }
    }
    return null;
  }

  /// Returns the label given at registration.
  string label(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    return e.label;
  }

  /// Returns the trigger names of the bindings of `command` joined with
  /// `" / "` (for example `"Shift+Left / Ctrl+RMB / Pad A"`), each name
  /// once, or an empty string.
  string shortcutText(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    import std.algorithm.searching : canFind;
    import std.array : join;

    string[] names;
    foreach (const b; e.bindings) {
      const name = b.trigger.displayName();
      if (name.length > 0 && !names.canFind(name)) {
        names ~= name;
      }
    }
    return names.join(" / ");
  }

  /// Queues `command` as a view event with `payload` (via
  /// `UiSystem.sendAppEvent`). Does not check `enabled`.
  void fire(EventId command, in CommandPayload payload) {
    assert(entryOf(command) !is null, "command is not registered");
    CommandDef def;
    def.id = command;
    fSend(def.make(null, payload));
  }

  /**
   * Registers every `CommandDef` field of the set struct `S` under
   * `prefix ~ "." ~ fieldName` and gives it the label of the `CommandInfo`
   * whose `field` names it. Asserts that every field has a `CommandInfo`
   * and that every `CommandInfo` names a field.
   */
  final S registerSet(S)(string prefix, in CommandInfo[] infos)
  if (is(S == struct)) {
    import std.traits : FieldNameTuple;

    static foreach (i, fieldName; FieldNameTuple!S) {
      static assert(
        is(typeof(S.tupleof[i]) == CommandDef),
        "command set field must be CommandDef: " ~ S.stringof ~ "." ~
          fieldName
      );
    }
    foreach (const info; infos) {
      bool known = false;
      static foreach (fieldName; FieldNameTuple!S) {
        known = known || info.field == fieldName;
      }
      assert(known, "CommandInfo names no field of " ~ S.stringof ~
        ": " ~ info.field);
    }
    S result = getEventRegistry().registerSet!S(prefix);
    static foreach (i, fieldName; FieldNameTuple!S) {
      {
        const info = commandInfoFromInfos(infos, fieldName, S.stringof);
        addCommandWithCheckable(
          result.tupleof[i].id, info.label, info.checkable
        );
      }
    }
    return result;
  }

package(yguilib):
  /// Replaces all active bindings of `command` across all contexts without
  /// notifying `fBindingsModel` (for batch JSON import).
  void replaceAllCommandBindingsNoNotify(
    EventId command, in InputBinding[] newBindings
  ) {
    auto target = entryOf(command);
    assert(target !is null, "command is not registered");
    InputBinding[] sanitized;
    foreach (const ref raw; newBindings) {
      assert(raw.trigger.isValid(), "invalid input trigger");
      InputBinding b = raw;
      b.command = command;
      b.context = normalizeContext(b.context);
      if (findSameTrigger(sanitized, b.trigger, b.context, b.release) ==
          size_t.max) {
        sanitized ~= b;
      }
    }
    foreach (const ref b; sanitized) {
      removeConflictsFromOthers(command, b);
    }
    target.bindings = sanitized;
  }

private:
  struct Entry {
    EventId id;
    string label;
    bool checkable;
    InputBinding[] defaultBindings;
    InputBinding[] bindings;
  }

  inout(Entry)* entryOf(EventId id) inout {
    foreach (ref inout e; fEntries) {
      if (e.id == id) {
        return &e;
      }
    }
    return null;
  }

  EventId resolveRebindConflict(
    in InputBinding normalized,
    const Entry* target,
    size_t ownIdx,
    bool swapOnConflict
  ) {
    foreach (ref other; fEntries) {
      if (other.id == normalized.command) {
        continue;
      }
      const size_t idx = findSameTrigger(
        other.bindings, normalized.trigger, normalized.context,
        normalized.release
      );
      if (idx == size_t.max) {
        continue;
      }
      if (swapOnConflict && ownIdx != size_t.max) {
        other.bindings[idx].trigger = target.bindings[ownIdx].trigger;
        if (other.bindings[idx].trigger.kind != InputTriggerKind.key) {
          other.bindings[idx].repeat = false;
        }
      } else {
        other.bindings = other.bindings[0 .. idx] ~
          other.bindings[idx + 1 .. $];
      }
      return other.id;
    }
    return EventId(0);
  }

  bool removeConflictsFromOthers(EventId command, in InputBinding b) {
    bool removed = false;
    foreach (ref other; fEntries) {
      if (other.id == command) {
        continue;
      }
      const size_t idx = findSameTrigger(
        other.bindings, b.trigger, b.context, b.release
      );
      if (idx != size_t.max) {
        other.bindings = other.bindings[0 .. idx] ~
          other.bindings[idx + 1 .. $];
        removed = true;
      }
    }
    return removed;
  }

  InputBinding[] sanitizeContextBindings(
    EventId command, string normCtx, in InputBinding[] newBindings
  ) const {
    InputBinding[] sanitized;
    foreach (const ref raw; newBindings) {
      assert(raw.trigger.isValid(), "invalid input trigger");
      InputBinding b = raw;
      b.command = command;
      b.context = normCtx;
      if (findSameTrigger(sanitized, b.trigger, b.context, b.release) ==
          size_t.max) {
        sanitized ~= b;
      }
    }
    return sanitized;
  }

  invariant {
    assert(fEvents !is null);
    assert(fSend !is null);
    assert(fState !is null);
    assert(fBindingsModel !is null);
  }

  EventRegistry fEvents;
  CommandSender fSend;
  CommandStateModel fState;
  CommandBindingsModel fBindingsModel;
  Entry[] fEntries;
}

/// Returns the display name of `c`, for example `"Shift+Left"`, `"?"` or
/// `"Ctrl+S"`. Modifiers come first in the order Ctrl, Alt, Shift, Gui.
string chordName(in KeyChord c) {
  string result;
  if (c.mods & Keymod.ctrl) {
    result ~= "Ctrl+";
  }
  if (c.mods & Keymod.alt) {
    result ~= "Alt+";
  }
  if (c.mods & Keymod.shift) {
    result ~= "Shift+";
  }
  if (c.mods & Keymod.gui) {
    result ~= "Gui+";
  }
  return result ~ keyName(c.key, c.scancode);
}

private:

string normalizeContext(string context) nothrow @safe @nogc {
  return context.length == 0 ? mainInputContext : context;
}

size_t findSameTrigger(
  in InputBinding[] list, in InputTrigger trigger, string context, bool release
) nothrow @safe @nogc {
  foreach (i, ref const b; list) {
    if (b.context == context && b.release == release &&
        b.trigger.sameAs(trigger)) {
      return i;
    }
  }
  return size_t.max;
}

size_t findInContextPhase(
  in InputBinding[] list, string context, bool release
) nothrow @safe @nogc {
  foreach (i, ref const b; list) {
    if (b.context == context && b.release == release) {
      return i;
    }
  }
  return size_t.max;
}

bool inputBindingSame(in InputBinding a, in InputBinding b) nothrow @safe
    @nogc {
  return a.command == b.command &&
    a.context == b.context &&
    a.repeat == b.repeat &&
    a.release == b.release &&
    a.trigger.sameAs(b.trigger);
}

bool bindingsEqual(in InputBinding[] a, in InputBinding[] b) nothrow @safe
    @nogc {
  if (a.length != b.length) {
    return false;
  }
  foreach (i; 0 .. a.length) {
    if (!inputBindingSame(a[i], b[i])) {
      return false;
    }
  }
  return true;
}

CommandInfo commandInfoFromInfos(
  in CommandInfo[] infos, string field, string setName
) {
  foreach (const info; infos) {
    if (info.field == field) {
      return info;
    }
  }
  assert(false, "missing CommandInfo for " ~ setName ~ "." ~ field);
}

struct KeyNameEntry {
  Keycode key;
  string name;
}

struct ScanNameEntry {
  Scancode scancode;
  string name;
}

immutable KeyNameEntry[] keycodeNames = [
  {Keycode.return_, "Enter"}, {Keycode.kpEnter, "Enter"},
  {Keycode.escape, "Esc"}, {Keycode.space, "Space"},
  {Keycode.tab, "Tab"}, {Keycode.backspace, "Backspace"},
  {Keycode.delete_, "Delete"}, {Keycode.insert, "Insert"},
  {Keycode.home, "Home"}, {Keycode.end, "End"},
  {Keycode.pageup, "PageUp"}, {Keycode.pagedown, "PageDown"},
  {Keycode.left, "Left"}, {Keycode.right, "Right"},
  {Keycode.up, "Up"}, {Keycode.down, "Down"},
  {Keycode.question, "?"}, {Keycode.comma, ","},
  {Keycode.period, "."}, {Keycode.slash, "/"},
  {Keycode.leftbracket, "["}, {Keycode.rightbracket, "]"},
  {Keycode.backslash, "\\"}, {Keycode.minus, "-"},
  {Keycode.equals, "="}, {Keycode.plus, "+"},
  {Keycode.semicolon, ";"}, {Keycode.apostrophe, "'"},
  {Keycode.grave, "`"},
];

immutable ScanNameEntry[] scancodeNames = [
  {Scancode.return_, "Enter"}, {Scancode.kpEnter, "Enter"},
  {Scancode.escape, "Esc"}, {Scancode.space, "Space"},
  {Scancode.tab, "Tab"}, {Scancode.backspace, "Backspace"},
  {Scancode.delete_, "Delete"}, {Scancode.insert, "Insert"},
  {Scancode.home, "Home"}, {Scancode.end, "End"},
  {Scancode.pageup, "PageUp"}, {Scancode.pagedown, "PageDown"},
  {Scancode.left, "Left"}, {Scancode.right, "Right"},
  {Scancode.up, "Up"}, {Scancode.down, "Down"},
  {Scancode.comma, ","}, {Scancode.period, "."},
  {Scancode.slash, "/"}, {Scancode.leftbracket, "["},
  {Scancode.rightbracket, "]"}, {Scancode.backslash, "\\"},
  {Scancode.minus, "-"}, {Scancode.equals, "="},
  {Scancode.semicolon, ";"}, {Scancode.apostrophe, "'"},
  {Scancode.grave, "`"},
];

/// Name from the keycode when known, else from the scancode.
string keyName(Keycode key, Scancode sc) {
  import std.conv : to;

  if (key != Keycode.unknown) {
    if (key >= Keycode.a && key <= Keycode.z) {
      return [cast(char) ('A' + (key - Keycode.a))].idup;
    }
    if (key >= Keycode.key0 && key <= Keycode.key9) {
      return [cast(char) ('0' + (key - Keycode.key0))].idup;
    }
    if (key >= Keycode.f1 && key <= Keycode.f12) {
      return "F" ~ (key - Keycode.f1 + 1).to!string;
    }
    foreach (const e; keycodeNames) {
      if (e.key == key) {
        return e.name;
      }
    }
  }
  if (sc >= Scancode.a && sc <= Scancode.z) {
    return [cast(char) ('A' + (sc - Scancode.a))].idup;
  }
  if (sc >= Scancode.key1 && sc <= Scancode.key9) {
    return [cast(char) ('1' + (sc - Scancode.key1))].idup;
  }
  if (sc == Scancode.key0) {
    return "0";
  }
  if (sc >= Scancode.f1 && sc <= Scancode.f12) {
    return "F" ~ (sc - Scancode.f1 + 1).to!string;
  }
  foreach (const e; scancodeNames) {
    if (e.scancode == sc) {
      return e.name;
    }
  }
  return "Key" ~ (key != Keycode.unknown ? cast(uint) key : cast(uint) sc)
    .to!string;
}

unittest {
  assert(chordName(KeyChord(Keycode.space, Scancode.space, 0)) == "Space");
  assert(chordName(KeyChord(Keycode.left, Scancode.left, Keymod.lshift))
    == "Shift+Left");
  assert(chordName(KeyChord(Keycode.question, Scancode.unknown, 0)) == "?");
  assert(chordName(KeyChord(Keycode.unknown, Scancode.slash, Keymod.shift))
    == "Shift+/");
  assert(chordName(KeyChord(
    Keycode.s, Scancode.s, Keymod.ctrl | Keymod.shift | Keymod.alt
  )) == "Ctrl+Alt+Shift+S");
  assert(chordName(KeyChord(Keycode.unknown, Scancode.j, 0)) == "J");
  assert(chordName(KeyChord(Keycode.key5, Scancode.unknown, 0)) == "5");
  assert(chordName(KeyChord(Keycode.f3, Scancode.f3, Keymod.gui))
    == "Gui+F3");
  assert(chordName(KeyChord(Keycode.leftbracket, Scancode.unknown, 0))
    == "[");
  assert(chordName(KeyChord(Keycode.kpEnter, Scancode.kpEnter, 0))
    == "Enter");
}

version (unittest) {
  import core.exception : AssertError;
  import yguilib.model : ModelTracker;

  struct TestCommands {
    CommandDef play;
    CommandDef markIn;
  }

  immutable CommandInfo[] testInfos = [
    CommandInfo("play", "Play / Pause"),
    CommandInfo("markIn", "Mark in"),
  ];

  KeyBinding bind(
    EventId id, Keycode key, Scancode sc, ushort mods
  ) {
    KeyBinding b;
    b.chord = KeyChord(key, sc, mods);
    b.command = id;
    return b;
  }

  bool asserts(void delegate() action) {
    try {
      action();
    } catch (AssertError) {
      return true;
    }
    return false;
  }
}

// registerSet: ids, labels, defaults, missing/unknown info; fire.
unittest {
  AppEvent[] sent;
  auto reg = new CommandRegistry(
    new EventRegistry(), (AppEvent ev) { sent ~= ev; }
  );
  const set = reg.registerSet!TestCommands("test.cmd", testInfos);
  assert(!set.play.id.isNull && set.play.id != set.markIn.id);
  assert(reg.getEventRegistry().name(set.play.id) == "test.cmd.play");
  assert(reg.label(set.play.id) == "Play / Pause");
  assert(reg.label(set.markIn.id) == "Mark in");
  assert(reg.getStateModel().getEnabled(set.play.id));
  assert(reg.shortcutText(set.play.id) == "");

  assert(asserts({
    cast(void) reg.registerSet!TestCommands(
      "test.cmd2", [CommandInfo("play", "Play")]
    );
  }), "missing CommandInfo must assert");
  assert(asserts({
    cast(void) reg.registerSet!TestCommands(
      "test.cmd3", testInfos ~ CommandInfo("bogus", "x")
    );
  }), "CommandInfo naming no field must assert");

  // fire queues a view event with an api payload; no renaming.
  reg.fire(set.markIn.id, CommandPayload(CommandPhase.press, false,
    CommandSource.api));
  assert(sent.length == 1);
  assert(set.markIn.matches(sent[0]) && !set.play.matches(sent[0]));
  const got = set.markIn.payload(sent[0]);
  assert(got.source == CommandSource.api);
  assert(got.phase == CommandPhase.press && !got.repeat);
}

// enabled round trip, bindings, shortcut text, lookup, duplicates.
unittest {
  auto reg = new CommandRegistry(new EventRegistry(), (AppEvent) {});
  const set = reg.registerSet!TestCommands("test.cmd", testInfos);
  auto state = reg.getStateModel();
  state.setEnabled(set.play.id, false);
  assert(!state.getEnabled(set.play.id) && state.getEnabled(set.markIn.id));
  state.setEnabled(set.play.id, true);
  assert(state.getEnabled(set.play.id));
  // The version changes only on a real state change.
  auto tracker = ModelTracker!CommandStateModel(state);
  assert(tracker.update());
  state.setEnabled(set.play.id, true);
  assert(!tracker.update());
  state.setEnabled(set.play.id, false);
  assert(tracker.update());
  // Re-registering keeps the state.
  reg.addCommand(set.play.id, "Play");
  assert(!state.getEnabled(set.play.id) && !tracker.update());
  state.setEnabled(set.play.id, true);

  reg.bindKey(bind(set.play.id, Keycode.space, Scancode.space, 0));
  reg.bindKey(bind(set.play.id, Keycode.k, Scancode.k, 0));
  reg.bindKey(bind(
    set.markIn.id, Keycode.leftbracket, Scancode.unknown, Keymod.shift
  ));
  reg.bindKey(bind(
    set.markIn.id, Keycode.unknown, Scancode.slash, Keymod.shift
  ));
  assert(reg.bindings(set.play.id).length == 2);
  assert(reg.shortcutText(set.play.id) == "Space / K");
  assert(reg.shortcutText(set.markIn.id) == "Shift+[ / Shift+/");

  const k = AppEvent.KeyData(1, Keycode.k, Scancode.k, 0, false);
  const found = reg.findKeyBinding(k, false);
  assert(found !is null && found.command == set.play.id);
  assert(reg.findKeyBinding(k, true) is null);
  const none = AppEvent.KeyData(1, Keycode.z, Scancode.z, 0, false);
  assert(reg.findKeyBinding(none, false) is null);

  // Same chord twice asserts, also across commands; release is separate.
  assert(asserts({
    reg.bindKey(bind(set.markIn.id, Keycode.k, Scancode.k, 0));
  }));
  auto rel = bind(set.play.id, Keycode.k, Scancode.k, 0);
  rel.release = true;
  reg.bindKey(rel);
  assert(reg.findKeyBinding(k, true) !is null);
}

// Shortcut text lists each key name once (release bindings, Enter keys).
unittest {
  auto reg = new CommandRegistry(new EventRegistry(), (AppEvent) {});
  const set = reg.registerSet!TestCommands("test.cmd", testInfos);
  reg.bindKey(bind(set.play.id, Keycode.k, Scancode.k, 0));
  KeyBinding rel = bind(set.play.id, Keycode.k, Scancode.k, 0);
  rel.release = true;
  reg.bindKey(rel);
  reg.bindKey(bind(set.play.id, Keycode.return_, Scancode.return_, 0));
  reg.bindKey(bind(set.play.id, Keycode.kpEnter, Scancode.kpEnter, 0));
  assert(reg.shortcutText(set.play.id) == "K / Enter");
}

// Checkable commands: attribute, getChecked/setChecked, version tracking.
unittest {
  struct ToggleSet {
    CommandDef action;
    CommandDef loop;
  }

  auto reg = new CommandRegistry(new EventRegistry(), (AppEvent) {});
  const set = reg.registerSet!ToggleSet("test.chk", [
    CommandInfo("action", "Run action"),
    CommandInfo("loop", "Loop playback", true),
  ]);
  assert(!reg.isCheckable(set.action.id));
  assert(reg.isCheckable(set.loop.id));

  auto state = reg.getStateModel();
  assert(!state.getChecked(set.action.id));
  assert(!state.getChecked(set.loop.id));

  // Setting checked on a non-checkable command asserts.
  assert(asserts({
    state.setChecked(set.action.id, true);
  }), "setChecked on non-checkable command must assert");

  auto tracker = ModelTracker!CommandStateModel(state);
  assert(tracker.update());
  state.setChecked(set.loop.id, false);
  assert(!tracker.update(), "unchanged checked state must not bump version");
  state.setChecked(set.loop.id, true);
  assert(tracker.update());
  assert(state.getChecked(set.loop.id));

  // Re-registering preserves checked state.
  reg.addCommandWithCheckable(set.loop.id, "Loop", true);
  assert(state.getChecked(set.loop.id));
  assert(!tracker.update());
  state.setChecked(set.loop.id, false);
  assert(tracker.update());
  assert(!state.getChecked(set.loop.id));
}

// Context-scoped bindings: same chord in different contexts, priority order,
// default mainInputContext normalization, and same-context duplicate conflict.
unittest {
  import yguilib.commands.context : capturedInputContext;

  struct CtxCommands {
    CommandDef mainAction;
    CommandDef capturedAction;
    CommandDef globalAction;
  }

  auto reg = new CommandRegistry(new EventRegistry(), (AppEvent) {});
  const set = reg.registerSet!CtxCommands("test.ctx", [
    CommandInfo("mainAction", "Main"),
    CommandInfo("capturedAction", "Captured"),
    CommandInfo("globalAction", "Global"),
  ]);

  // Empty context normalizes to mainInputContext.
  reg.bindKey(bind(set.mainAction.id, Keycode.space, Scancode.space, 0));
  assert(reg.bindings(set.mainAction.id)[0].context == mainInputContext);

  // Same chord in capturedInputContext is allowed.
  auto cap = bind(set.capturedAction.id, Keycode.space, Scancode.space, 0);
  cap.context = capturedInputContext;
  reg.bindKey(cap);

  // Same chord in globalInputContext is allowed.
  auto glob = bind(set.globalAction.id, Keycode.space, Scancode.space, 0);
  glob.context = globalInputContext;
  reg.bindKey(glob);
  assert(reg.bindings(set.globalAction.id)[0].context == globalInputContext);

  // Same chord in the same context asserts.
  assert(asserts({
    auto dup = bind(set.mainAction.id, Keycode.space, Scancode.space, 0);
    dup.context = capturedInputContext;
    reg.bindKey(dup);
  }), "duplicate chord in same context must assert");

  // Priority order in findKeyBindingInContexts.
  const k = AppEvent.KeyData(1, Keycode.space, Scancode.space, 0, false);
  const hitCaptured = reg.findKeyBindingInContexts(
    k, false, [capturedInputContext, mainInputContext, globalInputContext]
  );
  assert(hitCaptured !is null && hitCaptured.command == set.capturedAction.id);

  const hitMain = reg.findKeyBindingInContexts(
    k, false, [mainInputContext, globalInputContext]
  );
  assert(hitMain !is null && hitMain.command == set.mainAction.id);

  const hitGlobal = reg.findKeyBindingInContexts(
    k, false, ["dialog", globalInputContext]
  );
  assert(hitGlobal !is null && hitGlobal.command == set.globalAction.id);

  assert(reg.findKeyBindingInContexts(k, false, ["dialog"]) is null);
  assert(reg.findKeyBindingInContexts(k, true, [mainInputContext]) is null);
}

// InputTrigger factories, validity, equality, and displayName.
unittest {
  const k1 = InputTrigger.fromKey(
    KeyChord(Keycode.s, Scancode.s, Keymod.lctrl)
  );
  const k2 = InputTrigger.fromKey(
    KeyChord(Keycode.s, Scancode.s, Keymod.rctrl | Keymod.caps)
  );
  const kBad = InputTrigger.fromKey(
    KeyChord(Keycode.unknown, Scancode.unknown, 0)
  );
  assert(k1.isValid() && !kBad.isValid());
  assert(k1.sameAs(k2));
  assert(k1.displayName() == "Ctrl+S");

  const m1 = InputTrigger.fromMouse(MouseChord(MouseButton.right, Keymod.lalt));
  const m2 = InputTrigger.fromMouse(
    MouseChord(MouseButton.right, Keymod.ralt | Keymod.num)
  );
  const mBad = InputTrigger.fromMouse(MouseChord(MouseButton.none, 0));
  assert(m1.isValid() && !mBad.isValid());
  assert(m1.sameAs(m2));
  assert(!m1.sameAs(k1));
  assert(m1.displayName() == "Alt+RMB");

  const g1 = InputTrigger.fromGamepad(GamepadButton.south);
  const g2 = InputTrigger.fromGamepad(GamepadButton.east);
  const gBad = InputTrigger.fromGamepad(GamepadButton.invalid);
  const gCount = InputTrigger.fromGamepad(GamepadButton.count);
  assert(g1.isValid() && !gBad.isValid() && !gCount.isValid());
  assert(g1.sameAs(InputTrigger.fromGamepad(GamepadButton.south)));
  assert(!g1.sameAs(g2) && !g1.sameAs(m1));
  assert(g1.displayName() == "Pad A");
}

// Mouse & gamepad bindings: lookup, context scoping, duplicates, shortcutText.
unittest {
  import yguilib.commands.context : capturedInputContext;

  auto reg = new CommandRegistry(new EventRegistry(), (AppEvent) {});
  const set = reg.registerSet!TestCommands("test.mg", testInfos);

  // Key + mouse + gamepad on one command -> mixed shortcutText (deduped).
  reg.bindKey(bind(set.play.id, Keycode.space, Scancode.space, 0));
  reg.bindMouse(MouseBinding(
    MouseChord(MouseButton.right, Keymod.ctrl), set.play.id, "", false
  ));
  reg.bindMouse(MouseBinding(
    MouseChord(MouseButton.right, Keymod.rctrl), set.play.id, "", true
  ));
  reg.bindGamepad(GamepadBinding(GamepadButton.south, set.play.id, "", false));
  reg.bindGamepad(GamepadBinding(GamepadButton.south, set.play.id, "", true));
  assert(reg.bindings(set.play.id).length == 5);
  assert(reg.shortcutText(set.play.id) == "Space / Ctrl+RMB / Pad A");

  // Same mouse/gamepad trigger in a different context is allowed.
  reg.bindMouse(MouseBinding(
    MouseChord(MouseButton.right, Keymod.ctrl),
    set.markIn.id,
    capturedInputContext,
    false
  ));
  reg.bindGamepad(GamepadBinding(
    GamepadButton.south, set.markIn.id, capturedInputContext, false
  ));

  // Duplicate mouse/gamepad trigger in the same context and release asserts.
  assert(asserts({
    reg.bindMouse(MouseBinding(
      MouseChord(MouseButton.right, Keymod.lctrl), set.markIn.id, "", false
    ));
  }), "duplicate mouse trigger in same context must assert");
  assert(asserts({
    reg.bindGamepad(GamepadBinding(
      GamepadButton.south, set.markIn.id, mainInputContext, false
    ));
  }), "duplicate gamepad trigger in same context must assert");

  // Invalid triggers assert.
  assert(asserts({
    reg.bindMouse(MouseBinding(
      MouseChord(MouseButton.none, 0), set.play.id, "", false
    ));
  }));
  assert(asserts({
    reg.bindGamepad(GamepadBinding(
      GamepadButton.invalid, set.play.id, "", false
    ));
  }));

  // Context priority lookup for mouse.
  const mCap = reg.findMouseBindingInContexts(
    cast(ubyte) MouseButton.right,
    Keymod.lctrl,
    false,
    [capturedInputContext, mainInputContext]
  );
  assert(mCap !is null && mCap.command == set.markIn.id);
  const mMain = reg.findMouseBindingInContexts(
    cast(ubyte) MouseButton.right,
    Keymod.rctrl,
    false,
    [mainInputContext]
  );
  assert(mMain !is null && mMain.command == set.play.id);
  assert(reg.findMouseBindingInContexts(
    cast(ubyte) MouseButton.right, 0, false, [mainInputContext]
  ) is null);
  const mRel = reg.findMouseBindingInContexts(
    cast(ubyte) MouseButton.right, Keymod.lctrl, true, [mainInputContext]
  );
  assert(mRel !is null && mRel.command == set.play.id);

  // Context priority lookup for gamepad.
  const gCap = reg.findGamepadBindingInContexts(
    GamepadButton.south, false, [capturedInputContext, mainInputContext]
  );
  assert(gCap !is null && gCap.command == set.markIn.id);
  const gMain = reg.findGamepadBindingInContexts(
    GamepadButton.south, false, [mainInputContext]
  );
  assert(gMain !is null && gMain.command == set.play.id);
  const gRel = reg.findGamepadBindingInContexts(
    GamepadButton.south, true, [mainInputContext]
  );
  assert(gRel !is null && gRel.command == set.play.id);
  assert(reg.findGamepadBindingInContexts(
    GamepadButton.north, false, [mainInputContext]
  ) is null);
}

// Rebinding key/mouse/gamepad, conflict unbind vs swap, ModelTracker bumps.
unittest {
  import yguilib.commands.context : capturedInputContext;

  auto reg = new CommandRegistry(new EventRegistry(), (AppEvent) {});
  const set = reg.registerSet!TestCommands("test.rebind", testInfos);
  auto tracker = ModelTracker!CommandBindingsModel(reg.getBindingsModel());
  assert(tracker.update());

  const ids = reg.registeredCommandIds();
  assert(ids.length == 2 && ids[0] == set.play.id && ids[1] == set.markIn.id);
  assert(reg.isCommandRegistered(set.play.id));
  assert(!reg.isCommandRegistered(EventId(0)));

  // Initial defaults bump bindings model and keep hasCustomBindings false.
  reg.bindKey(bind(set.play.id, Keycode.space, Scancode.space, 0));
  assert(tracker.update());
  reg.bindKey(bind(set.markIn.id, Keycode.i, Scancode.i, 0));
  assert(tracker.update());
  assert(!reg.hasCustomBindings(set.play.id));
  assert(!reg.hasCustomBindings(set.markIn.id));
  assert(reg.defaultBindingsOf(set.play.id).length == 1);

  // Rebind to same key/repeat is a no-op (no version bump).
  const noOp = reg.rebindCommand(
    InputBinding(
      InputTrigger.fromKey(KeyChord(Keycode.space, Scancode.space, 0)),
      set.play.id, "", false, false
    ),
    false
  );
  assert(!noOp.applied && noOp.displacedCommand.isNull);
  assert(!tracker.update());
  assert(!reg.hasCustomBindings(set.play.id));

  // Conflict with swapOnConflict = false removes conflict from other command.
  const displaced = reg.rebindCommand(
    InputBinding(
      InputTrigger.fromKey(KeyChord(Keycode.i, Scancode.i, 0)),
      set.play.id, "", false, false
    ),
    false
  );
  assert(displaced.applied && displaced.displacedCommand == set.markIn.id);
  assert(tracker.update());
  assert(reg.shortcutText(set.play.id) == "I");
  assert(reg.bindings(set.markIn.id).length == 0);
  assert(reg.hasCustomBindings(set.play.id));
  assert(reg.hasCustomBindings(set.markIn.id));

  // Rebind markIn to mouse trigger, then swap play and markIn.
  const mouseRes = reg.rebindCommand(
    InputBinding(
      InputTrigger.fromMouse(MouseChord(MouseButton.right, 0)),
      set.markIn.id, mainInputContext, false, false
    ),
    false
  );
  assert(mouseRes.applied && mouseRes.displacedCommand.isNull);
  assert(tracker.update());

  const swapRes = reg.rebindCommand(
    InputBinding(
      InputTrigger.fromMouse(MouseChord(MouseButton.right, 0)),
      set.play.id, mainInputContext, false, false
    ),
    true
  );
  assert(swapRes.applied && swapRes.displacedCommand == set.markIn.id);
  assert(tracker.update());
  assert(reg.shortcutText(set.play.id) == "RMB");
  assert(reg.shortcutText(set.markIn.id) == "I");

  // Rebind gamepad in a second context preserves main context binding.
  const padRes = reg.rebindCommand(
    InputBinding(
      InputTrigger.fromGamepad(GamepadButton.south),
      set.play.id, capturedInputContext, false, false
    ),
    false
  );
  assert(padRes.applied && padRes.displacedCommand.isNull);
  assert(tracker.update());
  assert(reg.bindings(set.play.id).length == 2);
  assert(reg.shortcutText(set.play.id) == "RMB / Pad A");

  // Default bindings are preserved untouched.
  assert(reg.defaultBindingsOf(set.play.id).length == 1);
  assert(reg.defaultBindingsOf(set.play.id)[0].trigger.displayName() ==
    "Space");
}

// Unbind, replaceCommandBindingsInContext, resetCommandBindings, resetAll.
unittest {
  import yguilib.commands.context : capturedInputContext;

  auto reg = new CommandRegistry(new EventRegistry(), (AppEvent) {});
  const set = reg.registerSet!TestCommands("test.reset", testInfos);
  reg.bindKey(bind(set.play.id, Keycode.space, Scancode.space, 0));
  reg.bindKey(bind(set.markIn.id, Keycode.i, Scancode.i, 0));

  auto tracker = ModelTracker!CommandBindingsModel(reg.getBindingsModel());
  assert(tracker.update());

  // No-op resets do not bump version.
  reg.resetCommandBindings(set.play.id);
  reg.resetAllBindings();
  assert(!tracker.update());

  // unbindTriggerInContext removes matching trigger; second call is no-op.
  const spaceTrig = InputTrigger.fromKey(
    KeyChord(Keycode.space, Scancode.space, 0)
  );
  assert(reg.unbindTriggerInContext(spaceTrig, mainInputContext, false));
  assert(tracker.update());
  assert(reg.bindings(set.play.id).length == 0);
  assert(reg.hasCustomBindings(set.play.id));
  assert(!reg.unbindTriggerInContext(spaceTrig, mainInputContext, false));
  assert(!tracker.update());

  // replaceCommandBindingsInContext resolves conflict and keeps other contexts.
  reg.rebindCommand(
    InputBinding(
      InputTrigger.fromGamepad(GamepadButton.north),
      set.play.id, capturedInputContext, false, false
    ),
    false
  );
  assert(tracker.update());
  reg.replaceCommandBindingsInContext(
    set.play.id,
    mainInputContext,
    [
      InputBinding(
        InputTrigger.fromKey(KeyChord(Keycode.i, Scancode.i, 0)),
        set.play.id, mainInputContext, false, false
      ),
    ]
  );
  assert(tracker.update());
  assert(reg.bindings(set.play.id).length == 2);
  assert(reg.bindings(set.markIn.id).length == 0);

  // unbindCommandInContext removes only that context.
  assert(reg.unbindCommandInContext(set.play.id, capturedInputContext));
  assert(tracker.update());
  assert(reg.bindings(set.play.id).length == 1);
  assert(!reg.unbindCommandInContext(set.play.id, capturedInputContext));
  assert(!tracker.update());

  // resetCommandBindings restores markIn's default I and clears conflict.
  reg.resetCommandBindings(set.markIn.id);
  assert(tracker.update());
  assert(!reg.hasCustomBindings(set.markIn.id));
  assert(reg.shortcutText(set.markIn.id) == "I");
  assert(reg.bindings(set.play.id).length == 0);

  // resetAllBindings restores play's default Space.
  reg.resetAllBindings();
  assert(tracker.update());
  assert(!reg.hasCustomBindings(set.play.id));
  assert(!reg.hasCustomBindings(set.markIn.id));
  assert(reg.shortcutText(set.play.id) == "Space");
  assert(reg.shortcutText(set.markIn.id) == "I");
}
