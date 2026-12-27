/**
 * Command bindings as JSON: an application's default bindings, and the user
 * overrides of them. Both use one format:
 * ---
 * {"version": 2, "bindings": {
 *   "app.cmd.play": ["Space", {"mouse": "Ctrl+RMB"}, {"gamepad": "Pad A"}],
 *   "app.cmd.step": [{"key": "Left", "repeat": true}],
 *   "app.cmd.shuttle": [{"key": "L", "hold": true}]
 * }}
 * ---
 * A string is short for `{"key": name}`. An entry may also set `context`,
 * `release` (fire on release) and `hold` (bind both press and release).
 * A command listed in an override file has exactly the listed bindings; `[]`
 * unbinds it. Importing never throws on malformed input.
 */
module yguilib.commands.bindings_json;

import std.json : JSONType, JSONValue;
import yguilib.commands.context : mainInputContext;
import yguilib.commands.registry : CommandBindingsModel, CommandRegistry,
  InputBinding, InputTrigger, InputTriggerKind;
import yguilib.events.event_id : EventId;
import yguilib.events.gamepad : GamepadButton, gamepadButtonFromName,
  gamepadButtonName;
import yguilib.events.keyboard : keyChordFromName, keyChordName;
import yguilib.events.mouse : mouseChordFromName, mouseChordName;

/// Summary of a binding import.
struct BindingImportResult {
  /// Number of commands whose bindings were applied.
  size_t applied;
  /// Number of skipped entries and commands, or 1 for an unusable document.
  size_t skipped;
}

/// Serializes all customized command bindings in `reg` to a JSON string.
/// Only commands with `reg.hasCustomBindings(id)` are included; explicitly
/// unbound commands serialize as `[]`.
string exportBindingOverridesJson(const CommandRegistry reg) {
  import std.json : JSONOptions, toJSON;

  assert(reg !is null, "reg must not be null");
  const events = reg.getEventRegistry();
  JSONValue[string] bindings;
  foreach (const id; reg.registeredCommandIds()) {
    if (!reg.hasCustomBindings(id)) {
      continue;
    }
    JSONValue[] arr;
    foreach (const ref b; reg.bindings(id)) {
      arr ~= bindingToJson(b);
    }
    bindings[events.name(id)] = JSONValue(arr);
  }
  JSONValue[string] root;
  root["version"] = JSONValue(bindingJsonVersion);
  root["bindings"] = JSONValue(bindings);
  const JSONValue doc = JSONValue(root);
  return toJSON(doc, true, JSONOptions.doNotEscapeSlashes);
}

/// Adds the bindings of `json` to `reg` as defaults, with `reg.bindInput`.
/// Its commands must be registered, and, as for `bindInput`, no input may be
/// bound twice. Omitted fields are false, and the context is
/// `mainInputContext`.
BindingImportResult bindDefaultBindingsJson(
  CommandRegistry reg, string json
) {
  assert(reg !is null, "reg must not be null");
  BindingImportResult result;
  auto commands = readBindingsObject(json);
  if (commands.type != JSONType.object) {
    result.skipped = 1;
    return result;
  }
  foreach (const name; sortedKeys(commands)) {
    const EventId id = findCommand(reg, name);
    if (id.isNull || commands[name].type != JSONType.array) {
      warnSkipped(name, "unknown command or not an array");
      result.skipped += 1;
      continue;
    }
    foreach (const ref elem; commands[name].array) {
      const parsed = parseEntry(elem, id, BindingTraits.init, name);
      if (parsed.length == 0) {
        result.skipped += 1;
      }
      foreach (const ref b; parsed) {
        reg.bindInput(b);
      }
    }
    result.applied += 1;
  }
  return result;
}

/**
 * Replaces the bindings of each command listed in `json`; other commands
 * keep theirs. An omitted context, `repeat` or `hold` is that of the
 * command's defaults. An input given to a command is taken from any other;
 * of two listed commands claiming one input, the first by name keeps it.
 * Logs and skips what it cannot use. Notifies `CommandBindingsModel` once if
 * at least one command is applied.
 */
