# Phase 1: yguilib scrollbar jump mode, tests, guidemo demo

Overview: `plans/scrollbar-jump-click.md`. Read `AGENTS.md` and
`codestyle.md` first and follow them (80 columns, skill scripts, no raw
grep/find, Meson tests only, no commits).

## Background
All scrollbar code lives in one composite control:
`yguilib/source/yguilib/controls/scrollbars.d` (`ScrollbarModel`,
`ScrollbarWidgetView`, `ScrollbarWidgetViewController`, `ScrollbarBuilder`,
and the unittests). There is no scrollbar WidgetComponent or WidgetSystem.
- `handleTrackClick` (~l.465) pages by `visibleSize` when the click is
  before or after the thumb.
- `beginThumbDrag` / `updateThumbDrag` / `endThumbDrag` (~l.497-582) do the
  thumb drag. The offset is `dragStartThumbOffset + (windowPos -
  dragStartWindowPos)`, clamped to `[0, maxTravel]` and mapped to a value.
  `reportOnReleaseOnly` moves the thumb visually and commits on release.
- `handleScrollbarViewEvent` (~l.893) dispatches the internal events.
- `buildTrack` (~l.1131) wires the track with `.onMouseDown` only.
  `buildThumb` wires the thumb with
  `onMouseDown/onMouseDrag(..., CursorCapture.capture)/onMouseUp`.
- Drag start/end user events come from `takeDragChanges`/`emitDragChanges`,
  based on `isDragging`.

## Tasks
1. Add `enum ScrollbarTrackClick { page, jump }` with doc comments. Add
   `ScrollbarTrackClick trackClick = ScrollbarTrackClick.page;` to
   `ScrollbarModel` with a doc comment, plus the fluent setter
   `withTrackClick(ScrollbarTrackClick)`. Update the class docstring. Leave
   `updateMetrics` unchanged so the mode is preserved.
2. In `handleTrackClick`, keep the page branch. For `jump`:
   - Return null if `entry.isDragging` is set or the click is inside the
     thumb span.
   - Otherwise compute `tm = computeThumbMetrics(entry)` and
     `target = clamp(clickInContent - tm.thumbLen / 2, 0, tm.maxTravel)`.
   - Start a drag with `dragStartThumbOffset = target` and
     `dragStartWindowPos` set to the click's window main coordinate. Then
     return `updateThumbDrag(viewWidget, mouseVal)`: the delta is 0, so the
     offset equals `target`. This reuses the value mapping and the
     `reportOnReleaseOnly` handling.
   - Factor a private helper shared with `beginThumbDrag`, e.g.
     `startDrag(entry, mouseVal, startOffset)`.
   - Update the docstring.
3. Add internal event names `scrollbarTrackDragEvent` and
   `scrollbarTrackUpEvent`, in the same style as the existing names.
   - In `buildTrack`, add
     `.onMouseDrag(scrollbarTrackDragEvent, CursorCapture.capture)` and
     `.onMouseUp(scrollbarTrackUpEvent)`.
   - In `handleScrollbarViewEvent`, route them to `updateThumbDrag` and
     `endThumbDrag`. Both are no-ops when `!isDragging`, so page mode is
     unchanged.
   - Check in the mouse event routing code (yguilib widget/internal mouse
     system) that drag and up events after a track mouse-down reach the
     track. Also check that a thumb drag does not deliver duplicate events
     to the track. Adjust if the routing differs.
4. Add unittests in the existing style (~l.1259 and l.1358:
   `RecordingUiSystem`, a faked `scrollbarTrackChangedEvent`,
   `MouseEvent.AppEventViewValue.packLocal` / `pack`):
   - Jump mode, with a vertical case too:
     - A click at the track centre sets the value to about the middle of
       the range.
     - Clicks near either end clamp to min and max.
     - A click on the thumb changes nothing.
   - Jump plus track drag/up events: the value follows the mouse, and the
     drag start/end events are emitted.
   - Jump plus `reportOnReleaseOnly`: no value event is sent until track up.
   - Page mode: track drag/up events are no-ops (regression test).
5. In guidemo `source/guidemo/pages/scrollbars_page.d`, add a jump-mode
   demo bar next to the live and on-release bars in the reporting-mode
   section, built from a model with `.withTrackClick(ScrollbarTrackClick.jump)`
   and with a short label. Wire it the same way as the existing bars,
   including `scrollbars_controller.d` and its unittest if needed.

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` must
pass. Report what changed and any routing findings.
