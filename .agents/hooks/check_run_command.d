module check_run_command;

import std.stdio : stdin, stdout, writeln;
import std.string : strip, startsWith, endsWith, indexOf;

/**
 * PreToolUse hook for run_command.
 * Denies raw build, test, and binary-run commands so the agent uses the
 * build-and-test skill (run_verify.d) instead.
 */
int main(string[] args) {
  if (args.length > 1 && args[1] == "--self-test") {
    return runSelfTest();
  }
  string rawInput = readAllStdin();
  string commandLine = extractCommandLine(rawInput);
  if (commandLine.length == 0) {
    emitAllow();
    return 0;
  }

  string denyReason = checkCommandLine(commandLine, 0);
  if (denyReason.length > 0) {
    emitDeny(denyReason);
  } else {
    emitAllow();
  }
  return 0;
}

private:

enum int maxRecursionDepth = 4;

enum string dubDenyReason =
  "Use the build-and-test skill instead of raw dub build/test/run commands. "
  ~ "Read .agents/skills/build-and-test/SKILL.md and run "
  ~ "`rdmd .agents/skills/build-and-test/scripts/run_verify.d` "
  ~ "(e.g., --checks, --build-only, --test <name>, or --run <target>).";

enum string clibsDenyReason =
  "Use the build-and-test skill instead of raw meson/ninja/build_clibs "
  ~ "commands. Read .agents/skills/build-and-test/SKILL.md and run "
  ~ "`rdmd .agents/skills/build-and-test/scripts/run_verify.d` "
  ~ "(e.g., --reconfigure, --test <name>, or --checks).";

enum string compilerDenyReason =
  "Use the build-and-test skill instead of invoking the D compiler directly. "
  ~ "Read .agents/skills/build-and-test/SKILL.md and run "
  ~ "`rdmd .agents/skills/build-and-test/scripts/run_verify.d`.";

enum string binaryDenyReason =
  "Use the build-and-test skill to run built binaries. "
  ~ "Read .agents/skills/build-and-test/SKILL.md and run "
  ~ "`rdmd .agents/skills/build-and-test/scripts/run_verify.d "
  ~ "--run <target> -- <args>` (or --bench <name> / --test <name>).";

string readAllStdin() {
  import std.array : appender;
  auto buf = appender!string();
  char[4096] chunk;
  while (true) {
    auto slice = stdin.rawRead(chunk);
    if (slice.length == 0) {
      break;
    }
    buf.put(slice);
  }
  return buf.data;
}

string extractCommandLine(string rawJson) {
  import std.json : parseJSON, JSONType;
  string trimmed = strip(rawJson);
  if (trimmed.length == 0) {
    return "";
  }
  try {
    auto root = parseJSON(trimmed);
    if (root.type != JSONType.object || "toolCall" !in root) {
      return "";
    }
    auto toolCall = root["toolCall"];
    if (toolCall.type != JSONType.object || "args" !in toolCall) {
      return "";
    }
    auto args = toolCall["args"];
    if (args.type != JSONType.object || "CommandLine" !in args) {
      return "";
    }
    auto cmdVal = args["CommandLine"];
    if (cmdVal.type != JSONType.string) {
      return "";
    }
    return cmdVal.str;
  } catch (Exception) {
    return "";
  }
}

void emitAllow() {
  writeln(`{"decision":"allow"}`);
  stdout.flush();
}

void emitDeny(string reason) {
  import std.json : JSONValue;
  JSONValue obj = ["decision": JSONValue("deny"), "reason": JSONValue(reason)];
  writeln(obj.toString());
  stdout.flush();
}

string checkCommandLine(string commandLine, int depth) {
  if (depth > maxRecursionDepth) {
    return "";
  }
  string[] segments = splitShellSegments(commandLine);
  foreach (seg; segments) {
    string[] tokens = tokenizeSegment(seg);
    string reason = checkTokens(tokens, depth);
    if (reason.length > 0) {
      return reason;
    }
  }
  return "";
}

string[] splitShellSegments(string input) {
  string[] result;
  size_t start = 0;
  bool inSingle = false;
  bool inDouble = false;
  bool escaped = false;

  for (size_t i = 0; i < input.length; i++) {
    char c = input[i];
    if (escaped) {
      escaped = false;
      continue;
    }
    if (c == '\\' && !inSingle) {
      escaped = true;
      continue;
    }
    if (c == '\'' && !inDouble) {
      inSingle = !inSingle;
      continue;
    }
    if (c == '"' && !inSingle) {
      inDouble = !inDouble;
      continue;
    }
    if (!inSingle && !inDouble && isSegmentDelimiter(input, i)) {
      result ~= input[start .. i];
      if (isDoubleDelimiter(input, i)) {
        i++;
      }
      start = i + 1;
    }
  }
  if (start < input.length) {
    result ~= input[start .. $];
  }
  return result;
}

