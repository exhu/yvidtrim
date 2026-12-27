#!/usr/bin/env rdmd
/**
 * Build and test verification runner for yvidtrim and yguilib.
 * Uses Meson + Ninja for C wrapper libraries (`_clibs/`) and DUB + LDC2 for
 * all D targets and unit tests (`_build/`).
 *
 * Tests run with SDL's offscreen video driver (`SDL_VIDEODRIVER`), so
 * their windows never reach the desktop compositor; set the variable to
 * use another driver. `--run` and `--bench` keep the environment as is.
 */
module run_verify;

import std.conv : to;
import std.file : exists, readText;
import std.getopt : defaultGetoptPrinter, getopt, GetoptResult;
import std.path : baseName, buildPath, isAbsolute, pathSplitter;
import std.process : environment, spawnProcess, wait;
import std.stdio : File, stderr, stdin, stdout, writefln, writeln;
import std.string : splitLines, startsWith;

struct DubTarget {
  string name;
  string aliasName;
  string rootDir;
  string subPkg;
}

static immutable DubTarget[] dTestSuites = [
  DubTarget(
    "glad2gles31d", "glad2gles31d_test", "subprojects/glad2gles31d", null
  ),
  DubTarget("yguilib", "yguilib_test", "yguilib", null),
  DubTarget("helloworld", "helloworld_test", "yguilib", ":helloworld"),
  DubTarget("yvidtrim", "yvidtrim_test", null, null),
  DubTarget("guidemo", "guidemo_test", null, ":guidemo"),
];

static immutable DubTarget[] dAppTargets = [
  DubTarget("yvidtrim", null, null, null),
  DubTarget("guidemo", null, null, ":guidemo"),
  DubTarget("helloworld", null, "yguilib", ":helloworld"),
];

enum videoDriverVar = "SDL_VIDEODRIVER";

/// SDL video driver of test runs: the caller's choice, else `offscreen`.
string testVideoDriver() {
  const string chosen = environment.get(videoDriverVar, "");
  return chosen.length > 0 ? chosen : "offscreen";
}

/// Says which video driver the tests are about to use, and why.
void reportTestVideoDriver() {
  const bool chosen = environment.get(videoDriverVar, "").length > 0;
  writeln("\n=== TEST VIDEO DRIVER ===");
  writefln(
    "%s=%s (%s)", videoDriverVar, testVideoDriver(),
    chosen ? "set by the caller" : "run_verify default"
  );
  writeln(testVideoDriver() == "offscreen"
    ? "Test windows are not shown and do not reach the compositor."
    : "WARNING: test windows use the live desktop; they have crashed "
      ~ "KWin before.");
  writeln("=========================\n");
}

/// Runs `cmd` with `env` added to the inherited environment.
int runCommandEnv(const(string)[] cmd, const string[string] env) {
  writefln("==> Executing: %-(%s %)", cmd);
  stdout.flush();
  auto devNull = File("/dev/null", "r");
  auto pid = spawnProcess(cmd, devNull, stdout, stderr, env);
  return wait(pid);
}

int runCommand(const(string)[] cmd) {
  return runCommandEnv(cmd, null);
}

int runTestCommand(const(string)[] cmd) {
  return runCommandEnv(cmd, [videoDriverVar: testVideoDriver()]);
}

bool isSafeRelativePath(string relPath) {
  if (relPath.length == 0 || isAbsolute(relPath)) {
    return false;
  }
  foreach (part; pathSplitter(relPath)) {
    if (part == "..") {
      return false;
    }
  }
  return true;
}

void printFailedClibsTestLog() {
  const string logPath = "_clibs/meson-logs/testlog.txt";
  if (!exists(logPath)) {
    return;
  }
  writeln("\n--- C Test Failure Log Excerpt ---");
  string[] lines = readText(logPath).splitLines();
  const size_t start = lines.length > 40 ? lines.length - 40 : 0;
  foreach (line; lines[start .. $]) {
    writeln(line);
  }
  writeln("----------------------------------\n");
}

int buildClibs(string buildType, bool reconfigure, bool clean) {
  string[] cmd = ["rdmd", "tools/build_clibs.d", "--buildtype=" ~ buildType];
  if (reconfigure) {
    cmd ~= "--reconfigure";
  }
  if (clean) {
    cmd ~= "--clean";
  }
  return runCommand(cmd);
}

