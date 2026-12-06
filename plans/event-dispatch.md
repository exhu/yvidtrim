# Event dispatch redesign (controller list, typed events, update flow)

## Context
Review of TODO.md item 1 and notes.md against the code (2026-12-05):

- `ControllerStackStorage` is an ordered handler list. Apps push every
  controller once at startup and never pop; dispatch walks top-down and
  stops on `consume`. The modal API is dead: no real `pushModalController`
  call, `DefaultController.fModal` is never set, dispatch/update/updateView
  never check `isModal`. yvidtrim modality is model state
  (`activeOverlay`) checked by hand in `MainController.handleKeyDown`.
- `UiSystemController` (focus, input, text edit, popup menu systems) sits
  at the bottom (`pushBottom`), so app controllers see keys before the
  focused widget. Hence conventions in ARCHITECTURE.md: never consume
  Tab/Shift+Tab/F6, skip 1-key shortcuts while `textInputActive()`.
- `Kind.widgetSystem` events bypass controllers (second dispatch path);
  video uses it for wakes, then re-emits `videoPresented` as a view event.
- `ViewData` payload is untyped: `ulong[4] value` (meaning by convention,
  casts everywhere; TabControl mutates `value[0]` in transit) and
  `Object data` (downcast + class allocation per text commit). `UserData`
  has a separate `uint eventId` scheme.
- String event ids: no GC allocation in dispatch (slices), but one AA hash
  per view ancestor in `passViewEvent`, string-compare chains in handlers,
  string compares in `noRepeat`, and typos compile silently. ~100
  `enum ...Event = "..."` constants across 24 files; `string[string]` maps
  in `ViewComponent.renameEvents`, popup menu maps,
  `WidgetBuilder.viewEvents` (`KeyboardEvent.keyToViewEvent` is never
  read: dead).
- Update triggers overlap: `HandleResult.Result {nothing, update,
  updateView, quit}` (cannot request update *and* view), `onTimer` bool
  with special meaning, `sendUpdate()`, and `Result.update` broadcasts
  `update()` to every controller.

Outcome: input priority and modal blocking enforced by dispatch, not by
convention; typed event ids from a runtime registry that apps and
plugins can extend at any time; typed, checked payloads; one way to
express "what changed" from any controller hook.

