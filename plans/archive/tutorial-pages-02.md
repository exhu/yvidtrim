# Tutorial pages 02: entrance animation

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

## Phase 2: entrance animation
- In `tutorial.d`: restarts when the tutorial opens or the page changes. Arrows
  grow from tail to tip and labels fade in, staggered from left to right,
  about 0.5 s in total.
- Drive it from the callout system with `requestFrame(displayFps)` and
  `onFrame`, as `TooltipSystem` does; reuse `AnimationTimer`
  (`yguilib/timers.d`).
- Only visuals change: `drawArrow` takes a progress value, labels and panel use
  `ThemeColor.withAlphaFactor`, updates use `WidgetUpdateScope.visuals`.
  Layout rects are final from the first frame.
- Navigating mid-animation simply starts the new page's animation.
- Tests: progress goes 0 to 1, no frame is requested after the end or when
  closed, a page change restarts it, final colours equal the unfaded ones.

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
