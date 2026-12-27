# Phase 01: Core `UiSystem` Primitives & `ModelStore` Helpers

## Goal

Add the core `yguilib` primitives required by Phase 3 migrations without
breaking existing `Controller` signatures yet:

1. `UiSystem.requestQuit()` (immediate stop in `EventLoop`).
2. `InputStateModel` (system-owned `VersionedModel` tracking `InputMode`,
   active `InputContext` stack, capture, and focus state).
3. `WindowMetricsModel` (system-owned `VersionedModel` tracking window size,
   pixel/display/units scaling, and fullscreen state).
4. `ModelStore.ensureRegisteredForWidget(...)` helper and `check_null_safety.d`
   recognition of `ModelHandle`, `ModelReader`, and `ModelSlotId`.
5. Remove the leftover `AppEvent.makeNoRepeatUpdate()` call in
   `TextEditSystem.handleClipboardKey`.

## Files to Modify

- `yguilib/source/yguilib/uisystem.d`
- `yguilib/source/yguilib/commands/context.d`
- `yguilib/source/yguilib/window.d`
- `yguilib/source/yguilib/model_store.d`
- `yguilib/source/yguilib/internal/uisystem_impl.d`
- `yguilib/source/yguilib/internal/event_loop.d`
- `yguilib/source/yguilib/widgets/internal/focus_system.d`
- `yguilib/source/yguilib/widgets/internal/text_edit_system.d`
- `yguilib/source/yguilib/internal/uisystem_test.d`
- Any `UiSystem` test doubles implementing `UiSystem` directly
  (`source/guidemo/hover_button.d`,
  `source/guidemo/pages/popupmenu_controller.d`, check via `search-code` for
  `:\s*UiSystem`)
- `.agents/skills/check/scripts/check_null_safety.d`

## Implementation Details

### 1. `UiSystem.requestQuit()` & `EventLoop` Immediate Stop

- Add `void requestQuit();` to `UiSystem` (`yguilib/uisystem.d`).
- In `EventLoop` (`yguilib/internal/event_loop.d`):
  - Add `bool fQuitRequested = false;` with `void requestQuit()` and
    `bool isQuitRequested() const nothrow @safe @nogc`, plus
    `void resetQuitRequested()` called at the start of `mainEventLoop()`.
  - Inside `runStepBody()`, `drainEventsPhase()`, `dispatchToControllers()`,
    `flushUpdatesPhase()`, `runModelConvergence()`, `runTimedPhase()`, and
    `runRequestedFrames()`: treat `fQuitRequested` the same as
    `!step.keepRunning` — stop remaining callbacks immediately and return
    `false` from `runStep()` / `runStepWithoutWait()`.
  - `UiSystemImpl.requestQuit()` forwards to `fLoop.requestQuit()`.
- Update `DefaultController` (`yguilib/controller.d`) with a convenience
  `void requestQuit() { fUiSystem.requestQuit(); }` (keeping `sendQuit()`
  temporarily until Phase 09).

### 2. `InputStateModel` (`yguilib/commands/context.d`)

- Define `final class InputStateModel : VersionedModel` in
  `yguilib.commands.context`:
  - Public `const` getters:
    - `InputMode getInputMode() const nothrow @safe @nogc`
    - `const(InputContext)[] getInputContexts() const nothrow @safe @nogc`
    - `bool hasBlockingInputContext() const nothrow @safe @nogc`
    - `bool isViewportCaptured() const nothrow @safe @nogc`
    - `bool hasFocusedWidget() const nothrow @safe @nogc`
  - `package(yguilib) void sync(InputMode mode, const(InputContext)[] contexts,
    bool hasBlocking, bool captured, bool hasFocus)`:
    - Compare all fields (including element-wise comparison of `contexts`);
      return without `edit()`/`commit()` when unchanged!
    - Otherwise `edit()`, copy fields (`contexts.dup`), `commit()`.
- Add `InputStateModel getInputState();` to `UiSystem` (`yguilib/uisystem.d`).
- In `FocusSystem` (`yguilib/widgets/internal/focus_system.d`):
  - Add `package(yguilib) void delegate() onFocusChanged;` (allowed to be null
    for standalone tests).
  - Invoke `onFocusChanged()` whenever `fFocused` changes in `changeFocus()`
    and in `onWidgetReleased()` when releasing the focused widget.
- In `UiSystemImpl`:
  - Create `fInputState = new InputStateModel()`, register via
    `fModelStore.registerSystem(fInputState)`, and sync initial state.
  - Set `focusSystem.onFocusChanged = &syncInputStateModel;` when wiring
    `focusSystem`.
  - Call `syncInputStateModel()` at the end of `pushInputContext()`,
    `popInputContext()`, `enterCapturedMode()`, and `leaveCapturedMode()`.
  - Note: do NOT call `syncInputStateModel()` while
    `fModelStore.isInPresentViews()` would fire unexpectedly; focus/context
    (guard or assert as appropriate; check `showDialog`/`closeDialog` tests).

