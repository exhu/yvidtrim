# Phase 03: `PopupMenu` Modal Safety & Drop `inputUnderModal` Default

Ensure an open `PopupMenu` cannot intercept input under a newly opened dialog,
and remove `inputUnderModal = true` from `WidgetViewControllerBase` and
`PopupMenuController`.

## Changes

1. **Close/suppress `PopupMenu` when a modal dialog is shown:**
   - In `yguilib/source/yguilib/controls/dialog.d` (`showDialog`) or
     `yguilib/source/yguilib/widget/internal/popup_menu_system.d`, ensure an
     open `PopupMenu` does not swallow `keyDown`/`keyUp`/`textInput`/
     `textEditing`/`mouseWheel` behind a modal dialog (e.g., `PopupMenuSystem`
     skips capture when a `dialogLayer` modal root is active above
     `popupMenuLayer`, or `showDialog` closes any open menu).
   - Remove `inputUnderModal = true;` from `PopupMenuController` in
     `yguilib/source/yguilib/controls/popup_menu.d` (since `PopupMenuSystem`
     already forwards captured input and `InputSystem` emits `view` events).
2. **Remove `inputUnderModal = true;` from `WidgetViewControllerBase`:**
   - In `yguilib/source/yguilib/widget/widget_view.d`, remove
     `inputUnderModal = true;` from `WidgetViewControllerBase` constructor so
     composite controllers default to `inputUnderModal == false`.
   - Update any tests that previously asserted `stbCtrl.inputUnderModal` (such
     as `source/yvidtrim/controller.d`) or relied on
     `WidgetViewControllerBase.inputUnderModal == true`.
3. **Tests:**
   - Add/update tests verifying `WidgetViewControllerBase` defaults
     `inputUnderModal` to `false`, and verify `ScrollableTextBox`, `Scrollbar`,
     `TabControl`, `VirtList`, `TextInput`, and `PopupMenu` all function inside
     modal dialogs while remaining blocked behind them.

## Verification

- Run `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` and
  confirm all static checks, build, and tests pass.
