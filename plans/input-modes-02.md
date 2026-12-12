# Phase 02: Migrate Modal Dialogs, Screenshot, DebugDraw & Remove Legacy Modal Flags

## Goal
Replace `UiSystem.getModalActive()`, `Controller.getInputUnderModal()`,
`DefaultController.setInputUnderModal()`, and `KeyBinding.underModal` with the
input context stack built in Phase 01:
- Dialogs push/pop `dialogInputContext` (`blocksLower = true`).
- `ScreenshotController` and `DebugDrawController` become global command
  bindings (`globalInputContext`).
- `UiSystemImpl.dispatchToControllers` blocks raw input events whenever
  `hasBlockingInputContext()` is true.

## Guidelines
- Read `codestyle.md` before editing: 2-space indent, 80-col max line length,
  no overloaded functions, no default parameter values, `getXxx`/`setXxx`
  accessors, non-null invariants.
- Use `rdmd .agents/skills/search-code/scripts/search_code.d` to verify zero
  remaining references to `getModalActive`, `getInputUnderModal`,
  `setInputUnderModal`, and `underModal`.

## Tasks

### 1. Dialog layer -> `dialogInputContext`
- `yguilib/source/yguilib/controls/dialog.d` and
  `yguilib/source/yguilib/widgets/internal/dialog_layer_system.d`:
  - When `showDialog(ui, dialog)` transitions the dialog layer from empty to
    non-empty (or if `!ui.hasInputContext(dialogInputContext)`), push
    `ui.pushInputContext(dialogInputContext, true)`.
  - When `closeDialog`, `closeAllDialogs`, or
    `DialogLayerSystem.onWidgetReleased` empties the dialog stack, pop
    `dialogInputContext` (`ui.popInputContext(dialogInputContext)`).
  - Ensure `DialogLayerSystem` has access to `UiSystem` (or a callback passed
    from `UiSystemImpl`) so releasing the last dialog widget also pops
    `dialogInputContext`.

### 2. Convert `ScreenshotController` and `DebugDrawController` to global commands
- `yguilib/source/yguilib/utils/screenshot.d`:
  - Define `struct ScreenshotCommands { CommandDef capture; }`.
  - In `ScreenshotController` constructor: register the command set (e.g.
    prefix `"yguilib.screenshot"`, label `"Take screenshot"`) on
    `ui.getCommands()` (re-registration is idempotent in `EventRegistry`/
    `CommandRegistry`, or if already registered with bindings, avoid duplicate
    chord assertion by only binding if unbound or replacing — make sure
    multiple unit tests creating `ScreenshotController` on separate headless
    `UiSystem`s work cleanly, and document single-controller-per-`UiSystem`).
  - Bind each configured shortcut (default `F12`) in `globalInputContext`.
  - In `handleEvent(AppEvent ev)`: handle `fCommands.capture.matches(ev)`
    (on `CommandPhase.press`) and call `requestScreenshotNow()`, returning
    `HandleResult.consumed()`. Remove `setInputUnderModal(true)` and raw key
    matching.
  - Update unit tests in `screenshot.d` to dispatch through `UiSystemImpl`
    (or `dispatchForTest`) so `CommandKeySystem` fires the global command even
    under a blocking context!
- `yguilib/source/yguilib/utils/debugdraw.d`:
  - Define `struct DebugDrawCommands { CommandDef cycle; }`.
  - Register `"yguilib.debugdraw"` (`"Cycle debug draw"`) and bind configured
    shortcuts (default `Alt+F12`) in `globalInputContext`.
  - In `handleEvent(AppEvent ev)`: handle `fCommands.cycle.matches(ev)` and
    call `cycleMode()`, returning `HandleResult.consumedUpdate()`.
  - Remove `setInputUnderModal(true)` and update unit tests in `debugdraw.d`.

### 3. Remove legacy modal flags and update dispatcher
- `yguilib/source/yguilib/commands/registry.d`:
  - Remove `KeyBinding.underModal`.
  - Assert `b.context.length > 0` or default empty `b.context` to
    `mainInputContext` in `bindKey` (keeping empty -> `mainInputContext` is
    ergonomic for struct-literal callers like `KeyBinding b; b.chord = ...;`).
- `yguilib/source/yguilib/commands/internal/command_key_system.d`:
  - Remove `ModalQuery` / `fModalActive` completely; rely solely on
    `InputContextStack`.
- `yguilib/source/yguilib/controller.d`:
  - Remove `Controller.getInputUnderModal()` and
    `DefaultController.setInputUnderModal()` / `fInputUnderModal`.
- `yguilib/source/yguilib/uisystem.d` & `uisystem_impl.d`:
  - Remove `UiSystem.getModalActive()`.
  - In `UiSystemImpl.dispatchToControllers`:
    ```d
    const bool inputBlocked = (event.isKeyboardEvent() ||
      event.isMouseEvent()) && hasBlockingInputContext();
    ```
    If `inputBlocked`, return `ControllerPassResult(false, false, false)`
    immediately (skip raw input to controllers; view/command/window/user
    events still reach all controllers).
  - In `UiSystemImpl.getInputMode()`: use `hasInputContext(dialogInputContext)`
    instead of `getModalActive()`.
  - In `UiSystemImpl.dumpInfo()`: replace per-controller `inputUnderModal`
    with top-level `inputMode` and `inputContexts` array.

### 4. Update all callers & tests
- Update `source/yvidtrim/commands.d`, `source/yvidtrim/controller.d`,
  `source/guidemo/hover_button.d`, `source/guidemo/pages/dialogs_controller.d`,
  `source/guidemo/pages/popupmenu_controller.d`,
  `yguilib/source/yguilib/controls/popup_menu.d`,
  `yguilib/source/yguilib/internal/controller_stack.d`,
  `yguilib/source/yguilib/internal/timer_service.d`,
  `yguilib/source/yguilib/widgets/widget_view.d`.
- Verify zero remaining matches with:
  ```bash
  rdmd .agents/skills/search-code/scripts/search_code.d --expect-none \
    -e 'getModalActive|getInputUnderModal|setInputUnderModal|underModal'
  ```

## Verification
Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
All static checks, C tests, and D builds/unittests must pass.
