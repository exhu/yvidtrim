# Phase 03: Extract `EventLoop` & Split `uisystem_test.d`

## Objective

1. Extract the phased event-loop execution engine from `UiSystemImpl` into a
   focused internal module `yguilib/source/yguilib/internal/event_loop.d`
   (`EventLoop`), leaving `UiSystemImpl` strictly focused on service ownership,
   input modes/capture, platform/window facade, and widget teardown.
2. Move the ~3,600 lines of integration `unittest` blocks out of
   `yguilib/source/yguilib/internal/uisystem_impl.d` into
   `yguilib/source/yguilib/internal/uisystem_test.d` and register it in
   `yguilib/dub.json`'s `"library"` `excludedSourceFiles` (matching
   `access_key_test.d` and `theme_test.d`).

## Scope & Files

- New: `yguilib/source/yguilib/internal/event_loop.d`
- New: `yguilib/source/yguilib/internal/uisystem_test.d`
- Modified: `yguilib/source/yguilib/internal/uisystem_impl.d`
- Modified: `yguilib/dub.json`

Read `codestyle.md` and `.agents/skills/check/SKILL.md` before editing:
- Files in `internal/` MUST NOT declare `public:` sections (use
  `package(yguilib):` or `private:`).
- Every file must respect 80-char lines, 2-space indent, functions <= 50 lines,
  no default parameters, scoped heavy `std.*` imports, and non-null assertions
  + invariants on reference fields.
- Never define `version (unittest) void main()`.

## Detailed Steps

### 1. Create `yguilib/source/yguilib/internal/event_loop.d`

Declare `module yguilib.internal.event_loop;` with `package(yguilib):`.

