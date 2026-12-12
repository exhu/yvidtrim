/**
 * JSON serialization for user-rebound command binding overrides. Exports
 * only commands whose active bindings differ from defaults (including
 * explicit unbinds as empty arrays) and imports overrides safely without
 * throwing on malformed JSON or unknown commands.
 */
module yguilib.commands.bindings_json;

import yguilib.commands.context : mainInputContext;
import yguilib.commands.registry : CommandBindingsModel, CommandRegistry,
  InputBinding, InputTrigger, InputTriggerKind;
import yguilib.events.event_id : EventId;
import yguilib.events.gamepad : GamepadButton, gamepadButtonFromName,
  gamepadButtonName;
import yguilib.events.keyboard : KeyChord, Keycode, Scancode;
import yguilib.events.mouse : MouseButton, MouseChord, mouseButtonFromName,
  mouseButtonName;

/// Summary of `importBindingOverridesJson`.
struct BindingImportResult {
  /// Number of commands whose overrides were applied.
  size_t applied;
  /// Number of skipped malformed entries, unknown commands, or invalid inputs.
  size_t skipped;
}

/// Serializes all customized command bindings in `reg` to a JSON string.
/// Only commands with `reg.hasCustomBindings(id)` are included; explicitly
/// unbound commands serialize as `[]`.
string exportBindingOverridesJson(const CommandRegistry reg) {
  import std.json : JSONValue, toJSON;

  assert(reg !is null, "reg must not be null");
  const events = reg.getEventRegistry();
  JSONValue[string] overrides;
  foreach (const id; reg.registeredCommandIds()) {
    if (!reg.hasCustomBindings(id)) {
      continue;
    }
    JSONValue[] arr;
    foreach (const ref b; reg.bindings(id)) {
      arr ~= bindingToJson(b);
    }
    overrides[events.name(id)] = JSONValue(arr);
  }
  JSONValue[string] root;
  root["version"] = JSONValue(1);
  root["overrides"] = JSONValue(overrides);
  const JSONValue doc = JSONValue(root);
  return toJSON(doc, true);
}

/// Parses JSON binding overrides produced by `exportBindingOverridesJson`
/// and applies them to `reg`. Logs warnings and skips malformed JSON,
/// unknown commands, or invalid bindings without throwing. Notifies
/// `CommandBindingsModel` once if at least one command override is applied.
BindingImportResult importBindingOverridesJson(
  CommandRegistry reg, string json
) {
  import std.json : JSONException, JSONType, JSONValue, parseJSON;
  import std.logger : warningf;

  assert(reg !is null, "reg must not be null");
  JSONValue root;
  try {
    root = parseJSON(json);
  } catch (JSONException e) {
    warningf("importBindingOverridesJson: malformed JSON: %s", e.msg);
    return BindingImportResult(0, 1);
  }
  if (!validateRootObject(root)) {
    return BindingImportResult(0, 1);
  }
  const overridesVal = "overrides" in root.object;
  BindingImportResult result;
  foreach (cmdName, arrVal; overridesVal.object) {
    importCommandEntry(reg, cmdName, arrVal, result);
  }
  if (result.applied > 0) {
    reg.getBindingsModel().notifyChanged();
  }
  return result;
}

private:

enum int bindingJsonVersion = 1;

auto bindingToJson(in InputBinding b) {
  import std.json : JSONValue;

  JSONValue[string] obj;
  obj["context"] = JSONValue(
    b.context.length == 0 ? mainInputContext : b.context
  );
  final switch (b.trigger.kind) {
  case InputTriggerKind.key:
    obj["kind"] = JSONValue("key");
    obj["key"] = JSONValue(cast(uint) b.trigger.key.key);
    obj["scancode"] = JSONValue(cast(int) b.trigger.key.scancode);
    obj["mods"] = JSONValue(cast(uint) b.trigger.key.mods);
    obj["label"] = JSONValue(b.trigger.displayName());
    break;
  case InputTriggerKind.mouse:
    obj["kind"] = JSONValue("mouse");
    obj["button"] = JSONValue(mouseButtonName(b.trigger.mouse.button));
    obj["mods"] = JSONValue(cast(uint) b.trigger.mouse.mods);
    break;
  case InputTriggerKind.gamepad:
    obj["kind"] = JSONValue("gamepad");
    obj["button"] = JSONValue(gamepadButtonName(b.trigger.gamepad));
    break;
  }
  obj["repeat"] = JSONValue(b.repeat);
  obj["release"] = JSONValue(b.release);
  return JSONValue(obj);
}

