/**
 * commands.d - Commands and key bindings of guidemo's global keys (quit, theme
 * and page switching), handled by `DemoController`.
 */
module guidemo.commands;

import yguilib.commands.context : globalInputContext;
import yguilib.commands.registry : CommandDef, CommandInfo, KeyBinding;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.uisystem : UiSystem;

/// Number of `goPageN` commands (the keys 1 to 9 and 0).
enum size_t pageKeyCount = 10;

/// Global guidemo commands.
struct GuidemoCommands {
  /// Quits the demo.
  CommandDef quit;
  /// Switches between the dark and the light theme.
  CommandDef toggleTheme;
  /// Switches the controls between the relief and the flat look.
  CommandDef toggleControlLook;
  /// Pages 1 to 10 (the key `0` selects page 10).
  CommandDef goPage1, goPage2, goPage3, goPage4, goPage5,
    goPage6, goPage7, goPage8, goPage9, goPage10;

  /// Returns the command selecting page `index` (0-based, below
  /// `pageKeyCount`).
  CommandDef goPage(size_t index) const {
    assert(index < pageKeyCount, "page index out of range");
    switch (index) {
    case 0: return goPage1;
    case 1: return goPage2;
    case 2: return goPage3;
    case 3: return goPage4;
    case 4: return goPage5;
    case 5: return goPage6;
    case 6: return goPage7;
    case 7: return goPage8;
    case 8: return goPage9;
    default: return goPage10;
    }
  }
}

/// Registers the guidemo commands and binds their keys. Call once per
/// `UiSystem`, before building views; returns the command set.
GuidemoCommands registerGuidemoCommands(UiSystem ui) {
  assert(ui !is null, "UiSystem must not be null");
  auto reg = ui.getCommands();
  const cmds = reg.registerSet!GuidemoCommands("guidemo.cmd", [
    CommandInfo("quit", "Quit"),
    CommandInfo("toggleTheme", "Switch dark/light theme"),
    CommandInfo("toggleControlLook", "Switch relief/flat controls"),
    CommandInfo("goPage1", "Page 1"),
    CommandInfo("goPage2", "Page 2"),
    CommandInfo("goPage3", "Page 3"),
    CommandInfo("goPage4", "Page 4"),
    CommandInfo("goPage5", "Page 5"),
    CommandInfo("goPage6", "Page 6"),
    CommandInfo("goPage7", "Page 7"),
    CommandInfo("goPage8", "Page 8"),
    CommandInfo("goPage9", "Page 9"),
    CommandInfo("goPage10", "Page 10"),
  ]);

  void bind(EventId command, Keycode key, Scancode sc) {
    KeyBinding b;
    b.chord = KeyChord(key, sc, 0);
    b.command = command;
    reg.bindKey(b);
  }

  bind(cmds.quit.id, Keycode.q, Scancode.q);
  bind(cmds.quit.id, Keycode.escape, Scancode.escape);
  // Global: also works in a dialog, a text edit and the captured arena.
  KeyBinding theme;
  theme.chord = KeyChord(Keycode.t, Scancode.t, Keymod.ctrl);
  theme.command = cmds.toggleTheme.id;
  theme.context = globalInputContext;
  reg.bindKey(theme);
  KeyBinding look = theme;
  look.chord = KeyChord(
    Keycode.t, Scancode.t, Keymod.ctrl | Keymod.shift
  );
  look.command = cmds.toggleControlLook.id;
  reg.bindKey(look);
  static immutable Keycode[pageKeyCount] keycodes = [
    Keycode.key1, Keycode.key2, Keycode.key3, Keycode.key4, Keycode.key5,
    Keycode.key6, Keycode.key7, Keycode.key8, Keycode.key9, Keycode.key0,
  ];
  static immutable Scancode[pageKeyCount] scancodes = [
    Scancode.key1, Scancode.key2, Scancode.key3, Scancode.key4,
    Scancode.key5, Scancode.key6, Scancode.key7, Scancode.key8,
    Scancode.key9, Scancode.key0,
  ];
  foreach (i; 0 .. pageKeyCount) {
    bind(cmds.goPage(i).id, keycodes[i], scancodes[i]);
  }
  return cast() cmds;
}
