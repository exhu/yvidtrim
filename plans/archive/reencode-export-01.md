# Phase 1: combobox control in yguilib

Repo root: `/home/yur/agy-projects/yvidtrim`. Read `AGENTS.md`,
`codestyle.md` and `.agents/skills/gui-widget/SKILL.md` first. Do not commit.

## Goal
New `yguilib/source/yguilib/controls/combobox.d`: a select-only combobox (no
text entry), a button showing the current item which opens a `PopupMenu`
below it. Phase 3 will use it in the yvidtrim Export Options dialog, with
items `.mp4` / `.webm`, and will toggle the widget's `inputEnabled`.

## Design
- API: `ComboBoxModel : VersionedModel` (`items`, `selected`),
  `ComboBoxBuilder` (`name`, `tracker` (required), `changedEvent`, optional
  style; `build(ui, parent, rect)`, fixed size from `rect`),
  `ComboBoxEvents.changed` with the selected index as payload (a
  `ViewEventDef`; `viewWidget` = the combobox). No default parameter values.
- Structure follows `controls/text_input.d`: `ComboBoxWidgetView` +
  `ComboBoxWidgetViewController`, registered with `registerWidgetViewPair`
  (`controls/internal/common.d`); helpers in
  `controls/internal/composite_view.d`.
- Reuse `ButtonBuilder` (`controls/button.d`: press, focus, Enter/Space,
  disabled look) and `PopupMenuBuilder` (`controls/popup_menu.d`: one menu
  per combobox, `minWidth` = button width, zero `cursorOffset`, opened at
  the button's bottom-left; keys, Esc, outside press already work). The
  popup menu layer must exist before building.
- Selecting an item commits the model (skip `edit()`/`commit()` if
  unchanged), then emits `changed` (not when unchanged). The view syncs the
  button caption from the model, also on external model changes.
- On open, highlight the selected item: in `popup_menu.d` turn the private
  `highlightIndex` into a public `setHighlighted`.
- A disabled (`inputEnabled == false`) combobox does not open.
- When the combobox widget is released, close its menu and release the menu
  panel.
- Register in `controls/register.d` (`registerStandardControls`) and
  `controls/internal/control_events.d`; built-in look values go in
  `yguilib/source/yguilib/style.d`. `yguilib` must not depend on the apps.

## Also
- Add a small showcase to `source/guidemo/pages/popupmenu_page.d` /
  `popupmenu_controller.d`.
- Add `combobox.d` to the `controls/` tree in `ARCHITECTURE.md` (keep it
  under 250 lines).
- Tests in `combobox.d`: builder naming, open/select/cancel, unchanged
  selection emits nothing, disabled does not open, external model change
  updates caption, release.

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes
(use a timeout; never tee test output to files).

## Report
The public API as built (signatures phase 3 needs), files changed, verify
result, and anything left undone.