bool validateRootObject(T)(const ref T root) {
  import std.json : JSONType;
  import std.logger : warningf;

  if (root.type != JSONType.object) {
    warningf("importBindingOverridesJson: root must be a JSON object");
    return false;
  }
  if (const verVal = "version" in root.object) {
    const ver = readJsonInt(*verVal);
    if (ver.isNull || ver.get() != bindingJsonVersion) {
      warningf("importBindingOverridesJson: unsupported version");
      return false;
    }
  }
  const overridesVal = "overrides" in root.object;
  if (overridesVal is null || overridesVal.type != JSONType.object) {
    warningf("importBindingOverridesJson: missing or invalid 'overrides'");
    return false;
  }
  return true;
}

void importCommandEntry(T)(
  CommandRegistry reg,
  string cmdName,
  const ref T arrVal,
  ref BindingImportResult result
) {
  import std.json : JSONType;
  import std.logger : warningf;

  const EventId id = reg.getEventRegistry().find(cmdName);
  if (id.isNull || !reg.isCommandRegistered(id)) {
    warningf("importBindingOverridesJson: unknown command '%s'", cmdName);
    result.skipped += 1;
    return;
  }
  if (arrVal.type != JSONType.array) {
    warningf(
      "importBindingOverridesJson: bindings for '%s' must be an array",
      cmdName
    );
    result.skipped += 1;
    return;
  }
  InputBinding[] parsed;
  foreach (const ref elem; arrVal.array) {
    const maybeBinding = parseBindingObject(elem, id, cmdName);
    if (maybeBinding.isNull) {
      result.skipped += 1;
    } else {
      parsed ~= maybeBinding.get();
    }
  }
  if (arrVal.array.length == 0 || parsed.length > 0) {
    reg.replaceAllCommandBindingsNoNotify(id, parsed);
    result.applied += 1;
  }
}

auto parseBindingObject(T)(const ref T elem, EventId id, string cmdName) {
  import std.json : JSONType;
  import std.logger : warningf;
  import std.typecons : Nullable;

  alias Result = Nullable!InputBinding;
  if (elem.type != JSONType.object) {
    warningf("importBindingOverridesJson: non-object binding for '%s'",
      cmdName);
    return Result.init;
  }
  const kindVal = readJsonStringField(elem, "kind");
  if (kindVal.isNull) {
    warningf("importBindingOverridesJson: missing 'kind' for '%s'", cmdName);
    return Result.init;
  }
  const ctxOpt = readOptionalStringField(elem, "context", mainInputContext);
  const repeatOpt = readOptionalBoolField(elem, "repeat", false);
  const releaseOpt = readOptionalBoolField(elem, "release", false);
  if (ctxOpt.isNull || repeatOpt.isNull || releaseOpt.isNull) {
    warningf("importBindingOverridesJson: invalid metadata for '%s'", cmdName);
    return Result.init;
  }
  const trigOpt = parseTriggerObject(elem, kindVal.get(), cmdName);
  if (trigOpt.isNull || !trigOpt.get().isValid()) {
    return Result.init;
  }
  InputBinding b;
  b.trigger = trigOpt.get();
  b.command = id;
  b.context = ctxOpt.get().length == 0 ? mainInputContext : ctxOpt.get();
  b.repeat = b.trigger.kind == InputTriggerKind.key ? repeatOpt.get() : false;
  b.release = releaseOpt.get();
  return Result(b);
}

