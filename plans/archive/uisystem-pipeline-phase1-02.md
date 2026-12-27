# Phase 02: System-Only Update Wakeup & Rename `requestUpdateView`

## Objective

1. Introduce `WidgetSystemHost.requestSystemUpdate()` so `HoverMark` and
   `PressMark` wake `SystemPhase.update` (`StateLookSystem`) directly without
   broadcasting `AppEvent.Kind.update` to every active controller and
   composite `WidgetView`.
2. Rename `SystemEventResult.requestUpdateView` to `requestPipelinePass` across
   `yguilib` so it accurately describes its behavior (running
   `preLayout`/`layout`/`render` in `WidgetSystemPipeline`, not
   `Controller.updateView()`).

## Scope & Files

- `yguilib/source/yguilib/widgets/system.d`
- `yguilib/source/yguilib/internal/uisystem_impl.d`
- `yguilib/source/yguilib/widgets/internal/press_support.d`
- `yguilib/source/yguilib/widgets/internal/state_look_system.d` (doc comment)
- `yguilib/source/yguilib/widgets/internal/system_pipeline.d`
- `yguilib/source/yguilib/widgets/internal/focus_system.d`
- `yguilib/source/yguilib/widgets/internal/input_system.d`
- `yguilib/source/yguilib/widgets/internal/key_activation_system.d`
- `yguilib/source/yguilib/widgets/internal/text_edit_system.d`
- `yguilib/source/yguilib/widgets/test_fixture.d` (`MockWidgetSystemHost`)
- `source/guidemo/hover_button.d` (`TestUiSystem`)
- `source/guidemo/pages/popupmenu_controller.d` (`StackUi`)

Read `codestyle.md` before editing: 2-space indent, max 80 chars/line, no
default params, section visibility labels.

## Detailed Steps

### 1. Add `WidgetSystemHost.requestSystemUpdate()`

In `yguilib/source/yguilib/widgets/system.d`:
- Add to `interface WidgetSystemHost`:
  ```d
  /**
   * Requests Phase 2 `SystemPhase.update` on widget systems without waking
   * controllers (used for widget-internal state such as hover/press changes
   * watched by `StateLookSystem`). Main-thread only.
   */
  void requestSystemUpdate();
  ```
- Implement `override void requestSystemUpdate()` in all 4 concrete
  `WidgetSystemHost` / `UiSystem` classes:
  1. `UiSystemImpl` (`yguilib/source/yguilib/internal/uisystem_impl.d`):
     - Add field `bool fPendingSystemUpdate = false;`.
     - `override void requestSystemUpdate() { fPendingSystemUpdate = true; }`
     - In `waitForEventsIfIdle()`: return early if `fPendingSystemUpdate` is
       true (before calling `messageBus.prepareToWait()` / SDL wait).
     - In `getNextWaitTimeoutMs()`: return `0` if `fPendingSystemUpdate` is
       true.
     - In `flushUpdatesPhase(ref LoopStep step)`:
       ```d
       if (fPendingSystemUpdate) {
         step.systemUpdate = true;
         fPendingSystemUpdate = false;
       }
       if (!step.broadcastUpdate && !step.systemUpdate) {
         return;
       }
       ```
       (This guarantees a `requestSystemUpdate()` called during Phase 1 runs
       in the same step's first `flushUpdatesPhase`; one called during Phase 2
       timers/frames runs in the second `flushUpdatesPhase`; and one called
       during Phase 3 `postLayout` wakes the next step with timeout 0 and
       cannot sleep indefinitely.)
     - In `hasPendingQueuedWork()` (used by test-only `runQueuedSteps()()`):
       return `messageBus.hasPending() || fPendingSystemUpdate`.
  2. `MockWidgetSystemHost` (`yguilib/source/yguilib/widgets/test_fixture.d`):
     - Add `size_t systemUpdateRequests = 0;`.
     - `override void requestSystemUpdate() { systemUpdateRequests++; }`
  3. `TestUiSystem` (`source/guidemo/hover_button.d`):
     - `override void requestSystemUpdate() {}`
  4. `StackUi` (`source/guidemo/pages/popupmenu_controller.d`):
     - `override void requestSystemUpdate() { inner.requestSystemUpdate(); }`

