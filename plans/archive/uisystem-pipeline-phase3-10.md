# Phase 10: Documentation, Skills, `TODO.md`, & Final Verification

## Goal

Bring all project documentation, agent instructions, skill scripts, and
`TODO.md` into full alignment with the completed Phase 3 model-driven
architecture, and run full verification including binary smoke checks.

## Files to Modify

- `ARCHITECTURE.md` (must stay **under 300 lines**!)
- `AGENTS.md`
- `codestyle.md`
- `documentation/uisystem-pipeline-simplification.md`
- `TODO.md`
- `.agents/skills/gui-widget/SKILL.md`
- `.agents/skills/gui-widget/scripts/widget_scaffold.d`
- `.agents/skills/check/SKILL.md`
- `.agents/skills/debug-ui/SKILL.md`

## Implementation Details

### 1. `ARCHITECTURE.md` (< 300 lines)

- Update Section 2 ("Phase 2 Sync, Timers & Model-View-Controller Loop") to
  describe the final 2-invariant `EventLoop`:
  - Phase 1: `drainEventsPhase()` (`bool handleEvent(in AppEvent)`),
    unconsumed close/quit -> `requestQuit()`.
  - Phase 2: `flushUpdatesPhase()` (`ModelStore` bounded convergence <= 4
    passes -> `onModelsChanged()` on subscribed controllers & systems;
    `SystemPhase.update` only for `requestSystemUpdate()`), then
    `runTimedPhase()` (`onTimer`, `onFrame`), then guarded
    `flushUpdatesPhase()` for same-step timed convergence.
  - Phase 3: `presentPhase()` (`ModelStore` dirty view callbacks ->
    `pipeline.updateAndRender`).
- Mention `InputStateModel` (`ui.getInputState()`) and `WindowMetricsModel`
  (`ui.getWindowMetrics()`) alongside system models.
- Update "Idiomatic Patterns" ("Models" & "guidemo Page Wiring") to reflect
  `ModelHandle!T` (writers), `ModelReader!T` (read-only views), and
  `ModelStore` subscriptions (no `Effects.update`, `ModelTracker`, or
  `updateView()`).
- Verify line count & 80-col width:
  ```bash
  rdmd .agents/skills/check/scripts/check_line_length.d \
    -f --max-lines 299 ARCHITECTURE.md
  ```

### 2. `AGENTS.md` & `codestyle.md`

- `AGENTS.md` ("Observed UI state"):
  - Update `ModelTracker` -> `ModelHandle!T` (writers) and `ModelReader!T`
    (read-only views) managed by `ModelStore`.
  - Update `Controller.update()` -> `Controller.onModelsChanged()`; remove
    references to `updateView()`, `Effects.update`, `requestUpdate()`, and
    `Effects.view`.
  - Note `ModelStore`'s debug assertion blocking registered model commits
    during Phase 3 view callbacks and bounded convergence (4 passes).
- `codestyle.md`:
  - Replace `ref ModelTracker!M` example (around line 67) with
    `ModelHandle!M` / `ModelReader!M`.

### 3. Skills & Scaffold Scripts

- `.agents/skills/gui-widget/SKILL.md`:
  - Replace `ModelTracker`, `Effects.update`, `Effects.view`, `HandleResult`,
    `Controller.update()`, `updateView()`, and `super.handleEvent(ev)` guidance
    with `ModelHandle!T` / `ModelReader!T`, `ModelStore` (`registerShared`,
    `registerForWidget`, `watchController`, `watchWidgetView`),
    `bool handleEvent(in AppEvent ev)`, `void onModelsChanged()`,
    `void onTimer`, `void onFrame`, and `ui.requestQuit()`.
- `.agents/skills/gui-widget/scripts/widget_scaffold.d`:
  - Update the `--tier view` scaffold template to generate `ModelHandle!T` /
    `ModelReader!T`, `watchWidgetView`, and `bool handleEvent(in AppEvent ev)`
    (no `HandleResult`, `ModelTracker`, or `updateView()`).
  - Verify `--scaffold SampleControl --module yguilib.controls.sample
    --tier view --dry-run` outputs valid code.
- `.agents/skills/check/SKILL.md`:
  - Remove rule #13 (`handleEvent Falls Through to Super`) from the documented
    `check_style.d` rules list (matching Phase 09's removal in `check_style.d`).
- `.agents/skills/debug-ui/SKILL.md`:
  - Update the pipeline diagram and troubleshooting checklist to reflect
    `ModelStore` convergence, `onModelsChanged()`, `watchWidgetView`,
    `ModelHandle!T`/`ModelReader!T`, and `fInPresentViews` debug check
    (replacing `Effects.update`, `Controller.updateView()`, and
    `ModelTracker` notes).

### 4. `documentation/uisystem-pipeline-simplification.md` & `TODO.md`

- In `documentation/uisystem-pipeline-simplification.md`:
  - Update the top `> **Status:**` callout to record that **Phases 1, 2, and 3
    (Tiers 1-3) are implemented** via `plans/uisystem-pipeline-phase1.md`,
    `plans/uisystem-pipeline-phase2.md`, and `plans/uisystem-pipeline-phase3.md`
    (including `InputStateModel`, `WindowMetricsModel`, full `ModelTracker`
    retirement, and `Controller` contract collapse).
- In `TODO.md`:
  - Remove the completed item:
    `- implement phase 3 of @documentation/uisystem-pipeline-simplification.md
    (phases 1-2 done)`

### 5. Full Verification & Smoke Runs

Run each command cleanly:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
rdmd .agents/skills/build-and-test/scripts/run_verify.d \
  --run yvidtrim -- --version
rdmd .agents/skills/search-code/scripts/search_code.d --expect-none \
  --include-skills -e '\b(ModelTracker|HandleResult|makeNoRepeatUpdate)\b'
```
Also verify `dub build :helloworld --compiler=ldc2` (or via `run_verify.d`)
builds cleanly.
