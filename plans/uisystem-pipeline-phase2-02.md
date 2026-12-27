# Phase 02: `UiSystem` Teardown, `removeController`, and Interface Wiring

Part of `plans/uisystem-pipeline-phase2.md`.
Depends on Phase 01 (`yguilib.model_store` and `VersionedModel` back-link).

## Objective

Wire `ModelStore` into `WidgetSystemHost`, `UiSystem`, `UiSystemImpl`,
`Controller`, `WidgetSystem`, `WidgetSystemPipeline`, and
`ControllerStackStorage`, add non-LIFO `removeController(Controller c)`, and
connect all automatic teardown hooks (`releaseWidget`, `popController` /
`removeController`, `unregisterWidgetSystem`, `mainEventLoop`).

## Changes

### 1. `yguilib/source/yguilib/controller.d`

- Add `void onModelsChanged();` to `interface Controller`:
  - Docstring: called in Phase 2 convergence when one or more `ModelStore`
    slots watched by this controller committed. May commit derived models
    (which trigger another convergence pass in the same step, bounded by
    `maxSyncPasses`).
- Add `override void onModelsChanged() {}` to `class DefaultController`.
- Update the two direct `Controller` test doubles in `yguilib`:
  - `TrackController` in `yguilib/source/yguilib/internal/controller_stack.d`
  - `DummyCtrl` in `yguilib/source/yguilib/internal/timer_service.d`

### 2. `yguilib/source/yguilib/widgets/system.d` & `system_pipeline.d`

- In `interface WidgetSystemHost` (`yguilib/source/yguilib/widgets/system.d`):
  - Import `ModelStore` from `yguilib.model_store`.
  - Add `ModelStore getModelStore();` — returns this host's `ModelStore`
    (allowed to be null only in minimal isolated test doubles; non-null in
    `UiSystemImpl` and `MockWidgetSystemHost`). Main-thread only.
- In `abstract class WidgetSystem` (`yguilib/source/yguilib/widgets/system.d`):
  - Add virtual method:
    ```d
    /// Phase 2: called when one or more `ModelStore` slots watched by this
    /// system committed. Return true to request a widget pipeline pass in
    /// Phase 3 even when no widget has been marked dirty yet.
    bool onModelsChanged(ref WidgetSystemContext ctx) {
      return false;
    }
    ```
- In `WidgetSystemPipeline`
  (`yguilib/source/yguilib/widgets/internal/system_pipeline.d`):
  - Add `bool runSystemModelsChanged(WidgetSystem system, Window window)`:
    - `assert(system !is null);`
    - If `!systems.contains(system)`: return `false` (handles a system
      unregistered mid-step).
    - Builds `WidgetSystemContext ctx = makeContext(window);` and returns
      `system.onModelsChanged(ctx);`.

### 3. Non-LIFO Removal in `ControllerStackStorage`

In `yguilib/source/yguilib/internal/controller_stack.d`:
- Add `bool remove(Controller c)`:
  - `assert(c !is null, "Controller must not be null");`
  - `assert(!inTransition, "Re-entrant ControllerStackStorage mutation");`
  - Locate `c` in `stack[]` by identity (`is`). If not present, return `false`.
  - Remove at that index (preserving the relative order of all other
    controllers).
  - Set `inTransition = true; scope (exit) inTransition = false;`
  - Call `c.onPop();`
  - Return `true`.
- Keep `pop()` delegating cleanly (or sharing the same pop logic) so existing
  LIFO behavior is unchanged.
- Add unit tests in `controller_stack.d` for `remove(c)`: removing bottom,
  middle, top, absent controller (returns `false`), preserving remaining order,
  and re-entrancy guard during `onPop()`.

### 4. `UiSystem` Interface & `UiSystemImpl` Teardown

