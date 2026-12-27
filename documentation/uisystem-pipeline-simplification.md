# UiSystem Pipeline & Model-Driven Architecture Simplification

Research report on simplifying the event -> update / timer / frame -> view ->
widget-systems pipeline in `yguilib/source/yguilib/internal/uisystem_impl.d`,
and evaluating a `UiSystem`-managed `VersionedModel` instance registry to
control automatic view/controller updates with explicit ownership and lifetimes.

Based on reading `yguilib/`, `source/yvidtrim/`, and `source/guidemo/` before
the refactoring: "today" and "current" below mean that older code. API snippets
are the original design sketches; the implemented names can differ.

> **Status:** **Phases 1, 2, and 3 (Tiers 1-3) are implemented** via
> `plans/archive/uisystem-pipeline-phase1.md`,
> `plans/archive/uisystem-pipeline-phase2.md`, and
> `plans/archive/uisystem-pipeline-phase3.md`:
> `LoopStep`, symmetric pre/post-timed
> `flushUpdatesPhase()`, uniform quit stop behavior via `requestQuit()`,
> `WidgetSystemHost.requestSystemUpdate()`,
> `SystemEventResult.requestPipelinePass`, `EventLoop`
> (`yguilib/source/yguilib/internal/event_loop.d`), `ModelStore`
> (`yguilib/source/yguilib/model_store.d`) with
> `ModelHandle!T`/`ModelReader!T`, `removeController`, selective
> `onModelsChanged` wakeups (system models including `InputStateModel` and
> `WindowMetricsModel`, `PressActionSystem`, `SwitcherSystem`,
> `TextEditSystem`), full `ModelTracker` retirement, and the collapsed
> `Controller` contract (`bool handleEvent(in AppEvent)`,
> `void onModelsChanged()`, `void onTimer`, `void onFrame`).

---

## Executive Summary

`UiSystemImpl`'s phased loop already has strong fundamentals: main-thread UI,
unmerged pointer motion, capture -> controllers -> bubble dispatch, pull-based
versioned models, shared `FrameClock`, and zero-CPU idle sleep. However,
incremental additions (timers, frames, broadcast `update()`, `WidgetSystem`
phases, composite controls) have made both the loop code and controller code
harder to follow than necessary:

- **Inside `uisystem_impl.d`**: step state is split across `EventStepLists`,
  `EventBatchResult`, and parameters; `Effects.update` behaves differently in
  `handleEvent` (same step), `update()` (asserts), and `onTimer`/`onFrame`
  (deferred to the next step); `SystemEventResult.requestUpdateView` does not
  call `updateView()`; and `HoverMark`/`PressMark` broadcast `Kind.update` to
  every controller just to wake `StateLookSystem`.
- **Across controllers and views**: because `VersionedModel.commit()` does not
  notify `UiSystem`, callers must manually pair commits with `Effects.update`
  or `requestUpdate()`. Because `updateView()` runs oldest-to-newest while
  composite controls are pushed oldest, `MainView` and `DemoView` need a
  `syncModels()` dual-tracker workaround, and all 18 `guidemo` page controllers
  call `requestUpdate()` inside `update()` to trigger a second loop step.
- **Ownership and lifetimes**: `ModelTracker!T` gives every reader full write
  access (`edit()`/`commit()`), models have no declared owner or teardown hook
  when widgets or controllers are destroyed, and `popController()` is LIFO-only.

### Summary of Recommended Tiers

- **Tier 1 — Explicit Loop Pipeline** (`uisystem_impl.d`, `system.d`,
  `press_support.d`) — *Low risk*:
  Single `LoopStep` state, symmetric timer/frame sync, no hover broadcast
  storm, clear naming, extracted `EventLoop` + test split.
- **Tier 2 — `ModelStore` + Ownership** (`yguilib.model`, `model_store.d`,
  `uisystem_impl.d`, systems, controls) — *Medium risk*:
  Automatic dirty tracking, selective controller/view/system wakeups,
  compile-time read/write split, explicit widget/controller lifetimes.
- **Tier 3 — `Controller` Contract Collapse** (`controller.d`, composite
  controls, `yvidtrim`, `guidemo`) — *Medium-High risk*:
  Drop `Effects`, `HandleResult`, `AppEvent.Kind.update`, `syncModels()` dual
  trackers, and forwarding `updateView()`.

**Recommendation:** Execute **Tier 1** first (immediate clarity, small diff),
then **Tier 2** (the highest architectural payoff: explicit ownership,
lifetimes, and selective model-driven updates while preserving pull-based
versioned models), and evaluate **Tier 3** once `ModelStore` proves itself on
the standard composite controls.

---

## 1. Current Pipeline Trace & Root Causes of Complexity

### 1.1 Exact Flow in `uisystem_impl.d` Today

