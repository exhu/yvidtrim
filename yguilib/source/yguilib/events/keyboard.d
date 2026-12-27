module yguilib.events.keyboard;
import std.typecons : Nullable;
import yguilib.clibs.sdl3;
import yguilib.events.app_event : AppEvent;

/// alias for C's SDL_Scancode
alias Scancode = yguilib_sdl3_Scancode;
/// alias for C's SDL_Keycode
alias Keycode = yguilib_sdl3_Keycode;
/// alias for C's SDL_Keymod
alias Keymod = yguilib_sdl3_Keymod;

/**
 * A key and modifiers (keyboard shortcut). It matches an event when its
 * keycode OR its scancode equals the event's (a zero/unknown member is
 * ignored) and its ctrl/alt/shift/gui groups (either side) equal `mods`
 * exactly; lock keys are ignored.
 */
struct KeyChord {
  /// Layout-dependent key; `Keycode.unknown` to match by scancode only.
  Keycode key;
  /// Layout-independent key; `Scancode.unknown` to match by keycode only.
  Scancode scancode;
  /// `Keymod` bitmask. Left/right sides are interchangeable; num, caps,
  /// scroll, mode and level5 bits are ignored.
  ushort mods;

  /// True when the key event `k` matches this chord: keycode OR scancode
  /// equal (an unknown member of the chord is ignored), and exactly equal
  /// ctrl/alt/shift/gui modifiers.
  bool matches(in AppEvent.KeyData k) const nothrow @safe @nogc {
    const bool keyEq = key != Keycode.unknown && key == k.key;
    const bool scanEq = scancode != Scancode.unknown &&
      scancode == k.scancode;
    return (keyEq || scanEq) && modGroupsEqual(mods, k.mod);
  }

  /// True when `ev` is a non-repeat `keyDown` that `matches` this chord.
  bool matchesKeyDown(in AppEvent ev) const {
    if (ev.getKind() != AppEvent.Kind.keyDown || ev.getKeyData().repeat) {
      return false;
    }
    return matches(ev.getKeyData());
  }
}

/**
 * Returns the display name of `c`, for example `"Shift+Left"`, `"?"` or
 * `"Ctrl+S"`: the modifiers in the order Ctrl, Alt, Shift, Gui, then the
 * SDL name of the keycode, or of the scancode when the keycode has none.
 */
string keyChordName(in KeyChord c) {
  import std.string : fromStringz;

  string name;
  if (c.key != Keycode.unknown) {
    name = fromStringz(yguilib_sdl3_get_key_name(c.key)).idup;
  }
  if (name.length == 0 && c.scancode != Scancode.unknown) {
    name = fromStringz(yguilib_sdl3_get_scancode_name(c.scancode)).idup;
  }
  return modPrefixFromMods(c.mods) ~ name;
}

/**
 * Parses a chord written as `keyChordName` formats it (case-insensitive).
 * Sets both the keycode and the scancode that SDL knows by the key name.
 * Returns null when SDL knows neither.
 */
Nullable!KeyChord keyChordFromName(string name) {
  import std.string : toStringz;

  const ChordText text = chordTextFromName(name);
  if (text.key.length == 0) {
    return Nullable!KeyChord.init;
  }
  const KeyChord c = KeyChord(
    keycodeFromKeyName(text.key),
    cast(Scancode) yguilib_sdl3_get_scancode_from_name(text.key.toStringz()),
    text.mods
  );
  if (c.key == Keycode.unknown && c.scancode == Scancode.unknown) {
    return Nullable!KeyChord.init;
  }
  return Nullable!KeyChord(c);
}

/// Returns the keycode of a key name, or `Keycode.unknown`. A single
/// character is its own keycode (SDL's lookup would turn "?" into "/" and
/// "+" into "="); other names are looked up by SDL.
private Keycode keycodeFromKeyName(string name) {
  import std.string : toStringz;
  import std.uni : toLower;
  import std.utf : decode, stride;

  if (stride(name, 0) == name.length) {
    size_t i = 0;
    return cast(Keycode) toLower(decode(name, i));
  }
  return cast(Keycode) yguilib_sdl3_get_key_from_name(name.toStringz());
}

/// True when any chord of `chords` `matchesKeyDown` `ev`.
bool matchesAnyChord(in KeyChord[] chords, in AppEvent ev) {
  foreach (ref const KeyChord c; chords) {
    if (c.matchesKeyDown(ev)) {
      return true;
    }
  }
  return false;
}

