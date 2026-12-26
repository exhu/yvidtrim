/// Command-line argument parsing for the `yvidtrim` application.
module yvidtrim.cli;

import std.typecons : Nullable;
import yvidtrim.version_info : yvidtrimAboutText;

public:

/// Default initial window width in logic units.
enum int defaultWindowWidth = 1280;
/// Default initial window height in logic units.
enum int defaultWindowHeight = 720;

/// Outcome action requested after parsing command-line arguments.
enum CliAction {
  run,
  exitOk,
  exitError,
  resetScale,
}

/// Result of validating an `--output-dir` path on the filesystem.
enum DirCheckStatus {
  ok,
  notFound,
  notADir,
}

/// Parsed command-line options for running the player.
struct CliOptions {
  string inputPath;
  string explicitOutput;
  string outputDir;
  bool overwrite;
  bool swDecode;
  bool resetScale;
  bool fullscreen;
  /// Start with the tutorial, also if it has been shown before.
  bool showTutorial;
  int windowWidth = defaultWindowWidth;
  int windowHeight = defaultWindowHeight;
}

/// Filesystem check callback for `--output-dir`.
alias DirCheckFn = DirCheckStatus delegate(string);
/// Shortcut help text callback for `--keys`.
alias KeysTextFn = string delegate();

/// Testable hooks for filesystem and shortcut-help dependencies.
struct CliHooks {
  DirCheckFn dirCheck;
  KeysTextFn keysText;
}

/// Result of parsing command-line arguments.
struct CliParseResult {
  CliAction action = CliAction.exitError;
  CliOptions options;
  string outputText;
  string errorText;
  int exitCode = 1;
}

/// Parses `rawArgs` into an action, options, and any stdout/stderr text.
CliParseResult parseCliArgs(const(string)[] rawArgs) {
  import std.functional : toDelegate;

  return parseCliArgsWithHooks(
    rawArgs,
    CliHooks(toDelegate(&defaultDirCheck), toDelegate(&defaultKeysText))
  );
}

/**
 * Parses `rawArgs` using `dirCheck` to validate `--output-dir`.
 * `dirCheck` must not be null.
 */
CliParseResult parseCliArgsWithDirCheck(
  const(string)[] rawArgs,
  DirCheckFn dirCheck
) {
  import std.functional : toDelegate;

  return parseCliArgsWithHooks(
    rawArgs, CliHooks(dirCheck, toDelegate(&defaultKeysText))
  );
}

/**
 * Parses `rawArgs` using `hooks` for `--output-dir` and `--keys`.
 * `hooks.dirCheck` and `hooks.keysText` must not be null.
 */
CliParseResult parseCliArgsWithHooks(
  const(string)[] rawArgs,
  CliHooks hooks
) {
  import std.getopt : config, getopt, GetOptException;

  assert(hooks.dirCheck !is null, "dirCheck must not be null");
  assert(hooks.keysText !is null, "keysText must not be null");
  CliParseResult res;
  string[] args = rawArgs.length > 0 ? rawArgs.dup : ["yvidtrim"];
  bool showVersion = false;
  bool showKeys = false;
  string windowSizeSpec;

  try {
    auto helpInfo = getopt(
      args,
      config.bundling,
      "o|output", "Output media file path", &res.options.explicitOutput,
      "d|output-dir", "Output directory for auto-named exports",
      &res.options.outputDir,
      "y|overwrite", "Overwrite existing output file", &res.options.overwrite,
      "sw-decode", "Force software video decoding (disable VAAPI)",
      &res.options.swDecode,
      "reset-scale", "Reset saved UI scaling to 100%",
      &res.options.resetScale,
      "fullscreen", "Start in fullscreen mode", &res.options.fullscreen,
      "tutorial", "Start with the tutorial", &res.options.showTutorial,
      "window-size", "Start with window size WxH (logic units)",
      &windowSizeSpec,
      "keys", "Show keyboard shortcuts and exit", &showKeys,
      "V|version", "Show version information", &showVersion
    );
    if (showVersion) {
      return exitOkResult(yvidtrimAboutText() ~ "\n");
    }
    if (helpInfo.helpWanted) {
      return exitOkResult(formatHelpText(helpInfo.options));
    }
    if (showKeys) {
      return exitOkResult(ensureTrailingNewline(hooks.keysText()));
    }
  } catch (GetOptException ex) {
    return exitErrorResult(
      "Error: " ~ ex.msg ~ "\nRun 'yvidtrim --help' for usage.\n"
    );
  }

  if (windowSizeSpec.length > 0) {
    const parsed = parseWindowSize(windowSizeSpec);
    if (parsed.isNull) {
      return exitErrorResult(
        "Error: invalid --window-size '" ~ windowSizeSpec
        ~ "', expected WxH with positive integers.\n"
      );
    }
    res.options.windowWidth = parsed.get().width;
    res.options.windowHeight = parsed.get().height;
  }

  const string outErr = validateOutputOptions(res.options, hooks.dirCheck);
  if (outErr.length > 0) {
    return exitErrorResult(outErr);
  }

  if (args.length == 1 && res.options.resetScale) {
    res.action = CliAction.resetScale;
    res.exitCode = 0;
    return res;
  }

  if (args.length == 1) {
    res.action = CliAction.run;
    res.exitCode = 0;
    return res;
  }

  if (args.length != 2 || args[1].length == 0) {
    return exitErrorResult(
      "Error: expected at most one <media-file> argument.\n"
      ~ "Usage: yvidtrim [options] [media-file]\n"
    );
  }

  res.options.inputPath = args[1];
  res.action = CliAction.run;
  res.exitCode = 0;
  return res;
}

