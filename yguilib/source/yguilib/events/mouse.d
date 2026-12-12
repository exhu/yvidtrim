/// Mouse button trigger types and formatting helpers.
module yguilib.events.mouse;

import std.typecons : Nullable;
import yguilib.events.keyboard : ChordText, chordTextFromName,
  Keymod, modGroupsEqual, modPrefixFromMods;

/// Mouse button index matching SDL3 mouse button numbering.
enum MouseButton : ubyte {
  none = 0,
  left = 1,
  middle = 2,
  right = 3,
  x1 = 4,
  x2 = 5,
}

/**
 * A mouse button paired with keyboard modifiers. Matches a mouse button event
 * when `button` is non-none and equals `eventButton`, and its
 * ctrl/alt/shift/gui groups equal `currentMods` exactly (lock keys ignored).
 */
struct MouseChord {
  /// Mouse button to match; `MouseButton.none` never matches.
  MouseButton button;
  /// Keyboard `Keymod` bitmask (either side interchangeable).
  ushort mods;

  /// True when `eventButton` and `currentMods` match this chord.
  bool matches(ubyte eventButton, ushort currentMods) const nothrow @safe
      @nogc {
    return button != MouseButton.none &&
      cast(ubyte) button == eventButton &&
      modGroupsEqual(mods, currentMods);
  }
}

/// Returns the canonical human-readable name for a mouse button,
/// or `""` for `MouseButton.none` / unknown values.
string mouseButtonName(MouseButton btn) nothrow @safe @nogc {
  switch (btn) {
    case MouseButton.left:
      return "LMB";
    case MouseButton.middle:
      return "MMB";
    case MouseButton.right:
      return "RMB";
    case MouseButton.x1:
      return "Mouse4";
    case MouseButton.x2:
      return "Mouse5";
    default:
      return "";
  }
}

/// Parses a canonical mouse button name (ASCII case-insensitive).
/// Returns `MouseButton.none` if `name` is not recognized.
MouseButton mouseButtonFromName(string name) nothrow @safe @nogc {
  if (name.length == 0) {
    return MouseButton.none;
  }
  if (asciiEqualsIgnoreCase(name, "LMB")) {
    return MouseButton.left;
  }
  if (asciiEqualsIgnoreCase(name, "MMB")) {
    return MouseButton.middle;
  }
  if (asciiEqualsIgnoreCase(name, "RMB")) {
    return MouseButton.right;
  }
  if (asciiEqualsIgnoreCase(name, "Mouse4")) {
    return MouseButton.x1;
  }
  if (asciiEqualsIgnoreCase(name, "Mouse5")) {
    return MouseButton.x2;
  }
  return MouseButton.none;
}

/// Returns the display name of `c`, for example `"Ctrl+RMB"` or `"LMB"`,
/// or `""` if `c.button` is `MouseButton.none` / unknown. Modifiers come
/// first in the order Ctrl, Alt, Shift, Gui.
string mouseChordName(in MouseChord c) {
  const string btnName = mouseButtonName(c.button);
  if (btnName.length == 0) {
    return "";
  }
  return modPrefixFromMods(c.mods) ~ btnName;
}

/// Parses a name as `mouseChordName` formats it (case-insensitive), or
/// returns null.
Nullable!MouseChord mouseChordFromName(string name) nothrow @safe @nogc {
  const ChordText text = chordTextFromName(name);
  const MouseButton button = mouseButtonFromName(text.key);
  if (button == MouseButton.none) {
    return Nullable!MouseChord.init;
  }
  return Nullable!MouseChord(MouseChord(button, text.mods));
}

private:

bool asciiEqualsIgnoreCase(string a, string b) nothrow @safe @nogc {
  if (a.length != b.length) {
    return false;
  }
  foreach (i; 0 .. a.length) {
    char ca = a[i];
    char cb = b[i];
    if (ca >= 'A' && ca <= 'Z') {
      ca = cast(char) (ca + ('a' - 'A'));
    }
    if (cb >= 'A' && cb <= 'Z') {
      cb = cast(char) (cb + ('a' - 'A'));
    }
    if (ca != cb) {
      return false;
    }
  }
  return true;
}

unittest {
  // Button names and case-insensitive round-trip.
  const MouseButton[] validButtons = [
    MouseButton.left,
    MouseButton.middle,
    MouseButton.right,
    MouseButton.x1,
    MouseButton.x2,
  ];
  foreach (btn; validButtons) {
    const string name = mouseButtonName(btn);
    assert(name.length > 0);
    assert(mouseButtonFromName(name) == btn);
  }
  assert(mouseButtonName(MouseButton.left) == "LMB");
  assert(mouseButtonName(MouseButton.middle) == "MMB");
  assert(mouseButtonName(MouseButton.right) == "RMB");
  assert(mouseButtonName(MouseButton.x1) == "Mouse4");
  assert(mouseButtonName(MouseButton.x2) == "Mouse5");
  assert(mouseButtonName(MouseButton.none) == "");
  assert(mouseButtonName(cast(MouseButton) 99) == "");

  assert(mouseButtonFromName("lmb") == MouseButton.left);
  assert(mouseButtonFromName("Rmb") == MouseButton.right);
  assert(mouseButtonFromName("MOUSE4") == MouseButton.x1);
  assert(mouseButtonFromName("mouse5") == MouseButton.x2);
  assert(mouseButtonFromName("") == MouseButton.none);
  assert(mouseButtonFromName("Unknown") == MouseButton.none);

  // MouseChord.matches: button equality, exact modifiers, lock keys ignored.
  const lmb = MouseChord(MouseButton.left, 0);
  assert(lmb.matches(1, 0));
  assert(!lmb.matches(3, 0));
  assert(!lmb.matches(1, Keymod.lctrl));
  assert(lmb.matches(1, Keymod.num | Keymod.caps));

  const ctrlRmb = MouseChord(MouseButton.right, Keymod.ctrl);
  assert(ctrlRmb.matches(3, Keymod.lctrl));
  assert(ctrlRmb.matches(3, Keymod.rctrl | Keymod.caps));
  assert(!ctrlRmb.matches(3, 0));
  assert(!ctrlRmb.matches(3, Keymod.lctrl | Keymod.lshift));
  assert(!ctrlRmb.matches(1, Keymod.lctrl));

  const noneChord = MouseChord(MouseButton.none, 0);
  assert(!noneChord.matches(0, 0));
  assert(!noneChord.matches(1, 0));

  // mouseChordName formatting.
  assert(mouseChordName(lmb) == "LMB");
  assert(mouseChordName(ctrlRmb) == "Ctrl+RMB");
  assert(mouseChordName(MouseChord(
    MouseButton.x1, Keymod.lctrl | Keymod.ralt | Keymod.lshift | Keymod.lgui
  )) == "Ctrl+Alt+Shift+Gui+Mouse4");
  assert(mouseChordName(noneChord) == "");
}

// mouseChordFromName reverses mouseChordName.
unittest {
  const c = mouseChordFromName("ctrl+RMB").get();
  assert(c == MouseChord(MouseButton.right, Keymod.ctrl));
  assert(mouseChordName(c) == "Ctrl+RMB");
  assert(mouseChordFromName("Ctrl+Nope").isNull);
  assert(mouseChordFromName("").isNull);
}
