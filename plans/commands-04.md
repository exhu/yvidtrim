# Phase 4: yvidtrim Migration

Status: done

Overview: [commands.md](commands.md). Requires phases 1-3. Read `AGENTS.md`,
`codestyle.md`, `ARCHITECTURE.md`.

## Goal
yvidtrim actions are defined once: a command set plus a binding table. Keys
and transport buttons fire the same commands; tooltips and help shortcut
columns are generated from bindings.

## Context
- `source/yvidtrim/controller.d`: `handleKeyDown` (~318), overlay keys
  (~350), `dispatchPlaybackKey`/`dispatchKeyL`/`dispatchNavAndMarkKey`/
  `dispatchStepKey`, `handleKeyUp` (~522), `handleTransportAction` (~604),
  key tests (~1060-1690).
- `source/yvidtrim/uitree/mainview.d`: `MainEvents.transport*`,
  `TransportBtnSpec`, `addNavButtons`/`addMarkButtons`/`addUtilityButtons`,
  `makeTransportButton` (`.focusable(false)` stays: Enter must keep reaching
  the player, and with focus-wins-for-Enter a click-focused button would
  steal it).
- `source/yvidtrim/uitree/overlays.d`: help text (~35).

## Tasks
1. `YvidtrimCommands` set (new module, e.g. `source/yvidtrim/commands.d`,
   added to meson): quit, mute, fullscreen, viewMode, playPause, shuttleK,
   shuttleJ, shuttleL, toggleLoop, stepFrameBack/Fwd, stepSecondBack/Fwd,
   markIn, markOut, jumpMarkIn, jumpMarkOut, jumpStart, jumpEnd, dumpPlan,
   export, info, help, escape (leave fullscreen). Labels from current hints.
2. Binding table matching today's keys exactly (exact modifiers, repeat:
   arrows and `[`/`]` repeat, others not; J/K/L with `release`; `?` both
   forms; Esc not `underModal` so dialogs still get cancel). Register before
   `MainView` is built.
3. Controller: one `handleCommand` switch over command ids (press/release),
   keeping K-held neighbor logic for J/L. Remove the raw key chains,
   `handleKeyUp`, `handleTransportAction`, `isKey`/`isEnterKey`/
   `isQuestionKey` if unused, and `MainEvents.transport*`.
4. Transport buttons use `.command(...)`; delete hand-written hints. Buttons
   map to the same commands as keys (`<<` = shuttleJ, `>>` = shuttleL, Play =
   playPause), which fixes the hint/behaviour drift.
5. Help overlay: generate the shortcut column of command lines from
   `shortcutText`; keep non-command lines (popup/dialog navigation) static.
   Keep the existing section layout.
6. Update controller and view tests to drive keys through `UiSystem` dispatch
   (or post command events) and assert the same behaviour as before.
7. ARCHITECTURE.md: yvidtrim key/command flow, `commands.d` in topology.

## Tests
- Every former shortcut still triggers its action (port existing tests).
- J/K/L hold: release events reach the shuttle.
- Dialog shown: playback keys blocked, Esc cancels the dialog.
- Tooltip of the Play button shows "Space"; help text contains generated
  shortcuts.

## Done When
`run_verify.d --checks` passes; `run_verify.d --run yvidtrim -- <video>`
smoke run by hand if a sample is available; overview status `done`; in
TODO.md item 1 drop the "planned in `plans/commands.md`, do that first" note.
