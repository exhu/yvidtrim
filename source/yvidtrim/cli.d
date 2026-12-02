/// Command-line argument parsing for the `yvidtrim` application.
module yvidtrim.cli;

import yvidtrim.version_info : yvidtrimVersionBanner;

public:

/// Outcome action requested after parsing command-line arguments.
enum CliAction {
  run,
  exitOk,
  exitError,
}

/// Parsed command-line options for running the player.
struct CliOptions {
  string inputPath;
  string explicitOutput;
  bool overwrite;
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
  import std.getopt : config, getopt, GetOptException;

  CliParseResult res;
  string[] args = rawArgs.length > 0 ? rawArgs.dup : ["yvidtrim"];
  bool showVersion = false;

  try {
    auto helpInfo = getopt(
      args,
      config.bundling,
      "o|output", "Output media file path", &res.options.explicitOutput,
      "y|overwrite", "Overwrite existing output file", &res.options.overwrite,
      "V|version", "Show version information", &showVersion
    );
    if (showVersion) {
      return exitOkResult(yvidtrimVersionBanner() ~ "\n");
    }
    if (helpInfo.helpWanted) {
      return exitOkResult(formatHelpText(helpInfo.options));
    }
  } catch (GetOptException ex) {
    return exitErrorResult(
      "Error: " ~ ex.msg ~ "\nRun 'yvidtrim --help' for usage.\n"
    );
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

  const string banner = yvidtrimVersionBanner();

  auto rVerLong = parseCliArgs(["yvidtrim", "--version"]);
  assert(rVerLong.action == CliAction.exitOk);
  assert(rVerLong.exitCode == 0);
  assert(rVerLong.outputText == banner ~ "\n");
  assert(rVerLong.errorText.length == 0);

  auto rVerShort = parseCliArgs(["yvidtrim", "-V"]);
  assert(rVerShort.action == CliAction.exitOk);
  assert(rVerShort.exitCode == 0);
  assert(rVerShort.outputText == banner ~ "\n");

  auto rHelp = parseCliArgs(["yvidtrim", "--help"]);
  assert(rHelp.action == CliAction.exitOk);
  assert(rHelp.exitCode == 0);
  assert(rHelp.outputText.canFind("Usage: yvidtrim [options] <media-file>"));
  assert(rHelp.outputText.canFind("--output"));
  assert(rHelp.outputText.canFind("--overwrite"));
  assert(rHelp.outputText.canFind("--version"));

  auto rValid = parseCliArgs([
    "yvidtrim", "-o", "out.mp4", "-y", "clip.mp4"
  ]);
  assert(rValid.action == CliAction.run);
  assert(rValid.exitCode == 0);
  assert(rValid.options.inputPath == "clip.mp4");
  assert(rValid.options.explicitOutput == "out.mp4");
  assert(rValid.options.overwrite);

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
