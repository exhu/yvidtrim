---
name: debug-ui
description: >-
  Investigate and reproduce UI event-routing, visibility, layout, and rendering
  bugs in yguilib, yvidtrim, and guidemo. Use when debugging shortcut vs click
  discrepancies, missing or stale widgets on first open, swallowed or misrouted
  input events, focus/modal barriers, or single-frame vs multi-frame layout
  issues.
---

# UI Event & Pipeline Debugging (`debug-ui`)

This skill helps diagnose event-loop, visibility-culling, layout, and rendering
bugs across `yguilib`, `yvidtrim`, and `guidemo`. Use it alongside `gui-widget`
(which covers building and refactoring widgets/controllers).

## Core Helper Script

Inspect every `WidgetSystem` subclass in source order by pipeline phase,
priority, and context collection reads (`ctx.visibleWidgets`,
`ctx.unclippedWidgets`, `ctx.getPreLayoutWidgets`, `ctx.root`):

```bash
rdmd .agents/skills/debug-ui/scripts/inspect_pipeline.d
rdmd .agents/skills/debug-ui/scripts/inspect_pipeline.d --phase preLayout
rdmd .agents/skills/debug-ui/scripts/inspect_pipeline.d --phase capture
rdmd .agents/skills/debug-ui/scripts/inspect_pipeline.d --systems
rdmd .agents/skills/debug-ui/scripts/inspect_pipeline.d --json
```

Run this first instead of manually grepping system priorities across
`yguilib/source/yguilib/widgets/internal/`.

## Event Loop & Pipeline Reference

Each `UiSystemImpl.runEventLoopStep()` executes three phases in order:

```
Phase 1: Drain SDL & MessageBus events (up to 256 per step)
  |-- capture pass:    SystemPhase.capture (by capturePriority)
  |                    consumed -> stop (never reaches controllers or bubble)
  |-- controller pass: active controllers newest -> oldest
  |                    (raw input skipped while blocking InputContext active;
  |                     AppEvent.Kind.view always reaches controllers;
  |                     bool handleEvent(in AppEvent): true = consumed)
  |                    consumed -> stop
  +-- bubble pass:     SystemPhase.event (by priority)
  (unconsumed windowClose/appQuit -> requestQuit())

Phase 2a: Model convergence (bounded <= 4 passes; ModelStore dirty slots)
  |-- onModelsChanged() on subscribed controllers & systems
  +-- pipeline.runUpdatePhase() -> SystemPhase.update (only when
      requestSystemUpdate() is pending)

Phase 2b: Timers, then requested frames (+ guarded convergence pass)
  |-- due controller timers (void onTimer) & system timers
  |-- requested frames (void onFrame, WidgetSystem.onFrame)
  +-- if timed work committed models -> Phase 2a convergence same step

Phase 3: Presentation & render (WidgetSystemPipeline.updateAndRender)
  |-- ModelStore dirty view callbacks (fInPresentViews assert blocks
  |   registered model commits during presentation)
  |-- if needRender || root.isTreeDirty() || root.isTreeLayoutDirty():
  |     1. if preLayoutSystems, for each list that is empty or when
  |        treeLayoutDirty:
  |          ctx.unclippedWidgets = collectVisible(..., ignoreClip=true)
  |          ctx.visibleWidgets   = collectVisible(..., ignoreClip=false)
  |     2. SystemPhase.preLayout  (reads ctx.getPreLayoutWidgets(), i.e. the
  |          unclipped list; recollected after each system that sets
  |          ctx.unclippedDirty)
  |     3. if treeLayoutDirty || no cached visible:
  |          ctx.unclippedWidgets = collectVisible(..., ignoreClip=true)
  |          SystemPhase.layout   (LayoutSystem, VirtListSystem, ScrollSystem)
  |          clearTreeLayoutDirty
  |          fLastVisibleWidgets = collectVisible(..., ignoreClip=false)
  |          SystemPhase.postLayout (sees refreshed ctx.visibleWidgets)
  |     4. if root.isTreeDirty():
  |          SystemPhase.render -> renderer.flush() -> clearTreeDirty
  +-- window.swapBuffers()
```

Key collection difference (`collect_visible.d`):
- `ignoreClipChildren = false` (`ctx.visibleWidgets`): culls widgets whose
  `absRect` fails `Renderer.isOnScreenWithViewport` (including `width <= 0` or
  `height <= 0`) or lies outside a clipping ancestor.
- `ignoreClipChildren = true` (`ctx.unclippedWidgets`): includes every widget
  with `visible == true` regardless of current rect or clip bounds.

## Symptom -> Cause Playbook

### 1. Works via mouse click, broken via keyboard shortcut
- Clicking a button triggers `StateLookSystem` hover/press fades or
  hover-leave updates, which schedule a **second frame** and
  mask a Frame-1-only bug.
- Keyboard shortcuts (`CommandKeySystem`) fire a single discrete event with no
  button animation. Check what state is still missing or unpopulated at
  the **end of Frame 1** when all dirty flags are cleared.

### 2. Missing children or stale state on first open (works on 2nd open)
- Hidden layers (`dialogLayer`, `popupMenuLayer` in `ui_layers.d`) and
  `autoSize()` containers often start with `RectF(0, 0, 0, 0)` until their
  first `LayoutSystem` pass.
