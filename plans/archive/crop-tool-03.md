# Phase 3: Video Crop Overlay & Hint Popup

## Scope
Render the 40% transparent crop overlay on `videoViewport`, the thick
selection frame in interactive mode, and the hint popup over transport
controls.

## Changes
1. `source/yvidtrim/uitree/mainview.d`:
   - Add `MainEvents`: `cropMouseDown`, `cropMouseMove`, `cropMouseUp`.
   - Add `Widget cropOverlay` in `buildViewport` (anchored `0,0,0,0` over
     `videoViewport`, `visible(false)` by default, `CustomDraw` callback).
   - Add `Widget cropHintPopup` anchored at bottom over `transportBar`
     (`visible(false)` by default), showing `"Crop selection: drag frame
     sides/corners • Enter: Apply • Esc: Cancel"`.
   - Add helper `computeFittedVideoRect(RectF area, int vw, int vh)`
     matching `VideoFit.contain` so overlay drawing and mouse hit-testing
     share the exact same video rect math.
2. `source/yvidtrim/view.d`:
   - Provide `cropOverlay` `onDraw` state (current `CropRect`, source size,
     `cropSelectionActive`) and invalidate on model changes.
   - Draw 4 cropped-out strips with `ColorF(0, 0, 0, 0.40f)` when crop is
     enabled or `cropSelectionActive` is true.
   - When `cropSelectionActive` is true, draw thick border (`3px`) and
     edge/corner handles around the kept rect.
   - Show/hide `cropHintPopup` and toggle `cropOverlay.handleInput` based on
     `m.cropSelectionActive`.

## Verification
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
