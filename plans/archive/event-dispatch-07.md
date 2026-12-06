# Phase 7: Effects flags and targeted update()

Part of [event-dispatch](event-dispatch.md). Best after phase 2 (uses the
same dispatch code). Read AGENTS.md and codestyle.md first; use the
`gui-widget` skill.

## Background
`Controller` (`yguilib/controller/package.d`) has five overlapping
triggers: `handleEvent` → `HandleResult.Result {nothing, update,
updateView, quit}` + `consume` (cannot ask for update *and* view);
`update()` → bool (view needed); `onTimer()` → bool meaning "updateView
now"; `sendUpdate()` posts `AppEvent.Kind.update`; `updateView()`.
`runPhase2Updates` (`internal/uisystem_impl.d` ~590) calls `update()` on
**every** controller when any requested it. guidemo pages share models
between controllers via `PageControllerParams` and may rely on that
broadcast.

## Tasks
1. `struct Effects { bool update; bool view; bool quit; }` with
   `opBinary!"|"`; `HandleResult { Effects effects; bool consume; }` plus
   static helpers (`consumed()`, `consumedUpdate()`, `view()`, `quit()`)
   to keep call sites short.
2. Signatures: `HandleResult handleEvent(AppEvent)`;
   `Effects onTimer(TimerId, float)`; `Effects update()`, where only
   `view` and `quit` are allowed (assert `!update`: a controller that
   needs another pass calls `requestUpdate()`); `bool updateView()`
   unchanged.
3. `UiSystemImpl`: track `updateRequested` per controller
   (`ControllerDirtyList`-style); `runPhase2Updates` calls `update()` only
   on requested controllers, then widget-system update phase.
   `DefaultController.requestUpdate()` (replaces `sendUpdate()`;
   thread-safe: posts `Kind.update` carrying the target controller) and
   `requestUpdateAll()` (old broadcast semantics, for shared models).
   An update event whose target is no longer in the controller list
   (popped before the event was drained) is dropped silently (trace
   log only).
4. Audit every `Result.update` / `sendUpdate()` site in yguilib, guidemo
   and yvidtrim; switch shared-model cases to `requestUpdateAll()` or
   have the owner controller request the dependent one. Document the
   choice per site in the commit summary.
5. Migrate all `HandleResult(HandleResult.Result.x, c)` call sites and
   `onTimer` overrides (gui-widget `widget_scaffold.d` templates too, in
   both `.agents/skills` and `.claude/skills`).
6. Tests: update called only for requesters; `requestUpdateAll`
   broadcasts; update+view from one `handleEvent`; timer Effects;
   request for a popped controller is dropped; `update()` returning
   the `update` flag asserts.
7. ARCHITECTURE.md flow 2: rewrite the Phase 2 diagram around Effects.

## Done when
`run_verify.d --checks` passes; no matches for `HandleResult.Result.`,
`sendUpdate(`; smoke: yvidtrim playback/shuttle/busy indicator/export
progress; guidemo pages with shared models (scrollbars, virtlist, video).
Do not commit.
