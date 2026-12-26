# 1. Selectable read-only text
Reuse `TextViewComponent` (`widgets/text_view_comp.d`), already selectable,
wrapping and in the `text` colour; `TextViewSystem` does mouse selection.
- Add `wrap` (false: rows break only at line breaks) and `fitContent` (auto
  width = widest row, capped by `maxWidth`). Defaults keep
  `ScrollableTextBox` behaviour. Sizing goes in
  `widgets/internal/layout_content_size.d`.
- `TextViewSystem`: Ctrl+C / Ctrl+A for a focused widget that itself has a
  `textView` (the scroll box focuses its root, so no double handling).
- New `controls/selectable_text.d`: `SelectableTextBuilder` (`text`,
  `multiline`, `wrap`, `fontSize`, `color`, `align`, `sizing`). One widget,
  no scrollbar, no controller. `multiline(false)` turns line breaks into
  spaces.
- Clicking it must give it focus without putting it in the Tab cycle; check
  `Focus.skip` in `focus_system.d`.


## Rules for this phase
- Overview: `plans/message-box.md` (context and scope).
- Read `AGENTS.md` and `codestyle.md` first; use the project skills
  (`gui-widget`, `build-and-test`, `check`).
- Add unittests. Finish with
  `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`,
  run with `SDL_VIDEODRIVER=offscreen` and a timeout.
- Do not commit or push. Report what changed, deviations and test results.
