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
import yguilib.controller : DefaultController, HandleResult;
import yguilib.events : AppEvent;
import yguilib.events.keyboard : KeyShortcut, Keycode, Keymod, Scancode;
import yguilib.uisystem : UiSystem;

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
  ref ScreenshotControllerBuilder withShortcut(KeyShortcut shortcut) return {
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
  KeyShortcut[] fShortcuts;
  string fDirectory = ".";
  string fPrefix = "screenshot";

  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    fUiSystem = uiSystem;
  }
}

/**
 * Requests a main window screenshot on a matching shortcut and consumes the
 * key event. Saves to `<dir>/<prefix>-YYYYMMDD-HHMMSS.png`, adding `-2`,
 * `-3`, ... before the extension if that file exists. Other events pass
 * through untouched.
 */
final class ScreenshotController : DefaultController {
  @disable this();

  /// Creates the controller from the `builder` settings.
  this(ref ScreenshotControllerBuilder builder) {
    super(builder.fUiSystem);
    // A global tool: keeps working while a dialog is shown.
    inputUnderModal = true;
    fShortcuts = builder.fShortcuts.length > 0
      ? builder.fShortcuts.dup
      : [KeyShortcut(Keycode.f12, Scancode.f12, Keymod.none)];
    fDirectory = builder.fDirectory;
    fPrefix = builder.fPrefix;
  }

  invariant {
    assert(fShortcuts.length > 0);
    assert(fDirectory.length > 0);
    assert(fPrefix.length > 0);
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (!matchesAnyShortcut(ev)) {
      return HandleResult(HandleResult.Result.nothing, false);
    }
    requestScreenshotNow();
    return HandleResult(HandleResult.Result.nothing, true);
  }

private:
  KeyShortcut[] fShortcuts;
  string fDirectory;
  string fPrefix;

  bool matchesAnyShortcut(in AppEvent ev) const {
    foreach (ref const KeyShortcut s; fShortcuts) {
      if (s.matches(ev)) {
        return true;
      }
    }
    return false;
  }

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
    uiSystem().requestScreenshot(path);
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

// Default F12 shortcut: one path in ".", consumed; modifiers are ignored.
unittest {
  import std.algorithm.searching : endsWith, startsWith;
  import std.path : buildPath;

  auto ui = new ScreenshotRecordingUiSystem();
  auto ctrl = ScreenshotControllerBuilder.make(ui).build();
  assert(ctrl.inputUnderModal);

  const HandleResult res =
    ctrl.handleEvent(keyDownEvent(Keycode.f12, Scancode.f12, 0));
  assert(res.consume);
  assert(res.result == HandleResult.Result.nothing);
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

  const HandleResult ctrlRes = ctrl.handleEvent(
    keyDownEvent(Keycode.f12, Scancode.f12, Keymod.lctrl)
  );
  assert(!ctrlRes.consume);
  const HandleResult otherRes =
    ctrl.handleEvent(keyDownEvent(Keycode.a, Scancode.a, 0));
  assert(!otherRes.consume);
  const HandleResult closeRes =
    ctrl.handleEvent(AppEvent(AppEvent.Kind.windowClose));
  assert(!closeRes.isQuit());
  assert(ui.screenshotPaths.length == 1);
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
    .withShortcut(KeyShortcut(Keycode.s, Scancode.s, Keymod.ctrl))
    .withShortcut(KeyShortcut(Keycode.p, Scancode.p, Keymod.shift))
    .withDirectory(dir)
    .withPrefix("shot")
    .build();

  // F12 is not active once custom shortcuts are given.
  ctrl.handleEvent(keyDownEvent(Keycode.f12, Scancode.f12, 0));
  ctrl.handleEvent(keyDownEvent(Keycode.s, Scancode.s, 0));
  assert(ui.screenshotPaths.length == 0);

  ctrl.handleEvent(keyDownEvent(Keycode.s, Scancode.s, Keymod.rctrl));
  ctrl.handleEvent(keyDownEvent(Keycode.p, Scancode.p, Keymod.lshift));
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
