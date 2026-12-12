module yguilib.events.payload;

import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.widgets.widget : Widget;

/// Returns a non-zero 64-bit CTFE hash of `T.mangleof` for cross-DSO
/// payload type tagging (`TypeInfo` identity can differ across plugins).
ulong payloadTypeTag(T)() nothrow @safe @nogc pure {
  import std.traits : Unqual;

  enum ulong hash = fnv1a64((Unqual!T).mangleof);
  return hash == 0 ? 1 : hash;
}

/**
 * Fixed-size, GC-scanned inline storage for typed `AppEvent.ViewData` and
 * `AppEvent.UserData` payloads.
 *
 * Size rationale: `void*[5]` is 40 bytes on 64-bit, matching the previous
 * `ulong[4]` (32 bytes) + `Object` (8 bytes) without enlarging `AppEvent`
 * for high-rate events such as `mouseMotion`. Every built-in payload fits
 * inline; a larger payload stores a class or array reference (8 or 16 bytes),
 * kept alive by conservative GC scanning of `void*[5]` (`never ubyte[]`).
 */
struct ViewPayload {
  /// Maximum inline payload size in bytes.
  enum size_t maxSize = (void*[5]).sizeof;

  static assert(maxSize == 40, "ViewPayload expects 64-bit 40-byte storage");

  /// Stores `value` inline after zero-filling all 40 bytes so padding never
  /// holds stale data.
  void set(T)(T value) {
    import std.traits : hasElaborateCopyConstructor, hasElaborateDestructor,
      isScalarType, Unqual;

    alias U = Unqual!T;
    static assert(
      U.sizeof <= maxSize,
      "ViewPayload type exceeds 40 bytes: " ~ U.stringof
    );
    static assert(
      U.alignof <= (void*).alignof,
      "ViewPayload type alignment exceeds pointer alignment: " ~ U.stringof
    );
    static assert(
      is(U == struct) || isScalarType!U,
      "ViewPayload requires a struct or scalar type: " ~ U.stringof
    );
    static assert(
      !hasElaborateDestructor!U && !hasElaborateCopyConstructor!U,
      "ViewPayload does not support types with destructor/postblit: " ~
        U.stringof
    );

    fStorage[] = null;
    *cast(U*) fStorage.ptr = value;
    fTag = payloadTypeTag!U();
    debug fTypeName = U.stringof;
  }

  /// Returns a reference to the stored `T`, asserting the type tag matches.
  ref inout(T) get(T)() inout {
    import std.traits : Unqual;

    alias U = Unqual!T;
    enum ulong expected = payloadTypeTag!U();
    assert(fTag == expected, mismatchMessage!U());
    return *cast(inout(T)*) fStorage.ptr;
  }

  /// Returns a pointer to the stored `T`, or `null` when empty or holding a
  /// different type.
  inout(T)* peek(T)() inout nothrow @nogc pure {
    import std.traits : Unqual;

    if (fTag != payloadTypeTag!(Unqual!T)()) {
      return null;
    }
    return cast(inout(T)*) fStorage.ptr;
  }

  /// True when no payload has been set.
  bool empty() const nothrow @safe @nogc pure {
    return fTag == 0;
  }

  /// Clears the stored payload and resets the type tag.
  void clear() nothrow @safe @nogc pure {
    fTag = 0;
    fStorage[] = null;
    debug fTypeName = null;
  }

  /// Equality for `noRepeat` coalescing: type tag plus 40-byte bitwise
  /// compare.
  bool opEquals(in ViewPayload other) const nothrow @safe @nogc pure {
    if (fTag != other.fTag) {
      return false;
    }
    if (fTag == 0) {
      return true;
    }
    return fStorage == other.fStorage;
  }

private:
  string mismatchMessage(T)() const {
    debug {
      import std.format : format;

      const string actual = fTag == 0 ? "<empty>" : fTypeName;
      return format(
        "ViewPayload type mismatch: expected %s, got %s",
        T.stringof, actual
      );
    } else {
      return "ViewPayload type mismatch: expected " ~ T.stringof;
    }
  }

  void*[5] fStorage;
  ulong fTag = 0;
  debug string fTypeName = null;
}

/// Typed view event definition declared as a field of an event set struct
/// and populated by `EventRegistry.registerSet`.
struct ViewEventDef(T) {
  /// Payload type (`void` for payload-less events).
  alias Payload = T;

  /// Registered id of the view event (null until `registerSet` fills it).
  EventId id;

  static if (is(T == void)) {
    /// Builds a view `AppEvent` with no payload. `w` is allowed to be null.
    AppEvent make(Widget w) const {
      assert(!id.isNull, "ViewEventDef id must not be null");
      AppEvent.ViewData vd;
      vd.id = id;
      vd.widget = w;
      return AppEvent.viewEvent(vd);
    }
  } else {
    /// Builds a view `AppEvent` carrying `val`. `w` is allowed to be null.
    AppEvent make(Widget w, T val) const {
      assert(!id.isNull, "ViewEventDef id must not be null");
      AppEvent.ViewData vd;
      vd.id = id;
      vd.widget = w;
      vd.payload.set!T(val);
      return AppEvent.viewEvent(vd);
    }

    /// Returns a reference to the typed payload of `ev`, asserting both
    /// `matches(ev)` and that `ev.view.payload` holds `T`.
    ref inout(T) payload(return ref inout AppEvent ev) const {
      assert(matches(ev), "AppEvent does not match ViewEventDef");
      return ev.getView().payload.get!T();
    }
  }

  /// True when `ev` is a view event with this definition's registered id.
  bool matches(in AppEvent ev) const {
    return !id.isNull && ev.getKind() == AppEvent.Kind.view
      && ev.getView().id == id;
  }
}

