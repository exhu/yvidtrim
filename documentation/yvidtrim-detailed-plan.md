# yvidtrim Detailed Implementation Plan

Detailed technical design for implementing `yvidtrim`, a frame-accurate,
keyboard-driven video/audio trimmer in D targeting lossless smart cuts
(re-encoding only GOP boundaries). Expands on `vidtrim-initial-plan.md` and
builds on `yguilib`, `ffmpeg_smart_cut_implementation_concept.md`,
`video_editor_scrubbing_controls_design_guide.md`, and
`video_playback_architecture.md`.

---

## 1. Goals, CLI Contract & Core Semantics

### 1.1 Command-Line Interface

```
yvidtrim [options] <media-file>

Options:
  -o, --output <path>   Explicit output file path (overrides default naming)
  -y, --overwrite       Overwrite output file if it already exists
  -h, --help            Print usage and exit 0
```

Startup validation:
- Require exactly one positional `<media-file>` argument.
- Probe `<media-file>` before opening the GUI window.
- If the file cannot be opened or contains **neither** a video stream **nor**
  an audio stream, print a clear diagnostic to `stderr` and exit non-zero.
- Supported media combinations:
  - **Video + Audio**: full video presentation synced to audio master clock.
  - **Video-only (no audio)**: full video presentation synced to monotonic
    `SystemClock`.
  - **Audio-only (no video)**: audio playback synced to audio master clock;
    the main viewport displays a centered `"No video"` label.

### 1.2 Output File Naming

When `-o` is not specified, the default output path is placed in the same
directory as the input file using the pattern:

```
<dir>/<stem>-<hhmmss_sss>-<hhmmss_sss>.<ext>
```

where each timestamp is formatted from `markInUs` and `markOutUs` (rounded to
milliseconds) as zero-padded `HHMMSS_mmm`:
- Example: input `my.mp4`, Mark In `0:03:12.350`, Mark Out `0:10:00.000`
  -> `my-000312_350-001000_000.mp4`.
- Collision avoidance: if the computed path already exists and `-y` was not
  passed, append `_2`, `_3`, ... before `.<ext>` (e.g.,
  `my-000312_350-001000_000_2.mp4`).

### 1.3 In/Out Mark Semantics & Exit Dump Rule

- Initial state on open:
  - `markInUs = 0`
  - `markOutUs = lastPositionUs` (for video: `lastFramePtsUs = durationUs -
    frameDurationUs`; for audio-only: `durationUs`)
- Inclusive semantics:
  - `markInUs` is the first included frame/sample position.
  - `markOutUs` is the last included frame/sample position.
  - Export interval is `[tStart, tEnd)` where `tStart = markInUs` and
    `tEnd = min(durationUs, markOutUs + frameDurationUs)` (for audio-only,
    `tEnd = min(durationUs, markOutUs)` when `markOutUs == durationUs`, or
    `min(durationUs, markOutUs + stepQuantumUs)`).
- Auto-swap invariant:
  - Pressing `i` sets `markInUs = currentPosUs`; if `markInUs > markOutUs`,
    swap `markInUs` and `markOutUs`.
  - Pressing `o` sets `markOutUs = currentPosUs`; if `markOutUs < markInUs`,
    swap `markInUs` and `markOutUs`.
  - Invariant `0 <= markInUs <= markOutUs <= lastPositionUs` always holds.
- **Unexported Mark Dump on Exit**:
  - Track `marksDifferFromInitial` (`markInUs != 0 || markOutUs !=
    initialMarkOutUs`) and `exportedCurrentMarks` (reset to `false` whenever
    `markInUs` or `markOutUs` changes; set to `true` when `Enter` or
    `Ctrl+Enter` runs).
  - On clean application exit, if `marksDifferFromInitial &&
    !exportedCurrentMarks`, print to `stdout`:
    ```
    No export has been requested, but there are changed in/out marks.
    Here are the commands to do the smartcut:
    <generated ffmpeg commands>
    ```

---

## 2. Architectural Constraints & Naming Rules

All implementation work must obey `AGENTS.md`, `ARCHITECTURE.md`, and
`codestyle.md`:
- **`yguilib` independence**: `yguilib/` never imports or links
  `source/yvidtrim/` or `yvidtrim-clibs/`.
- **Private C wrappers only**: never import FFmpeg or SDL3 C headers directly
  in D. Wrap them in `yvidtrim-clibs/` via the `wrap-c-lib` skill.
- **Main-thread GUI/GL**: widget mutations and GLES calls happen only on the
  main thread; worker threads communicate via `UiSystem.sendAppEvent` and
  `VideoFrameQueue`.
- **Naming convention**: do **not** use leading or trailing underscores in
  symbol, module, or file names (e.g., use `smartcut`, not `export_`).
- **Build & test**: Meson + Ninja only; every D module with `unittest` blocks
  must be linked in `yvidtrim_test` using `source/yvidtrim/test_main.d`.
- **Zero-CPU idle**: no periodic timers while paused, idle, or showing static
  overlays.

---

## 3. Package & Module Topology

```
yvidtrim-clibs/
  meson.build                 # libav*/libsw* + sdl3 deps, libs, C tests
  yvidtrim_ffmpeg.h           # opaque probe + player C API (no FFmpeg hdrs)
  yvidtrim_ffmpeg.c           # libavformat/codec/util + swscale/swresample
  yvidtrim_ffmpeg_test.c      # standalone C test (in-memory synthetic media)
  yvidtrim_sdl3.h             # opaque SDL3 audio stream C API
  yvidtrim_sdl3.c             # SDL_INIT_AUDIO subsystem + audio stream
  yvidtrim_sdl3_test.c        # standalone C test (init, NULL guards, quit)

source/yvidtrim/
  app.d                       # CLI parsing, probe, audio init, app startup
  clibs/
    ffmpeg.d                  # extern(C) D bindings for yvidtrim_ffmpeg
    sdl3.d                    # extern(C) D bindings for yvidtrim_sdl3
  media/
    probe.d                   # MediaInfo, StreamInfo, KeyframeIndex, format
    audio_clock.d             # AudioMasterClock : PlaybackClock + fallback
    player.d                  # FfmpegFrameSource, AudioOnlyDriver, session
    shuttle.d                 # NLE transport, J-K-L shuttle, marks, loop
  smartcut/
    planner.d                 # GOP partitioner, codec profiles, sh/argv dump
    runner.d                  # async ffmpeg execution + stderr progress
  model.d                     # MainModel, OverlayKind, ExportState
  view.d                      # MainView syncing widgets, timeline, overlays
  controller.d                # MainController: input, shuttle, overlays
  uitree/
    mainview.d                # resizable flex layout, viewport, toolbar
    timeline.d                # scrub bar with [In, Out] highlight & ticks
    overlays.d                # Help, Info, Export log+progress, Tooltip
```

