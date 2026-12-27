# Phase 01: `LoopStep`, Symmetric Pre/Post-Timed Sync & Uniform Quit

## Objective

Simplify the phased loop inside
`yguilib/source/yguilib/internal/uisystem_impl.d` so per-step state lives in
one `LoopStep` struct, `Effects.update` behaves identically in `handleEvent`,
`onTimer`, and `onFrame` (same-step execution before `updateView()` and
render), `Effects.quit` stops remaining callbacks uniformly, and
`runQueuedSteps()` shares the exact same step body as `runEventLoopStep()`.

## Scope & Files

- `yguilib/source/yguilib/internal/uisystem_impl.d`
- `yguilib/source/yguilib/uisystem.d` (`version (unittest)` on
  `runQueuedEvents`)
- `yguilib/source/yguilib/controller.d` (doc comments for `onTimer`/`onFrame`)

Read `codestyle.md` before editing: 2-space indent, max 80 chars/line,
section visibility labels (`public:`/`protected:`/`private:`, never inline
`private struct`), no default parameters, functions <= 50 lines.

## Detailed Steps

### 1. Replace `EventStepLists` and `EventBatchResult` with `LoopStep`

In `UiSystemImpl` (`private:` section of `uisystem_impl.d`):

```d
struct LoopStep {
  bool keepRunning = true;
  /// Phase 2: run Controller.update() on all active controllers and
  /// SystemPhase.update on widget systems.
  bool broadcastUpdate = false;
  /// Phase 2: run SystemPhase.update only (wired in Phase 02).
  bool systemUpdate = false;
  /// Phase 3: run widget pipeline even when rootWidget is not yet dirty.
  bool pipelinePass = false;
  /// True when FrameClock ran at least one onFrame callback in this step.
  bool frameRan = false;
  ControllerDirtyList dirtyViews;

  void applyEffects(Controller ctrl, in Effects eff) {
    assert(ctrl !is null);
    broadcastUpdate |= eff.update;
    if (eff.view) {
      dirtyViews.addUnique(ctrl);
    }
    if (eff.quit) {
      keepRunning = false;
    }
  }
}
```

Remove `struct EventStepLists`, `struct EventBatchResult`, and
`applyTimedEffects`.

### 2. Refactor `runEventLoopStep()` into Explicit Linear Phases

Split the loop body into five clear methods (each <= 50 lines):

1. `void drainEventsPhase(ref LoopStep step)`:
   - Same 256-event cap and early timer yield (`processed > 0 &&
     timerService.hasDueTimers(timerService.getNowNs())`).
   - `AppEvent.Kind.update`: `step.broadcastUpdate = true; continue;`
   - `AppEvent.Kind.widgetSystem`:
     ```d
     step.pipelinePass |= pipeline.runSystemEvent(
       event, fMainWindow
     ).requestUpdateView;
     ```
   - Other events: `dispatchDiscreteEvent(event, step)`. Stop immediately if
     `!step.keepRunning`.
   - Inside `dispatchDiscreteEvent(AppEvent event, ref LoopStep step)`:
     - `step.pipelinePass |= handleMainWindowEvent(event);`
     - `windowFocusLost` -> `leaveCapturedMode()`.
     - Capture pass:
       `step.pipelinePass |= captured.requestUpdateView;`
       if `captured.consumed`, return.
     - Controller pass (`dispatchToControllers(event, step)`):
       - Skip all controllers if raw input + `hasBlockingInputContext()`.
       - Iterate newest-to-oldest (`foreach_reverse`):
         - `const HandleResult res = c.handleEvent(event);`
         - `step.applyEffects(c, res.effects);`
         - If `!step.keepRunning || res.consume`, stop and return `true`
           (handled/stopped).
       - If stopped by quit or consume, return without running bubble pass.
     - Bubble pass:
       ```d
       step.pipelinePass |= pipeline.handleEvent(
         event, fMainWindow
       ).requestUpdateView;
       ```
     - Default quit on unconsumed `windowClose`/`appQuit`:
       `step.keepRunning = false;`

