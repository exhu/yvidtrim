/**
 * The user's configuration files: where they are on each platform, loading of
 * the key binding overrides, and loading and saving of `config.json`.
 */
module yvidtrim.user_config;

import yguilib.commands.bindings_json : BindingImportResult,
  importBindingOverridesJson;
import yguilib.commands.registry : CommandRegistry;

/// Returns the value of an environment variable, or null when unset.
alias EnvLookup = string delegate(string name);

/// User UI scaling, percent on top of the display scaling.
enum int defaultUiScalePercent = 100;
/// ditto
enum int minUiScalePercent = 50;
/// ditto
enum int maxUiScalePercent = 400;

/// Returns `percent` limited to the supported UI scale range.
int clampUiScalePercent(long percent) pure nothrow @safe @nogc {
  if (percent < minUiScalePercent) {
    return minUiScalePercent;
  }
  return percent > maxUiScalePercent ? maxUiScalePercent : cast(int) percent;
}

/**
 * Returns the UI scale step next to `percent` (which need not be a step
 * itself): the larger one for a positive `direction`, else the smaller one;
 * the limit of the range when there is none.
 */
int stepUiScalePercent(int percent, int direction) pure nothrow @safe @nogc {
  static immutable int[14] steps = [
    minUiScalePercent, 67, 75, 80, 90, defaultUiScalePercent, 110, 125, 150,
    175, 200, 250, 300, maxUiScalePercent
  ];
  if (direction > 0) {
    foreach (step; steps) {
      if (step > percent) {
        return step;
      }
    }
    return maxUiScalePercent;
  }
  foreach_reverse (step; steps) {
    if (step < percent) {
      return step;
    }
  }
  return minUiScalePercent;
}

unittest {
  assert(stepUiScalePercent(100, 1) == 110);
  assert(stepUiScalePercent(100, -1) == 90);
  assert(stepUiScalePercent(137, 1) == 150);
  assert(stepUiScalePercent(137, -1) == 125);
  assert(stepUiScalePercent(400, 1) == 400);
  assert(stepUiScalePercent(50, -1) == 50);
}

/**
 * Returns the path of the user's `config.json`, next to the key binding
 * overrides (see `userKeyBindingsPath`), or an empty string.
 */
string userConfigPath(EnvLookup env) {
  import std.path : buildPath;

  assert(env !is null, "env must not be null");
  const string dir = userConfigBaseDir(env);
  return dir.length == 0 ? "" : buildPath(dir, "yvidtrim", "config.json");
}

/**
 * Returns the UI scale percent stored in the file `path`, within the supported
 * range. A missing file or key (or an empty `path`) gives the default; an
 * unreadable or invalid file does so with a warning.
 */
int loadUiScalePercent(string path) {
  import std.file : exists;
  import std.json : JSONType;
  import std.logger : warningf;

  if (path.length == 0 || !exists(path)) {
    return defaultUiScalePercent;
  }
  try {
    const json = readConfigObject(path);
    const entry = uiScaleKey in json.object;
    if (entry is null) {
      return defaultUiScalePercent;
    }
    if (entry.type == JSONType.integer) {
      return clampUiScalePercent(entry.integer);
    }
    warningf("config %s: %s must be an integer", path, uiScaleKey);
  } catch (Exception e) {
    warningf("cannot load config %s: %s", path, e.msg);
  }
  return defaultUiScalePercent;
}

/**
 * Stores the UI scale percent in the file `path`, keeping its other keys and
 * creating its directory. An existing file that cannot be read as a JSON
 * object is left alone. Failures log a warning.
 */
void saveUiScalePercent(string path, int percent) {
  import std.file : exists, mkdirRecurse, rename, write;
  import std.json : JSONValue, parseJSON;
  import std.logger : warningf;
  import std.path : dirName;

  assert(path.length > 0, "path must not be empty");
  try {
    JSONValue json = exists(path) ? readConfigObject(path) : parseJSON("{}");
    json[uiScaleKey] = JSONValue(percent);
    mkdirRecurse(dirName(path));
    const string temp = path ~ ".tmp";
    write(temp, json.toPrettyString() ~ "\n");
    rename(temp, path);
  } catch (Exception e) {
    warningf("cannot save config %s: %s", path, e.msg);
  }
}

/**
 * Returns the path of the user's key binding overrides, or an empty string
 * when the environment names no home directory:
 * `$XDG_CONFIG_HOME/yvidtrim/key_bindings.json` or
 * `~/.config/yvidtrim/key_bindings.json`;
 * `~/Library/Application Support/yvidtrim/` on macOS;
 * `%APPDATA%\yvidtrim\` on Windows.
 */
string userKeyBindingsPath(EnvLookup env) {
  import std.path : buildPath;

  assert(env !is null, "env must not be null");
  const string dir = userConfigBaseDir(env);
  return dir.length == 0
    ? "" : buildPath(dir, "yvidtrim", "key_bindings.json");
}

/**
 * Applies the key binding overrides of the file `path` to `reg`. A missing
 * file (or an empty `path`) does nothing; an unreadable or invalid one logs a
 * warning and keeps the bindings. Call after the commands it may name are
 * registered.
 */
