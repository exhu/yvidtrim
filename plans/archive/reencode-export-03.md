# Phase 3: app wiring

Repo root: `/home/yur/agy-projects/yvidtrim`. Read `AGENTS.md`,
`codestyle.md` and `.agents/skills/gui-widget/SKILL.md` first. Do not commit.

## Goal
Export Options gets a checkbox (off by default) "Reencode with ffmpeg
defaults to:" and a `.mp4` / `.webm` combobox, disabled while the box is off.
When on, export uses `yvidtrim.reencode` (`source/yvidtrim/reencode.d`,
`buildReencodePlan`); when off, smart cut as before. The combobox is
`yguilib/source/yguilib/controls/combobox.d`; read both modules for the API.
Output path: `OutputPathRequest.withExtension` in `smartcut/planner.d` (swaps
the `-o` extension too).

## Changes (`source/yvidtrim/`)
- `model.d`: `OptionsModel.reencode` (false), `.reencodeContainer` (mp4).
- `commands.d`: checkable command `reencode`; `exportCut` label becomes
  "Export" since it covers both paths.
- `uitree/overlays.d` (`buildOptionsOverlay`): a row with `CheckboxBuilder`
  (`.command(cmds.reencode)`) and the combobox. Grow the card height, and
  use the same value in `view.d` `syncOverlaySizes` (now a literal 160).
  The card must not clip the row at its 420px width.
- `uitree/mainview.d`: `containerChanged` event.
- `view.d`: combobox `inputEnabled` follows `OptionsModel.reencode`; close
  its menu when the Options dialog closes.
- `controller.d`: toggle and state sync like `toggleKeepAudio` (enabled for
  any loaded media, audio-only included); handle `containerChanged` into
  `OptionsModel`; `buildCurrentSmartCutPlan` becomes
  `buildCurrentExportPlan` and picks the path. Ctrl+Enter, Enter dump and
  exit dump all use it. Keep audio applies to both paths.
- Wording that says "smart cut" for either path (`app.d` exit dump header,
  help text in `uitree/overlays.d`) becomes "export".
- Check `registerStandardControls` runs before the widgets are built, so the
  combobox is live in the real app.

## Tests
With reencode on, the plan is one ffmpeg step with the chosen extension; off,
the plan is as before. Combobox disabled/enabled follows the checkbox;
choosing `.webm` updates `OptionsModel`.

## Docs
- `ARCHITECTURE.md` if data flow changed (under 250 lines).
- `TODO.md`: in the first item drop the finished part, keeping "completely
  reencoding path: codec selection, crop, scale" as future work; drop the
  "combobox" bullet under "build widget library".
- `README.md` / `CHANGELOG.md`: mention the option if export is described.

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes
(use a timeout; never tee test output to files).

## Report
Files changed, verify result, anything left undone.