auto parseTriggerObject(T)(const ref T elem, string kind, string cmdName) {
  import std.logger : warningf;
  import std.typecons : Nullable;

  alias Result = Nullable!InputTrigger;
  if (kind == "key") {
    return parseKeyTrigger(elem, cmdName);
  }
  if (kind == "mouse") {
    return parseMouseTrigger(elem, cmdName);
  }
  if (kind == "gamepad") {
    return parseGamepadTrigger(elem, cmdName);
  }
  warningf(
    "importBindingOverridesJson: unknown kind '%s' for '%s'", kind, cmdName
  );
  return Result.init;
}

auto parseKeyTrigger(T)(const ref T elem, string cmdName) {
  import std.logger : warningf;
  import std.typecons : Nullable;

  alias Result = Nullable!InputTrigger;
  const keyOpt = readJsonIntField(elem, "key");
  const scanOpt = readJsonIntField(elem, "scancode");
  const modsOpt = readJsonIntField(elem, "mods");
  if (keyOpt.isNull || scanOpt.isNull || modsOpt.isNull ||
      keyOpt.get() < 0 || keyOpt.get() > uint.max ||
      scanOpt.get() < 0 || scanOpt.get() > int.max ||
      modsOpt.get() < 0 || modsOpt.get() > ushort.max) {
    warningf("importBindingOverridesJson: invalid key trigger for '%s'",
      cmdName);
    return Result.init;
  }
  const trig = InputTrigger.fromKey(KeyChord(
    cast(Keycode) keyOpt.get(),
    cast(Scancode) scanOpt.get(),
    cast(ushort) modsOpt.get()
  ));
  if (!trig.isValid()) {
    warningf("importBindingOverridesJson: empty key trigger for '%s'",
      cmdName);
    return Result.init;
  }
  return Result(trig);
}

auto parseMouseTrigger(T)(const ref T elem, string cmdName) {
  import std.logger : warningf;
  import std.typecons : Nullable;

  alias Result = Nullable!InputTrigger;
  const btnName = readJsonStringField(elem, "button");
  const modsOpt = readJsonIntField(elem, "mods");
  if (btnName.isNull || modsOpt.isNull ||
      modsOpt.get() < 0 || modsOpt.get() > ushort.max) {
    warningf("importBindingOverridesJson: invalid mouse trigger for '%s'",
      cmdName);
    return Result.init;
  }
  const MouseButton btn = mouseButtonFromName(btnName.get());
  if (btn == MouseButton.none) {
    warningf(
      "importBindingOverridesJson: unknown mouse button '%s' for '%s'",
      btnName.get(), cmdName
    );
    return Result.init;
  }
  return Result(
    InputTrigger.fromMouse(MouseChord(btn, cast(ushort) modsOpt.get()))
  );
}

auto parseGamepadTrigger(T)(const ref T elem, string cmdName) {
  import std.logger : warningf;
  import std.typecons : Nullable;

  alias Result = Nullable!InputTrigger;
  const btnName = readJsonStringField(elem, "button");
  if (btnName.isNull) {
    warningf("importBindingOverridesJson: invalid gamepad trigger for '%s'",
      cmdName);
    return Result.init;
  }
  const GamepadButton btn = gamepadButtonFromName(btnName.get());
  if (btn == GamepadButton.invalid) {
    warningf(
      "importBindingOverridesJson: unknown gamepad button '%s' for '%s'",
      btnName.get(), cmdName
    );
    return Result.init;
  }
  return Result(InputTrigger.fromGamepad(btn));
}

auto readJsonInt(T)(const ref T val) {
  import std.json : JSONType;
  import std.typecons : Nullable;

  if (val.type == JSONType.integer) {
    return Nullable!long(val.integer);
  }
  if (val.type == JSONType.uinteger && val.uinteger <= cast(ulong) long.max) {
    return Nullable!long(cast(long) val.uinteger);
  }
  return Nullable!long.init;
}

