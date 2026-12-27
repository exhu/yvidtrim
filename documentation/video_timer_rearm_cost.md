# VideoSystem timer re-arm cost

Question (from TODO.md): `VideoSystem.rearmTimer` in
`yguilib/source/yguilib/widgets/internal/video_system.d` starts a new
one-shot timer in `TimerService` on every reschedule. Could it reuse the
same timer entry instead, to avoid collection updates?

Conclusion: not worth doing at current scale.

## Current cost per re-arm

```
timer fires (steady state, about once per frame)
  fireDueTimers           one-shot entry deactivated (firingDepth > 0)
  -> onTimer              s.timer = invalidTimerId
  -> schedule/rearmTimer
       stopTimer(invalid)  returns at once
       startTimer          allocateId() + entries.push()
  compactIfIdle()          drops the dead entry

queue wake / clock change (rare)
  rearmTimer
       stopTimer(id)       linear scan + compact
       startTimer          allocateId() + push
```

- No allocations once running: `ReusableArray` keeps its capacity, so
  `push` and `compact` only move a few elements in place.
- Every step is a linear scan over the active timers. That's a handful at
  most (hover animations plus one per video stream), so a few dozen
  comparisons per frame against a 16-40 ms frame budget.
- Each frame uses a new `TimerId`. Ids are 32-bit and `allocateId` handles
  wrap-around; at 60 fps per stream it would take about 800 days to wrap.

## Why reusing the entry would barely help

- A `restartTimer(id, ms)` that changes `nextFireNs` in place would save one
  compact and one id lookup, roughly ten comparisons per frame. You couldn't
  measure that.
- The common path is also the awkward one. The entry has already been
  turned off inside `fireDueTimers` while `firingDepth > 0`. Bringing it
  back would mean either not turning off one-shots there, or a "revive"
  path in the middle of firing. Both change `TimerService`'s re-entrancy
  rules, which the existing unittests cover, for no real gain.

## When to revisit

If timer counts ever grow (many streams or animations), the thing to change
is `TimerService`'s linear storage itself, such as a min-heap ordered by
`nextFireNs` or an index from id to slot. Reusing one entry wouldn't fix
that.
