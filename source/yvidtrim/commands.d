/**
 * commands.d - Commands and key bindings of the yvidtrim main window:
 * playback, stepping, marks, view toggles, overlays and quit. Keys and
 * transport buttons fire the same commands, handled by `MainController`;
 * button tooltips and the Help shortcut column come from the bindings.
 */
module yvidtrim.commands;

import yguilib.commands.bindings_json : bindDefaultBindingsJson;
import yguilib.commands.registry : CommandDef, CommandInfo;
import yguilib.events.event_id : EventId;
import yguilib.uisystem : UiSystem;
import yguilib.utils.uiscale : registerUiScaleCommands;
import yvidtrim.assets : defaultKeyBindingsJson;

/// Commands of the yvidtrim main window.
struct YvidtrimCommands {
  /// Quits the application.
  CommandDef quit;
  /// Opens a video file via the file dialog.
  CommandDef openFile;
  /// Toggles audio mute.
  CommandDef mute;
  /// Toggles fullscreen.
  CommandDef fullscreen;
  /// Cycles the viewport UI mode.
  CommandDef viewMode;
  /// Toggles the full preview of the export options.
  CommandDef preview;
  /// Shows the video at 100%.
  CommandDef zoomActual;
  /// Fits the video to the window.
  CommandDef zoomFit;
  /// Toggles between 100% and fit (the status bar zoom button).
  CommandDef zoomToggle;
  /// Zooms one step in / out.
  CommandDef zoomIn, zoomOut;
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
  /// Cycles what the step buttons do: frame, half speed, second.
  CommandDef cycleStepMode;
  /// Steps one second back / forward.
  CommandDef stepSecondBack, stepSecondFwd;
  /// Sets Mark In / Mark Out at the playhead.
  CommandDef markIn, markOut;
  /// Moves the playhead to Mark In / Mark Out.
  CommandDef jumpMarkIn, jumpMarkOut;
  /// Moves the playhead to the start / end of the media.
  CommandDef jumpStart, jumpEnd;
  /// Dumps the export commands to stdout.
  CommandDef dumpPlan;
  /// Dumps the commands and runs the export.
  CommandDef exportCut;
  /// Opens the "Jump to timecode" dialog.
  CommandDef jumpTo;
  /// Opens the Media Information dialog.
  CommandDef info;
  /// Opens the Export Options dialog.
  CommandDef options;
  /// Toggles keeping audio tracks in exported video.
  CommandDef keepAudio;
  /// Toggles whether the Export button dumps the plan to stdout instead.
  CommandDef exportButtonDumps;
  /// Toggles re-encoding with ffmpeg's defaults instead of the smart cut.
  CommandDef reencode;
  /// Toggles copying the source audio stream when re-encoding.
  CommandDef copyAudio;
  /// Toggles explicit video codec selection when re-encoding.
  CommandDef videoCodec;
  /// Toggles explicit audio codec selection when re-encoding.
  CommandDef audioCodec;
  /// Toggles video cropping.
  CommandDef crop;
  /// Toggles padding cropped video to even dimensions.
  CommandDef cropPadEven;
  /// Starts interactive crop area selection on the video.
  CommandDef cropSelect;
  /// Toggles video scaling.
  CommandDef scale;
  /// Toggles keeping the aspect ratio of the scale dimensions.
  CommandDef scaleKeepAspect;
  /// Toggles padding scaled video to even dimensions.
  CommandDef scalePadEven;
  /// Toggles mirroring the exported video left to right.
  CommandDef flipHorizontal;
  /// Toggles mirroring the exported video top to bottom.
  CommandDef flipVertical;
  /// Toggles rotating the exported video.
  CommandDef rotate;
  /// Opens the keyboard shortcuts Help dialog.
  CommandDef help;
  /// Leaves fullscreen (Esc without a dialog).
  CommandDef escape;
  /// Sets Mark In / Mark Out back to the start / end of the media.
  CommandDef resetMarks;
  /// Saves the displayed frame, cropped and scaled, as a PNG.
  CommandDef saveFrame;
  /// Enables scaling and opens the Scale options at the width field.
  CommandDef scaleOptions;
}

