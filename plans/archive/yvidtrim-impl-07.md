# Phase 7: Modal Overlays, Docs & Full Verification

Implement the three modal overlays (Help, Media Info, Export Log + Progress),
wire them into `MainView` and `MainController`, update `ARCHITECTURE.md` and
`TODO.md`, and run complete automated + CLI smoke verification.

Read `.agents/skills/gui-widget/SKILL.md` and `codestyle.md` before writing
code. Key rules:
- Max 80 cols per line, 2-space indent, LF line endings, `{` on same line.
- Every widget MUST have `.name("...")` and explicit sizing/geometry.
- `ARCHITECTURE.md` MUST stay strictly under 250 lines!
- `*controller*.d` never imports `yguilib.app`/`window` or calls `new MainView`.
- No `get*`/`set*`, no consecutive caps, no default params, no `out` params,
  `<= 3` ctor args (`*Params`), `public:`/`protected:`/`private:` labels, scoped
  heavy `std.*` imports, functions <= 50 lines.
- Do NOT run `git commit` in this subagent.

## Tasks

### 1. `source/yvidtrim/uitree/overlays.d`
- `string helpShortcutsText()` listing every keyboard shortcut and mouse control
  from Section 10 of `documentation/yvidtrim-detailed-plan.md`.
- `final class ExportLogProvider : VirtListProvider`:
  - Backs the Export `VirtList` with O(1) line recycling (`appendLines`,
    `clear`, `count`, `createItem`, `bindItem`).
- `final class ExportProgressState`: holds normalized progress `[0.0 .. 1.0]`
  for `CustomDraw` progress bar.
- `struct OverlayWidgets`: references to Help, Info, and Export overlay roots,
  scrollbars/scrollable areas, info `TextLabel`, export header/status/progress
  widgets, `VirtList` widget, `VirtListModel` tracker, `ExportLogProvider`,
  and action (`Cancel`/`Close`) button.
- `OverlayWidgets buildOverlays(UiSystem ui, Widget root, Widget before)`:
  - Builds 3 full-window anchored (`0,0,0,0`) dimmed backdrop overlays
    (`visible = false`, `handleInput = true`) inserted BEFORE `tooltipLayer` so
    tooltips remain topmost:
    1. **Help Popup (`?`)**: centered card (~640x480 clamped to window), header
       `"Keyboard Shortcuts"` + `Close` button, `ScrollableArea` + vertical
       `Scrollbar` + multiline `TextLabel`.
    2. **Media Info Popup (`Ctrl+Alt+I` / `Info` button)**: centered card
       (~640x460 clamped to window), header `"Media Information"` + `Close`
       button, `ScrollableArea` + vertical `Scrollbar` + multiline `TextLabel`.
    3. **Export Output & Progress Popup (`Ctrl+Enter`)**: centered card
       (~85% x 80% resizable with window), header (output filename + step
       status), middle `VirtList` + vertical `Scrollbar` (auto-scrolls to
       bottom unless user scrolled up), bottom strip with `CustomDraw` progress
       bar `[0.0 .. 1.0]`, progress text line, and `Cancel`/`Close` button.
- Headless unit tests verifying all widget names and overlay layout components.

### 2. Wire Overlays in `mainview.d`, `view.d`, `controller.d`, `meson.build`
- **`source/yvidtrim/uitree/mainview.d`**: call `buildOverlays` inserting
  overlays just before `tooltipLayer`.
- **`source/yvidtrim/view.d`**: sync `activeOverlay`, `infoText`, export title/
  step/progress bar/progress text, and `"Cancel"` vs `"Close"` button caption.
  Clamp centered overlay card sizes cleanly on window resize.
- **`source/yvidtrim/controller.d`**:
  - `?` (`Shift+/` or `Keycode.question`) / Help button toggles Help overlay.
  - `Ctrl+Alt+I` / Info button toggles Media Info overlay.
  - Opening any overlay immediately pauses active playback.
  - `Esc`, toggle key, `Close` button, or backdrop click dismisses Help/Info.
  - `Ctrl+Enter`:
    1. Builds `SmartCutPlan`, prints `formatPlanForStdout(plan)` to `stdout`,
       flushes, calls `shuttle.markExported()`.
    2. Clears `ExportLogProvider`/`VirtListModel`, opens Export overlay, starts
       `ExportRunner` with wake callback posting `exportUpdateEvent` via
       `UiSystem.sendAppEvent`.
    3. Handles `exportUpdateEvent` on main thread: drains `ExportEventQueue`,
       appends lines to `VirtListModel` (auto-scrolling when at bottom), updates
       `MainModel` progress & finished state.
    4. While export is running, `Esc` and backdrop clicks do NOT dismiss;
       clicking `Cancel` calls `runner.requestCancel()`. When finished,
       button reads `"Close"` and `Esc`/`Close` dismisses.
  - `onPop()` cancels any running `ExportRunner` and joins its worker thread.
- **`meson.build`**: add `'source/yvidtrim/uitree/overlays.d'` to lib sources.
- Headless unit tests covering Help/Info toggle, pause-on-open, `Esc`/Close
  dismissal, and Export overlay running -> Cancel -> Close transitions.

### 3. Docs & Final Verification
- **`ARCHITECTURE.md`**: update `source/yvidtrim/`, `yvidtrim-clibs/`, and
  `yguilib/` summary lines concisely; verify `< 250` lines.
- **`TODO.md`**: remove completed FFmpeg decoder / audio clock item and the top
  two completed study/design items.
- Run full verification:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks --audit-widgets
```
- Run CLI smoke checks (`_build/yvidtrim --help`, invalid path non-zero exit,
  plus probing temporary `ffmpeg`-synthesized video+audio, video-only, and
  audio-only clips in `/tmp`, removing temp files after).