/// True when `T` is an instantiation of `ViewEventDef`.
template isViewEventDef(T) {
  static if (is(T == ViewEventDef!U, U)) {
    enum isViewEventDef = true;
  } else {
    enum isViewEventDef = false;
  }
}

private:

ulong fnv1a64(string s) nothrow @safe @nogc pure {
  ulong h = 14695981039346656037UL;
  foreach (immutable ubyte b; cast(const(ubyte)[]) s) {
    h ^= b;
    h *= 1099511628211UL;
  }
  return h;
}

// ViewPayload: type mismatch, GC safety, 40-byte round trip, 41-byte reject,
// padded noRepeat equality, same-layout distinct types, ViewEventDef, and
// cross-thread MessageBus delivery.
unittest {
  import core.exception : AssertError;
  import core.memory : GC;
  import core.thread : Thread;
  import yguilib.events.event_id : EventName, EventRegistry;
  import yguilib.events.internal.message_bus : MessageBus;
  import yguilib.widgets.text_edit_comp : TextEditPayload;

  // 1. Payload type mismatch asserts; peek returns null; clear resets.
  ViewPayload vp;
  assert(vp.empty());
  vp.set(42);
  assert(!vp.empty());
  assert(vp.peek!int() !is null && *vp.peek!int() == 42);
  assert(vp.peek!long() is null);
  bool threw = false;
  try {
    cast(void) vp.get!long();
  } catch (AssertError) {
    threw = true;
  }
  assert(threw, "mismatched ViewPayload.get must assert");
  vp.clear();
  assert(vp.empty());
  assert(vp.peek!int() is null);

  // 2. GC safety: class reference and dynamic string survive GC.collect().
  static final class GcBox {
    int magic = 123456;
  }
  struct GcHolder {
    GcBox box;
    string label;
  }

  ViewPayload gcPayload;
  () {
    char[] buf = "hello-gc".dup;
    gcPayload.set(GcHolder(new GcBox(), cast(string) buf));
  }();
  GC.collect();
  const got = gcPayload.get!GcHolder();
  assert(got.box !is null && got.box.magic == 123456);
  assert(got.label == "hello-gc");

  // 3. 40-byte TextEditPayload round trip.
  static assert(TextEditPayload.sizeof == 40);
  ViewPayload tePayload;
  tePayload.set(TextEditPayload("trimmed", 4, 1, 7));
  const te = tePayload.get!TextEditPayload();
  assert(te.text == "trimmed" && te.cursor == 4);
  assert(te.selStart == 1 && te.selEnd == 7);

  // 4. 41-byte struct fails to compile.
  struct TooBig {
    ubyte[41] bytes;
  }
  static assert(!__traits(compiles, {
    ViewPayload bad;
    bad.set(TooBig.init);
  }));

  // 5. noRepeat equality: padded struct over dirty storage compares equal.
  struct Padded {
    ubyte a;
    ulong b;
  }
  struct FortyBytes {
    ulong[5] words;
  }
  ViewPayload p1;
  p1.set(FortyBytes([1, 2, 3, 4, 5]));
  p1.set(Padded(7, 99));
  ViewPayload p2;
  p2.set(FortyBytes([
    ulong.max, ulong.max, ulong.max, ulong.max, ulong.max
  ]));
  p2.set(Padded(7, 99));
  assert(p1 == p2, "zero-fill must clear stale bytes before writing Padded");

  // 6. Same-layout different types differ.
  struct LayoutA {
    long x;
  }
  struct LayoutB {
    long x;
  }
  ViewPayload la;
  la.set(LayoutA(10));
  ViewPayload lb;
  lb.set(LayoutB(10));
  assert(la != lb);

  // 7. ViewEventDef + EventRegistry debug payload type check.
  struct SetOne {
    ViewEventDef!LayoutA item;
    ViewEventDef!void ping;
  }
  struct SetTwoSame {
    @EventName("test.one.item")
    ViewEventDef!LayoutA item;
  }
  struct SetTwoMismatch {
    @EventName("test.one.item")
    ViewEventDef!LayoutB item;
  }

  auto reg = new EventRegistry();
  const s1 = reg.registerSet!SetOne("test.one");
  cast(void) reg.registerSet!SetTwoSame("test.two");
  debug {
    bool regMismatch = false;
    try {
      cast(void) reg.registerSet!SetTwoMismatch("test.three");
    } catch (AssertError) {
      regMismatch = true;
    }
    assert(regMismatch, "re-registering event with different T must assert");
  }

  auto evItem = s1.item.make(null, LayoutA(77));
  assert(s1.item.matches(evItem));
  assert(!s1.ping.matches(evItem));
  assert(s1.item.payload(evItem).x == 77);
  auto evPing = s1.ping.make(null);
  assert(s1.ping.matches(evPing));
  assert(evPing.getView().payload.empty());

  // 8. Cross-thread send and noRepeat coalescing through MessageBus.
  auto bus = MessageBus(new Object());
  auto worker = new Thread({
    bus.send(s1.item.make(null, LayoutA(888)));
  });
  worker.start();
  worker.join();
  auto gotCross = bus.get();
  assert(!gotCross.isNull);
  assert(s1.item.matches(gotCross.get()));
  assert(s1.item.payload(gotCross.get()).x == 888);
  assert(bus.get().isNull);

  // noRepeat coalesces identical padded payloads despite prior dirty bytes.
  auto nr1 = AppEvent.makeNoRepeat(AppEvent.Kind.view);
  nr1.getView().id = s1.item.id;
  nr1.getView().payload = p1;
  auto nr2 = AppEvent.makeNoRepeat(AppEvent.Kind.view);
  nr2.getView().id = s1.item.id;
  nr2.getView().payload = p2;
  bus.send(nr1);
  bus.send(nr2);
  assert(bus.length == 1);
}