```
runEventLoopStep() (uisystem_impl.d:1098)
  |
  +-> waitForEventsIfIdle()   MessageBus.prepareToWait + min(timerMs, frameMs)
  +-> drainSdlEvents()        SDL_PollEvent -> MessageBus
  |
  +-> Phase 1: drainMessageBus(lists) -> EventBatchResult
  |     up to 256 events; yields early if processed > 0 && hasDueTimers
  |     +- Kind.update       -> batch.updateRequested = true
  |     +- Kind.widgetSystem -> pipeline.runSystemEvent() -> batch.needRender
  |     +- Other events      -> dispatchDiscreteEvent(ev, lists):
  |          1. handleMainWindowEvent (resize/expose -> root.update(all))
  |             windowFocusLost -> leaveCapturedMode()
  |          2. Capture: pipeline.handleCaptureEvent -> needRender; stop?
  |          3. Controllers (newest -> oldest; skipped if blocking ctx + input)
  |               HandleResult r = c.handleEvent(ev)
  |               update |= r.effects.update
  |               if r.effects.view -> lists.dirtyViews.addUnique(c)
  |               if r.effects.quit -> stop (keepRunning = false)
  |               if r.consume      -> stop
  |          4. Bubble: pipeline.handleEvent -> needRender
  |          5. Unconsumed windowClose / appQuit -> keepRunning = false
  |
  +-> Phase 2: runPhase2Updates(lists, batch.updateRequested) -> keepRunning
  |     +- Phase 2a (if updateRequested):
  |     |    - Controllers (newest -> oldest): eff = c.update()
  |     |        assert(!eff.update)
  |     |        if eff.view -> lists.dirtyViews.addUnique(c)
  |     |        if eff.quit -> keepRunning = false (loop continues!)
  |     |    - Systems: pipeline.runUpdatePhase (3 built-in systems)
  |     +- Phase 2b-1: timerService.fireDueTimers -> ctrl.onTimer / sys.onTimer
  |     |    - applyTimedEffects:
  |     |        eff.update -> sendAppEvent(makeNoRepeatUpdate()) [NEXT STEP!]
  |     |        eff.view   -> lists.dirtyViews.addUnique(ctrl)   [THIS STEP!]
  |     |        eff.quit   -> keepRunning &= false (remaining timers still run)
  |     +- Phase 2b-2: frameClock.runDueFrames -> ctrl.onFrame / sys.onFrame
  |          - same applyTimedEffects; sets lists.frameRan
  |
  +-> Phase 3: runPhase3Render(lists, batch.needRender)
        +- If !dirtyViews.empty:
        |    Controllers (OLDEST -> NEWEST): if in dirtyViews -> c.updateView()
        +- syncTheme() (polls fThemeTracker; repaints tree on change)
        +- If needRender || root.isTreeDirty() || root.isTreeLayoutDirty():
        |    swapped = pipeline.updateAndRender(fMainWindow)
        |      (checkMissedUpdates -> preLayout -> layout -> postLayout
        |       -> render -> screenshot -> swapBuffers)
        |  Else:
        |    pipeline.checkMissedUpdates(fMainWindow)
        +- If lists.frameRan: frameClock.endFrame(swapped && vsync && shown)
```

### 1.2 Seven Concrete Pain Points in the Current Code

1. **Fragmented step state and duplicated stepping logic (`uisystem_impl.d`)**
   - State for one iteration is split between `EventStepLists` (`dirtyViews`
     plus `frameRan` — a boolean inside a struct named `*Lists`, L744-748),
     `EventBatchResult` (`keepRunning`, `updateRequested`, `needRender`,
     L750-755), and booleans passed across method calls.
   - `runQueuedSteps()` (L546-559) duplicates the phase sequence inside a
     hardcoded `foreach (_; 0 .. 2)` loop and ends with a dead assignment
     `lists.frameRan = false;` right before `lists` goes out of scope.
   - `uisystem_impl.d` is 4,747 lines long (1,155 lines of implementation across
     six distinct concerns + 3,590 lines of inline integration tests), burying
     the ~180 lines of actual event-loop orchestration.

2. **Asymmetric `Effects.update` semantics across controller callbacks**
   - `handleEvent()` returning `Effects.update` runs Phase 2a **in the same
     step**.
   - `update()` returning `Effects.update` **asserts** (`uisystem_impl.d:978`),
     yet calling `requestUpdate()` inside `update()` is legal and schedules a
     second step.
   - `onTimer()` / `onFrame()` returning `Effects.update` **defers to the next
     step** via `applyTimedEffects` -> `sendAppEvent(makeNoRepeatUpdate())`
     (`uisystem_impl.d:1042-1044`, tested at L4179).
   - Real consequence: in `MainController.onTimer` (`yvidtrim/controller.d:
     419-439`), shuttle/audio ticks return `Effects.withUpdate() |
     Effects.withView()`. `MainController.updateView()` runs in step N, while
     downstream composite controls (`ScrollbarWidgetViewController`) only run
     `update()` and `updateView()` in step N+1, causing a split update and an
     extra render pass.
   - Having both `Effects.update` and `requestUpdate()` also creates redundant
     double-triggers, e.g., `DemoController.handleHeaderTabEvent` and
     `handlePageCommand` (`source/guidemo/controller.d:106,120,142,193`) call
     `requestUpdate()` *and* return `HandleResult.consumedUpdate()` /
     `HandleResult.update()`, running Phase 2a in step N and queuing a second
     update for step N+1.

3. **Inconsistent `Effects.quit` stop behavior**
   - `handleEvent()` returning `Effects.quit` stops controller propagation
     immediately (`uisystem_impl.d:914-916`).
   - `update()` returning `Effects.quit` sets `keepRunning = false` but keeps
     calling `update()` on remaining controllers, then still runs
     `pipeline.runUpdatePhase()`, due timers, and due frames before returning
     (`uisystem_impl.d:985-1007`).
   - `onTimer()` returning `Effects.quit` still runs remaining due timers and
     due frames before exiting.

4. **Misnamed `SystemEventResult.requestUpdateView`**
   - In `uisystem_impl.d:849,870,950`, `res.requestUpdateView` feeds
     `batch.needRender`, which only forces `pipeline.updateAndRender()` in
     Phase 3. It **never** triggers `Controller.updateView()`.
   - Its true purpose (e.g., `AccessKeySystem` at `access_key_system.d:77,83`,
     `FocusSystem` at `focus_system.d:76`, `TextViewSystem` at
     `text_view_system.d:125`) is "run the widget pipeline (`preLayout` ->
     `layout` -> `render`) even though no widget has been marked dirty yet."

