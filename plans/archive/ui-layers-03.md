# Phase 03: Dialog stack and reusable dialog parts (yguilib)

Overview: `plans/ui-layers.md`. Depends on phase 01. Read `AGENTS.md`,
`codestyle.md`, and use the `gui-widget` skill.

## Goal
Only one modal dialog is visible at a time. Opening a dialog while another is
active hides the current one; closing the top one shows the previous again.

## Tasks
1. Built-in component (field on `WidgetComponents`, new module in
   `yguilib/source/yguilib/widget/`, e.g. `dialog_layer_comp.d`) holding the
   dialog stack; attached by `DialogLayerBuilder` (phase 01,
   `controls/ui_layers.d`).
2. API in `yguilib/source/yguilib/controls/dialog.d` (new):
   - `showDialog(UiSystem ui, Widget dialog)`: asserts dialog is a child of
     `ui.dialogLayer()`; hides the current top, pushes and shows `dialog`,
     shows the layer. Re-showing a dialog already in the stack moves it to the
     top.
   - `closeDialog(UiSystem ui, Widget dialog)`: removes it (top or not);
     re-shows the new top; hides the layer when empty.
   - `activeDialog(ui)`, `isDialogOpen(ui, dialog)`, `closeAllDialogs(ui)`.
   - Visibility changes via `update(WidgetUpdateScope.layout)`.
   - Released dialogs are dropped from the stack.
   - Doc comment on `showDialog` carries the UX note: since only one dialog
     is visible, a nested dialog must restate the context of the dialog that
     opened it (e.g. "Select file name to store the exported video as..."
     instead of "Select file...").
3. Move generic dialog parts from `source/yvidtrim/uitree/overlays.d` into
   `dialog.d`, parameterising event names (no "yvidtrim" names):
   `makePopupCard` -> dialog card builder (fixed size, padding 16, column gap
   10, rounded background radius 8, 1px border, `handleInput(true)`, hidden
   by default), `buildPopupHeader` (title + Close button emitting a given
   event), `buildPopupScrollBody` / text dialog helper, `attachFlexFillSize`.
   Do NOT modify yvidtrim yet (phase 04); only add the library versions.
4. Add modules to `yguilib/meson.build`; update ARCHITECTURE.md module list
   if needed.
5. Unit tests: show A; show B (A hidden, B visible); close B (A visible);
   close A (layer hidden); close non-top; release a stacked dialog; card
   builder properties.

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
