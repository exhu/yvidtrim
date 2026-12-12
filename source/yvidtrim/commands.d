/**
 * commands.d - Commands and key bindings of the yvidtrim main window:
 * playback, stepping, marks, view toggles, overlays and quit. Keys and
 * transport buttons fire the same commands, handled by `MainController`;
 * button tooltips and the Help shortcut column come from the bindings.
 */
module yvidtrim.commands;

import yguilib.commands.registry : CommandDef, CommandInfo, KeyBinding;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.uisystem : UiSystem;

/// Commands of the yvidtrim main window.
struct YvidtrimCommands {
  /// Quits the application.
  CommandDef quit;
  /// Toggles audio mute.
  CommandDef mute;
  /// Toggles fullscreen.
  CommandDef fullscreen;
  /// Cycles the viewport UI mode.
  CommandDef viewMode;
  /// Toggles play and pause.
  CommandDef playPause;
  /// K: stops the shuttle; held, it modifies J and L (press and release).
  CommandDef shuttleK;
  /// J: shuttles backward (press and release).
  CommandDef shuttleJ;
  /// L: shuttles forward (press and release).
  CommandDef shuttleL;
  /// Toggles looping between the marks.
  CommandDef toggleLoop;
  /// Steps one frame back / forward.
  CommandDef stepFrameBack, stepFrameFwd;
  /// Steps one second back / forward.
  CommandDef stepSecondBack, stepSecondFwd;
  /// Sets Mark In / Mark Out at the playhead.
  CommandDef markIn, markOut;
  /// Moves the playhead to Mark In / Mark Out.
  CommandDef jumpMarkIn, jumpMarkOut;
  /// Moves the playhead to the start / end of the media.
  CommandDef jumpStart, jumpEnd;
  /// Dumps the smart-cut commands to stdout.
  CommandDef dumpPlan;
  /// Dumps the commands and runs the smart-cut export.
  CommandDef exportCut;
  /// Opens the "Jump to timecode" dialog.
  CommandDef jumpTo;
  /// Opens the Media Information dialog.
  CommandDef info;
  /// Opens the Export Options dialog.
  CommandDef options;
  /// Toggles keeping audio tracks in exported video.
  CommandDef keepAudio;
  /// Opens the keyboard shortcuts Help dialog.
  CommandDef help;
  /// Leaves fullscreen (Esc without a dialog).
  CommandDef escape;
}

/// Registers the yvidtrim commands and binds their keys. Call once per
/// `UiSystem`, before building the view and the controller; returns the
/// command set.
YvidtrimCommands registerYvidtrimCommands(UiSystem ui) {
  assert(ui !is null, "UiSystem must not be null");
  auto reg = ui.getCommands();
  const cmds = reg.registerSet!YvidtrimCommands("yvidtrim.cmd", [
    CommandInfo("quit", "Quit"),
    CommandInfo("mute", "Toggle sound mute", true),
    CommandInfo("fullscreen", "Toggle fullscreen", true),
    CommandInfo("viewMode", "Cycle viewport UI"),
    CommandInfo("playPause", "Play / Pause"),
    CommandInfo("shuttleK", "Stop shuttle"),
    CommandInfo("shuttleJ", "Shuttle backward"),
    CommandInfo("shuttleL", "Shuttle forward"),
    CommandInfo("toggleLoop", "Toggle loop between In and Out", true),
    CommandInfo("stepFrameBack", "Previous frame"),
    CommandInfo("stepFrameFwd", "Next frame"),
    CommandInfo("stepSecondBack", "Step back 1 second"),
    CommandInfo("stepSecondFwd", "Step forward 1 second"),
    CommandInfo("markIn", "Set Mark In"),
    CommandInfo("markOut", "Set Mark Out"),
    CommandInfo("jumpMarkIn", "Jump to Mark In"),
    CommandInfo("jumpMarkOut", "Jump to Mark Out"),
    CommandInfo("jumpStart", "Jump to start"),
    CommandInfo("jumpEnd", "Jump to end"),
    CommandInfo("dumpPlan", "Dump smart-cut commands to stdout"),
    CommandInfo("exportCut", "Export (smart cut)"),
    CommandInfo("jumpTo", "Jump to timecode"),
    CommandInfo("info", "Media Information"),
    CommandInfo("options", "Export Options"),
    CommandInfo("keepAudio", "Keep audio", true),
    CommandInfo("help", "Keyboard Shortcuts"),
    CommandInfo("escape", "Leave fullscreen"),
  ]);
  bindYvidtrimKeys(ui, cmds);
  return cast() cmds;
}

