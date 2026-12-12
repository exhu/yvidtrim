/**
 * Command registry: named commands, their key bindings, labels and shortcut
 * text. A command is an event id plus data; firing one posts a view event
 * (`CommandDef`) with a `CommandPayload` to the queue, so a controller
 * handles each action in one branch whatever triggered it. Main-thread only.
 */
module yguilib.commands.registry;

import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId, EventRegistry;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, modGroupsEqual,
  Scancode;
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

/// A key chord bound to a command.
struct KeyBinding {
  KeyChord chord;
  /// The command fired by the chord.
  EventId command;
  /// Also fire on key auto-repeat (the payload has `repeat` set).
  bool repeat;
  /// Fire on key release (phase `release`) instead of key press.
  bool release;
  /// Still fires while a modal dialog is open.
  bool underModal;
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
  }

  /// Returns the runtime state of the registered commands.
  CommandStateModel getStateModel() {
    return fState;
  }

  /// Returns the event registry that command ids come from.
  EventRegistry getEventRegistry() {
    return fEvents;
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

  /// Binds `b.chord` to the registered command `b.command`. Asserts that
  /// the chord is not already bound with the same `release` flag.
  void bindKey(in KeyBinding b) {
    auto e = entryOf(b.command);
    assert(e !is null, "bindKey: command is not registered: " ~
      fEvents.name(b.command));
    assert(
      b.chord.key != Keycode.unknown ||
        b.chord.scancode != Scancode.unknown,
      "bindKey: chord has neither key nor scancode"
    );
    foreach (const other; fEntries) {
      foreach (const ob; other.bindings) {
        assert(
          ob.release != b.release || !sameChord(ob.chord, b.chord),
          "bindKey: chord " ~ chordName(b.chord) ~ " is already bound to " ~
            fEvents.name(ob.command)
        );
      }
    }
    e.bindings ~= b;
  }

  /// Returns the bindings of `command` in binding order.
  const(KeyBinding)[] bindings(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    return e.bindings;
  }

  /// Returns the first binding of the key press or release `k` (matched
  /// with `KeyChord.matches`), or null. Ignores the enabled, repeat and
  /// modal state: the caller applies them.
  const(KeyBinding)* findKeyBinding(
    in AppEvent.KeyData k, bool release
  ) const {
    foreach (ref const e; fEntries) {
      foreach (ref const b; e.bindings) {
        if (b.release == release && b.chord.matches(k)) {
          return &b;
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

  /// Returns the chord names of the bindings of `command` joined with
  /// `" / "` (for example `"Shift+Left / ?"`), each name once, or an empty
  /// string.
  string shortcutText(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    import std.algorithm.searching : canFind;
    import std.array : join;

    string[] names;
    foreach (const b; e.bindings) {
      const name = chordName(b.chord);
      if (!names.canFind(name)) {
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

private:
  struct Entry {
    EventId id;
    string label;
    bool checkable;
    KeyBinding[] bindings;
  }

  inout(Entry)* entryOf(EventId id) inout {
    foreach (ref inout e; fEntries) {
      if (e.id == id) {
        return &e;
      }
    }
    return null;
  }

  static bool sameChord(in KeyChord a, in KeyChord b) {
    return a.key == b.key && a.scancode == b.scancode &&
      modGroupsEqual(a.mods, b.mods);
  }

  invariant {
    assert(fEvents !is null);
    assert(fSend !is null);
    assert(fState !is null);
  }

  EventRegistry fEvents;
  CommandSender fSend;
  CommandStateModel fState;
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
