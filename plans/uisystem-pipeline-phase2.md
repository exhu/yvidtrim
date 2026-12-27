# Plan: `UiSystem` Pipeline Phase 2 (`ModelStore` & Selective Wakeups)

Implements **Phase 2 (Part 2 / Tier 2)** of
`documentation/uisystem-pipeline-simplification.md` on top of the completed
Phase 1 (`EventLoop`, `LoopStep`, symmetric `flushUpdatesPhase`,
`requestSystemUpdate`, `requestPipelinePass`).

## Goal

Introduce a `UiSystem`-owned `ModelStore` runtime instance registry that:
- Tracks live `VersionedModel` instances with generational `ModelSlotId`s and
  explicit lifetime owners (`system`, `app`, `controller`, `widget`).
- Separates compile-time write access (`ModelHandle!T`) from read-only
  observation (`ModelReader!T`) with use-after-dispose detection in debug
  builds.
- Automatically marks registered slots dirty on `VersionedModel.commit()`
  (remaining a zero-cost no-op for unregistered models in isolated unit tests).
- Automatically disposes owned models and drops subscriptions on
  `releaseWidget(w)`, `popController()` / non-LIFO `removeController(c)`,
  `unregisterWidgetSystem(s)`, and `mainEventLoop()` teardown.
- Drives bounded Phase 2 model convergence (`maxSyncPasses = 4`, cycle assert
  in debug), enforces a debug guard against committing `ModelStore` models
  during Phase 3 view updates, and delivers selective wakeups to subscribed
  controllers, views, and `WidgetSystem`s with zero hot-path GC allocations.
- Migrates `UiSystem`-owned models (`ThemeModel`, `UiSettingsModel`,
  `CommandStateModel`, `CommandBindingsModel`) and built-in model-watching
  systems (`PressActionSystem`, `SwitcherSystem`, `TextEditSystem`) to
  `ModelStore`, removing `EventLoop.syncTheme()` special-casing, fixing
  `CommandStateModel` wakeups, and dropping `SystemPhase.update` from
  `SwitcherSystem` and `TextEditSystem` so hover wakes only `StateLookSystem`.

## Non-Goals (Deferred to Phase 3)

- Migrating the 10 standard composite controls (`registerStandardControls`),
  `WidgetViewControllerBase`, or `TabbedPanel.fUi`.
- Migrating app/page models (`MainModel`, `OptionsModel`, `DemoModel`,
  `guidemo` page models) to `ModelHandle!T` / `ModelReader!T` or removing
  `syncModels()` / `requestUpdate()`.
- Retiring `Effects`, `HandleResult`, `AppEvent.Kind.update`,
  `Controller.update()`, or `Controller.updateView()`.

Legacy `ModelTracker!T` and `Controller.update()` / `Effects` stay fully
functional throughout Phase 2.

## Architecture Sketch

```
VersionedModel.commit()
  └─► (if fStore !is null) fStore.markDirty(fSlot.index)
        debug: assertMainThread(); assert(!fInPresentViews)

EventLoop.runStepBody():
  1. drainEventsPhase(step)         // Bus -> Capture -> Controllers -> Bubble
  2. flushUpdatesPhase(step)        // Legacy Controller.update()
                                    // + ModelStore convergence (<= 4 passes)
                                    //   -> subscribed ctrl.onModelsChanged()
                                    //   -> collect dirty ViewWatch + Systems
                                    // + dirty sys.onModelsChanged(ctx)
                                    // + SystemPhase.update (StateLookSystem)
  3. runTimedPhase(step)            // TimerService.onTimer, FrameClock.onFrame
  4. flushUpdatesPhase(step)        // Same-step sync for timed mutations
  5. presentPhase(step)             // setInPresentViews(true):
                                    //   legacy dirtyViews.updateView()
                                    //   + dirty ViewWatch (incl. Theme)
                                    // setInPresentViews(false):
                                    //   pipeline.updateAndRender() + endFrame
```

## Sub-Phases & Status

Each sub-phase is self-contained, fits a single fresh subagent context, and
must pass `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`.

- **01** (`plans/uisystem-pipeline-phase2-01.md`) — `pending`:
  `yguilib.model_store` (`ModelStore`, `ModelSlotId`, `ModelHandle!T`,
  `ModelReader!T`) + `VersionedModel` back-link.
- **02** (`plans/uisystem-pipeline-phase2-02.md`) — `pending`:
  `Controller.onModelsChanged`, `WidgetSystem.onModelsChanged`,
  `WidgetSystemHost.getModelStore`, `removeController`, and `UiSystemImpl`
  teardown wiring.
- **03** (`plans/uisystem-pipeline-phase2-03.md`) — `pending`:
  `EventLoop` bounded convergence, Phase 3 write guard, idle wakeups, and
  integration tests.
- **04** (`plans/uisystem-pipeline-phase2-04.md`) — `pending`:
  Migrate system models (`Theme`, `UiSettings`, `CommandState`,
  `CommandBindings`), remove `syncTheme()`, and migrate `PressActionSystem`.
- **05** (`plans/uisystem-pipeline-phase2-05.md`) — `pending`:
  Migrate `SwitcherSystem` & `TextEditSystem` (drop `SystemPhase.update`),
  register their models, update docs & `TODO.md`.

## Proposed `TODO.md` Update

Upon completing Phase 05, update the first item in `TODO.md` from:
```
- implement phases 2-3 of @documentation/uisystem-pipeline-simplification.md
  (phase 1 done)
```
to:
```
- implement phase 3 of @documentation/uisystem-pipeline-simplification.md
  (phases 1-2 done)
```

## Verification

After every sub-phase:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
And in Phase 05, also verify `ARCHITECTURE.md` remains under 300 lines:
```bash
rdmd .agents/skills/check/scripts/check_line_length.d \
  -f --max-lines 299 ARCHITECTURE.md
```