## Decisions (recommended; revisit in review)
1. **Event ids**: runtime registry, extensible at any time (e.g. plugins
   that build their UI after startup).
   - `struct EventId { uint index; }`: dense index into the registry,
     `0` = null. Plain value: copyable to any thread, cheap to compare,
     usable as an array index (dispatch tables, bitsets). Not stable
     across runs: never persist ids, persist names.
   - `final class EventRegistry`, owned by `UiSystem` (`ui.events`), a
     plain name → id map:
     - `EventId register(string name)`: the only way to create an id.
       Registering an existing name is not an error: it returns the
       existing id (a re-created view or reloaded plugin gets its old
       ids) and logs it at trace level (`"event name re-registered:
       <name> -> #<index>"`), so accidental sharing between owners is
       visible in `SDL_LOGGING=app=trace` output.
     - `EventId find(string)`: lookup only, never adds (null if absent).
     - `bool isRegistered(EventId)`, `string name(EventId)` for logs.
     - Append-only, never unregisters. All calls on the main thread
       (asserted); other threads only carry ids.
   - **Register before use**: names are never added implicitly. Nothing
     in dispatch, builders, renaming or the transition bridge calls
     `register`; they take `EventId`s, or resolve a name with `find`.
     Builders, `EventIdMap` inserts and `ViewAppEventBuilder(EventId)`
     assert `!id.isNull && events.isRegistered(id)` where a registry is
     reachable (debug-time check for ids from another `UiSystem` or
     uninitialised fields).
   - Names are namespaced by convention: `"<owner>.<group>.<name>"`
     (`"yguilib.scrollbar.inc"`, `"yvidtrim.main.exportUpdate"`,
     `"<plugin>.<...>"`).
   - Event sets: yguilib, apps and plugins declare a struct of `EventId`
     fields and register it in one call; the registry keeps the filled
     struct, retrievable by type:
     ```d
     struct MainEvents { EventId play, seek, exportUpdate; }
     auto ev = ui.events.registerSet!MainEvents("yvidtrim.main");
     // name = prefix ~ "." ~ field; @EventName("x") overrides
     auto same = ui.events.set!MainEvents(); // asserts it was registered
     ```
     `set!S` is a by-type lookup meant for construction time (builders,
     controller and system constructors), not per event.
   - No compile-time or reserved ids: yguilib's own events (scrollbar,
     tab, popup menu, dialog, text input, virtlist, text edit ...) are
     ordinary runtime ids. Each control module and widget system
     declares its event set (`ScrollbarEvents`, `TabControlEvents`,
     `TextEditEvents` ...) under prefix `"yguilib.<group>"`:
     - a widget system registers its set in its constructor (it gets the
       `UiSystem` host) and keeps it in a field;
     - control modules without a system are registered by one
       `registerControlEvents(EventRegistry)` that `UiSystemImpl`'s
       constructor calls next to `pipeline.registerSystem(...)`;
     - control builders and handlers fetch ids with
       `ui.events.set!ScrollbarEvents()` when building, and keep them.
     A plugin that adds widget systems or controls does the same when it
     registers them.
   - Lifecycle (the user-facing contract):
     ```
     UiSystem created ---- yguilib systems and controls register
       |                   their event sets
       |
     register app/plugin event sets (registerSet / register)
       |   either by the caller before `new View(...)`, or by the view
       |   in its constructor; the controller gets the set from the
       |   params, the view, or `ui.events.set!S()`
       |
     build widget tree ---- builders receive EventIds, never names
       |
     controllers keep the set; handlers compare ids
       |
     background threads get ids captured before they start
     ```
     A plugin follows the same steps when loaded; it may call
     `registerSet` at any time on the main thread.
   - Handlers: `if (id == ev.play)` chains everywhere (yguilib
     included), one `uint` compare each. No `switch`: D accepts runtime
     case labels only as const/immutable integral variables, not
     struct fields, so it would need per-handler local copies, lose
     duplicate checks, and compile to the same compare chain. A
     dense-array `EventHandlerTable` is possible later; not in scope.
   - Rejected: compile-time FNV hashes (no dynamic extension story,
     names only in debug, 64-bit collision asserts); compile-time
     reserved ids for yguilib events (two kinds of ids, a central enum
     every control must edit); global `__gshared` registry (hidden
     state, breaks test isolation; per-`UiSystem` keeps headless tests
     independent).
2. **Payloads**: `ViewPayload` = inline `void*[5]` storage (40 bytes,
   GC-scanned, so strings/class refs are safe) + compile-time type tag;
   `set!T`/`get!T` (asserts tag) / `peek!T`; `T.sizeof <= 40`
   (`static assert`). 40 bytes = today's `value` + `data` together and
   fits every current payload, including `TextEditPayload` as a struct
   (string + 3 × `size_t`). The type tag is a 64-bit CTFE hash of
   `T.mangleof` (stable across shared libraries, unlike `TypeInfo`
   identity); `set!T` zero-fills the storage first so bitwise equality
   (`noRepeat`) never sees stale padding. Larger payloads store a class or array
   reference (an explicit allocation) instead of growing every
   `AppEvent`. Typed events are fields of
   type `ViewEventDef!T` in an event set (filled by `registerSet` like
   plain `EventId` fields), binding id and payload type. `UserData`
   reuses `EventId` + `ViewPayload`.
3. **Dispatch order**: two widget-system passes around controllers:
   *capture* (before controllers: focus keys Tab/Shift+Tab/F6, active text
   edit session, open popup menu keys/text/wheel, focused scroll keys and
   button Enter/Space) and *bubble* (after controllers: the current
   `WidgetSystemPipeline.handleEvent`). Modality is not a capture pass; it
   comes from focus scoping and the modal barrier (decision 4).
   `UiSystemController`/`pushBottom` go away.

   "Bubble" borrows the DOM term: a pass that runs after the app
   controllers, so widgets get the events the controllers left unconsumed.
   Per discrete event:

   ```
   event
     |
     +-- capture (widget systems) --- consumed? --> stop
     |
     +-- controllers, top-down ------ consumed? --> stop (no bubble)
     |
     +-- bubble (widget systems) --> done
   ```

   Mouse events go to bubble, because hit-testing already targets widgets.
