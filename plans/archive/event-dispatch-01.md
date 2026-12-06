# Phase 1: Capture/bubble dispatch, drop UiSystemController

Part of [event-dispatch](event-dispatch.md). Read AGENTS.md and
codestyle.md first; use the `gui-widget` skill for controller/system work.

## Background
`UiSystemImpl.dispatchDiscreteEvent` (`yguilib/internal/uisystem_impl.d`
~line 513) walks controllers newest-to-oldest and stops on
`HandleResult.consume`. Widget systems run only through
`UiSystemController` (`yguilib/internal/uisystem_controller.d`), inserted
at the bottom with `ControllerStackStorage.pushBottom`, so app controllers
see every key first. Workarounds documented in ARCHITECTURE.md: app
controllers must never consume Tab/Shift+Tab/F6 and must skip 1-key
shortcuts while `UiSystem.textInputActive()`; ScrollableTextBox gets scroll
keys "first" by special handling. `WidgetSystemPipeline.handleEvent`
(`widget/internal/system_pipeline.d` ~line 100) runs `SystemPhase.event`
systems by priority (FocusSystem -100, InputSystem 0, ButtonSystem,
TextEditSystem, popup menu system).

## Goal
Dispatch order per discrete event:
1. **capture**: widget systems that must win over app shortcuts.
2. **controllers**: top-down, stop on `consume` (unchanged).
3. **bubble**: remaining widget-system handling (current `handleEvent`).

## Tasks
1. Add `SystemPhase.capture` and
   `SystemEventResult WidgetSystem.handleCaptureEvent(in AppEvent, ref
   WidgetSystemContext)` (default: not consumed) in `widget/system.d`;
   pipeline gets `handleCaptureEvent(event, window)` mirroring
   `handleEvent` (own priority-sorted list).
2. Move into capture (consume only what they act on):
   - FocusSystem: Tab/Shift+Tab/F6/Shift+F6.
   - TextEditSystem: while a text edit is focused (`textInputActive()`,
     not only while a session is active: a session starts on the first
     edit), consume text/IME events and every keyDown without
     Ctrl/Alt/Gui. Printable keys must be consumed even though
     `handleKeyDown` (`text_edit_system.d` ~379) returns false for them
     (their text arrives as `textInput`); otherwise `q` reaches app
     shortcuts (guidemo quit, yvidtrim `m`/`f`/`v`). F-keys and
     Ctrl/Alt/Gui shortcuts pass through unless the system acts on
     them. Keep current Esc semantics (revert + consume).
   - Popup menu system: keys/text/wheel while a menu is open (it already
     "eats" them; make it explicit here).
   - Focused ScrollableTextBox scroll keys and focused button Enter/Space.
   Mouse events stay in bubble (hit-testing already targets widgets).
3. `dispatchDiscreteEvent`: run capture first; if consumed, skip
   controllers and bubble. Then controllers; then bubble unless a
   controller consumed. Map `SystemEventResult.requestUpdateView` to
   `batch.needRender` (as `UiSystemController.updateView` returning true
   did). Quit/window-close default handling from `DefaultController`
   must still work when no app controller handles it (move it into
   `dispatchDiscreteEvent` after the controller loop). It applies only
   when no controller *consumed* `windowClose`/`appQuit`, so an app can
   still intercept quit (e.g. to confirm).
4. Delete `UiSystemController` and its module/test/meson entries; delete
   `ControllerStackStorage.pushBottom` (and its test) if unused.
5. Remove now-redundant guards in app controllers: `textInputActive()`
   checks for 1-key shortcuts in `source/yvidtrim/controller.d`, guidemo
   controllers (`search-code` for `textInputActive`), and Tab/F6
   pass-through code. Keep `UiSystem.textInputActive()` itself if still
   used elsewhere.
6. Tests: add dispatch-order tests in `uisystem_impl.d` (capture consumes
   before controller; controller consumes before bubble; bubble runs when
   nobody consumes; `q` keyDown with a focused text edit, editing or
   not, never reaches a controller; a controller consuming `appQuit`
   prevents the default quit). Update existing tests relying on
   `UiSystemController`.
7. Update ARCHITECTURE.md flow 1 diagram (capture → controllers →
   bubble); remove the convention notes the change makes obsolete. Keep
   under 250 lines.

## Done when
`run_verify.d --checks` passes; no `UiSystemController`/`pushBottom`;
smoke: yvidtrim shortcuts work, typing in guidemo text edit page does not
trigger page shortcuts, Tab/F6 focus cycling, popup menus. Do not commit.
