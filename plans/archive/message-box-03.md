# 3. Guidemo tab, docs
- New page "Message box": `pages/messagebox_page.d` and
  `messagebox_controller.d`, modelled on `pages/dialogs_*.d`. Controls pick
  buttons, icon, default button and Help; "Show" rebuilds the box; the last
  result is logged. Includes a long, multiline message.
- Wire up `model.d` (`DemoPage`, meta, page model), `demo_ui.d`,
  `demo_model_helpers.d` (tab test), `guidemoapp.d` (header comment).
- Switching pages closes the box, as the Dialogs page does.
- Update `ARCHITECTURE.md` (under 250 lines).
- `TODO.md`: remove the first item and the "yes/no dialog" line.

No commits without asking you first.


## Rules for this phase
- Overview: `plans/message-box.md` (context and scope).
- Read `AGENTS.md` and `codestyle.md` first; use the project skills
  (`gui-widget`, `build-and-test`, `check`).
- Add unittests. Finish with
  `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`,
  run with `SDL_VIDEODRIVER=offscreen` and a timeout.
- Do not commit or push. Report what changed, deviations and test results.
