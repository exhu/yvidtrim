module yguilib.events.event_id;

import core.thread : Thread, ThreadID;
import yguilib.internal.allochelpers : SmallBuffer;

/// Dense index of a registered event name; `0` is the null id. A plain
/// value, safe to copy to any thread. Not stable across runs: never persist
/// ids, persist names.
struct EventId {
  uint index;

  bool opEquals(const EventId other) const nothrow @safe @nogc pure {
    return index == other.index;
  }

  size_t toHash() const nothrow @safe @nogc pure {
    return index;
  }

  /// True for the null id (not a registered event).
  bool isNull() const nothrow @safe @nogc pure {
    return index == 0;
  }
}

/// The null id: matches no registered event.
enum EventId nullEventId = EventId(0);

/// UDA overriding the registered name of an `EventId` field in an event set
/// (the name is then used as is, without the set prefix).
struct EventName {
  string name;
}

/**
 * Runtime registry of event names, owned by one `UiSystem`
 * (`UiSystem.getEvents()`). Append-only: ids are never removed. Names are
 * never added implicitly; `register` is the only way to create an id (in
 * practice via `registerSet`). All calls must be made on the thread that
 * created the registry (asserted); other threads only carry `EventId`s.
 */
final class EventRegistry {
  this() {
    fMainThreadId = Thread.getThis().id;
    fNames = [null];
  }

  /// Number of registered names (the null id is not counted).
  size_t length() const {
    assertMainThread();
    return fNames.length - 1;
  }

  /// Registers `name` (must not be empty) and returns its id. An already
  /// registered name returns its existing id and logs at trace level.
  EventId register(string name) {
    assertMainThread();
    assert(name.length != 0, "event name must not be empty");
    if (const p = name in fIds) {
      import std.logger : tracef;

      tracef("event name re-registered: %s -> #%s", name, p.index);
      return *p;
    }
    const id = EventId(cast(uint) fNames.length);
    fNames ~= name;
    fIds[name] = id;
    return id;
  }

  /// Returns the id of `name`, or the null id when it is not registered.
  /// Never adds a name.
  EventId find(string name) const {
    assertMainThread();
    if (const p = name in fIds) {
      return *p;
    }
    return nullEventId;
  }

  /// True if `id` was returned by this registry.
  bool isRegistered(EventId id) const {
    assertMainThread();
    return id.index != 0 && id.index < fNames.length;
  }

  /// Returns the registered name of `id`, or `"#<index>"` when unknown
  /// (including the null id).
  string name(EventId id) const {
    assertMainThread();
    if (isRegistered(id)) {
      return fNames[id.index];
    }
    import std.conv : to;

    return "#" ~ id.index.to!string;
  }

  /// Registers every `EventId` or `ViewEventDef!T` field of the event set
  /// `S` under `prefix ~ "." ~ fieldName` (or its `EventName` UDA) and
  /// stores the filled struct for `set!S`. Registering a set again
  /// re-registers its names (trace logs) and replaces the stored copy with
  /// identical ids. In debug builds, `ViewEventDef!T` fields record `T` per
  /// id and assert that any re-registration of the same name agrees on `T`.
  S registerSet(S)(string prefix) if (is(S == struct)) {
    import std.traits : FieldNameTuple, getUDAs;
    import yguilib.events.payload : isViewEventDef;

    assertMainThread();
    assert(prefix.length != 0, "event set prefix must not be empty");
    S result;
    static foreach (i, fieldName; FieldNameTuple!S) {
      {
        alias FieldType = typeof(S.tupleof[i]);
        static assert(
          is(FieldType == EventId) || isViewEventDef!FieldType,
          "event set field must be EventId or ViewEventDef!T: " ~
            S.stringof ~ "." ~ fieldName
        );
        enum udas = getUDAs!(S.tupleof[i], EventName);
        static if (udas.length != 0) {
          const string evName = udas[0].name;
        } else {
          const string evName = prefix ~ "." ~ fieldName;
        }
        const EventId id = register(evName);
        static if (isViewEventDef!FieldType) {
          recordPayloadType!(FieldType.Payload)(id, evName);
          result.tupleof[i].id = id;
        } else {
          result.tupleof[i] = id;
        }
      }
    }
    fSets[S.mangleof] = (cast(ubyte*) &result)[0 .. S.sizeof].dup;
    return result;
  }

