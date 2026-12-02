# Phase 6: Main Resizable UI, Timeline & Shortcuts

Replace the placeholder `yvidtrim` app with the real resizable player UI,
timeline scrub bar, full keyboard shortcut dispatch, CLI startup probe, and
unexported-marks exit dump.

Read `.agents/skills/gui-widget/SKILL.md` and `codestyle.md` before writing
code. Key rules:
- Max 80 cols per line, 2-space indent, LF line endings, `{` on same line.
- Every widget in `WidgetBuilder` MUST have `.name("...")` and explicit sizing/
  geometry (`.fixedSize`, `.autoSize`, `.fractionHeight`, `.anchor*`).
- `*controller*.d` MUST NOT import `yguilib.app` or `yguilib.window`, and MUST
  NOT construct `new MainView(`. `handleEvent` MUST fall through to
  `super.handleEvent(ev)`. Classes calling `startTimer(` MUST call `stopTimer(`.
- No `get*`/`set*`, no consecutive caps (`Hud`, `Ui`, not `HUD`/`UI`), no
  default params, no `out` params, `<= 3` ctor args (`*Params`), `public:`/
  `protected:`/`private:` labels, scoped heavy `std.*` imports, <= 50 lines/fn.
- Do NOT run `git commit` in this subagent.

## Tasks

### 1. `source/yvidtrim/model.d`
- Replace placeholder `MainModel` with:
  - `enum OverlayKind { none, help, info, exportLog }`
  - Playback & media display fields: `hasVideo`, `playing`, `speed`,
    `positionUs`, `durationUs`, `frameDurationUs`, `markInUs`, `markOutUs`,
    `loopEnabled`, `filename`, `fullPath`, `statusMessage`.
  - Overlay & export fields: `activeOverlay`, `infoText`, `helpText`,
    `exportStatus`, `exportTitle`, `exportStepTitle`, `exportProgress`,
    `exportProgressText`, `exportFinished`.

### 2. `source/yvidtrim/uitree/timeline.d`
- `final class TimelineState`: `durationUs`, `markInUs`, `markOutUs`, `posUs`.
- `struct TimelineWidgets`: `root`, `scrollbar`, `markerOverlay`, `state`.
- `TimelineWidgets buildTimelineBar(UiSystem ui, Widget parent,
  ref ModelTracker!ScrollbarModel sbTracker)`:
  - Full-width 28 px container with `ScrollbarBuilder` (range `[0, maxMs]`,
    `dragEvent`, `changedEvent`) + `CustomDraw` painting `[In, Out]` highlight
    fill and In (green/cyan) + Out (amber/orange) vertical marker ticks aligned
    with the track bounds.
- Headless unit test verifying widget names and sizing components.

### 3. `source/yvidtrim/uitree/mainview.d`
- Replace placeholder layout with resizable `FlexContainer.column` root
  (default 1280x720; `Window.onResize` automatically resizes `root.rect`):
  1. Video Viewport (`fractionHeight(1.0f)`, `minHeight(1.0f)`, near-black bg):
     - `VideoSurface` (`VideoFit.contain`, `presentedEvent`, visible when
       `hasVideo && videoStream !is null`).
     - Centered `"No video"` `TextLabel` (visible when `!hasVideo`).
     - Top-left anchored HUD badge (visible when `speed != 0 && speed != 1` or
       `loopEnabled`).
  2. Timeline Scrub Bar (`buildTimelineBar`, fixed height 28 px).
  3. Info Strip (`flexRow`, `spaceBetween`, fixed height 24 px):
     - Left: timecode + frame + speed badge.
     - Center: `In ...  Out ...  (Dur ...)`.
     - Right: ellipsized filename label with `Tooltip.captionWhenTruncated()`.
  4. Transport Bar (`flexRow`, center, gap 6 px, fixed height 38 px):
     - `|<`, `<<`, `<|`, `Play`, `|>`, `>>`, `>|`, `In`, `Out`, `Loop`, `Info`,
       `?` using `ButtonBuilder` + `Tooltip.withText(...)`.
  5. Topmost `TooltipLayerBuilder` sibling anchored `0,0,0,0` to root.
