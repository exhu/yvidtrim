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
6. yvidtrim: drop manual `activeOverlay` key guards that the barrier now
   covers; keep the overlay's own Esc/close handling (it must live in a
   handler that still receives keys under modal: either the dialog's
   widget keys (`Focus.keyToViewEvent`) or a controller with
   `inputUnderModal`). Prefer dialog-local key → view event.
7. Tests: barrier blocks keys to a normal controller while a dialog is
   shown, passes them to an opted-in controller, passes view events to
   all; nested dialogs (guidemo dialogs page pattern).
8. ARCHITECTURE.md: note the barrier under Dialogs; drop modal-controller
   mentions.

## Done when
`run_verify.d --checks` passes; no matches for `pushModal`,
`onSuspendByModal`, `onResumeByModal`, `ControllerStack\b`; smoke:
yvidtrim help/info/export overlays block shortcuts and close on Esc and
backdrop click; F12 screenshot works with a dialog open; guidemo nested
dialogs. Do not commit.
