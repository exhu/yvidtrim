# Phase 1: yguilib zoomable video and pinch events

Overview: `plans/zoom-mode.md`. Read `AGENTS.md` and `codestyle.md` first.
`yguilib` must not depend on the apps. Do not commit.

## 1. Zoomable video
- `yguilib/source/yguilib/widgets/video_comp.d`: add `VideoFit.zoom`;
  `VideoSurface.zoom` (float, logical units per display pixel, default 1) and
  `VideoSurface.center` (PointF, normalized video point shown at the middle of
  the content rect, default 0.5/0.5).
- Move the math of `WidgetPainterSystem.fitRect`
  (`widgets/internal/widget_painter.d`) into one public pure function in
  `video_comp.d` that also handles `zoom`: on an axis where the video is
  larger than the area, position from `center` and clamp so no gap appears; on
  an axis that fits, center it. yvidtrim will use it for its crop overlay and
  pan math, so it must be the single source of the video rect.
- `drawVideoSurface`: pass zoom/center; in zoom mode snap the rect origin to
  physical pixels (`Renderer.getTotalScaling()`), so 100% is sharp.
- A change of zoom/center is applied by the owner via
  `widget.update(WidgetUpdateScope.visuals)`.

## 2. Pixel scale
`UiSystem.getPixelScaling()`: physical pixels per logical unit, from
`Renderer.getTotalScaling()`; 1.0 headless. Find how mouse coordinates relate
to logical units (`Window.setUnitsScaling`) and keep it consistent.

## 3. Pinch event
- `yguilib/yguilib-clibs/yguilib_sdl3.[ch]` and `yguilib/clibs/sdl3.d` (use
  the `wrap-c-lib` skill): forward `SDL_EVENT_PINCH_BEGIN/UPDATE/END`
  (`event.pinch.scale` is the ratio since the last update) and
  `SDL_EVENT_FINGER_DOWN/MOTION/UP/CANCELED`, the latter only for
  `SDL_TOUCH_DEVICE_DIRECT` devices, converted from normalized to window
  coordinates like mouse coordinates. SDL 3.4.10.
- New `yguilib/source/yguilib/events/internal/touch_pinch.d`: pure two-finger
  recognizer (per touch device) giving scale ratio since the last update,
  centroid and centroid motion. A third finger is ignored; lifting one of the
  two ends the gesture.
- `AppEvent.Kind.pinch` (scale, position, has-position flag, centroid
  motion). Handle it in every `final switch` over kinds/SDL types.
- `MouseEvent.pinch` view event id; add `pinchScale` to
  `MouseEvent.AppEventViewValue` (`ViewPayload` limit is 40 bytes); relX/relY
  carry centroid motion. `WidgetBuilder.onPinch(id)` makes the widget
  hittable.
- Route in `widgets/internal/input_system.d` like the mouse wheel (hit test,
  bubble to the nearest handler, blocked by dialogs, persistent capture).
  Touchpad pinch has no position: use the last mouse position.
- Touch still produces SDL's emulated mouse events from the first finger;
  leave that as is (the app cancels its drags on pinch).

## Done when
Unit tests cover the rect function, recognizer, SDL event conversion and
input routing, and
`SDL_VIDEODRIVER=offscreen timeout 900 rdmd
.agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
Never run tests on the live desktop (GL tests crash KWin).