5. **Mouse hover wakes every controller and every composite view**
   - `PressMark.moveTo` and `HoverMark.moveTo` (`press_support.d:123,164`) call
     `host.sendAppEvent(AppEvent.makeNoRepeatUpdate())` solely so
     `StateLookSystem.update(ctx)` notices hover/press changes
     (`state_look_system.d:25-27`).
   - That `Kind.update` event triggers Phase 2a `Controller.update()` on
     **every active controller** (20+ controllers in `guidemo`, plus all 10
     standard composite controllers from `registerStandardControls`).
   - Worse, `WidgetViewControllerBase.update()` (`widget_view.d:68-71`)
     unconditionally returns `Effects.withView()`, forcing all 10 composite
     control views (`TabControl`, `Scrollbar`, `VirtList`, `ScrollableTextBox`,
     `TextInput`, `ComboBox`, `Checkbox`, `MessageBox`, `FileDialog`,
     `ResizeGrip`) to run `updateView()` and iterate their `entries` maps on
     every button hover.
   - Meanwhile, the reverse gap also exists: `CommandStateModel.setEnabled()` /
     `setChecked()` (`commands/registry.d:240-270`) only calls `commit()` with
     no wakeup, and `PressActionSystem` only syncs `CommandStateModel` in
     `preLayout`/`postLayout` (`press_action_system.d:108-115`), so a command
     state change with no other dirty widget relies on an incidental render.

6. **Controller push-order coupling (`syncModels()` and 18x `requestUpdate()`)**
   - `updateView()` runs oldest-to-newest (`uisystem_impl.d:1066-1071`).
     Standard composite controllers are pushed first (oldest), while app and
     page controllers are pushed later (newest).
   - If an app view mutates a child control model (`TabsModel`,
     `ScrollbarModel`, `SwitcherModel`, `TextEditModel`, `CheckboxModel`)
     inside `updateView()`, the composite control has already run
     `updateView()` and stays stale for a frame (demonstrated by the
     `Reader`/`Writer` test at `uisystem_impl.d:1549`).
   - To work around this, `MainView` (`yvidtrim/view.d:117-118,213-229`) and
     `DemoView` (`guidemo/view.d:57-58,94-98`) maintain **two separate
     `ModelTracker`s on the same model** (`fTracker` + `fModelsTracker`) and
     expose `syncModels()` to be called during `Controller.update()`.
   - Similarly, all 18 `guidemo` page controllers duplicate:
     ```d
     if (statusChanged) {
       demoTracker.update();
       requestUpdate();
     }
     ```
     forcing a second full loop step whenever a page updates
     `DemoModel.statusText`.
   - `TabbedPanel.selectTab()` (`tabbed_panel.d:62`) stores a `UiSystem fUi`
     reference solely to post `AppEvent.makeNoRepeatUpdate()` after committing
     `TabsModel`.

7. **Implicit model ownership, write capability leaks, and missing lifetimes**
   - `ModelTracker!T` (`yguilib/model.d:50-98`) bundles read tracking
     (`getModel()`, `update()`) and write mutation (`edit()`, `commit()`,
     `getSharedModel()`) in one struct. Views hold `ModelTracker!T` and have
     full write access to shared models; the rule "views never mutate shared
     models" (`AGENTS.md`) is convention-only.
   - `VersionedModel` has no owner and no `dispose()`/liveness check. When a
     widget or controller is destroyed, models linger until GC and stale
     trackers silently keep reading or writing them.
   - Passing shared models through `*Params` structs (`MainViewParams`,
     `MainControllerParams`, `DemoControllerParams`, `PageControllerParams`,
     `<Page>Trackers`) requires repetitive `Nullable!(ModelTracker!T)` and
     `ModelTracker!T.from(...)` boilerplate.
   - `UiSystem` only supports LIFO `popController()`, making non-LIFO
     controller lifetimes awkward (e.g., removing a dialog or dynamic feature
     controller while a utility or popup controller sits above it).

---

## 2. Part 1: Explicit, Readable Loop Pipeline (`uisystem_impl.d`)

Even without changing the `VersionedModel` architecture, `uisystem_impl.d` can
be simplified substantially so every phase and transition reads top-to-bottom.

### 2.1 Unify Step State into a Single `LoopStep`

Replace `EventStepLists`, `EventBatchResult`, and scattered `bool` parameters
with one explicit struct scoped to a single loop iteration:

