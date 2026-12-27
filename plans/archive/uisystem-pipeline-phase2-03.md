# Phase 03: `EventLoop` Bounded Convergence & Phase 3 Write Guard

Part of `plans/uisystem-pipeline-phase2.md`.
Depends on Phase 02 (`UiSystemImpl` owns `ModelStore`, `Controller` and
`WidgetSystem` have `onModelsChanged`).

## Objective

Wire `ModelStore` into `EventLoop` so committed models drive bounded Phase 2
convergence (`maxSyncPasses = 4` with debug cycle detection), selective
controller/system/view wakeups, same-step convergence after timed work,
zero-CPU idle sleep awareness, and a debug guard preventing `ModelStore`
commits during Phase 3 view updates.

## Changes

### 1. `yguilib/source/yguilib/internal/event_loop.d`

#### `LoopStep` Updates
- Add `SmallBuffer!(ViewWatch, 16) dirtyViewCallbacks;` to `LoopStep` (imported
  from `yguilib.model_store : ModelStore, ViewWatch`).

#### Idle Sleep & Pending Work Awareness
- In `EventLoop.getNextWaitTimeoutMs()`:
  - Return `0` immediately if `fPendingSystemUpdate ||
    fHost.getModelStore().hasDirtySlots()`.
- In `EventLoop.waitForEventsIfIdle()`:
  - Return immediately (do not block in SDL wait) if `fPendingSystemUpdate ||
    fHost.getModelStore().hasDirtySlots()`.
- In `UiSystemImpl.hasPendingQueuedWork()` (`uisystem_impl.d`):
  - Return `messageBus.hasPending() || fLoop.hasPendingSystemUpdate() ||
    fModelStore.hasDirtySlots()`.

#### Bounded Phase 2 Convergence in `flushUpdatesPhase(ref LoopStep step)`
Update `flushUpdatesPhase(ref LoopStep step)` so both legacy updates and
`ModelStore` updates run cleanly and symmetrically (both before and after
`runTimedPhase(step)`):

1. Consume `fPendingSystemUpdate`:
   ```d
   if (fPendingSystemUpdate) {
     step.systemUpdate = true;
     fPendingSystemUpdate = false;
   }
   ```
2. Early O(1) exit when nothing needs updating:
   ```d
   ModelStore store = fHost.getModelStore();
   if (!step.broadcastUpdate && !step.systemUpdate && !store.hasDirtySlots()) {
     return;
   }
   ```
3. Legacy broadcast controller update (if `step.broadcastUpdate`):
   - Clear `step.broadcastUpdate = false;` and run `c.update()` on active
     controllers newest-to-oldest (preserving existing `assert(!eff.update)`
     and uniform quit check `if (!step.keepRunning) return;`).
   - Note: legacy `c.update()` (e.g., `MainView.syncModels()`) may commit
     `ModelStore`-registered models, which will immediately be caught in step
     4 below in the same pass!
4. Bounded `ModelStore` convergence (`runModelConvergence(step)`):
   - Add private helper `void runModelConvergence(ref LoopStep step)`:
     ```d
     enum size_t maxSyncPasses = 4;
     ModelStore store = fHost.getModelStore();
     if (!store.hasDirtySlots()) {
       return;
     }
     SmallBuffer!(WidgetSystem, 8) dirtySystems;
     SmallBuffer!(uint, 32) dirtySlots;
     SmallBuffer!(Controller, 16) subscribedCtrls;
     SmallBuffer!(Controller, 16) activeBuf;

     foreach (_; 0 .. maxSyncPasses) {
       if (!store.hasDirtySlots()) {
         break;
       }
       store.takeDirtySlots(dirtySlots);
       subscribedCtrls.clear();
       store.collectDirtyObservers(
         dirtySlots[],
         subscribedCtrls,
         step.dirtyViewCallbacks,
         dirtySystems
       );
       if (!subscribedCtrls.empty) {
         fHost.snapshotControllers(activeBuf);
         foreach_reverse (c; activeBuf[]) {
           if (c !is null && subscribedCtrls.contains(c)) {
             c.onModelsChanged();
           }
         }
       }
     }
     debug {
       assert(
         !store.hasDirtySlots(),
         "Cyclic model update detected after 4 passes: " ~
           store.describeDirtySlots()
       );
     }
     Window win = fHost.getMainWindow();
     auto pipeline = fHost.getSystemPipeline();
     foreach (sys; dirtySystems[]) {
       if (sys !is null) {
         step.pipelinePass |= pipeline.runSystemModelsChanged(sys, win);
       }
     }
     ```
   - Double-check: if a `WidgetSystem.onModelsChanged` ever commits a model,
     wait — systems shouldn't form cycles; if none commit, `hasDirtySlots()`
     stays false. Running `dirtySystems` right after convergence ensures that
     `PressActionSystem` / `SwitcherSystem` / `TextEditSystem` reflect updated
     models before `runTimedPhase` (step 2) and before `presentPhase` (step 4).
