# Widget System Events (direct-routed VideoSystem wake)

## Context
`VideoSystem`'s producer-thread wake is a `Kind.view` event named
`"yguilib.videoSystem.wake"`. `UiSystemController` is at the bottom of
the controller stack (`uisystem_impl.d`, `pushBottom`) and
`dispatchDiscreteEvent` walks newest -> oldest, stopping on consume, so
every app controller sees the wake first:
- a modal controller consuming everything would stall video;
- controllers handling `Kind.view` get an internal event at frame rate;
- the "private" event name leaks into user code.

Goal: `AppEvent.Kind.widgetSystem` with a typed payload naming the target
system, delivered by the main loop straight to that system, never through
controllers. Plus: document why `presentedEventName` is an event, and
clean up TODO.md.

## Shared Rules (every phase)
- Read `AGENTS.md` and `codestyle.md` first; follow `.editorconfig`.
- 80-col lines, null-safety asserts/invariants, `package(yguilib)` for
  internals, no `public import`. Keep existing comments and docstrings.
- Cross-thread to GUI only via `sendAppEvent`.
- Verify with `rdmd .agents/skills/build-and-test/scripts/run_verify.d
  --checks` (never run tests without a timeout).
- Do not commit.

## Phases
```
phase  file                        content                          status
-----  --------------------------  -------------------------------  -------
01     widget-system-events-01.md  event kind, routing, VideoSystem  done
02     widget-system-events-02.md  docs, presentedEventName, TODO    done
```

## Notes
(phases append deviations from the plan here)
- 01: `SystemData.target` is a typed `WidgetSystem` (the import cycle
  events <-> widget.system builds fine).
- 01: `run_verify.d --checks` stops at line-length on the uncommitted
  TODO.md lines 6-7 (> 80 cols; phase 02 rewrites TODO.md). All other
  checks pass with `--checks-only --keep-going`; build + tests run
  separately pass.
- 01: the wake delegate captures `host` and the prebuilt wake event on
  the main thread (reading the unshared `host` field on the producer
  thread would race `onUnregister`); it calls `h.sendAppEvent` directly
  instead of `postSystemEvent`.
- 01: the new uisystem_impl test also covers the main loop dropping an
  event queued before `unregisterWidgetSystem`.
- 01: docs (`documentation/video_playback_architecture.md`) still name
  `"yguilib.videoSystem.wake"`; left for phase 02.
- 02: ARCHITECTURE.md was at 249 lines; the new `Kind.widgetSystem`
  line in the main-loop diagram replaces the bare `│` spacer line under
  `[SDL3 Event / Background Thread Wake]` to stay under 250.
- 02: the video doc also explains the wake delegate capturing host +
  prebuilt event on the main thread (section 6); the "wake is a view
  event" limitation in section 11 was removed (resolved by phase 01).
