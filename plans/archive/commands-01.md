# Phase 1: Command Registry Core

Status: done

Overview: [commands.md](commands.md). Read `AGENTS.md`, `codestyle.md`,
`ARCHITECTURE.md` first.

## Goal
Add the `yguilib.commands` subsystem (data model only, no dispatch) and expose
it as `UiSystem.commands()`.

## Context
- Event ids: `yguilib/source/yguilib/events/event_id.d` (`EventRegistry`,
  `register`, `registerSet!S(prefix)`), typed view events:
  `events/payload.d` (`ViewEventDef!T`, `make`, `matches`, `payload`).
- Key types: `events/keyboard.d` (`Keycode`, `Scancode`, `Keymod`).
- yvidtrim matches a key by keycode OR scancode (`isKey`,
  `source/yvidtrim/controller.d:958`); keep that semantic in `KeyChord`.
- Subsystem layout: `<pkg>/<sub>/package.d` public API plus `internal/*.d`
  (`package(yguilib):`), see ARCHITECTURE.md "Adding a Subsystem".

## Tasks
1. `yguilib/source/yguilib/commands/package.d`:
   - `enum CommandPhase { press, release }`,
     `enum CommandSource { key, button, api }`.
   - `struct CommandPayload { CommandPhase phase; bool repeat;
     CommandSource source; }` (fits `ViewPayload` inline storage).
   - `alias CommandDef = ViewEventDef!CommandPayload;`
   - `struct CommandInfo { string field; string label; }` (label for
     tooltip/help; `field` names the set member).
   - `struct KeyChord { Keycode key; Scancode scancode; ushort mods; }`:
     matches when key OR scancode equals (a zero/unknown member is ignored)
     and the ctrl/alt/shift/gui bits equal `mods` exactly (lock keys
     ignored). Function `bool chordMatches(in KeyChord c, in KeyData k)`.
   - `struct KeyBinding { KeyChord chord; EventId command; bool repeat;
     bool release; bool underModal; }` (no default-arg constructors; use a
     fluent builder or explicit fields per codestyle).
   - `interface CommandRegistry` with `registerSet!S` as a final template
     helper or free function, `bindKey`, `bindings(EventId)`,
     `enabled` getter/setter pair (by id), `label`, `shortcutText`
     (`" / "`-joined chord names, e.g. `"Shift+Left"`, `"?"`), `fire`.
     `registerSet` asserts every `CommandDef` field has a `CommandInfo`.
   - Chord name formatting lives here (pure function, unit-tested).
2. `commands/internal/registry.d`: implementation; lookup chord -> bindings
   (small array scan is fine); several bindings per command allowed; the same
   chord bound twice asserts.
3. `UiSystem.commands()` in `uisystem.d`, created in `UiSystemImpl` and
   headless UiSystem. `fire` builds `def.make(null, payload)` and calls
   `sendAppEvent` (queued, no renaming).
4. Meson test target for the new modules (shared `test_main.d`).
5. ARCHITECTURE.md: add `commands/` to the topology tree.

## Tests
- Chord matching: key-only, scancode-only, exact modifiers, Shift variants,
  `?` as `Keycode.question` and as Shift+slash scancode.
- `registerSet` assigns ids, labels; missing info asserts (if testable without
  aborting, otherwise skip).
- `shortcutText` for multi-binding commands; `enabled` round trip; `fire`
  enqueues a view event whose `payload` has `source == api`.

## Done When
Build and tests pass via `run_verify.d --checks`; overview status updated.