/// Registers the yvidtrim commands and binds their default keys
/// (`assets/yvidtrim/key_bindings.json`), and the UI scale commands of
/// `yguilib.utils.uiscale`, which the view names. Call once per `UiSystem`,
/// before building the view and the controller; returns the command set.
YvidtrimCommands registerYvidtrimCommands(UiSystem ui) {
  assert(ui !is null, "UiSystem must not be null");
  auto reg = ui.getCommands();
  const cmds = reg.registerSet!YvidtrimCommands("yvidtrim.cmd", [
    CommandInfo("quit", "Quit"),
    CommandInfo("openFile", "Open video file"),
    CommandInfo("mute", "Toggle sound mute", true),
    CommandInfo("fullscreen", "Toggle fullscreen", true),
    CommandInfo("viewMode", "Cycle viewport UI"),
    CommandInfo("preview", "Full preview", true),
    CommandInfo("zoomActual", "Zoom to 100%"),
    CommandInfo("zoomFit", "Zoom to fit"),
    CommandInfo("zoomToggle", "Toggle zoom 100% / fit"),
    CommandInfo("zoomIn", "Zoom in"),
    CommandInfo("zoomOut", "Zoom out"),
    CommandInfo("playPause", "Play / Pause"),
    CommandInfo("shuttleK", "Stop shuttle"),
    CommandInfo("shuttleJ", "Shuttle backward"),
    CommandInfo("shuttleL", "Shuttle forward"),
    CommandInfo("toggleLoop", "Toggle loop between In and Out", true),
    CommandInfo("stepFrameBack", "Previous frame"),
    CommandInfo("stepFrameFwd", "Next frame"),
    CommandInfo("cycleStepMode", "Cycle step mode"),
    CommandInfo("stepSecondBack", "Step back 1 second"),
    CommandInfo("stepSecondFwd", "Step forward 1 second"),
    CommandInfo("markIn", "Set Mark In"),
    CommandInfo("markOut", "Set Mark Out"),
    CommandInfo("jumpMarkIn", "Jump to Mark In"),
    CommandInfo("jumpMarkOut", "Jump to Mark Out"),
    CommandInfo("jumpStart", "Jump to start"),
    CommandInfo("jumpEnd", "Jump to end"),
    CommandInfo("dumpPlan", "Dump export commands to stdout"),
    CommandInfo("exportCut", "Export"),
    CommandInfo("jumpTo", "Jump to timecode"),
    CommandInfo("info", "Media Information"),
    CommandInfo("options", "Export Options"),
    CommandInfo("keepAudio", "Keep audio", true),
    CommandInfo("exportButtonDumps", "Export button dumps plan", true),
    CommandInfo("reencode", "Reencode", true),
    CommandInfo("copyAudio", "Copy original audio stream", true),
    CommandInfo("videoCodec", "Video codec", true),
    CommandInfo("audioCodec", "Audio codec", true),
    CommandInfo("crop", "Crop video", true),
    CommandInfo("cropPadEven", "Pad crop to even dimensions", true),
    CommandInfo("cropSelect", "Select crop area"),
    CommandInfo("scale", "Scale video", true),
    CommandInfo("scaleKeepAspect", "Keep aspect ratio when scaling", true),
    CommandInfo("scalePadEven", "Pad scaled video to even dimensions", true),
    CommandInfo("flipHorizontal", "Flip video horizontally", true),
    CommandInfo("flipVertical", "Flip video vertically", true),
    CommandInfo("rotate", "Rotate video", true),
    CommandInfo("help", "Keyboard Shortcuts"),
    CommandInfo("escape", "Leave fullscreen"),
    CommandInfo("resetMarks", "Reset In and Out"),
    CommandInfo("saveFrame", "Save frame as PNG"),
    CommandInfo("scaleOptions", "Scale to width"),
  ]);
  const bound = bindDefaultBindingsJson(reg, defaultKeyBindingsJson);
  assert(bound.skipped == 0, "invalid default key bindings");
  registerUiScaleCommands(ui);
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

version (unittest) {
  package(yvidtrim):

  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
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
  assert(reg.shortcutText(cmds.dumpPlan.id) == "Return / Keypad Enter");
  assert(reg.shortcutText(cmds.exportCut.id) ==
    "Ctrl+Return / Ctrl+Keypad Enter");
  assert(reg.shortcutText(cmds.info.id) == "Ctrl+Alt+I");
  assert(reg.shortcutText(cmds.options.id) == "Ctrl+,");
  assert(reg.isCheckable(cmds.toggleLoop.id));
  assert(reg.isCheckable(cmds.mute.id));
  assert(reg.isCheckable(cmds.fullscreen.id));
  assert(reg.isCheckable(cmds.keepAudio.id));
  assert(reg.isCheckable(cmds.copyAudio.id));
  assert(reg.isCheckable(cmds.crop.id));
  assert(reg.isCheckable(cmds.cropPadEven.id));
  assert(!reg.isCheckable(cmds.options.id));
  assert(!reg.isCheckable(cmds.cropSelect.id));
  assert(reg.shortcutText(cmds.cropSelect.id) == "C");
  assert(reg.shortcutText(cmds.jumpTo.id) == "G");
  assert(reg.shortcutText(cmds.resetMarks.id) == "R");
  assert(reg.shortcutText(cmds.saveFrame.id) == "Ctrl+S");
  assert(reg.shortcutText(cmds.openFile.id) == "Ctrl+O");
  assert(reg.shortcutText(cmds.scaleOptions.id) == "S");
  assert(reg.shortcutText(cmds.help.id) == "? / Shift+/");
  assert(reg.label(cmds.markIn.id) == "Set Mark In");
  assert(isYvidtrimCommand(cmds, cmds.help.id));
  assert(isYvidtrimCommand(cmds, cmds.crop.id));
  assert(isYvidtrimCommand(cmds, cmds.cropPadEven.id));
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
