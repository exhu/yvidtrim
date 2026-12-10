# Phase 07: Docs, Skills, `ARCHITECTURE.md`, `TODO.md` & Full Verification

Part of [yguilib-simplify.md](yguilib-simplify.md).

## Goals
Synchronize architecture docs, skills, and `TODO.md` with the simplified
`yguilib` structure, and run full verification including widget audit and
binary smoke tests.

## Tasks

### 1. Update `ARCHITECTURE.md`
- Update the directory/package topology tree and data-flow notes in
  `ARCHITECTURE.md`:
  - Reflect removed/merged modules (`allochelpers.d`, `serhelpers.d`,
    `texthelpers.d`, `assets.d`, `common.d`, `timercontrol.d`,
    `events/builder.d`, `widget/component.d`, `render/colors.d`,
    `video/helpers.d`, `controls/text_edit.d`, `controls/testing.d`,
    `controls/hover_button_system.d`).
  - Reflect standardized `widget/*_comp.d` filenames and `controls/internal/`.
  - Note `ButtonComponent` as built-in, `CommandRegistry` as `final class`,
    `TextInputBuilder` unification, and `registerStandardControls`.
- Verify `ARCHITECTURE.md` remains under 250 lines and <= 80 columns:
  ```bash
  rdmd .agents/skills/check/scripts/check_line_length.d \
    -f --max-lines 249 ARCHITECTURE.md
  ```

### 2. Update Skills & Review Docs
- Check `.agents/skills/gui-widget/SKILL.md` and `.agents/skills/check/SKILL.md`
  for stale paths (`timercontrol.d`, `*_components.d`, `controls/text_edit.d`,
  `controls/hover_button_system.d`, `controls/testing.d`,
  `WidgetBuilder.*Component` setters) and update them.
- Archive or mark `documentation/yguilib-simplification-review.md` as
  implemented if appropriate.

### 3. Propose `TODO.md` Update
- Check `TODO.md` for any items touched by this refactor (e.g., edit field
  notes, `check` / `controller` notes) and update or add a brief note if any
  follow-up remains.

### 4. Full Verification & Smoke Runs
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks --audit-widgets
```
- Run smoke checks on built targets via `run_verify.d --run` (e.g.
  `yvidtrim --version` / `yvidtrim --help`).
- Update `plans/yguilib-simplify.md` status table to mark all phases `done`.
