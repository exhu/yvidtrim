# Phase 3: EventId and runtime registry alongside string names

Part of [event-dispatch](event-dispatch.md) (see decision 1). Read
AGENTS.md and codestyle.md first.

## Background
View events are identified by `AppEvent.ViewData.eventName` (`string`,
`yguilib/events/package.d`). Renaming uses `ViewComponent.renameEvents`
(`string[string]`, `widget/package.d`) looked up per view ancestor in
`applyViewRenaming` (`widget/widget_view.d`). Other string maps: popup
menu `openEventMap`/`closedEventMap` (`controls/popup_menu.d`),
`WidgetBuilder.viewEvents`. `KeyboardEvent.keyToViewEvent`
(`widget/input_components.d` ~52) is never read: delete it (and its
test assert) in this phase instead of converting it.
`UserData.eventId` is a separate `uint`.
Background threads build view events by name (e.g. yvidtrim
`exportUpdateEvent` in `source/yvidtrim/controller.d` ~791), so during
the transition a name may arrive without an id. Names are never
registered implicitly (decision 1): until an app registers its names
(phase 5), such events keep a null id and are routed by name as today.

This phase adds the types and keeps ids and names in sync so later
phases can migrate incrementally with a green build.

## Tasks
1. New module `yguilib/source/yguilib/events/event_id.d`
   (`yguilib.events.event_id`):
   - `struct EventId { uint index; }` with `opEquals`, `toHash`,
     `bool isNull()`; `enum EventId nullEventId`.
   - `final class EventRegistry`: `register(string)` (asserts non-empty
     name; an already registered name returns its id and logs
     `tracef("event name re-registered: %s -> #%s", ...)`; first
     registration is silent), `find(string)` (never adds),
     `isRegistered(EventId)`, `name(EventId)` (`"#<index>"` when
     unknown), `length`. Storage: `string[]` names + `EventId[string]`
     index (lookup by name happens only at registration, not dispatch).
     Main-thread assert: the registry records the creating thread's
     `Thread.getThis().id` in its constructor and asserts it on every
     call. Do not reuse the `MessageBus` main-thread id: it is bound
     only while the event loop runs (`bindMainThread`), and apps
     register their sets before the loop starts (`app.d`).
   - Event sets: `struct EventName { string name; }` UDA;
     `S registerSet(S)(string prefix)` fills every `EventId` field of
     `S` (later also `ViewEventDef!T`, phase 6) with
     `register(prefix ~ "." ~ field)` or the UDA name (`static assert`
     on fields of other types) and stores the filled struct keyed by
     type (`TypeInfo` or `S.mangleof` → `void[]`/boxed copy; build-time
     lookup only). `S set(S)()` returns the stored copy and asserts the
     set was registered; `bool hasSet(S)()`. Registering a set again
     re-registers its names (trace logs) and replaces the stored copy
     with identical ids.
   - The registry starts empty: no seeded or reserved ids; index 0 is
     the null id, the first registered name gets index 1.
2. `UiSystem.events()` returns the instance's `EventRegistry`, created in
   `UiSystemImpl`'s constructor before any `pipeline.registerSystem`
   call (works headless, `Window` null), so systems can register their
   sets in their constructors. Add an empty
   `registerControlEvents(EventRegistry)` in yguilib (filled in phase 4)
   called right after the systems are registered.
3. Document the order in ARCHITECTURE.md: registry created, yguilib
   systems and controls register their sets, then the app/plugins.
4. `ViewData`: add `EventId id;` next to `eventName`; add
   `ViewAppEventBuilder(EventId)` / `.id(EventId)`. Bridge on the main
   thread in `UiSystemImpl.drainMessageBus` right after an event is
   popped (before `dispatchDiscreteEvent`): if `id` is null and
   `eventName` is set,
   `id = events.find(eventName)` (stays null when the name is not
   registered; never registers); if `eventName` is empty and `id` is
   set, `eventName = events.name(id)`. Name the helper `idFromName` so
   phase 5 can grep it away. `renameViewWidgetEvent` updates both.
   `equalsContent` compares `id` when both set, else names. Known
   transitional gap (document in a comment, gone in phase 5):
   `noRepeat` dedup runs in `MessageBus.send` on the sender's thread,
   before the bridge, so a name-only and an id-only copy of the same
   event are not deduplicated.
5. `EventIdMap`: small fixed-capacity linear map `EventId → EventId` on
   `SmallBuffer` (typical size 1–6; no AA, no GC on lookup); null target
   = suppress (mirrors `""` today). Unit tests.
6. `ViewComponent.renameIds` (`EventIdMap`) kept in sync with
   `renameEvents` via a setter that resolves names with `find` through
   the widget's `UiSystem` (unregistered names stay only in the string
   map). `applyViewRenaming` uses `renameIds` for events with an id and
   falls back to the string map for events without one.
7. Meson test target for `event_id.d`: re-registration returns the
   same id and logs at trace level (capture with a test `Logger`),
   `find` never adds (`length` unchanged), find/name round trip, empty
   registry has no names, `registerSet` with prefix and UDA, `set!S`
   returns the registered ids and asserts for an unregistered set,
   registering a set twice keeps its ids, registry isolation between two
   instances, bridge fills id from a registered name and name from id,
   bridge leaves id null for an unregistered name.

## Done when
`run_verify.d --checks` passes; existing behaviour unchanged (all string
paths still work); `applyViewRenaming` touches the string AA only for
events without an id; `search-code` shows `register(` called only from
`registerSet` and tests. Do not commit.
