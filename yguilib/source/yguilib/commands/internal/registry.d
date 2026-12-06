module yguilib.commands.internal.registry;

package(yguilib):

import yguilib.commands : chordMatches, chordName, CommandDef, CommandInfo,
  CommandPayload, CommandPhase, CommandRegistry, CommandSource, KeyBinding,
  KeyChord;
import yguilib.events : AppEvent;
import yguilib.events.event_id : EventId, EventRegistry;
import yguilib.events.keyboard : Keycode, modGroupsEqual, Scancode;

/// Sends a queued event; `UiSystem.sendAppEvent` in production.
alias CommandSender = void delegate(AppEvent ev);

/// `CommandRegistry` implementation: a small table scanned linearly.
final class CommandRegistryImpl : CommandRegistry {
  /// `events` and `send` must not be null.
  this(EventRegistry events, CommandSender send) {
    assert(events !is null, "events must not be null");
    assert(send !is null, "send must not be null");
    fEvents = events;
    fSend = send;
  }

  override EventRegistry eventRegistry() {
    return fEvents;
  }

  override void addCommand(EventId id, string label) {
    assert(fEvents.isRegistered(id), "command id is not registered");
    if (auto e = entryOf(id)) {
      e.label = label;
      return;
    }
    fEntries ~= Entry(id, label);
  }

  override void bindKey(in KeyBinding b) {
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

  override const(KeyBinding)[] bindings(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    return e.bindings;
  }

  override const(KeyBinding)* findKeyBinding(
    in AppEvent.KeyData k, bool release
  ) const {
    foreach (ref const e; fEntries) {
      foreach (ref const b; e.bindings) {
        if (b.release == release && chordMatches(b.chord, k)) {
          return &b;
        }
      }
    }
    return null;
  }

  override bool enabled(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    return e.enabled;
  }

  override void enabled(EventId command, bool value) {
    auto e = entryOf(command);
    assert(e !is null, "command is not registered");
    if (e.enabled != value) {
      e.enabled = value;
      ++fEnabledRevision;
    }
  }

  override uint enabledRevision() const {
    return fEnabledRevision;
  }

  override string label(EventId command) const {
    const e = entryOf(command);
    assert(e !is null, "command is not registered");
    return e.label;
  }

  override string shortcutText(EventId command) const {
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

  override void fire(EventId command, in CommandPayload payload) {
    assert(entryOf(command) !is null, "command is not registered");
    CommandDef def;
    def.id = command;
    fSend(def.make(null, payload));
  }

private:
  struct Entry {
    EventId id;
    string label;
    bool enabled = true;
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
  }

  EventRegistry fEvents;
  CommandSender fSend;
  Entry[] fEntries;
  uint fEnabledRevision;
}

version (unittest) {
  import core.exception : AssertError;
  import yguilib.events.keyboard : Keymod;

  private:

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
  auto reg = new CommandRegistryImpl(
    new EventRegistry(), (AppEvent ev) { sent ~= ev; }
  );
  const set = reg.registerSet!TestCommands("test.cmd", testInfos);
  assert(!set.play.id.isNull && set.play.id != set.markIn.id);
  assert(reg.eventRegistry().name(set.play.id) == "test.cmd.play");
  assert(reg.label(set.play.id) == "Play / Pause");
  assert(reg.label(set.markIn.id) == "Mark in");
  assert(reg.enabled(set.play.id));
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
  auto reg = new CommandRegistryImpl(new EventRegistry(), (AppEvent) {});
  const set = reg.registerSet!TestCommands("test.cmd", testInfos);
  reg.enabled(set.play.id, false);
  assert(!reg.enabled(set.play.id) && reg.enabled(set.markIn.id));
  reg.enabled(set.play.id, true);
  assert(reg.enabled(set.play.id));
  // The revision changes only on a real state change.
  const uint rev = reg.enabledRevision();
  reg.enabled(set.play.id, true);
  assert(reg.enabledRevision() == rev);
  reg.enabled(set.play.id, false);
  assert(reg.enabledRevision() != rev);
  reg.enabled(set.play.id, true);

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
  auto reg = new CommandRegistryImpl(new EventRegistry(), (AppEvent) {});
  const set = reg.registerSet!TestCommands("test.cmd", testInfos);
  reg.bindKey(bind(set.play.id, Keycode.k, Scancode.k, 0));
  KeyBinding rel = bind(set.play.id, Keycode.k, Scancode.k, 0);
  rel.release = true;
  reg.bindKey(rel);
  reg.bindKey(bind(set.play.id, Keycode.return_, Scancode.return_, 0));
  reg.bindKey(bind(set.play.id, Keycode.kpEnter, Scancode.kpEnter, 0));
  assert(reg.shortcutText(set.play.id) == "K / Enter");
}