- Built-in `preLayout` systems iterate `ctx.getPreLayoutWidgets()`, which
  includes `0x0` and off-screen subtrees. A new or custom system that reads
  `ctx.visibleWidgets` in `preLayout` misses them: look for it with
  `inspect_pipeline.d --phase preLayout`.
- A `preLayout` system that shows, hides or adds widgets must set
  `ctx.unclippedDirty = true` (as `SwitcherSystem` and `DataSystem` do),
  otherwise later `preLayout` systems do not see the change in this frame.
  A system with a lower priority value has already run: it sees the new
  widgets only in the next frame.
- `ctx.visibleWidgets` is not refreshed during `preLayout`; it includes the
  revealed widgets from `postLayout` on.

### 3. Passes in unit tests, fails in the real app
- **`ModelReader` initial version trap**: `ModelReader` starts with
  `lastSeenVersion = 0` while `VersionedModel` starts at `1`. If a test opens a
  control before any convergence cycle has run, the first `WidgetView.update()`
  returns `true` (`0 != 1`) and forces an extra Frame 2 that never happens in
  the real app after startup.
- **Non-zero test rects**: Tests that assign an explicit `RectF(0, 0, w, h)` to
  a hidden container hide bugs of code that reads `ctx.visibleWidgets` before
  layout: with `createDialogLayer` the container is `0x0` and culled there.
- **Window startup events**: Offscreen/live SDL windows emit `windowExposed` /
  `windowResized` shortly after creation, which can trigger an extra frame if
  the test uses a delay timer instead of checking immediately after Frame 1.

### 4. Key or click swallowed / reaches wrong target
- Run `inspect_pipeline.d --phase capture` and check capture priorities
  (`AccessKey` `-300`, `PopupMenu` `-200`, `Focus` `-100`,
  `TextEdit`/`TextView` `0`, `KeyEvents` `1`, `KeyActivation` `2`,
  `CommandKey` `100`).
- Control keys (scroll keys, Ctrl+Tab) come from `KeyEvents` components:
  `KeyEventsSystem` runs in the capture pass (`keyEventsCapturePriority`, only
  `capturesFocused` around the focus) and after controllers (`-60`). Check
  `isActive`, the focus scope, and that the widget and `target` are visible and
  enabled.
- Check `InputContextStack`: `showDialog` pushes `dialogInputContext` with
  `blocksLower = true`, which blocks raw keyboard/mouse/gamepad events from
  reaching controllers (while `AppEvent.Kind.view` still reaches them).
- Check `Widget.handleInput` on overlay/backdrop widgets and z-order under
  `root` (`content | dialogLayer | popupMenuLayer | tooltipLayer`).

### 5. Layout or scroll feedback loop / missing repaint
- Check `WidgetUpdateScope`: `visuals` does not mark layout dirty; `layout`
  marks subtree layout dirty; `content` / `all` marks both.
- `ScrollSystem.postLayout` posts `scrollChanged` via `passViewEvent`, which is
  processed on the **next** event-loop step. If the receiving view controller's
  `updateView()` returns `false` and no widget was marked dirty, no Frame 2
  will render.

### 6. Control shows the old value until the next update
- A shared model was mutated during a Phase 3 view callback: `ModelStore`
  debug-asserts via `fInPresentViews` against registered model commits during
  presentation. Move the change to an event handler,
  `Controller.onModelsChanged()`, or a timer (see `gui-widget`).
- The view callback was not subscribed with `watchWidgetView` /
  `watchControllerView` on the model's `ModelSlotId`, or the controller was
  not subscribed with `watchController` to run `onModelsChanged()`.

## Single-Frame Repro Recipe

When writing a regression test for a visual/layout bug, reproduce real-app
conditions instead of letting timers or un-warmed readers hide it:

1. **Warm up first**: Run an initial convergence + `updateAndRender()`
   (with hidden dialogs/layers still at their real initial `RectF(0, 0, 0, 0)`)
   so all `ModelReader`s advance to `lastSeenVersion == 1`.
2. **Trigger via one discrete event**: Dispatch the exact `keyDown` or command
   event (not a timer that overlaps window-exposed events).
3. **Assert immediately after Frame 1**: Check child counts (e.g.
   `WidgetArrayComponent` children), `rect` dimensions, `visible` flags, and
   `pipeline.getLastVisibleWidgets()` right after the single `updateAndRender`
   pass—before any follow-up timer or mouse event runs.

## Runtime Diagnostics

- **Trace logs**: `SDL_LOGGING=app=trace ./_build/yvidtrim <file>` (or run via
  `build-and-test`'s `--run`).
- **UI/controller/layer dump**: `UiSystem.dumpInfo()` emits JSON of active
  input contexts, controller stack, registered widget views, and window info.
- **Live overlays**: `Alt+F12` toggles `DebugDraw` widget bounds; `F12` saves a
  screenshot via `ScreenshotController`.

## Options Reference (`inspect_pipeline.d`)

- `-p, --phase <name>`: Filter to one phase (`capture`, `event`, `update`,
  `preLayout`, `layout`, `postLayout`, `render`).
- `-s, --systems`: Flat table of all `WidgetSystem` subclasses.
- `-j, --json`: Structured JSON output.
- `-t, --include-tests`: Include mock systems inside `unittest` blocks.
- `-h, --help`: Display help and options.
