# Phase 2: PopupMenu interaction controller

Overview: `plans/popupmenu.md`. Read `AGENTS.md`, `codestyle.md`, the
`gui-widget` skill, and `yguilib/source/yguilib/controls/popup_menu.d`
(phase 1) first. Use skill scripts, not raw grep/find.

References:
- Dispatch order: controllers newest-first, then `UiSystemController`
  (all widget systems) at the bottom (`internal/uisystem_impl.d:472-510`);
  `ControllerStack.pushController/popController` (`uisystem.d:15-19`).
- Keys: `Keycode` constants, `KeyShortcut` (`events/keyboard.d`).
- Event emission: `emitViewValueEvent` (`controls/common.d:181`).
- Click focus: `widget/internal/focus_system.d` (mouse press focuses the
  nearest focusable ancestor).

Deliverables:
1. Internal `PopupMenuController : DefaultController` (or the minimal
   `Controller` base that fits), owned by `PopupMenu`; `open` pushes it,
   `close` pops it. Check that push/pop is safe during dispatch (the
   dispatcher snapshots the stack); if not, defer via a flag handled at a
   safe point and document why.
2. Behaviour per the overview: key handling (Up/Down skip disabled and
   separators and wrap, Home/End, Enter activates the highlighted enabled
   item, Esc closes; every key/text event consumed while open); hover
   highlight from row enter/leave (row index = the event widget's
   position in `panel.children`, ignore hidden surplus rows); activation
   on mouse release over an enabled item, only if the press started
   inside the open menu (so the release of the right-click that opened
   the menu never activates); left or right button activates; press on
   the layer catcher closes and is consumed (no click-through). Disabled
   items: hover shows no highlight, clicks do nothing, menu stays open.
   Activation closes the menu, then sends `actionEvent` with
   `value[0] = index`, then `closedEvent`. Opening an already-open menu
   just moves it.
3. Focus: the menu never takes keyboard focus; a click inside the menu or
   on the catcher must not change the focused widget (a focused
   `TextEdit` keeps its session). Verify FocusSystem behaviour on a
   non-focusable hittable widget; if it clears focus, fix it in the
   narrowest way (e.g. the layer/panel opt out of click-focus) and test.
4. Window resize while open: the panel stays clamped (system already runs
   on layout); test via layer resize.
5. Headless unittests: keyboard navigation incl. skip/wrap and all-
   disabled menu; Enter/Esc; hover then click activates with correct
   index and event order; opening right-click release does not activate;
   outside click closes without activation; disabled click ignored; keys
   do not reach a controller below while open, and do after close; a
   focused TextEdit keeps focus and its draft across open/use/close.

Verify: both commands from the overview must pass. Report files changed.
