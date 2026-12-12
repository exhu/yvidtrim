# Phase 4: Controller Logic, Interactive Selection & Verification

## Scope
Implement crop option handling, field validation/clipping/auto-reset,
interactive drag selection (`Enter`/`Esc`), `TODO.md` cleanup, and
comprehensive unit tests.

## Changes
1. `source/yvidtrim/controller.d`:
   - Initialize `OptionsModel.sourceWidth`/`sourceHeight` and `cropRect`
     from `fMediaInfo.primaryVideo()`.
   - `toggleCrop()` / `toggleReencode()` / `toggleCropPadEven()`:
     - Checking `Crop` enables `Re-encode`.
     - Unchecking `Re-encode` unchecks `Crop`.
     - Disable `cmds.crop` and `cmds.cropPadEven` when `!hasVideo()`.
   - `handleCropFieldEdited(axis, text)`:
     - Parse int (revert on invalid), clamp to video bounds, reset
       `cropEnabled = false` if equal to full frame `(0, 0, vw, vh)`.
   - Interactive crop selection mode:
     - `startCropSelection()`: snapshot crop state, close Options, set
       `cropSelectionActive = true`.
     - Mouse down/move/up on `cropOverlay`: hit-test edges, corners, and
       interior; drag to resize/move clamped to `(0, 0, vw, vh)`.
     - Key handling when `cropSelectionActive`: `Enter` confirms (sets
       `cropEnabled = !isFullFrame`, enables `reencode` if cropped) and
       reopens Options; `Esc` restores snapshot and reopens Options.
   - `buildCurrentExportPlan()`: pass `cropEnabled`, `cropRect`,
     `cropPadEven` to `ReencodeRequest`; force re-encode path if
     `cropEnabled`.
   - Add controller unit tests for all behaviors above.
2. `TODO.md`: remove the completed crop tool item.
3. `ARCHITECTURE.md`: update only if module/data-flow changes warrant it.

## Verification
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
- Create walkthrough artifact summarizing changes and verification.
