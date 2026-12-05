# Phase 5: Migrate guidemo and yvidtrim, remove string names

Part of [event-dispatch](event-dispatch.md). Requires phase 4. Read
AGENTS.md and codestyle.md first; use the `gui-widget` skill.

## Background
yguilib now uses `EventId` (phase 4) with temporary `string` overloads
and `ViewData.eventName` kept for the transition. Apps still declare
string constants: yvidtrim `controller.d` (e.g. `exportUpdateEvent`),
`media/player.d`, `uitree/{mainview,overlays,timeline}.d`; guidemo
`view.d` and `pages/*_page.d` (~75 constants). Handlers compare strings in
if/else chains (e.g. `MainController.handleViewEvent`,
`handleOverlayViewEvent` in `source/yvidtrim/controller.d` ~540).

## Tasks
1. Convert app constants to `enum EventId ... = eventId!"..."`; use
   app-prefixed names (`"yvidtrim.exportUpdate"`) to keep the namespace
   clear.
2. Rewrite handler chains as `switch (ev.view.id.hash)` with `case
   x.hash:` (or `final switch` helpers where natural). Keep behaviour and
   comments.
3. Replace `renameEvents`/`viewEvents` string maps in app widget trees
   with `EventIdMap` builder calls.
4. Remove the transition bridge: `ViewData.eventName`, `eventIdOf`, all
   `string` overloads, `ViewComponent.renameEvents` (string),
   `WidgetBuilder.viewEvents(string[string])`, `WidgetFixture.withView`
   string form.
5. `UserData`: replace `uint eventId` with `EventId id`; update callers
   (`controls/virtlist.d` ~1261, message bus and event tests).
6. Logging: event stats / trace output uses `eventIdName` (debug) or the
   hex id.

## Done when
`run_verify.d --checks` passes; no matches for `eventName`,
`eventIdOf`, `string[string] renameEvents`; smoke: guidemo all pages
(buttons, tabs, scrollbars, virtlist, popup menus, dialogs, text edit,
video) and yvidtrim (transport, timeline scrub, overlays, export). Do not
commit.