/// True when `id` is one of the commands of `cmds`.
bool isYvidtrimCommand(in YvidtrimCommands cmds, EventId id) {
  static foreach (i; 0 .. YvidtrimCommands.tupleof.length) {
    if (cmds.tupleof[i].id == id) {
      return true;
    }
  }
  return false;
}

private:

void bindYvidtrimKeys(UiSystem ui, in YvidtrimCommands cmds) {
  auto reg = ui.getCommands();

  void bindWith(
    EventId command, Keycode key, Scancode sc, ushort mods, bool repeat
  ) {
    KeyBinding b;
    b.chord = KeyChord(key, sc, mods);
    b.command = command;
    b.repeat = repeat;
    reg.bindKey(b);
  }

  void bind(EventId command, Keycode key, Scancode sc) {
    bindWith(command, key, sc, 0, false);
  }

  void bindRepeat(EventId command, Keycode key, Scancode sc, ushort mods) {
    bindWith(command, key, sc, mods, true);
  }

  void bindHold(EventId command, Keycode key, Scancode sc) {
    bind(command, key, sc);
    KeyBinding b;
    b.chord = KeyChord(key, sc, 0);
    b.command = command;
    b.release = true;
    reg.bindKey(b);
  }

  bind(cmds.quit.id, Keycode.q, Scancode.q);
  bind(cmds.mute.id, Keycode.m, Scancode.m);
  bind(cmds.fullscreen.id, Keycode.f, Scancode.f);
  bind(cmds.viewMode.id, Keycode.v, Scancode.v);
  bind(cmds.playPause.id, Keycode.space, Scancode.space);
  bindHold(cmds.shuttleK.id, Keycode.k, Scancode.k);
  bindHold(cmds.shuttleJ.id, Keycode.j, Scancode.j);
  bindHold(cmds.shuttleL.id, Keycode.l, Scancode.l);
  bindWith(
    cmds.toggleLoop.id, Keycode.l, Scancode.l, Keymod.shift, false
  );

  bindRepeat(
    cmds.stepFrameBack.id, Keycode.leftbracket, Scancode.leftbracket, 0
  );
  bindRepeat(cmds.stepFrameBack.id, Keycode.left, Scancode.left, 0);
  bindRepeat(
    cmds.stepFrameFwd.id, Keycode.rightbracket, Scancode.rightbracket, 0
  );
  bindRepeat(cmds.stepFrameFwd.id, Keycode.right, Scancode.right, 0);
  bindRepeat(
    cmds.stepSecondBack.id, Keycode.left, Scancode.left, Keymod.shift
  );
  bindRepeat(
    cmds.stepSecondFwd.id, Keycode.right, Scancode.right, Keymod.shift
  );

  bind(cmds.markIn.id, Keycode.i, Scancode.i);
  bind(cmds.markOut.id, Keycode.o, Scancode.o);
  bindWith(cmds.jumpMarkIn.id, Keycode.i, Scancode.i, Keymod.shift, false);
  bindWith(cmds.jumpMarkOut.id, Keycode.o, Scancode.o, Keymod.shift, false);
  bind(cmds.jumpStart.id, Keycode.home, Scancode.home);
  bind(cmds.jumpEnd.id, Keycode.end, Scancode.end);

  bind(cmds.dumpPlan.id, Keycode.return_, Scancode.return_);
  bind(cmds.dumpPlan.id, Keycode.kpEnter, Scancode.kpEnter);
  bindWith(
    cmds.exportCut.id, Keycode.return_, Scancode.return_, Keymod.ctrl, false
  );
  bindWith(
    cmds.exportCut.id, Keycode.kpEnter, Scancode.kpEnter, Keymod.ctrl, false
  );
  bindWith(
    cmds.info.id, Keycode.i, Scancode.i, Keymod.ctrl | Keymod.alt, false
  );
  bindWith(cmds.options.id, Keycode.comma, Scancode.comma, Keymod.ctrl, false);
  // `?` arrives as its own keycode, or as Shift+slash by scancode.
  bind(cmds.help.id, Keycode.question, Scancode.unknown);
  bindWith(
    cmds.help.id, Keycode.unknown, Scancode.slash, Keymod.shift, false
  );
  bind(cmds.jumpTo.id, Keycode.g, Scancode.g);
  bind(cmds.escape.id, Keycode.escape, Scancode.escape);
}

