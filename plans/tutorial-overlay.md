# AttachId / AttachedTo and the tutorial overlay

## Context
The first two `TODO.md` items ask for a way to position a widget over a widget
of a different hierarchy, and for a tutorial overlay in yvidtrim built on it:
arrows and labels pointing at the real controls, opened from the Help dialog
and closed by a click, touch or any key.

Decisions made with the user:
- About 10 key callouts, not all 22 transport buttons.
- The name stays `pivot` ("origin" suggests coordinate zero, "anchor" is
  taken). A `targetPoint` is added, with the target's center as default.

## Phases
| Phase | File | Status |
|---|---|---|
| 1 | [attachment components](tutorial-overlay-01.md) | done |
| 2 | [any key for KeyEvents](tutorial-overlay-02.md) | done |
| 3 | [tutorial overlay, docs](tutorial-overlay-03.md) | done |

## Verification
1. After each phase, with a timeout and `SDL_VIDEODRIVER=offscreen` (GL tests
   have crashed KWin on the live desktop):
   `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
2. Phase 3: run yvidtrim offscreen on a sample video and inspect screenshots at
   1280 x 720 and 800 x 480 (the transport bar wraps there), in the dark, light
   and high contrast themes. Tune arrow lengths and texts from these.
3. The user tries it on the desktop: Help, "Show tutorial", close by key, click
   and touch, and resize while it is open.

No commits without asking; never push.
