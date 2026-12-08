# `VideoTransport` Reuse & Placement Review

## Question
Why does `yvidtrim` not reuse `yguilib.video.transport.VideoTransport`, and
should `VideoTransport` remain in `yguilib`?

## Summary
`VideoTransport` (`yguilib/source/yguilib/video/transport.d`) is clean and
well-tested for a simple 1x linear video player (such as `guidemo` Page 12),
but as a `yguilib` library abstraction it bundles low-level seek/generation
plumbing with opinionated high-level playback policy. That policy does not
fit an NLE trimmer like `yvidtrim`, which instead splits playback into
`PlayerSession` (`source/yvidtrim/media/player.d`) and `ShuttleController`
(`source/yvidtrim/media/shuttle.d`).

Because `guidemo` is the only caller of `VideoTransport`, moving it out of
`yguilib` into `source/guidemo/pages/` removes an unused library abstraction
without duplicating any non-trivial code.

## Concrete Mismatches with `yvidtrim`

1. **Keyframe-only seeks and pre-seek hooks**:
   `PlayerSession.seek(targetUs, keyframeOnly)` sets
   `fSource.keyframeOnly(keyframeOnly)` before waking
   `fProducer.seek(clamped, gen)` (used for long-clip scrubbing and fast
   shuttle). `VideoTransport.seekTo(long us)` hardcodes `queue.flush()` ->
   `clock.seekTo()` -> `producer.seek()` with no seek mode or hook, and does
   not return the new generation directly.

2. **Variable playback rates and J-K-L shuttle**:
   `VideoTransport` models only `bool playing` at 1x. `yvidtrim` implements
   a 15-step shuttle ladder (`-32x`..`+32x`), adjusts `clock.rate(r)` for
   `0.5x..4x`, toggles `audioEnabled` and `muted`, and uses timer-driven
   seeking (with in-flight `seekPending` deferral) for `>= 8x` and reverse
   speeds.

3. **Hardcoded `[0, duration - frame]` and video-only assumptions**:
   `VideoTransport` asserts `durationUs > frameDurationUs` in its constructor
   and derives `lastFramePtsUs() = durationUs - frameUs`. `yvidtrim` supports
   audio-only media (`hasVideo == false`, polling `clockNowUs()` instead of
   frame presentation) and zero/short durations via an explicit
   `lastPositionUs`.

4. **Looping, Mark-In/Mark-Out, and scrub finish**:
   `VideoTransport` hardcodes `togglePlay()` (restart at `0`),
   `onPresented()`/`onEnd()` (pause at EOS), and `endDrag()` (resume at 1x
   without a final precise seek). `ShuttleController` wraps within
   `[markInUs, markOutUs)`, performs a final precise seek on `endDrag()` and
   resumes at the prior shuttle speed (respecting start/end boundaries), and
   tracks `seekPending` / `presentedSeq`.

5. **Resource lifecycle and testability**:
   - `VideoTransport.close()` only stops the producer and closes the queue;
     `PlayerSession.close()` also closes `AudioMasterClock` (SDL audio sink)
     and `FfmpegFrameSource` (FFmpeg player handle).
   - `VideoTransport` is a `final class` coupled directly to concrete
     `VideoFrameQueue`, `PlaybackClock`, and `VideoProducer`. `yvidtrim`
     decouples `ShuttleController` from `PlayerSession` via the
     `TransportHost` interface so shuttle logic is unit-tested purely with
     `FakeTransportHost`.

## Recommendation
Move `VideoTransport` (and its unit tests) from `yguilib.video.transport`
into `guidemo` (e.g. `source/guidemo/pages/`), and update `ARCHITECTURE.md`,
`documentation/video_playback_architecture.md`, and `meson.build`
accordingly. The ~10 lines of shared seek/play/pause plumbing (`flush` ->
`clock.seekTo` -> `producer.seek` -> `notifyClockChanged`) are already
documented in `documentation/video_playback_architecture.md` and do not
justify a rigid transport class in `yguilib`.
