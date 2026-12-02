# Phase 04: UI Controls, `M`/`F`/`V`/`Esc`, Timecode Overlay, Docs & `TODO.md`

Read `codestyle.md` before writing code. Do NOT run `git commit` in this phase;
implement all changes, add unit tests, and run the verification commands below.

## Constraints
- Max 80 cols per line, 2-space indent, `<= 50` lines per function.
- `source/yvidtrim/controller.d` MUST NOT import `yguilib.window` or
  `yguilib.app` (use `uiSystem.isFullscreen()` / `uiSystem.fullscreen(...)`).
- `ARCHITECTURE.md` must stay strictly under 250 lines.

## Tasks

### 1. `source/yvidtrim/model.d`
- Add:
  ```d
  enum ViewportUiMode {
    full,
    videoOnly,
    videoTimeTopLeft,
    videoTimeBottomRight,
  }
  ```
- Add to `MainModel`:
  - `bool muted;`
  - `bool fullscreen;`
  - `ViewportUiMode viewportUiMode = ViewportUiMode.full;`

### 2. `source/yvidtrim/uitree/mainview.d`
- Add view event constants:
  - `enum transportMuteEvent = "yvidtrimMute";`
  - `enum transportFullscreenEvent = "yvidtrimFullscreen";`
- Add `enum muteOnColors = WidgetColors(ColorF(0.58f, 0.20f, 0.20f, 1.0f),
  ColorF(0.88f, 0.36f, 0.36f, 1.0f), ColorF(1.0f, 1.0f, 1.0f, 1.0f));`.
- Add `Widget videoTimecodeOverlay;`, `Widget muteButton;`,
  `Widget fullscreenButton;` to `MainViewWidgets`.
- In `buildViewport`: add `videoTimecodeOverlay` as a child of `videoViewport`:
  - `name("videoTimecodeOverlay")`, `autoSize()`, `anchorLeft(12.0f)`,
    `anchorTop(12.0f)`, `paddingVh(4.0f, 8.0f)`,
    `bg(ColorF(0.0f, 0.0f, 0.0f, 1.0f))`, `text("")`,
    `textColor(ColorF(1.0f, 1.0f, 1.0f, 1.0f))`, `fontSize(15.0f)`,
    `ellipsis(false)`, `visible(false)`.
- In `addUtilityButtons(UiSystem ui, Widget bar, ref MainViewWidgets widgets)`:
  add `btnMute` (`"Mute"`, `58.0f`, `transportMuteEvent`, `"Toggle sound mute
  (M)"`) and `btnFullscreen` (`"Full"`, `48.0f`, `transportFullscreenEvent`,
  `"Toggle fullscreen (F)"`) before `btnInfo` and `btnHelp`, storing handles in
  `widgets.muteButton` and `widgets.fullscreenButton`.
- Update `mainview.d` unittest to verify the new widgets exist, are named, and
  `videoTimecodeOverlay` starts hidden.

### 3. `source/yvidtrim/view.d`
- Add `assert`s for `videoTimecodeOverlay`, `muteButton`, and `fullscreenButton`
  in `invariant`.
- Add `syncViewportUiMode(const MainModel m)`:
  - `const bool showChrome = (m.viewportUiMode == ViewportUiMode.full);`
  - `updateVisibility` on `fWidgets.timeline.root`, `fWidgets.infoStrip`, and
    `fWidgets.transportBar` with `showChrome`.
  - `const bool showTc = m.viewportUiMode == ViewportUiMode.videoTimeTopLeft ||
    m.viewportUiMode == ViewportUiMode.videoTimeBottomRight;`
  - `updateVisibility(fWidgets.videoTimecodeOverlay, showTc);`
  - When `showTc`:
    - Format caption with `formatVideoOverlayTimecode(posClamped, fd,
      m.playing)`: `formatTimecodeUs(posClamped, fd)` if `m.playing`, else
      `formatTimecodeUs(posClamped, fd) ~ " stopped"`.
    - Update `Anchor` on `videoTimecodeOverlay`:
      - `videoTimeTopLeft`: `left = 12.0f`, `top = 12.0f`, `right.nullify()`,
        `bottom.nullify()`.
      - `videoTimeBottomRight`: `left.nullify()`, `top.nullify()`, `right =
        12.0f`, `bottom = 12.0f`.
      - Call `fWidgets.videoTimecodeOverlay.update(WidgetUpdateScope.layout)` on
        corner change.