---

## 4. Small `yguilib` Extensions

Two minimal, app-agnostic additions in `yguilib/` support `yvidtrim` without
introducing any domain coupling:

### 4.1 Playback Rate Scaling in `MediaClock` & `VideoSystem`
- **`yguilib/source/yguilib/video/clock.d`**:
  - Add `float rate();` to `MediaClock` (or `PlaybackClock` + `MediaClock`,
    since `VideoSystem` holds `MediaClock`). `SystemClock` already implements
    `float rate() const` (returns `> 0`, default `1.0f`).
- **`yguilib/source/yguilib/widget/internal/video_system.d`**:
  - In `rearmTimer(VideoStream s)`:
    ```
    mediaDeltaUs = nextPts - clock.nowUs()
    wallDeltaUs  = cast(long)(mediaDeltaUs / max(clock.rate(), 0.01f))
    ```
  - Ensures `2x` / `4x` forward playback fires timers 2x / 4x sooner in wall
    time and `0.5x` waits 2x longer instead of spinning.
  - Add headless `VideoRig` unit tests for `0.5x` and `4x` timer intervals.

### 4.2 Truncation-Aware Hints in `Tooltip`
- **`yguilib/source/yguilib/controls/tooltip.d`**:
  - Add `bool onlyWhenTruncated = false;` to `Tooltip` component (plus helper
    `Tooltip.whenTruncated(string hintText = null)`).
  - Expose a lightweight truncation flag on `TextLabel` layout cache (set by
    `layout_text` when single-line text is ellipsized or wrapped text overflows
    its widget bounds).
  - In `Tooltip.resolveText(const Widget owner)`: if `onlyWhenTruncated` is
    true and `owner`'s `TextLabel` is not currently truncated, return `""` so
    `TooltipSystem` does not pop up.
  - Toolbar buttons keep `onlyWhenTruncated = false` (always show hint on
    hover); filename/status labels use `onlyWhenTruncated = true`.
  - Add unit tests in `tooltip.d` covering both truncated and fitting labels.

---

## 5. Private C Wrappers (`yvidtrim-clibs/`)

Follows `wrap-c-lib`: `#pragma once`, `extern "C"`, opaque structs,
`yvidtrim_<lib>_` prefix, `gnu_symbol_visibility : 'hidden'`, explicit NULL
contracts, and standalone `*_test.c` tests in `yvidtrim-clibs/meson.build`.

### 5.1 FFmpeg Wrapper (`yvidtrim_ffmpeg.[h|c]`)

Meson dependencies: `libavformat`, `libavcodec`, `libavutil`, `libswresample`,
`libswscale` (all available via `pkg-config`, FFmpeg 6.x).

#### Probe API
```c
typedef struct yvidtrim_ffmpeg_Probe yvidtrim_ffmpeg_Probe;

typedef enum {
  YVIDTRIM_FFMPEG_STREAM_OTHER = 0,
  YVIDTRIM_FFMPEG_STREAM_VIDEO = 1,
  YVIDTRIM_FFMPEG_STREAM_AUDIO = 2,
  YVIDTRIM_FFMPEG_STREAM_SUBTITLE = 3
} yvidtrim_ffmpeg_StreamKind;

typedef struct {
  int stream_index;
  yvidtrim_ffmpeg_StreamKind kind;
  char codec_name[64];
  char profile_name[64];
  int level;
  int64_t bit_rate;
  /* Video fields (0 when non-video) */
  int width;
  int height;
  int fps_num;
  int fps_den;
  int avg_fps_num;
  int avg_fps_den;
  char pix_fmt_name[64];
  int color_space;     /* mapped to small enum: bt601/bt709/bt2020/unknown */
  int color_range;     /* limited / full / unknown */
  char color_primaries[32];
  char color_trc[32];
  char color_matrix[32];
  /* Audio fields (0 when non-audio) */
  int sample_rate;
  int channels;
  char channel_layout[64];
  char sample_fmt_name[32];
  /* Metadata */
  char language[16];
  int is_default;
} yvidtrim_ffmpeg_StreamInfo;

typedef struct {
  char format_name[128];
  int64_t duration_us;     /* normalized >= 0 */
  int64_t start_time_us;   /* container/stream start offset */
  int64_t bit_rate;
  int stream_count;
  int primary_video_index; /* -1 if audio-only */
  int primary_audio_index; /* -1 if video-only */
} yvidtrim_ffmpeg_ContainerInfo;
```

Key probe functions:
- `yvidtrim_ffmpeg_probe_open(const char *path, char *err_buf, size_t err_cap)`
- `yvidtrim_ffmpeg_probe_container(const Probe *p, ContainerInfo *out)`
- `yvidtrim_ffmpeg_probe_stream(const Probe *p, int idx, StreamInfo *out)`
- `yvidtrim_ffmpeg_probe_keyframes(p, vid_idx, &keys_out, &count_out,
  &packet_count_out)`
  - Fast demux-only packet scan (`av_read_frame` with no codec decode).
  - Collects `yvidtrim_ffmpeg_Keyframe`s where
    `(pkt.flags & AV_PKT_FLAG_KEY) != 0`: PTS (normalized relative to
    `start_time_us`, in microseconds), decode-order packet index, and the
    count and earliest PTS of its leading pictures (later packets up to the
    next keyframe shown before it); plus the stream's packet count.
  - Sorts/deduplicates by PTS; caller frees the array via
    `yvidtrim_ffmpeg_free_keyframes`.
- `yvidtrim_ffmpeg_probe_close(Probe *p)` (NULL-safe).

#### Player / Decoder API
```c
typedef struct yvidtrim_ffmpeg_Player yvidtrim_ffmpeg_Player;
typedef struct yvidtrim_ffmpeg_FrameHandle yvidtrim_ffmpeg_FrameHandle;

typedef enum {
  YVIDTRIM_FFMPEG_STEP_AGAIN = 0,
  YVIDTRIM_FFMPEG_STEP_VIDEO = 1,
  YVIDTRIM_FFMPEG_STEP_AUDIO = 2,
  YVIDTRIM_FFMPEG_STEP_EOF   = 3,
  YVIDTRIM_FFMPEG_STEP_ERROR = 4
} yvidtrim_ffmpeg_StepKind;

typedef enum {
  YVIDTRIM_FFMPEG_PIX_RGBA8 = 0,
  YVIDTRIM_FFMPEG_PIX_I420  = 1,
  YVIDTRIM_FFMPEG_PIX_NV12  = 2
} yvidtrim_ffmpeg_PixFmt;
```