2. `void flushUpdatesPhase(ref LoopStep step)`:
   - Fast-path exit: `if (!step.broadcastUpdate && !step.systemUpdate) return;`
   - Capture and clear flags before running:
     ```d
     const bool runControllers = step.broadcastUpdate;
     step.broadcastUpdate = false;
     step.systemUpdate = false;
     ```
   - If `runControllers`:
     - Snapshot controllers, iterate newest-to-oldest (`foreach_reverse`):
       - `const Effects eff = c.update();`
       - `assert(!eff.update, "Controller.update() must not return " ~
         "Effects.update; call requestUpdate() instead");`
       - `step.applyEffects(c, eff);`
       - **Uniform quit stop:** `if (!step.keepRunning) return;`
   - Run `pipeline.runUpdatePhase(fMainWindow);`

3. `void runTimedPhase(ref LoopStep step)`:
   - Fire due timers at `const long nowNs = timerService.getNowNs();`:
     - Inside `timerService.fireDueTimers(nowNs, ...)`:
       - Guard re-entrancy/quit: `if (!step.keepRunning) return;`
       - Controller owner:
         `step.applyEffects(ctrl, ctrl.onTimer(entry.id, dt));`
         (Notice `Effects.withUpdate()` now sets `step.broadcastUpdate = true`
         for the **current** step instead of queuing `makeNoRepeatUpdate()`!)
       - WidgetSystem owner:
         `pipeline.runSystemTimer(sys, fMainWindow, entry.id, dt);`
   - If `!step.keepRunning`, return without running frames.
   - Call `runRequestedFrames(step)`:
     - Check `if (frameClock.nextWaitTimeoutMs(nowNs) < 0) return;`
     - `frameClock.setRefreshHz(getFrameRateHz());`
     - Inside `frameClock.runDueFrames(nowNs, ...)`:
       - Guard: `if (!step.keepRunning) return;`
       - Controller owner: `step.applyEffects(ctrl, ctrl.onFrame(time));`
       - WidgetSystem owner: `pipeline.runSystemFrame(sys, fMainWindow, time);`
     - Set `step.frameRan = ran;`

4. `void presentPhase(ref LoopStep step)`:
   - Call
     `const bool swapped = renderIfNeeded(step.dirtyViews, step.pipelinePass);`
   - If `step.frameRan`:
     ```d
     frameClock.endFrame(
       swapped && fMainWindow !is null &&
       fMainWindow.isVsyncOn() && fMainWindow.isShown()
     );
     ```
     (Keep null-safe check on `fMainWindow` for headless tests!)

5. `bool runStepBody()` (shared by `runEventLoopStep()` and `runQueuedSteps()`):
   ```d
   bool runStepBody() {
     LoopStep step;
     drainEventsPhase(step);
     if (!step.keepRunning) {
       return false;
     }
     flushUpdatesPhase(step);
     if (!step.keepRunning) {
       return false;
     }
     runTimedPhase(step);
     if (!step.keepRunning) {
       return false;
     }
     flushUpdatesPhase(step);
     if (!step.keepRunning) {
       return false;
     }
     presentPhase(step);
     return true;
   }
   ```
   - `runEventLoopStep()`:
     ```d
     bool runEventLoopStep() {
       waitForEventsIfIdle();
       drainSdlEvents();
       const bool keepRunning = runStepBody();
       if (keepRunning) {
         telemetrySampleHeap();
       }
       return keepRunning;
     }
     ```
   - `runQueuedSteps()` (**tests only; compiled only under
     `version (unittest)`**):
     - Move `runQueuedSteps` under `package(yguilib): version (unittest)` and
       document clearly that it is for tests only.
     - Move its public wrapper `runQueuedEvents(UiSystem ui)` in
       `yguilib/source/yguilib/uisystem.d` under `version (unittest)` as well
       (all callers across `yguilib`, `yvidtrim`, and `guidemo` are in
       `unittest` blocks).
     - **Important DUB linking note:** when `dub test` builds `yvidtrim` or
       `guidemo`, `yguilib` is linked as the `"library"` config built
       *without* `-unittest` (see comment in `yguilib/widgets/test_fixture.d`).
       A non-template `runQueuedSteps()` inside `version (unittest)` would
       fail to link in `yvidtrim_test` / `guidemo_test`. Make both
       `runQueuedEvents()(UiSystem ui)` and `runQueuedSteps()()` zero-arg
       function templates inside `version (unittest)` so they are instantiated
       in the test target's compilation unit (calling non-template
       `runStepBody()` and `hasPendingQueuedWork()` in `libyguilib.a`) and are
       never compiled into non-unittest (`debug`/`release`) builds. Call sites
       (`runQueuedEvents(ui)` and `ui.runQueuedSteps()`) keep identical syntax.
     ```d
     version (unittest) {
       /**
        * Test-only helper: handles queued events with up to two non-blocking
        * loop steps (without waiting for SDL events). Compiled only under
        * `version (unittest)`; used by `runQueuedEvents`.
        */
       void runQueuedSteps()() {
         // Step 0 always runs (handles queued events, syncTheme, dirty tree).
         // Step 1 drains follow-up events or updates queued during step 0.
         foreach (i; 0 .. 2) {
           if (i > 0 && !hasPendingQueuedWork()) {
             break;
           }
           if (!runStepBody()) {
             break;
           }
         }
       }
     }
     ```
     (Where `package(yguilib) bool hasPendingQueuedWork()` returns
     `messageBus.hasPending()`, and `package(yguilib) bool runStepBody()` is a
     normal method compiled in `libyguilib.a`.)

