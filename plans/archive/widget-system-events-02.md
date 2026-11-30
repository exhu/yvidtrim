# Phase 02: docs, presentedEventName rationale, TODO

Overview: `plans/widget-system-events.md` (read its Context and Shared
Rules first). Phase 01 added `AppEvent.Kind.widgetSystem`,
`WidgetSystem.handleSystemEvent`/`postSystemEvent`,
`WidgetSystemPipeline.runSystemEvent` and moved the `VideoSystem` wake to
it.

## Changes

### `yguilib/source/yguilib/widget/video_components.d`
Extend the `presentedEventName` doc (keep the existing text) with why it
is a controller-visible view event rather than a callback:
- it is sent from the render phase (`VideoSystem.presentPending` ->
  `sendPresented`), where mutating the model or widget tree is unsafe;
- as a queued view event it reaches the controller's `handleEvent` on the
  next loop step, so the controller can update its model (timecode label,
  scrubber position, frame-step state, ignoring stale generations after a
  seek) and get the normal update/render passes;
- it follows controller-stack rules (modals may consume it), unlike the
  internal wake, which is a `widgetSystem` event routed only to
  `VideoSystem`.

### `documentation/video_playback_architecture.md`
Update every mention of the wake view event
(`"yguilib.videoSystem.wake"`, `handleEvent (wake)`, the wake paragraph)
to: `widgetSystem` event posted via `postSystemEvent`, routed by the
main loop directly to `VideoSystem.handleSystemEvent`, bypassing
controllers. Keep ASCII diagrams aligned, 80 cols.

### `ARCHITECTURE.md`
One line in the events / data-flow section about `Kind.widgetSystem`
direct routing (system-to-itself, cross-thread safe, bypasses
controllers). Stay under 250 lines.

### `TODO.md`
Remove these items (keep everything else verbatim):
- "add event kind WidgetSystem, e.g. to pass wake events ..." (2 lines);
- "also do we need event in VideoSurface.presentedEventName or a callback
  would fit it? ..." (3 lines);
- "explain why event instead of a callback from WidgetComponent in
  video_system.d sendAppEvent(...) ..." (2 lines).

## Verify
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
  passes.
- `search-code` for `videoSystem.wake`: no hits outside `plans/`.
