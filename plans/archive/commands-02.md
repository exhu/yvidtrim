# Phase 2: Key Dispatch and the Space Rule

Status: done

Overview: [commands.md](commands.md). Requires phase 1. Read `AGENTS.md`,
`codestyle.md`, `ARCHITECTURE.md` ("Phased Main Event Loop") first; use the
`gui-widget` skill for WidgetSystem work.

## Goal
Key events that match a binding fire its command from the capture pass, after
all widget-local key systems and before controllers. Focused buttons keep
Enter always and Space only after keyboard focus.

## Context
- Dispatch: `yguilib/source/yguilib/internal/uisystem_impl.d`
  (`dispatchDiscreteEvent` ~538, modal barrier ~603).
- Capture systems and priorities: PopupMenu -200, Focus -100, TextInputKey
  -10, Button/TextEdit, ScrollableTextBoxKey
  (`widget/internal/*_system.d`, `*_key.d`).
- Button capture: `widget/internal/button_system.d` (`handleCaptureEvent`,
  `handleKeyDown`, `isActivationKey` ~497).
- `FocusSystem.focusVisible()` (`widget/internal/focus_system.d:166`): true
  after keyboard/API focus, false after mouse focus.

## Tasks
1. `commands/internal/command_key_system.d`: `CommandKeySystem`
   (`WidgetSystem`, capture pass) with a capture priority after every
   widget-local key system (verify the actual numbers; add a named constant).
   Registered by default in `UiSystemImpl` (and headless).
   - keyDown: first enabled matching binding; if `modalActive()` and not
     `underModal`, skip it. Repeat events fire only if `binding.repeat`,
     otherwise are consumed silently. Fire `press` with `source = key`.
     Disabled command: not consumed (falls through to controllers).
   - Remember scancode -> binding for `release` bindings; on keyUp of that
     scancode fire `release` (modifiers ignored) and consume. Clear held
     entries on window focus loss (fire release) so holds cannot stick.
2. ButtonSystem: Enter/keypad Enter keep pressing the focused button; Space
   presses it only when `focusVisible()`, otherwise is not consumed. Update
   module docs and the `Enter / Space` help line note if any in yguilib.
3. Modal barrier stays for controllers; document in ARCHITECTURE.md that
   bindings follow the same rule via `underModal`.
4. ARCHITECTURE.md dispatch diagram: add `CommandKeySystem` to step 1.

## Tests (headless, `WidgetFixture` where possible)
- Binding fires a queued view event with `press`; key consumed; controller
  does not see the key.
- Focused TextEdit: typing a bound letter edits text, no command.
- Focused button + Enter: button action, no command, for keyboard and mouse
  focus. Space after Tab focus: button; Space after click focus: command.
- Popup menu open: bound key eaten by menu.
- Dialog shown: plain binding blocked, `underModal` binding fires.
- Repeat policy; release fired on keyUp with changed modifiers; release on
  focus loss; disabled command not consumed.

## Done When
Build and tests pass via `run_verify.d --checks`; overview status updated.
