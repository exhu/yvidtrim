/**
 * The user's configuration files: where they are on each platform, and
 * loading of the key binding overrides.
 */
module yvidtrim.user_config;

import yguilib.commands.bindings_json : BindingImportResult,
  importBindingOverridesJson;
import yguilib.commands.registry : CommandRegistry;

/// Returns the value of an environment variable, or null when unset.
alias EnvLookup = string delegate(string name);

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
