# Command Registry and Bindings

Status: in progress (phase 1 done)

## Goal
One authoritative place in `yguilib` that maps inputs (keys now; buttons;
later mouse/gamepad) to named commands. A command fires by posting a view
event to the queue (`host.sendAppEvent`), so controllers handle each action
in one `handleEvent` branch regardless of what triggered it. Tooltip and help
shortcut text come from the bindings, so they cannot drift.

Fixes in yvidtrim: the same action is defined in four places
(`handleKeyDown` if-chain, `handleTransportAction`, tooltip hints in
`uitree/mainview.d`, help text in `uitree/overlays.d`) and they already
disagree (`<<` button vs J with K held; "Play / Pause (Space / K)" hint while
K is hold/pause; Shift variants keyboard-only).

## Decisions (agreed)
- Commands are data plus an event id; no delegates. Firing a command =
  queued view event, `id` = command id, payload `CommandPayload`.
- Focus wins for Enter: a focused button always takes Enter/keypad Enter.
- Space goes to a focused button only when focus was reached by keyboard or
  API (`FocusSystem.focusVisible()`); after mouse focus Space goes to
  command bindings.
- Command events are global: they skip `passViewEvent` renaming.
- Modal barrier applies to bindings: while `modalActive()`, only bindings
  marked `underModal` fire (mirrors `Controller.inputUnderModal`).

## Design Sketch
```
yguilib/source/yguilib/commands/
  package.d   CommandPayload, CommandPhase, CommandSource, KeyChord,
              KeyBinding, CommandInfo, CommandRegistry (public API)
  internal/   registry impl, CommandKeySystem (capture pass)

struct CommandPayload { CommandPhase phase; bool repeat; CommandSource src; }
alias CommandDef = ViewEventDef!CommandPayload;   // field in a command set
struct XxxCommands { CommandDef play; CommandDef markIn; ... }

CommandRegistry (UiSystem.commands(), main thread):
  registerSet!S(prefix, CommandInfo[] infos) -> S  // ids via EventRegistry
  bindKey(KeyBinding b)          // chord -> command, repeat, release, modal
  enabled(EventId) / enabled(EventId, bool) accessor pair
  label(EventId), shortcutText(EventId)  // "Space", "[ / Left"
  fire(EventId, CommandPayload)  // API trigger, queued like any other

Dispatch (capture pass, after widget-local key systems):
  PopupMenu(-200) Focus(-100) TextInputKey Button TextEdit ScrollBoxKey
    ──► CommandKeySystem ──► controllers ──► bubble
```

## Phases
| # | File | Scope | Status |
|---|------|-------|--------|
| 1 | [commands-01.md](commands-01.md) | Registry, types, UiSystem API | done |
| 2 | [commands-02.md](commands-02.md) | Key dispatch system, Space rule | todo |
| 3 | [commands-03.md](commands-03.md) | Button `.command()`, guidemo | todo |
| 4 | [commands-04.md](commands-04.md) | yvidtrim migration, help text | todo |

## Non-goals (TODO.md, later)
Input context stack replacing `modalActive`/`inputUnderModal`; persistent
captured-viewport mode; mouse/gamepad bindings; user-rebindable keys;
`checked` command state.

## Verification (every phase)
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes;
`ARCHITECTURE.md` updated for new modules/data flow (under 250 lines).