```d
private struct LoopStep {
  bool keepRunning = true;
  /// Phase 2: broadcast Controller.update() + SystemPhase.update.
  bool broadcastUpdate = false;
  /// Phase 2: run SystemPhase.update only (e.g. hover/press -> StateLook).
  bool systemUpdate = false;
  /// Phase 3: run widget pipeline even if rootWidget is not yet marked dirty.
  bool pipelinePass = false;
  /// True if FrameClock ran at least one onFrame callback this step.
  bool frameRan = false;
  SmallBuffer!(Controller, 16) dirtyViews;

  void applyEffects(Controller ctrl, in Effects eff) {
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

### 2.2 Make Phase Ordering Symmetric & Convergent

Today's asymmetry (`Effects.update` in `handleEvent` = same step; in
`onTimer`/`onFrame` = next step) vanishes if the step runs a cheap, guarded
`flushUpdates(step)` both **before** timed work (so `onTimer`/`onFrame` see
input-derived state and newly started/paused timers or frames) and **after**
timed work (so `onTimer`/`onFrame` returning `Effects.update` sync all
controllers in the **same** frame before `updateView()` and render):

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

Key properties of this flow:
- **Zero extra cost on the common path:** when timed work does not request an
  update (or when no timers/frames are due), step 4 is a single branch
  (`if (!step.broadcastUpdate && !step.systemUpdate) return;`).
- **One render per timer/frame tick:** `MainController.onTimer` returning
  `Effects.withUpdate() | Effects.withView()` now updates `MainController` and
  `ScrollbarWidgetViewController` in the **same** step with **one** render.
- **Uniform quit handling:** checking `if (!step.keepRunning) return;` inside
  each loop (`update()`, `fireDueTimers`, `runDueFrames`) stops immediately on
  quit instead of running leftover callbacks.
- **`runQueuedSteps()` shares the exact same body:**
  ```d
  void runQueuedSteps() {
    // Drain until no queued events remain (cap guards against self-requeueing).
    foreach (_; 0 .. 8) {
      if (!messageBus.hasPending()) {
        break;
      }
      LoopStep step;
      drainEventsPhase(step);
      if (!step.keepRunning) break;
      flushUpdatesPhase(step);
      if (!step.keepRunning) break;
      presentPhase(step);
    }
  }
  ```

### 2.3 Stop Waking All Controllers on Hover / Press

Replace `host.sendAppEvent(AppEvent.makeNoRepeatUpdate())` in `PressMark` and
`HoverMark` (`press_support.d:123,164`) with a narrow signal that only runs
`SystemPhase.update` (or directly notifies `StateLookSystem`):

- Option 1a: Add `void requestSystemUpdate()` on `WidgetSystemHost`, setting
  `step.systemUpdate = true` (or posting a `Kind.widgetSystem` event to
  `StateLookSystem` via `postSystemEvent`).
- Result: hovering over buttons runs **0 `Controller.update()` calls and 0
  `WidgetView.update()` calls** — only `StateLookSystem` runs.

### 2.4 Clarify Naming & Split `UiSystemImpl`

- Rename `SystemEventResult.requestUpdateView` -> `requestPipelinePass` (or
  `needsPipeline`). It clearly documents that returning `true` runs
  `preLayout`/`layout`/`render`, not `Controller.updateView()`.
- Extract `EventLoop` (an internal `package(yguilib)` struct/class) from
  `UiSystemImpl` so the ~180 lines of phased loop orchestration are isolated
  from window/clipboard/capture/layer/registry plumbing.
- Move the ~3,590 lines of integration `unittest` blocks at the bottom of
  `uisystem_impl.d` into a dedicated `version (unittest)` module (e.g.,
  `yguilib/internal/uisystem_test.d` in `dub.json` / test sources) so the
  implementation file stays ~700-800 lines and easy to scan.

---

## 3. Part 2: `ModelStore`, Automatic Updates & Explicit Lifetimes

The user's deeper question is whether moving shared `VersionedModel`s into a
system-managed registry can simplify the **overall** architecture:
- controlling automatic view updates,
- controlling controller update broadcasts,
- expressing and maintaining explicit ownership and lifetimes.

### 3.1 Clarifying Terminology: Type Registry vs Instance Store

`yguilib` already has `ModelRegistry` (`yguilib/model_registry.d`), which is a
**type registry** mapping `(name, TypeInfo_Class) <-> ModelId` for
`ViewComponent.declaredModels` (e.g., `"yguilib.checkbox"` <-> `CheckboxModel`).
It stores zero live model instances.

A runtime **instance registry** — called **`ModelStore`** below to avoid naming
collision — sits beside `ModelRegistry` on `UiSystem` (`ui.getModelStore()`)
and tracks **live `VersionedModel` instances**, their **owners**, their
**dirty status**, and their **subscribers**.

### 3.2 Comparing Three Architectural Options

#### Option A: Minimal Dirty-Epoch Hook on `VersionedModel`

- `UiSystem` holds a tiny `ModelEpoch { ulong current; }` object.
- Models created via `ui.createModel!M(...)` store a pointer to `ModelEpoch`;
  `VersionedModel.commit()` increments both `fModelVersion` and
  `epoch.current`.
- `EventLoop` checks `epoch.current != lastSyncedEpoch` instead of
  `Effects.update` and loops up to `maxSyncPasses` (e.g., 4) until the epoch
  stabilizes.

- **Pros:** tiny diff, removes `Effects.update` and `requestUpdate()`, fixes
  `onTimer`/`onFrame` and `CommandStateModel` missed wakeups, isolated unit
  tests keep working (`epoch is null`).
- **Cons:** still broadcasts `update()` to **all** controllers on any change,
  does **not** enforce read-only views or single-writer ownership, and adds
  no lifetime tracking or automatic cleanup on widget/controller teardown.

#### Option B (Recommended): `ModelStore` with Handles & Selective Wakeups

`UiSystem` owns a `ModelStore` that manages registered model slots, separates
write handles from read-only handles, binds every model and subscription to an
explicit lifetime owner, and wakes **only** the controllers, views, and widget
systems that watch a model that actually committed.

#### Option C (Full): Option B + Decoupled Views & Simplified `Controller`

Builds on Option B to remove the remaining boilerplate from `Controller`:
- Views bind directly to `ModelStore` slots, retiring `Controller.updateView()`
  (30 of ~33 production controllers today are 1-line `view.update()`
  forwarders).
- `ui.requestQuit()` replaces `Effects.quit`.
- `Effects` and `HandleResult` collapse to `bool handleEvent(in AppEvent ev)`
  and `void` for `onModelsChanged()`, `onTimer()`, and `onFrame()`.
- `removeController(Controller c)` removes LIFO-only teardown limits.

### 3.3 Detailed Design of `ModelStore` (Option B)

#### 1. Explicit Ownership & Lifetime Scopes

Every model registered in `ModelStore` declares who owns its lifetime:

- **System** (`store.createSystem!M(...)`): disposed on `UiSystem` teardown.
  Models: `ThemeModel`, `UiSettingsModel`, `CommandStateModel`,
  `CommandBindingsModel`, optional `WindowMetricsModel`.
- **App / Explicit** (`store.createShared!M(...)`): disposed on explicit
  `store.dispose(handle)` or `UiSystem` teardown.
  Models: `MainModel`, `OptionsModel`, `DemoModel`, page models.
- **Controller** (`store.createForController!M(ctrl, ...)`): disposed on
  `popController()` / `removeController(ctrl)`.
  Models: dialog controller state, transient tool state.
- **Widget** (`store.createForWidget!M(widget, ...)`): disposed on
  `releaseWidget(widget)`.
  Models: internal `TabsModel`, `ScrollbarModel`, `SwitcherModel`,
  `TextEditModel`, `CheckboxModel`, `VirtListModel`.

Every **subscription** (controller watch, view watch, widget system watch) also
records its observer owner (`Controller`, `Widget`, `WidgetSystem`). When:
- `releaseWidget(w)` runs -> `store.onWidgetReleased(w)` disposes all models
  owned by `w` and drops all subscriptions owned by `w`.
- `popController()` / `removeController(c)` -> `store.onControllerRemoved(c)`
  disposes all models owned by `c` and drops all subscriptions owned by `c`.
- `unregisterWidgetSystem(s)` runs -> `store.onSystemUnregistered(s)` drops all
  subscriptions owned by `s`.

This mirrors `TimerService.stopTimersForOwner` and `FrameClock.cancel` — one
consistent ownership rule across timers, frames, models, and subscriptions.

#### 2. Compile-Time Read/Write Separation (`ModelHandle!T` vs `ModelReader!T`)

Split `ModelTracker!T` into two tiny value structs sharing a generational
`ModelSlotId` (`uint index; uint generation;`):

```d
/// Owned/writer handle (held by the single owning controller or builder).
struct ModelHandle(T : VersionedModel) {
  @disable this();