BindingImportResult importBindingOverridesJson(
  CommandRegistry reg, string json
) {
  assert(reg !is null, "reg must not be null");
  BindingImportResult result;
  auto commands = readBindingsObject(json);
  if (commands.type != JSONType.object) {
    result.skipped = 1;
    return result;
  }
  InputBinding[] claimed;
  foreach (const name; sortedKeys(commands)) {
    importCommandEntry(reg, name, commands[name], claimed, result);
  }
  if (result.applied > 0) {
    reg.getBindingsModel().notifyChanged();
  }
  return result;
}

private:

enum int bindingJsonVersion = 2;

/// Values of the fields an entry leaves out.
struct BindingTraits {
  string context = mainInputContext;
  bool repeat;
  bool hold;
}

JSONValue bindingToJson(in InputBinding b) {
  JSONValue[string] obj;
  obj["context"] = JSONValue(
    b.context.length == 0 ? mainInputContext : b.context
  );
  final switch (b.trigger.kind) {
  case InputTriggerKind.key:
    obj["key"] = JSONValue(keyChordName(b.trigger.key));
    break;
  case InputTriggerKind.mouse:
    obj["mouse"] = JSONValue(mouseChordName(b.trigger.mouse));
    break;
  case InputTriggerKind.gamepad:
    obj["gamepad"] = JSONValue(gamepadButtonName(b.trigger.gamepad));
    break;
  }
  obj["repeat"] = JSONValue(b.repeat);
  obj["release"] = JSONValue(b.release);
  obj["hold"] = JSONValue(false);
  return JSONValue(obj);
}

/// Returns the `bindings` object of the document `json`, or a null value
/// (with a warning) when the document is unusable.
JSONValue readBindingsObject(string json) {
  import std.json : parseJSON;
  import std.logger : warningf;

  JSONValue root;
  try {
    root = parseJSON(json);
  } catch (Exception e) {
    warningf("key bindings: malformed JSON: %s", e.msg);
    return JSONValue.init;
  }
  if (root.type != JSONType.object) {
    warningf("key bindings: root must be a JSON object");
    return JSONValue.init;
  }
  if (const ver = "version" in root.object) {
    if (ver.type != JSONType.integer || ver.integer != bindingJsonVersion) {
      warningf("key bindings: unsupported version");
      return JSONValue.init;
    }
  }
  const bindings = "bindings" in root.object;
  if (bindings is null || bindings.type != JSONType.object) {
    warningf("key bindings: missing or invalid 'bindings'");
    return JSONValue.init;
  }
  return root["bindings"];
}

string[] sortedKeys(ref JSONValue obj) {
  import std.algorithm.sorting : sort;

  string[] names = obj.object.keys;
  names.sort();
  return names;
}

/// Returns the id of the command `name`, or the null id.
EventId findCommand(CommandRegistry reg, string name) {
  const EventId id = reg.getEventRegistry().find(name);
  return !id.isNull && reg.isCommandRegistered(id) ? id : EventId.init;
}

void warnSkipped(string command, string reason) {
  import std.logger : warningf;

  warningf("key bindings: skipped for '%s': %s", command, reason);
}

BindingTraits defaultTraits(const CommandRegistry reg, EventId id) {
  BindingTraits traits;
  bool press;
  bool release;
  const defaults = reg.defaultBindingsOf(id);
  if (defaults.length > 0) {
    traits.context = defaults[0].context;
  }
  foreach (const ref b; defaults) {
    traits.repeat = traits.repeat || b.repeat;
    press = press || !b.release;
    release = release || b.release;
  }
  traits.hold = press && release;
  return traits;
}

