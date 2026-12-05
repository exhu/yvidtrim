# Test Samples

Small synthetic media clips for manually reproducing and debugging `yvidtrim`
playback, scrubbing, seeking, and audio/video synchronization edge cases. All
video clips use FFmpeg `testsrc2` so frame numbers and timestamps are visible
directly in the picture.

## Files

- `short_h264_bframes_aac_10s.mp4` (10 s, 480x270, 25 fps, 2 s GOP, High
  profile with B-frames, 48 kHz stereo AAC): below the 30 s keyframe-scrub
  threshold (`longClipThresholdUs`). Exercises paused startup, precise
  scrollbar drag, and paused rewind with frame-threaded decoding + audio.
- `long_h264_bframes_aac_35s.mp4` (35 s, 320x180, 25 fps, 2 s GOP, High
  profile with B-frames, 48 kHz mono AAC): at or above the 30 s threshold.
  Exercises keyframe-only preview (`AVDISCARD_NONKEY`) during scrollbar drag
  followed by a precise seek on drag release, plus J/L shuttle modes.
- `long_gop_h264_aac_35s.mp4` (35 s, 320x180, 25 fps, 10 s GOP, High profile
  with B-frames, 48 kHz mono AAC): sparse keyframes at 0, 10, 20, and 30 s.
  Exercises long-GOP scrubbing, forward decode-to-target seeks, and smart-cut
  GOP boundary handling.
- `video_only_h264_10s.mp4` (10 s, 480x270, 25 fps, 2 s GOP, no audio):
  isolates video decoding, seeking, and `SystemClock` fallback without an
  audio sink.
- `audio_only_aac_10s.m4a` (10 s, 48 kHz stereo AAC, no video): exercises
  audio-only UI mode, audio UI refresh timer, and the 250 ms audio-only
  back-pressure cap.
- `short_video_long_audio_12s.mp4` (4 s video + 12 s audio, 320x180, 25 fps,
  48 kHz mono AAC): exercises early video EOF while audio continues, verifying
  the video+audio lead safety cap and audio-EOF handoff.

## Regenerating

```bash
ffmpeg -y -loglevel error \
  -f lavfi -i testsrc2=size=480x270:rate=25:duration=10 \
  -f lavfi -i sine=frequency=440:sample_rate=48000:duration=10 \
  -c:v libx264 -preset fast -crf 28 -g 50 -sc_threshold 0 \
  -c:a aac -ac 2 -b:a 64k -movflags +faststart \
  test-samples/short_h264_bframes_aac_10s.mp4

ffmpeg -y -loglevel error \
  -f lavfi -i testsrc2=size=320x180:rate=25:duration=35 \
  -f lavfi -i sine=frequency=440:sample_rate=48000:duration=35 \
  -c:v libx264 -preset fast -crf 30 -g 50 -sc_threshold 0 \
  -c:a aac -ac 1 -b:a 48k -movflags +faststart \
  test-samples/long_h264_bframes_aac_35s.mp4

ffmpeg -y -loglevel error \
  -f lavfi -i testsrc2=size=320x180:rate=25:duration=35 \
  -f lavfi -i sine=frequency=440:sample_rate=48000:duration=35 \
  -c:v libx264 -preset fast -crf 30 -g 250 -sc_threshold 0 \
  -c:a aac -ac 1 -b:a 48k -movflags +faststart \
  test-samples/long_gop_h264_aac_35s.mp4

ffmpeg -y -loglevel error \
  -f lavfi -i testsrc2=size=480x270:rate=25:duration=10 \
  -c:v libx264 -preset fast -crf 28 -g 50 -sc_threshold 0 \
  -an -movflags +faststart \
  test-samples/video_only_h264_10s.mp4

ffmpeg -y -loglevel error \
  -f lavfi -i sine=frequency=440:sample_rate=48000:duration=10 \
  -c:a aac -ac 2 -b:a 64k -movflags +faststart \
  test-samples/audio_only_aac_10s.m4a

ffmpeg -y -loglevel error \
  -f lavfi -i testsrc2=size=320x180:rate=25:duration=4 \
  -f lavfi -i sine=frequency=440:sample_rate=48000:duration=12 \
  -c:v libx264 -preset fast -crf 30 -g 50 -sc_threshold 0 \
  -c:a aac -ac 1 -b:a 48k -movflags +faststart \
  test-samples/short_video_long_audio_12s.mp4
```
