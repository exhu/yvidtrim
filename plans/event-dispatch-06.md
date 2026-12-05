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
   `void*[4]` (so the GC scans it conservatively; never `ubyte[]`) and a
   type tag (`TypeInfo` pointer or CTFE hash of `T.mangleof`).
   API: `set!T(T)`, `ref get!T()` (asserts tag), `T* peek!T()`, `bool
   empty()`, `clear()`. Constraints: `T.sizeof <= 32`,
   `T.alignof <= (void*).alignof`, `T` is a struct or scalar without
   destructor/postblit. Equality for `noRepeat`: tag + bitwise compare.
2. `struct ViewEventDef(T) { EventId id; }` with `AppEvent make(Widget w,
   T payload)`, `ref T payload(ref AppEvent)` (asserts id and tag), and
   `bool matches(in AppEvent)`; `ViewEventDef!void` for no payload.
   Declared as `enum fooEvent = ViewEventDef!Foo(eventId!"foo");` —
   `fooEvent.id` stays usable in `switch`.
3. Replace `ViewData.value`/`data` and `UserData.data` with
   `ViewPayload payload`; `ViewAppEventBuilder.value/valueArray/data` →
   `payload!T(T)`.
4. Define payload structs for every current use, e.g. `VideoPresented
   { long ptsUs; uint generation; }`, `VideoEos { uint generation; }`,
   `ScrollPos { long offset; }`, `TabIndex { size_t index; }`,
   `MenuItem { size_t index; }`, `DragState { bool active; }`,
   `TimelineSeek { long ms; }` (or µs — pick and document one unit),
   `TextEditPayload` as a struct (string slices + selection) if it fits,
   otherwise a struct holding the class ref. Migrate senders and
   receivers in yguilib, guidemo and yvidtrim (`search-code` for
   `view.value[`, `.view.data`, `valueArray(`, `.data(`).
5. TabControl's in-transit edit becomes `ev.view.payload.set(TabIndex(i))`
   in the translator; document in `WidgetView.translateEventForViewWidget`
   that translators may replace the payload.
6. Tests: payload type mismatch asserts; GC safety (store a class ref
   and string, run `GC.collect()`, read back); `noRepeat` equality;
   cross-thread send through `MessageBus`.

## Done when
`run_verify.d --checks` passes; no matches for `view.value[`,
`ViewData.value`, `valueArray`, `cast(TextEditPayload)`; smoke: video
playback/EOS, scrollbars, tabs, popup menus, text edit commit in guidemo
and yvidtrim timeline seek/scrub. Do not commit.