private:

struct WindowSize {
  int width;
  int height;
}

DirCheckStatus defaultDirCheck(string dir) {
  import std.file : exists, isDir;

  if (!exists(dir)) {
    return DirCheckStatus.notFound;
  }
  return isDir(dir) ? DirCheckStatus.ok : DirCheckStatus.notADir;
}

string defaultKeysText() {
  import std.process : environment;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.commands : registerYvidtrimCommands;
  import yvidtrim.uitree.overlays : helpShortcutsText;
  import yvidtrim.user_config : loadUserKeyBindings, userKeyBindingsPath;

  auto ui = makeHeadlessUiSystem();
  registerYvidtrimCommands(ui);
  loadUserKeyBindings(
    ui.getCommands(),
    userKeyBindingsPath((name) => environment.get(name))
  );
  return helpShortcutsText(ui);
}

Nullable!WindowSize parseWindowSize(string spec) {
  import std.algorithm.iteration : splitter;
  import std.conv : ConvException, to;
  import std.string : toLower;

  const string lower = spec.toLower();
  int[2] dims;
  size_t count = 0;
  foreach (part; lower.splitter('x')) {
    if (count >= 2 || part.length == 0) {
      return Nullable!WindowSize.init;
    }
    try {
      dims[count] = to!int(part);
    } catch (ConvException) {
      return Nullable!WindowSize.init;
    }
    count++;
  }
  if (count != 2 || dims[0] <= 0 || dims[1] <= 0) {
    return Nullable!WindowSize.init;
  }
  return Nullable!WindowSize(WindowSize(dims[0], dims[1]));
}

string ensureTrailingNewline(string text) {
  if (text.length == 0 || text[$ - 1] == '\n') {
    return text;
  }
  return text ~ "\n";
}

string validateOutputOptions(
  in CliOptions opts,
  DirCheckStatus delegate(string) dirCheck
) {
  if (opts.explicitOutput.length > 0 && opts.outputDir.length > 0) {
    return "Error: --output and --output-dir cannot be used together.\n";
  }
  if (opts.outputDir.length == 0) {
    return "";
  }
  final switch (dirCheck(opts.outputDir)) {
    case DirCheckStatus.ok:
      return "";
    case DirCheckStatus.notFound:
      return "Error: output directory '" ~ opts.outputDir
        ~ "' does not exist.\n";
    case DirCheckStatus.notADir:
      return "Error: output directory '" ~ opts.outputDir
        ~ "' is not a directory.\n";
  }
}

string formatHelpText(T)(T options) {
  import std.array : appender;
  import std.getopt : defaultGetoptFormatter;

  auto buf = appender!string();
  defaultGetoptFormatter(
    buf, "Usage: yvidtrim [options] [media-file]", options
  );
  return buf.data;
}

CliParseResult exitOkResult(string text) {
  CliParseResult res;
  res.action = CliAction.exitOk;
  res.outputText = text;
  res.exitCode = 0;
  return res;
}

CliParseResult exitErrorResult(string text) {
  CliParseResult res;
  res.action = CliAction.exitError;
  res.errorText = text;
  res.exitCode = 1;
  return res;
}

