# Phase 04: yvidtrim on shared layers

Overview: `plans/ui-layers.md`. Depends on phases 01-03
(`yguilib.controls.ui_layers`, `yguilib.controls.dialog`). Read `AGENTS.md`,
`codestyle.md`, and use the `gui-widget` skill.

## Tasks
1. `source/yvidtrim/uitree/mainview.d` (`makeMainViewWidgets`, ~91-121):
   create the dialog layer (backdrop event = `overlayBackdropClickEvent`) and
   the popup-menu layer before `tooltipLayer`. Replace
   `buildOverlays(ui, root, before)` with building Help/Info/Export as dialogs
   under `ui.dialogLayer()`.
2. `source/yvidtrim/uitree/overlays.d`: delete `makeBackdrop`,
   `makePopupCard`, `buildPopupHeader`, `buildTextPopup` /
   `buildPopupScrollBody`, `attachFlexFillSize` in favour of the yguilib
   helpers. Keep app-specific parts (help text, `ExportLogProvider`, export
   header/footer, progress bar, `OverlayWidgets` – now holding dialog cards).
3. `source/yvidtrim/view.d` `syncOverlays` (~230-252): map
   `MainModel.activeOverlay` to `showDialog` / `closeDialog` /
   `closeAllDialogs`. The model stays the source of truth;
   `resetOverlayScroll` keeps working.
4. `source/yvidtrim/controller.d`: overlay close/backdrop handling
   (~561-581) stays; ensure events still arrive (backdrop event now from the
   shared layer).
5. Update tests: controller.d (~1363-1433, ~1583-1597, ~1652), mainview.d
   (~439 tree-order asserts), overlays.d (~679).
6. Smoke test: `rdmd .agents/skills/build-and-test/scripts/run_verify.d
   --run yvidtrim` (Help via `?`, Esc/backdrop close, tooltip above).

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.

## Notes from earlier phases
- `PopupMenuBuilder.build(ui)` / `TextInputMenuLayerBuilder.build(ui)` take
  no parent now; menus need `ui.popupMenuLayer()` to exist first.
- Layers must exist before code that builds dialogs/menus under them. guidemo
  (`source/guidemo/guidemoapp.d`, `moveToLastChild`) creates both layers
  first, builds content, then moves the layers to the end of root's children
  and builds the tooltip layer last. Do the same (or build content first and
  layers last if nothing needs them earlier) so the final order is
  `content | dialogLayer | popupMenuLayer | tooltipLayer`.
- `ARCHITECTURE.md` is at its 250-line limit; condense if you add lines.
- Phase 03 API: `yguilib.controls.dialog` (`showDialog`, `closeDialog`,
  `closeAllDialogs`, `activeDialog`, `isDialogOpen`, `DialogCardBuilder`,
  `DialogHeaderBuilder`, `TextDialogBuilder` (names `<prefix>Card`,
  `<prefix>Header`, `<prefix>CloseBtn`, `<prefix>TextBox`),
  `attachFlexFillSize`). `showDialog` asserts the dialog's parent is
  `ui.dialogLayer()`. It does not move keyboard focus: preserve yvidtrim's
  current focus/Tab behaviour inside overlays (the focus modal root is now
  the shared dialog layer instead of per-overlay backdrops).