  /// Returns the stored copy of a set registered with `registerSet!S`;
  /// asserts that it was. Meant for construction time, not per event.
  S set(S)() const if (is(S == struct)) {
    assertMainThread();
    const p = S.mangleof in fSets;
    assert(p !is null, "event set not registered: " ~ S.stringof);
    S result;
    (cast(ubyte*) &result)[0 .. S.sizeof] = (*p)[];
    return result;
  }

  /// True if `registerSet!S` was called.
  bool hasSet(S)() const if (is(S == struct)) {
    assertMainThread();
    return (S.mangleof in fSets) !is null;
  }

private:
  void recordPayloadType(T)(EventId id, string evName) {
    debug {
      import std.format : format;
      import yguilib.events.payload : payloadTypeTag;

      static if (is(T == void)) {
        enum ulong tag = 0;
      } else {
        enum ulong tag = payloadTypeTag!T();
      }
      enum string typeName = T.stringof;
      if (const existing = id.index in fPayloadTags) {
        assert(
          *existing == tag,
          format(
            "event '%s' payload type mismatch: %s vs %s",
            evName, fPayloadTypeNames[id.index], typeName
          )
        );
      } else {
        fPayloadTags[id.index] = tag;
        fPayloadTypeNames[id.index] = typeName;
      }
    }
  }

  void assertMainThread() const {
    assert(
      Thread.getThis().id == fMainThreadId,
      "EventRegistry used off its creating thread"
    );
  }

  const ThreadID fMainThreadId;
  string[] fNames;
  EventId[string] fIds;
  ubyte[][string] fSets;
  debug ulong[uint] fPayloadTags;
  debug string[uint] fPayloadTypeNames;
}

/// One `from -> to` entry of an `EventIdMap`.
struct EventIdPair {
  EventId from;
  EventId to;
}

/**
 * Small linear map `EventId -> EventId` (typical size 1-6; no AA, no GC on
 * lookup). A null target means "suppress the event".
 */
struct EventIdMap {
  /// Number of entries.
  size_t length() const {
    return pairs.length;
  }

  /// True when there are no entries.
  bool empty() const {
    return pairs.empty;
  }

  /// Maps `from` (not null) to `to` (null = suppress); replaces an
  /// existing entry for `from`.
  void set(EventId from, EventId to) {
    assert(!from.isNull, "EventIdMap key must not be null");
    foreach (ref p; pairs.opSlice()) {
      if (p.from == from) {
        p.to = to;
        return;
      }
    }
    pairs.push(EventIdPair(from, to));
  }

  /// Returns a pointer to the target of `from`, or null when unmapped. The
  /// pointed-to id is null when the event is suppressed. The pointer is
  /// valid until the next `set` or `clear`.
  const(EventId)* lookup(EventId from) const {
    foreach (ref const p; pairs.opSlice()) {
      if (p.from == from) {
        return &p.to;
      }
    }
    return null;
  }

  /// The entries in insertion order.
  const(EventIdPair)[] entries() const {
    return pairs.opSlice();
  }

  /// Copies the entries of `other` into this map (replacing entries with
  /// the same key).
  void append(ref const EventIdMap other) {
    foreach (ref const p; other.pairs.opSlice()) {
      set(p.from, p.to);
    }
  }

  /// Removes all entries.
  void clear() {
    pairs.clear();
  }

private:
  SmallBuffer!(EventIdPair, 6) pairs;
}