  /// Read-only access (asserts slot is alive in debug builds).
  const(T) get() const;

  /// Direct edit/commit (familiar pattern) or scoped mutation helper:
  T edit();
  void commit(ref T m);
  void mutate(scope void delegate(T) fn);  // edit -> fn -> commit

  /// Produces a read-only view handle for views and non-owning controllers.
  ModelReader!T reader() const;

  /// Generational slot id for subscriptions and ViewArguments.
  ModelSlotId slot() const nothrow @safe @nogc;

private:
  T fModel;
  ModelStore fStore;      // null allowed in standalone unit tests
  ModelSlotId fSlot;
}

/// Read-only observer handle (held by views and non-owning controllers).
/// Has NO edit() or commit() methods — enforced at compile time!
struct ModelReader(T : VersionedModel) {
  @disable this();

  const(T) get() const;   // asserts slot is alive in debug builds
  bool changed();         // compares fModel.getModelVersion() != fLastSeen
  ModelSlotId slot() const nothrow @safe @nogc;

private:
  T fModel;
  ModelStore fStore;
  ModelSlotId fSlot;
  ModelVersion fLastSeen = 0;
}
```

Why this is strictly better than `ModelTracker!T`:
- **Compile-time safety:** `MainView`, `DemoView`, `CheckboxWidgetView`, and
  page views take `ModelReader!T`. It is a **compile error** for a view to
  call `.edit()` on a shared model — turning `AGENTS.md`'s convention into a
  type-checked guarantee.
- **Use-after-dispose detection:** disposing a model increments its slot's
  `generation` and clears the slot's model reference. Any dangling handle or
  reader immediately hits an assertion in debug builds on `.get()` or `.edit()`.
- **Standalone unit test compatibility:** `ModelHandle!T(new MyModel())` works
  with `fStore is null` so pure unit tests need no `UiSystem`.
- **Automatic commit notification:** `VersionedModel` stores `package(yguilib)
  ModelStore fStore; package(yguilib) uint fSlotIndex;`. Even when a helper
  calls `theme.setKind(...)` or `cmdState.setEnabled(...)` directly on `T`,
  `VersionedModel.commit()` calls `fStore.markDirty(fSlotIndex)` automatically!

#### 3. Explicit Handles vs Service Locator Lookup

A key design question is whether controllers/views should **look up** shared
models globally (`ui.getModelStore().find!DemoModel("demo")`) or **receive**
`ModelReader!T` / `ModelHandle!T` explicitly in constructors.

- **Constructor boilerplate:**
  - *Global lookup:* lowest (`PageControllerParams` drops `demoTracker`).
  - *Explicit handles:* low (`ModelReader!DemoModel` passed directly; no
    `Nullable` + `.from()` dance).
- **Dependency visibility:**
  - *Global lookup:* hidden inside method bodies.
  - *Explicit handles:* 100% explicit in constructor signatures.
- **Multi-instance models (`ScrollbarModel` x 10):**
  - *Global lookup:* awkward (requires synthetic unique names).
  - *Explicit handles:* natural (anonymous `ModelSlotId` per instance).
- **Write-access discipline:**
  - *Global lookup:* anyone looking up the name can mutate.
  - *Explicit handles:* only `ModelHandle!T` mutates; readers get
    `ModelReader!T`.
- **Isolated testing:**
  - *Global lookup:* must populate a mock registry.
  - *Explicit handles:* pass handles/readers directly.

**Recommendation:** Use **explicit handle/reader passing** as the default for
app and control models (notice that `ModelReader!T` is a plain copyable struct
with `fLastSeen = 0` on copy or `.reader()`, which eliminates the clumsy
`Nullable!(ModelTracker!T)` + `ModelTracker!T.from(...)` pattern in `*Params`
structs!). Reserve named/typed lookup in `ModelStore` strictly for:
1. True `UiSystem`-owned singletons (`ThemeModel`, `UiSettingsModel`,
   `CommandStateModel`, `CommandBindingsModel`).
2. Future declarative / JSON widget trees (`ViewComponent.declaredModels`
   wiring models by name in a WYSIWYG editor).

#### 4. Zero-GC Selective Dispatch & Phase 2 Convergence

How `ModelStore` drives the loop with **zero GC allocations on the hot path**:

```
ModelStore internals (main-thread only; debug-asserts main thread):
  ReusableArray!ModelSlot   fSlots;         // dense slots + generation + owner
  ReusableArray!uint        fFreeSlots;     // recycled indices
  SmallBuffer!(uint, 32)    fDirtySlots;    // committed since last flush
  // Each ModelSlot stores inline/reusable observer lists:
  //   SmallBuffer!(Controller, 4)   controllers;  // logic observers (Phase 2)
  //   SmallBuffer!(ViewTarget, 4)   views;        // view syncs (Phase 3)
  //   SmallBuffer!(WidgetSystem, 2) systems;      // system syncs (Phase 3)
