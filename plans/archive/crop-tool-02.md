# Phase 2: Options Dialog Crop UI

## Scope
Add the Crop section to the Options dialog in `yvidtrim.uitree.overlays`
and wire the new events in `yvidtrim.uitree.mainview` and `yvidtrim.view`.

## Changes
1. `source/yvidtrim/uitree/mainview.d`:
   - Add `MainEvents`: `cropSelectStart`, `cropXEdited`, `cropYEdited`,
     `cropWEdited`, `cropHEdited`.
2. `source/yvidtrim/uitree/overlays.d`:
   - Extend `OverlayWidgets` with `optionsCropCheckbox`,
     `optionsCropSelectBtn`, `optionsCropXEdit`, `optionsCropYEdit`,
     `optionsCropWEdit`, `optionsCropHEdit`, their `TextEditModel` trackers,
     `optionsCropWarnLabel`, and `optionsCropPadCheckbox`.
   - Build `buildCropSection` inside `buildOptionsOverlay`:
     - Row 1: `"Crop"` checkbox (`cmds.crop`) + `"Select..."` button.
     - Row 2: Four labeled `TextInputBuilder` fields (`X`, `Y`, `W`, `H`),
       never disabled when video exists.
     - Row 3: Inline warning label (hidden unless odd/tiny dimensions).
     - Row 4: `"Pad to even (pad filter)"` checkbox (`cmds.cropPadEven`).
   - Update `overlays.d` unit tests for new widgets.
3. `source/yvidtrim/view.d`:
   - Update `syncExportOptions(const OptionsModel opt)` to sync the four
     text fields, warning text/visibility, pad checkbox visibility/state,
     and disabled state when `!hasVideo`.

## Verification
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
