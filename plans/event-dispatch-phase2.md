# Event-Dispatch Phase 2 Follow-Up Plan

Remove the `inputUnderModal = true` workaround from `WidgetViewControllerBase`
(and `PopupMenuController`) by routing raw mouse wheel, click-activation, and
scroll/clipboard key handling through `WidgetSystem`s, so `dialogLayer`
occlusion and `scopeRootFromRoot` modal boundaries are enforced uniformly.

## Status

| Phase | Description | Status |
| --- | --- | --- |
| [Phase 01](event-dispatch-phase2-01.md) | Mouse wheel & click-activation via `InputSystem` | Pending |
| [Phase 02](event-dispatch-phase2-02.md) | Scope `ScrollableTextBox` & `TextInput` keys in `WidgetSystem`s | Pending |
| [Phase 03](event-dispatch-phase2-03.md) | `PopupMenu` modal safety & drop `inputUnderModal` default | Pending |
| [Phase 04](event-dispatch-phase2-04.md) | Docs, `TODO.md` cleanup, and full verification | Pending |

## Context

- `TODO.md` item: `event-dispatch phase 2 follow-up: scrolling inside dialogs`.
- Summary & options analysis: `documentation/event-dispatch-followup.md`.
- `AppEvent.Kind.view` events already bypass `modalBarrier` in
  `UiSystemImpl.dispatchToControllers`; only raw `isKeyboardEvent()` and
  `isMouseEvent()` are filtered when `modalActive()` is true.