bool isSegmentDelimiter(string input, size_t idx) {
  char c = input[idx];
  return c == ';' || c == '|' || c == '\n' || isDoubleDelimiter(input, idx);
}

bool isDoubleDelimiter(string input, size_t idx) {
  if (idx + 1 >= input.length) {
    return false;
  }
  char c = input[idx];
  char next = input[idx + 1];
  return (c == '&' && next == '&') || (c == '|' && next == '|');
}

string[] tokenizeSegment(string seg) {
  import std.array : appender;
  string[] tokens;
  auto cur = appender!string();
  bool hasToken = false;
  bool inSingle = false;
  bool inDouble = false;
  bool escaped = false;

  for (size_t i = 0; i < seg.length; i++) {
    char c = seg[i];
    if (escaped) {
      cur.put(c);
      hasToken = true;
      escaped = false;
      continue;
    }
    if (c == '\\' && !inSingle) {
      escaped = true;
      continue;
    }
    if (c == '\'' && !inDouble) {
      inSingle = !inSingle;
      hasToken = true;
      continue;
    }
    if (c == '"' && !inSingle) {
      inDouble = !inDouble;
      hasToken = true;
      continue;
    }
    if (!inSingle && !inDouble && (c == ' ' || c == '\t' || c == '\r')) {
      if (hasToken) {
        tokens ~= cur.data;
        cur = appender!string();
        hasToken = false;
      }
      continue;
    }
    cur.put(c);
    hasToken = true;
  }
  if (hasToken) {
    tokens ~= cur.data;
  }
  return tokens;
}

string checkTokens(string[] tokens, int depth) {
  size_t idx = skipPrefixes(tokens);
  if (idx >= tokens.length) {
    return "";
  }

  string rawCmd = tokens[idx];
  string cmd = baseCommandName(rawCmd);
  string[] args = tokens[idx + 1 .. $];

  if (cmd == "sh" || cmd == "bash" || cmd == "zsh") {
    string inner = extractShellScriptArg(args);
    if (inner.length > 0) {
      return checkCommandLine(inner, depth + 1);
    }
    return "";
  }
  if (cmd == "dub") {
    return checkDubCommand(args);
  }
  if (cmd == "meson") {
    return checkMesonCommand(args);
  }
  if (cmd == "ninja") {
    return clibsDenyReason;
  }
  if (cmd == "ldc2" || cmd == "dmd" || cmd == "gdc") {
    return compilerDenyReason;
  }
  if (cmd == "rdmd") {
    return checkRdmdCommand(args);
  }
  if (isBuiltBinaryPath(rawCmd)) {
    return binaryDenyReason;
  }
  return "";
}

size_t skipPrefixes(string[] tokens) {
  size_t i = 0;
  while (i < tokens.length) {
    if (isEnvAssignment(tokens[i])) {
      i++;
      continue;
    }
    string cmd = baseCommandName(tokens[i]);
    if (cmd == "env") {
      i = skipEnvPrefix(tokens, i + 1);
      continue;
    }
    if (cmd == "timeout") {
      i = skipTimeoutPrefix(tokens, i + 1);
      continue;
    }
    if (cmd == "nice" || cmd == "stdbuf") {
      i = skipOptionPairPrefix(tokens, i + 1);
      continue;
    }
    if (cmd == "exec" || cmd == "time" || cmd == "nohup") {
      i++;
      continue;
    }
    break;
  }
  return i;
}

bool isEnvAssignment(string tok) {
  ptrdiff_t eq = indexOf(tok, '=');
  if (eq <= 0) {
    return false;
  }
  foreach (j, char c; tok[0 .. eq]) {
    bool isAlpha = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
    bool isDigit = (c >= '0' && c <= '9');
    if (j == 0 && !(isAlpha || c == '_')) {
      return false;
    }
    if (!(isAlpha || isDigit || c == '_')) {
      return false;
    }
  }
  return true;
}

size_t skipEnvPrefix(string[] tokens, size_t i) {
  while (i < tokens.length) {
    if (tokens[i] == "-u" && i + 1 < tokens.length) {
      i += 2;
    } else if (startsWith(tokens[i], "-") || isEnvAssignment(tokens[i])) {
      i++;
    } else {
      break;
    }
  }
  return i;
}

size_t skipTimeoutPrefix(string[] tokens, size_t i) {
  while (i < tokens.length && startsWith(tokens[i], "-")) {
    string flag = tokens[i];
    if ((flag == "-s" || flag == "-k") && i + 1 < tokens.length) {
      i += 2;
    } else {
      i++;
    }
  }
  if (i < tokens.length) {
    i++;
  }
  return i;
}

