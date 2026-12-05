# Phase 4: Migrate yguilib to EventId

Part of [event-dispatch](event-dispatch.md). Requires phase 3. Read
AGENTS.md and codestyle.md first; use the `gui-widget` skill.

## Background
Phase 3 added `EventId`, `eventId!"name"`, `EventIdMap`, and
`ViewData.id` populated alongside `eventName`. yguilib still declares
event names as strings: `enum ...Event = "..."` constants in
`controls/{dialog,popup_menu,scrollable_textbox,scrollbars,tabcontrol,
text_input,ui_layers,virtlist}.d` and in widget systems
(`widget/internal/{input,text_edit,video,scroll}_system.d`, button
support). Registration structs carry `string eventName`
(`scrollbars.d` ~364 `orDefault(reg.eventName, ...)`, `tabcontrol.d`
~321/368 `eventNameFromViewWidget`, `virtlist.d` ~284); `scrollbars.d`
~1831 builds `name ~ "Pos"` at build time.

## Tasks
1. Convert every yguilib event-name constant to `enum EventId fooEvent =
   eventId!"foo";` (keep the same string so apps keep working through
   the phase-3 bridge).
2. Component/builder fields that hold event names (`ButtonComponent`
   action event, `VideoSurface.presentedEventName`, `TextEditComponent.
   editedEvent`, `Focus.keyToViewEvent`, popup menu maps, registration
   structs) become `EventId` / `EventIdMap`. Builder setters accept
   `EventId`; keep a temporary `string` overload that forwards via
   `eventIdOf` (removed in phase 5).
3. Derived names (`name ~ "Pos"`, `eventNameFromViewWidget`): replace
   with explicit `EventId` parameters on the registration struct, or a
   CTFE helper `eventId!(base ~ "Pos")` where the base is a template
   argument. No runtime string building.
4. yguilib handlers comparing `ev.view.eventName == ...` switch on
   `ev.view.id` (`switch (ev.view.id.hash) { case fooEvent.hash: ... }`
   or `if (ev.view.id == fooEvent)`).
5. Debug registry: register yguilib names at module/system construction
   (or lazily on first build) for log output.
6. Update yguilib tests (`controls/testing.d` mocks, `WidgetFixture`
   `withView`).

## Done when
`run_verify.d --checks` passes; `search-code` finds no
`eventName ==`/`string[string]` event maps under `yguilib/source`
(except the temporary string overloads); guidemo and yvidtrim unchanged
and still build. Do not commit.
