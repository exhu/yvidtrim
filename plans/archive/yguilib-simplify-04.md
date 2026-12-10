# Phase 04: Core API Cleanup (`UiSystem`, `CommandRegistry`, `KeyChord`)

Part of [yguilib-simplify.md](yguilib-simplify.md).

## Goals
Remove unused sub-interfaces on `UiSystem`/`WidgetSystemHost`, collapse
`CommandRegistry` into a `final class`, remove unused `Controller.sendAppEvent`,
unify `KeyShortcut` and `KeyChord`, and deduplicate shortcut-matching helpers.

## Tasks

### 1. Collapse Unused `UiSystem` / `WidgetSystemHost` Sub-Interfaces
- `yguilib/source/yguilib/uisystem.d` and `widget/system.d`:
  - Inline `ControllerList`, `ClipboardControl`, and `WidgetSystemControl`
    methods directly into `UiSystem`.
  - Inline `EventControl` and `TimerControl` (moved to `timers.d` in Phase 02)
    methods directly into `WidgetSystemHost`.
  - Remove redundant direct inheritance of `FocusControl` and `UiRegistry` from
    `UiSystem` (already inherited via `WidgetSystemHost`).
  - Make `UiSystem.layerWidgetFromType` and `registerLayerWidgetWithType`
    `protected` (matching `findWidgetSystemByType`), and update the single
    test assert at `controls/ui_layers.d:389` to use the public template.
- Update any imports referencing the removed interface names.

### 2. Collapse `CommandRegistry` & `CommandRegistryImpl`
- Merge `commands/internal/registry.d` (`CommandRegistryImpl`) into
  `commands/package.d` as `final class CommandRegistry` (matching
  `EventRegistry`).
- Delete `yguilib/source/yguilib/commands/internal/registry.d` and update
  `yguilib/meson.build` and `internal/uisystem_impl.d`.

### 3. Remove `Controller.sendAppEvent` from `Controller` Interface
- `yguilib/source/yguilib/controller/package.d`: remove `sendAppEvent` from
  `interface Controller` (L155); keep `sendAppEvent` on `DefaultController`.
- Remove no-op `sendAppEvent` stubs from `internal/timer_service.d:353` and
  `controller/internal/controller_stack.d:142` (and any other test stubs).

### 4. Unify `KeyShortcut` and `KeyChord`
- Move `KeyChord` (currently `commands/package.d:52-59,164-169`) into
  `yguilib/source/yguilib/events/keyboard.d`, replacing `KeyShortcut` (L15-37).
- Provide `bool matches(in AppEvent.KeyData k) const` and
  `bool matchesKeyDown(in AppEvent ev) const`, guarding both `Keycode.unknown`
  and `Scancode.unknown` consistently.
- Update `commands/`, `utils/debugdraw.d`, `utils/screenshot.d`, and
  `widget/internal/dialog_layer_system.d:76`.
- Extract shared `matchesAnyChord(in KeyChord[] chords, in AppEvent ev)` (in
  `events/keyboard.d`) and use it in both `DebugDrawController`
  (`utils/debugdraw.d:172-179`) and `ScreenshotController`
  (`utils/screenshot.d:112-119`).

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
