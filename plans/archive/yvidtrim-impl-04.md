# Phase 4: Threaded Player & J-K-L Shuttle State Machine

Implement `media/player.d` (`FfmpegFrameSource`, `TransportHost`,
`PlayerSession`) and `media/shuttle.d` (NLE J-K-L shuttle, stepping, marks,
loop, and exit-dump dirty tracking).

Read `codestyle.md` before writing code. Key rules:
- Max 80 cols per line, 2-space indent, LF line endings, `{` on same line.
- No `get*`/`set*` prefixes, no consecutive caps (`Ffmpeg`, `Pts`, `Eof`, not
  `FFmpeg`/`PTS`/`EOF`), no default params, no `out` params, no overloaded
  methods (except property getter/setter pairs), `<= 3` ctor args (`*Params`),
  `public:`/`protected:`/`private:` section labels, scoped heavy `std.*`
  imports, functions <= 50 lines, non-null asserts + `invariant` blocks.
- Do NOT run `git commit` in this subagent.

## Tasks

### 1. `source/yvidtrim/media/player.d`
- `enum videoEosEvent = "yvidtrimVideoEos";`
- `FfmpegFrameSource : FrameSource`:
  - Wraps `yvidtrim_ffmpeg_Player*`, `AudioMasterClock`, and synchronized/atomic
    `keyframeOnly` and `audioEnabled` flags.
  - `seek(long ptsUs)`: reads `keyframeOnly` flag and calls
    `yvidtrim_ffmpeg_player_seek`.
  - `next(ref VideoFrame f)`:
    - Back-pressure: if `audioClock.queuedUs() > 250_000`, sleep 5 ms and return
      `DecodeStatus.again` so audio lead stays <= ~250 ms and audio-only files
      pace cleanly.
    - Syncs `yvidtrim_ffmpeg_player_set_audio_enabled` if changed.
    - Calls `yvidtrim_ffmpeg_player_step(player, 15, &res)`.
    - `VIDEO`: populates `VideoFrame` (format, planes, pitches, matrix, range,
      `ptsUs`, `release = &releaseFfmpegFrame`, `releaseCtx = frame_handle`),
      returns `DecodeStatus.frame`.
    - `AUDIO`: pushes PCM slice to `audioClock.pushPcm(...)` when audio enabled,
      returns `DecodeStatus.again`.
    - `EOF`: calls `audioClock.notifyAudioEof()`, returns `endOfStream`.
    - `ERROR`: returns `DecodeStatus.failed`.
- `interface TransportHost`:
  - `void seek(long targetUs, bool keyframeOnly);`
  - `void play();`
  - `void pause();`
  - `void playbackRate(float r);`
  - `void audioEnabled(bool enabled);`
  - `long clockNowUs();`
  - `void notifyClockChanged();`
- `struct PlayerSessionParams`: fluent struct (`ui`, `mediaInfo`, `keyframes`,
  `videoWidget` (`@nullable`), `onEos` (`@nullable`)).
- `final class PlayerSession : TransportHost`:
  - Owns `MediaInfo`, `KeyframeIndex`, `VideoFrameQueue` (capacity 6),
    `AudioMasterClock`, `FfmpegFrameSource`, `VideoProducer`, `VideoStream`.
  - Opens SDL audio stream (or `null` fallback for video-only/no-device),
    starts `VideoProducer`, implements `TransportHost` (flush queue -> move
    clock -> set source seek mode & audio flag -> signal producer -> notify
    widget), and provides idempotent `close()`.

### 2. `source/yvidtrim/media/shuttle.d`
- Speed ladder:
  `[-32, -16, -8, -4, -2, -1, -0.5, 0, 0.5, 1, 2, 4, 8, 16, 32]`.
- `struct ShuttleParams`: fluent struct (`host`, `keyframes`, `durationUs`,
  `frameDurationUs`, `lastPositionUs`, `hasVideo`).
- `struct ShuttleState`: `speed`, `playing`, `positionUs`, `markInUs`,
  `markOutUs`, `initialMarkOutUs`, `loopEnabled`, `dragging`, `endOfStream`,
  `kHeld`, `marksDifferFromInitial`, `exportedCurrentMarks`,
  `needsShuttleTimer`, `needsDwellTimer`, `needsAudioUiTimer`.
- `final class ShuttleController`:
  - J-K-L & transport actions:
    - `togglePlayPause()` (`Space`): `0 <-> +1` (with loop start jump to
      `markInUs` if outside `[markInUs, markOutUs)`, or restart from `0`).
    - `pressL()` (`L` without `K`): `<= 0 -> +1`, else double up to `+32`.
    - `pressJ()` (`J` without `K`): `>= 0 -> -1`, else double down to `-32`.
    - `pressK()` / `releaseK()`: park immediately at `0`, track `kHeld`.
    - `pressKNeighbor(int dir)`, `releaseKNeighbor(int dir)`, `onDwellTimer()`:
      `dir` in `{-1, +1}`; tap (`release` before 250 ms dwell) steps `-1`/`+1`
      frame; hold (`onDwellTimer` after 250 ms) shuttles at `-0.5x`/`+0.5x`;
      release returns to `0`.
    - `stepFrames(long n)` (`[`/`]`, `Left`/`Right`), `stepSeconds(long s)`
      (`Shift+Left`/`Shift+Right`), `jumpToStart()`, `jumpToEnd()`,
      `jumpToMarkIn()`, `jumpToMarkOut()`.
  - Execution modes & `onShuttleTick(double dtSec)`:
    - `0`: paused, no timers.
    - `+1x`: audio master, continuous.
    - `+0.5x`, `+2x`, `+4x`: muted audio, continuous scaled clock.
    - `>= +8x` or `<= -2x`: muted audio, 60 ms shuttle timer stepping keyframes
      via `KeyframeIndex` (always advances >= 1 keyframe when crossing or
      within gap).
    - `-0.5x`, `-1x`: muted audio, 60 ms shuttle timer stepping backward.
    - Leaving keyframe-only mode to `0` or `+1x` issues one precise seek.
  - Marks & exit dump tracking:
    - `markInAtCurrent()`, `markOutAtCurrent()` with auto-swap invariant
      `0 <= markInUs <= markOutUs <= lastPositionUs`, resetting
      `exportedCurrentMarks = false`.
    - `toggleLoop()`.
    - `markExported()` (`exportedCurrentMarks = true`).
    - `bool shouldDumpOnExit() const` (`marksDifferFromInitial &&
      !exportedCurrentMarks`).
  - Loop & EOS callbacks:
    - `onPresented(long ptsUs, uint generation)`, `onAudioUiTick()`, `onEnd()`.
    - Forward loop wraps at `>= markOutUs` to `markInUs`; reverse loop wraps at
      `<= markInUs` to `markOutUs`; non-loop EOS parks at `0`.
  - Scrubbing:
    - `beginDrag()`, `scrubTo(long targetUs)` (uses `keyframeOnly` preview when
      `durationUs >= 30_000_000`), `endDrag()` (final precise seek + resume if
      was playing).
- Comprehensive unit tests with a `FakeTransportHost` covering every shortcut,
  speed ladder transition, K+J/L tap vs hold, loop wrap, keyframe-to-precise
  park seek, marks auto-swap, and exit-dump flag rules.

### 3. Build Wiring
- Add `'source/yvidtrim/media/player.d'` and `'source/yvidtrim/media/shuttle.d'`
  to `yvidtrim_lib_src` in root `meson.build`.

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