// KeyChord.matchesKeyDown: key down only, by keycode or scancode, exact
// modifier groups.
unittest {
  AppEvent keyEvent(
    AppEvent.Kind kind, Keycode kc, Scancode sc, ushort mod, bool repeat
  ) {
    return AppEvent.keyEvent(kind, AppEvent.KeyData(1, kc, sc, mod, repeat));
  }

  enum AppEvent.Kind down = AppEvent.Kind.keyDown;
  const KeyChord f12 = KeyChord(Keycode.f12, Scancode.f12, Keymod.none);
  const KeyChord altF12 =
    KeyChord(Keycode.f12, Scancode.f12, Keymod.lalt);

  // Plain key, by keycode or by scancode alone.
  assert(f12.matchesKeyDown(
    keyEvent(down, Keycode.f12, Scancode.f12, 0, false)
  ));
  assert(f12.matchesKeyDown(
    keyEvent(down, Keycode.f12, Scancode.a, 0, false)
  ));
  assert(f12.matchesKeyDown(
    keyEvent(down, Keycode.a, Scancode.f12, 0, false)
  ));
  assert(!f12.matchesKeyDown(
    keyEvent(down, Keycode.a, Scancode.a, 0, false)
  ));

  // Repeat and keyUp never match.
  assert(!f12.matchesKeyDown(
    keyEvent(down, Keycode.f12, Scancode.f12, 0, true)
  ));
  assert(!f12.matchesKeyDown(keyEvent(
    AppEvent.Kind.keyUp, Keycode.f12, Scancode.f12, 0, false
  )));

  // Non-key events never match.
  assert(!f12.matchesKeyDown(AppEvent(AppEvent.Kind.windowRedraw)));

  // Extra or missing modifiers do not match.
  assert(!f12.matchesKeyDown(
    keyEvent(down, Keycode.f12, Scancode.f12, Keymod.lalt, false)
  ));
  assert(!altF12.matchesKeyDown(
    keyEvent(down, Keycode.f12, Scancode.f12, 0, false)
  ));
  assert(!altF12.matchesKeyDown(keyEvent(
    down, Keycode.f12, Scancode.f12, Keymod.lalt | Keymod.lctrl, false
  )));

  // Either side matches; lock and mode bits are ignored.
  assert(altF12.matchesKeyDown(
    keyEvent(down, Keycode.f12, Scancode.f12, Keymod.ralt, false)
  ));
  assert(altF12.matchesKeyDown(
    keyEvent(down, Keycode.f12, Scancode.f12, Keymod.alt, false)
  ));
  const ushort locks = Keymod.num | Keymod.caps | Keymod.scroll | Keymod.mode;
  assert(altF12.matchesKeyDown(
    keyEvent(down, Keycode.f12, Scancode.f12, Keymod.lalt | locks, false)
  ));
  assert(f12.matchesKeyDown(
    keyEvent(down, Keycode.f12, Scancode.f12, locks, false)
  ));

  // Combined modifiers, each from a different side.
  const KeyChord ctrlShiftS = KeyChord(
    Keycode.s, Scancode.s, Keymod.ctrl | Keymod.shift
  );
  assert(ctrlShiftS.matchesKeyDown(keyEvent(
    down, Keycode.s, Scancode.s, Keymod.lctrl | Keymod.rshift, false
  )));
  assert(!ctrlShiftS.matchesKeyDown(
    keyEvent(down, Keycode.s, Scancode.s, Keymod.lctrl, false)
  ));
  const KeyChord guiQ = KeyChord(Keycode.q, Scancode.q, Keymod.rgui);
  assert(guiQ.matchesKeyDown(
    keyEvent(down, Keycode.q, Scancode.q, Keymod.lgui, false)
  ));

  // matchesAnyChord: any chord of the list.
  const KeyChord[] chords = [f12, ctrlShiftS];
  assert(matchesAnyChord(chords, keyEvent(
    down, Keycode.s, Scancode.s, Keymod.ctrl | Keymod.shift, false
  )));
  assert(matchesAnyChord(chords,
    keyEvent(down, Keycode.f12, Scancode.f12, 0, false)
  ));
  assert(!matchesAnyChord(chords,
    keyEvent(down, Keycode.q, Scancode.q, 0, false)
  ));
  assert(!matchesAnyChord([], keyEvent(
    down, Keycode.f12, Scancode.f12, 0, false
  )));
}

