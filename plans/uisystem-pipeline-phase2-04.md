# Phase 04: Migrate System Models & `PressActionSystem` to `ModelStore`

Part of `plans/uisystem-pipeline-phase2.md`.
Depends on Phase 03 (`EventLoop` bounded convergence and `ViewWatch` dispatch).

## Objective

Register the four `UiSystem`-owned singleton models (`ThemeModel`,
`UiSettingsModel`, `CommandStateModel`, `CommandBindingsModel`) in
`ModelStore`, replace `EventLoop.syncTheme()` special-casing with a
`ModelStore` view watch, and subscribe `PressActionSystem` to
`CommandStateModel` so command enabled/checked updates repaint automatically
even on an otherwise clean widget tree.

## Changes

### 1. Register System Models in `UiSystemImpl`

In `yguilib/source/yguilib/internal/uisystem_impl.d`:
- Replace `ModelTracker!ThemeModel fThemeTracker;` with `ThemeModel fTheme;`.
- In `this(Window w)`:
  1. Create `fModelStore = new ModelStore();` first.
  2. Create and register `fTheme = makeThemeModel();` via
     `fModelStore.registerSystem(fTheme);`.
  3. Create and register `fSettings = new UiSettingsModel();` via
     `fModelStore.registerSystem(fSettings);`.
  4. Create `fCommands = new CommandRegistry(fEvents, &sendAppEvent);` and
     register both of its models:
     - `fModelStore.registerSystem(fCommands.getStateModel());`
     - `fModelStore.registerSystem(fCommands.getBindingsModel());`
  5. Note registration order: `fCommands` models MUST be registered in
     `fModelStore` **before** `registerPressSystems()` so
     `PressActionSystem.onRegister(this)` finds `CommandStateModel` via
     `findSystemSlot!CommandStateModel()`!
  6. Register the theme view callback on `fModelStore`:
     ```d
     fModelStore.watchSystemView(fTheme.getSlotId(), &onThemeModelChanged);
     ```
  7. Keep `applyClearColor();` at the end of `this(Window w)` so the initial
     clear color is set immediately (before any `setKind()`).
- Add `assert(fTheme !is null);` to `invariant`.
- Update `override ThemeModel getTheme() { return fTheme; }`.
- Remove `package(yguilib) bool updateThemeTracker()`.
- Add private `void onThemeModelChanged()`:
  ```d
  void onThemeModelChanged() {
    applyClearColor();
    pipeline.notifyThemeChanged(fMainWindow);
    if (fMainWindow !is null && fMainWindow.rootWidget !is null) {
      fMainWindow.rootWidget.update(WidgetUpdateScope.visuals);
    }
  }
  ```

### 2. Remove `EventLoop.syncTheme()` Special-Casing

In `yguilib/source/yguilib/internal/event_loop.d` and `uisystem_impl.d`:
- Remove `EventLoop.syncTheme()` and remove the `syncTheme();` call inside
  `EventLoop.renderIfNeeded(...)`.
- In `UiSystemImpl.mainEventLoop()`:
  - Replace `fLoop.syncTheme();` (before `fMainWindow.create()`) with
    `fLoop.flushInitialModels();` so a theme (or settings/command state) set
    before `mainEventLoop()` takes effect on frame 0 without firing when
    unchanged.
- Check `EventLoop.presentOnly()` (`presentForTest()`):
  - Does any test mutate `ThemeModel` and call `presentForTest()` directly?
    (Earlier grep showed `presentForTest()` is only called once at
    `uisystem_test.d:3582` for update-checker testing, not theme.) Verify it
    still passes cleanly.

### 3. Migrate `PressActionSystem` to Watch `CommandStateModel`

In `yguilib/source/yguilib/widgets/internal/press_action_system.d`:
- In `override void onRegister(WidgetSystemHost newHost)`:
  - After `super.onRegister(newHost);`:
    ```d
    if (host !is null && host.getModelStore() !is null) {
      const slot = host.getModelStore().findSystemSlot!CommandStateModel();
      if (!slot.isNull) {
        host.getModelStore().watchSystem(slot, this);
      }
    }
    ```
  - Import `CommandStateModel` from `yguilib.commands.registry`.
  - Note: `onUnregister()` needs no manual unwatch because
    `UiSystemImpl.unregisterWidgetSystem(s)` calls
    `fModelStore.onSystemUnregistered(s)` automatically (and if `onRegister`
    is called with a new host in tests, `watchSystem` deduplicates).
- Add `override bool onModelsChanged(ref WidgetSystemContext ctx)`:
  ```d
  override bool onModelsChanged(ref WidgetSystemContext ctx) {
    stopStaleRepeat();
    syncCommandStates(ctx.getPreLayoutWidgets());
    return true;
  }
  ```
  - Returning `true` sets `step.pipelinePass = true`, guaranteeing that
    `pipeline.updateAndRender(win)` runs `preLayout`
    (`PressActionSystem.preLayout` + `StateLookSystem.preLayout` to update
    disabled/checked colors and call `w.update(WidgetUpdateScope.visuals)`)
    and repaints, even when no widget was previously marked dirty!
- Keep `preLayout` and `postLayout` (`syncCommandStates`) so newly visible
  widgets or isolated `PressFixture` tests continue to sync normally.

## Tests

1. Verify all existing GL and headless tests in
   `yguilib/source/yguilib/internal/theme_test.d` pass unchanged (initial
   `themeChanges == 0`, switch causes 1 render + 0 layouts +
   `themeChanges == 1`, same theme is a no-op, clear color updates before
   window creation and on switch).
2. Add tests in `yguilib/source/yguilib/internal/uisystem_test.d` (and/or
   `theme_test.d` for GL repaint):
   - **`CommandStateModel` wakeup on clean tree**: Build a command-bound
     button (`ButtonBuilder` with `ActivationOptions.fromCommand`) on a
     `Window`, render once so tree is completely clean (`!root.isTreeDirty()`).
     Call `ui.getCommands().getStateModel().setEnabled(cmd, false)` and
     `ui.stepForTest()` (no events, no `Effects.update`, no manual
     `Widget.update`). Assert `button.inputEnabled == false` AND that a render
     pass ran (button repainted disabled). Repeat for `setChecked(cmd, true)`
     on a checkable command: assert `button.components.stateLook.isChecked`
     became `true` and repainted.
   - **System model `ModelStore` visibility**: Verify `ThemeModel`,
     `UiSettingsModel`, `CommandStateModel`, and `CommandBindingsModel` are
     all `isRegisteredInStore()`, discoverable via `findSystemSlot!T()`, and
     waking subscribed controllers/views when `setKind`, `setMouseOpenAction`,
     `setEnabled`, or `rebindCommand` commits.
   - **Theme set before `mainEventLoop()`**: Set `ThemeKind.dark` before
     starting `mainEventLoop()` (with an immediate quit event) and verify
     `onThemeChanged` ran and clear color matched `darkPalette` on frame 0.

## Verification

Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
Confirm all static checks and all test suites pass.
