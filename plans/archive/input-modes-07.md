# Phase 07: Game-Like `guidemo` Page, Docs & `TODO.md` Cleanup

## Goal
Build a game-like `guidemo` showcase page (Page 16: "Input Modes") that
exercises persistent captured viewport mode, relative mouse aim, WASD +
gamepad movement, spell shortcuts, mouse bindings, separate `"inventory"` and
`"spells"` contexts, live `InputMode`/`InputContextStack` HUD, and interactive
user key rebinding + JSON override export/import. Update `ARCHITECTURE.md`
(under 250 lines) and remove the completed "input modes" item from `TODO.md`.

## Guidelines
- Read `codestyle.md` and `.agents/skills/gui-widget/SKILL.md` before editing.
- Follow existing `guidemo` page conventions (`PageControllerParams`,
  `registerDemoPages`, `ModelTracker`, `DemoPage` enum, header tabs).
- Keep `ARCHITECTURE.md` strictly under 250 lines.
- Keep all files within 80 columns and `codestyle.md` rules.

## Tasks

### 1. Game-like `guidemo` Page 16 ("Input Modes")
- New files:
  - `source/guidemo/pages/input_modes_page.d` (view + model + commands)
  - `source/guidemo/pages/input_modes_controller.d` (controller + unit tests)
- Register commands (e.g. `InputModesCommands`, prefix `"guidemo.arena"`):
  - In `"captured"` context:
    - Movement: `moveUp` (`W`, hold/release), `moveDown` (`S`, hold/release),
      `moveLeft` (`A`, hold/release), `moveRight` (`D`, hold/release)
    - Spells: `spell1` (`1` + `Pad A`), `spell2` (`2` + `Pad B`),
      `spell3` (`3` + `Pad X`), `spell4` (`4` + `Pad Y`)
    - Actions: `primaryFire` (`LMB` + `Pad RB`), `secondaryFire` (`RMB` +
      `Pad LB`), `toggleInventory` (`I`), `toggleSpells` (`K`)
  - In `"inventory"` context (blocking):
    - `closeInventory` (`I`, `Esc`), `useItem` (`Enter` / `Space`)
  - In `"spells"` context (blocking):
    - `closeSpells` (`K`, `Esc`), `nextSpellPage` (`Tab` / `Right`),
      `prevSpellPage` (`Left`)
- Page layout & visual showcase:
  - **Arena Viewport** (Canvas `CustomDraw` + `ViewportCapture(contextName:
    "captured", captureOnClick: true)` + `Focus`):
    - Draws a dark tactical grid, player avatar, aiming direction line &
      crosshair driven by relative mouse (`relX/relY`) or right gamepad stick,
      spell cast flashes/cooldown rings, and primary/secondary fire pulses.
    - Clicking viewport (or pressing Enter when focused) enters persistent
      captured mode; `Esc` / `F6` leaves captured mode and restores focus
      navigation.
    - Timer (running only while moving/animating cooldowns — zero-CPU idle
      sleep!) updates player position & cooldown bars.
  - **Live Status HUD**:
    - Shows current `InputMode`, active `InputContextStack` chain, last
      command + `CommandSource` + `CommandPhase`, and gamepad stick readout.
  - **Inventory & Spellbook Overlay Panels**:
    - Toggled via `I` / `K` (or buttons), pushing `"inventory"` / `"spells"`
      blocking contexts and leaving capture so the cursor is free to click
      panel controls; closing pops the context.
  - **Interactive Key Rebinding Card**:
    - Displays key/mouse/gamepad shortcuts for the arena spells & actions
      (synced live via `ModelTracker!CommandBindingsModel`).
    - Clicking "Rebind" enters a listening state (`"rebind"` blocking
      context, or dedicated capture handler) that captures the next key,
      mouse button, or gamepad button press (`Esc` cancels), calls
      `rebindCommand(binding, true)` (swapping on conflict), and updates the
      displayed shortcut immediately.
    - "Reset Defaults", "Export JSON", and "Re-import JSON" buttons with a
      status line showing override JSON length / applied count.
- Wire Page 16 into `source/guidemo/model.d`, `source/guidemo/view.d`,
  `source/guidemo/guidemoapp.d` (and update `guidemoapp.d` header comment).
- Ensure switching away from Page 16 cleans up any active capture /
  `"inventory"` / `"spells"` contexts!
- Add headless unit tests in `input_modes_controller.d` covering:
  - Entering/leaving captured mode, spell/movement/mouse/gamepad commands.
  - Opening/closing Inventory & Spellbook contexts.
  - Interactive rebind + reset + JSON export/import round-trip.

### 2. Update `ARCHITECTURE.md` and `TODO.md`
- `ARCHITECTURE.md`:
  - Update Section 1 ("Phased Main Event Loop & Input Dispatch") to describe
    `InputContextStack`, `InputMode`, `ViewportCapture` persistent capture,
    `CommandKeySystem` (key/mouse/gamepad + contexts), `CommandBindingsModel`,
    and SDL3 gamepad events.
  - Keep `ARCHITECTURE.md` strictly under 250 lines!
- `TODO.md`:
  - Remove the completed `input modes on top of the command registry` item
    (lines 1-16).

## Verification
Run full checks:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
And smoke-test the built binaries:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --run yvidtrim -- --help
```
All static checks, C tests, and D builds/unittests must pass.
