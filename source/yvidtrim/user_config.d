/**
 * The user's configuration files: where they are on each platform, loading of
 * the key binding overrides, and loading and saving of `config.json`.
 */
module yvidtrim.user_config;

import yguilib.commands.bindings_json : BindingImportResult,
  importBindingOverridesJson;
import yguilib.commands.registry : CommandRegistry;
import yguilib.settings : defaultMouseOpenAction, MouseOpenAction;
import yguilib.theme : ControlLook, defaultThemeKind, ThemeKind;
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
 * Returns the theme stored in the file `path`. A missing file or key (or an
 * empty `path`) gives `defaultThemeKind`; an unreadable or invalid file or
 * value does so with a warning.
 */
ThemeKind loadTheme(string path) {
  return loadEnumValue(path, themeKey, defaultThemeKind);
}

/**
 * Returns the look of the controls stored in the file `path`; like `loadTheme`,
 * with the relief look as the default.
 */
ControlLook loadControlLook(string path) {
  return loadEnumValue(path, controlLookKey, ControlLook.relief);
}

/**
 * Returns the mouse open action stored in the file `path`; like `loadTheme`,
 * with `defaultMouseOpenAction` (double-click) as the default.
 */
MouseOpenAction loadMouseOpenAction(string path) {
  return loadEnumValue(path, mouseOpenActionKey, defaultMouseOpenAction);
}

/**
 * Returns whether the tutorial is still to be shown according to `path`. A
 * missing file or missing/false key returns `true`; an empty `path`, a `true`
 * key, or an unreadable/invalid file returns `false` (logging a warning on
 * invalid data).
 */
bool isTutorialPending(string path) {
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
    const entry = tutorialShownKey in json.object;
    if (entry is null || entry.type == JSONType.false_) {
      return true;
    }
    if (entry.type == JSONType.true_) {
      return false;
    }
    warningf("config %s: %s must be a boolean", path, tutorialShownKey);
  } catch (Exception e) {
    warningf("cannot load config %s: %s", path, e.msg);
  }
  return false;
}

/**
 * Records in `path` that the tutorial has been shown, keeping its other keys
 * and creating its directory. An existing file that cannot be read as a JSON
 * object is left alone. Failures log a warning.
 */
