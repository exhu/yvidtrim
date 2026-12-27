# Plan: UiSystem Pipeline Simplification (Phase 1)

Implements **Phase 1** of
`documentation/uisystem-pipeline-simplification.md`: making the
`handleEvent` -> `update` / `onTimer` / `onFrame` -> `updateView` ->
`WidgetSystemPipeline` flow in `yguilib` explicit, symmetric, and easier to
follow without changing the public `VersionedModel` / `Controller`
architecture yet (Phases 2 and 3 remain future work).

## Goals

- Unify per-step loop state (`EventStepLists` + `EventBatchResult`) into a
  single explicit `LoopStep` struct.
- Make `Effects.update` symmetric across `handleEvent`, `onTimer`, and
  `onFrame` (all run in the **same** loop step before `updateView()` and
  render, removing `applyTimedEffects` deferral to the next step).
- Make `Effects.quit` stop remaining callbacks uniformly across `handleEvent`,
  `update`, `onTimer`, and `onFrame`.
- Stop mouse hover/press (`HoverMark`/`PressMark`) from broadcasting
  `AppEvent.Kind.update` to every active controller and composite view by
  introducing `WidgetSystemHost.requestSystemUpdate()`.
- Rename `SystemEventResult.requestUpdateView` to `requestPipelinePass` so
  its real meaning (run `preLayout`/`layout`/`render`) is unmistakable.
- Extract internal `EventLoop` (`yguilib.internal.event_loop`) from
  `UiSystemImpl` and move the ~3,600 lines of integration tests to
  `yguilib.internal.uisystem_test`.
- Mark `runQueuedSteps` (and its public wrapper `runQueuedEvents`) as
  test-only and compile them only under `version (unittest)`.

## Target Loop Flow

```
runEventLoopStep():
  0. waitForEventsIfIdle() + drainSdlEvents()
  1. drainEventsPhase(step)        // Bus -> Capture -> Controllers -> Bubble
       if (!step.keepRunning) return false
  2. flushUpdatesPhase(step)       // If broadcastUpdate or systemUpdate
       if (!step.keepRunning) return false
  3. runTimedPhase(step)           // Due timers (onTimer), frames (onFrame)
       if (!step.keepRunning) return false
  4. flushUpdatesPhase(step)       // O(1) no-op unless timed work requested it
       if (!step.keepRunning) return false
  5. presentPhase(step)            // dirtyViews.updateView -> syncTheme
                                   // -> pipeline.updateAndRender -> endFrame
```

## Phases & Status

- **01** ([uisystem-pipeline-phase1-01.md](uisystem-pipeline-phase1-01.md))
  — `LoopStep`, symmetric sync & uniform quit — **Done**
- **02** ([uisystem-pipeline-phase1-02.md](uisystem-pipeline-phase1-02.md))
  — system-only update wakeup & rename `requestUpdateView` — **Done**
- **03** ([uisystem-pipeline-phase1-03.md](uisystem-pipeline-phase1-03.md))
  — extract `EventLoop` & split `uisystem_test.d` — **Done**
- **04** ([uisystem-pipeline-phase1-04.md](uisystem-pipeline-phase1-04.md))
  — docs, `ARCHITECTURE.md`, `TODO.md` & verification — **Done**

## Verification Gate (Every Phase)

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```

## `TODO.md` Impact

`TODO.md` currently lists:
`- implement @documentation/uisystem-pipeline-simplification.md`

Phase 04 updates that entry to record Phase 1 done while keeping Phases 2 and
3 open.
