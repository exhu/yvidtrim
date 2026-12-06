# Phase 3: Buttons Bound to Commands; guidemo Consumer

Status: done

Overview: [commands.md](commands.md). Requires phases 1-2. Read `AGENTS.md`,
`codestyle.md`, `ARCHITECTURE.md`; use the `gui-widget` skill.

## Goal
A button can trigger a command instead of a plain `actionEvent`, mirrors the
command's enabled state, and shows its shortcut in the tooltip. guidemo
uses commands for its global keys as the first real consumer.

## Context
- `yguilib/source/yguilib/widget/button_comp.d` (`ButtonComponent`),
  `widget/internal/button_system.d`, `widget/internal/press_support.d`
  (`emitButtonAction`), `controls/button.d` (`ButtonBuilder.action`,
  `tooltipText`, `enabled`).
- guidemo global keys: `source/guidemo/controller.d` (quit/page keys).

## Tasks
1. `ButtonComponent.command` (`EventId`, null by default). When set, the
   button fires the command (`press`, `source = button`) through
   `UiSystem.commands().fire` instead of `passViewEvent`; `actionEvent` and
   `command` are mutually exclusive (assert). `ButtonRepeat` re-fires with
   `repeat = true`.
2. Enabled sync: ButtonSystem `preLayout` sets `inputEnabled` from
   `commands().enabled(id)` when it changed (registry keeps a change counter
   so the check is cheap; invalidate visuals only on change).
3. `ButtonBuilder.command(in CommandDef def)`: asserts the command is
   registered; if no explicit `tooltipText`, the tooltip is
   `label (shortcutText)` (just `label` without bindings). Commands and
   bindings must be registered before views are built (document it).
4. guidemo: define a `GuidemoCommands` set for the controller's global keys
   (quit, page switching, etc.), bind keys, handle the command events in the
   controller and drop the matching raw key branches. Keep behaviour equal.
5. ARCHITECTURE.md: Buttons paragraph mentions `.command()`.

## Tests
- Click on a command button enqueues the command (`source == button`), no
  `actionEvent`.
- Disabling the command disables the button (no click event, disabled
  colours); re-enabling restores it.
- Tooltip text composed from label and shortcut; explicit tooltip wins.
- guidemo controller tests updated to dispatch through `UiSystem` (keys) or
  command events.

## Done When
Build and tests pass via `run_verify.d --checks`; guidemo smoke run
(`run_verify.d --run guidemo`) works by hand if possible; overview status
updated.
