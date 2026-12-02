# Phase 3: Media Probe & Audio Master Clock

Implement pure-D media metadata/keyframe probing (`media/probe.d`) and the
audio-master playback clock (`media/audio_clock.d`).

Read `codestyle.md` before writing code. Key rules:
- Max 80 cols per line, 2-space indent, LF line endings, `{` on same line.
- No `get*`/`set*` method prefixes (use `rate()` / `rate(float r)`).
- No consecutive capital letters in D types/functions (`Ffmpeg`, `Pts`, `Eof`,
  `Sdl`, `Fps`, not `FFmpeg`/`PTS`/`EOF`/`SDL`/`FPS`).
- No default param values, no `out` params, no overloaded functions (except
  property getter/setter pairs), `<= 3` ctor args (`*Params` structs),
  `public:`/`protected:`/`private:` section labels, scoped heavy `std.*`
  imports, functions <= 50 lines, constructor non-null asserts + `invariant`.
- Do NOT run `git commit` in this subagent.

## Tasks

### 1. `source/yvidtrim/media/probe.d`
- Domain types:
  - `enum StreamKind { other, video, audio, subtitle }`
  - `struct StreamInfo` (index, kind, codecName, profileName, level, bitRate,
    width, height, fpsNum, fpsDen, avgFpsNum, avgFpsDen, pixFmtName,
    colorSpace, colorRange, colorPrimaries, colorTrc, colorMatrix, sampleRate,
    channels, channelLayout, sampleFmtName, language, isDefault).
  - `struct MediaInfo` (path, formatName, durationUs, startTimeUs, bitRate,
    primaryVideoIndex, primaryAudioIndex, frameDurationUs, lastPositionUs,
    streams; helpers `bool hasVideo() const`, `bool hasAudio() const`,
    `const(StreamInfo)* primaryVideo() const`,
    `const(StreamInfo)* primaryAudio() const`).
  - `struct KeyframeIndex`: wraps sorted ascending `const(long)[] timestampsUs`:
    - `Nullable!long atOrAfter(long targetUs, long toleranceUs) const`
    - `Nullable!long atOrBefore(long targetUs, long toleranceUs) const`
    - `Nullable!long nextAfter(long posUs) const`
    - `Nullable!long prevBefore(long posUs) const`
    - `size_t length() const`
  - `struct ProbeResult` (`bool ok`, `string errorMessage`, `MediaInfo info`,
    `KeyframeIndex keyframes`).
- Functions:
  - `ProbeResult probeMediaFile(string path)`:
    - Opens probe via `yvidtrim_ffmpeg_probe_open`, checks `hasVideo||hasAudio`.
    - Derives `frameDurationUs` from `avgFps` (fallback `fps`, fallback `40_000`
      us).
    - Computes `lastPositionUs`: `max(0, durationUs - frameDurationUs)` for
      video; `durationUs` for audio-only.
    - Extracts keyframes when `primaryVideoIndex >= 0`.
  - `string formatMediaInfoText(in MediaInfo info, in KeyframeIndex kf)` for
    the Info popup (container, path, duration, bitrate, keyframe count, all
    video/audio/subtitle streams).
  - `string formatTimecodeUs(long us, long frameDurationUs)` (`HH:MM:SS:FF`)
    and `string formatTimestampMs(long us)` (`HH:MM:SS.mmm`).
- Unit tests:
  - `KeyframeIndex`: `atOrAfter`, `atOrBefore`, tolerance bounds, `nextAfter`,
    `prevBefore`, empty index.
  - `formatMediaInfoText` for video+audio, video-only, audio-only.
  - `formatTimecodeUs` and `formatTimestampMs`.

### 2. `source/yvidtrim/media/audio_clock.d`
- `interface AudioSink`:
  - `int put(const(ubyte)[] pcmBytes);`
  - `void clear();`
  - `void pause();`
  - `void resume();`
  - `int queuedBytes();`
  - `void close();`
- `final class SdlAudioSink : AudioSink`: wraps `yvidtrim_sdl3_audio_*`.
- `struct AudioClockParams`: fluent struct with `sink` (`@nullable`),
  `sampleRate`, `channels`, `fallbackClock` (`@nullable`, default
  `SystemClock`).
- `final class AudioMasterClock : PlaybackClock`:
  - Mutex-guarded state (`nowUs()`, `paused()`, `rate()`, `pause()`,
    `resume()`, `seekTo(long us)`, `rate(float r)`,
    `pushPcm(long ptsUs, const(ubyte)[] pcmBytes)`, `notifyAudioEof()`,
    `queuedUs()`, `close()`).
  - Uses `fallbackClock` (`SystemClock`) when `sink is null`, `rate != 1.0f`,
    before first post-seek audio anchor, or on `audioEof && queuedBytes == 0`
    (rebasing `fallbackClock` to `submittedEndPtsUs` for video tail frames).
  - Monotonic `lastReportedUs` clamp during forward audio playback (reset on
    `seekTo`).
- Unit tests with `FakeAudioSink` + fake monotonic `SystemClock` source:
  - Pause/resume/seek/rate transitions.
  - Silent fallback when `sink is null` and when `rate != 1.0f`.
  - Monotonic clamping (`lastReportedUs`).
  - Audio-EOF handoff when `queuedBytes == 0`.
  - `queuedUs()` calculation.

### 3. Build Wiring
- Add `'source/yvidtrim/media/probe.d'` and
  `'source/yvidtrim/media/audio_clock.d'` to `yvidtrim_lib_src`.

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