void importCommandEntry(
  CommandRegistry reg,
  string name,
  const JSONValue entries,
  ref InputBinding[] claimed,
  ref BindingImportResult result
) {
  const EventId id = findCommand(reg, name);
  if (id.isNull || entries.type != JSONType.array) {
    warnSkipped(name, "unknown command or not an array");
    result.skipped += 1;
    return;
  }
  const traits = defaultTraits(reg, id);
  InputBinding[] accepted;
  foreach (const ref elem; entries.array) {
    const parsed = parseEntry(elem, id, traits, name);
    if (parsed.length == 0) {
      result.skipped += 1;
    } else if (isClaimed(claimed, parsed)) {
      warnSkipped(name, parsed[0].trigger.displayName() ~
        " is already given to another command");
      result.skipped += 1;
    } else {
      accepted ~= parsed;
    }
  }
  if (entries.array.length == 0 || accepted.length > 0) {
    reg.replaceAllCommandBindingsNoNotify(id, accepted);
    claimed ~= accepted;
    result.applied += 1;
  }
}

bool isClaimed(in InputBinding[] claimed, in InputBinding[] wanted) {
  foreach (const ref w; wanted) {
    foreach (const ref c; claimed) {
      if (c.context == w.context && c.release == w.release &&
          c.trigger.sameAs(w.trigger)) {
        return true;
      }
    }
  }
  return false;
}

/// Parses one entry of the command `id` into one binding, or the press and
/// release pair of a held input. Returns none (with a warning) when invalid.
InputBinding[] parseEntry(
  const JSONValue elem, EventId id, in BindingTraits traits, string name
) {
  JSONValue[string] obj;
  if (elem.type == JSONType.string) {
    obj["key"] = JSONValue(elem.str);
  } else if (elem.type == JSONType.object) {
    foreach (const field, value; elem.object) {
      obj[field] = value;
    }
  }
  if (!hasValidFields(obj)) {
    warnSkipped(name, "invalid entry " ~ elem.toString());
    return null;
  }
  InputBinding b;
  if (!readTrigger(obj, b.trigger)) {
    warnSkipped(name, "unknown input " ~ elem.toString());
    return null;
  }
  b.command = id;
  b.context = "context" in obj ? obj["context"].str : traits.context;
  if (b.context.length == 0) {
    b.context = mainInputContext;
  }
  const bool isKey = b.trigger.kind == InputTriggerKind.key;
  b.repeat = isKey && readBool(obj, "repeat", traits.repeat);
  b.release = readBool(obj, "release", false);
  const bool hold = readBool(
    obj, "hold", "release" !in obj && traits.hold
  );
  if (!hold) {
    return [b];
  }
  InputBinding up = b;
  up.release = true;
  up.repeat = false;
  return [b, up];
}

/// True when `obj` has one input, known fields of the right types, and does
/// not ask for both `hold` and `release`.
bool hasValidFields(const JSONValue[string] obj) {
  size_t inputs;
  foreach (const field, value; obj) {
    const bool isString = value.type == JSONType.string;
    const bool isBool = value.type == JSONType.true_ ||
      value.type == JSONType.false_;
    switch (field) {
    case "key", "mouse", "gamepad":
      inputs += 1;
      goto case;
    case "context":
      if (!isString) {
        return false;
      }
      break;
    case "repeat", "release", "hold":
      if (!isBool) {
        return false;
      }
      break;
    default:
      return false;
    }
  }
  return inputs == 1 &&
    !(readBool(obj, "hold", false) && readBool(obj, "release", false));
}

bool readBool(const JSONValue[string] obj, string field, bool fallback) {
  const value = field in obj;
  return value is null ? fallback : value.type == JSONType.true_;
}

/// Sets `trigger` from the input field of `obj`; false when unknown.
bool readTrigger(const JSONValue[string] obj, ref InputTrigger trigger) {
  if (const key = "key" in obj) {
    const chord = keyChordFromName(key.str);
    if (!chord.isNull) {
      trigger = InputTrigger.fromKey(chord.get());
    }
    return !chord.isNull;
  }
  if (const mouse = "mouse" in obj) {
    const chord = mouseChordFromName(mouse.str);
    if (!chord.isNull) {
      trigger = InputTrigger.fromMouse(chord.get());
    }
    return !chord.isNull;
  }
  const button = gamepadButtonFromName(obj["gamepad"].str);
  if (button == GamepadButton.invalid) {
    return false;
  }
  trigger = InputTrigger.fromGamepad(button);
  return true;
}

