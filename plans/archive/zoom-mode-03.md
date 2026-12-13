# Phase 3: status bar and docs

Overview and behaviour: `plans/zoom-mode.md`. Read `AGENTS.md` and
`codestyle.md` first. Needs phases 1 and 2 (zoom state in `MainModel`,
`source/yvidtrim/zoom.d`). Do not commit.

- `source/yvidtrim/uitree/mainview.d`: `statusBar`, about 20 px, after
  `buildTransportBar`: zoom percent label (effective scale, also in fit mode;
  hidden without video), `Reencode`/`Smartcut` from
  `OptionsModel.requiresReencode()`, audio icon with a hover tooltip (kept /
  removed from export / no audio track; the widget must be hittable and not
  focusable).
- Audio kept/dropped icons in `uitree/theme.d`, distinct from the mute
  speaker icons.
- Move `cropHintPopup` up so it does not cover the status bar.
- `view.d`: sync texts and icon; hide the bar with the other chrome
  (`syncViewportUiMode`).
- Tests for bar texts, icon and tooltip states, and visibility.
- `ARCHITECTURE.md`: `zoom.d` module and pinch data flow; keep under 250
  lines.
- `TODO.md`: remove the zoom item; note in the touch support item that
  touchscreen pinch zoom is untested on hardware.

## Done when
`SDL_VIDEODRIVER=offscreen timeout 900 rdmd
.agents/skills/build-and-test/scripts/run_verify.d --checks` passes, and
offscreen screenshots at 1280x720 and 800x480 show the status bar correctly.
Never run tests or the app on the live desktop.