size_t skipOptionPairPrefix(string[] tokens, size_t i) {
  while (i < tokens.length && startsWith(tokens[i], "-")) {
    if (tokens[i] == "-n" && i + 1 < tokens.length) {
      i += 2;
    } else {
      i++;
    }
  }
  return i;
}

string baseCommandName(string rawCmd) {
  ptrdiff_t lastSlash = -1;
  foreach (i, char c; rawCmd) {
    if (c == '/') {
      lastSlash = cast(ptrdiff_t) i;
    }
  }
  if (lastSlash >= 0 && cast(size_t) (lastSlash + 1) < rawCmd.length) {
    return rawCmd[lastSlash + 1 .. $];
  }
  return rawCmd;
}

string extractShellScriptArg(string[] args) {
  for (size_t i = 0; i < args.length; i++) {
    if (args[i] == "-c" && i + 1 < args.length) {
      return args[i + 1];
    }
  }
  return "";
}

string checkDubCommand(string[] args) {
  string sub = firstPositionalArg(args);
  if (sub == "test" || sub == "run") {
    return dubDenyReason;
  }
  if (sub == "build") {
    if (hasReleaseBuildFlag(args)) {
      return "";
    }
    return dubDenyReason;
  }
  return "";
}

bool hasReleaseBuildFlag(string[] args) {
  for (size_t i = 0; i < args.length; i++) {
    if (args[i] == "--build=release" || args[i] == "-b=release") {
      return true;
    }
    if ((args[i] == "--build" || args[i] == "-b") && i + 1 < args.length) {
      if (args[i + 1] == "release") {
        return true;
      }
    }
  }
  return false;
}

string checkMesonCommand(string[] args) {
  string sub = firstPositionalArg(args);
  if (
    sub == "test" || sub == "compile" || sub == "setup" || sub == "configure"
  ) {
    return clibsDenyReason;
  }
  return "";
}

string checkRdmdCommand(string[] args) {
  foreach (arg; args) {
    if (startsWith(arg, "-")) {
      continue;
    }
    if (endsWith(arg, "/build_clibs.d") || arg == "build_clibs.d") {
      return clibsDenyReason;
    }
    break;
  }
  return "";
}

bool isBuiltBinaryPath(string rawCmd) {
  if (startsWith(rawCmd, "./_build/") || startsWith(rawCmd, "_build/")) {
    return true;
  }
  if (startsWith(rawCmd, "./_clibs/") || startsWith(rawCmd, "_clibs/")) {
    return true;
  }
  if (indexOf(rawCmd, "/_build/") >= 0 || indexOf(rawCmd, "/_clibs/") >= 0) {
    return true;
  }
  return false;
}

string firstPositionalArg(string[] args) {
  foreach (arg; args) {
    if (!startsWith(arg, "-")) {
      return arg;
    }
  }
  return "";
}

int runSelfTest() {
  string[] mustDeny = [
    "dub test --compiler=ldc2",
    "dub build --compiler=ldc2",
    "dub run :guidemo",
    "meson test -C _clibs",
    "meson compile -C _clibs",
    "ninja -C _clibs",
    "ldc2 -unittest source/yvidtrim/app.d",
    "rdmd tools/build_clibs.d",
    "./_build/yvidtrim --version",
    "SDL_LOGGING=app=trace ./_build/guidemo",
    "timeout 30 ./_build/yvidtrim",
    "env SDL_VIDEODRIVER=offscreen dub test",
    `bash -c "dub test --compiler=ldc2"`,
    "git status && dub test"
  ];
  string[] mustAllow = [
    "rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks",
    "rdmd .agents/skills/build-and-test/scripts/run_verify.d --run yvidtrim",
    "rdmd .agents/skills/check/scripts/run_checks.d",
    "dub build --compiler=ldc2 --build=release",
    "dub describe",
    "git status",
    `git log --grep="dub test"`,
    `rdmd .agents/skills/search-code/scripts/search_code.d "dub test"`
  ];

  int failures = 0;
  foreach (cmd; mustDeny) {
    if (checkCommandLine(cmd, 0).length == 0) {
      writeln("FAIL (expected deny): ", cmd);
      failures++;
    }
  }
  foreach (cmd; mustAllow) {
    string reason = checkCommandLine(cmd, 0);
    if (reason.length > 0) {
      writeln("FAIL (expected allow): ", cmd, " -> ", reason);
      failures++;
    }
  }
  if (failures == 0) {
    writeln("Self-test passed.");
    return 0;
  }
  return 1;
}