Key player functions:
- `yvidtrim_ffmpeg_player_open(path, video_idx, audio_idx, err_buf, err_cap)`
  - Accepts `video_idx < 0` (audio-only) or `audio_idx < 0` (video-only), but
    fails if both `< 0`.
  - Sets `avcodec_open2` with multi-threaded decoding (`thread_count = 0`,
    auto) for responsive scrubbing.
  - Configures `SwrContext` (when audio present) to output packed interleaved
    `AV_SAMPLE_FMT_FLT` at source `sample_rate` and `channels` (matching
    `SDL_AUDIO_F32`).
- `yvidtrim_ffmpeg_player_seek(Player *p, int64_t target_us, int keyframe_only)`
  - Adds `start_time_us` back before calling `av_seek_frame(...,
    AVSEEK_FLAG_BACKWARD)`.
  - Calls `avcodec_flush_buffers` on active video and/or audio decoders and
    resets internal EOF/draining flags.
  - Sets `drop_before_us = keyframe_only ? INT64_MIN : target_us`.
  - When `keyframe_only` is non-zero, also sets `skip_frame =
    AVDISCARD_NONKEY` on the video codec context (restored to
    `AVDISCARD_DEFAULT` on precise seek) for fast high-speed shuttle.
- `yvidtrim_ffmpeg_player_step(Player *p, int budget_ms, StepResult *out)`
  - Runs at most `budget_ms` (~15 ms) so `VideoProducer` sees stop/seek
    commands promptly.
  - Video frame path:
    - If `AVFrame.format` is `YUV420P`/`YUVJ420P` -> zero-copy `I420` via
      `av_frame_clone` wrapped in `FrameHandle`.
    - If `NV12` -> zero-copy `NV12` via `av_frame_clone`.
    - If `RGBA` -> zero-copy `RGBA8`.
    - Otherwise (e.g., 10-bit `YUV420P10LE`, `YUV422P`, `YUV444P`, `PAL8`) ->
      lazily creates `SwsContext` and converts into an owned `I420` `AVFrame`
      wrapped in `FrameHandle`.
    - Maps `AVColorSpace` and `AVColorRange` to `yguilib` matrix/range enums
      (`YUVJ420P` forces `full` range).
    - Drops frames with `pts_us < drop_before_us` during precise seek (keeping
      the last frame at/before target if target falls between frames).
    - `yvidtrim_ffmpeg_frame_release(void *handle)` calls `av_frame_free` and
      `free(handle)` — 100% thread-safe (compatible with `VideoFrame.release`).
  - Audio frame path:
    - When `audio_enabled` (not muted by shuttle speed != 1x): converts via
      `SwrContext` into internal reusable float buffer and returns `STEP_AUDIO`
      with `pts_us`, `samples_ptr`, `byte_count`, `frame_count`.
    - When `audio_enabled == 0`: skips decoding audio packets immediately
      (zero wasted CPU during fast-forward/reverse shuttle).
- `yvidtrim_ffmpeg_player_set_audio_enabled(Player *p, int enabled)`
- `yvidtrim_ffmpeg_player_close(Player *p)` (NULL-safe).

### 5.2 SDL3 Audio Wrapper (`yvidtrim_sdl3.[h|c]`)

Expands the existing stub in `yvidtrim-clibs/yvidtrim_sdl3.[h|c]` and links
`dependency('sdl3')`. Keeps audio subsystem initialization completely isolated
from `yguilib_sdl3` (`SDL_INIT_EVENTS | SDL_INIT_VIDEO`):

```c
typedef struct yvidtrim_sdl3_AudioStream yvidtrim_sdl3_AudioStream;

int  yvidtrim_sdl3_audio_init(void);   /* SDL_InitSubSystem(SDL_INIT_AUDIO) */
void yvidtrim_sdl3_audio_quit(void);   /* SDL_QuitSubSystem(SDL_INIT_AUDIO) */

/* Opens default playback device stream in interleaved F32 format.
 * Returns NULL if no audio device is available or on error. */
yvidtrim_sdl3_AudioStream *yvidtrim_sdl3_audio_open(
  int sample_rate,
  int channels
);
void yvidtrim_sdl3_audio_close(yvidtrim_sdl3_AudioStream *stream);
int  yvidtrim_sdl3_audio_put(
  yvidtrim_sdl3_AudioStream *stream,
  const void *data,
  int byte_len
);
void yvidtrim_sdl3_audio_clear(yvidtrim_sdl3_AudioStream *stream);
void yvidtrim_sdl3_audio_pause(yvidtrim_sdl3_AudioStream *stream);
void yvidtrim_sdl3_audio_resume(yvidtrim_sdl3_AudioStream *stream);
int  yvidtrim_sdl3_audio_queued_bytes(yvidtrim_sdl3_AudioStream *stream);
```

---

## 6. Playback, Audio Clock & Threading Architecture

### 6.1 Data & Thread Flow

```
  Worker Thread (VideoProducer / AudioLoop)         Main GUI Thread
  =========================================         ===============
  FfmpegFrameSource.next()
    |
    +--(STEP_VIDEO)--> VideoFrameQueue --onWake--> VideoSystem
    |                    (bounded FIFO, cap 6)       |  popDue(clock.nowUs)
    |                                                |  timer /= clock.rate
    |                                                v  upload & draw
    |                                              VideoSurface
    |
    +--(STEP_AUDIO)--> AudioMasterClock.pushPcm()  AudioMasterClock.nowUs()
                         | (only when rate==1x)      ^
                         v                           | (submittedEndPtsUs
                       SDL3 AudioStream -------------+  - queuedUs)
```

For **audio-only** files:
- No `VideoSurface` frames are queued (`VideoSurface` is hidden; centered
  `"No video"` label is shown).
- A lightweight `AudioOnlyWorker` (or the same `VideoProducer` with an audio-
  driving `FrameSource` that returns `again` while pacing the audio buffer)
  feeds `AudioMasterClock`.
