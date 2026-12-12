/**
 * screenshot.d - Keyboard-triggered main window screenshots.
 *
 * `ScreenshotController` saves a PNG of the main window (through
 * `UiSystem.requestScreenshot`) when one of its shortcuts is pressed. Build
 * it with `ScreenshotControllerBuilder`; the defaults are F12, the current
 * directory and the `screenshot` file name prefix.
 */
module yguilib.utils.screenshot;

import std.datetime.systime : SysTime;
import yguilib.commands.context : globalInputContext;
import yguilib.commands.registry : CommandDef, CommandInfo, CommandPhase,
  KeyBinding;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.uisystem : UiSystem;

/// Command set of `ScreenshotController` (prefix `"yguilib.screenshot"`).
struct ScreenshotCommands {
  /// Captures a screenshot of the main window.
  CommandDef capture;
}

/// Fluent builder for `ScreenshotController`.
struct ScreenshotControllerBuilder {
  @disable this();

  /// Creates a builder with default settings for a controller on
  /// `uiSystem`.
  static ScreenshotControllerBuilder make(UiSystem uiSystem) {
    return ScreenshotControllerBuilder(uiSystem);
  }

  invariant {
    assert(fUiSystem !is null);
    assert(fDirectory.length > 0);
    assert(fPrefix.length > 0);
  }

  /// Adds a shortcut that triggers a screenshot. May be called more than
  /// once; without any call the shortcut is plain F12.
  ref ScreenshotControllerBuilder withShortcut(KeyChord shortcut) return {
    fShortcuts ~= shortcut;
    return this;
  }

  /// Sets the non-empty save directory (default `"."`). It is created on
  /// the first screenshot if missing.
  ref ScreenshotControllerBuilder withDirectory(string directory) return {
    assert(directory.length > 0, "directory must not be empty");
    fDirectory = directory;
    return this;
  }

  /// Sets the non-empty file name prefix (default `"screenshot"`).
  ref ScreenshotControllerBuilder withPrefix(string prefix) return {
    assert(prefix.length > 0, "prefix must not be empty");
    fPrefix = prefix;
    return this;
  }

  /// Creates the controller; push it onto the `UiSystem` to activate it.
  ScreenshotController build() {
    return new ScreenshotController(this);
  }

private:
  UiSystem fUiSystem;
  KeyChord[] fShortcuts;
  string fDirectory = ".";
  string fPrefix = "screenshot";

  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    fUiSystem = uiSystem;
  }
}

/**
 * Requests a main window screenshot on a matching global command shortcut
 * (registered under `"yguilib.screenshot"` in `globalInputContext`). Saves to
 * `<dir>/<prefix>-YYYYMMDD-HHMMSS.png`, adding `-2`, `-3`, ... before the
 * extension if that file exists. Only one `ScreenshotController` should be
 * created per `UiSystem`. Other events pass through untouched.
 */
final class ScreenshotController : DefaultController {
  @disable this();

  /// Creates the controller from the `builder` settings.
  this(ref ScreenshotControllerBuilder builder) {
    super(builder.fUiSystem);
    auto cmds = builder.fUiSystem.getCommands();
    fCommands = cmds.registerSet!ScreenshotCommands(
      "yguilib.screenshot",
      [CommandInfo("capture", "Take screenshot")]
    );
    const KeyChord[] shortcuts = builder.fShortcuts.length > 0
      ? builder.fShortcuts
      : [KeyChord(Keycode.f12, Scancode.f12, Keymod.none)];
    if (cmds.bindings(fCommands.capture.id).length == 0) {
      foreach (chord; shortcuts) {
        KeyBinding b;
        b.chord = chord;
        b.command = fCommands.capture.id;
        b.context = globalInputContext;
        cmds.bindKey(b);
      }
    }
    fDirectory = builder.fDirectory;
    fPrefix = builder.fPrefix;
  }

