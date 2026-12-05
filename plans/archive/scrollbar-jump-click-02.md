# Phase 2: yvidtrim timeline uses jump mode; docs; TODO.md

Overview: `plans/scrollbar-jump-click.md`. Read `AGENTS.md` and
`codestyle.md` first and follow them. Do not commit.

## Background
Phase 1 added `enum ScrollbarTrackClick { page, jump }` and
`ScrollbarModel.trackClick` / `withTrackClick(...)` in
`yguilib/source/yguilib/controls/scrollbars.d`. In jump mode a track
mouse-down centres the thumb on the click, then continues as a thumb drag
until release. That drag also sends the `dragEventName` start/end events.

## Tasks
1. In `source/yvidtrim/app.d`, change `makeInitialScrollbarModel` (~l.151)
   to add `.withTrackClick(ScrollbarTrackClick.jump)`. Use `search-code` to
   find any other place that creates a fresh `ScrollbarModel` for the
   timeline and set the mode there too. `syncScrollbarFromShuttle` in
   `controller.d` uses `updateMetrics`, which keeps the mode.
2. Add or extend a unittest asserting that the timeline model uses jump
   mode. Use the existing app or timeline tests (`uitree/timeline.d` ~l.223
   or wherever `makeInitialScrollbarModel` is tested).
3. Check that `controller.d` handles the drag start/end
   (`timelineDragEvent`) and seek events from track scrubbing the same way
   it handles thumb drags. Fix it if it does not.
4. ARCHITECTURE.md: add a short mention of the scrollbar track-click modes
   near the scrollbars entry (~l.43). Keep the file under 250 lines.
5. Remove the first item (the scrollbar track-click mode) from `TODO.md`.

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` must
pass. Report what changed.