- A main-thread UI refresh timer (~33 ms, active **only** while playing in
  audio-only mode, stopped when paused for 0% idle CPU) updates the timecode,
  scrub bar, and loop-end checks from `AudioMasterClock.nowUs()`.

### 6.2 `AudioMasterClock` (`source/yvidtrim/media/audio_clock.d`)

Implements `yguilib.video.clock.PlaybackClock` (including `float rate()`):
- Internal state guarded by a lightweight `Mutex` (microsecond hold times;
  never called under `VideoFrameQueue` lock):
  - `sdlStream`: `yvidtrim_sdl3_AudioStream*` (may be `null` for video-only,
    headless tests, or unavailable audio device).
  - `fallbackClock`: `SystemClock` used whenever `sdlStream is null` or
    `fRate != 1.0f` or before the first audio packet arrives after a seek.
  - `audioActive`: true when `sdlStream !is null && fRate == 1.0f &&
    hasAudioAnchor`.
  - `submittedEndPtsUs`: end timestamp (us) of the last PCM chunk pushed to
    SDL.
  - `bytesPerSec`: `sampleRate * channels * float.sizeof`.
  - `lastReportedUs`: prevents backward jitter during normal forward playback.
- `nowUs()`:
  - If `fPaused`: return `pausedAtUs`.
  - If `!audioActive`: return `fallbackClock.nowUs()`.
  - Query `queuedBytes = yvidtrim_sdl3_audio_queued_bytes(sdlStream)`.
  - Compute `queuedUs = (cast(long)queuedBytes * 1_000_000) / bytesPerSec`.
  - `pts = submittedEndPtsUs - queuedUs`; clamp `pts = max(pts, lastReportedUs)`
    (reset on `seekTo`).
  - If `queuedBytes == 0` at audio EOF while video still has tail frames,
    seamlessly hand off to `fallbackClock` rebased at `submittedEndPtsUs` so
    remaining video frames finish instead of freezing!
- `pause()` / `resume()`:
  - Snapshots `pausedAtUs = nowUs()`, pauses/resumes both `sdlStream` and
    `fallbackClock`.
- `seekTo(long us)`:
  - Clears `sdlStream` (`yvidtrim_sdl3_audio_clear`), resets `hasAudioAnchor =
    false`, sets `pausedAtUs = us`, `lastReportedUs = us`, seeks
    `fallbackClock.seekTo(us)`.
- `setRate(float r)` (`r > 0`):
  - Rebases current position `cur = nowUs()`.
  - If `r != 1.0f`: pauses and clears `sdlStream` (auto-mutes audio), sets
    `audioActive = false`, seeks `fallbackClock` to `cur` with `rate = r`.
  - If switching back to `r == 1.0f`: updates `fRate = 1.0f`, clears
    `sdlStream`, keeps `fallbackClock` until post-seek audio packets arrive.
- Back-pressure helper `queuedUs()`:
  - Worker checks `queuedUs()` before decoding ahead; caps audio lead at ~250
    ms so seeks clear minimal buffered audio and audio-only files pace
    cleanly.

### 6.3 `PlayerSession` (`source/yvidtrim/media/player.d`)

Encapsulates the open media file lifecycle:
- Holds `MediaInfo`, `KeyframeIndex`, `VideoFrameQueue` (cap 6),
  `AudioMasterClock`, `FfmpegFrameSource`, `VideoProducer`, and `VideoStream`.
- Exposes high-level operations used by `ShuttleController`:
  - `start(long startPtsUs)`
  - `seek(long targetPtsUs, bool keyframeOnly)` (flushes queue, moves clock,
    sets source seek mode + audio-enable flag, signals producer with new
    generation, calls `notifyVideoClockChanged`)
  - `setAudioEnabled(bool enabled)`
  - `close()` (idempotent: stops/joins producer, closes queue, destroys FFmpeg
    player and SDL audio stream; invoked from `MainController.onPop()`).

---

## 7. NLE Transport, J-K-L Shuttle & Loop (`source/yvidtrim/media/shuttle.d`)

Pure, headless-testable state machine driven by `MainController` (takes a
small `TransportHost` interface implemented by `PlayerSession` in production
and a fake in unit tests).

### 7.1 Shuttle Speed Ladder & J-K-L Rules

Speed ladder:
`[-32, -16, -8, -4, -2, -1, -0.5, 0, +0.5, +1, +2, +4, +8, +16, +32]`

| Input | Behavior |
| :--- | :--- |
| `Space` | Toggle between `0` (paused) and `+1` (normal play; respects loop) |
| `L` (no `K`) | If speed `<= 0` -> `+1`; else double (`+2..+32`) |
| `J` (no `K`) | If speed `>= 0` -> `-1`; else double (`-2..-32`) |
| `K` press | Park immediately at `0` (paused); record `kHeld` |
| `K` + tap `L`/`J` | Step `+1` / `-1` frame (on keyUp before dwell) |
| `K` + hold `L`/`J` | After 250 ms: slow `+-0.5x`; release returns to `0` |
| `[` / `]` or `Left` / `Right` | Pause (`0`) and step `-1` / `+1` frame |
| `Shift+Left` / `Shift+Right` | Pause (`0`) and jump `-1s` / `+1s` |
| `Home` / `End` | Jump to `0` / `lastPositionUs` |
| `Shift+I` / `Shift+O` | Jump to `markInUs` / `markOutUs` |

### 7.2 Execution Mode by Speed

| Speed | Audio | Decoder Mode | Scheduling |
| :--- | :--- | :--- | :--- |
| `0` (paused) | Paused | Idle | No timers (0% CPU) |
| `+1x` | Master | Continuous | `VideoSystem` + `AudioMasterClock` |
| `+0.5x, +2x, +4x` | Muted | Continuous | `VideoSystem` + scaled clock |
| `>= +8x` | Muted | `keyframeOnly` seek | Main-thread shuttle timer (60 ms) |
| `-0.5x, -1x` | Muted | Back-step seek | Main-thread shuttle timer (60 ms) |
| `<= -2x` | Muted | `keyframeOnly` seek | Main-thread shuttle timer (60 ms) |

Shuttle timer details:
- Started only while `speed < 0 || speed >= 8` (and for `K+J`/`K+L` hold dwell
  detection); stopped immediately on pause or normal speed.
- For high-speed keyframe stepping (`speed <= -2` or `speed >= 8`): computes
  `desired = posUs + cast(long)(dtSec * speed * 1_000_000)`. Snaps to the next
  keyframe in travel direction from `KeyframeIndex` (guaranteeing progress of
  at least one keyframe per tick if `desired` hasn't crossed one, or skipping
  multiple keyframes when `speed` is high).