Design `EventLoop` as a `final class` (or `struct` owned by value in
`UiSystemImpl`) holding a back-reference to `UiSystemImpl` (or to the loop
collaborators via `UiSystemImpl` — passing `UiSystemImpl fHost` keeps the
constructor to 1 parameter, obeying `codestyle.md`'s <= 3 ctor params rule!):

```d
final class EventLoop {
  @disable this();

  this(UiSystemImpl host) {
    assert(host !is null, "host must not be null");
    fHost = host;
  }

  invariant {
    assert(fHost !is null);
  }

  /// Marks that `SystemPhase.update` should run without waking controllers.
  void requestSystemUpdate() {
    fPendingSystemUpdate = true;
  }

  /// True when a system-only update is pending.
  bool hasPendingSystemUpdate() const nothrow @safe @nogc {
    return fPendingSystemUpdate;
  }

  /// Runs one complete iteration: wait if idle, poll SDL, execute step body,
  /// sample heap telemetry. Returns false when quit was requested.
  bool runStep();

  /// Executes one step without waiting for SDL events or sampling telemetry.
  /// Returns false when quit was requested.
  bool runStepWithoutWait();

  /// Test-only: runs up to 2 non-blocking steps (used by `runQueuedEvents`).
  /// Compiled only under `version (unittest)` as a template so downstream app
  /// tests (`yvidtrim_test`, `guidemo_test`) link cleanly against `libyguilib`.
  version (unittest) void runQueuedSteps()();

  /// Dispatches one discrete event (used by `dispatchForTest`).
  void dispatchDiscreteEventForTest(AppEvent event);

  /// Runs Phase 3 presentation only (used by `presentForTest`).
  void presentOnly();

  /// Syncs `ThemeModel` changes into the clear color, systems, and root tree.
  void syncTheme();

  /// Milliseconds until the next due timer, frame, or pending system update;
  /// -1 when completely idle.
  int getNextWaitTimeoutMs() const;
```

Move all loop implementation methods from `UiSystemImpl` into `EventLoop`:
- `struct LoopStep`
- `waitForEventsIfIdle()`, `drainSdlEvents()`, `enqueueSdlEvent()`
- `drainEventsPhase()`, `dispatchDiscreteEvent()`, `dispatchToControllers()`,
  `handleMainWindowEvent()`, `isMainWindowEvent()`
- `flushUpdatesPhase()`
- `runTimedPhase()`, `runRequestedFrames()`, `getFrameRateHz()`
- `presentPhase()`, `renderIfNeeded()`, `syncTheme()`

Keep `fTouchPinch` inside `EventLoop` (it is only used by `enqueueSdlEvent()`).

Expose minimal `package(yguilib)` accessors on `UiSystemImpl` for `EventLoop`
(e.g., `fMainWindow`, `messageBus`, `timerService`, `frameClock`, `pipeline`,
`controllers`, `fThemeTracker`, `applyClearColor()`, `hasPendingSystemUpdate`
delegation, etc. — or `package(yguilib)` helper methods so `UiSystemImpl`'s
fields stay cleanly encapsulated).

### 2. Slim Down `UiSystemImpl` (`uisystem_impl.d`)

- Instantiate `fLoop = new EventLoop(this);` in `UiSystemImpl.this(Window w)`
  and assert `fLoop !is null` in `invariant`.
- Delegate:
  - `requestSystemUpdate()` -> `fLoop.requestSystemUpdate()`
  - `getNextWaitTimeoutMs()` -> `fLoop.getNextWaitTimeoutMs()`
  - `version (unittest) void runQueuedSteps()()` -> `fLoop.runQueuedSteps()`
    (test-only, compiled only under `version (unittest)`)
  - `mainEventLoop()` -> calls `fLoop.syncTheme()`, `pipeline.updateAndRender`,
    `while (fLoop.runStep()) {}`
  - `version (unittest)` helpers on `UiSystemImpl` (under `package(yguilib):`):
    - `bool runEventLoopStep()` -> `return fLoop.runStep();`
    - `bool stepForTest()` -> `return fLoop.runStepWithoutWait();`
    - `void presentForTest()` -> `fLoop.presentOnly();`
    - `void dispatchForTest(AppEvent ev)` ->
      `fLoop.dispatchDiscreteEventForTest(ev);`
    - `InputSystem getInputSystemForTest()` -> `return inputSystem;`
    - `AppEvent[] takeQueuedForTest()` (unchanged)

After extraction, `uisystem_impl.d` should contain only `UiSystemImpl`
implementation (~550-750 lines) with zero giant integration `unittest` blocks.

### 3. Move Integration Tests to `internal/uisystem_test.d`

- Create `yguilib/source/yguilib/internal/uisystem_test.d`:
  ```d
  /**
   * Integration tests for `UiSystemImpl` and `EventLoop`: event dispatch,
   * timers, frames, focus, capture, modal controls, and update checker.
   */
  module yguilib.internal.uisystem_test;

  version (unittest):

  package(yguilib):
  ```
- Move all `unittest` blocks from the bottom of `uisystem_impl.d` into
  `uisystem_test.d`.
- Replace any direct references to private `UiSystemImpl` fields in those tests:
  - `ui.pipeline` -> `ui.getSystemPipeline()`
  - `ui.inputSystem` -> `ui.getInputSystemForTest()`
  - `ui.nextAppEvent()` -> `ui.takeQueuedForTest()` (or keep `nextAppEvent()`
    as `package(yguilib)` if used directly by a test)
- Keep all GL tests adhering to the `scope(exit)` unwinding rule in `AGENTS.md`
  (`while (r.inTarget()) r.endTarget();` after `destroy()`).

### 4. Register `uisystem_test.d` in `yguilib/dub.json`

In `yguilib/dub.json`, add `"source/yguilib/internal/uisystem_test.d"` to
`excludedSourceFiles` of the `"library"` configuration (in alphabetical order
right after `"source/yguilib/internal/theme_test.d"`).

The `"unittest"` configuration automatically compiles and executes it because
it sits under `yguilib/source/`.

## Verification

1. Run full static checks, C tests, and D builds/tests:
   ```bash
   rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
   ```
2. Confirm `uisystem_impl.d`, `event_loop.d`, and `uisystem_test.d` pass
   `check_style.d` and `check_line_length.d` with 0 errors and that `yguilib`
   `library` and `unittest` configurations both build cleanly.