  invariant {
    assert(fDirectory.length > 0);
    assert(fPrefix.length > 0);
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (fCommands.capture.matches(ev) &&
        fCommands.capture.payload(ev).phase == CommandPhase.press) {
      requestScreenshotNow();
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

private:
  ScreenshotCommands fCommands;
  string fDirectory;
  string fPrefix;

  /// Ensures the directory exists and requests the screenshot; logs and
  /// skips the request if the directory cannot be created.
  void requestScreenshotNow() {
    import std.datetime.systime : Clock;
    import std.file : FileException, exists, mkdirRecurse;
    import std.logger : errorf, tracef;

    if (!exists(fDirectory)) {
      try {
        mkdirRecurse(fDirectory);
      } catch (FileException e) {
        errorf("screenshot: cannot create directory %s: %s",
          fDirectory, e.msg);
        return;
      }
    }
    const string path =
      uniquePathFromDirPrefixTime(fDirectory, fPrefix, Clock.currTime());
    tracef("screenshot: requesting %s", path);
    getUiSystem().requestScreenshot(path);
  }
}

/**
 * Returns the file name `<prefix>-YYYYMMDD-HHMMSS.png` (in the current
 * directory) for the time `t`.
 */
string pngPathFromPrefixTime(string prefix, SysTime t) {
  import std.format : format;

  return format(
    "%s-%04d%02d%02d-%02d%02d%02d.png",
    prefix, t.year, cast(int) t.month, t.day, t.hour, t.minute, t.second
  );
}

unittest {
  import std.datetime.date : DateTime;

  const SysTime t = SysTime(DateTime(2026, 3, 7, 9, 5, 4));
  assert(
    pngPathFromPrefixTime("offscreen", t) == "offscreen-20260307-090504.png"
  );
}

private:

/// Returns `buildPath(dir, pngPathFromPrefixTime(prefix, t))`, or the first
/// free variant with a `-2`, `-3`, ... suffix before `.png`.
string uniquePathFromDirPrefixTime(string dir, string prefix, SysTime t) {
  import std.conv : to;
  import std.file : exists;
  import std.path : buildPath, stripExtension;

  const string base = buildPath(dir, pngPathFromPrefixTime(prefix, t));
  if (!exists(base)) {
    return base;
  }
  const string stem = stripExtension(base);
  for (uint n = 2; ; n++) {
    const string candidate = stem ~ "-" ~ to!string(n) ~ ".png";
    if (!exists(candidate)) {
      return candidate;
    }
  }
}

version (unittest) {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  /// Headless `UiSystem` that records `requestScreenshot` paths.
  final class ScreenshotRecordingUiSystem : UiSystemImpl {
    string[] screenshotPaths;

    this() {
      super(null);
    }

    override void requestScreenshot(string path) {
      screenshotPaths ~= path;
    }
  }

  /// Returns a key-down event for `kc`/`sc` with modifiers `mod`.
  AppEvent keyDownEvent(Keycode kc, Scancode sc, ushort mod) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown, AppEvent.KeyData(1, kc, sc, mod, false)
    );
  }

  /// Dispatches a key-down event and any resulting queued command events.
  void dispatchKey(
    ScreenshotRecordingUiSystem ui, Keycode kc, Scancode sc, ushort mod
  ) {
    ui.dispatchForTest(keyDownEvent(kc, sc, mod));
    foreach (ev; ui.takeQueuedForTest()) {
      ui.dispatchForTest(ev);
    }
  }

  /// Returns a fresh, not yet created temporary directory path.
  string tempDirPathFromName(string name) {
    import std.conv : to;
    import std.file : tempDir;
    import std.path : buildPath;
    import std.process : thisProcessID;

    return buildPath(
      tempDir(), "yguilib-" ~ name ~ "-" ~ to!string(thisProcessID())
    );
  }
}