### 3. `WindowMetricsModel` (`yguilib/window.d`)

- Define `final class WindowMetricsModel : VersionedModel` in
  `yguilib.window`:
  - Public `const` getters:
    - `int getWidth() const nothrow @safe @nogc` (logical width)
    - `int getHeight() const nothrow @safe @nogc` (logical height)
    - `int getPixelWidth() const nothrow @safe @nogc`
    - `int getPixelHeight() const nothrow @safe @nogc`
    - `float getPixelScaling() const nothrow @safe @nogc`
    - `float getDisplayScaling() const nothrow @safe @nogc`
    - `float getUnitsScaling() const nothrow @safe @nogc`
    - `bool isFullscreen() const nothrow @safe @nogc`
  - `package(yguilib) void sync(in WindowMetricsSnapshot snap)` (using a small
    struct `WindowMetricsSnapshot` to stay <= 3 params per `codestyle.md`!):
    - Skip `edit()`/`commit()` when every field matches the stored snapshot.
- Add `WindowMetricsModel getWindowMetrics();` to `UiSystem`
  (`yguilib/uisystem.d`).
- In `UiSystemImpl`:
  - Create `fWindowMetrics = new WindowMetricsModel()`, register via
    `fModelStore.registerSystem(fWindowMetrics)`, and call
    `syncWindowMetricsModel()` in ctor (headless defaults: `0, 0, 0, 0, 1.0f,
    1.0f, 1.0f, false`), in `setFullscreen()`, after `fMainWindow.create()` in
    `mainEventLoop()`, and from `EventLoop.handleMainWindowEvent()` after
    `win.handleWindowEvent(event)` (also handle headless window events if a
    test dispatches `windowEnterFullscreen`/`windowLeaveFullscreen` with
    `win is null`? Keep `isFullscreen()` consistent with `fHeadlessFullscreen`).

### 4. `ModelStore.ensureRegisteredForWidget` & `check_null_safety.d`

- In `yguilib/model_store.d`, add:
  ```d
  /// Registers `model` owned by `owner` if not already registered in a store;
  /// otherwise returns a handle to its existing slot (keeping its owner scope).
  ModelHandle!T ensureRegisteredForWidget(T : VersionedModel)(
    Widget owner,
    T model
  ) {
    assert(owner !is null, "owner widget must not be null");
    assert(model !is null, "model must not be null");
    if (model.isRegisteredInStore()) {
      return ModelHandle!T(model);
    }
    return registerForWidget!T(owner, model);
  }
  ```
- In `.agents/skills/check/scripts/check_null_safety.d`:
  - Recognize `ModelHandle`, `ModelReader`, and `ModelSlotId` as non-nullable
    value structs alongside `ModelTracker` (avoiding false-positive null-check
    errors in constructors taking handles/readers).

### 5. `TextEditSystem.handleClipboardKey` Cleanup

- In `yguilib/widgets/internal/text_edit_system.d` (around line 354):
  - Remove `h.sendAppEvent(AppEvent.makeNoRepeatUpdate());` from
    `handleClipboardKey`. `applyClipboardAction` already marks `focused` dirty
    and `handleClipboardKey` returns `SystemEventResult(true, changed)`.
  - Update any unit test in `text_edit_system.d` that asserted a queued
    `Kind.update` after clipboard shortcut.

### 6. Update `UiSystem` Test Doubles

- Search with
  `rdmd .agents/skills/search-code/scripts/search_code.d -e ':\s*UiSystem\b'`
  and implement `requestQuit()`, `getInputState()`, and `getWindowMetrics()`
  on every `UiSystem` wrapper/mock.

## Unit Tests to Add

- `yguilib/commands/context.d`: `InputStateModel` no-op skip on unchanged sync
  and version bump on mode/context/capture/focus changes.
- `yguilib/window.d`: `WindowMetricsModel` no-op skip and version bump on
  size/scale/fullscreen changes.
- `yguilib/model_store.d`: `ensureRegisteredForWidget` registers unregistered
  model as `ModelOwnerKind.widget` and preserves `ModelOwnerKind.app` on an
  already-registered shared model.
- `yguilib/internal/uisystem_test.d`:
  - `ui.requestQuit()` stops remaining callbacks in `handleEvent`,
    `onModelsChanged`, `onTimer`, and `onFrame` and returns `false` from
    `runStepWithoutWait()`.
  - `ui.getInputState()` commits and notifies `ModelStore` watchers when
    pushing/popping input contexts, entering/leaving capture, or moving focus
    via `FocusSystem`.
  - `ui.getWindowMetrics()` commits and notifies `ModelStore` watchers on
    `windowResized`, `windowDisplayScaleChanged`, `windowEnterFullscreen`,
    `windowLeaveFullscreen`, and `setFullscreen`.

## Verification

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