- `makeMainViewWidgets(UiSystem ui, VideoStream stream,
  ref ModelTracker!ScrollbarModel sbTracker)` (`stream` documented `@nullable`
  for audio-only and headless unit tests).
- Headless unit tests verifying all widgets are named (`verifyAllNamed`) and
  sizing modes are valid.

### 4. `source/yvidtrim/view.d`
- `MainView` syncs `MainModel` to `MainViewWidgets` on `update()`:
  - Video surface vs `"No video"` visibility (`WidgetUpdateScope.layout`).
  - HUD badge caption/visibility, timecode/marks/filename captions.
  - Play/Pause caption (`"Pause"` / `"Play"`).
  - Loop button visual toggle using `applyButtonRestColors` (muted neutral OFF
    vs accent active ON, caption `"Loop"` / `"Loop: ON"`).
  - Updates `TimelineState` (`WidgetUpdateScope.visuals`) and `ScrollbarModel`
    (when not actively dragging).
- Headless unit tests verifying widget sync, `"No video"` toggle, and Loop
  visual state.

### 5. `source/yvidtrim/controller.d`
- `struct MainControllerParams`: `ui`, `modelTracker`, `scrollbarTracker`,
  `view`, `shuttle`, `mediaInfo`, `keyframes`, `session` (`@nullable`),
  `explicitOutput`, `overwrite`.
- `final class MainController : DefaultController`:
  - `this(ref MainControllerParams params)` (`assert` non-nulls, `invariant`).
  - All Section 10 shortcuts: `Space`, `J`, `K`, `L`, `K+J`/`K+L` tap & hold,
    `[`/`]`, `Left`/`Right`, `Shift+Left`/`Shift+Right`, `Home`/`End`,
    `i`/`o`, `Shift+I`/`Shift+O`, `Shift+L`, `Enter` (dump `SmartCutPlan`
    to `stdout` + flush + `shuttle.markExported()`), `q` (quit). Explicitly
    leave `v` unhandled (`HandleResult.nothing, false`).
  - Transport & timeline view events (`videoPresentedEvent`, `videoEosEvent`,
    timeline drag/seek, button clicks).
  - Zero-CPU idle timers:
    - Shuttle timer (60 ms repeat) active only when `shuttle.needsShuttleTimer`.
    - Dwell timer (250 ms oneShot) for `K+J`/`K+L` hold detection.
    - Audio-only UI refresh timer (33 ms repeat) active only while playing in
      audio-only mode.
    - All timers stopped immediately when idle and in `onPop()`.
  - `onPop()`: stops all timers, closes `PlayerSession` if non-null.
  - `bool shouldDumpOnExit() const` and `string formatExitDump() const`.
- Headless unit tests covering shortcuts (including `v` unused), K+J/L tap/hold,
  marks auto-swap, loop toggle, `Enter` export mark tracking, and exit-dump.

### 6. `source/yvidtrim/app.d` & `meson.build`
- Parse CLI args (`-o`/`--output`, `-y`/`--overwrite`, `-h`/`--help`, exactly
  one `<media-file>`). Print usage and exit 0 on `-h`/`--help`; clear stderr
  diagnostic and exit 1 on bad args or probe failure (or no video/audio).
- Init SDL audio (`yvidtrim_sdl3_audio_init` + `yvidtrim_sdl3_audio_quit`),
  register `TooltipSystem`, `registerScrollbars`, `registerVirtList`.
- Open `PlayerSession`, build `ShuttleController`, `MainView`, `MainController`,
  run `app.run()`.
- After `app.run()`, if `controller.shouldDumpOnExit()`, print exit-dump notice
  and commands to `stdout`.
- Add `'source/yvidtrim/uitree/timeline.d'` to `yvidtrim_lib_src`.

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks --audit-widgets
```