string[] makeDubCmd(
  string action,
  DubTarget target,
  string compiler,
  string buildType,
  bool force
) {
  string[] cmd = ["dub", action];
  if (target.rootDir !is null) {
    cmd ~= "--root=" ~ target.rootDir;
  }
  if (target.subPkg !is null) {
    cmd ~= target.subPkg;
  }
  cmd ~= "--compiler=" ~ compiler;
  if (buildType !is null) {
    cmd ~= "--build=" ~ buildType;
  }
  if (force) {
    cmd ~= "--force";
  }
  return cmd;
}

int runMesonClibsTests(string testName, int timeoutSec, bool verbose) {
  string[] cmd = [
    "timeout", to!string(timeoutSec), "meson", "test", "-C", "_clibs",
  ];
  if (verbose) {
    cmd ~= "-v";
  }
  if (testName !is null) {
    cmd ~= testName;
  }
  const int res = runTestCommand(cmd);
  if (res != 0) {
    stderr.writeln("Meson C tests failed.");
    printFailedClibsTestLog();
  }
  return res;
}

int runDubTestSuite(
  DubTarget suite,
  string compiler,
  int timeoutSec,
  bool force
) {
  string[] dubCmd = makeDubCmd("test", suite, compiler, null, force);
  string[] cmd = ["timeout", to!string(timeoutSec)] ~ dubCmd;
  const int res = runTestCommand(cmd);
  if (res != 0) {
    stderr.writefln("DUB tests failed for %s.", suite.name);
  }
  return res;
}

int runBenchmark(
  string benchArgPath,
  string[] benchArgs,
  int benchRuns,
  int optTimeout,
  string compiler,
  bool optReconfigure,
  bool optClean,
  bool optTestOnly,
  bool optBuildOnly
) {
  const string benchName = benchArgPath.startsWith("yguilib/")
    ? baseName(benchArgPath)
    : benchArgPath;

  if (!optTestOnly) {
    const int cRes = buildClibs("release", optReconfigure, optClean);
    if (cRes != 0) {
      return cRes;
    }
    const auto target = DubTarget(
      benchName, null, "yguilib", ":" ~ benchName
    );
    const int bRes = runCommand(
      makeDubCmd("build", target, compiler, "release", optClean)
    );
    if (bRes != 0) {
      stderr.writeln("Benchmark build failed.");
      return bRes;
    }
    writeln("Benchmark build succeeded.");
  }

  if (!optBuildOnly) {
    const string benchBin = buildPath("_build", benchName);
    if (!exists(benchBin)) {
      stderr.writefln("Benchmark binary not found: %s", benchBin);
      return 1;
    }
    const int benchTimeout = optTimeout > 0 ? optTimeout : 120;
    foreach (i; 0 .. benchRuns) {
      if (benchRuns > 1) {
        writefln("\n=== Benchmark Run %d/%d ===", i + 1, benchRuns);
      }
      string[] benchCmd = [
        "timeout", to!string(benchTimeout), benchBin,
      ] ~ benchArgs;
      const int res = runCommand(benchCmd);
      if (res != 0) {
        stderr.writefln(
          "Benchmark failed on run %d (exit %d).", i + 1, res
        );
        return res;
      }
    }
    writeln("Benchmark completed successfully.");
  }
  return 0;
}

struct RunTargetParams {
  string targetPath;
  string[] targetArgs;
  int expectExit;
  int timeoutSec;
  string compiler;
  bool reconfigure;
  bool clean;
  bool testOnly;
}

string normalizeTargetName(string name) {
  return name.startsWith(":") ? name[1 .. $] : name;
}

int buildSingleApp(
  string targetName,
  string compiler,
  bool reconfigure,
  bool clean
) {
  const string normalized = normalizeTargetName(targetName);
  const int cRes = buildClibs("debug", reconfigure, clean);
  if (cRes != 0) {
    return cRes;
  }
  foreach (t; dAppTargets) {
    if (t.name == normalized) {
      return runCommand(makeDubCmd("build", t, compiler, null, clean));
    }
  }
  stderr.writefln("Unknown app target: %s", targetName);
  return 1;
}

int runBuiltTarget(in RunTargetParams p) {
  if (!p.testOnly) {
    const int buildRes = buildSingleApp(
      baseName(p.targetPath), p.compiler, p.reconfigure, p.clean
    );
    if (buildRes != 0) {
      stderr.writeln("Build failed. Review compiler diagnostics above.");
      return buildRes;
    }
    writeln("Build succeeded.");
  }
  return execBuiltTarget(p);
}