BindingImportResult loadUserKeyBindings(CommandRegistry reg, string path) {
  import std.file : exists, readText;
  import std.logger : warningf;

  assert(reg !is null, "reg must not be null");
  if (path.length == 0 || !exists(path)) {
    return BindingImportResult.init;
  }
  string json;
  try {
    json = readText(path);
  } catch (Exception e) {
    warningf("cannot read key bindings %s: %s", path, e.msg);
    return BindingImportResult(0, 1);
  }
  const result = importBindingOverridesJson(reg, json);
  if (result.skipped > 0) {
    warningf("key bindings %s: %s entries skipped", path, result.skipped);
  }
  return result;
}

private:

enum string uiScaleKey = "uiScalePercent";

/// Reads `path` as a JSON object; throws when it is not one.
auto readConfigObject(string path) {
  import std.exception : enforce;
  import std.file : readText;
  import std.json : JSONType, parseJSON;

  auto json = parseJSON(readText(path));
  enforce(json.type == JSONType.object, "not a JSON object");
  return json;
}

string userConfigBaseDir(EnvLookup env) {
  import std.path : buildPath;

  version (Windows) {
    return env("APPDATA");
  } else version (OSX) {
    const string home = env("HOME");
    return home.length == 0
      ? "" : buildPath(home, "Library", "Application Support");
  } else {
    import std.path : isAbsolute;

    // The XDG specification says to ignore a relative path.
    const string xdg = env("XDG_CONFIG_HOME");
    if (xdg.length > 0 && isAbsolute(xdg)) {
      return xdg;
    }
    const string home = env("HOME");
    return home.length == 0 ? "" : buildPath(home, ".config");
  }
}

version (linux) {
  unittest {
    string[string] vars = ["HOME": "/home/u"];
    string env(string name) {
      return vars.get(name, null);
    }

    assert(userKeyBindingsPath(&env)
      == "/home/u/.config/yvidtrim/key_bindings.json");
    vars["XDG_CONFIG_HOME"] = "relative";
    assert(userKeyBindingsPath(&env)
      == "/home/u/.config/yvidtrim/key_bindings.json");
    vars["XDG_CONFIG_HOME"] = "/cfg";
    assert(userKeyBindingsPath(&env) == "/cfg/yvidtrim/key_bindings.json");
    vars = null;
    assert(userKeyBindingsPath(&env).length == 0);
  }
}

unittest {
  import std.file : remove, tempDir, write;
  import std.path : buildPath;
  import std.process : thisProcessID;
  import std.conv : to;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.commands : registerYvidtrimCommands;

  auto ui = makeHeadlessUiSystem();
  const cmds = registerYvidtrimCommands(ui);
  auto reg = ui.getCommands();
  const string path = buildPath(
    tempDir(), "yvidtrim_keys_" ~ thisProcessID.to!string ~ ".json"
  );
  assert(loadUserKeyBindings(reg, path) == BindingImportResult.init);
  write(path, "{broken");
  scope (exit) remove(path);
  assert(loadUserKeyBindings(reg, path).skipped == 1);
  assert(reg.shortcutText(cmds.playPause.id) == "Space");

  // M moves from mute to play; J keeps its release under a new key.
  write(path, `{"bindings": {
    "yvidtrim.cmd.playPause": ["M"],
    "yvidtrim.cmd.shuttleJ": ["A"],
    "yvidtrim.cmd.quit": []
  }}`);
  assert(loadUserKeyBindings(reg, path).applied == 3);
  assert(reg.shortcutText(cmds.playPause.id) == "M");
  assert(reg.shortcutText(cmds.mute.id) == "");
  assert(reg.shortcutText(cmds.quit.id) == "");
  const shuttle = reg.bindings(cmds.shuttleJ.id);
  assert(shuttle.length == 2 && !shuttle[0].release && shuttle[1].release);
}

unittest {
  import std.conv : to;
  import std.file : exists, readText, rmdirRecurse, tempDir, write;
  import std.json : parseJSON;
  import std.path : buildPath;
  import std.process : thisProcessID;

  const string dir = buildPath(
    tempDir(), "yvidtrim_config_" ~ thisProcessID.to!string
  );
  const string path = buildPath(dir, "yvidtrim", "config.json");
  assert(loadUiScalePercent("") == 100);
  assert(loadUiScalePercent(path) == 100);
  saveUiScalePercent(path, 200);
  scope (exit) rmdirRecurse(dir);
  assert(loadUiScalePercent(path) == 200);

  // Other keys survive a save.
  write(path, `{"other": "x", "uiScalePercent": 9000}`);
  assert(loadUiScalePercent(path) == maxUiScalePercent);
  saveUiScalePercent(path, 150);
  assert(parseJSON(readText(path))["other"].str == "x");
  assert(loadUiScalePercent(path) == 150);

  write(path, `{"uiScalePercent": "big"}`);
  assert(loadUiScalePercent(path) == 100);

  // A broken file is not overwritten.
  write(path, "{broken");
  assert(loadUiScalePercent(path) == 100);
  saveUiScalePercent(path, 200);
  assert(readText(path) == "{broken");
}
