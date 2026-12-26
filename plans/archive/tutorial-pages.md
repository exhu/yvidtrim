# Tutorial pages, animation and first-run display

## Context
The first `TODO.md` item asks to improve the tutorial overlay, which today is a
single static screen of 11 callouts that any key or click closes. It should be
animated, split into grouped pages with "1/3" and arrow buttons, mention the
features hidden behind the Options button (crop, scale, encode, appearance and
themes), open with `--tutorial`, and show itself once after a successful start.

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

## Phases
| Phase | File | Status |
|---|---|---|
| 1 | [pages and navigation](tutorial-pages-01.md) | done |
| 2 | [entrance animation](tutorial-pages-02.md) | done |
| 3 | [CLI, first run, docs](tutorial-pages-03.md) | done |

## Verification
1. After each phase (offscreen, because GL tests have crashed KWin):
   `SDL_VIDEODRIVER=offscreen timeout 900 rdmd
   .agents/skills/build-and-test/scripts/run_verify.d --checks`
2. Run `_build/yvidtrim --tutorial <sample>` offscreen and inspect screenshots
   of all three pages at 1280x720 and 800x480, in the dark, light and high
   contrast themes.
3. With a temporary `XDG_CONFIG_HOME`: the first run shows the tutorial and
   writes `tutorialShown`, the second does not, `--tutorial` always does, and a
   bad media file leaves the key unset.
4. The user tries it on the desktop: animation feel, keys, click, touch, and
   resizing while it is open.
