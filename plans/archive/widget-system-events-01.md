# Phase 01: event kind, direct routing, VideoSystem migration

Overview: `plans/widget-system-events.md` (read its Context and Shared
Rules first).

## Changes

### `yguilib/source/yguilib/events/package.d`
- Add `Kind.widgetSystem` (doc: internal event for one WidgetSystem;
  routed directly to it by the main loop, never seen by controllers).
- Add payload `struct SystemData { WidgetSystem target; Widget widget;
  uint code; }` to the payload union (doc each field and "Valid when").
- Accessor `@property ref inout(SystemData) system() inout` asserting
  kind, like `view()`.
- Factory `static AppEvent widgetSystemEvent(SystemData data)` (assert
  `data.target !is null`).
- `equalsContent`: case comparing `target is`, `widget is`, `code`.
- Check every other switch over `Kind` in yguilib (e.g. a `toString` or
  kind-name helper) and add the case.
- Import `WidgetSystem` from `yguilib.widget.system` (module cycle with
  system.d is fine: no static ctors). If the cycle breaks the build,
  use `Object target` and note it in the overview Notes.

### `yguilib/source/yguilib/widget/system.d` (`WidgetSystem`)
- Virtual `SystemEventResult handleSystemEvent(in AppEvent.SystemData
  data, ref WidgetSystemContext ctx)`; default `(false, false)`. Doc:
  receives events this system posted via `postSystemEvent`; independent
  of `SystemPhase.event`.
- Protected `void postSystemEvent(Widget w, uint code)`: sends
  `AppEvent.widgetSystemEvent(SystemData(this, w, code))` through
  `host.sendAppEvent`; no-op when `host` is null. Doc: callable from
  any thread (MessageBus), delivered on the main thread in FIFO order
  with other events, bypassing the controller stack.

### `yguilib/source/yguilib/widget/internal/system_pipeline.d`
- `SystemEventResult runSystemEvent(in AppEvent event, Window window)`,
  modelled on `runSystemTimer`: assert kind, find `event.system.target`
  among registered systems by identity, call `handleSystemEvent` with
  `makeContext(window)`. Unregistered target (stale event posted before
  `onUnregister`) -> drop, return `(false, false)`.

### `yguilib/source/yguilib/internal/uisystem_impl.d`
- `drainMessageBus`, next to the `Kind.update` short-circuit: on
  `Kind.widgetSystem`, `batch.needRender |= pipeline.runSystemEvent(
  event, fMainWindow).requestUpdateView; continue;`.
- `dispatchDiscreteEvent`: `assert(event.kind != Kind.widgetSystem)`.
- Check other places that dispatch AppEvents to controllers (e.g. a
  test-only dispatch helper) for the same routing.

### `yguilib/source/yguilib/widget/internal/video_system.d`
- Replace `wakeEventName` with private `enum uint wakeCode = 1;`.
- `wakeCallback(Widget w)`: delegate calls `postSystemEvent(w,
  wakeCode)` (capture `this`; keep the null-host early return, the
  try/catch and its "lost wake" comment). Expand its doc: runs on the
  producer thread (inside `VideoFrameQueue.push`, when the queue was
  empty); `sendAppEvent` is the only allowed path across threads and
  also wakes a main loop blocked in `waitForEventsIfIdle`; the event is
  routed directly to this system, so controllers (including modals)
  never see or block it.
- Move `handleEvent` body to `handleSystemEvent` (check
  `data.code == wakeCode`, use `data.widget`); remove the `handleEvent`
  override. Drop `SystemPhase.event` from `phases` and update the
  priority/phases unittest.
- Update `VideoRig.deliverWake` and the stale-wake unittest to
  build/inspect `Kind.widgetSystem` events (`ev.system.target is sys`,
  `ev.system.widget is w`, `ev.system.code`). Expose `wakeCode` to tests
  in the same module as needed.

## New/updated unittests
- events: build `widgetSystemEvent`, check accessor and `equalsContent`.
- system_pipeline: `runSystemEvent` reaches only the target (a second
  registered system is not called); event for an unregistered target is
  dropped.
- uisystem_impl: a top controller that consumes every event still lets a
  `widgetSystem` event reach its system, and that controller's
  `handleEvent` never sees the kind. Reuse existing test controllers and
  helpers in that file if they fit.

## Verify
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
  passes.
- `search-code` for `wakeEventName` and `yguilib.videoSystem.wake`: no
  hits in `.d` sources.