// KeyChord.matches: unknown members ignored, exact modifier groups.
unittest {
  alias KeyData = AppEvent.KeyData;
  KeyData kd(Keycode key, Scancode sc, ushort mod) {
    return KeyData(1, key, sc, mod, false);
  }

  // Key-only, scancode-only and both.
  const keyOnly = KeyChord(Keycode.k, Scancode.unknown, 0);
  assert(keyOnly.matches(kd(Keycode.k, Scancode.a, 0)));
  assert(!keyOnly.matches(kd(Keycode.j, Scancode.k, 0)));
  const scanOnly = KeyChord(Keycode.unknown, Scancode.k, 0);
  assert(scanOnly.matches(kd(Keycode.j, Scancode.k, 0)));
  // A zero member never matches a zero event member.
  assert(!scanOnly.matches(kd(Keycode.unknown, Scancode.unknown, 0)));
  assert(!keyOnly.matches(kd(Keycode.unknown, Scancode.unknown, 0)));
  const both = KeyChord(Keycode.k, Scancode.k, 0);
  assert(both.matches(kd(Keycode.x, Scancode.k, 0)));
  assert(both.matches(kd(Keycode.k, Scancode.x, 0)));

  // Exact modifiers; sides and lock keys are ignored.
  assert(!keyOnly.matches(kd(Keycode.k, Scancode.k, Keymod.lshift)));
  assert(!keyOnly.matches(kd(Keycode.k, Scancode.k, Keymod.lctrl)));
  assert(keyOnly.matches(kd(
    Keycode.k, Scancode.k, Keymod.num | Keymod.caps
  )));
  const shiftLeft = KeyChord(Keycode.left, Scancode.left, Keymod.shift);
  assert(shiftLeft.matches(kd(Keycode.left, Scancode.left, Keymod.rshift)));
  assert(shiftLeft.matches(kd(Keycode.left, Scancode.left,
    Keymod.lshift | Keymod.caps)));
  assert(!shiftLeft.matches(kd(Keycode.left, Scancode.left, 0)));
  assert(!shiftLeft.matches(kd(Keycode.left, Scancode.left,
    Keymod.shift | Keymod.ctrl)));
  const plainLeft = KeyChord(Keycode.left, Scancode.left, 0);
  assert(!plainLeft.matches(kd(Keycode.left, Scancode.left, Keymod.lshift)));

  // "?" as a keycode and as Shift+slash on the scancode.
  const questionKey = KeyChord(Keycode.question, Scancode.unknown, 0);
  const questionScan = KeyChord(
    Keycode.unknown, Scancode.slash, Keymod.shift
  );
  const typed = kd(Keycode.question, Scancode.slash, Keymod.lshift);
  assert(questionKey.matches(kd(Keycode.question, Scancode.slash, 0)));
  assert(!questionKey.matches(typed));
  assert(questionScan.matches(typed));
  assert(!questionScan.matches(kd(Keycode.slash, Scancode.slash, 0)));
}

/// True when `a` and `b` have equal ctrl/shift/alt/gui groups (either side;
/// lock, mode and level5 bits are ignored).
bool modGroupsEqual(ushort a, ushort b) nothrow @safe @nogc {
  return modGroupsFromMods(a) == modGroupsFromMods(b);
}

package(yguilib):

/// Returns the `Keymod` bit of a modifier key, by keycode or else scancode; 0
/// for other keys. The modifiers of its own key event may lack this bit on key
/// down and still have it on key up.
ushort modBitFromKey(Keycode key, Scancode sc) nothrow @safe @nogc {
  switch (key) {
  case Keycode.lctrl:
    return Keymod.lctrl;
  case Keycode.rctrl:
    return Keymod.rctrl;
  case Keycode.lshift:
    return Keymod.lshift;
  case Keycode.rshift:
    return Keymod.rshift;
  case Keycode.lalt:
    return Keymod.lalt;
  case Keycode.ralt:
    return Keymod.ralt;
  case Keycode.lgui:
    return Keymod.lgui;
  case Keycode.rgui:
    return Keymod.rgui;
  default:
    break;
  }
  switch (sc) {
  case Scancode.lctrl:
    return Keymod.lctrl;
  case Scancode.rctrl:
    return Keymod.rctrl;
  case Scancode.lshift:
    return Keymod.lshift;
  case Scancode.rshift:
    return Keymod.rshift;
  case Scancode.lalt:
    return Keymod.lalt;
  case Scancode.ralt:
    return Keymod.ralt;
  case Scancode.lgui:
    return Keymod.lgui;
  case Scancode.rgui:
    return Keymod.rgui;
  default:
    return 0;
  }
}