### 3. Update `Controller` Doc Comments (`yguilib/source/yguilib/controller.d`)

Update the docstrings of `Controller.onTimer` and `Controller.onFrame` to note
that returning `Effects.withUpdate()` broadcasts `update()` to all active
controllers in the **same** loop step (before Phase 3 `updateView()` and
rendering), just like `handleEvent()`.

### 4. Update & Add Unit Tests in `uisystem_impl.d`

1. Add concise `version (unittest)` helpers on `UiSystemImpl` (under
   `package(yguilib):`) so tests no longer reach into internal step structs:
   - `bool stepForTest()` -> `return runStepBody();`
   - `void presentForTest()` -> `LoopStep step; presentPhase(step);`
   - Update `dispatchForTest(AppEvent ev)` to run
     `LoopStep step; dispatchDiscreteEvent(ev, step);`.
   - Replace the ~6 inline test blocks in `uisystem_impl.d` that manually
     instantiate `UiSystemImpl.EventStepLists` and call `drainMessageBus` /
     `runPhase2Updates` / `runPhase3Render` with `ui.stepForTest()`,
     `ui.presentForTest()`, or `ui.dispatchForTest(...)`.
2. Update the existing `TimerEffectsCtrl` unittest (around line 4125):
   - Step 1 (`fakeNowNs += 10ms`): `onTimer` returns `Effects.withUpdate() |
     Effects.withView()` -> assert `tc.step == 1`, `tc.updateCalls == 1`,
     `other.updateCalls == 1`, `tc.viewCalls == 1`, `other.viewCalls == 0`
     (all in Step 1!).
   - Step 2 (`fakeNowNs += 10ms`): `onTimer` returns `Effects.withQuit()` ->
     assert `!ui.runEventLoopStep()`, `tc.step == 2`.
3. Add new unit tests covering:
   - `onTimer` returning `Effects.withUpdate()` when a second controller
     returns `Effects.withView()` from `update()`: both controllers update and
     render in a **single** step with **one** `render` call.
   - `onFrame` returning `Effects.withUpdate()` running `Controller.update()`
     and downstream `updateView()` in the **same** step.
   - `Effects.withQuit()` returned from `Controller.update()` immediately stops
     older controllers, skips `pipeline.runUpdatePhase()`, skips due timers
     and frames, and skips `updateView()`.
   - `Effects.withQuit()` returned from `onTimer()` stops remaining due timers
     and skips due `onFrame()` callbacks and `updateView()`.
   - `Effects.withQuit()` returned from `onFrame()` stops remaining due
     `onFrame()` callbacks and skips `updateView()`.

## Verification

Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
All static checks (line length <= 80, codestyle, null safety, boundaries,
assets), C tests, and D tests (`yguilib`, `yvidtrim`, `guidemo`, `helloworld`)
must pass with 0 failures.
