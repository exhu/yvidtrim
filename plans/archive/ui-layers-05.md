# Phase 05: guidemo Dialogs page, docs, TODO

Overview: `plans/ui-layers.md`. Depends on phases 01-04. Read `AGENTS.md`,
`codestyle.md`, and use the `gui-widget` skill.

## Tasks
1. New `source/guidemo/pages/dialogs_page.d` (+ controller if needed),
   registered like the other guidemo pages (follow `popupmenu_page.d`).
   - Button opens dialog A ("Export settings...") with a button opening
     dialog B whose text restates context ("Select file name to store the
     exported video as..."). Closing B shows A again; Esc or Close closes the
     top dialog; backdrop click behaviour shown.
   - Page tests for the A -> B -> back flow. Add the module to meson.
2. Confirm guidemo root order: content, dialog layer, popup-menu layer,
   tooltip layer.
3. `ARCHITECTURE.md`: layer roles, `UiSystem` layer accessors, dialog stack,
   new modules. Keep under 250 lines.
4. `TODO.md`: remove the first item (shared popup/dialog layers).
5. Mark all phases done in `plans/ui-layers.md`.

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.

## Notes from earlier phases
- guidemo already creates the shared layers (`source/guidemo/guidemoapp.d`,
  `moveToLastChild`). Dialog API: `yguilib.controls.dialog` (`showDialog`,
  `closeDialog`, `closeAllDialogs`, `activeDialog`, `DialogCardBuilder`,
  `DialogHeaderBuilder`, `TextDialogBuilder`). Backdrop clicks arrive as the
  dialog layer's mouse-down event (default `dialogLayerBackdropDown`).
- `ARCHITECTURE.md` is at 249 lines; the check requires < 250. It does not
  yet list `controls/ui_layers.d`; mention it (and that yvidtrim overlays are
  dialogs on the shared layer) while condensing elsewhere.
