# Plan: broadcast controller updates by default (`update-broadcast`)

## Goal
Restore the pull model: any model-sync request (`Effects.update`,
`requestUpdate()`, a widget system's update event) runs Phase 2a `update()`
on **all** active controllers. Each controller pulls its own models
(`ModelTracker.update()` version checks), so controllers sharing a model
(e.g. `ScrollableTextBox` + `Scrollbar`) stay in sync without knowing
about each other.

Removes the "ugly fix" from TODO.md (`takeScrollbarDirty` in
`yguilib/source/yguilib/controls/scrollable_textbox.d`, commit e8a7cf5).

## Background
Phase 7 of the archived event-dispatch plan made `Effects.update` targeted:
only the requesting controller gets `update()`. Shared models then need
explicit cross-controller wakeups:
- `scrollable_textbox.d`: `fScrollbarDirty`, `takeScrollbarDirty()`,
  `syncScrollbarIfNeeded()`, `requestScrollbarUpdate()` (lookup of the
  scrollbar controller by registry name), extra `updateView` override.
- `source/yvidtrim/controller.d`: `requestScrollbarUpdate()` (same lookup).
- ~31 `requestUpdateAll()` calls (mostly guidemo).

All non-test `update()` overrides are cheap version checks, so broadcast
cost is negligible even for 60 Hz playback timers.

## Decisions
- Full broadcast, no targeted update API. `AppEvent.UpdateData.target` and
  the "drop update for popped controller" path are removed.
- `requestUpdate()` becomes the broadcast request; `requestUpdateAll()` is
  removed and its call sites migrate to `requestUpdate()` (or return
  `Effects.withUpdate()` where they are inside a handler that can).
- `makeNoRepeatUpdate()` takes no target.
- `Controller.update()` returning `Effects.update` still asserts.

## Phases
| # | File | Scope | Status |
|---|------|-------|--------|
| 1 | [update-broadcast-01.md](update-broadcast-01.md) | core semantics, API, call-site migration | todo |
| 2 | [update-broadcast-02.md](update-broadcast-02.md) | remove scrollbar workarounds | todo |
| 3 | [update-broadcast-03.md](update-broadcast-03.md) | docs, notes, TODO.md | todo |

## Verification (every phase)
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
