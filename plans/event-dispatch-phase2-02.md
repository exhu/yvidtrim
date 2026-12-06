# Phase 02: Scope `ScrollableTextBox` & `TextInput` Keys in `WidgetSystem`s

Move the remaining raw `keyDown` handlers out of
`ScrollableTextBoxWidgetViewController` and `TextInputWidgetViewController` into
`WidgetSystem`s scoped by `scopeRootFromRoot`.

## Changes

1. **Move unfocused `ScrollableTextBox` scroll keys into
   `ScrollableTextBoxKeySystem`:**
   - In `yguilib/source/yguilib/controls/scrollable_textbox.d`:
     - Keep focused-box scroll keys in `ScrollableTextBoxKeySystem`
       `SystemPhase.capture` (before app shortcuts like `j`/`k`).
     - Add `SystemPhase.event` (bubble pass, after controllers) to
       `ScrollableTextBoxKeySystem` for the unfocused `findKeyboardTarget`
       fallback.
     - Scope `findKeyboardTarget` (both `fActiveWidget` and `visibleWidgets` /
       `viewWidgets` fallback) to `scopeRootFromRoot(ctx.root)`
       (`yguilib/source/yguilib/internal/common.d`) so only boxes inside the
       active modal subtree (`w is scopeRoot || w.isChildOf(scopeRoot)`) are
       eligible.
     - Remove the `AppEvent.Kind.keyDown` branch from
       `ScrollableTextBoxWidgetViewController.handleEvent`.
2. **Move `TextInput` clipboard keys out of `TextInputWidgetViewController`:**
   - In `yguilib/source/yguilib/controls/text_input.d`:
     - Move `handleKeyDown` (Ctrl+C/V/X/A on `uiSystem.focusedWidget()`) into a
       `WidgetSystem` (e.g. `TextInputKeySystem` registered by
       `registerTextInput`) so `TextInputWidgetViewController` only handles
       `AppEvent.Kind.view` events.
     - Remove the `AppEvent.Kind.keyDown` branch from
       `TextInputWidgetViewController.handleEvent`.
3. **Tests:**
   - Add unit tests in `scrollable_textbox.d` verifying scroll keys do not
     scroll a background `ScrollableTextBox` when a modal dialog is open, and
     do scroll a `ScrollableTextBox` inside the open dialog.
   - Verify `TextInput` clipboard shortcuts work in focused inputs (including
     inside dialogs) via `text_input.d` tests.

## Verification

- Run `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` and
  confirm all static checks, build, and tests pass.
