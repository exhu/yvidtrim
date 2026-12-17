/**
 * The user's configuration files: where they are on each platform, loading of
 * the key binding overrides, and loading and saving of `config.json`.
 */
module yvidtrim.user_config;

import yguilib.commands.bindings_json : BindingImportResult,
  importBindingOverridesJson;
import yguilib.commands.registry : CommandRegistry;
import yguilib.utils.uiscale : clampUiScalePercent, defaultUiScalePercent;

/// Returns the value of an environment variable, or null when unset.
alias EnvLookup = string delegate(string name);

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
 * Returns whether this is the first launch according to `path`. A missing file
 * or missing/false key returns `true`; an empty `path`, a `true` key, or an
 * unreadable/invalid file returns `false` (logging a warning on invalid data).
 */
bool isFirstLaunch(string path) {
  import std.file : exists;
  import std.json : JSONType;
  import std.logger : warningf;

  if (path.length == 0) {
    return false;
  }
  if (!exists(path)) {
    return true;
  }
  try {
    const json = readConfigObject(path);
    const entry = firstLaunchDoneKey in json.object;
    if (entry is null || entry.type == JSONType.false_) {
      return true;
    }
    if (entry.type == JSONType.true_) {
      return false;
    }
    warningf("config %s: %s must be a boolean", path, firstLaunchDoneKey);
  } catch (Exception e) {
    warningf("cannot load config %s: %s", path, e.msg);
  }
  return false;
}

/**
 * Records in `path` that the first launch has occurred, keeping its other keys
 * and creating its directory. An existing file that cannot be read as a JSON
 * object is left alone. Failures log a warning.
 */
void markFirstLaunchDone(string path) {
  import std.json : JSONValue;

  updateConfigJson(path, (ref json) {
    json[firstLaunchDoneKey] = JSONValue(true);
  });
}

/**
 * Stores the UI scale percent in the file `path`, keeping its other keys and
 * creating its directory. An existing file that cannot be read as a JSON
 * object is left alone. Failures log a warning.
 */
void saveUiScalePercent(string path, int percent) {
  import std.json : JSONValue;

  updateConfigJson(path, (ref json) {
    json[uiScaleKey] = JSONValue(percent);
  });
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

import std.json : JSONValue;

enum string uiScaleKey = "uiScalePercent";
enum string firstLaunchDoneKey = "firstLaunchDone";

/// Reads `path` as a JSON object; throws when it is not one.
auto readConfigObject(string path) {
  import std.exception : enforce;
  import std.file : readText;
  import std.json : JSONType, parseJSON;

  auto json = parseJSON(readText(path));
  enforce(json.type == JSONType.object, "not a JSON object");
  return json;
}

/// Applies `mutate` to the JSON object in `path` and saves it atomically.
void updateConfigJson(
  string path,
  scope void delegate(ref JSONValue) mutate
) {
  import std.file : exists, mkdirRecurse, rename, write;
  import std.json : JSONValue, parseJSON;
  import std.logger : warningf;
  import std.path : dirName;

  assert(path.length > 0, "path must not be empty");
  try {
    JSONValue json = exists(path) ? readConfigObject(path) : parseJSON("{}");
    mutate(json);
    mkdirRecurse(dirName(path));
    const string temp = path ~ ".tmp";
    write(temp, json.toPrettyString() ~ "\n");
    rename(temp, path);
  } catch (Exception e) {
    warningf("cannot save config %s: %s", path, e.msg);
  }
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
  assert(loadUiScalePercent(path) == 400);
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

unittest {
  import std.conv : to;
  import std.file : readText, rmdirRecurse, tempDir, write;
  import std.json : parseJSON;
  import std.path : buildPath;
  import std.process : thisProcessID;

  const string dir = buildPath(
    tempDir(), "yvidtrim_first_launch_" ~ thisProcessID.to!string
  );
  const string path = buildPath(dir, "yvidtrim", "config.json");
  assert(!isFirstLaunch(""));
  assert(isFirstLaunch(path));

  markFirstLaunchDone(path);
  scope (exit) rmdirRecurse(dir);
  assert(!isFirstLaunch(path));
  assert(parseJSON(readText(path))[firstLaunchDoneKey].boolean);

  // Other keys survive markFirstLaunchDone and saveUiScalePercent.
  write(path, `{"uiScalePercent": 150}`);
  assert(isFirstLaunch(path));
  markFirstLaunchDone(path);
  assert(!isFirstLaunch(path));
  assert(loadUiScalePercent(path) == 150);
  saveUiScalePercent(path, 200);
  assert(!isFirstLaunch(path));

  write(path, `{"firstLaunchDone": false}`);
  assert(isFirstLaunch(path));

  write(path, `{"firstLaunchDone": "yes"}`);
  assert(!isFirstLaunch(path));

  // A broken file is not overwritten.
  write(path, "{broken");
  assert(!isFirstLaunch(path));
  markFirstLaunchDone(path);
  assert(readText(path) == "{broken");
}
