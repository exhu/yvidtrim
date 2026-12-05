# Phase 8: Docs, skills, TODO.md, notes.md

Part of [event-dispatch](event-dispatch.md). Requires phases 1–7. Read
AGENTS.md first.

## Tasks
1. ARCHITECTURE.md: final pass over flows 1–2 (capture → controllers →
   bubble, modal barrier, Effects, `widgetSystem` direct path), event ids
   and payloads in Idiomatic Patterns; remove stale conventions. Keep
   under 250 lines (`check` skill).
2. `documentation/video_playback_architecture.md`: update event names /
   payload references (`videoPresented` → typed def).
3. Skills: `gui-widget` (SKILL.md and `scripts/widget_scaffold.d` in both
   `.agents/skills` and `.claude/skills`), `check` rules mentioning
   controller isolation or event names; `search-code --include-skills`
   for `eventName`, `HandleResult.Result`, `sendUpdate`, `pushModal`.
4. guidemo help texts that describe `renameEvents` / `eventName`
   (`pages/button_page.d` ~569, `pages/tabcontrol_page.d` ~308).
5. TODO.md: remove item 1 ("check notes, controller stack is weird ...")
   and "define modal controller rules ...".
6. notes.md: remove "events payload are hacky", "event names as
   strings", "controller stack is not really a stack"; reword "update
   architecture is difficult" to what remains (if anything).
7. Set all phases to `done` in `plans/event-dispatch.md`.

## Done when
`run_verify.d --checks` passes; `search-code --include-docs
--include-skills` finds none of the removed identifiers. Do not commit.
