# Phase 6: Typed ViewPayload and event definitions

Part of [event-dispatch](event-dispatch.md). Requires phase 5. Read
AGENTS.md and codestyle.md first; use the `gui-widget` skill.

## Background
`AppEvent.ViewData` carries `ulong[4] value` and `Object data`;
`UserData` carries `Object data`. Senders and receivers agree by
convention, e.g. `VideoSystem.sendPresented` (`widget/internal/
video_system.d` ~255) packs pts/generation into `value[0..1]`; yvidtrim
`handleViewEvent` casts them back and treats timeline seek `value[0]` as
ms (`source/yvidtrim/controller.d` ~540). TabControl writes the tab index
into `value[0]` inside `translateEventForViewWidget` (`controls/
tabcontrol.d` ~442). Text edit commits allocate a `TextEditPayload`
object per commit and receivers downcast (`text_edit_system.d` ~300,
`source/guidemo/pages/textedit_controller.d` ~97). `AppEvent`s live in
the `MessageBus` ring buffer and cross threads.

## Tasks
1. New `yguilib.events.payload`: `struct ViewPayload` with storage
   `void*[5]` (40 bytes; the GC scans it conservatively; never
   `ubyte[]`) and a type tag: a 64-bit CTFE hash of `T.mangleof` (not
   `TypeInfo`, whose identity can differ across shared libraries, e.g.
   plugins). Debug builds may also keep `T.stringof` for assert
   messages. `set!T` zero-fills all 40 bytes before writing `T`, so
   padding never holds stale data.
   API: `set!T(T)`, `ref get!T()` (asserts tag), `T* peek!T()`, `bool
   empty()`, `clear()`. Constraints (`static assert` in `set!T`):
   `T.sizeof <= 40`, `T.alignof <= (void*).alignof`, `T` is a struct or
   scalar without destructor/postblit. Equality for `noRepeat`: tag +
   bitwise compare.
   Size rationale (document on `ViewPayload`): 40 bytes equals today's
   `value` (32) + `data` (8) and fits every current payload; a payload
   that does not fit stores a class or array reference (8 or 16 bytes,
   kept alive by the GC scan) — an explicit allocation instead of a
   bigger `AppEvent` for all events, including high-rate mouse motion.
2. `struct ViewEventDef(T) { EventId id; }` with `AppEvent make(Widget w,
   T payload)`, `ref T payload(ref AppEvent)` (asserts id and tag), and
   `bool matches(in AppEvent)`; `ViewEventDef!void` for no payload.
   Declared as a field of an event set (`ViewEventDef!VideoPresented
   presented;`); `registerSet` fills its `id` like plain `EventId`
   fields, in yguilib sets (`ScrollbarEvents`, `TabControlEvents`,
   `TextEditEvents` ...) and app sets alike. Debug builds record the
   payload type per id in `EventRegistry` and assert that two sets
   registering the same name agree on `T`.
3. Replace `ViewData.value`/`data` and `UserData.data` with
   `ViewPayload payload`; `ViewAppEventBuilder.value/valueArray/data` →
   `payload!T(T)`.
4. Define payload structs for every current use, e.g. `VideoPresented
   { long ptsUs; uint generation; }`, `VideoEos { uint generation; }`,
   `ScrollPos { long offset; }`, `TabIndex { size_t index; }`,
   `MenuItem { size_t index; }`, `DragState { bool active; }`,
   `TimelineSeek { long ms; }` (or µs — pick and document one unit),
   `TextEditPayload` becomes a struct (`string text; size_t cursor,
   selStart, selEnd;`, 40 bytes; no per-commit allocation), and the
   text edit selection event gets a `TextSelection` struct instead of
   `value[0..2]`. The packed unions using `AppEventViewValueMixin`
   (`MouseEvent.AppEventViewValue`, 28 bytes;
   `ScrollableArea.AppEventViewValue`, ≤ 32 bytes) become plain payload
   structs; drop the mixin and its `ulong[4]` `raw`/`fromRaw`. Migrate
   senders and receivers in yguilib, guidemo and yvidtrim (`search-code` for
   `view.value[`, `.view.data`, `valueArray(`, `.data(`).
5. TabControl's in-transit edit becomes `ev.view.payload.set(TabIndex(i))`
   in the translator; document in `WidgetView.translateEventForViewWidget`
   that translators may replace the payload.
6. Tests: payload type mismatch asserts; GC safety (store a class ref
   and string, run `GC.collect()`, read back); a 40-byte
   `TextEditPayload` round trip; a 41-byte type fails to compile
   (`__traits(compiles, ...)`); `noRepeat` equality, including a
   padded struct set into payloads that previously held different
   data (must compare equal); same-layout different types differ;
   cross-thread send through `MessageBus`.

## Done when
`run_verify.d --checks` passes; no matches for `view.value[`,
`ViewData.value`, `valueArray`, `cast(TextEditPayload)`,
`AppEventViewValueMixin`, `class TextEditPayload`; smoke: video
playback/EOS, scrollbars, tabs, popup menus, text edit commit in guidemo
and yvidtrim timeline seek/scrub. Do not commit.