- In `yguilib/source/yguilib/uisystem.d`:
  - Add `bool removeController(Controller c);` to `interface UiSystem`:
    - Removes `c` from the controller list regardless of position, cancelling
      its timers, frame requests, owned models, and `ModelStore`
      subscriptions, and invoking `c.onPop()`. Returns `false` if `c` is not
      currently in the list.
  - Update doc comment on `popController()` noting it removes the newest
    controller (equivalent to `removeController` on the top entry).
- In `yguilib/source/yguilib/internal/uisystem_impl.d`:
  - Add field `ModelStore fModelStore;` initialized first in `this(Window w)`
    (`fModelStore = new ModelStore();`), and add `assert(fModelStore !is null);`
    to `invariant`.
  - Implement `override ModelStore getModelStore() { return fModelStore; }`.
  - Implement `override bool removeController(Controller c)`:
    - `assert(c !is null, "Controller must not be null");`
    - If `!controllers.contains(c)`: return `false`.
    - `timerService.stopTimersForOwner(cast(Object) c);`
    - `controllers.remove(c);` (invokes `c.onPop()`)
    - `frameClock.cancel(cast(Object) c);`
    - `fModelStore.onControllerRemoved(c);`
    - Return `true`.
  - Update `override void popController()` to call `removeController(active)`
    when `active !is null`.
  - Add `package(yguilib) bool hasController(in Controller c) const` returning
    `controllers.contains(c)`.
  - Update `override void unregisterWidgetSystem(WidgetSystem system)`:
    call `fModelStore.onSystemUnregistered(system);` after
    `frameClock.cancel(system);`.
  - Update `override void releaseWidget(Widget w)`:
    call `fModelStore.onWidgetReleased(w);` right after
    `notifyReleaseListeners(w);` and before `w.release();` (so release
    listeners can still inspect parent/sibling models before `w`'s models are
    disposed).
  - Update `override void mainEventLoop()`:
    - Bind/unbind `fModelStore` main thread right alongside `messageBus`:
      ```d
      fModelStore.bindMainThread();
      scope (exit) fModelStore.unbindMainThread();
      ```
    - Declare `scope (exit) fModelStore.disposeAll();` **before** the
      `popController()` and `fMainWindow.destroy()` `scope (exit)` blocks so
      it runs **last** (after all controllers are popped and window is
      destroyed).

### 5. Update Test Doubles

Update all other classes implementing `WidgetSystemHost` or `UiSystem`:
- `MockWidgetSystemHost` in `yguilib/source/yguilib/widgets/test_fixture.d`:
  - Add `ModelStore modelStore;` initialized in `this()`, invariant check,
    `override ModelStore getModelStore() { return modelStore; }`.
- `TestUiSystem` in `source/guidemo/hover_button.d`:
  - Implement `override ModelStore getModelStore()` (backed by a lazy or
    ctor-created `ModelStore`) and `override bool removeController(Controller
    c)`.
- `StackUi` in `source/guidemo/pages/popupmenu_controller.d`:
  - Implement `override ModelStore getModelStore()` (forwarding to `inner`)
    and `override bool removeController(Controller c)` (removing `c` from
    `stack` if present, returning `bool`).

## Tests

Add unit/integration tests in `yguilib/source/yguilib/internal/uisystem_test.d`:
1. `removeController(c)` removes a middle or bottom controller without
   disturbing remaining order, calls `onPop()`, cancels its timers and frame
   requests, disposes its `controller`-owned models, and drops its
   `ModelStore` subscriptions; removing an absent controller returns `false`.
2. `popController()` disposes controller-owned models and drops subscriptions.
3. `releaseWidget(w)` (including nested children bottom-up) disposes
   widget-owned models on the released subtree and drops widget-owned view
   subscriptions while leaving unrelated models/subscriptions intact.
4. `unregisterWidgetSystem(s)` drops system subscriptions in `ModelStore`.
5. `WidgetSystemPipeline.runSystemModelsChanged` invokes `onModelsChanged` on
   a registered system and returns `false` without calling an unregistered
   system.

## Verification

Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
Confirm all static checks and all test suites pass.