// Default F12 shortcut: one path in ".", fires even under a blocking context.
unittest {
  import std.algorithm.searching : endsWith, startsWith;
  import std.path : buildPath;
  import yguilib.commands.context : dialogInputContext;

  auto ui = new ScreenshotRecordingUiSystem();
  auto ctrl = ScreenshotControllerBuilder.make(ui).build();
  ui.pushController(ctrl);

  dispatchKey(ui, Keycode.f12, Scancode.f12, 0);
  assert(ui.screenshotPaths.length == 1);
  assert(ui.screenshotPaths[0].startsWith(buildPath(".", "screenshot-")));
  assert(ui.screenshotPaths[0].endsWith(".png"));
  {
    import std.algorithm.searching : all;
    import std.ascii : isDigit;
    import std.path : baseName;

    // Time stamp of `screenshot-YYYYMMDD-HHMMSS[-N].png`.
    const string name = baseName(ui.screenshotPaths[0]);
    assert(name[11 .. 19].all!isDigit);
    assert(name[19] == '-');
    assert(name[20 .. 26].all!isDigit);
  }

  // Global command still fires while a blocking dialog context is active.
  ui.pushInputContext(dialogInputContext, true);
  dispatchKey(ui, Keycode.f12, Scancode.f12, 0);
  assert(ui.screenshotPaths.length == 2);
  ui.popInputContext(dialogInputContext);

  dispatchKey(ui, Keycode.f12, Scancode.f12, Keymod.lctrl);
  dispatchKey(ui, Keycode.a, Scancode.a, 0);
  const HandleResult closeRes =
    ctrl.handleEvent(AppEvent(AppEvent.Kind.windowClose));
  assert(!closeRes.isQuit());
  assert(ui.screenshotPaths.length == 2);
}

// Custom shortcuts, directory (created on demand) and prefix.
unittest {
  import std.algorithm.searching : startsWith;
  import std.file : exists, isDir, rmdirRecurse;
  import std.path : baseName, buildPath, dirName;

  const string root = tempDirPathFromName("screenshot-custom");
  scope (exit) {
    if (exists(root)) {
      rmdirRecurse(root);
    }
  }
  const string dir = buildPath(root, "shots");

  auto ui = new ScreenshotRecordingUiSystem();
  auto ctrl = ScreenshotControllerBuilder.make(ui)
    .withShortcut(KeyChord(Keycode.s, Scancode.s, Keymod.ctrl))
    .withShortcut(KeyChord(Keycode.p, Scancode.p, Keymod.shift))
    .withDirectory(dir)
    .withPrefix("shot")
    .build();
  ui.pushController(ctrl);

  // F12 is not active once custom shortcuts are given.
  dispatchKey(ui, Keycode.f12, Scancode.f12, 0);
  dispatchKey(ui, Keycode.s, Scancode.s, 0);
  assert(ui.screenshotPaths.length == 0);

  dispatchKey(ui, Keycode.s, Scancode.s, Keymod.rctrl);
  dispatchKey(ui, Keycode.p, Scancode.p, Keymod.lshift);
  assert(ui.screenshotPaths.length == 2);
  assert(exists(dir) && isDir(dir));
  foreach (p; ui.screenshotPaths) {
    assert(dirName(p) == dir);
    assert(baseName(p).startsWith("shot-"));
  }
}

// Existing files get a -2, -3, ... suffix.
unittest {
  import std.datetime.date : DateTime;
  import std.file : exists, mkdirRecurse, rmdirRecurse, write;
  import std.path : buildPath;

  const string dir = tempDirPathFromName("screenshot-collide");
  mkdirRecurse(dir);
  scope (exit) {
    if (exists(dir)) {
      rmdirRecurse(dir);
    }
  }

  const SysTime t = SysTime(DateTime(2026, 3, 7, 9, 5, 4));
  const string first = buildPath(dir, "s-20260307-090504.png");
  assert(uniquePathFromDirPrefixTime(dir, "s", t) == first);

  write(first, "x");
  const string second = buildPath(dir, "s-20260307-090504-2.png");
  assert(uniquePathFromDirPrefixTime(dir, "s", t) == second);

  write(second, "x");
  assert(
    uniquePathFromDirPrefixTime(dir, "s", t)
      == buildPath(dir, "s-20260307-090504-3.png")
  );
}