- For `-0.5x` / `-1x`: advances target backward by `dt * speed`; for video
  files with dense keyframes uses exact step, or falls back to keyframe step
  if decoder latency exceeds budget, keeping UI responsive.
- On returning to `0` or `+1x` from any keyframe-only shuttle: issues a single
  precise seek to the current position so the parked frame is exact.

### 7.3 Loop In–Out Behavior

- When `loopEnabled == true`:
  - Pressing Play (`Space` or Play button) while `pos < markInUs` or
    `pos >= markOutUs` seeks to `markInUs` first.
  - During forward playback (`speed > 0`), when `onPresented(ptsUs)` reports
    `ptsUs >= markOutUs` (or `onEnd` arrives), immediately seeks to `markInUs`
    and continues playing at current speed.
  - During reverse shuttle (`speed < 0`), hitting `<= markInUs` wraps to
    `markOutUs`.
- When `loopEnabled == false`:
  - Hitting `lastPositionUs` / EOS parks at `0x` (paused); pressing Play at the
    end restarts from `0`.

---

## 8. Smart Cut Engine (`source/yvidtrim/smartcut/`)

### 8.1 Planner (`smartcut/planner.d`)

Pure D module taking `MediaInfo`, `KeyframeIndex`, `inputPath`, `outputPath`,
`markInUs`, `markOutUs`, and producing a `SmartCutPlan`:

```
struct SmartCutStep {
  string description;      // e.g. "Re-encode head (00:00:03.2 -> 00:00:05.0)"
  string[] argv;          // direct argv for pipeProcess (no shell)
  long expectedDurationUs; // for weighted progress calculation
}

struct SmartCutPlan {
  enum Mode { streamCopy, fullReencode, hybridSmartCut, audioOnly }
  Mode mode;
  string outputPath;
  string tempDirName;     // empty when no temp files needed
  string[] concatEntries; // relative filenames written to manifest.txt
  SmartCutStep[] steps;
  string[] warnings;      // e.g. codec fallback notes
}
```

#### Partitioning Logic (Video Files)

Let:
- `tStart = markInUs`
- `tEnd = min(durationUs, markOutUs + frameDurationUs)`
- `eps = max(1_000, frameDurationUs / 2)`
- `k1` = earliest keyframe in `KeyframeIndex` with `k >= tStart - eps`
- `k2` = latest keyframe in `KeyframeIndex` with `k <= tEnd + eps`
- `endAtEof = (durationUs - tEnd <= eps)`
- `copyEnd = endAtEof ? tEnd : leadingStart(k2)`: the copy stops before
  `k2`'s leading pictures (open GOP: decoded after `k2`, shown before it)
- `frames = (endAtEof ? packetCount : packetIndex(k2)) - packetIndex(k1)
  - leadingCount(k1)`: packets to copy, decode order
- `startOnKey = (|k1 - tStart| <= eps)`
- `endOnKey   = (|copyEnd - tEnd| <= eps)`

`KeyframeIndex` carries per keyframe its decode-order packet index, leading
picture count and earliest leading picture time, plus the stream's packet
count (`yvidtrim_ffmpeg_probe_keyframes`).

```
Timeline:
  [---- tStart ---- K1 ================ lead(K2) ---- tEnd ----]
        |-- Head --||------- Body ------||------ Tail ------|
        (re-encode)    (stream copy)          (re-encode)
```

Copying the body:
- `-to` cuts a stream copy by dts and overruns into `K2`, so the body is cut
  by packet count: `-frames:v <frames>`.
- `-ss <k1>` before `-i` shifts `K1` to 0 before the filters (the seek itself
  may land on an earlier keyframe, e.g. in Matroska);
  `-bsf:v noise=drop=lt(pts*tb\,-<eps>)` drops `K1`'s leading pictures and
  anything earlier. ffmpeg counts `-frames` after the drop.

Partition cases:
1. **Scenario C (Intra-GOP Re-encode)**: no packet data, no `k1`/`k2`,
   `k1 >= tEnd - eps`, `copyEnd <= k1` or `frames <= 0`
   - 1 step, no temp files: re-encode `[tStart, tEnd)` with matched video &
     audio parameters.
2. **Scenario B (Pure Stream Copy)**: `startOnKey && endOnKey`
   - 1 step, no temp files; the audio is copied from a second, unseeked
     input (see Audio below):
     ```
     ffmpeg -y -ss <k1> -i <input> [-to <copyEnd + 1s> -i <input>]
       -map 0:v:0 [-map 1:a?] -c copy -frames:v <frames> -bsf:v <drop>
       [-bsf:a <audio trim> | -an]
       -avoid_negative_ts make_zero [-movflags +faststart] <output>
     ```
3. **Scenario A (Hybrid 2-Part or 3-Part Smart Cut)**, all parts video-only:
   - **Head** (if `!startOnKey`): re-encode `[tStart, k1)` -> `part_head.<mid>`
     with accurate `-ss`/`-t` and matched encoder flags.
   - **Body**: stream copy `frames` packets from `k1` -> `part_body.<mid>` as
     above, with `-avoid_negative_ts make_zero`.
   - **Tail** (if `!endOnKey`): re-encode `[copyEnd, tEnd)` ->
     `part_tail.<mid>` with matched encoder flags.
   - **Concat**: write `manifest.txt` listing the generated parts and run:
     ```
     ffmpeg -y -f concat -safe 0 -i <tempDir>/manifest.txt
       [-to <tEnd + 1s> -i <input>] -map 0:v:0 [-map 1:a?] -c copy
       [-bsf:a <audio trim> | -an] [-movflags +faststart] <output>
     ```

Audio: audio in the parts would shift the video at the joins, so it is taken
from the source in the final step, stream-copied. That input has no `-ss`
(with stream copy the audio would start at the preceding video keyframe);
instead `-bsf:a noise=drop=lt(pts*tb\,<start>)+gte(pts*tb\,<end>),
setts=ts=TS-<start>/TB` keeps the packets starting in the cut and moves them
to 0. Times there are relative to the input start, like `-ss`.

#### Audio-Only Files
- 1 step, no temp files:
  ```
  ffmpeg -y -ss <tStart> -to <tEnd> -i <input>
    -map 0:a -c copy -avoid_negative_ts make_zero <output>
  ```

