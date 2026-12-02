# Review: `source/guidemo/pages/video_page.d`

- **File:** `source/guidemo/pages/video_page.d`
- **Commit:** `d55c2bd45efe8837ae1f97f4ab7d6b288d5e5a08`

## Findings

### 1. `progressTracker` mutated in Phase 3 (`updateView`) (`Medium-High`)

- **Lines:** `145-148`, `225-232` (and `VideoPageTrackers` at `38-61`)
- **Problem:** `progressTracker` (`ModelTracker!ScrollbarModel`) is owned
  privately by `VideoPage` and mutated inside `syncWidgets()` during
  `VideoPageController.updateView()`.
  In `source/guidemo/guidemoapp.d` (`128`, `234`),
  `ScrollbarWidgetViewController` is pushed before `VideoPageController`.
  In `yguilib/source/yguilib/internal/uisystem_impl.d` (`536-542`), Phase 3
  iterates `dirtyViews` oldest-to-newest:

```
Phase 3: runPhase3Render() [oldest-to-newest]
  1. ScrollbarWidgetViewController.updateView() -> progressTracker unchanged
  2. VideoPageController.updateView()
       -> VideoPage.update() -> syncWidgets() -> commits progressTracker
  (no further update scheduled)
```

  During continuous playback the thumb lags by one cycle. When playback stops
  on that update (pausing on the final `videoPresented` frame at EOS, or
  ending a thumb drag whose position was clamped by `VideoTransport`), no
  subsequent `Result.update` event fires and the scrollbar thumb/arrow states
  remain stale until an unrelated model update occurs.
- **Fix:** Match `scrollbars_page.d` (`39-61`) and `tabcontrol_page.d`
  (`44-65`): move `ModelTracker!ScrollbarModel progress` into
  `VideoPageTrackers` and update it in `VideoPageController.syncModel()`
  during Phase 1/2.

### 2. Progress bar `max` (`60_000` ms) exceeds last frame PTS (`Medium`)

- **Lines:** `145-148`
- **Problem:** Both `VideoTransport.lastFramePtsUs`
  (`yguilib/source/yguilib/video/transport.d:128-130`) and
  `SyntheticFrameSource.next` (`source/guidemo/pages/video_producer.d:98-100`)
  treat `durationUs` as exclusive (`durationUs - 1_000_000 / fps` =
  `59_960_000` us at 25 fps). Because `ScrollbarModel` uses
  `.withRange(0, m.durationUs / 1000)` (`60_000`):
  - At the last frame (`59_960` ms), `val < effMax` remains true in
    `scrollbars.d` (`832-836`), so the `>` arrow button never disables at EOS.
  - Clicking `>` at the last frame emits `videoSeekEvent(60_000)`, which
    `VideoTransport.seekTo` clamps back to `59_960_000` us after unnecessarily
    flushing `VideoFrameQueue` and re-seeking the producer.
- **Fix:** Set the scrollbar upper bound to the last frame's millisecond PTS,
  e.g. `max(0L, (m.durationUs - 1_000_000 / m.fps) / 1000)`.

### 3. Unused `void visible(bool)` setter & style warning (`Low`)

- **Lines:** `205-216`
- **Problem:** `check_style.d` reports:
  `video_page.d:214:1: [warning] Overloaded function 'visible' (previously`
  `declared on line 206).`
  Page visibility is managed solely via `syncPageShellView` on
  `page.rootWidget()` (`video_controller.d:60-64`, `102`), so
  `void visible(bool)` is dead code.
- **Fix:** Remove `void visible(bool)` and retain only `bool visible() const`,
  matching `knob_page.d` (`87-89`), `simple_button_page.d` (`127-129`), and
  `canvas_page.d` (`139-141`).

### 4. Minor cleanups & contracts (`Low`)

- **Unconsumed initial model version in constructor (`143`, `158`):**
  `ModelTracker.from` leaves `lastSeenVersion == 0` while `fModelVersion == 1`.
  Calling `syncWidgets()` directly instead of `update()` leaves
  `lastSeenVersion == 0`, causing the first `update()` call to re-run
  `syncWidgets()` even if the model has not changed.
- **`infoCard` stored as an instance field (`156-157`, `321`, `388`):**
  `infoCard` is only used during construction to parent the mirror widgets
  (and is omitted from `invariant`), whereas `buildPlayerSection` keeps `card`
  local. Returning `Widget` from `buildInfoSection()` and passing it to
  `buildMirrorView(Widget infoCard)` avoids storing an unused widget reference.
  `assert(ui !is null);` can also be added to `invariant` (`161-168`).
- **Preconditions on `timecodeFromFrames` (`102-114`):**
  Public `timecodeFromFrames` documents `fps (> 0)` and assumes `frames >= 0`
  (negative `frames` formats negative components like `00:00:-1:-1`), but
  unlike `formatTimecode` (`92`), does not `assert(fps > 0)` or
  `assert(frames >= 0)`.

## Positive Notes

- Clean `VideoStream` sharing between `videoSurface` (with
  `videoPresentedEvent`) and the tinted `videoMirror` view (without event),
  exercising single-upload multi-view presentation.
- Appropriate `WidgetUpdateScope` usage (`content` for captions, `visuals` for
  `VideoSurface.fit`), non-null constructor assertions, and headless `unittest`
  coverage (including `verifyAllNamed`).
- Zero violations on 80-column line length, null-safety, and `gui_widget.d`
  audits.
