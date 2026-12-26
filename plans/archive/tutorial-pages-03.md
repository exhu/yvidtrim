# Tutorial pages 03: CLI, first run, docs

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

## Phase 3: CLI, first run, docs
- `source/yvidtrim/cli.d`: `--tutorial` ("Start with the tutorial"), field
  `CliOptions.showTutorial`; still needs a media file. Extend the tests.
- `source/yvidtrim/user_config.d`: replace `isFirstLaunch` and
  `markFirstLaunchDone` with `isTutorialPending` and `markTutorialShown` on key
  `tutorialShown`, with the same handling of missing, invalid and broken files.
  Test that a file with only `firstLaunchDone: true` is still pending.
- `source/yvidtrim/app.d`: open `OverlayKind.tutorial` when pending or
  `--tutorial`. Mark it shown just before `app.run()`, once the probe, window
  and view have succeeded, so a failed start does not use it up.
- Docs: `README.md` (option, first run, config key), `CHANGELOG.md`
  (`Unreleased`; update the existing tutorial entry), `ARCHITECTURE.md` if a
  module is added, and remove the first item from `TODO.md`.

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
