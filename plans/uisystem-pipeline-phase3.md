# Plan: UiSystem Pipeline & Model-Driven Architecture — Phase 3 (Tier 3)

Implements **Phase 3 (Tier 3)** of
`documentation/uisystem-pipeline-simplification.md`, building on completed
Phase 1 (`LoopStep`, symmetric `flushUpdatesPhase`, `EventLoop`) and Phase 2
(`ModelStore`, `ModelHandle!T`/`ModelReader!T`, `removeController`, selective
`onModelsChanged` wakeups).

## Design Decisions

1. **Retire `ModelTracker!T` completely**: migrate composite builders,
   `SwitcherComponent`, `TextEditComponent`, `PressAction`, `guidemo`,
   `yvidtrim`, and `helloworld` to `ModelHandle!T` (writers) and
   `ModelReader!T` (read-only observers), then remove `ModelTracker!T` from
   `yguilib.model`.
2. **Auto-register unregistered models on builders**: when an unregistered
   `VersionedModel` is passed to a composite builder (or `WidgetBuilder`),
   auto-register it via `ModelStore.ensureRegisteredForWidget(owner, model)`
   as widget-owned; already-registered models keep their existing owner scope.
3. **Include `InputStateModel` and `WindowMetricsModel`**: expose both as
   system-owned `VersionedModel`s in `ModelStore` (`UiSystem.getInputState()`
   and `UiSystem.getWindowMetrics()`) so `InputModesPage` (Page 16),
   `MainController`/`MainView`, and `ResizeGrip` observe input mode/contexts
   and window size/scale/fullscreen reactively without polling or redraw
   forwarding.
4. **Full `Controller` contract collapse**: retire `Effects`, `HandleResult`,
   `AppEvent.Kind.update`, `makeNoRepeatUpdate()`, `Controller.update()`,
   `Controller.updateView()`, and `Controller.requestUpdate()`; simplify
   `Controller` to `bool handleEvent(in AppEvent ev)`, `void onModelsChanged()`,
   `void onTimer(TimerId id, float dt)`, and `void onFrame(in FrameTime time)`,
   plus `UiSystem.requestQuit()`.

## Phases & Status

- **Phase 01** (`pending`) —
  [uisystem-pipeline-phase3-01.md](uisystem-pipeline-phase3-01.md):
  Core `UiSystem` primitives (`requestQuit`, `InputStateModel`,
  `WindowMetricsModel`, `ensureRegisteredForWidget`, `check_null_safety.d`).
- **Phase 02** (`pending`) —
  [uisystem-pipeline-phase3-02.md](uisystem-pipeline-phase3-02.md):
  Composite controls part 1 (`Checkbox`, `ComboBox`, `TabControl`,
  `TabbedPanel`).
- **Phase 03** (`pending`) —
  [uisystem-pipeline-phase3-03.md](uisystem-pipeline-phase3-03.md):
  Composite controls part 2 (`Scrollbar`, `ScrollableTextBox`, `VirtList`,
  `FileDialog`, `TextInput`, `ResizeGrip`) & `WidgetViewControllerBase`.
- **Phase 04** (`pending`) —
  [uisystem-pipeline-phase3-04.md](uisystem-pipeline-phase3-04.md):
  `yguilib` utils (`DebugDrawController`, `UiScaleController`), `helloworld`,
  and `guidemo` shell (`DemoView`, `DemoController`, `HoverButtonController`).
- **Phase 05** (`pending`) —
  [uisystem-pipeline-phase3-05.md](uisystem-pipeline-phase3-05.md):
  `guidemo` pages 1-9 migration to `ModelHandle` / `ModelReader` & `ModelStore`.
- **Phase 06** (`pending`) —
  [uisystem-pipeline-phase3-06.md](uisystem-pipeline-phase3-06.md):
  `guidemo` pages 10-18 migration (incl. `InputModesPage` on `InputStateModel`)
  and `guidemo` cleanup.
- **Phase 07** (`pending`) —
  [uisystem-pipeline-phase3-07.md](uisystem-pipeline-phase3-07.md):
  `yvidtrim` migration (`app.d`, `controller.d`, `view.d`, `uitree/*`,
  `WindowMetricsModel`).
- **Phase 08** (`pending`) —
  [uisystem-pipeline-phase3-08.md](uisystem-pipeline-phase3-08.md):
  Retire `ModelTracker!T` completely (`SwitcherComponent`, `TextEditComponent`,
  `PressAction`, builders, `yguilib.model`).
- **Phase 09** (`pending`) —
  [uisystem-pipeline-phase3-09.md](uisystem-pipeline-phase3-09.md):
  Collapse `Controller` contract & retire `Effects`, `HandleResult`,
  `AppEvent.Kind.update`, and `check_style.d` rule 13.
- **Phase 10** (`pending`) —
  [uisystem-pipeline-phase3-10.md](uisystem-pipeline-phase3-10.md):
  Docs (`ARCHITECTURE.md`, `AGENTS.md`, `codestyle.md`, report), skills,
  `TODO.md` cleanup, and final verification.

## Target Pipeline After Phase 10

```
EventLoop.runStep():
  0. waitForEventsIfIdle() + drainSdlEvents()
  1. drainEventsPhase(step)         // Bus -> Capture -> Controllers -> Bubble
       bool handleEvent(in AppEvent ev); unconsumed close/quit -> requestQuit
  2. flushUpdatesPhase(step)        // ModelStore convergence (<= 4 passes) +
       onModelsChanged()            // StateLookSystem on requestSystemUpdate
  3. runTimedPhase(step)            // TimerService.onTimer, FrameClock.onFrame
  4. flushUpdatesPhase(step)        // O(1) no-op unless timed work committed
  5. presentPhase(step)             // ModelStore dirty view callbacks ->
                                    // pipeline.updateAndRender -> endFrame
```

## Verification Rule

Every phase must leave the tree compiling and passing:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
