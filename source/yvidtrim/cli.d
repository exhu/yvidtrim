/// Command-line argument parsing for the `yvidtrim` application.
module yvidtrim.cli;

import yvidtrim.version_info : yvidtrimAboutText;

public:

/// Outcome action requested after parsing command-line arguments.
enum CliAction {
  run,
  exitOk,
  exitError,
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
  import std.file : exists, isDir;

  return parseCliArgsWithDirCheck(rawArgs, (string dir) {
    if (!exists(dir)) {
      return DirCheckStatus.notFound;
    }
    return isDir(dir) ? DirCheckStatus.ok : DirCheckStatus.notADir;
  });
}

/**
 * Parses `rawArgs` using `dirCheck` to validate `--output-dir`.
 * `dirCheck` must not be null.
 */
CliParseResult parseCliArgsWithDirCheck(
  const(string)[] rawArgs,
  DirCheckStatus delegate(string) dirCheck
) {
  import std.getopt : config, getopt, GetOptException;

  assert(dirCheck !is null, "dirCheck must not be null");
  CliParseResult res;
  string[] args = rawArgs.length > 0 ? rawArgs.dup : ["yvidtrim"];
  bool showVersion = false;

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
      "V|version", "Show version information", &showVersion
    );
    if (showVersion) {
      return exitOkResult(yvidtrimAboutText() ~ "\n");
    }
    if (helpInfo.helpWanted) {
      return exitOkResult(formatHelpText(helpInfo.options));
    }
  } catch (GetOptException ex) {
    return exitErrorResult(
      "Error: " ~ ex.msg ~ "\nRun 'yvidtrim --help' for usage.\n"
    );
  }

  const string outErr = validateOutputOptions(res.options, dirCheck);
  if (outErr.length > 0) {
    return exitErrorResult(outErr);
  }

  if (args.length != 2 || args[1].length == 0) {
    return exitErrorResult(
      "Error: expected exactly one <media-file> argument.\n"
      ~ "Usage: yvidtrim [options] <media-file>\n"
    );
  }

  res.options.inputPath = args[1];
  res.action = CliAction.run;
  res.exitCode = 0;
  return res;
}

private:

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
    buf, "Usage: yvidtrim [options] <media-file>", options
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
  assert(rHelp.outputText.canFind("Usage: yvidtrim [options] <media-file>"));
  assert(rHelp.outputText.canFind("--output"));
  assert(rHelp.outputText.canFind("--output-dir"));
  assert(rHelp.outputText.canFind("--overwrite"));
  assert(rHelp.outputText.canFind("--version"));
  assert(rHelp.outputText.canFind("--sw-decode"));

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
  assert(rMissing.action == CliAction.exitError);
  assert(rMissing.exitCode == 1);
  assert(rMissing.errorText.canFind("<media-file>"));

  auto rExtra = parseCliArgs(["yvidtrim", "a.mp4", "b.mp4"]);
  assert(rExtra.action == CliAction.exitError);
  assert(rExtra.exitCode == 1);

  auto rInvalid = parseCliArgs(["yvidtrim", "--unknown-flag", "a.mp4"]);
  assert(rInvalid.action == CliAction.exitError);
  assert(rInvalid.exitCode == 1);
  assert(rInvalid.errorText.canFind("--help"));
}
