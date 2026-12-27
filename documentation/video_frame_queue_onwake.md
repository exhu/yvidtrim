# VideoFrameQueue `onWake` callback

How the decoder (producer) thread wakes the main thread when a starved
`VideoFrameQueue` gets a frame again. Sources:
`yguilib/source/yguilib/video/frame_queue.d` and
`yguilib/source/yguilib/widgets/internal/video_system.d`. See also
`video_playback_architecture.md`.

## Problem it solves

`VideoSystem` schedules frames with **one-shot timers**: after each frame
it peeks the next pts and arms a timer for `(pts - now) / rate`
(`rearmTimer`).
It arms **no** timer when:

- the clock is paused, or
- the queue is empty (there is no next pts to aim at).

That is deliberate: an idle or starved player costs no CPU, and the main
loop may block in `waitForEventsIfIdle`. But in the empty case nothing on
the main thread will look at the queue again. Only the producer knows
when a frame arrives, so the producer must wake the main thread. That is
`onWake`.

## Mechanics in `VideoFrameQueue`

```
producer thread                          main thread
---------------                          -----------
push(f)
  lock
  wasEmpty = ring.empty
  ring.push(f)
  wake = wasEmpty && fOnWake != null
         && cas(wakePending, false->true)
  unlock
  if wake: fOnWake()  ----sendAppEvent---> handleSystemEvent(wakeCode)
                                             clearWakePending()  (re-arm)
                                             schedule(): popDue + rearmTimer
```

1. **Only on an empty-to-non-empty push.** If the queue already had
   frames, a timer is armed or a reschedule is pending anyway.
2. **`wakePending` latch** (the CAS): at most one wake in flight. Without
   it, pushes made before the main thread handles the event could flood
   the event queue (e.g. `preLayout` pops on a clock change, the queue
   empties, the next push would wake again). `clearWakePending()`
   re-arms the latch.
3. **Callback runs outside the lock.** `pushLocked` returns the delegate
   in `PushOutcome`; `push` calls it after unlocking, so `sendAppEvent`
   never runs while the queue mutex is held.

**Ordering matters:** `handleSystemEvent` calls `clearWakePending()`
*before* `schedule()`. Reversed, a frame pushed between "schedule saw
empty, armed no timer" and "clear" would find `wakePending == true`, no
wake would be sent, and playback would stall.

## The callback (`VideoSystem.wakeCallback`)

- Built on the main thread: it captures the `host` and a prebuilt
  `Kind.widgetSystem` `AppEvent`, so the producer thread never reads the
  unshared `host` field (which could race `onUnregister`).
- On the producer thread it only calls `h.sendAppEvent(wake)`: the one
  allowed cross-thread path, which also wakes an idle-blocked main loop.
- The event is routed straight to `VideoSystem.handleSystemEvent`,
  bypassing the controller stack, so a modal controller cannot swallow
  it.
- It is `nothrow`; exceptions from `sendAppEvent` are swallowed.

## Ownership

The queue has one wake owner (setting replaces), and the wake event names
one view widget:

```
stream discovered      -> onWake = wakeCallback(views[0])
views[0] removed,      -> onWake = wakeCallback(new views[0]),
  others remain           clearWakePending(), schedule()
last view removed      -> onWake(null)
wake for released view -> indexOfView finds nothing; ignored
```

Re-pointing on `views[0]` removal is required: a wake already posted for
the old view is ignored, and with `wakePending` still true no new wake
would ever come, so the queue would stall.

## Caveat: lost wake

The catch block comment says "a lost wake only delays the frame until the
next reschedule". That looks optimistic: if `sendAppEvent` throws,
`wakePending` stays `true` and no timer is armed, so nothing reschedules
until a clock change (pause, resume, seek) or a view change. A running
player could stall rather than be delayed. Likely rare in practice; to
make it robust, call `clearWakePending()` in the catch block (it is
documented main-thread-only but is just an atomic store), so the next
push retries.
