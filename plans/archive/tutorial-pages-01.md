# Tutorial pages 01: pages and navigation

Overview: [tutorial-pages.md](tutorial-pages.md).

Decisions made with the user:
- Options features: an **info panel** with an arrow to the real Options button;
  the Options dialog itself is not opened.
- Click, Space, Enter, Right: next page, closing after the last. Left,
  Backspace: previous page. Esc or Close: close at once. Other keys: nothing.
- Everyone sees it once, existing users included: new config key
  `tutorialShown`. It replaces Help on the first launch; `firstLaunchDone` is
  no longer read or written (an old key in the file is left alone).
- Entrance animation only; no redraws once it has finished.

## Pages
| Page | Callouts (`AttachId`s, most exist already) |
|---|---|
| 1/3 Playback | `timecodeLabel`, `btnPlay`, `btnNextFrame`, `btnStepMode`, `timelineBar`, `btnMute`, `btnFullscreen`, `statusZoomLabel` |
| 2/3 Cut and export | `btnMarkIn`, `btnMarkOut`, `btnLoop`, `btnResetMarks`, `btnSaveFrame`, `btnExport` |
| 3/3 Options and help | info panel at `btnOptions`; `btnPreview`, `btnInfo`, `btnHelp` |

Info panel rows, with shortcuts from the command registry: Crop (C), Scale (S),
Flip/Rotate, Encode (re-encode, mp4/webm, audio), Appearance (theme, control
look, UI scale and its keys). Callout texts are tuned from screenshots.

## Phase 1: pages and navigation
- `source/yvidtrim/model.d`: `MainModel.tutorialPage` (0-based).
- `source/yvidtrim/uitree/tutorial.d`
  - Card children: a header and one transparent full-size container per page;
    only the current page is visible. Arrow and label names get a page prefix.
  - Header (replaces `tutorialCloseHint`): `<` button, page title with "1/3",
    `>` button, Close, and a hint line. Use `ButtonBuilder` with
    `withFocusable(false)`; `<` is disabled on page 1. The header holds the
    focus and has `KeyEvents.bindings` instead of `anyKey`, with
    `capturesFocused` and `worksUnfocused` as now. Esc keeps going through
    the dialog cancel path.
  - A mouse down on the card sends next. The buttons are hit first, so they
    do not also trigger it.
  - `CalloutLayoutSystem` lays out the visible page only, and measures its
    free room from the header.
  - Info panel: a new `LabelSide.above`, attached to the tail of its arrow with
    `keepInParent`. It takes part in side and level choice only as an arrow,
    so other labels do not cross it; the panel sits above the top label row.
  - If the file gets too big, move the callout layout code and its tests to
    `uitree/callouts.d`.
- `uitree/mainview.d`, `uitree/overlays.d`: events `tutorialNext` and
  `tutorialPrev` in `MainEvents` and `OverlayEvents`; new help text for keys.
- `source/yvidtrim/controller.d`: handle both events next to `tutorialStart`
  (next on the last page calls `closeOverlay()`); opening starts at page 1.
- `source/yvidtrim/view.d`: sync page visibility, "n/3", title and `<` state
  from the model; focus the header on open.
- Tests: extend `TutorialHarness` and `checkCallouts` to every page at the
  existing sizes (1280x720, 1000x600, 900x600, 800x480), panel included;
  cover next, previous, first and last page, Esc, Close, clicks and ignored
  keys. Add page changes to the `UpdateChecker` test in `view.d`.

## Rules for this phase
- Read `AGENTS.md` and `codestyle.md`, and use the `gui-widget` skill, before
  writing code. Keep existing comments. Do only this phase.
- Verify with a timeout, on the offscreen video driver (GL tests have crashed
  the live desktop); do not write test output to files:
  `SDL_VIDEODRIVER=offscreen timeout 900 rdmd \
  .agents/skills/build-and-test/scripts/run_verify.d --checks`
- Do not commit or push. Do not start further subagents.
- Report what was done, any deviation from this file, and the real result of
  the checks.
