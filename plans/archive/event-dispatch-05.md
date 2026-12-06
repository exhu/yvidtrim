# Phase 5: Migrate guidemo and yvidtrim, remove string names

Part of [event-dispatch](event-dispatch.md) (see decision 1). Requires
phase 4. Read AGENTS.md and codestyle.md first; use the `gui-widget`
skill.

## Background
yguilib now registers its own event sets at `UiSystem` creation (phase
4) and uses runtime `EventId`s, with temporary `string` builder
overloads, old yguilib string constants plus aliases in
`EventRegistry`, per-app
`registerLegacyEventNames`, and the `idFromName` bridge between
`ViewData.eventName` and `ViewData.id`. Apps still declare string
constants: yvidtrim `controller.d` (e.g.
`exportUpdateEvent`, sent from the export thread ~791), `media/
player.d`, `uitree/{mainview,overlays,timeline}.d`; guidemo `view.d`
and `pages/*_page.d` (~75 constants). Handlers compare strings in
if/else chains (e.g. `MainController.handleViewEvent`,
`handleOverlayViewEvent` in `source/yvidtrim/controller.d` ~540).
Handlers use `if` chains on ids, not `switch` (decision 1).

## Tasks
1. Per view (or per page in guidemo) declare an event-set struct of
   `EventId` fields replacing the string constants, e.g.
   `struct MainEvents` in `source/yvidtrim/uitree/` with prefix
   `"yvidtrim.main"`; guidemo pages use `"guidemo.<page>"`.
2. Registration follows the lifecycle in decision 1:
   - yvidtrim: `app.d` calls `app.ui.events.registerSet!MainEvents(
     ...)` before `new MainView`, passes the set through
     `MainViewParams`/`MainControllerParams` (`withEvents`). Tests that
     build `MainView`/`MainController` (`controller.d`, `view.d`) do the
     same with their own `UiSystem`.
   - guidemo: each page registers its set in its constructor and
     its controller reads it with `ui.events.set!PageEvents()`; this
     exercises the "view registers itself" path a plugin would use.
   - Background threads (export) receive the needed `EventId` captured
     on the main thread before the thread starts.
3. Builders get `EventId`s from the set; replace `renameEvents`/
   `viewEvents` string maps in app widget trees with `EventIdMap`
   builder calls.
4. Rewrite handler chains as `if (id == fEvents.foo)` chains (keep
   order, behaviour and comments). App code comparing old yguilib
   string constants switches to the yguilib sets
   (`ui.events.set!DialogEvents().close` ...).
5. Remove the transition bridge: `ViewData.eventName`, `idFromName`,
   the old yguilib string constants, `registerAlias`,
   `registerLegacyEventNames`, all `string` builder
   overloads, `ViewComponent.renameEvents` (string),
   `WidgetBuilder.viewEvents(string[string])`, `WidgetFixture.withView`
   string form.
6. `UserData`: replace `uint eventId` with `EventId id`; update callers
   (`controls/virtlist.d` ~1222, `internal/uisystem_impl.d` ~703,
   message bus and event tests). Tests register their names in their
   registry before use.
7. Add a unit test for dynamic extension: after a widget tree is built
   and dispatching, register a new event set, build a subtree using it,
   and check events reach a controller holding the new ids. Also test
   that registering the same set twice (view re-created) yields the
   same ids and trace-logs each re-registered name.

## Done when
`run_verify.d --checks` passes; no matches for `eventName`,
`idFromName`, `registerLegacyEventNames`, `string[string]
renameEvents`, `registerAlias`; `register(` only reached via
`registerSet` and tests; smoke: guidemo all pages
(buttons, tabs, scrollbars, virtlist, popup menus, dialogs, text edit,
video) and yvidtrim (transport, timeline scrub, overlays, export). Do
not commit.