```

When `ModelStore.markDirty(slotIndex)` runs from `VersionedModel.commit()`:
1. Debug-assert main thread (when `MessageBus` has a bound main thread).
2. Debug-assert `fPhase != Phase.presentViews` for shared models (catches any
   accidental shared-model write during Phase 3 `updateView()` at runtime too!).
3. If `!fSlots[slotIndex].dirty`: mark dirty and push to `fDirtySlots`.

Now trace the **clean 2-invariant loop**:

```
  PHASE 1: Input & Events (Mutate models from external events)
    drainSdlEvents -> MessageBus -> Capture -> Controllers -> Bubble

  PHASE 2: Timed Work & Model Convergence (Model -> Model ONLY; no view sync)
    2a. runModelConvergence():            // if ModelStore has dirty slots
          repeat up to maxSyncPasses (4):
            dirty = store.takeDirtySlots()
            collect unique controllers subscribed to `dirty`
            for each ctrl (newest -> oldest):
              ctrl.onModelsChanged()      // may commit derived models!
            record views & systems subscribed to `dirty` into step.dirtyViews /
              step.dirtySystems
            if !store.hasDirtySlots(): break
          assert(!store.hasDirtySlots(), "Cyclic model update detected")
    2b. runTimedWork():                   // TimerService & FrameClock
    2c. if store.hasDirtySlots():
          runModelConvergence()           // timed mutations converge SAME STEP

  PHASE 3: Presentation (Model -> Widget ONLY; order-independent!)
    3a. For each unique View in step.dirtyViews:
          view.update()                   // reads models, marks widgets dirty
    3b. For each dirty WidgetSystem (or if step.systemUpdate / pipelinePass
        / treeNeedsRender):
          pipeline.updateAndRender(fMainWindow)
            (preLayout -> layout -> postLayout -> render -> swap)
    3c. If step.frameRan: frameClock.endFrame(...)
```

Look at what this two-phase invariant guarantees:
1. **Phase 2 = Model -> Model (converges to fixed point):**
   - `MainController` edits `MainModel` -> Pass 1 derives `ScrollbarModel` /
     `TabsModel` / `SwitcherModel` -> Pass 2 sees those child models dirty and
     queues ONLY their subscribed composite views (`ScrollbarWidgetView`,
     `TabControlWidgetView`, `SwitcherSystem`).
   - `ButtonPageController` edits `ButtonPageModel` -> Pass 1 updates
     `DemoModel.statusText` -> Pass 2 queues `DemoView` **in the same frame**
     without `requestUpdate()` and without a second loop iteration!
   - Cycles (`A -> B -> A`) hit `assert(!store.hasDirtySlots())` immediately in
     debug builds instead of burning 100% CPU forever across frames.
2. **Phase 3 = Model -> Widget (completely order-independent):**
   - By the time Phase 3 runs, **every** shared model has reached its final
     value for this frame.
   - Views only hold `ModelReader!T` (cannot edit shared models; debug phase
     check also guards against raw `T.commit()` during Phase 3).
   - Therefore, whether `MainView` runs before or after `TabControlWidgetView`
     or `ScrollbarWidgetView` **no longer matters**! The `Reader`/`Writer`
     ordering hazard disappears by construction.
3. **Selective wakeups eliminate wasted work:**
   - Hovering a button -> wakes `StateLookSystem` only (0 controllers, 0 views).
   - Video playback ticking `MainModel` at 25 fps -> wakes `MainView` (and
     `ScrollbarWidgetView` only when `ScrollbarModel` actually changes), NOT
     `FileDialog`, `MessageBox`, `ComboBox`, `Checkbox`, `TabControl`,
     `TextInput`, `VirtList`, `ScrollableTextBox`, or `ResizeGrip`.
   - `ThemeModel` and `CommandStateModel` stop being special cases:
     - `UiSystemImpl` subscribes its own theme handler (`applyClearColor` +
       `notifyThemeChanged` + `root.update(visuals)`) to `ThemeModel`.
     - `PressActionSystem` subscribes to `CommandStateModel` (fixing the latent
       missed-repaint bug when a command's enabled/checked state changes alone).
     - `SwitcherSystem` and `TextEditSystem` subscribe to their live widgets'
       model slots and stop needing `SystemPhase.update` tree walks on every
       unrelated event.

### 3.4 Checking Subtle Edge Cases

1. **Per-entry view sync for composite controls (`Checkbox`, `TabControl`,
   `Scrollbar`, etc.)**:
   - Today, `CheckboxWidgetView.entries` is a `CheckboxEntry[Widget]` map; when
     `update()` runs, it iterates all checkboxes.
   - With `ModelStore`, `CheckboxWidgetView.bindCheckbox(root, ...)` calls
     `store.watchView(modelSlot, root /*lifetime owner*/, &entry.sync)` (or
     subscribes `CheckboxWidgetView` itself to `modelSlot`).
   - Using `root` as the subscription owner means `releaseWidget(root)`
     automatically unsubscribes that entry, and changing one checkbox only
     syncs that one checkbox (O(1) instead of O(N checkboxes))!
   - Note: `ViewArguments.models` can either hold `ModelSlotId[string]` or
     continue holding `VersionedModel[string]` (since `VersionedModel` carries
     `fStore` + `fSlotIndex`, any `WidgetView` can subscribe to `model.slotId()`
     without breaking `ViewArguments`!). Keeping `VersionedModel` carrying its
     own `fSlot` makes `ViewArguments.models` work seamlessly!

2. **Non-model controllers and visual-only animations**:
   - Some controllers mutate widgets directly without a `VersionedModel`
     (e.g., `HoverButtonController` in `guidemo/hover_button.d:434-448`,
     `DebugDrawController` in `yguilib/utils/debugdraw.d:175`).
   - They either apply widget changes directly in `onFrame`/`handleEvent`
     (marking the widget dirty via `Widget.update(visuals)`, as
     `MainView.advanceBusyIndicator` already does) or call a lightweight
     `ui.requestViewUpdate(this)` if they want to batch multiple events before
     applying widget mutations in Phase 3.

3. **Window metrics & input mode state (`MainController`, `InputModesPage`)**:
   - Today `MainController` intercepts `windowResized`/`windowExposed`/
     `windowDisplayScaleChanged`/`windowEnterFullscreen`/`windowLeaveFullscreen`
     to copy values into `MainModel` and clamp overlays;
     `InputModesPageController` manually polls `getInputMode()` and
     `getInputContexts()` on every `update()`.
   - Optional follow-up: expose system-owned `WindowMetricsModel` and
     `InputStateModel` in `ModelStore` so controllers and views observe window
     size/scale/fullscreen/input-mode through the exact same mechanism instead
     of ad-hoc polling or window event interception.

4. **`Controller` interface evolution (Option C)**:
   - Compare before and after if Option C is adopted on top of Option B:
     ```d
     // Before (yguilib/controller.d):
     HandleResult handleEvent(AppEvent ev);     // Effects + consume
     Effects      update();                     // asserts !eff.update
     Effects      onTimer(TimerId id, float dt);// eff.update delayed 1 step
     Effects      onFrame(in FrameTime time);   // eff.update delayed 1 step
     void         updateView();                 // 95% trivial forwarding

     // After (Option C):
     bool handleEvent(in AppEvent ev);          // true = consumed
     void onModelsChanged();                    // only on watched changes
     void onTimer(TimerId id, float dt);
     void onFrame(in FrameTime time);
     // Quit via ui.requestQuit(); views bound directly via ModelStore!
     ```
   - `Effects`, `HandleResult` (8 factory methods), `AppEvent.Kind.update`,
     `makeNoRepeatUpdate()`, and `Controller.requestUpdate()` are all retired.
   - `UiSystem.removeController(Controller c)` replaces LIFO-only
     `popController()` (keeping `popController()` as a convenience wrapper if
     desired), so dynamic controllers can detach cleanly in any order while
     auto-cancelling their timers, frame requests, owned models, and
     subscriptions.

---

## 4. Concrete Before / After Comparisons

### 4.1 `ButtonPageController` (`source/guidemo/pages/button_controller.d`)

**Before (manual trackers, broadcast `update()`, `requestUpdate()` ping-pong):**
```d
override Effects update() {
  const bool demoChanged = demoTracker.update();
  const bool pageChanged = tracker.update();
  const bool statusChanged = syncPageStatus(
    demoTracker, DemoPage.button, page.formatStatus()
  );
  if (statusChanged) {
    demoTracker.update();
    requestUpdate();
  }
  return (demoChanged || pageChanged || statusChanged)
    ? Effects.withView() : Effects();
}

