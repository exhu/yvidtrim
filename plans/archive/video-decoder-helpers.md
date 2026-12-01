# Plan: reusable decoder/transport helpers in yguilib/video

Source: TODO.md item 1 ("guidemo: video_producer.d, video_controller.d,
think what reusable interface and helpers can be extracted to assist in
future implementation of decoder calls to ffmpeg").

## Goal
guidemo's `video_producer.d` and `video_controller.d` hand-roll
machinery that a future FFmpeg decoder in yvidtrim would rewrite:

- producer side: worker thread, stop/seek mailbox, generation tracking,
  push retry on full/stale/closed, end-of-stream once per generation;
- main-thread side: the seek protocol (flush -> clock.seekTo ->
  producer.seek -> pendingGeneration -> notify), play/pause, frame step,
  clamping, stale presented/EOS filtering, drag pause/resume.

Extract both into `yguilib/source/yguilib/video/` (decoder-agnostic: no
GL, no UiSystem, no widget imports; callbacks are delegates) and port
guidemo onto them. No generic frame pool.

## Design summary

```
 GUI thread                              worker thread
 ----------                              -------------
 VideoTransport --seek(pts, gen)--> VideoProducer --seek/next--> FrameSource
   | flush/close        stop()         | push(f)                (client:
   v                                   v                        synthetic,
 VideoFrameQueue <---------------------+                        FFmpeg)
   ^ PlaybackClock (pause/resume/seekTo; SystemClock or audio clock)
   onClockChanged delegate -> notifyVideoClockChanged(widget)
 onEnd(generation, failed) delegate (worker) -> client sendAppEvent
```

- `video/clock.d`: `PlaybackClock : MediaClock` (pause, resume, seekTo),
  implemented by `SystemClock`; `ptsFromFrame` / `frameFromPts`.
- `video/producer.d`: `DecodeStatus`, `FrameSource`, `VideoProducer`.
- `video/transport.d`: `TransportState`, `VideoTransport`.
- guidemo: `SyntheticFrameSource : FrameSource`; `VideoPageController`
  maps events to `VideoTransport` and mirrors its state in
  `VideoPageModel`.

## Phases

| Phase | File                         | Status  |
|-------|------------------------------|---------|
| 1     | video-decoder-helpers-01.md  | done    |
| 2     | video-decoder-helpers-02.md  | done    |
| 3     | video-decoder-helpers-03.md  | done    |
| 4     | video-decoder-helpers-04.md  | done    |

1. `PlaybackClock`, pts helpers, `video/producer.d` + tests.
2. `video/transport.d` + tests.
3. Port guidemo producer and controller.
4. Docs, ARCHITECTURE.md, remove the TODO.md item.

## Verification (every phase)
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
must pass. No commits.