#### Codec & Intermediate Container Matrix

| Codec | Encoder | Temp Ext | Matched Flags |
| :--- | :--- | :--- | :--- |
| `h264` | `libx264` | `.ts` | pix_fmt, profile/lvl, fps, color, crf 18 |
| `hevc` | `libx265` | `.ts` | pix_fmt, profile, `-r`, color, crf 20 |
| `vp9` | `libvpx-vp9` | `.mkv` | `-pix_fmt`, `-r`, color, `-crf 24 -b:v 0` |
| `av1` | `libsvtav1` | `.mkv` | `-pix_fmt`, `-r`, color, `-crf 26` |
| Other | Fallback | `.mkv` | Warning in plan & Export UI; `libx264` fallback |

- **Streams**: map primary video (`-map 0:v:0`) plus all audio streams
  (`-map 0:a?` or, from the second input, `-map 1:a?` when audio exists).
- **Audio matching in full re-encodes**: map source audio codec to encoder
  (`aac` -> `aac`, `opus` -> `libopus`, `mp3` -> `libmp3lame`, `flac` ->
  `flac`, `pcm_*` -> same `pcm_*`), preserving `-ar <sample_rate>` and
  `-ac <channels>` per audio stream.
- **MP4/MOV faststart**: include `-movflags +faststart` only when output
  extension is `.mp4`, `.m4v`, `.mov`, or `.m4a`.

#### Shell Script Formatting (`formatPlanForStdout`)
- Renders POSIX-shell-escaped commands (single-quoted args with `'\''` escape):
  - For single-step plans: prints the single `ffmpeg ...` command.
  - For multi-step plans: prints `tmpdir=$(mktemp -d ...)`, each `ffmpeg` step,
    `cat <<'EOF' > "$tmpdir/manifest.txt"`, concat `ffmpeg`, and
    `rm -rf "$tmpdir"`.
- Output can be copy-pasted directly into a terminal or tweaked by the user.

### 8.2 Async Execution & Progress Parser (`smartcut/runner.d`)

Triggered by `Ctrl+Enter`:
1. Prints formatted commands to `stdout` (identical to `Enter`) and flushes.
2. Spawns a daemon worker `Thread` running `ExportRunner`:
   - Creates real temp dir (`std.file.tempDir` + unique suffix) when
     `plan.tempDirName.length > 0`; writes `manifest.txt`.
   - Executes each `SmartCutStep.argv` sequentially via
     `std.process.pipeProcess`
     (`Redirect.stdout | Redirect.stderrToStdout`, direct argv, no shell).
   - Reads byte stream incrementally, splitting on both `\n` and `\r` (since
     `ffmpeg` overwrites progress lines with `\r`).
   - Progress parsing (`parseFfmpegProgressLine`):
     - Parses `time=HH:MM:SS.xx` (or `out_time_us=...`), `frame=`, `fps=`,
       `speed=`.
     - Computes step progress `clamp(parsedTimeUs / step.expectedDurationUs,
       0.0, 1.0)` and overall progress weighted across all steps.
   - Thread-safe event delivery to GUI:
     - Appends lines and latest progress/status snapshot into a mutex-protected
       `ExportEventQueue` shared with `MainController`, then wakes the GUI via
       `UiSystem.sendAppEvent(exportUpdateEvent)` (coalesced wake flag so rapid
       ffmpeg output never floods the `MessageBus`).
   - Cancellation:
     - `requestCancel()` sets atomic cancel flag and calls `kill(pid)` on the
       active child process; worker cleans up temp dir on `scope(exit)` and
       posts `ExportStatus.cancelled`.

---

## 9. GUI Architecture, Layout & Overlays

### 9.1 Main Window Layout (`uitree/mainview.d`)

Resizable root `FlexContainer.column` anchored to all four window edges
(`anchorLeft/Top/Right/Bottom = 0`):

```
+-------------------------------------------------------------------------+
| [Video Viewport: flexGrow = 1, bg = near-black]                         |
|   - VideoSurface (VideoFit.contain, visible when hasVideo)              |
|   - "No video" centered TextLabel (visible when !hasVideo)              |
|   - Optional HUD badge (top-left, visible when speed != 0/1 or loop)    |
+-------------------------------------------------------------------------+
| [Timeline Scrub Bar: full width, height 28px]                           |
|   Scrollbar + customDraw [In ======== Out] highlight & marker ticks     |
+-------------------------------------------------------------------------+
| [Info Strip: FlexRow, spaceBetween, height 24px]                        |
|   Left:   00:03:12:08 / 00:10:00:00  frame 4808   [1.0x]                |
|   Center: In 00:03:12:08  Out 00:10:00:00  (Dur 00:06:47:17)            |
|   Right:  my-long-video-filename.mp4  (ellipsized + truncated tooltip)  |
+-------------------------------------------------------------------------+
| [Transport Bar: FlexRow, center, gap 6px, height 38px]                  |
|   [|<] [<<] [<|] [ Play ] [|>] [>>] [>|] | [In] [Out] [Loop] | [i] [?]  |
+-------------------------------------------------------------------------+
```

Anchored full-window overlay siblings (in ascending z-order on root):
1. `helpOverlay` — Keyboard Shortcuts popup (`?`)
2. `infoOverlay` — Video/Audio Stream Info popup (`Ctrl+Alt+I` or `i` button)
3. `exportOverlay` — Smart Cut stdout/stderr & progress popup (`Ctrl+Enter`)
4. `tooltipLayer` — Topmost `TooltipLayerBuilder` driven by `TooltipSystem`

### 9.2 Timeline Scrub Bar (`uitree/timeline.d`)

- Built over `yguilib.controls.scrollbars` (`ScrollbarBuilder` +
  `ScrollbarModel`) with millisecond range `[0, lastPositionMs]`, `dragEvent`
  wired to `shuttle.beginDrag()` / `shuttle.endDrag()`.
- Visual `[In, Out]` range indicator:
  - A thin range track (or `customDraw` on the timeline container aligned with
    the scrollbar track bounds) paints:
    - Subtle highlighted fill bar between `x(markInUs)` and `x(markOutUs)`.
    - Distinct vertical ticks/brackets at `markInUs` (green/cyan) and
      `markOutUs` (amber/orange).
- Clicking or dragging the scrubber seeks immediately; during drag, uses
  `keyframeOnly` preview seeks for long videos and performs one final precise
  seek on `endDrag()`.

### 9.3 Transport Row & Button States

