# 2. Message box control
- New `controls/message_box.d`:
  - `enum MessageBoxButtons`, `MessageBoxIcon`, `MessageBoxResult`.
  - `MessageBoxBuilder`: `namePrefix, title, message, buttons, icon,
    helpButton, defaultButton(n), event`; `build(ui, parent)` returns a
    hidden card. Shown with the existing `showDialog`, reusable.
  - `ViewEventDef!MessageBoxResult` (`MessageBoxEvents.result`, or a custom
    id via `event`), with widget = the card.
  - View + controller pair following `controls/checkbox_view.d`: button
    events and `DialogLayerEvents.cancel` become the result; the controller
    calls `closeDialog` and clears the selection (not for Help). Letter keys
    and Ctrl+C use `KeyEvents` on the card, since a dialog blocks raw keys
    from controllers.
- Register in `controls/register.d`.
- Build from `DialogCardBuilder.autoSize` (plus a max width),
  `DialogHeaderBuilder` (`closeEvent(nullEventId)` where Esc is ignored),
  `ButtonBuilder.defaultButton` and `SelectableTextBuilder`.
- Icons: `VectorIcon` constants in `controls/internal/message_box_icons.d`,
  shown with `IconComponent` (a `TextLabel` holds the colour). Check the
  painter's fill rule so the cut-outs stay open.
- `MessageBoxStyle` in `style.d`: icon size, text max width, gaps, button
  min width; colours `accent` (info, question), `warning`, `danger`.


## Rules for this phase
- Overview: `plans/message-box.md` (context and scope).
- Read `AGENTS.md` and `codestyle.md` first; use the project skills
  (`gui-widget`, `build-and-test`, `check`).
- Add unittests. Finish with
  `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`,
  run with `SDL_VIDEODRIVER=offscreen` and a timeout.
- Do not commit or push. Report what changed, deviations and test results.