version (unittest) {
  import yguilib.commands.context : capturedInputContext;
  import yguilib.commands.registry : CommandDef, CommandInfo, GamepadBinding,
    KeyBinding, MouseBinding;
  import yguilib.events.app_event : AppEvent;
  import yguilib.events.event_id : EventRegistry;
  import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
  import yguilib.events.mouse : MouseButton, MouseChord;
  import yguilib.model_store : ModelReader;

  struct JsonTestCommands {
    CommandDef play;
    CommandDef markIn;
    CommandDef markOut;
    CommandDef exportVid;
  }

  immutable CommandInfo[] jsonTestInfos = [
    CommandInfo("play", "Play"),
    CommandInfo("markIn", "Mark In"),
    CommandInfo("markOut", "Mark Out"),
    CommandInfo("exportVid", "Export"),
  ];

  CommandRegistry makeJsonTestRegistry(ref JsonTestCommands set) {
    auto reg = new CommandRegistry(new EventRegistry(), (AppEvent) {});
    set = reg.registerSet!JsonTestCommands("app.cmd", jsonTestInfos);
    reg.bindKey(KeyBinding(
      KeyChord(Keycode.space, Scancode.space, 0),
      set.play.id, false, false, mainInputContext
    ));
    reg.bindKey(KeyBinding(
      KeyChord(Keycode.i, Scancode.i, 0),
      set.markIn.id, false, false, mainInputContext
    ));
    reg.bindKey(KeyBinding(
      KeyChord(Keycode.o, Scancode.o, 0),
      set.markOut.id, false, false, mainInputContext
    ));
    reg.bindKey(KeyBinding(
      KeyChord(Keycode.e, Scancode.e, Keymod.ctrl),
      set.exportVid.id, false, false, mainInputContext
    ));
    return reg;
  }
}

// Export only modified commands, preserve explicit unbind, round-trip import.
unittest {
  import std.json : JSONType, parseJSON;

  JsonTestCommands set1;
  auto reg1 = makeJsonTestRegistry(set1);

  // Unmodified registry exports empty overrides object.
  const emptyJson = exportBindingOverridesJson(reg1);
  const emptyDoc = parseJSON(emptyJson);
  assert(emptyDoc["version"].integer == 2);
  assert(emptyDoc["bindings"].type == JSONType.object);
  assert(emptyDoc["bindings"].object.length == 0);

  // Modify play (key + mouse), markIn (gamepad in captured context),
  // explicitly unbind markOut; leave exportVid unmodified.
  reg1.replaceCommandBindingsInContext(
    set1.play.id,
    mainInputContext,
    [
      InputBinding(
        InputTrigger.fromKey(KeyChord(Keycode.k, Scancode.k, Keymod.lctrl)),
        set1.play.id, mainInputContext, true, false
      ),
      InputBinding(
        InputTrigger.fromMouse(MouseChord(MouseButton.right, Keymod.shift)),
        set1.play.id, mainInputContext, false, true
      ),
    ]
  );
  reg1.rebindCommand(
    InputBinding(
      InputTrigger.fromGamepad(GamepadButton.south),
      set1.markIn.id, capturedInputContext, false, false
    ),
    false
  );
  assert(reg1.unbindCommandInContext(set1.markOut.id, mainInputContext));

  const exported = exportBindingOverridesJson(reg1);
  const doc = parseJSON(exported);
  assert("app.cmd.play" in doc["bindings"].object);
  assert("app.cmd.markIn" in doc["bindings"].object);
  assert("app.cmd.markOut" in doc["bindings"].object);
  assert("app.cmd.exportVid" !in doc["bindings"].object);
  assert(doc["bindings"]["app.cmd.markOut"].array.length == 0);

  // Round-trip into a fresh registry with identical defaults.
  JsonTestCommands set2;
  auto reg2 = makeJsonTestRegistry(set2);
  auto reader = ModelReader!CommandBindingsModel(reg2.getBindingsModel());
  assert(reader.changed());
  const prevVer = reg2.getBindingsModel().getModelVersion();

  const res = importBindingOverridesJson(reg2, exported);
  assert(res.applied == 3 && res.skipped == 0);
  // Exactly one model notification for the whole import.
  assert(reader.changed());
  assert(reg2.getBindingsModel().getModelVersion() == prevVer + 1);

  assert(reg2.shortcutText(set2.play.id) == "Ctrl+K / Shift+RMB");
  assert(reg2.bindings(set2.play.id)[0].repeat);
  assert(reg2.bindings(set2.play.id)[1].release);
  assert(reg2.bindings(set2.markIn.id).length == 2);
  assert(reg2.shortcutText(set2.markIn.id) == "I / Pad A");
  assert(reg2.bindings(set2.markOut.id).length == 0);
  assert(reg2.hasCustomBindings(set2.markOut.id));
  assert(!reg2.hasCustomBindings(set2.exportVid.id));
  assert(reg2.shortcutText(set2.exportVid.id) == "Ctrl+E");
}

