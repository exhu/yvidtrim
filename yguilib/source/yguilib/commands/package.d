/**
 * Command registry: named commands, their key bindings, labels and shortcut
 * text. A command is an event id plus data; firing one posts a view event
 * (`CommandDef`) with a `CommandPayload` to the queue, so a controller
 * handles each action in one branch whatever triggered it. Main-thread only.
 */
module yguilib.commands;

import yguilib.events : AppEvent;
import yguilib.events.event_id : EventId, EventRegistry;
import yguilib.events.keyboard : Keycode, Keymod, modGroupsEqual, Scancode;
import yguilib.events.payload : ViewEventDef;

/// Whether a command fires when its input goes down or comes back up.
enum CommandPhase {
  press,
  release,
}

/// What triggered a command.
enum CommandSource {
  key,
  button,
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
}

/**
 * A key and modifiers. It matches an event when its keycode OR its
 * scancode equals the event's (a zero/unknown member is ignored) and its
 * ctrl/alt/shift/gui groups (either side) equal `mods` exactly; lock keys
 * are ignored.
 */
struct KeyChord {
  /// Layout-dependent key; `Keycode.unknown` to match by scancode only.
  Keycode key;
  /// Layout-independent key; `Scancode.unknown` to match by keycode only.
  Scancode scancode;
  /// `Keymod` bitmask.
  ushort mods;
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
 * Registry of commands and their key bindings, owned by one `UiSystem`
 * (`UiSystem.commands()`). A command may have several bindings; the same
 * chord (with the same `release` flag) cannot be bound twice. Commands are
 * enabled until disabled.
 */
interface CommandRegistry {
  /// Returns the event registry that command ids come from.
  EventRegistry eventRegistry();

  /// Registers `id` as a command with `label`. Re-registering keeps its
  /// bindings and enabled state and replaces the label. Prefer
  /// `registerSet`.
  void addCommand(EventId id, string label);

  /// Binds `b.chord` to the registered command `b.command`. Asserts that
  /// the chord is not already bound with the same `release` flag.
  void bindKey(in KeyBinding b);

  /// Returns the bindings of `command` in binding order.
  const(KeyBinding)[] bindings(EventId command) const;

  /// Returns the first binding of the key press or release `k` (matched
  /// with `chordMatches`), or null. Ignores `enabled`, repeat and modal
  /// state: the caller applies them.
  const(KeyBinding)* findKeyBinding(
    in AppEvent.KeyData k, bool release
  ) const;

  /// True when `command` is enabled.
  bool enabled(EventId command) const;

  /// Enables or disables `command`.
  void enabled(EventId command, bool value);

  /// Counter that changes whenever any command's enabled state changes, so
  /// observers can skip their per-command check while it is unchanged.
  uint enabledRevision() const;

  /// Returns the label given at registration.
  string label(EventId command) const;

  /// Returns the chord names of the bindings of `command` joined with
  /// `" / "` (for example `"Shift+Left / ?"`), each name once, or an empty
  /// string.
  string shortcutText(EventId command) const;

  /// Queues `command` as a view event with `payload` (via
  /// `UiSystem.sendAppEvent`). Does not check `enabled`.
  void fire(EventId command, in CommandPayload payload);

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
    S result = eventRegistry().registerSet!S(prefix);
    static foreach (i, fieldName; FieldNameTuple!S) {
      addCommand(
        result.tupleof[i].id,
        commandLabelFromInfos(infos, fieldName, S.stringof)
      );
    }
    return result;
  }
}

/// True when the key event `k` matches chord `c`: keycode OR scancode
/// equal (a zero member of `c` is ignored), and exactly equal ctrl/alt/
/// shift/gui modifiers.
bool chordMatches(in KeyChord c, in AppEvent.KeyData k) nothrow @safe @nogc {
  const bool keyEq = c.key != Keycode.unknown && c.key == k.key;
  const bool scanEq = c.scancode != Scancode.unknown &&
    c.scancode == k.scancode;
  return (keyEq || scanEq) && modGroupsEqual(c.mods, k.mod);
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

string commandLabelFromInfos(
  in CommandInfo[] infos, string field, string setName
) {
  foreach (const info; infos) {
    if (info.field == field) {
      return info.label;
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
  alias KeyData = AppEvent.KeyData;
  KeyData kd(Keycode key, Scancode sc, ushort mod) {
    return KeyData(1, key, sc, mod, false);
  }

  // Key-only, scancode-only and both.
  const keyOnly = KeyChord(Keycode.k, Scancode.unknown, 0);
  assert(chordMatches(keyOnly, kd(Keycode.k, Scancode.a, 0)));
  assert(!chordMatches(keyOnly, kd(Keycode.j, Scancode.k, 0)));
  const scanOnly = KeyChord(Keycode.unknown, Scancode.k, 0);
  assert(chordMatches(scanOnly, kd(Keycode.j, Scancode.k, 0)));
  // A zero member never matches a zero event member.
  assert(!chordMatches(scanOnly, kd(Keycode.unknown, Scancode.unknown, 0)));
  assert(!chordMatches(keyOnly, kd(Keycode.unknown, Scancode.unknown, 0)));
  const both = KeyChord(Keycode.k, Scancode.k, 0);
  assert(chordMatches(both, kd(Keycode.x, Scancode.k, 0)));
  assert(chordMatches(both, kd(Keycode.k, Scancode.x, 0)));

  // Exact modifiers; sides and lock keys are ignored.
  assert(!chordMatches(keyOnly, kd(Keycode.k, Scancode.k, Keymod.lshift)));
  assert(!chordMatches(keyOnly, kd(Keycode.k, Scancode.k, Keymod.lctrl)));
  assert(chordMatches(keyOnly, kd(
    Keycode.k, Scancode.k, Keymod.num | Keymod.caps
  )));
  const shiftLeft = KeyChord(Keycode.left, Scancode.left, Keymod.shift);
  assert(chordMatches(shiftLeft, kd(Keycode.left, Scancode.left,
    Keymod.rshift)));
  assert(chordMatches(shiftLeft, kd(Keycode.left, Scancode.left,
    Keymod.lshift | Keymod.caps)));
  assert(!chordMatches(shiftLeft, kd(Keycode.left, Scancode.left, 0)));
  assert(!chordMatches(shiftLeft, kd(Keycode.left, Scancode.left,
    Keymod.shift | Keymod.ctrl)));
  const plainLeft = KeyChord(Keycode.left, Scancode.left, 0);
  assert(!chordMatches(plainLeft, kd(Keycode.left, Scancode.left,
    Keymod.lshift)));

  // "?" as a keycode and as Shift+slash on the scancode.
  const questionKey = KeyChord(Keycode.question, Scancode.unknown, 0);
  const questionScan = KeyChord(
    Keycode.unknown, Scancode.slash, Keymod.shift
  );
  const typed = kd(Keycode.question, Scancode.slash, Keymod.lshift);
  assert(chordMatches(questionKey, kd(
    Keycode.question, Scancode.slash, 0
  )));
  assert(!chordMatches(questionKey, typed));
  assert(chordMatches(questionScan, typed));
  assert(!chordMatches(questionScan, kd(Keycode.slash, Scancode.slash, 0)));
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