auto readJsonIntField(T)(const ref T obj, string field) {
  import std.typecons : Nullable;

  const p = field in obj.object;
  if (p is null) {
    return Nullable!long.init;
  }
  return readJsonInt(*p);
}

auto readJsonStringField(T)(const ref T obj, string field) {
  import std.json : JSONType;
  import std.typecons : Nullable;

  const p = field in obj.object;
  if (p is null || p.type != JSONType.string) {
    return Nullable!string.init;
  }
  return Nullable!string(p.str);
}

auto readOptionalStringField(T)(
  const ref T obj, string field, string fallback
) {
  import std.json : JSONType;
  import std.typecons : Nullable;

  const p = field in obj.object;
  if (p is null) {
    return Nullable!string(fallback);
  }
  if (p.type != JSONType.string) {
    return Nullable!string.init;
  }
  return Nullable!string(p.str);
}

auto readOptionalBoolField(T)(const ref T obj, string field, bool fallback) {
  import std.json : JSONType;
  import std.typecons : Nullable;

  const p = field in obj.object;
  if (p is null) {
    return Nullable!bool(fallback);
  }
  if (p.type == JSONType.true_) {
    return Nullable!bool(true);
  }
  if (p.type == JSONType.false_) {
    return Nullable!bool(false);
  }
  return Nullable!bool.init;
}

version (unittest) {
  import yguilib.commands.context : capturedInputContext;
  import yguilib.commands.registry : CommandDef, CommandInfo, GamepadBinding,
    KeyBinding, MouseBinding;
  import yguilib.events.app_event : AppEvent;
  import yguilib.events.event_id : EventRegistry;
  import yguilib.events.keyboard : Keymod;
  import yguilib.model : ModelTracker;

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
  assert(emptyDoc["version"].integer == 1);
  assert(emptyDoc["overrides"].type == JSONType.object);
  assert(emptyDoc["overrides"].object.length == 0);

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
  assert("app.cmd.play" in doc["overrides"].object);
  assert("app.cmd.markIn" in doc["overrides"].object);
  assert("app.cmd.markOut" in doc["overrides"].object);
  assert("app.cmd.exportVid" !in doc["overrides"].object);
  assert(doc["overrides"]["app.cmd.markOut"].array.length == 0);

  // Round-trip into a fresh registry with identical defaults.
  JsonTestCommands set2;
  auto reg2 = makeJsonTestRegistry(set2);
  auto tracker = ModelTracker!CommandBindingsModel(reg2.getBindingsModel());
  assert(tracker.update());
  const prevVer = reg2.getBindingsModel().getModelVersion();

  const res = importBindingOverridesJson(reg2, exported);
  assert(res.applied == 3 && res.skipped == 0);
  // Exactly one model notification for the whole import.
  assert(tracker.update());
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
  auto tracker = ModelTracker!CommandBindingsModel(reg.getBindingsModel());
  assert(tracker.update());

  const badRes = importBindingOverridesJson(reg, "{not valid json");
  assert(badRes.applied == 0 && badRes.skipped == 1);
  assert(!tracker.update());

  const wrongVer = importBindingOverridesJson(
    reg, `{"version": 99, "overrides": {}}`
  );
  assert(wrongVer.applied == 0 && wrongVer.skipped == 1);
  assert(!tracker.update());

  const mixedJson = `{
    "version": 1,
    "overrides": {
      "app.cmd.doesNotExist": [],
      "app.cmd.play": [
        {"context": "main", "kind": "unknownKind", "repeat": false,
          "release": false},
        {"context": "main", "kind": "mouse", "button": "NotAButton",
          "mods": 0, "repeat": false, "release": false},
        {"context": "main", "kind": "gamepad", "button": "Pad B",
          "repeat": false, "release": false}
      ]
    }
  }`;
  const mixRes = importBindingOverridesJson(reg, mixedJson);
  assert(mixRes.applied == 1 && mixRes.skipped == 3);
  assert(tracker.update());
  assert(reg.shortcutText(set.play.id) == "Pad B");
}
