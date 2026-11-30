# Video playback: what `generation` means

Notes on `yguilib/source/yguilib/video/frame_queue.d` and
`yguilib/source/yguilib/widget/internal/video_system.d`.

A **generation** is an epoch number for the frame stream. It goes up by one
on every discontinuity, which in practice means a seek. Any frame stamped
with an older generation belongs to the timeline from before the seek and
has to be thrown away, not shown.

## Where it comes from

- `VideoFrameQueue.fGeneration` holds the current epoch. Only `flush()`
  increments it. Flushing also releases every queued frame and wakes any
  producer blocked on a full queue.
- The producer reads `q.generation()` (an atomic read, safe from any
  thread) and stamps each decoded frame with it in `VideoFrame.generation`.
- The usual seek sequence:

```
  main thread                       producer thread
  -----------                       ---------------
  gen = q.flush()   ---- gen+1 ---> sees q.generation() == gen
  (queue emptied,                   seeks decoder
   producers woken)                 pushes frames stamped `gen`
```

## What it guarantees in the queue

1. **Rejecting stale frames.** A producer may be partway through decoding
   or pushing a frame when the main thread flushes. That frame carries the
   old number, so `f.generation < fGeneration` and `push` returns `stale`.
   Old-timeline frames can't leak in after a seek, and the producer needs
   no lock shared with the seek logic.
2. **Scoping pts order.** Pts must not decrease within one generation
   (`checkPtsOrder`). A seek backwards starts a new generation, so lower pts
   values are allowed again.

## What it means in `VideoSystem`

`VideoSurface.seenGeneration` is the generation of the last frame that was
presented, or dropped while hidden. It starts as the sentinel
`noGeneration`, which makes the very first frame count as a new generation.

`takeFrame` uses it to choose how to pop:

```d
if (gen != s.seenGeneration && !seekTaken)
  f = s.queue().popFirst();        // new epoch: show its first frame NOW
else if (!s.clock().paused())
  f = s.queue().popDue(nowUs);     // same epoch: normal pts-driven timing
```

- **A new generation means "show the seek target right away".** It doesn't
  matter whether the clock is paused or how far away the frame's pts is.
  That is why seeking while paused updates the picture (see the unittest
  where the frame at pts 5,000,000 is taken immediately).
- **The same generation while paused means nothing is taken**, even frames
  that are already due.
- **`seekTaken`** handles a frame from the new generation that is already
  pending but not yet rendered. Without it, a second reschedule before
  render would see `gen != seenGeneration` again and replace the seek frame
  with the next one. `seenGeneration` is only updated in `presentPending`
  and `dropPending`, so this guard is needed.

## The presented event

`sendPresented` puts `[ptsUs, generation]` in the event's `value`. A
controller can compare that generation with the one `flush()` returned and
ignore "presented" events for frames from before its latest seek. For
example, it can update the playhead only once a frame from the seek
generation has actually been shown.

## Doc fix

The `VideoFrame.generation` comment in `frame.d` used to say "Bumped by the
producer on seek or flush". In the code, the queue's `flush()` bumps it and
the producer only copies the current value into its frames. The comment now
reads "Queue generation at decode; `flush()` bumps it."
