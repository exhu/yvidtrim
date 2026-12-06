# Phase 2: Dialog-layer modal barrier, remove modal-controller API

Part of [event-dispatch](event-dispatch.md). Requires phase 1. Read
AGENTS.md and codestyle.md first; use the `gui-widget` skill.

## Background
Modal controller support is dead code: `ControllerStackStorage.pushModal`,
`UiSystem.pushModalController` (`yguilib/uisystem.d`),
`Controller.onSuspendByModal/onResumeByModal/modal()`
(`yguilib/controller/package.d`; `DefaultController.fModal` never set).
Only mocks override them (`source/guidemo/hover_button.d`,
`source/guidemo/pages/popupmenu_controller.d`). Real modality: dialogs in
the dialog layer (`controls/dialog.d` `showDialog` stack;
`DialogLayerComponent`; FocusSystem already scopes focus to the last
visible `modalRoot`). yvidtrim overlays are dialogs but
`MainController.handleKeyDown` still checks `activeOverlay` by hand
(`source/yvidtrim/controller.d` ~line 322-335).

## Tasks
1. Add `UiSystem.modalActive()` (true when the dialog layer has a visible
   dialog / a visible enabled `modalRoot`; reuse FocusSystem's scope
   logic via `yguilib.internal.common` rather than duplicating).
2. Add `@property bool inputUnderModal() const` to `Controller`
   (`DefaultController` returns false; settable via a protected setter or
   constructor flag). Screenshot and debug-draw controllers
   (`yguilib/utils/`) return true.
3. In `dispatchDiscreteEvent`: when `modalActive()`, input events
   (keyboard, text, mouse, wheel) skip controllers whose
   `inputUnderModal` is false. Window, quit, user and view events reach
   all controllers (dialog buttons emit view events the owner handles).
   Capture/bubble widget systems are unaffected (they already scope to
   the modal root).
4. Remove `pushModalController`, `pushModal`, `StackEntry.isModal`/
   `suspendedTarget`, `isModal`, `onSuspendByModal`, `onResumeByModal`,
   `modal()`, `fModal` and their tests/mock overrides.
5. Rename interface `ControllerStack` → `ControllerList` (use the `rename`
   skill); keep `pushController`/`popController`. Docstring: ordered
   handler list, newest first; not a modal stack.
6. Generic cancel (decision 4): today dialogs have no key handling;
   Esc is handled by controllers (yvidtrim
   `MainController.handleOverlayKeyDown`/`handleEscapeKey`
   `controller.d` ~348/377, guidemo `DialogsController.handleKeyDown`
   `dialogs_controller.d` ~96), which the barrier now blocks. Add
   a cancel event in the current style of `controls/dialog.d` (a
   `dialogCancelEvent` string constant if phases 3–5 have not run,
   else `DialogEvents.cancel`; phase 4 migrates it with the rest).
   The dialog-layer system
   (`widget/internal/dialog_layer_system.d`, bubble pass, so a text
   edit's capture Esc still wins) turns an unconsumed Esc without
   modifiers into a `cancel` view event from the top visible dialog
   (event widget = the dialog, so `viewWidget` routing reaches its
   owner) and consumes the key. Dialogs never close themselves; the
   owner decides. Esc with no dialog shown is untouched.
7. Migrate dialog Esc handling to `cancel`:
   - guidemo dialogs page: `cancel` for its own dialog → `closeTop`;
     remove the keyDown Esc path and `ownsTopDialog` if unused.
   - yvidtrim: `cancel` closes help/info; for the export overlay it
     closes only when `exportFinished` (otherwise ignored). Esc with no
     overlay still leaves fullscreen in `MainController` (barrier is
     off then).
   - yvidtrim behaviour change: `?` and Ctrl+Alt+I only open the help
     / info dialog, they no longer toggle it. While any dialog is open
     the barrier blocks them (no-op); close with Esc or backdrop.
     Replace `toggleOverlay` calls with an open-only helper and update
     the help text and tests that expect toggling.
   - Drop manual `activeOverlay` key guards in `handleKeyDown` that the
     barrier now covers.
8. Tests: barrier blocks keys to a normal controller while a dialog is
   shown, passes them to an opted-in controller, passes view events to
   all; nested dialogs (guidemo dialogs page pattern); Esc emits
   `cancel` from the top dialog only; Esc in a focused text edit inside
   a dialog reverts the edit and emits no `cancel`; yvidtrim export
   overlay ignores `cancel` while running and closes after finish;
   `?` with help open is a no-op.
9. ARCHITECTURE.md: note the barrier and the `cancel` event under
   Dialogs; drop modal-controller mentions.

## Done when
`run_verify.d --checks` passes; no matches for `pushModal`,
`onSuspendByModal`, `onResumeByModal`, `ControllerStack\b`; smoke:
yvidtrim help/info/export overlays block shortcuts and close on Esc and
backdrop click (export only once finished); `?`/Ctrl+Alt+I open but do
not close; F12 screenshot works with a dialog open; guidemo nested
dialogs close top-first on Esc. Do not commit.