### 2. Switch `PressMark` & `HoverMark` to `requestSystemUpdate()`

In `yguilib/source/yguilib/widgets/internal/press_support.d`:
- Remove unused `import yguilib.events.app_event : AppEvent;` if no longer
  needed in `press_support.d`.
- In `PressMark.moveTo` (around L123) and `HoverMark.moveTo` (around L164):
  replace `host.sendAppEvent(AppEvent.makeNoRepeatUpdate());` with
  `host.requestSystemUpdate();`.
- Update doc comments in `press_support.d` and `state_look_system.d` to refer
  to `requestSystemUpdate()`.
- Note: leave `TextEditSystem.handleClipboardKey` (`text_edit_system.d:324`)
  unchanged in Phase 1 (only rename its `requestUpdateView` field assertions
  below).

### 3. Rename `SystemEventResult.requestUpdateView` -> `requestPipelinePass`

Use `.agents/skills/search-code/scripts/search_code.d -e 'requestUpdateView'`
to locate every reference (struct field, pipeline aggregation,
`uisystem_impl.d`, comments, and unit tests in `system.d`,
`system_pipeline.d`, `focus_system.d`, `input_system.d`, `text_edit_system.d`,
`uisystem_impl.d`):

- In `yguilib/source/yguilib/widgets/system.d`:
  ```d
  /// Result of handling an AppEvent in a WidgetSystem.
  struct SystemEventResult {
    bool consumed;
    /// Run the widget pipeline (`preLayout` -> `layout` -> `render`) in
    /// Phase 3 even when no widget has been marked dirty yet.
    bool requestPipelinePass;
  }
  ```
- Update all references in:
  - `yguilib/source/yguilib/widgets/internal/system_pipeline.d`
  - `yguilib/source/yguilib/internal/uisystem_impl.d`
  - `yguilib/source/yguilib/widgets/internal/focus_system.d`
  - `yguilib/source/yguilib/widgets/internal/input_system.d`
  - `yguilib/source/yguilib/widgets/internal/text_edit_system.d`
  - `yguilib/source/yguilib/widgets/system.d`

### 4. Update Existing Tests & Add New Regression Tests

1. Update `input_system.d` unit tests (`PressState.byMouse` around L2555 and
   `HoverState` around L2650) and `key_activation_system.d` (`PressState.byKey`
   around L510):
   - Assert `host.systemUpdateRequests` counts (resetting
     `host.systemUpdateRequests = 0` between checks) and assert
     `host.sentEvents.length == 0` (confirming no `AppEvent.Kind.update` is
     posted on hover or press!).
2. Add two new integration tests in `uisystem_impl.d`:
   - **Hover/press isolation:** Push a counting `Controller` and a
     `WidgetViewControllerBase` (e.g., `CheckboxWidgetViewController`), move
     pointer over and press a widget with `HoverState` + `PressState` +
     `StateLook`. Verify `StateLookSystem.isAnyAnimating()` becomes `true`
     (via `SystemPhase.update`) while both controllers observe `updateCalls ==
     0` and `viewCalls == 0`.
   - **`requestSystemUpdate()` idle/wake contract:** Verify
     `ui.getNextWaitTimeoutMs() == -1` when idle -> call
     `ui.requestSystemUpdate()` -> `ui.getNextWaitTimeoutMs() == 0` -> run
     `ui.runEventLoopStep()` -> a `SystemPhase.update` system runs once,
     controllers do not run `update()`, and `ui.getNextWaitTimeoutMs() == -1`
     again.

## Verification

1. Confirm zero remaining references to `requestUpdateView`:
   ```bash
   rdmd .agents/skills/search-code/scripts/search_code.d \
     --expect-none -w requestUpdateView
   ```
2. Run full verification:
   ```bash
   rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
   ```
All static checks and tests must pass.
