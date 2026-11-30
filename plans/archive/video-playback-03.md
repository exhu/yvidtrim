# Phase 03: VideoSurface component + VideoSystem

Part of `plans/video-playback.md` (read its "Shared Rules" and "Notes").
Background: `documentation/video_playback_design.md` sections 4 and 5.
Depends on phase 01 (`yguilib.video.frame`, `.frame_queue`, `.clock`) and
phase 02 (`yguilib.render.video_texture.VideoTexture`,
`Renderer.createVideoTexture`, `Renderer.drawVideo`).

Use the `gui-widget` skill for the component, system and builder
conventions. Read first:
- `widget/system.d`
- `widget/package.d` (`WidgetComponents` built-in fields)
- `widget/virtlist_components.d`
- `widget/internal/virtlist_system.d` (how a system finds and tracks its
  components, timers and `onWidgetReleased`)
- `widget/internal/widget_painter.d`
- `internal/uisystem_impl.d` (how `ButtonSystem` is registered)
- `events/package.d` and `events/builder.d` (`ViewAppEventBuilder`, user
  events)
- `widget/test_fixture.d`

Phase 01 API notes: `popDue(now)`, `popFirst()` and `peekNextPts()` return
`Nullable` (no `out` params; caller owns a returned frame); release
callbacks run under the queue lock; `SystemClock` has one ctor plus
`nowUsSource(dg)` for tests. Codestyle forbids `out` params and multiple
ctors: adapt signatures below accordingly.

## 1. widget/video_components.d (module `yguilib.widget.video_components`)
- `enum VideoFit { contain, cover, stretch }`.
- `final class VideoSurface : WidgetComponent`:
  - `this(VideoFrameQueue queue, MediaClock clock)`: both non-null
    (assert, invariant).
  - Public fields: `VideoFit fit = contain`, `ColorF letterbox` (black),
    `string presentedEventName` (null means no event).
  - Read-only: `queue()`, `clock()`, `long shownPtsUs()`, `int
    videoWidth()`, `int videoHeight()`, `bool hasFrame()`.
  - `void clockChanged()`: bumps `clockVersion`. The client calls it after
    pause, resume or seek.
  - `package(yguilib)` state: `VideoTexture tex`, `VideoFrame pending`,
    `bool hasPending`, `TimerId timer = invalidTimerId`, `uint
    seenClockVersion`, status fields, and the field below with exactly
    this doc comment:

    ```d
    /// Generation of the last presented frame. A newer queue generation
    /// means a seek is pending: its first frame is shown at once,
    /// ignoring pts and pause.
    uint seenGeneration;
    ```
- Free function `void notifyVideoClockChanged(Widget w)`: asserts that `w`
  has a `videoSurface`, calls `clockChanged()`, then
  `w.update(WidgetUpdateScope.visuals)`.

## 2. WidgetComponents
Add a built-in field `VideoSurface videoSurface;` (with an import like
`virtList`). Make sure `release()` and clearing components still work, and
that there are no import cycles.

## 3. widget/internal/video_system.d: `final class VideoSystem`
- Add `enum int videoSystemPriority = -10;` to `WidgetSystem`.
- Phases: `event | preLayout | render`.
- Tracking: keep known surfaces (Widget mapped to state) discovered the
  way `VirtListSystem` discovers its components. If that relies on
  visible widgets, scan `ctx.visibleWidgets` in render, plus any widget
  already known. `onWidgetReleased`: stop the timer, `tex.destroy()`,
  release `pending`, clear `queue.onWake`, forget the widget.
  `onUnregister` and `onWindowClosed` clean up the same way.
- On first sight, set `queue.onWake` to a nothrow delegate that sends an
  AppEvent to this system through `host.sendAppEvent`, which is
  thread-safe: for example a view event with a private event name and
  the widget. Check that it can't reach user controllers as noise; the
  system should consume it in `handleEvent`. Wrap the send in try/catch
  so the delegate stays nothrow.
- `handleEvent(wake)`: `queue.clearWakePending()`, then `schedule(w)`;
  consume the event.
- `preLayout`: for each known surface whose `clockVersion` changed, call
  `schedule`.
- `schedule(w)`:
  1. If `queue.generation != seenGeneration`, take `popFirst` into
     `pending`, replacing and releasing an older pending frame.
  2. Otherwise, if the clock isn't paused, take `popDue(clock.nowUs())`.
  3. If a frame arrived, `w.update(WidgetUpdateScope.visuals)`.
  4. Stop the old timer. If the clock runs and `peekNextPts` succeeds,
     start a one-shot timer for `max(1, (next - now) / 1000)` ms. If the
     clock runs and the queue is empty, start no timer: the wake will
     come. If paused, start no timer.
- `onTimer(id)`: map it to the widget, then `schedule`.
- `render` (runs before the painter): for each known, visible surface with
  `hasPending`:
  - create `tex` lazily via `ctx.renderer.createVideoTexture()`
  - `tex.present(pending)`, update `seenGeneration`, the status fields
    and `hasPending`
  - if `presentedEventName` is set, `host.sendAppEvent` with a view event
    of that name from the widget, with `value[0] = cast(ulong) pts` and
    `value[1] = generation`.

  Non-visible surfaces with pending frames: release the frame (still
  update `seenGeneration`) without uploading. A null renderer (headless
  tests) behaves the same, so the logic stays testable.
- Register it as a built-in system in `UiSystemImpl` next to
  `ButtonSystem`. Update the doc/tests that count built-in systems, if
  any.

## 4. Painter
In `WidgetPainterSystem.drawWidget`, after the background and before the
content clip and text label: if `components.videoSurface` has a `tex`
with a frame, fill the content rect with `letterbox`, then call
`r.drawVideo(tex, fitted, RectF(0, 0, w, h), white)` under the content
clip. Add a pure `static RectF fitRect(in RectF area, int vw, int vh,
VideoFit fit)` with a unittest: contain letterboxes and pillarboxes,
cover fills and overflows (clipped), stretch equals the area, and a zero
video size returns the area.

## 5. Builder
If `WidgetBuilder` has fluent setters for built-in components, add
`videoSurface(VideoFrameQueue, MediaClock)` (and optionally
`videoPresentedEvent(name)`). Follow the `gui-widget` skill.

## Tests
Headless, using `WidgetFixture` or `makeHeadlessUiSystem` where possible,
and a fake `MediaClock` (a test class with a settable `now` and
`paused`):
- While paused, a generation change via `queue.flush()` and a push makes
  `schedule` take the first frame regardless of pts, and no timer starts.
- While running, the timer interval equals the next pts minus now (in
  ms), with a minimum of 1.
- An empty queue while running starts no timer; the wake event triggers
  `schedule`.
- Late frames are dropped (release counter).
- The presented event carries `[pts, generation]`.
- Releasing the widget releases `pending`, stops the timer and clears
  `onWake`.
- `fitRect` cases.
- A GL test (style of phase 02 tests or `render/package_test.d`): a
  widget with a `VideoSurface` and a solid-colour I420 frame, painted, and
  `readPixels` shows the video colour inside and the letterbox colour
  outside.

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.

## Report
Summarise the API as built and any deviations in a few lines, and append
the deviations to "Notes" in `plans/video-playback.md`.
