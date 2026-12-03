# Phase 2: Migrate `yvidtrim` Popups, Docs & `TODO.md`

## Scope
Migrate `yvidtrim`'s Help and Media Information modal overlays to use
`yguilib.controls.scrollable_textbox`, remove the duplicated overlay scroll
code from `yvidtrim`, update `ARCHITECTURE.md`, and remove the completed item
from `TODO.md`.

## Files
1. `source/yvidtrim/app.d` (MODIFY)
   - Import and register `registerScrollableTextBox(app.ui)` in
     `registerUiSystems`.
2. `source/yvidtrim/uitree/overlays.d` (MODIFY)
   - Replace `helpScrollArea`/`helpTextLabel`/`helpScrollbar`/`fHelpSbTracker`
     and `info*` equivalents with `helpTextBox`/`fHelpTextBoxTracker` and
     `infoTextBox`/`fInfoTextBoxTracker` built with `ScrollableTextBoxBuilder`.
   - Remove obsolete scroll event constants and `attachVerticalFlexSize`.
   - Document keyboard and mouse wheel scrolling in `helpShortcutsText()`.
   - Update `overlays.d` unit tests.
3. `source/yvidtrim/view.d` (MODIFY)
   - Remove `syncOverlayScrollMetrics`, `applyOverlayScrollOffset`,
     `scrollOverlayBy`, `overlayScrollArea`, `updateScrollbarModel`, and
     `applyWrapWidth`.
   - Add `resetOverlayScroll(OverlayKind)` and sync `helpText`/`infoText` to
     the `ScrollableTextBoxModel` trackers in `syncOverlays`.
   - Update `view.d` invariants and unit tests.
4. `source/yvidtrim/controller.d` (MODIFY)
   - Remove `mouseWheel` overlay handling, `handleOverlayScrollChanged`, and
     obsolete scroll event handlers.
   - Call `fView.resetOverlayScroll(kind)` in `toggleOverlay`.
   - Return `HandleResult(HandleResult.Result.nothing, false)` for unhandled
     keys while an overlay is open so scroll keys reach
     `ScrollableTextBoxWidgetViewController`.
   - Update and expand `controller.d` unit tests (including Help/Info
     keyboard and mouse wheel scrolling, and `j`/`k` shuttle when closed).
5. `ARCHITECTURE.md` (MODIFY)
   - Document `scrollable_textbox.d` under `yguilib/source/yguilib/controls/`
     while keeping total lines `< 250` (condense one existing tree line).
6. `TODO.md` (MODIFY)
   - Remove the completed scrollable text box item.

## Verification
```bash
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
rdmd .agents/skills/check/scripts/check_line_length.d -f --max-lines 249 ARCHITECTURE.md
```
