# Phase 1: Model, Commands & Re-encode Path

## Scope
Add crop state to `yvidtrim.model`, crop commands to `yvidtrim.commands`,
and `-vf crop=...` (+ optional `pad`) to `yvidtrim.reencode`.

## Changes
1. `source/yvidtrim/model.d`:
   - Add `CropRect` struct (`int x, y, w, h`) with helpers:
     - `isFullFrame(int vw, int vh)`
     - `clampToVideo(int vw, int vh)` (clamps `x` to `[0, vw - 1]`,
       `y` to `[0, vh - 1]`, `w` to `[1, vw - x]`, `h` to `[1, vh - y]`)
     - `hasOddDimensions()` (`(w & 1) != 0 || (h & 1) != 0`)
     - `proposedEvenSize()` (rounds up/clamps to even dimensions)
   - Extend `OptionsModel`: `cropEnabled`, `cropRect`, `sourceWidth`,
     `sourceHeight`, `cropPadEven`.
   - Extend `MainModel`: `cropSelectionActive`.
2. `source/yvidtrim/commands.d`:
   - Add checkable `crop` and `cropPadEven` commands to `YvidtrimCommands`
     (with `CommandInfo` entries and unit tests).
3. `source/yvidtrim/reencode.d`:
   - Extend `ReencodeRequest` with `cropEnabled`, `cropRect`, `cropPadEven`
     and fluent `withCrop(...)` / `withCropPadEven(...)`.
   - In `buildReencodePlan`: when `cropEnabled` and `mediaInfo.hasVideo()`,
     append `"-vf", "crop=w:h:x:y"` (plus `,pad=ceil(iw/2)*2:ceil(ih/2)*2`
     if `cropPadEven`).
   - Add unit tests for crop filter generation and pad filter option.

## Verification
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
