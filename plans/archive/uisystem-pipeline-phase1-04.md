# Phase 04: Docs, `ARCHITECTURE.md`, `TODO.md` & Final Verification

## Objective

Synchronize project documentation and `TODO.md` with the completed Phase 1
pipeline simplification, and perform final build, test, and smoke-run
verification across all targets.

## Scope & Files

- `ARCHITECTURE.md` (must remain strictly under 300 lines!)
- `documentation/uisystem-pipeline-simplification.md`
- `TODO.md`
- `plans/uisystem-pipeline-phase1.md` (status table)

## Detailed Steps

### 1. Update `ARCHITECTURE.md`

- Under `Directory & Package Topology` (`yguilib/source/yguilib/internal/`):
  add `event_loop` alongside `UiSystemImpl`, `controller_stack`, `frame_clock`.
- Under `Primary Data Flows` section 2 (`Phase 2 Sync, Timers &
  Model-View-Controller Loop`):
  - Reflect `EventLoop` orchestration, symmetric pre/post-timed `update()`
    flush (so `onTimer`/`onFrame` `Effects.update` run in the same step), and
    system-only `requestSystemUpdate()` (hover/press wakes `StateLookSystem`
    without broadcasting to controllers).
- Verify `ARCHITECTURE.md` stays under 300 lines and <= 80 chars/line:
  ```bash
  rdmd .agents/skills/check/scripts/check_line_length.d \
    -f --max-lines 299 ARCHITECTURE.md
  ```

### 2. Update `documentation/uisystem-pipeline-simplification.md`

- Add a brief status note near the top (or on the Phase 1 section) recording
  that **Phase 1 is implemented** by `plans/uisystem-pipeline-phase1.md`
  (phases 01-04), noting any minor naming/API adjustments made during
  implementation, while Phases 2 and 3 remain proposed.

### 3. Update `TODO.md`

Update line 1 of `TODO.md`:
- Change `- implement @documentation/uisystem-pipeline-simplification.md` to
  record Phase 1 done and Phases 2-3 remaining (e.g., `- implement phases 2-3
  of @documentation/uisystem-pipeline-simplification.md (phase 1 done)`).

### 4. Final Verification & Smoke Runs

1. Run full static checks + C tests + D builds & unit tests:
   ```bash
   rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
   ```
2. Smoke-test built binaries (non-interactive / quick exit flags as supported,
   e.g. `--version` or `--help` via `run_verify.d --run`):
   ```bash
   rdmd .agents/skills/build-and-test/scripts/run_verify.d \
     --run yvidtrim -- --version
   ```
3. Mark all phases `Done` in `plans/uisystem-pipeline-phase1.md`.