Buttons in one horizontal row (matching initial plan):
- `|<` (Begin, `Home`)
- `<<` (Rewind shuttle, `J`)
- `<|` (Prev Frame, `[` / `Left`)
- `Play` / `Pause` (`Space` / `K`)
- `|>` (Next Frame, `]` / `Right`)
- `>>` (Fast Forward shuttle, `L`)
- `>|` (End, `End`)
- Separator
- `In` (Set Mark In, `i`)
- `Out` (Set Mark Out, `o`)
- `Loop` (Toggle In–Out Loop, `Shift+L`) — uses `applyButtonRestColors` to
  switch visually between muted neutral (OFF) and high-contrast accent
  background + border + caption `"Loop: ON"` / `"Loop"` (ON).
- Separator
- `Info` (`Ctrl+Alt+I`)
- `?` (Help, `?`)

Every button attaches a `Tooltip` describing its function and shortcut (e.g.,
`"Toggle loop between In and Out (Shift+L)"`). Elided labels (filename, status
message) attach `Tooltip.whenTruncated()`.

### 9.4 Modal Overlays (`uitree/overlays.d`)

All three overlays pause active playback when opened and block clicks to
controls behind them via a full-window dimmed backdrop (`handleInput = true`).

1. **Help Popup (`?` key or `?` button)**:
   - Centered card (~640x480, clamped to window size on resize).
   - Header `"Keyboard Shortcuts"` + `Close` button.
   - Body: `ScrollableArea` + vertical `Scrollbar` wrapping a multiline
     `TextLabel` listing every keyboard shortcut and mouse control.
   - Dismissed via `Esc`, `?`, `Close` button, or clicking dimmed backdrop.
2. **Video Info Popup (`Ctrl+Alt+I` or `Info` button)**:
   - Centered card (~640x460, clamped to window size).
   - Header `"Media Information"` + `Close` button.
   - Body: `ScrollableArea` + vertical `Scrollbar` wrapping a multiline
     `TextLabel` displaying container format, file path, duration, bitrate,
     keyframe count, and detailed sections for every video, audio, and subtitle
     stream (codec, profile, level, resolution, FPS, pixel format, color info,
     sample rate, channels, language).
   - Dismissed via `Esc`, `Ctrl+Alt+I`, `Close` button, or backdrop click.
3. **Export Output & Progress Popup (`Ctrl+Enter`)**:
   - Large centered card (~85% width x 80% height, resizable with window).
   - Header: target output filename + current step status (`"Step 1/4: ..."`).
   - Middle (`flexGrow = 1`): scrollable multiline log (`VirtList` of output
     lines for O(1) rendering of thousands of ffmpeg lines, paired with a
     vertical `Scrollbar`, auto-scrolling to bottom unless user scrolled up).
   - Bottom strip (below scrollable log):
     - Progress bar (`customDraw` filled bar `[0.0 .. 1.0]`).
     - Progress text line (e.g., `"42%  00:01:23.4 / 00:03:15.0  speed 4.2x"`
       or final `"Done: <outputPath>"` / `"Failed (exit code N)"`).
     - Action button: `"Cancel"` while running, switches to `"Close"` once
       finished/cancelled/errored.
   - Dismissed via `Esc` or `Close` button **only** after completion/cancel (or
     clicking `Cancel` while running).

---

## 10. Complete Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `Space` | Play / Pause |
| `J` | Shuttle backward (`-1x -> -2x -> -4x -> -8x -> -16x -> -32x`) |
| `K` | Stop / Pause shuttle (`0x`) |
| `L` | Shuttle forward (`+1x -> +2x -> +4x -> +8x -> +16x -> +32x`) |
| `K` + tap `J` / `L` | Step backward / forward 1 frame |
| `K` + hold `J` / `L` | Slow reverse (`-0.5x`) / slow forward (`+0.5x`) |
| `[` / `]` | Step backward / forward 1 frame |
| `Left` / `Right` | Step backward / forward 1 frame |
| `Shift+Left` / `Shift+Right` | Step backward / forward 1 second |
| `Home` / `End` | Jump to start (`0`) / end (`lastPositionUs`) |
| `i` / `o` | Set Mark In / Mark Out (auto-swaps if `in > out`) |
| `Shift+I` / `Shift+O` | Jump playhead to Mark In / Mark Out |
| `Shift+L` | Toggle Loop between In and Out |
| `Ctrl+Alt+I` | Toggle Video / Media Info popup |
| `?` (`Shift+/`) | Toggle Keyboard Shortcuts Help popup |
| `Enter` | Dump smart-cut `ffmpeg` commands to `stdout` |
| `Ctrl+Enter` | Dump commands to `stdout` AND run smart-cut export overlay |
| `Esc` | Close Help / Info popup (or Close finished Export popup) |
| `q` | Quit (dumps unexported changed In/Out commands on clean exit) |

Note: key `v` is intentionally left unused.

---

## 11. Risks, Edge Cases & Mitigations

- **Non-zero `start_time` / PTS offset**: Normalize all PTS relative to
  container/stream `start_time_us` inside `yvidtrim_ffmpeg.c`; add back when
  seeking.
- **Variable Frame Rate (VFR)**: Derive `frameDurationUs` from
  `avg_frame_rate` (fallback `r_frame_rate`, fallback `40_000` us); use actual
  decoded `AVFrame` PTS for display and smartcut marks rather than fixed
  frame-index math.
- **Video without audio**: When `primary_audio_index < 0`, `AudioMasterClock`
  falls back to `SystemClock` and smartcut omits audio mapping/re-encode flags.
- **Audio-only media**: When `primary_video_index < 0`, hide `VideoSurface`,
  show centered `"No video"` label, drive timecode via `AudioMasterClock` + UI
  refresh timer, and trim audio streams directly in smartcut.
- **No audio device (CI / headless)**: `yvidtrim_sdl3_audio_open` returns
  `NULL` -> automatic silent `SystemClock` fallback without failing startup.
- **Non-I420/NV12 pixel formats (10-bit, 4:2:2, 4:4:4)**: Lazy `SwsContext`
  conversion inside `yvidtrim_ffmpeg.c` to `I420` so `yguilib`'s `YuvPipeline`
  displays any FFmpeg-supported video.
- **Open-GOP B-frames at `K1`**: Body copy starts cleanly at `K1` with
  `-avoid_negative_ts make_zero`; document open-GOP caveat in warnings if
  detected.
