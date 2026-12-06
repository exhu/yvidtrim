# update-broadcast phase 3: docs and cleanup

Overview: [update-broadcast.md](update-broadcast.md)

## Steps
1. `ARCHITECTURE.md` section "Phase 2 Sync": Phase 2a runs if any update
   was requested and calls `Controller.update()` on all active
   controllers (pull model). Keep under 250 lines.
2. `yguilib/source/yguilib/widget/widget_view.d` `WidgetView.update()`
   doc: shared models need no extra wakeup; any `Effects.update` /
   `requestUpdate()` syncs all controllers.
3. `notes.md`: replace the "targeted requestUpdate()" note with the
   broadcast/pull-model rule.
4. `gui-widget` skill (`.agents/skills/gui-widget/`, mirrored in
   `.claude/skills/`): update any controller guidance that mentions
   targeted updates or `requestUpdateAll`.
5. `TODO.md`: remove the "ugly fix: yvidtrim: scrollbar is not updated in
   help dialog" item.
6. Set all phases to done in the overview.

## Check
- `run_verify.d --checks` passes (80-col, ARCHITECTURE.md size).
