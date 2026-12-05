# Phase 3: EventId type alongside string names

Part of [event-dispatch](event-dispatch.md). Read AGENTS.md and
codestyle.md first.

## Background
View events are identified by `AppEvent.ViewData.eventName` (`string`,
`yguilib/events/package.d`). Renaming uses `ViewComponent.renameEvents`
(`string[string]`, `widget/package.d`) looked up per view ancestor in
`applyViewRenaming` (`widget/widget_view.d`). Other string maps:
`Focus.keyToViewEvent` (`widget/input_components.d`), popup menu
`openEventMap`/`closedEventMap` (`controls/popup_menu.d`),
`WidgetBuilder.viewEvents`. `UserData.eventId` is a separate `uint`.
Background threads build view events too (e.g. yvidtrim
`exportUpdateEvent`), so ids must not need runtime registration.

This phase adds the new type and populates it in parallel with strings so
later phases can migrate incrementally with a green build.

## Tasks
1. New module `yguilib/source/yguilib/events/event_id.d`
   (`yguilib.events.event_id`):
   - `struct EventId { ulong hash; }` with `opEquals`, `toHash`,
     `bool isNull()`; `enum EventId nullEventId`.
   - `template eventId(string name)` → `enum EventId` via CTFE FNV-1a 64
     of `name`; `static assert(name.length > 0)`.
   - Runtime `EventId eventIdOf(string name)` (same hash) for the
     transition period only.
   - Debug-only name registry (`debug` block, mutex-protected):
     `registerEventName(EventId, string)` asserting no collision with a
     different name; `string eventIdName(EventId)` for logs
     (`"#<hex>"` when unknown).
2. `ViewData`: add `EventId id;` next to `eventName`.
   `ViewAppEventBuilder(string)`/`.eventName(string)` also set `id`
   (`eventIdOf`); add `ViewAppEventBuilder(EventId)` / `.id(EventId)`.
   `renameViewWidgetEvent` updates both. `equalsContent` compares `id`.
3. `EventIdMap`: small fixed-capacity sorted or linear map
   `EventId → EventId` built on `SmallBuffer` (typical size 1–6; no AA,
   no GC on lookup); `null` target = suppress (mirrors `""` today).
   Unit tests.
4. Add `ViewComponent.renameIds` (`EventIdMap`) populated from
   `renameEvents` assignments via a setter so both stay in sync during the
   transition; `applyViewRenaming` uses `renameIds`.
5. Meson test target for `event_id.d`; tests for CTFE constancy
   (`enum`, usable in `switch`), runtime/CTFE hash equality, debug
   collision assert.

## Done when
`run_verify.d --checks` passes; existing behaviour unchanged (all string
paths still work); `applyViewRenaming` no longer touches an AA. Do not
commit.