version (unittest) {
  package(yvidtrim):

  import yguilib.commands.registry : CommandPayload, CommandPhase,
    CommandSource;
  import yguilib.controller : Controller, HandleResult;
  import yguilib.events.app_event : AppEvent;

  /// Returns the event of a command as fired by a button press.
  AppEvent fireForTest(CommandDef def) {
    return def.make(null, CommandPayload(
      CommandPhase.press, false, CommandSource.button
    ));
  }

  /// Test stand-in for the event loop's key path: a key event whose
  /// binding may fire (enabled, modal rule, repeat policy) becomes the
  /// command event handled by `ctrl`; otherwise the key reaches `ctrl`
  /// itself unless the modal barrier holds it back. Returns the result of
  /// the last event `ctrl` handled.
  HandleResult dispatchKeyForTest(
    Controller ctrl, UiSystem ui, in AppEvent key
  ) {
    import yguilib.commands.context : globalInputContext;

    assert(key.isKeyboardEvent(), "key event expected");
    const bool down = key.getKind() == AppEvent.Kind.keyDown;
    const b = ui.getCommands().findKeyBinding(key.getKeyData(), !down);
    const bool contextActive = b !is null && (
      b.context == globalInputContext ||
      (!ui.hasBlockingInputContext() && ui.hasInputContext(b.context))
    );
    const bool fires = contextActive
      && ui.getCommands().getStateModel().getEnabled(b.command);
    if (!fires) {
      return ui.hasBlockingInputContext()
        ? HandleResult.nothing() : ctrl.handleEvent(key);
    }
    if (down && key.getKeyData().repeat && !b.repeat) {
      return HandleResult.consumed();
    }
    const payload = CommandPayload(
      down ? CommandPhase.press : CommandPhase.release,
      key.getKeyData().repeat, CommandSource.key
    );
    CommandDef def;
    def.id = b.command;
    return ctrl.handleEvent(def.make(null, payload));
  }
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  const cmds = registerYvidtrimCommands(ui);
  auto reg = ui.getCommands();
  assert(reg.shortcutText(cmds.playPause.id) == "Space");
  assert(reg.shortcutText(cmds.shuttleJ.id) == "J");
  assert(reg.shortcutText(cmds.stepFrameBack.id) == "[ / Left");
  assert(reg.shortcutText(cmds.stepSecondFwd.id) == "Shift+Right");
  assert(reg.shortcutText(cmds.dumpPlan.id) == "Enter");
  assert(reg.shortcutText(cmds.exportCut.id) == "Ctrl+Enter");
  assert(reg.shortcutText(cmds.info.id) == "Ctrl+Alt+I");
  assert(reg.shortcutText(cmds.options.id) == "Ctrl+,");
  assert(reg.isCheckable(cmds.toggleLoop.id));
  assert(reg.isCheckable(cmds.mute.id));
  assert(reg.isCheckable(cmds.fullscreen.id));
  assert(reg.isCheckable(cmds.keepAudio.id));
  assert(!reg.isCheckable(cmds.options.id));
  assert(reg.shortcutText(cmds.jumpTo.id) == "G");
  assert(reg.shortcutText(cmds.help.id) == "? / Shift+/");
  assert(reg.label(cmds.markIn.id) == "Set Mark In");
  assert(isYvidtrimCommand(cmds, cmds.help.id));
  assert(!isYvidtrimCommand(cmds, ui.getEvents().register("test.other")));

  AppEvent.KeyData kd(Keycode k, Scancode sc, ushort mod) {
    return AppEvent.KeyData(1, k, sc, mod, false);
  }

  // Hold commands have press and release bindings; Shift+L is the loop.
  const lPress = reg.findKeyBinding(kd(Keycode.l, Scancode.l, 0), false);
  assert(lPress !is null && lPress.command == cmds.shuttleL.id);
  assert(!lPress.repeat);
  const lRelease = reg.findKeyBinding(kd(Keycode.l, Scancode.l, 0), true);
  assert(lRelease !is null && lRelease.command == cmds.shuttleL.id);
  const loop = reg.findKeyBinding(
    kd(Keycode.l, Scancode.l, Keymod.shift), false
  );
  assert(loop !is null && loop.command == cmds.toggleLoop.id);
  // Exact modifiers: Ctrl+Q is not Q; arrows and brackets repeat.
  assert(reg.findKeyBinding(kd(Keycode.q, Scancode.q, Keymod.ctrl), false)
    is null);
  const right = reg.findKeyBinding(
    kd(Keycode.right, Scancode.right, 0), false
  );
  assert(right !is null && right.repeat);
  import yguilib.commands.context : mainInputContext;

  const esc = reg.findKeyBinding(
    kd(Keycode.escape, Scancode.escape, 0), false
  );
  assert(
    esc !is null && esc.command == cmds.escape.id &&
      esc.context == mainInputContext
  );
  // `?` typed with Shift, and as its own keycode.
  assert(reg.findKeyBinding(
    kd(Keycode.question, Scancode.slash, Keymod.shift), false
  ) !is null);
  assert(reg.findKeyBinding(
    kd(Keycode.question, Scancode.unknown, 0), false
  ) !is null);
}