5. Legacy `SystemPhase.update` (if `runControllers || runSystemUpdate`):
   - Clear `step.systemUpdate = false;` and run
     `fHost.getSystemPipeline().runUpdatePhase(fHost.getMainWindow())`.

#### Phase 3 Presentation & Shared-Model Write Guard
Update `renderIfNeeded` (keep helper functions `<= 50` lines per
`codestyle.md`):
- Extract `void runDirtyViews(ref const LoopStep step)` (or pass both
  `dirtyViews` and `dirtyViewCallbacks`):
  ```d
  ModelStore store = fHost.getModelStore();
  store.setInPresentViews(true);
  scope (exit) store.setInPresentViews(false);

  if (!step.dirtyViews.empty) {
    SmallBuffer!(Controller, 16) activeBuf;
    fHost.snapshotControllers(activeBuf);
    foreach (c; activeBuf[]) {
      if (c !is null && step.dirtyViews.contains(c)) {
        c.updateView();
      }
    }
  }
  foreach (ref watch; step.dirtyViewCallbacks[]) {
    if (isViewWatchAlive(watch)) {
      watch.callback();
    }
  }
  ```
- Implement `bool isViewWatchAlive(in ViewWatch watch) const`:
  - If `watch.owner is null`: return `true` (`system`-owned view callback).
  - If `auto w = cast(const Widget) watch.owner`: return `!w.getReleased()`.
  - If `auto c = cast(const Controller) watch.owner`: return
    `fHost.hasController(c)`.
  - Return `true`.
- Keep `syncTheme()` right after `runDirtyViews` for now (Phase 04 removes
  `syncTheme()` when migrating `ThemeModel` to `watchSystemView`).
- Keep `pipeline.updateAndRender(win)` / `pipeline.checkMissedUpdates(win)`
  and `endFrameClock` behavior unchanged.

#### Startup Helper `flushInitialModels()`
- Add `void flushInitialModels()` on `EventLoop` (used by Phase 04 in
  `mainEventLoop()` before `fMainWindow.create()`):
  - Runs `LoopStep step; flushUpdatesPhase(step); runDirtyViews(step);` when
    `fHost.getModelStore().hasDirtySlots()`.

### 2. Integration Tests (`yguilib/source/yguilib/internal/uisystem_test.d`)

Add headless integration tests covering every new invariant:
1. **Selective controller wakeup**: Push 3 controllers (`A`, `B`, `C`),
   register 2 models (`m1`, `m2`). `A` watches `m1`, `B` watches `m2`, `C`
   watches neither. Commit `m1` -> `stepForTest()` calls ONLY
   `A.onModelsChanged()`, never `B` or `C`, and does not call `update()`.
2. **Multi-pass convergence in a single step**: `A` watches `m1` and commits
   `m2`; `B` watches `m2` and commits `m3`; view watches `m3`. Commit `m1` ->
   one `stepForTest()` converges `m1 -> m2 -> m3` and invokes the view
   callback once in the same step.
3. **Cycle detection**: `A` watches `m1` and commits `m2`; `B` watches `m2`
   and commits `m1`. Commit `m1` -> `stepForTest()` throws `AssertError`
   mentioning `"Cyclic model update"`.
4. **Same-step convergence after `onTimer` and `onFrame`**: Timer/frame
   callback commits a `ModelStore` model -> subscribed controller
   `onModelsChanged()`, subscribed `WidgetSystem.onModelsChanged()`, and
   subscribed `ViewWatch` all run in the **same** `stepForTest()`.
5. **Phase 3 write guard**: A `Controller.updateView()` or `ViewWatch`
   callback that commits a `ModelStore`-registered model throws `AssertError`
   in debug builds.
6. **View callback deduplication & stale-owner skip**:
   - View watching both `m1` and `m2` with the same callback runs once when
     both commit in one step.
   - If a `ViewWatch`'s `Widget` owner is released (or `Controller` owner is
     removed) before Phase 3, its callback is skipped.
7. **Idle sleep timeout**: `ui.getNextWaitTimeoutMs()` returns `-1` when
   clean, `0` after committing a registered model, and `-1` again after
   `stepForTest()`.
8. **Subscribed `WidgetSystem.onModelsChanged`**: System watches a slot and
   returns `true` -> `onModelsChanged` fires only when that slot commits, and
   `pipelinePass` triggers `updateAndRender` (verified with a counting system
   on a clean tree, or headless verify).

## Verification

Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
Confirm all static checks and all test suites pass.