int execBuiltTarget(in RunTargetParams p) {
  const string binPath = buildPath("_build", p.targetPath);
  if (!exists(binPath)) {
    stderr.writefln("Built binary not found: %s", binPath);
    return 1;
  }
  const int runTimeout = p.timeoutSec > 0 ? p.timeoutSec : 30;
  const(string)[] cmd = [
    "timeout", to!string(runTimeout), binPath,
  ] ~ p.targetArgs;
  const int res = runCommand(cmd);
  writefln("Target exited with %d (expected %d).", res, p.expectExit);
  if (res != p.expectExit) {
    stderr.writefln(
      "Unexpected exit code from %s: got %d, expected %d.",
      binPath, res, p.expectExit
    );
    return res != 0 ? res : 1;
  }
  return 0;
}

int runChecks(bool styleAll, bool auditWidgets, bool keepGoing) {
  string[] cmd = ["rdmd", ".agents/skills/check/scripts/run_checks.d"];
  if (styleAll) {
    cmd ~= "--style-all";
  }
  if (auditWidgets) {
    cmd ~= "--audit-widgets";
  }
  if (keepGoing) {
    cmd ~= "--keep-going";
  }
  const int res = runCommand(cmd);
  if (res != 0) {
    writeln("Checks failed; build and tests were not run.");
  }
  return res;
}

int runTargetedTest(
  string testName,
  string compiler,
  int testTimeout,
  bool verbose,
  bool force
) {
  foreach (suite; dTestSuites) {
    if (testName == suite.name || testName == suite.aliasName) {
      return runDubTestSuite(suite, compiler, testTimeout, force);
    }
  }
  return runMesonClibsTests(testName, testTimeout, verbose);
}

