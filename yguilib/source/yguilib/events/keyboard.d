module yguilib.events.keyboard;
import yguilib.clibs.sdl3;
import yguilib.events : AppEvent;
/// alias for C's SDL_Scancode
alias Scancode = yguilib_sdl3_Scancode;
/// alias for C's SDL_Keycode
alias Keycode = yguilib_sdl3_Keycode;
/// alias for C's SDL_Keymod
alias Keymod = yguilib_sdl3_Keymod;

/**
 * Keyboard shortcut: a key (matched by keycode or scancode) plus an exact
 * set of ctrl/shift/alt/gui modifiers.
 */
struct KeyShortcut {
  /// Layout-dependent key; matches if equal to the event keycode.
  Keycode key;
  /// Layout-independent key; matches if equal to the event scancode.
  Scancode scancode;
  /// `Keymod` bitmask. Left/right sides are interchangeable; num, caps,
  /// scroll, mode and level5 bits are ignored.
  ushort mods;

  /**
   * Returns true if `ev` is a non-repeat `keyDown` of this key whose
   * ctrl/shift/alt/gui modifiers (either side) equal `mods`.
   */
  bool matches(in AppEvent ev) const {
    if (ev.kind != AppEvent.Kind.keyDown || ev.keyData.repeat) {
      return false;
    }
    if (ev.keyData.key != key && ev.keyData.scancode != scancode) {
      return false;
    }
    return modGroupsFromMods(ev.keyData.mod) == modGroupsFromMods(mods);
  }
}

unittest {
  AppEvent keyEvent(
    AppEvent.Kind kind, Keycode kc, Scancode sc, ushort mod, bool repeat
  ) {
    return AppEvent.keyEvent(kind, AppEvent.KeyData(1, kc, sc, mod, repeat));
  }

  enum AppEvent.Kind down = AppEvent.Kind.keyDown;
  const KeyShortcut f12 = KeyShortcut(Keycode.f12, Scancode.f12, Keymod.none);
  const KeyShortcut altF12 =
    KeyShortcut(Keycode.f12, Scancode.f12, Keymod.lalt);

  // Plain key, by keycode or by scancode alone.
  assert(f12.matches(keyEvent(down, Keycode.f12, Scancode.f12, 0, false)));
  assert(f12.matches(keyEvent(down, Keycode.f12, Scancode.a, 0, false)));
  assert(f12.matches(keyEvent(down, Keycode.a, Scancode.f12, 0, false)));
  assert(!f12.matches(keyEvent(down, Keycode.a, Scancode.a, 0, false)));

  // Repeat and keyUp never match.
  assert(!f12.matches(keyEvent(down, Keycode.f12, Scancode.f12, 0, true)));
  assert(!f12.matches(keyEvent(
    AppEvent.Kind.keyUp, Keycode.f12, Scancode.f12, 0, false
  )));

  // Non-key events never match.
  assert(!f12.matches(AppEvent(AppEvent.Kind.update)));

  // Extra or missing modifiers do not match.
  assert(!f12.matches(
    keyEvent(down, Keycode.f12, Scancode.f12, Keymod.lalt, false)
  ));
  assert(!altF12.matches(keyEvent(down, Keycode.f12, Scancode.f12, 0, false)));
  assert(!altF12.matches(keyEvent(
    down, Keycode.f12, Scancode.f12, Keymod.lalt | Keymod.lctrl, false
  )));

  // Either side matches; lock and mode bits are ignored.
  assert(altF12.matches(
    keyEvent(down, Keycode.f12, Scancode.f12, Keymod.ralt, false)
  ));
  assert(altF12.matches(
    keyEvent(down, Keycode.f12, Scancode.f12, Keymod.alt, false)
  ));
  const ushort locks = Keymod.num | Keymod.caps | Keymod.scroll | Keymod.mode;
  assert(altF12.matches(
    keyEvent(down, Keycode.f12, Scancode.f12, Keymod.lalt | locks, false)
  ));
  assert(f12.matches(keyEvent(down, Keycode.f12, Scancode.f12, locks, false)));

  // Combined modifiers, each from a different side.
  const KeyShortcut ctrlShiftS = KeyShortcut(
    Keycode.s, Scancode.s, Keymod.ctrl | Keymod.shift
  );
  assert(ctrlShiftS.matches(keyEvent(
    down, Keycode.s, Scancode.s, Keymod.lctrl | Keymod.rshift, false
  )));
  assert(!ctrlShiftS.matches(
    keyEvent(down, Keycode.s, Scancode.s, Keymod.lctrl, false)
  ));
  const KeyShortcut guiQ = KeyShortcut(Keycode.q, Scancode.q, Keymod.rgui);
  assert(guiQ.matches(
    keyEvent(down, Keycode.q, Scancode.q, Keymod.lgui, false)
  ));
}

/// True when `a` and `b` have equal ctrl/shift/alt/gui groups (either side;
/// lock, mode and level5 bits are ignored).
bool modGroupsEqual(ushort a, ushort b) nothrow @safe @nogc {
  return modGroupsFromMods(a) == modGroupsFromMods(b);
}

private:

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