// Malformed JSON, unknown commands, and invalid triggers are skipped safely.
unittest {
  JsonTestCommands set;
  auto reg = makeJsonTestRegistry(set);
  auto reader = ModelReader!CommandBindingsModel(reg.getBindingsModel());
  assert(reader.changed());

  const badRes = importBindingOverridesJson(reg, "{not valid json");
  assert(badRes.applied == 0 && badRes.skipped == 1);
  assert(!reader.changed());

  const wrongVer = importBindingOverridesJson(
    reg, `{"version": 1, "overrides": {}}`
  );
  assert(wrongVer.applied == 0 && wrongVer.skipped == 1);
  assert(!reader.changed());

  const mixedJson = `{
    "version": 2,
    "bindings": {
      "app.cmd.doesNotExist": [],
      "app.cmd.play": [
        {"joystick": "X"},
        {"mouse": "NotAButton"},
        {"key": "NoSuchKey"},
        {"key": "A", "repaet": true},
        {"key": "A", "hold": true, "release": true},
        7,
        {"gamepad": "Pad B"}
      ]
    }
  }`;
  const mixRes = importBindingOverridesJson(reg, mixedJson);
  assert(mixRes.applied == 1 && mixRes.skipped == 7);
  assert(reader.changed());
  assert(reg.shortcutText(set.play.id) == "Pad B");
}

// Omitted context, repeat and hold come from the command's defaults.
unittest {
  JsonTestCommands set;
  auto reg = makeJsonTestRegistry(set);
  const res = bindDefaultBindingsJson(reg, `{"bindings": {
    "app.cmd.play": [{"key": "K", "hold": true}],
    "app.cmd.markIn": [{"key": "Left", "repeat": true}]
  }}`);
  assert(res.applied == 2 && res.skipped == 0);
  assert(!reg.hasCustomBindings(set.play.id));
  assert(reg.defaultBindingsOf(set.play.id).length == 3);

  const over = importBindingOverridesJson(reg, `{"bindings": {
    "app.cmd.play": ["J"],
    "app.cmd.markIn": ["A"]
  }}`);
  assert(over.applied == 2 && over.skipped == 0);
  const play = reg.bindings(set.play.id);
  assert(play.length == 2);
  assert(!play[0].release && play[1].release);
  assert(play[0].trigger.sameAs(play[1].trigger));
  assert(reg.bindings(set.markIn.id)[0].repeat);
}

// Two overrides claiming one input: the first command by name keeps it.
// A held input taken from a command takes its release binding too.
unittest {
  JsonTestCommands set;
  auto reg = makeJsonTestRegistry(set);
  bindDefaultBindingsJson(reg, `{"bindings": {
    "app.cmd.exportVid": [{"key": "K", "hold": true}]
  }}`);

  const res = importBindingOverridesJson(reg, `{"bindings": {
    "app.cmd.play": ["K"],
    "app.cmd.markOut": ["K"]
  }}`);
  assert(res.applied == 1 && res.skipped == 1);
  assert(reg.shortcutText(set.markOut.id) == "K");
  // Every entry of play was rejected, so it keeps its default.
  assert(reg.shortcutText(set.play.id) == "Space");
  assert(reg.bindings(set.exportVid.id).length == 1);
  assert(reg.shortcutText(set.exportVid.id) == "Ctrl+E");
}