override void updateView() {
  page.update();
}

override HandleResult handleEvent(AppEvent ev) {
  if (ev.getKind() != AppEvent.Kind.view) return super.handleEvent(ev);
  if (ev.getView().id == fEvents.countAction) {
    auto m = tracker.edit();
    m.buttonClickCount += 1;
    tracker.commit(m);
    return HandleResult.consumedUpdate();
  }
  ...
}
```

**After (Option B + C: `ModelStore` drives view sync & convergence):**
```d
// In ctor:
//   ui.getModelStore().watchController(this, demoModel.slot());
//   ui.getModelStore().watchController(this, pageModel.slot());
//   ui.getModelStore().watchView(pageModel.slot(), page.root, &page.update);

override void onModelsChanged() {
  // Committing DemoModel automatically schedules DemoView in the SAME frame!
  syncPageStatus(demoModel, DemoPage.button, page.formatStatus());
}

override bool handleEvent(in AppEvent ev) {
  if (ev.getKind() != AppEvent.Kind.view) return false;
  if (ev.getView().id == fEvents.countAction) {
    pageModel.mutate((m) { m.buttonClickCount += 1; });
    return true;
  }
  ...
}
```

### 4.2 `WidgetViewControllerBase` (`yguilib/widgets/widget_view.d`)

**Before:** Every `Kind.update` (including mouse hover) invokes `update()` on
all 10 composite controllers, each returning `Effects.withView()`, which runs
`updateView()` across all 10 composite views and scans all bound entries.

**After:** Each composite control registers a per-widget (or per-view)
subscription on its bound `VersionedModel` in `ModelStore` owned by the
composite's root `Widget`.
- `WidgetViewControllerBase.update()` and `updateView()` disappear.
- Only the specific composite control whose model actually committed runs its
  view sync.
- `releaseWidget(controlRoot)` automatically drops the subscription (and
  disposes any widget-owned model).

### 4.3 `MainController` / `MainView` (`source/yvidtrim/`)

**Before:**
- `MainView` holds two trackers on `MainModel` (`fTracker`, `fModelsTracker`),
  plus `fThemeTracker` and `fSettingsTracker`.
- `MainController` also holds `fModelTracker`, `fOptionsTracker`,
  `fThemeTracker`, `fSettingsTracker`, and must call `fView.syncModels()` inside
  `MainController.update()` so child control models (`TabsModel`,
  `ScrollbarModel`, `SwitcherModel`, `TextEditModel`, `ComboBoxModel`) commit
  before composite controls run `updateView()`.
- `MainController.onTimer` returns `Effects.withUpdate() | Effects.withView()`,
  updating `MainView` on step N and scrollbars on step N+1.

**After:**
- `MainView` holds only read-only `ModelReader`s for `MainModel`,
  `OptionsModel`, `ThemeModel`, `UiSettingsModel` — no `fModelsTracker`, no
  dual-tracker sync dance, and compile-time protection against mutating shared
  models in `MainView.update()`.
- Derived control-model writes (`MainModel` -> timeline `ScrollbarModel`,
  options `TabsModel`, overlay `SwitcherModel`) run in Phase 2
  (`onModelsChanged` or a dedicated Phase 2 derivation hook), and `ModelStore`
  automatically schedules only the changed child control views for Phase 3 of
  the **same** frame — including after `onTimer` ticks.

---

## 5. Risks, Trade-Offs & Non-Goals

1. **Migration surface (Option C vs Option B):**
   - Option B can be introduced **incrementally** alongside existing
     `Controller.update()` / `Effects` (models registered in `ModelStore` drive
     selective wakeups; legacy controllers still work during transition).
   - Option C touches every `Controller` subclass (~33 production classes across
     `yguilib`, `yvidtrim`, `guidemo`, plus unit-test controllers). Do not mix
     Option C into the same phase as Tier 1 or Tier 2.
2. **Keep pull-based coarse versions — do NOT add per-field observables:**
   - Consistent with `documentation/archive/gui-arc-review.md`
     (Section 2), models keep
     a single `ModelVersion` incremented by `edit()`/`commit()`, and views keep
     `assignIfChanged` + `Widget.update(scope)` verified by `UpdateChecker`.
   - `ModelStore` only tracks **which model instances committed**, not which
     fields changed. That keeps zero per-field callback overhead and preserves
     batching across multiple field edits in one `edit()`/`commit()`.
3. **Avoid hidden dependencies (no mandatory global service locator):**
   - Passing `ModelHandle!T` / `ModelReader!T` explicitly keeps data flow
     auditable and supports multiple instances of the same model type cleanly.
4. **Watch out for accidental `Model -> Model` cycles:**
   - Bounded convergence (`maxSyncPasses = 4`) plus a debug assertion listing
     the dirty model types/names turns silent infinite loops into immediate,
     actionable test failures.
   - Keep the existing `AGENTS.md` rule: setters must skip `edit()`/`commit()`
     when the value is unchanged.
5. **Preserve zero-CPU idle sleep and `UpdateChecker`:**
   - `ModelStore` never wakes the loop unless a model actually committed.
   - `pipeline.checkMissedUpdates(fMainWindow)` continues running on every step
     (including steps that skip rendering).
6. **Memory / GC discipline:**
   - `ModelStore` uses `ReusableArray` and `SmallBuffer` (from
     `yguilib.internal.allochelpers`), so steady-state event/timer/frame loops
     perform zero GC allocations.

---

## 6. Recommended Phased Execution Plan

Each phase is self-contained, testable via `run_verify.d --checks`, and leaves
the codebase cleaner even if later phases are deferred.

### Phase 1: Make `uisystem_impl.d` Explicit & Fix Loop Asymmetries (Low Risk)

1. Introduce `LoopStep` struct in `uisystem_impl.d`; unify `EventStepLists` and
   `EventBatchResult`; remove dead `lists.frameRan = false` in
   `runQueuedSteps()`.
2. Run guarded `flushUpdatesPhase(step)` both before and after timed work
   (`onTimer`/`onFrame`) so `Effects.update` behaves symmetrically in the same
   step (eliminating `applyTimedEffects` deferral to next step).
3. Make `Effects.quit` stop remaining callbacks uniformly in `update()`,
   `onTimer()`, and `onFrame()`.
4. Add `requestSystemUpdate()` on `WidgetSystemHost` (or direct
   `StateLookSystem` wakeup) and remove `makeNoRepeatUpdate()` from `PressMark`
   / `HoverMark` so mouse hover stops broadcasting to all controllers and
   composite views.
5. Rename `SystemEventResult.requestUpdateView` -> `requestPipelinePass`.
6. Extract internal `EventLoop` helper from `UiSystemImpl` and move the ~3,590
   lines of inline integration tests to `yguilib/internal/uisystem_test.d`.

### Phase 2: Introduce `ModelStore`, Ownership & Selective Wakeups (Medium Risk)

1. Add `yguilib.model_store` (`ModelStore`, `ModelSlotId`, `ModelHandle!T`,
   `ModelReader!T`, owner scopes: `system`, `app`, `controller`, `widget`).
2. Add `package(yguilib)` `fStore` / `fSlotIndex` back-link on `VersionedModel`
   so `commit()` marks the slot dirty automatically (and remains a no-op when
   `fStore is null` in isolated unit tests).
3. Wire automatic teardown into `UiSystemImpl`:
   - `releaseWidget(w)` -> `fModelStore.onWidgetReleased(w)`
   - `popController()` / new `removeController(c)` ->
     `fModelStore.onControllerRemoved(c)`
   - `unregisterWidgetSystem(s)` -> `fModelStore.onSystemUnregistered(s)`
4. Add bounded Phase 2 convergence (`maxSyncPasses = 4`, cycle assert in debug)
   and debug assertion preventing shared-model `commit()` during Phase 3 views.
5. Migrate `UiSystem`-owned models (`ThemeModel`, `UiSettingsModel`,
   `CommandStateModel`, `CommandBindingsModel`) and model-watching systems
   (`SwitcherSystem`, `TextEditSystem`, `PressActionSystem`) to `ModelStore`,
   removing `syncTheme()` special-casing and fixing `CommandStateModel` wakeups.

### Phase 3: Migrate Controls & Apps; Simplify `Controller` (Medium-High Risk)

1. Migrate the 10 standard composite controls (`registerStandardControls`) to
   subscribe their `WidgetView` entries via `ModelStore` (owned by each
   control's root `Widget`), eliminating `WidgetViewControllerBase.update()`
   unconditional `Effects.withView()` scans and `TabbedPanel.fUi` update hack.
2. Migrate `guidemo` pages and `yvidtrim` (`MainController` / `MainView`) to
   `ModelHandle!T` (writers) + `ModelReader!T` (views), removing `syncModels()`
   dual trackers and all 18 `requestUpdate()` calls in `guidemo`.
3. Once no callers rely on `Effects.update`, `Effects.view`, or `Effects.quit`:
   retire `Effects`, `HandleResult`, `AppEvent.Kind.update`, and
   `Controller.requestUpdate()`; simplify `Controller` to `bool handleEvent`,
   `void onModelsChanged`, `void onTimer`, `void onFrame` plus
   `UiSystem.requestQuit()`.
