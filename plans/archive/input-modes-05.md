# Phase 05: Mouse & Gamepad Command Bindings

## Goal
Extend `CommandRegistry` and `CommandKeySystem` to bind mouse buttons (with
optional keyboard modifiers) and gamepad buttons to commands alongside key
chords, respecting the active input context stack, hold/release tracking, and
`shortcutText` formatting.

## Guidelines
- Read `codestyle.md` before editing: 2-space indent, 80-col max line length,
  no overloaded functions, no default parameter values, `getXxx`/`setXxx`
  accessors, non-null invariants.
- Keep `yguilib/` independent of `source/yvidtrim/` and `source/guidemo/`.

## Tasks

### 1. Mouse trigger types: `yguilib/source/yguilib/events/mouse.d`
- Module `yguilib.events.mouse`.
- `enum MouseButton : ubyte`:
  - `none = 0`
  - `left = 1`
  - `middle = 2`
  - `right = 3`
  - `x1 = 4`
  - `x2 = 5`
- `struct MouseChord`:
  - `MouseButton button;`
  - `ushort mods;` (keyboard `Keymod` bitmask, matched via `modGroupsEqual`)
  - `bool matches(ubyte eventButton, ushort currentMods) const nothrow @safe @nogc`
- Display & parse helpers (for `shortcutText` and Phase 06 JSON):
  - `string mouseButtonName(MouseButton btn)` (`"LMB"`, `"MMB"`, `"RMB"`,
    `"Mouse4"`, `"Mouse5"`)
  - `MouseButton mouseButtonFromName(string name)` (returns `MouseButton.none`
    if unknown)
  - `string mouseChordName(in MouseChord c)` (e.g. `"Ctrl+RMB"`, `"LMB"`)
- Add `unittest`s in `mouse.d`.

### 2. Unified `InputTrigger` & `InputBinding` in `yguilib/source/yguilib/commands/registry.d`
- Extend `enum CommandSource`:
  `key`, `mouse`, `gamepad`, `button`, `menu`, `api`.
- Add `enum InputTriggerKind { key, mouse, gamepad }`.
- Add `struct InputTrigger`:
  - `InputTriggerKind kind;`
  - `KeyChord key;`
  - `MouseChord mouse;`
  - `GamepadButton gamepad = GamepadButton.invalid;`
  - Factory helpers:
    - `static InputTrigger fromKey(in KeyChord chord)`
    - `static InputTrigger fromMouse(in MouseChord chord)`
    - `static InputTrigger fromGamepad(GamepadButton button)`
  - `bool isValid() const`
  - `bool sameAs(in InputTrigger other) const`
  - `string displayName() const` (delegates to `chordName`, `mouseChordName`,
    `gamepadButtonName`)
- Add `struct MouseBinding`:
  - `MouseChord chord;`
  - `EventId command;`
  - `string context;` (empty defaults to `mainInputContext`)
  - `bool release;`
- Add `struct GamepadBinding`:
  - `GamepadButton button;`
  - `EventId command;`
  - `string context;` (empty defaults to `mainInputContext`)
  - `bool release;`
- Add `struct InputBinding`:
  - `InputTrigger trigger;`
  - `EventId command;`
  - `string context;`
  - `bool repeat;`
  - `bool release;`
  - Conversion helpers `inputBindingFromKey`, `inputBindingFromMouse`,
    `inputBindingFromGamepad`.
- Update `CommandRegistry`:
  - Store `InputBinding[] bindings;` per command entry (keeping `bindKey(in
    KeyBinding b)` working seamlessly by converting to `InputBinding`, plus
    `bindMouse(in MouseBinding b)`, `bindGamepad(in GamepadBinding b)`, and
    `bindInput(in InputBinding b)`).
  - Keep `bindings(EventId command)` or provide `inputBindings(EventId
    command)` returning `const(InputBinding)[]` (check callers of `bindings()`
    via `search-code` and update cleanly).
  - Scope duplicate-trigger assertion per `(context, release, trigger)`.
  - Add lookup methods:
    - `const(InputBinding)* findKeyBindingInContexts(in AppEvent.KeyData k, bool release, in string[] activeContexts) const`
    - `const(InputBinding)* findMouseBindingInContexts(ubyte button, ushort mods, bool release, in string[] activeContexts) const`
    - `const(InputBinding)* findGamepadBindingInContexts(GamepadButton button, bool release, in string[] activeContexts) const`
  - Update `shortcutText(EventId command)` to format all trigger kinds via
    `b.trigger.displayName()`.

### 3. Extend `CommandKeySystem` for mouse & gamepad buttons
- `yguilib/source/yguilib/commands/internal/command_key_system.d`:
  - Track current keyboard modifier state from `keyDown`/`keyUp` (or query
    SDL / track `fCurrentMods` from key events, cleared on `windowFocusLost`)
    so `MouseChord` modifier matching works deterministically in both real
    runs and headless unit tests!
  - Handle `AppEvent.Kind.mouseButtonDown` / `mouseButtonUp`:
    - Look up press/release bindings via `findMouseBindingInContexts`.
    - Fire with `CommandSource.mouse`; track held mouse buttons (by
      `MouseButton` + `context`) for release bindings.
    - Only consume the mouse event if a binding actually fires! (Unbound
      mouse buttons fall through untouched to controllers and `InputSystem`.)
  - Handle `AppEvent.Kind.gamepadButtonDown` / `gamepadButtonUp`:
    - Look up press/release bindings via `findGamepadBindingInContexts`.
    - Fire with `CommandSource.gamepad`; track held gamepad buttons (by
      `gamepadId`, `GamepadButton`, `context`) for release bindings.
    - Consume when matched.
  - Handle `AppEvent.Kind.gamepadRemoved`:
    - Release any held gamepad bindings belonging to the removed `gamepadId`.
  - `releaseAllHeld()` and `releaseInactiveHeld()` release held key, mouse,
    and gamepad bindings alike.
- Add thorough `unittest`s in `registry.d` and `command_key_system.d`:
  - Mouse button press/release bindings, modifier matching, context scoping,
    unbound mouse buttons passing through to `InputSystem`.
  - Gamepad button press/release bindings, `gamepadRemoved` releasing held
    buttons, context scoping, `shortcutText` with mixed key + mouse + gamepad
    bindings.

## Verification
Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
All static checks, C tests, and D builds/unittests must pass.
