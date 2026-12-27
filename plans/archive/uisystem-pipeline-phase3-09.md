# Phase 09: Collapse `Controller` Contract & Retire `Effects` / `HandleResult`

## Goal

Now that zero production controllers rely on `Effects`, `HandleResult`,
`AppEvent.Kind.update`, `Controller.update()`, `Controller.updateView()`, or
`Controller.requestUpdate()`, collapse `Controller` to the minimal model-driven
interface and remove the legacy broadcast-update machinery from `EventLoop`
and `AppEvent`.

## Target `Controller` Interface (`yguilib/controller.d`)

```d
interface Controller {
  /// Returns true if this controller consumes `ev` (stopping propagation to
  /// older controllers and bubble widget systems).
  bool handleEvent(in AppEvent ev);

  /// Called in Phase 2 convergence when one or more `ModelStore` slots
  /// watched by this controller committed.
  void onModelsChanged();

  /// Called in Phase 2 for each due timer owned by this controller.
  void onTimer(TimerId id, float dt);

  /// Called in Phase 2 after due timers for a frame requested via
  /// `requestFrame(maxFps)`.
  void onFrame(in FrameTime time);

  void onPush();
  void onPop();
  void onWidgetReleased(Widget w);
}
```

`DefaultController`:
- `override bool handleEvent(in AppEvent ev) { return false; }`
- `override void onModelsChanged() {}`
- `override void onTimer(TimerId id, float dt) {}`
- `override void onFrame(in FrameTime time) {}`
- Retains `sendAppEvent(AppEvent)`, `requestQuit()` (forwards to
  `fUiSystem.requestQuit()`), `getUiSystem()`, `startTimer(...)`,
  `stopTimer(...)`, `requestFrame(...)`.
- Removes `requestUpdate()`, `sendQuit()`, `update()`, `updateView()`.

## Implementation Details

### 1. Update Static Checker Rule #13 (`check_style.d`)

- In `.agents/skills/check/scripts/check_style.d`:
  - Remove check #13 (`override HandleResult handleEvent must return
    super.handleEvent(ev)`): with `DefaultController.handleEvent` returning
    `false` (window redraw handled in `EventLoop.handleMainWindowEvent`,
    unconsumed `windowClose`/`appQuit` handled in
    `EventLoop.dispatchDiscreteEvent`), subclasses return `false` directly for
  - Update check_style's help output / self-tests if any reference check #13.

### 2. Retire `Effects`, `HandleResult`, & `AppEvent.Kind.update`

- `yguilib/source/yguilib/controller.d`:
  - Delete `struct Effects`, `alias HandleResult`, `Controller.HandleResult`,
    `Controller.update()`, `Controller.updateView()`,
    `DefaultController.requestUpdate()`, `DefaultController.sendQuit()`.
  - Switch signatures to `bool handleEvent(in AppEvent ev)`,
    `void onTimer(...)`, and `void onFrame(...)`.
  - Update `controller.d` unit tests.
- `yguilib/source/yguilib/events/app_event.d`:
  - Remove `Kind.update` and `makeNoRepeatUpdate()`.
  - Update `app_event.d` unit tests (use e.g. `Kind.windowRedraw` or
    `Kind.user` where `Kind.update` was used as an arbitrary non-input event).
- `yguilib/source/yguilib/events/internal/message_bus.d`,
  `yguilib/source/yguilib/events/keyboard.d`,
  `yguilib/source/yguilib/widgets/internal/text_edit_system.d`,
  `yguilib/source/yguilib/widgets/internal/input_system.d`,
  `yguilib/source/yguilib/widgets/internal/key_activation_system.d`:
  - Update unit tests that constructed `AppEvent(AppEvent.Kind.update)` to use
    another `AppEvent.Kind` (e.g. `Kind.windowRedraw` or `Kind.user`) and drop
    now-redundant `Kind.update` assertions.

### 3. Simplify `EventLoop` (`yguilib/internal/event_loop.d`) & `UiSystemImpl`

- In `yguilib/internal/event_loop.d`:
  - Remove `LoopStep.broadcastUpdate`, `LoopStep.dirtyViews`,
    `LoopStep.applyEffects`, `ControllerDirtyList`, and the `Kind.update`
    branch in `drainEventsPhase()`.
  - `LoopStep` reduces to: `systemUpdate`, `pipelinePass`, `frameRan`,
    `SmallBuffer!(ViewWatch, 16) dirtyViewCallbacks` (quit state lives in
    `EventLoop.fQuitRequested`!).
  - `dispatchToControllers`:
    ```d
    foreach_reverse (c; activeBuf[]) {
      if (c is null) {
        continue;
      }
      const bool consumed = c.handleEvent(event);
      if (fQuitRequested || consumed) {
        return true;
      }
    }
    ```
  - Unconsumed `windowClose` / `appQuit` in `dispatchDiscreteEvent`: call
    `requestQuit()`.
  - `flushUpdatesPhase`: runs `runModelConvergence(step)` (stops immediately
    if `fQuitRequested`), and runs `pipeline.runUpdatePhase(...)` ONLY when
    `runSystemUpdate` (`requestSystemUpdate()` from hover/press)!
  - `runTimedPhase` / `runRequestedFrames`: invoke `ctrl.onTimer(id, dt)` and
    `ctrl.onFrame(time)` directly, checking `if (fQuitRequested) return;`.
  - `runDirtyViews`: runs ONLY `step.dirtyViewCallbacks[]` (with
    `store.setInPresentViews(true)`).
- In `yguilib/internal/uisystem_impl.d`:
  - Remove unused `Effects` / `HandleResult` imports and update comments.

### 4. Update All `Controller` Subclasses Across the Tree

Mechanically update every remaining `override HandleResult handleEvent`,
`override Effects onTimer`, and `override Effects onFrame` (46 files total;
find exact list via `search-code`):

- `yguilib/source/yguilib/controls/`: `checkbox_view.d`, `combobox.d`,
  `file_dialog_controller.d`, `internal/common.d`, `message_box.d`,
  `popup_menu.d`, `resize_grip.d`, `scrollable_textbox.d`, `scrollbars.d`,
  `tabcontrol.d`, `text_input.d`, `virtlist.d`.
- `yguilib/source/yguilib/utils/`: `debugdraw.d`, `screenshot.d`, `uiscale.d`.
- `yguilib/examples/helloworld/controller.d`.
- `source/guidemo/`: `controller.d`, `hover_button.d`, all 18
  `pages/*_controller.d`.
- `source/yvidtrim/`: `controller.d`, `view.d` (test controllers),
  `uitree/tutorial.d` (test controller).
- `yguilib` test controllers: `commands/internal/command_key_system.d`,
  `internal/access_key_test.d`, `internal/controller_stack.d`,
  `internal/dir_reader.d`, `internal/file_dialog_test.d`,
  `internal/timer_service.d`, `internal/uisystem_test.d`.
  - In `uisystem_test.d`: remove obsolete tests that specifically tested
    `Effects.update` / `Effects.view` / `Controller.update()` / `updateView()`
    / `BadUpdateCtrl` assert; rewrite loop-semantics tests (same-step timer
    convergence, quit-stops-remaining-callbacks, order independence, hover no
    controller wake) in terms of `ModelStore` + `onModelsChanged()` +
    `watchWidgetView` + `ui.requestQuit()`.

### 5. Zero-Match Verification

```bash
rdmd .agents/skills/search-code/scripts/search_code.d --expect-none \
  -e '\b(Effects|HandleResult|requestUpdate|makeNoRepeatUpdate|updateView)\b' \
  -e 'Kind\.update'
```

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
