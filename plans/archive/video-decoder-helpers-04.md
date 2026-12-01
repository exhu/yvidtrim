# Phase 4: docs and TODO.md

Overview: `plans/video-decoder-helpers.md`. Read `AGENTS.md` first.
Markdown: ASCII diagrams, 80-column lines. Do not commit. Phases 1-3
added `PlaybackClock` + pts helpers (`yguilib/video/clock.d`),
`FrameSource` / `VideoProducer` (`video/producer.d`), `VideoTransport`
(`video/transport.d`) and ported guidemo (`SyntheticFrameSource`,
`VideoPageController` on `VideoTransport`). Read those modules first.

## Tasks

### 1. `documentation/video_playback_architecture.md`
- Section 1 (Scope): yguilib now also offers optional decoder-agnostic
  helpers: a producer thread skeleton (`VideoProducer` driving a client
  `FrameSource`) and a main-thread `VideoTransport`; it still does not
  decode.
- Section 2 (Modules): add `video/producer.d`, `video/transport.d`,
  `PlaybackClock`; update the guidemo lines (`SyntheticFrameSource`).
- Sections 3-5: name `VideoProducer` / `VideoTransport` where the text
  describes the producer and controller roles; section 5 notes that
  `VideoTransport.seekTo` implements steps 1-3 and `onPresented` /
  `onEnd` step 7.
- Section 8: an audio clock implements `PlaybackClock`.
- Section 9: guidemo page now uses the helpers.
- New section "Writing a decoder" (before Extension Points): how a
  client implements `FrameSource`, with a short FFmpeg sketch (prose
  or pseudo-code, no real bindings): `seek` = `av_seek_frame` backward
  to a keyframe + `avcodec_flush_buffers`, then decode forward and drop
  frames before the target; `next` = `avcodec_receive_frame` /
  `send_packet` loop, map `AVFrame` planes/linesize to `VideoFrame`,
  `release` = `av_frame_free` via `releaseCtx`, pts via the stream
  time base; `again` when no frame within the time budget; `failed` on
  decode errors; `endOfStream` on `AVERROR_EOF`; back-pressure note
  (queue capacity bounds frames in flight). Point to the
  `wrap-c-lib` skill for bindings.
- Section 12 (Testing): add the new test modules.
Keep it under ~360 lines; renumber sections if needed.

### 2. `ARCHITECTURE.md`
Update the `video/` line(s) and the guidemo `video_*.d` note and the
**Video** paragraph near line 213 to mention `VideoProducer` /
`FrameSource` / `VideoTransport`. Stay under 250 lines.

### 3. `TODO.md`
Remove the first item under "# VideoSystem related" (the guidemo
video_producer.d / video_controller.d extraction item), keeping the
section headers.

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
passes (line-length and ARCHITECTURE.md size checks).