/// A chord name split into its modifiers and the key or button name.
struct ChordText {
  ushort mods;
  string key;
}

/// Splits leading `Ctrl+`, `Alt+`, `Shift+` and `Gui+` off `name`, so that
/// `"Ctrl++"` leaves the key `"+"`.
ChordText chordTextFromName(string name) nothrow @safe @nogc {
  ChordText result = ChordText(0, name);
  bool found = true;
  while (found) {
    found = false;
    foreach (const m; modNames) {
      const size_t n = m.prefix.length;
      if (result.key.length > n && startsWithIgnoreCase(result.key, m.prefix)) {
        result.mods |= m.mods;
        result.key = result.key[n .. $];
        found = true;
      }
    }
  }
  return result;
}

/// Returns the `"Ctrl+Shift+"` style prefix of the modifier groups in `mods`.
string modPrefixFromMods(ushort mods) nothrow @safe {
  string result;
  foreach (const m; modNames) {
    if (mods & m.mods) {
      result ~= m.prefix;
    }
  }
  return result;
}

private:

struct ModName {
  ushort mods;
  string prefix;
}

immutable ModName[] modNames = [
  {Keymod.ctrl, "Ctrl+"}, {Keymod.alt, "Alt+"},
  {Keymod.shift, "Shift+"}, {Keymod.gui, "Gui+"},
];

bool startsWithIgnoreCase(string text, string prefix) nothrow @safe @nogc {
  import std.ascii : toLower;

  if (text.length < prefix.length) {
    return false;
  }
  foreach (i; 0 .. prefix.length) {
    if (toLower(text[i]) != toLower(prefix[i])) {
      return false;
    }
  }
  return true;
}

/// Bit flags for one modifier group, regardless of side.
enum ModGroup : ubyte {
  ctrl = 0x01,
  shift = 0x02,
  alt = 0x04,
  gui = 0x08,
}

/// Returns `ModGroup` flags for the ctrl/shift/alt/gui bits of `mods`.
ubyte modGroupsFromMods(ushort mods) nothrow @safe @nogc {
  ubyte groups = 0;
  if (mods & Keymod.ctrl) {
    groups |= ModGroup.ctrl;
  }
  if (mods & Keymod.shift) {
    groups |= ModGroup.shift;
  }
  if (mods & Keymod.alt) {
    groups |= ModGroup.alt;
  }
  if (mods & Keymod.gui) {
    groups |= ModGroup.gui;
  }
  return groups;
}

// Chord names format and parse back through SDL key names.
unittest {
  assert(keyChordName(KeyChord(Keycode.space, Scancode.space, 0)) == "Space");
  assert(keyChordName(KeyChord(Keycode.left, Scancode.left, Keymod.lshift))
    == "Shift+Left");
  assert(keyChordName(KeyChord(Keycode.question, Scancode.unknown, 0)) == "?");
  assert(keyChordName(KeyChord(Keycode.unknown, Scancode.slash, Keymod.shift))
    == "Shift+/");
  assert(keyChordName(KeyChord(
    Keycode.s, Scancode.s, Keymod.ctrl | Keymod.shift | Keymod.alt
  )) == "Ctrl+Alt+Shift+S");
  assert(keyChordName(KeyChord(Keycode.unknown, Scancode.j, 0)) == "J");
  assert(keyChordName(KeyChord(Keycode.kpEnter, Scancode.kpEnter, 0))
    == "Keypad Enter");

  foreach (name; ["A", "5", "F12", "[", "Return", "Escape", "Keypad Enter",
      "Ctrl+,", "Shift+/", "Ctrl+Alt+I", "Ctrl++", "PageUp", "?"]) {
    const c = keyChordFromName(name);
    assert(!c.isNull, name);
    assert(keyChordName(c.get()) == name, name);
  }

  const q = keyChordFromName("ctrl+q").get();
  assert(q == KeyChord(Keycode.q, Scancode.q, Keymod.ctrl));
  // "?" has no scancode of its own.
  const question = keyChordFromName("?").get();
  assert(question.key == Keycode.question);
  assert(question.scancode == Scancode.unknown);

  assert(keyChordFromName("").isNull);
  assert(keyChordFromName("Ctrl+").isNull);
  assert(keyChordFromName("NoSuchKey").isNull);
}