4. **Modal barrier**: driven by the dialog layer (visible dialog =
   modal), not by modal controllers. While modal, input events (keys,
   text, mouse) skip controllers unless they opt in
   (`Controller.inputUnderModal`, e.g. screenshot/debug-draw); view
   events still reach all controllers. Remove `pushModalController`,
   `onSuspendByModal`, `onResumeByModal`, `modal()`.
   Generic cancel: since keys no longer reach controllers under modal,
   yguilib's dialog-layer system turns Esc (no modifiers, not consumed
   by capture) into a `DialogEvents.cancel` view event sent from the top
   dialog; the owning controller decides (close, or ignore as the
   yvidtrim export overlay does while an export runs). Dialogs never
   close themselves on Esc. yvidtrim: `?` and Ctrl+Alt+I only open the
   help/info dialog (no toggle); while a dialog is open they are
   blocked like other shortcuts.
5. **Naming**: keep `pushController`/`popController` (low churn); rename
   interface `ControllerStack` → `ControllerList` and document it as an
   ordered handler list. (Alternative: `add/removeController`.)
6. **Update flow**: `HandleResult` becomes flags `{consume, update, view,
   quit}`; `onTimer` and `update` return the same `Effects` flags;
   `update()` runs only for controllers that requested it, plus an
   explicit `requestUpdateAll()` for shared-model cases (guidemo pages).
   `sendUpdate()` → `requestUpdate()` (thread-safe, targets the caller).
   `update()` returns only `view`/`quit` (no `update` flag: a controller
   that needs another pass calls `requestUpdate()`). An update request
   whose target controller was popped before processing is dropped.
7. **`Kind.widgetSystem`**: kept as the direct system-to-self path
   (wakes, timers handed back to a system); it never reaches
   controllers. Systems that need controllers to react re-emit a view
   event (as video does with `presented`).

## Phases
| # | File | Status |
|---|------|--------|
| 1 | [Capture/bubble dispatch, drop UiSystemController](event-dispatch-01.md) | todo |
| 2 | [Dialog-layer modal barrier, remove modal-controller API](event-dispatch-02.md) | todo |
| 3 | [EventId + runtime registry beside names](event-dispatch-03.md) | todo |
| 4 | [Migrate yguilib to registered event sets](event-dispatch-04.md) | todo |
| 5 | [Migrate guidemo and yvidtrim, remove string names](event-dispatch-05.md) | todo |
| 6 | [Typed ViewPayload and event definitions](event-dispatch-06.md) | todo |
| 7 | [Effects flags and targeted update()](event-dispatch-07.md) | todo |
| 8 | [Docs, skills, TODO.md, notes.md](event-dispatch-08.md) | todo |

Phase 2 requires phase 1. Phases 3–6 (events) are an independent track from
1–2; 7 is best after phase 2 (it reuses the dispatch code). 8 requires all.
Each phase leaves the tree building and tests green.

## Verification
- Each phase: `rdmd .agents/skills/build-and-test/scripts/run_verify.d
  --checks`.
- End: no matches for `pushModalController`, `onSuspendByModal`,
  `UiSystemController`, `pushBottom`, `eventName`, `idFromName`,
  `string[string] renameEvents`, `keyToViewEvent`, `view.value[`,
  `HandleResult.Result.`; smoke run guidemo
  (all pages, dialogs page nested dialogs, text edit page shortcuts while
  typing, popup menus) and yvidtrim (shortcuts, help/info/export overlays,
  timeline scrub, playback, export).
- Optional: `_bench` microbench of `passViewEvent` + controller dispatch
  before phase 3 and after phase 5.

## TODO.md / notes.md update (phase 8)
- Remove TODO.md item 1 ("check notes, controller stack is weird ...").
- Remove TODO.md "define modal controller rules" (covered by decision 4).
- notes.md: drop "events payload are hacky", "event names as strings",
  "controller stack is not really a stack"; reword "update architecture"
  to whatever remains open after phase 7.