int main(string[] args) {
  string optCompiler = "ldc2";
  bool optReconfigure = false;
  bool optBuildOnly = false;
  bool optTestOnly = false;
  bool optVerbose = false;
  bool optClean = false;
  bool optChecks = false;
  bool optChecksOnly = false;
  bool optStyleAll = false;
  bool optAuditWidgets = false;
  bool optKeepGoing = false;
  string optTestName = null;
  string optTarget = null;
  int optTimeout = 0;
  string optBench = null;
  string[] optBenchArgs;
  int optBenchRuns = 1;
  string optRun = null;
  string[] optRunArgs;
  int optExpectExit = 0;

  GetoptResult helpInfo;
  try {
    helpInfo = getopt(
      args,
      "compiler", "D compiler for DUB (default: ldc2)", &optCompiler,
      "reconfigure", "Reconfigure Meson _clibs build directory",
        &optReconfigure,
      "build-only", "Build C libs and D targets without testing",
        &optBuildOnly,
      "test-only", "Run tests or target without rebuilding", &optTestOnly,
      "verbose", "Run C tests in verbose mode (-v)", &optVerbose,
      "clean", "Clean _clibs and force DUB rebuild", &optClean,
      "checks", "Run static checkers before build and tests", &optChecks,
      "checks-only", "Run static checkers only; skip build and tests",
        &optChecksOnly,
      "style-all", "Pass --all to check_style.d during --checks",
        &optStyleAll,
      "audit-widgets", "Include the gui-widget audit in --checks",
        &optAuditWidgets,
      "keep-going", "Run all static checkers instead of stopping early",
        &optKeepGoing,
      "test", "Run a specific C or D test suite", &optTestName,
      "target",
        "Build only a specific D app target (yvidtrim, guidemo, helloworld)",
        &optTarget,
      "timeout",
        "Timeout in seconds (default: 300 tests, 120 bench, 30 run)",
        &optTimeout,
      "bench", "Build (release) and run benchmark under _build/<name>",
        &optBench,
      "bench-arg", "Argument passed to benchmark (repeatable)", &optBenchArgs,
      "bench-runs", "Number of sequential benchmark runs (default: 1)",
        &optBenchRuns,
      "run", "Build and run binary under _build/<path>", &optRun,
      "run-arg", "Argument passed to --run binary (repeatable; or after --)",
        &optRunArgs,
      "expect-exit", "Expected exit code for --run binary (default: 0)",
        &optExpectExit,
    );
  } catch (Exception e) {
    stderr.writeln("Error: ", e.msg);
    return 1;
  }

  if (helpInfo.helpWanted) {
    defaultGetoptPrinter(
      "Usage: run_verify.d [options] [-- target-args...]\n"
      ~ "Builds C wrappers with Meson (_clibs/) and D targets/tests with "
      ~ "DUB (_build/).\n\nOptions:",
      helpInfo.options,
    );
    return 0;
  }

  if (optTimeout < 0) {
    stderr.writeln("Error: --timeout must be non-negative.");
    return 1;
  }
  if (optBenchRuns < 1) {
    stderr.writeln("Error: --bench-runs must be at least 1.");
    return 1;
  }
  if (optBench !is null && !isSafeRelativePath(optBench)) {
    stderr.writeln("Error: --bench must be a safe relative path.");
    return 1;
  }
  if (optRun !is null && !isSafeRelativePath(optRun)) {
    stderr.writeln("Error: --run must be a safe relative path.");
    return 1;
  }
  if (optRun !is null && (optBench !is null || optBuildOnly || optChecksOnly)) {
    stderr.writeln(
      "Error: --run cannot be combined with --bench, --build-only, "
      ~ "or --checks-only."
    );
    return 1;
  }
  if (optChecksOnly && (optBuildOnly || optTestOnly)) {
    stderr.writeln(
      "Error: --checks-only cannot be combined with --build-only "
      ~ "or --test-only."
    );
    return 1;
  }
  if (optTarget !is null && (optTestOnly || optChecksOnly || optBench !is null
      || optRun !is null || optTestName !is null)) {
    stderr.writeln(
      "Error: --target cannot be combined with --test-only, --checks-only, "
      ~ "--bench, --run, or --test."
    );
    return 1;
  }
  if (optTarget !is null) {
    const string normalized = normalizeTargetName(optTarget);
    bool found = false;
    foreach (t; dAppTargets) {
      if (t.name == normalized) {
        found = true;
        break;
      }
    }
    if (!found) {
      stderr.writefln(
        "Error: unknown --target '%s' (expected yvidtrim, guidemo, "
        ~ "or helloworld).",
        optTarget
      );
      return 1;
    }
  }

  if (optChecks || optChecksOnly) {
    const int checkRes = runChecks(optStyleAll, optAuditWidgets, optKeepGoing);
    if (checkRes != 0) {
      return checkRes;
    }
  }
  if (optChecksOnly) {
    return 0;
  }

  if (optRun !is null) {
    RunTargetParams rp;
    rp.targetPath = optRun;
    rp.targetArgs = optRunArgs ~ (args.length > 1 ? args[1 .. $] : null);
    rp.expectExit = optExpectExit;
    rp.timeoutSec = optTimeout;
    rp.compiler = optCompiler;
    rp.reconfigure = optReconfigure;
    rp.clean = optClean;
    rp.testOnly = optTestOnly;
    return runBuiltTarget(rp);
  }

  if (optBench !is null) {
    return runBenchmark(
      optBench, optBenchArgs, optBenchRuns, optTimeout, optCompiler,
      optReconfigure, optClean, optTestOnly, optBuildOnly,
    );
  }

  // 1. Build C wrapper libraries into _clibs/
  if (!optTestOnly) {
    const int cRes = buildClibs("debug", optReconfigure, optClean);
    if (cRes != 0) {
      return cRes;
    }
  }

  // 2. Build D executables
  if (!optTestOnly && optTestName is null) {
    if (optTarget !is null) {
      const string normalized = normalizeTargetName(optTarget);
      foreach (t; dAppTargets) {
        if (t.name == normalized) {
          const int bRes = runCommand(
            makeDubCmd("build", t, optCompiler, null, optClean)
          );
          if (bRes != 0) {
            stderr.writefln("DUB build failed for %s.", t.name);
            return bRes;
          }
          writeln("Build succeeded.");
          break;
        }
      }
    } else {
      foreach (t; dAppTargets) {
        const int bRes = runCommand(
          makeDubCmd("build", t, optCompiler, null, optClean)
        );
        if (bRes != 0) {
          stderr.writefln("DUB build failed for %s.", t.name);
          return bRes;
        }
      }
      writeln("All builds succeeded.");
    }
  }

  // 3. Test step
  if (!optBuildOnly) {
    const int testTimeout = optTimeout > 0 ? optTimeout : 300;
    reportTestVideoDriver();
    if (optTestName !is null) {
      return runTargetedTest(
        optTestName, optCompiler, testTimeout, optVerbose, optClean
      );
    }

    const int cTestRes = runMesonClibsTests(null, testTimeout, optVerbose);
    if (cTestRes != 0) {
      return cTestRes;
    }
    foreach (suite; dTestSuites) {
      const int dRes = runDubTestSuite(
        suite, optCompiler, testTimeout, optClean
      );
      if (dRes != 0) {
        return dRes;
      }
    }
    writefln(
      "All tests passed successfully (%s=%s).",
      videoDriverVar, testVideoDriver()
    );
  }

  return 0;
}