unittest {
  import std.algorithm.searching : canFind;

  import yvidtrim.version_info : yvidtrimRepoUrl, yvidtrimVersionBanner;

  const string about = yvidtrimAboutText();

  auto rVerLong = parseCliArgs(["yvidtrim", "--version"]);
  assert(rVerLong.action == CliAction.exitOk);
  assert(rVerLong.exitCode == 0);
  assert(rVerLong.outputText == about ~ "\n");
  assert(rVerLong.outputText.canFind(yvidtrimVersionBanner()));
  assert(rVerLong.outputText.canFind(yvidtrimRepoUrl));
  assert(rVerLong.errorText.length == 0);

  auto rVerShort = parseCliArgs(["yvidtrim", "-V"]);
  assert(rVerShort.action == CliAction.exitOk);
  assert(rVerShort.exitCode == 0);
  assert(rVerShort.outputText == about ~ "\n");

  auto rHelp = parseCliArgs(["yvidtrim", "--help"]);
  assert(rHelp.action == CliAction.exitOk);
  assert(rHelp.exitCode == 0);
  assert(rHelp.outputText.canFind("Usage: yvidtrim [options] [media-file]"));
  assert(rHelp.outputText.canFind("--output"));
  assert(rHelp.outputText.canFind("--output-dir"));
  assert(rHelp.outputText.canFind("--overwrite"));
  assert(rHelp.outputText.canFind("--version"));
  assert(rHelp.outputText.canFind("--sw-decode"));
  assert(rHelp.outputText.canFind("--reset-scale"));
  assert(rHelp.outputText.canFind("--fullscreen"));
  assert(rHelp.outputText.canFind("--tutorial"));
  assert(rHelp.outputText.canFind("--window-size"));
  assert(rHelp.outputText.canFind("--keys"));

  auto rValid = parseCliArgs([
    "yvidtrim", "-o", "out.mp4", "-y", "clip.mp4"
  ]);
  assert(rValid.action == CliAction.run);
  assert(rValid.exitCode == 0);
  assert(rValid.options.inputPath == "clip.mp4");
  assert(rValid.options.explicitOutput == "out.mp4");
  assert(rValid.options.outputDir.length == 0);
  assert(rValid.options.overwrite);
  assert(!rValid.options.swDecode);
  assert(!rValid.options.showTutorial);

  auto rTutorial = parseCliArgs(["yvidtrim", "--tutorial", "clip.mp4"]);
  assert(rTutorial.action == CliAction.run);
  assert(rTutorial.exitCode == 0);
  assert(rTutorial.options.showTutorial);
  assert(rTutorial.options.inputPath == "clip.mp4");

  auto rTutorialOnly = parseCliArgs(["yvidtrim", "--tutorial"]);
  assert(rTutorialOnly.action == CliAction.run);
  assert(rTutorialOnly.exitCode == 0);
  assert(rTutorialOnly.options.showTutorial);
  assert(rTutorialOnly.options.inputPath.length == 0);

  auto rSw = parseCliArgs(["yvidtrim", "--sw-decode", "clip.mp4"]);
  assert(rSw.action == CliAction.run);
  assert(rSw.exitCode == 0);
  assert(rSw.options.inputPath == "clip.mp4");
  assert(rSw.options.swDecode);

  auto rDirValid = parseCliArgsWithDirCheck(
    ["yvidtrim", "-d", "/exports", "clip.mp4"],
    (string dir) => dir == "/exports"
      ? DirCheckStatus.ok
      : DirCheckStatus.notFound
  );
  assert(rDirValid.action == CliAction.run);
  assert(rDirValid.exitCode == 0);
  assert(rDirValid.options.outputDir == "/exports");
  assert(rDirValid.options.inputPath == "clip.mp4");
  assert(!rDirValid.options.overwrite);

  auto rDirOverwrite = parseCliArgsWithDirCheck(
    ["yvidtrim", "--output-dir", "/exports", "-y", "clip.mp4"],
    (string dir) => DirCheckStatus.ok
  );
  assert(rDirOverwrite.action == CliAction.run);
  assert(rDirOverwrite.options.outputDir == "/exports");
  assert(rDirOverwrite.options.overwrite);

  auto rDirMissing = parseCliArgsWithDirCheck(
    ["yvidtrim", "-d", "/missing", "clip.mp4"],
    (string dir) => DirCheckStatus.notFound
  );
  assert(rDirMissing.action == CliAction.exitError);
  assert(rDirMissing.exitCode == 1);
  assert(
    rDirMissing.errorText
      == "Error: output directory '/missing' does not exist.\n"
  );

  auto rDirNotDir = parseCliArgsWithDirCheck(
    ["yvidtrim", "-d", "/tmp/file.txt", "clip.mp4"],
    (string dir) => DirCheckStatus.notADir
  );
  assert(rDirNotDir.action == CliAction.exitError);
  assert(rDirNotDir.exitCode == 1);
  assert(
    rDirNotDir.errorText
      == "Error: output directory '/tmp/file.txt' is not a directory.\n"
  );

  auto rConflict = parseCliArgsWithDirCheck(
    ["yvidtrim", "-d", "/exports", "-o", "/out.mp4", "clip.mp4"],
    (string dir) => DirCheckStatus.ok
  );
  assert(rConflict.action == CliAction.exitError);
  assert(rConflict.exitCode == 1);
  assert(
    rConflict.errorText
      == "Error: --output and --output-dir cannot be used together.\n"
  );

  auto rVerIgnoresBadDir = parseCliArgsWithDirCheck(
    ["yvidtrim", "--version", "-d", "/missing"],
    (string dir) => DirCheckStatus.notFound
  );
  assert(rVerIgnoresBadDir.action == CliAction.exitOk);
  assert(rVerIgnoresBadDir.exitCode == 0);
  assert(rVerIgnoresBadDir.outputText == about ~ "\n");

  auto rMissing = parseCliArgs(["yvidtrim"]);
  assert(rMissing.action == CliAction.run);
  assert(rMissing.exitCode == 0);
  assert(rMissing.options.inputPath.length == 0);

  auto rExtra = parseCliArgs(["yvidtrim", "a.mp4", "b.mp4"]);
  assert(rExtra.action == CliAction.exitError);
  assert(rExtra.exitCode == 1);

  auto rInvalid = parseCliArgs(["yvidtrim", "--unknown-flag", "a.mp4"]);
  assert(rInvalid.action == CliAction.exitError);
  assert(rInvalid.exitCode == 1);
  assert(rInvalid.errorText.canFind("--help"));

  auto rResetOnly = parseCliArgs(["yvidtrim", "--reset-scale"]);
  assert(rResetOnly.action == CliAction.resetScale);
  assert(rResetOnly.exitCode == 0);
  assert(rResetOnly.options.resetScale);
  assert(rResetOnly.options.inputPath.length == 0);

  auto rResetWithFile = parseCliArgs([
    "yvidtrim", "--reset-scale", "--fullscreen", "--window-size", "800x480",
    "clip.mp4"
  ]);
  assert(rResetWithFile.action == CliAction.run);
  assert(rResetWithFile.exitCode == 0);
  assert(rResetWithFile.options.resetScale);
  assert(rResetWithFile.options.fullscreen);
  assert(rResetWithFile.options.windowWidth == 800);
  assert(rResetWithFile.options.windowHeight == 480);
  assert(rResetWithFile.options.inputPath == "clip.mp4");

  auto rUpperX = parseCliArgs([
    "yvidtrim", "--window-size", "1920X1080", "clip.mp4"
  ]);
  assert(rUpperX.action == CliAction.run);
  assert(rUpperX.options.windowWidth == 1920);
  assert(rUpperX.options.windowHeight == 1080);

  foreach (badSize; [
    "0x480", "800x0", "10x-480", "abc", "800", "800x480x2", "800x", "x480"
  ]) {
    auto rBadSize = parseCliArgs([
      "yvidtrim", "--window-size", badSize, "clip.mp4"
    ]);
    assert(rBadSize.action == CliAction.exitError);
    assert(rBadSize.exitCode == 1);
    assert(rBadSize.errorText.canFind("--window-size"));
  }

  auto rNegWidth = parseCliArgs([
    "yvidtrim", "--window-size=-10x480", "clip.mp4"
  ]);
  assert(rNegWidth.action == CliAction.exitError);
  assert(rNegWidth.exitCode == 1);
  assert(rNegWidth.errorText.canFind("--window-size"));

  auto rKeysHook = parseCliArgsWithHooks(
    ["yvidtrim", "--keys"],
    CliHooks(
      (string dir) => DirCheckStatus.ok,
      () => "CUSTOM KEYS"
    )
  );
  assert(rKeysHook.action == CliAction.exitOk);
  assert(rKeysHook.exitCode == 0);
  assert(rKeysHook.outputText == "CUSTOM KEYS\n");

  auto rKeysDefault = parseCliArgs(["yvidtrim", "--keys"]);
  assert(rKeysDefault.action == CliAction.exitOk);
  assert(rKeysDefault.exitCode == 0);
  assert(rKeysDefault.outputText.canFind("PLAYBACK & J-K-L SHUTTLE"));
  assert(rKeysDefault.outputText.canFind(yvidtrimVersionBanner()));
}
