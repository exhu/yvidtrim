# Phase 2: yvidtrim zoom, pan, scrollbars

Overview and behaviour: `plans/zoom-mode.md` (follow it exactly). Read
`AGENTS.md` and `codestyle.md` first. Needs phase 1: `VideoFit.zoom`,
`VideoSurface.zoom/center`, the public video rect function in
`yguilib.widgets.video_comp`, `UiSystem.getPixelScaling()`,
`WidgetBuilder.onPinch` and `MouseEvent...pinchScale`. Do not commit.
The `gui-widget` skill applies.

All paths under `source/yvidtrim/`.

- New `zoom.d`, pure and unit-tested: state (fit flag, scale in physical
  pixels per display pixel, normalized center), effective fit scale, ladder
  step, zoom around an anchor point, pan by a logical delta, scrollbar layout
  (showing one bar may force the other).
- Display size is `(sourceWidth * sourceSar.ratio(), sourceHeight)` of
  `OptionsModel` (already upright).
- `model.d`: `MainModel` holds the zoom state, viewport size and pixel scale.
  Setters skip `edit()`/`commit()` when unchanged.
- `commands.d`, `assets/yvidtrim/key_bindings.json`: `zoomActual` ("1"),
  `zoomFit` ("2"), `zoomIn` ("=", "Shift+=", "+", "Keypad +"), `zoomOut`
  ("-", "Keypad -"); zoom in/out repeat. Help dialog rows in
  `uitree/overlays.d`.
- `uitree/mainview.d`:
  - wheel, pinch, mouse down/drag/up (cursor capture) on `videoViewport`;
    also drag on `cropOverlay` (its `mouseMove` stops outside the widget).
  - horizontal and vertical scrollbars (`ScrollbarBuilder`, used in
    `uitree/timeline.d`), not focusable (the main view has no focusable
    widgets).
  - viewport size: a child anchored to fill the viewport with a
    `ScrollableArea` and `scrollChangedEvent`; with no children it only
    reports size changes.
  - `computeCropOverlayGeometry` uses the yguilib rect function (remove
    `computeFittedVideoRect`); `CropOverlayState` carries fit/zoom/center;
    clip the overlay drawing to its area.
- `view.d`: push zoom/center to the surface and overlay, scrollbar metrics
  and visibility, anchor insets of the video switcher and overlay so the bars
  do not cover the video.
- `controller.d`: commands, wheel (around the pointer), pinch (continuous,
  plus centroid motion as pan), pan drag (left or middle; in crop mode left
  only outside the crop rect), scrollbar events, viewport and display-scale
  changes. A zoom change or pinch ends an active crop or pan drag; a pinch
  also restores the crop rect the first finger moved.

## Done when
Unit tests cover zoom math, key bindings, and controller zoom, pan and crop
drag while zoomed, and
`SDL_VIDEODRIVER=offscreen timeout 900 rdmd
.agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
Then take offscreen screenshots (`debug-ui` skill) at 1280x720 and 800x480:
fit, 100%, zoomed with both scrollbars, crop mode zoomed. Look at them.
Never run tests or the app on the live desktop.
