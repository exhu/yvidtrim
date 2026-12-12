# Phase 06: User-Rebindable Keys & JSON Override Serialization

## Goal
Support runtime user rebinding of commands (keyboard, mouse, and gamepad)
with default-binding preservation, conflict resolution (unbind or swap),
`VersionedModel` change notification (`CommandBindingsModel`), and JSON
override export/import serialization.

## Guidelines
- Read `codestyle.md` before editing: 2-space indent, 80-col max line length,
  no overloaded functions, no default parameter values, `getXxx`/`setXxx`
  accessors, non-null invariants.
- Observed UI state must use `VersionedModel` (`yguilib.model`) +
  `ModelTracker`; no hand-rolled revision counters.
- Keep `yguilib/` independent of `source/yvidtrim/` and `source/guidemo/`.

## Tasks

### 1. `CommandBindingsModel` & Default vs Active Bindings in `registry.d`
- `yguilib/source/yguilib/commands/registry.d`:
  - Add `final class CommandBindingsModel : VersionedModel` with package-private
    `void notifyChanged()` (`edit(); commit();`).
  - Owned by `CommandRegistry`: expose `CommandBindingsModel getBindingsModel()`.
  - In `Entry`, store both `InputBinding[] defaultBindings;` and
    `InputBinding[] bindings;` (active bindings).
  - Registration helpers (`bindKey`, `bindMouse`, `bindGamepad`, `bindInput`)
    append to both `defaultBindings` and `bindings` and notify
    `fBindingsModel`.
  - Add rebinding API (explicit names, no overloads, no default params):
    - `struct RebindResult { bool applied; EventId displacedCommand; }`
    - `RebindResult rebindCommand(in InputBinding newBinding, bool swapOnConflict)`:
      - Asserts `newBinding.command` is registered and `newBinding.trigger.isValid()`.
      - Normalizes empty `context` to `mainInputContext`.
      - Checks if another command in the same `(context, release)` already
        uses `newBinding.trigger`:
        - If found (`otherCmd`):
          - If `swapOnConflict` and `newBinding.command` has an existing
            binding in `(context, release)`, moves that old trigger to
            `otherCmd` in `(context, release)`.
          - Otherwise removes the conflicting binding from `otherCmd`.
          - Records `displacedCommand = otherCmd`.
      - Replaces `newBinding.command`'s binding in `(context, release)` (or
        appends if none existed in that context/release).
      - Calls `fBindingsModel.notifyChanged()` if anything changed and returns
        `RebindResult(true, displacedCommand)`.
    - `void replaceCommandBindingsInContext(EventId command, string context, in InputBinding[] newBindings)`:
      - Replaces all active bindings of `command` in `context` (removing any
        conflicting triggers from other commands in `context`), notifies
        `fBindingsModel`.
    - `bool unbindCommandInContext(EventId command, string context)`:
      - Removes all active bindings of `command` in `context`; returns true
        and notifies `fBindingsModel` if any were removed.
    - `bool unbindTriggerInContext(in InputTrigger trigger, string context, bool release)`:
      - Removes any active binding matching `(trigger, context, release)`;
        returns true and notifies `fBindingsModel` if removed.
    - `void resetCommandBindings(EventId command)`:
      - Restores `command`'s active bindings from `defaultBindings` (clearing
        conflicts on other commands if needed), notifies `fBindingsModel` if
        changed.
    - `void resetAllBindings()`:
      - Restores every command's active bindings from `defaultBindings`,
        notifies `fBindingsModel` if any changed.
    - `bool hasCustomBindings(EventId command) const`:
      - Returns true when active `bindings` differ from `defaultBindings`.
    - `const(InputBinding)[] defaultBindingsOf(EventId command) const` and
      `EventId[] registeredCommandIds() const` (or `const(EventId)[]` helper
      for serialization/UI enumeration).

### 2. JSON Override Serialization: `yguilib/source/yguilib/commands/bindings_json.d`
- Module `yguilib.commands.bindings_json`.
- `string exportBindingOverridesJson(const CommandRegistry reg)`:
  - Emits a JSON object `{"version": 1, "overrides": { "<cmdName>": [ ... ] }}`.
  - Includes ONLY commands where `reg.hasCustomBindings(id)` is true (an
    explicitly unbound command serializes as `[]` so unbinding persists!).
  - Each binding object encodes:
    - `"context"`: string
    - `"kind"`: `"key"`, `"mouse"`, or `"gamepad"`
    - For `"key"`: `"key"` (uint keycode), `"scancode"` (int scancode),
      `"mods"` (ushort bitmask) — plus human-readable `"label"` (optional,
      ignored on import) or symbolic names so JSON is readable AND lossless.
    - For `"mouse"`: `"button"` (`mouseButtonName`), `"mods"` (ushort).
    - For `"gamepad"`: `"button"` (`gamepadButtonName`).
    - `"repeat"`: bool, `"release"`: bool.
- `struct BindingImportResult { size_t applied; size_t skipped; }`
- `BindingImportResult importBindingOverridesJson(CommandRegistry reg, string json)`:
  - Parses JSON safely (catching `JSONException`, logging `warningf`,
    returning `BindingImportResult(0, 1)` on malformed JSON).
  - For each command name in `"overrides"`:
    - Looks up `EventId` in `reg.getEventRegistry()` (skip + warn if unknown
      or not a registered command).
    - Parses valid bindings (skip + warn on invalid trigger/kind), applies
      them to that command (clearing prior bindings of that command and
      resolving conflicts), and increments `applied` / `skipped`.
  - Notifies `CommandBindingsModel` once when done if `applied > 0`.

### 3. Unit Tests
- Add `unittest`s in `registry.d` and `bindings_json.d`:
  - Rebind key/mouse/gamepad, conflict unbind vs conflict swap, unbind
    command/trigger, reset single command, reset all, `ModelTracker` version
    bumps (and no-op does not bump).
  - JSON export emits only modified commands, empty array preserves explicit
    unbind, round-trip import restores key/mouse/gamepad overrides, unknown
    command names and malformed JSON are skipped safely without throwing.

## Verification
Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
All static checks, C tests, and D builds/unittests must pass.