- Update `syncHudBadge(const MainModel m)`:
  - Visible only when `m.viewportUiMode == ViewportUiMode.full && (showSpeed ||
    m.loopEnabled || m.muted)`.
  - `formatHudText(m.speed, showSpeed, m.loopEnabled, m.muted)` joins active
    tokens (`formatSpeedTag`, `"LOOP"`, `"MUTED"`) with `"  "`.
- Update `syncButtons(const MainModel m)`:
  - Track `fMuteColorsSynced`/`fAppliedMute` and
    `fFullscreenColorsSynced`/`fAppliedFullscreen` like `fLoopColorsSynced`.
  - `muteButton`: caption `m.muted ? "Muted" : "Mute"`, rest colors `m.muted ?
    muteOnColors : loopOffColors`.
  - `fullscreenButton`: caption `m.fullscreen ? "Full: ON" : "Full"`, rest
    colors `m.fullscreen ? loopOnColors : loopOffColors`.
- Add unit tests in `view.d` for `MUTED` badge, `Mute`/`Full` buttons, all 4
  `ViewportUiMode` states, `"stopped"` vs playing text, corner anchor swap, and
  modal overlays remaining visible regardless of `viewportUiMode`.

### 4. `source/yvidtrim/uitree/overlays.d` & `source/yvidtrim/controller.d`
- Update `helpShortcutsText()` in `overlays.d` to document `M`, `F`, `V`, `Esc`
  (fullscreen exit when no overlay is open), and transport bar buttons.
- In `source/yvidtrim/controller.d`:
  - In `handleEvent`: handle `AppEvent.Kind.windowEnterFullscreen` and
    `AppEvent.Kind.windowLeaveFullscreen` by syncing `MainModel.fullscreen` and
    calling `super.handleEvent(ev)` (returning `updateView` if `super` returned
    `nothing`).
  - In `handleEscapeKey()`: preserve overlay dismissal / exportLog blocking
    first; when `m.activeOverlay == OverlayKind.none &&
    uiSystem.isFullscreen()`, call `applyFullscreen(false)` and return
    `HandleResult(HandleResult.Result.update, true)`.
  - In `handleKeyDown` (`activeOverlay == OverlayKind.none`, `!ctrl && !alt &&
    !gui && !shift && !rep`):
    - `m` -> `fShuttle.toggleMute()`, `syncFromShuttle()`, return `update`,
      consumed.
    - `f` -> `toggleFullscreen()`, return `update`, consumed.
    - `v` -> `cycleViewportUiMode()`, return `update`, consumed.
  - Add `nextViewportUiMode(ViewportUiMode mode)` cycling `full -> videoOnly ->
    videoTimeTopLeft -> videoTimeBottomRight -> full`.
  - In `handleTransportAction`: handle `transportMuteEvent` and
    `transportFullscreenEvent`.
  - In `syncModelFromShuttle()`: sync `m.muted = st.muted`.
  - Update `controller.d` unit tests: move unused-key check from `v` to `x`; add
    tests for `M`, `F`, `Esc` priority (overlay before fullscreen), WM
    fullscreen events, and `V` cycling all 4 modes with playback & overlays.

### 5. Docs (`README.md`, `ARCHITECTURE.md`, `CHANGELOG.md`) & `TODO.md`
- Update `README.md` with CLI flags (`-V`/`--version`, `-d`/`--output-dir`,
  `-o`, `-y`), shortcuts (`M`, `F`, `V`, `Esc`), and `CHANGELOG.md` mention.
- Update `ARCHITECTURE.md` with `cli.d` and `version_info.d` while keeping total
  lines `< 250` (check with `check_line_length.d -f --max-lines 249
  ARCHITECTURE.md`).
- Update `CHANGELOG.md` `[Unreleased]` notes if needed so all 5 features are
  accurately listed.
- Remove the completed top items (lines 1-4) from `TODO.md`.

## Verification
Run `rdmd .agents/skills/build-and-test/scripts/run_verify.d --reconfigure
--checks`.
