# Event-Dispatch Phase 2 Follow-Up

> **Status: Resolved** (implemented via Option 1 in
> `plans/event-dispatch-phase2.md`: `mouseWheel` and click-activation moved
> into `InputSystem` / `ScrollableTextBoxKeySystem`, `TextInputKeySystem` and
> `ScrollableTextBoxKeySystem` scope to `scopeRootFromRoot`, `PopupMenuSystem`
> handles popup-menu capture input and `showDialog` closes any open menu, and
> `inputUnderModal = true` was removed from `WidgetViewControllerBase` and
> `PopupMenuController`).
>
> Later, `ScrollableTextBoxKeySystem` was replaced by the generic
> `KeyEventsSystem` with `KeyEvents` components. Its capture priority is
> `keyEventsCapturePriority` (`widgets/system.d`).

Status check of the `TODO.md` item regarding `inputUnderModal` on composite
controllers and `PopupMenuController`.

## Current State

The `TODO.md` concern is still valid, though the exact failure mode differs
between mouse/view events and keyboard events:

1. **`inputUnderModal = true` is still set on both:**
   - `WidgetViewControllerBase` (`yguilib/source/yguilib/widget/widget_view.d`)
     sets `inputUnderModal = true` in its constructor, so every composite
     controller inheriting from it (`ScrollableTextBoxWidgetViewController`,
     `ScrollbarWidgetViewController`, `TabControlWidgetViewController`,
     `VirtListWidgetViewController`, and `TextInputWidgetViewController`)
     bypasses `modalBarrier` in `UiSystemImpl.dispatchToControllers`
     (`yguilib/source/yguilib/internal/uisystem_impl.d`).
   - `PopupMenuController` (`yguilib/source/yguilib/controls/popup_menu.d`)
     also sets `inputUnderModal = true`.

2. **What is already blocked vs. what still leaks:**
   - **View-only composite controllers** (`ScrollbarWidgetViewController`,
     `TabControlWidgetViewController`, `VirtListWidgetViewController`):
     These only handle `AppEvent.Kind.view` events (which `modalBarrier` does
     not filter anyway). Because `InputSystem.handleMouseDown`
     (`yguilib/source/yguilib/widget/internal/input_system.d`) stops at the
     first `handleInput = true` widget in `VisibleWidgets`—and `dialogLayer`
     is a full-window `handleInput = true` backdrop—raw clicks and drags
     behind a dialog are already blocked before `view` events are emitted.
   - **Raw-input handling in `ScrollableTextBoxWidgetViewController`**
     (`yguilib/source/yguilib/controls/scrollable_textbox.d`):
     - `mouseButtonDown` and `mouseWheel` go through `findHitInVisible`, which
       checks for occluding `handleInput` widgets in `VisibleWidgets`. That
       blocks hits behind `dialogLayer`'s full-screen backdrop when
       `VisibleWidgets` is populated, but falls back to unoccluded
       `viewWidgets` when `VisibleWidgets` is empty and does not check
       `modalRoot` directly.
     - `keyDown` goes through `findKeyboardTarget`, which does **not** check
       `modalRoot` / `scopeRootFromRoot`. If a `ScrollableTextBox` behind a
       dialog was previously clicked (`fActiveWidget`) or is in
       `visibleWidgets`, scroll keys (`j`/`k`/`Up`/`Down`/`PageUp`/`PageDown`/
       `Ctrl+Home`/`Ctrl+End`) still scroll the background textbox and consume
       the key while the dialog is open.
   - **Popup menu under a dialog:** `PopupMenuController.handleInputEvent`
     consumes `keyDown`, `keyUp`, `textInput`, `textEditing`, and `mouseWheel`
     whenever it is on the stack. If a dialog opens while a popup menu is open,
     the menu still intercepts input under the modal.

## Options for Improvement

### 1. Move raw input into `WidgetSystem`s and drop `inputUnderModal = true`

- `AppEvent.Kind.view` events already bypass `modalBarrier`, so
  `WidgetViewControllerBase` subclasses that only react to `view` events
  (`Scrollbar`, `TabControl`, `VirtList`, `TextInput` view events) do not need
  `inputUnderModal = true` at all.
- Move `mouseWheel` hit-testing/dispatch (and `ScrollableTextBox`
  click-activation / scroll-key routing) into `InputSystem` / `WidgetSystem`s,
  which already own `VisibleWidgets` occlusion and `scopeRootFromRoot` modal
  scoping.
- **Trade-off:** Cleanest long-term architecture, but requires adding
  `mouseWheel` dispatch to `InputSystem` (or a dedicated scroll system) and
  refactoring `ScrollableTextBoxWidgetViewController`.

### 2. Enforce modal scope in `WidgetView` / raw-input controllers

- Keep `inputUnderModal = true` only on controllers that genuinely handle raw
  events (not on `WidgetViewControllerBase` itself), and gate
  `ScrollableTextBoxWidgetView.findHitWidget` and `findKeyboardTarget` against
  `scopeRootFromRoot` (`yguilib/source/yguilib/internal/common.d`) so targets
  outside the active modal subtree are ignored.
- Close (or suspend) any open `PopupMenu` when a dialog opens on `dialogLayer`.
- **Trade-off:** Small, localized change, but any future controller that
  handles raw mouse/key events with `inputUnderModal = true` must remember to
  check the modal scope.

### 3. Replace boolean `inputUnderModal` with modal-scope-aware dispatch

- Instead of a global `bool inputUnderModal`, allow a controller to bind to a
  scope root widget (or top dialog), or have `UiSystem` check whether a
  controller belongs to the active `modalRoot` before dispatching input.
- **Trade-off:** Useful if stacked dialogs ever need per-dialog controllers
  where dialog B blocks dialog A's controllers, but adds controller-lifecycle
  complexity that is unnecessary if controls rely on `WidgetSystem`s plus
  `view` events.