version (unittest) {
  import std.logger : Logger, LogLevel, sharedLog;

  final class CaptureLogger : Logger {
    string[] messages;

    this() {
      super(LogLevel.all);
    }

    override void writeLogMsg(ref LogEntry payload) {
      messages ~= payload.msg;
    }
  }

  struct TestEvents {
    EventId play;
    EventId seek;
    @EventName("shared.custom") EventId custom;
  }

  struct OtherEvents {
    EventId play;
  }
}

unittest {
  auto prevLog = sharedLog;
  scope (exit) sharedLog = prevLog;
  auto logger = new CaptureLogger();
  sharedLog = cast(shared) logger;

  auto reg = new EventRegistry();
  assert(reg.length == 0);
  assert(reg.find("a").isNull);
  assert(reg.name(nullEventId) == "#0");
  assert(!reg.isRegistered(nullEventId));
  assert(!reg.isRegistered(EventId(1)));
  assert(reg.name(EventId(3)) == "#3");

  const a = reg.register("test.a");
  assert(a.index == 1);
  assert(logger.messages.length == 0);
  assert(reg.isRegistered(a));
  assert(reg.name(a) == "test.a");
  assert(reg.find("test.a") == a);

  const b = reg.register("test.b");
  assert(b.index == 2 && b != a);
  assert(reg.length == 2);

  // Re-registration returns the same id and logs at trace level.
  assert(reg.register("test.a") == a);
  assert(reg.length == 2);
  assert(logger.messages.length == 1);
  assert(logger.messages[0] == "event name re-registered: test.a -> #1");

  // find never adds.
  assert(reg.find("test.missing").isNull);
  assert(reg.length == 2);
}

unittest {
  auto reg = new EventRegistry();
  assert(!reg.hasSet!TestEvents());
  const ev = reg.registerSet!TestEvents("test.main");
  assert(reg.hasSet!TestEvents());
  assert(reg.name(ev.play) == "test.main.play");
  assert(reg.name(ev.seek) == "test.main.seek");
  assert(reg.name(ev.custom) == "shared.custom");
  assert(reg.find("test.main.play") == ev.play);

  const got = reg.set!TestEvents();
  assert(got.play == ev.play && got.seek == ev.seek && got.custom == ev.custom);

  // Registering again keeps the ids.
  const again = reg.registerSet!TestEvents("test.main");
  assert(again.play == ev.play && again.custom == ev.custom);
  assert(reg.length == 3);
  assert(reg.set!TestEvents().seek == ev.seek);
}

unittest {
  import core.exception : AssertError;

  auto reg = new EventRegistry();
  bool threw = false;
  try {
    cast(void) reg.set!TestEvents();
  } catch (AssertError) {
    threw = true;
  }
  assert(threw, "set!S of an unregistered set must assert");
}

unittest {
  auto one = new EventRegistry();
  auto two = new EventRegistry();
  const a = one.register("only.one");
  assert(two.find("only.one").isNull);
  assert(!two.isRegistered(a));
  assert(two.length == 0);
  one.registerSet!OtherEvents("one");
  assert(!two.hasSet!OtherEvents());
}

unittest {
  const x = EventId(1);
  const y = EventId(2);
  const z = EventId(3);
  EventIdMap map;
  assert(map.empty && map.lookup(x) is null);
  map.set(x, y);
  map.set(y, nullEventId);
  assert(map.length == 2);
  assert(*map.lookup(x) == y);
  assert(map.lookup(y) !is null && map.lookup(y).isNull);
  assert(map.lookup(z) is null);

  map.set(x, z);
  assert(map.length == 2 && *map.lookup(x) == z);

  // Spills to the heap past the stack capacity.
  foreach (i; 10 .. 30) {
    map.set(EventId(i), EventId(i + 100));
  }
  assert(map.length == 22);
  assert(*map.lookup(EventId(25)) == EventId(125));

  map.clear();
  assert(map.empty && map.lookup(x) is null);
}