void markTutorialShown(string path) {
  import std.json : JSONValue;

  updateConfigJson(path, (ref json) {
    json[tutorialShownKey] = JSONValue(true);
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
 * Stores the theme in the file `path`, keeping its other keys and creating its
 * directory. An existing file that cannot be read as a JSON object is left
 * alone. Failures log a warning.
 */
void saveTheme(string path, ThemeKind kind) {
  saveEnumValue(path, themeKey, kind);
}

/// Stores the look of the controls in the file `path`; see `saveTheme`.
void saveControlLook(string path, ControlLook look) {
  saveEnumValue(path, controlLookKey, look);
}

/// Stores the mouse open action in the file `path`; see `saveTheme`.
void saveMouseOpenAction(string path, MouseOpenAction action) {
  saveEnumValue(path, mouseOpenActionKey, action);
}

/**
 * Returns the last directory opened via the file dialog (or CLI) stored in
 * `path`, or an empty string if missing or invalid.
 */
string loadLastOpenDir(string path) {
  return loadStringValue(path, lastOpenDirKey);
}

/// Stores the last opened directory in `path`; see `saveUiScalePercent`.
void saveLastOpenDir(string path, string dir) {
  updateConfigJson(path, (ref json) {
    json[lastOpenDirKey] = JSONValue(dir);
  });
}

/**
 * Returns the configured default output directory stored in `path`, or an
 * empty string if missing or invalid.
 */
string loadOutputDir(string path) {
  return loadStringValue(path, outputDirKey);
}

/// Stores the configured default output directory in `path`.
void saveOutputDir(string path, string dir) {
  updateConfigJson(path, (ref json) {
    json[outputDirKey] = JSONValue(dir);
  });
}

/**
 * Returns whether the configured output directory should always be used
 * (unless overridden by CLI options). Missing or invalid returns `false`.
 */
bool loadUseOutputDir(string path) {
  return loadBoolValue(path, useOutputDirKey, false);
}

/// Stores whether the configured output directory should always be used.
void saveUseOutputDir(string path, bool enabled) {
  updateConfigJson(path, (ref json) {
    json[useOutputDirKey] = JSONValue(enabled);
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
enum string themeKey = "theme";
enum string controlLookKey = "controlLook";
enum string mouseOpenActionKey = "mouseOpenAction";
enum string tutorialShownKey = "tutorialShown";
enum string lastOpenDirKey = "lastOpenDir";
enum string outputDirKey = "outputDir";
enum string useOutputDirKey = "useOutputDir";

string loadStringValue(string path, string key) {
  import std.file : exists;
  import std.json : JSONType;
  import std.logger : warningf;

  if (path.length == 0 || !exists(path)) {
    return "";
  }
  try {
    const json = readConfigObject(path);
    const entry = key in json.object;
    if (entry is null) {
      return "";
    }
    if (entry.type == JSONType.string) {
      return entry.str;
    }
    warningf("config %s: %s must be a string", path, key);
  } catch (Exception e) {
    warningf("cannot load config %s: %s", path, e.msg);
  }
  return "";
}

bool loadBoolValue(string path, string key, bool fallback) {
  import std.file : exists;
  import std.json : JSONType;
  import std.logger : warningf;

  if (path.length == 0 || !exists(path)) {
    return fallback;
  }
  try {
    const json = readConfigObject(path);
    const entry = key in json.object;
    if (entry is null) {
      return fallback;
    }
    if (entry.type == JSONType.true_) {
      return true;
    }
    if (entry.type == JSONType.false_) {
      return false;
    }
    warningf("config %s: %s must be a boolean", path, key);
  } catch (Exception e) {
    warningf("cannot load config %s: %s", path, e.msg);
  }
  return fallback;
}

/**
 * Returns the member of `E` whose name is stored under `key` in the file
 * `path`, or `fallback`; an unreadable or invalid file or value logs a warning.
 * The member names are part of the file format.
 */
E loadEnumValue(E)(string path, string key, E fallback) if (is(E == enum)) {
  import std.conv : to;
  import std.file : exists;
  import std.json : JSONType;
  import std.logger : warningf;
  import std.traits : EnumMembers;

  if (path.length == 0 || !exists(path)) {
    return fallback;
  }
  try {
    const json = readConfigObject(path);
    const entry = key in json.object;
    if (entry is null) {
      return fallback;
    }
    if (entry.type == JSONType.string) {
      foreach (member; EnumMembers!E) {
        if (entry.str == member.to!string) {
          return member;
        }
      }
    }
    warningf(
      "config %s: %s must be one of %s", path, key, [EnumMembers!E]
    );
  } catch (Exception e) {
    warningf("cannot load config %s: %s", path, e.msg);
  }
  return fallback;
}

/// Stores the name of `value` under `key` in the file `path`; see `saveTheme`.
void saveEnumValue(E)(string path, string key, E value)
if (is(E == enum)) {
  import std.conv : to;

  updateConfigJson(path, (ref json) {
    json[key] = JSONValue(value.to!string);
  });
}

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
    tempDir(), "yvidtrim_tutorial_shown_" ~ thisProcessID.to!string
  );
  const string path = buildPath(dir, "yvidtrim", "config.json");
  assert(!isTutorialPending(""));
  assert(isTutorialPending(path));

  markTutorialShown(path);
  scope (exit) rmdirRecurse(dir);
  assert(!isTutorialPending(path));
  assert(parseJSON(readText(path))[tutorialShownKey].boolean);

  // Other keys survive markTutorialShown and saveUiScalePercent.
  write(path, `{"uiScalePercent": 150}`);
  assert(isTutorialPending(path));
  markTutorialShown(path);
  assert(!isTutorialPending(path));
  assert(loadUiScalePercent(path) == 150);
  saveUiScalePercent(path, 200);
  assert(!isTutorialPending(path));

  write(path, `{"tutorialShown": false}`);
  assert(isTutorialPending(path));

  // The key of older versions, which opened Help once, does not count.
  write(path, `{"firstLaunchDone": true}`);
  assert(isTutorialPending(path));
  markTutorialShown(path);
  assert(!isTutorialPending(path));
  assert(parseJSON(readText(path))["firstLaunchDone"].boolean);

  write(path, `{"tutorialShown": "yes"}`);
  assert(!isTutorialPending(path));

  // A broken file is not overwritten.
  write(path, "{broken");
  assert(!isTutorialPending(path));
  markTutorialShown(path);
  assert(readText(path) == "{broken");
}

unittest {
  import std.conv : to;
  import std.file : exists, readText, rmdirRecurse, tempDir, write;
  import std.json : parseJSON;
  import std.path : buildPath;
  import std.process : thisProcessID;

  const string dir = buildPath(
    tempDir(), "yvidtrim_theme_" ~ thisProcessID.to!string
  );
  const string path = buildPath(dir, "yvidtrim", "config.json");
  assert(loadTheme("") == defaultThemeKind);
  assert(loadTheme(path) == defaultThemeKind && !exists(path));
  saveTheme(path, ThemeKind.light);
  scope (exit) rmdirRecurse(dir);
  assert(parseJSON(readText(path))["theme"].str == "light");
  assert(loadTheme(path) == ThemeKind.light);

  // Other keys survive a save, and the theme survives other saves.
  write(path,
    `{"other": "x", "uiScalePercent": 150, "tutorialShown": true}`);
  assert(loadTheme(path) == defaultThemeKind);
  saveTheme(path, ThemeKind.light);
  assert(parseJSON(readText(path))["other"].str == "x");
  assert(loadUiScalePercent(path) == 150 && !isTutorialPending(path));
  saveUiScalePercent(path, 200);
  assert(loadTheme(path) == ThemeKind.light);
  saveTheme(path, ThemeKind.lightContrast);
  assert(parseJSON(readText(path))["theme"].str == "lightContrast");
  assert(loadTheme(path) == ThemeKind.lightContrast);
  saveTheme(path, ThemeKind.dark);
  assert(parseJSON(readText(path))["theme"].str == "dark");
  assert(loadTheme(path) == ThemeKind.dark);

  // Invalid values give the default theme; saving repairs the value.
  foreach (value; [`"blue"`, `"Light"`, `""`, `1`, `null`, `["light"]`]) {
    write(path, `{"other": "x", "theme": ` ~ value ~ `}`);
    assert(loadTheme(path) == defaultThemeKind, value);
  }
  saveTheme(path, ThemeKind.light);
  assert(loadTheme(path) == ThemeKind.light);
  assert(parseJSON(readText(path))["other"].str == "x");

  // A broken file is not overwritten.
  foreach (text; ["{broken", `["light"]`]) {
    write(path, text);
    assert(loadTheme(path) == defaultThemeKind);
    saveTheme(path, ThemeKind.light);
    assert(readText(path) == text);
  }
}

// The control look has its own key: a missing or invalid one gives the relief
// look.
unittest {
  import std.conv : to;
  import std.file : exists, readText, remove, tempDir, write;
  import std.json : parseJSON;
  import std.path : buildPath;
  import std.process : thisProcessID;

  const string path = buildPath(
    tempDir(), "yvidtrim_look_" ~ thisProcessID.to!string ~ ".json"
  );
  scope (exit) {
    if (exists(path)) {
      remove(path);
    }
  }
  assert(loadControlLook("") == ControlLook.relief);
  assert(loadControlLook(path) == ControlLook.relief);
  write(path, `{"theme": "light"}`);
  assert(loadControlLook(path) == ControlLook.relief);
  saveControlLook(path, ControlLook.flat);
  assert(parseJSON(readText(path))["controlLook"].str == "flat");
  assert(loadControlLook(path) == ControlLook.flat);
  assert(loadTheme(path) == ThemeKind.light);
  saveControlLook(path, ControlLook.relief);
  assert(parseJSON(readText(path))["controlLook"].str == "relief");
  foreach (value; [`"Flat"`, `0`, `null`]) {
    write(path, `{"controlLook": ` ~ value ~ `}`);
    assert(loadControlLook(path) == ControlLook.relief, value);
  }
}

// Mouse open action defaults to doubleClick and round-trips through JSON.
unittest {
  import std.conv : to;
  import std.file : exists, readText, remove, tempDir, write;
  import std.json : parseJSON;
  import std.path : buildPath;
  import std.process : thisProcessID;

  const string path = buildPath(
    tempDir(), "yvidtrim_mouse_open_" ~ thisProcessID.to!string ~ ".json"
  );
  scope (exit) {
    if (exists(path)) {
      remove(path);
    }
  }
  assert(loadMouseOpenAction("") == MouseOpenAction.doubleClick);
  assert(loadMouseOpenAction(path) == MouseOpenAction.doubleClick);
  write(path, `{"theme": "light"}`);
  assert(loadMouseOpenAction(path) == MouseOpenAction.doubleClick);
  saveMouseOpenAction(path, MouseOpenAction.singleClick);
  assert(parseJSON(readText(path))["mouseOpenAction"].str == "singleClick");
  assert(loadMouseOpenAction(path) == MouseOpenAction.singleClick);
  assert(loadTheme(path) == ThemeKind.light);
  saveMouseOpenAction(path, MouseOpenAction.doubleClick);
  assert(parseJSON(readText(path))["mouseOpenAction"].str == "doubleClick");
  assert(loadMouseOpenAction(path) == MouseOpenAction.doubleClick);
  foreach (value; [`"SingleClick"`, `1`, `null`]) {
    write(path, `{"mouseOpenAction": ` ~ value ~ `}`);
    assert(loadMouseOpenAction(path) == MouseOpenAction.doubleClick, value);
  }
}

unittest {
  import std.conv : to;
  import std.file : exists, readText, remove, tempDir, write;
  import std.json : parseJSON;
  import std.path : buildPath;
  import std.process : thisProcessID;

  const string path = buildPath(
    tempDir(), "yvidtrim_dirs_" ~ thisProcessID.to!string ~ ".json"
  );
  scope (exit) {
    if (exists(path)) {
      remove(path);
    }
  }
  assert(loadLastOpenDir("") == "");
  assert(loadLastOpenDir(path) == "");
  assert(loadOutputDir("") == "");
  assert(loadOutputDir(path) == "");
  assert(!loadUseOutputDir(""));
  assert(!loadUseOutputDir(path));

  saveLastOpenDir(path, "/videos/raw");
  saveOutputDir(path, "/videos/out");
  saveUseOutputDir(path, true);
  assert(loadLastOpenDir(path) == "/videos/raw");
  assert(loadOutputDir(path) == "/videos/out");
  assert(loadUseOutputDir(path));

  write(path, `{"lastOpenDir": 42, "outputDir": false, "useOutputDir": "y"}`);
  assert(loadLastOpenDir(path) == "");
  assert(loadOutputDir(path) == "");
  assert(!loadUseOutputDir(path));

  write(path, "{broken");
  saveOutputDir(path, "/x");
  saveUseOutputDir(path, true);
  assert(readText(path) == "{broken");
}