- **Missing `ffmpeg` binary or codec encoder**: `ExportRunner` catches
  `ProcessException` / non-zero exit code, surfaces the full stderr message in
  the Export overlay, and cleans up the temp dir.
- **Clean shutdown on close / exception**: `MainController.onPop()` cancels any
  running `ExportRunner`, closes `PlayerSession` (joins producer, closes queue,
  frees FFmpeg + SDL3 audio), and triggers the exit-dump check in `app.d` after
  `app.run()`.

---

## 12. Proposed Multi-Phase Implementation Roadmap

Once this design is approved, work can be split into independent, verifiable
phase files under `plans/` (per the `planning` skill):

1. **Phase 1 — `yguilib` Extensions**:
   - `MediaClock.rate()` + `VideoSystem.rearmTimer` scaling + tests.
   - `Tooltip.onlyWhenTruncated` + `TextLabel` truncation flag + tests.
2. **Phase 2 — Private C Wrappers (`yvidtrim-clibs/`) & D Bindings**:
   - `yvidtrim_ffmpeg.[h|c]`, `yvidtrim_ffmpeg_test.c`, `clibs/ffmpeg.d`.
   - `yvidtrim_sdl3.[h|c]`, `yvidtrim_sdl3_test.c`, `clibs/sdl3.d`.
   - Wire into `yvidtrim-clibs/meson.build` and root `meson.build`.
3. **Phase 3 — Media Probe & Audio Master Clock**:
   - `media/probe.d` (`MediaInfo`, `KeyframeIndex`, info text formatter).
   - `media/audio_clock.d` (`AudioMasterClock : PlaybackClock`, silent
     fallback, unit tests).
4. **Phase 4 — Threaded Player & J-K-L Shuttle State Machine**:
   - `media/player.d` (`FfmpegFrameSource`, audio-only mode, `PlayerSession`).
   - `media/shuttle.d` (J-K-L ladder, K+J/L tap vs hold, In/Out auto-swap,
     loop logic, exit-dump dirty tracking, comprehensive unit tests).
5. **Phase 5 — Smart Cut Planner & Async Runner**:
   - `smartcut/planner.d` (output filename builder, GOP partitioner, codec
     matrix, shell command formatter, audio-only mode, unit tests).
   - `smartcut/runner.d` (background `pipeProcess` executor, `\r`/`\n`
     streaming log buffer, ffmpeg progress parser, cancellation, unit tests).
6. **Phase 6 — Main Resizable UI, Timeline & Shortcuts**:
   - `model.d`, `uitree/mainview.d`, `uitree/timeline.d`, `view.d`,
     `controller.d`, `app.d`.
   - Resizable flex layout, `"No video"` fallback, timeline `[In, Out]`
     highlight + markers, Loop visual toggle, Tooltip hint layer, full keyboard
     shortcut dispatch, exit-dump hook.
7. **Phase 7 — Modal Overlays, Docs & Full Verification**:
   - `uitree/overlays.d` (Help `?`, Video Info `Ctrl+Alt+I`, Export Log &
     Progress `Ctrl+Enter`).
   - Update `ARCHITECTURE.md` (< 250 lines) and `TODO.md`.
   - Full `run_verify.d --checks` pass and real-video manual verification.

---

## 13. Verification & Testing Strategy

### Automated Tests (`meson test`)
- **C wrapper tests**:
  - `yvidtrim_sdl3_test`: init/quit lifecycle, NULL-safe API guards, graceful
    behavior without audio hardware.
  - `yvidtrim_ffmpeg_test`: synthesizes a tiny multi-GOP test clip in a temp
    path via `libavformat`/`libavcodec` (or raw generated frames), verifies
    probe metadata, keyframe index extraction, precise seek, keyframe-only
    seek, video+audio stepping, audio-only probing, and clean release with zero
    leaks.
- **D unit tests (`yvidtrim_test`)**:
  - `media/probe.d`: keyframe lookup (`atOrAfter`, `atOrBefore`, tolerance),
    info formatting (video+audio, video-only, audio-only).
  - `media/audio_clock.d`: pause/resume/seek/rate transitions, silent fallback,
    monotonic clamping, audio-EOF handoff.
  - `media/shuttle.d`: full J-K-L ladder, `K+J`/`K+L` tap vs hold, `[`/`]`
    stepping, `i`/`o` auto-swap, `Shift+I`/`Shift+O` jumps, loop wrapping,
    `marksDifferFromInitial` / `exportedCurrentMarks` exit-dump rules.
  - `smartcut/planner.d`: default filename formatting & collision numbering,
    pure stream copy, intra-GOP re-encode, 2-part/3-part hybrid cuts, H.264 /
    H.265 / VP9 / AV1 / audio-only plans, shell quoting.
  - `smartcut/runner.d`: progress line parsing (`time=`, `out_time_us=`,
    weighted multi-step progress), cancellation and cleanup.
  - `view.d`, `controller.d`, `uitree/*`: headless tests via
    `makeHeadlessUiSystem()` verifying widget names, `"No video"` visibility,
    Loop button visual state, all shortcuts (including `v` unused), overlay
    open/close + playback pause, and exit-dump trigger.
- **Full verification command**:
  ```bash
  rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
  ```

### Manual Verification Checklist
1. Open H.264/MP4 (video+audio): verify A/V lip sync, window resize scaling,
   scrubber drag, `[In, Out]` highlight, `i`/`o` auto-swap, `Shift+I`/`Shift+O`,
   Loop toggle visual state and seamless looping.
2. Exercise J-K-L shuttle (`J`/`K`/`L`, `K+J`/`K+L` tap & hold, `[`/`]`,
   `Home`/`End`) and confirm audio mutes cleanly off `1x` and resumes in sync
   at `1x`.
3. Open Help (`?` key & button) and Video Info (`Ctrl+Alt+I` & button): verify
   playback pauses, multiline text scrolls, and `Esc` dismisses.
4. Hover toolbar buttons and truncated filename label to verify tooltip hints.
5. Test `Enter` (commands dumped to `stdout`), `Ctrl+Enter` (live scrollable
   ffmpeg log + bottom progress bar + frame-accurate smart-cut output with
   `<stem>-<hhmmss_sss>-<hhmmss_sss>.<ext>` name), and Cancel mid-export.
6. Change In/Out marks without pressing `Enter` or `Ctrl+Enter`, quit with `q`,
   and verify commands + note print to `stdout`.
7. Test a video-only file (no audio) and an audio-only file (centered
   `"No video"` label, audio playback, trimming).
