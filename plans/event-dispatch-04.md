# Phase 4: Migrate yguilib to registered event sets

Part of [event-dispatch](event-dispatch.md) (see decision 1). Requires
phase 3. Read AGENTS.md and codestyle.md first; use the `gui-widget`
skill.

## Background
Phase 3 added `EventId`, `EventRegistry` (`ui.events`, starts empty),
`registerSet`/`set!S`, an empty `registerControlEvents` called by
`UiSystemImpl`, `EventIdMap` and `ViewData.id` bridged with
`eventName`. yguilib still declares event names as strings:
`enum ...Event = "..."` constants in
`controls/{dialog,popup_menu,scrollable_textbox,scrollbars,tabcontrol,
text_input,ui_layers,virtlist}.d` (35 constants) plus the
`TextEditComponent.editedEvent` default `"textEdited"`
(`widget/text_edit_comp.d` ~64). Widget systems otherwise only send
names the app supplies (mouse event names, button actions,
`VideoSurface.presentedEventName`, which has no default); those become
app ids. Registration structs carry `string eventName` (`scrollbars.d`
~364 `orDefault(reg.eventName, ...)`, `tabcontrol.d` ~321/368
`eventNameFromViewWidget`, `virtlist.d` ~284); `scrollbars.d` ~1831
builds `name ~ "Pos"` at build time.

All yguilib ids are ordinary runtime ids: no compile-time constants, no
reserved indices, no `switch` on ids.

## Tasks
1. Per control module, an event-set struct next to the code that uses
   it: `DialogEvents`, `PopupMenuEvents`, `ScrollableTextBoxEvents`,
   `ScrollbarEvents`, `TabControlEvents`, `TextInputEvents`,
   `UiLayerEvents`, `VirtListEvents`, prefix `"yguilib.<group>"`
   (`"yguilib.scrollbar.inc"` ...). Fill `registerControlEvents` with a
   `registerSet` per struct.
2. `TextEditSystem` declares `TextEditEvents { EventId edited; }`,
   registers it in its constructor and keeps it in a field; any other
   system that gains yguilib-defined events does the same.
3. Control builders and composite controls fetch their set once with
   `ui.events.set!XxxEvents()` at build time and keep it (field or
   captured value); handlers compare with `if (id == fEvents.inc)`
   chains. Replace every `ev.view.eventName == ...` in yguilib.
4. Component/builder fields that hold event names (`ButtonComponent`
   action event, `VideoSurface.presentedEventName`, `TextEditComponent.
   editedEvent`, `Focus.keyToViewEvent`, popup menu maps, registration
   structs) become `EventId` / `EventIdMap`. `TextEditComponent`'s
   default becomes "null = use `TextEditEvents.edited`", resolved by
   the system. Builder setters accept `EventId`; keep a temporary
   `string` overload that resolves the name with `ui.events.find` and
   asserts it is registered (never registers), removed in phase 5.
5. Derived names (`name ~ "Pos"`, `eventNameFromViewWidget`): replace
   with explicit `EventId` fields on the registration struct supplied
   by the caller, defaulting to the control's set. yguilib never
   registers derived names.
6. Transition for apps (removed in phase 5):
   - Keep the old public string constants (`scrollbarIncEvent` ...) so
     apps compile. `EventRegistry.registerAlias(string old, EventId)`
     (temporary) makes `find(old)` return the new id, and
     `name(id)` return the old name while an alias exists, so the
     bridge fills `eventName` with the string apps compare against.
     `registerControlEvents` / system constructors add the aliases.
   - `registerLegacyEventNames(EventRegistry)` per app (yvidtrim,
     guidemo) calls `register` for every existing app event-name
     constant, so the string overloads resolve app names (register
     before use). Call it at the start of each view constructor
     (`MainView`, guidemo view/pages) so tests that build views with
     their own `UiSystem` get it too. Include names reached only via
     the bridge (e.g. `exportUpdateEvent` from the export thread).
7. Event stats / trace logging prints `ui.events.name(id)`.
8. Update yguilib tests (`controls/testing.d` mocks, `WidgetFixture`
   `withView`): fixtures use their own `UiSystem` registry (yguilib
   sets already registered by `UiSystemImpl`) and register test event
   names before building widgets. Tests: a builder given an
   unregistered name or id asserts; a fresh `UiSystem` has every
   yguilib set (`hasSet`); two `UiSystem`s are independent.

## Done when
`run_verify.d --checks` passes; `search-code` finds no `eventName ==` /
`string[string]` event maps under `yguilib/source` (except the temporary
string overloads and aliases); `register(` in yguilib only inside
`registerSet`, alias support and tests; guidemo and yvidtrim behave
unchanged (smoke: buttons, scrollbars, tabs, popup menus, dialogs, text
edit, video) with only `registerLegacyEventNames` added. Do not commit.
