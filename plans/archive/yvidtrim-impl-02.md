# Phase 2: Private C Wrappers (`yvidtrim-clibs/`) & D Bindings

Implement the private C wrappers for FFmpeg 6.x (`yvidtrim_ffmpeg`) and SDL3
audio (`yvidtrim_sdl3`), their standalone C tests, matching D bindings, and
Meson build wiring.

Read `.agents/skills/wrap-c-lib/SKILL.md` and `codestyle.md` before writing
code. Follow all rules strictly:
- Max 80 cols per line, 2-space indent, LF line endings, `{` on same line.
- C wrappers: `#pragma once`, `extern "C"`, opaque structs, `yvidtrim_<lib>_`
  prefix, `gnu_symbol_visibility : 'hidden'`, explicit NULL contract documented
  on EVERY header function accepting or returning pointers.
- No FFmpeg or SDL headers included in `.h` files or D code!
- Zero compiler warnings (`warning_level=3`). Use FFmpeg 6.x `AVChannelLayout`
  API (`ch_layout.nb_channels`, `swr_alloc_set_opts2`,
  `av_channel_layout_describe`).
- Do NOT run `git commit` in this subagent.

## Tasks

### 1. FFmpeg C Wrapper (`yvidtrim-clibs/yvidtrim_ffmpeg.[h|c]`)
- **`yvidtrim-clibs/yvidtrim_ffmpeg.h`**:
  - Include only `<stddef.h>` and `<stdint.h>`.
  - Probe API:
    - `typedef struct yvidtrim_ffmpeg_Probe yvidtrim_ffmpeg_Probe;`
    - `yvidtrim_ffmpeg_StreamKind` (OTHER=0, VIDEO=1, AUDIO=2, SUBTITLE=3)
    - `yvidtrim_ffmpeg_ColorSpace` (UNKNOWN=0, BT601=1, BT709=2, BT2020=3)
    - `yvidtrim_ffmpeg_ColorRange` (UNKNOWN=0, LIMITED=1, FULL=2)
    - `yvidtrim_ffmpeg_StreamInfo`, `yvidtrim_ffmpeg_ContainerInfo` (matching
      `documentation/yvidtrim-detailed-plan.md` Section 5.1).
    - `yvidtrim_ffmpeg_probe_open(path, err_buf, err_cap)`
    - `yvidtrim_ffmpeg_probe_container(probe, out)`
    - `yvidtrim_ffmpeg_probe_stream(probe, idx, out)`
    - `yvidtrim_ffmpeg_probe_keyframes(probe, vid_idx, pts_out, count_out)`
    - `yvidtrim_ffmpeg_free_i64_array(arr)`
    - `yvidtrim_ffmpeg_probe_close(probe)`
  - Player API:
    - `typedef struct yvidtrim_ffmpeg_Player yvidtrim_ffmpeg_Player;`
    - `typedef struct yvidtrim_ffmpeg_FrameHandle yvidtrim_ffmpeg_FrameHandle;`
    - `yvidtrim_ffmpeg_StepKind` (AGAIN=0, VIDEO=1, AUDIO=2, EOF=3, ERROR=4)
    - `yvidtrim_ffmpeg_PixFmt` (RGBA8=0, I420=1, NV12=2)
    - `yvidtrim_ffmpeg_StepResult`: `kind`, `pts_us`, video fields (`width`,
      `height`, `pix_fmt`, `color_space`, `color_range`, `planes[3]`,
      `pitches[3]`, `frame_handle`), audio fields (`samples_ptr`, `byte_count`,
      `frame_count`), and `err_msg[256]`.
    - `yvidtrim_ffmpeg_player_open(path, video_idx, audio_idx, err_buf, cap)`
    - `yvidtrim_ffmpeg_player_seek(player, target_us, keyframe_only)`
    - `yvidtrim_ffmpeg_player_step(player, budget_ms, out)`
    - `yvidtrim_ffmpeg_player_set_audio_enabled(player, enabled)`
    - `yvidtrim_ffmpeg_frame_release(void *handle)`
    - `yvidtrim_ffmpeg_player_close(player)`
- **`yvidtrim-clibs/yvidtrim_ffmpeg.c`**:
  - Normalize all PTS relative to `start_time_us` (`>= 0`); add `start_time_us`
    back on `av_seek_frame(..., AVSEEK_FLAG_BACKWARD)`.
  - `probe_keyframes`: fast demux-only packet scan (`av_read_frame`), collect
    normalized PTS in us for `AV_PKT_FLAG_KEY`, sort and deduplicate ascending.
  - `player_open`: supports `video_idx < 0` (audio-only) or `audio_idx < 0`
    (video-only), fails if both `< 0`. Multi-threaded video decode
    (`thread_count = 0`). Configures `SwrContext` for packed `AV_SAMPLE_FMT_FLT`
    at source `sample_rate` and `channels`.
  - `player_seek`: flushes codec buffers, resets EOF/draining, toggles
    `skip_frame` (`AVDISCARD_NONKEY` when `keyframe_only != 0`,
    `AVDISCARD_DEFAULT` otherwise), sets `drop_before_us = keyframe_only ?
    INT64_MIN : target_us`.
  - `player_step`: obeys `budget_ms` wall-time cap. Video path: zero-copy
    `av_frame_clone` for `YUV420P`/`YUVJ420P` (forcing `FULL` range for
    `YUVJ420P`), `NV12`, `RGBA`; lazy `SwsContext` fallback to owned `I420`
    `AVFrame` for other formats. During precise seek, retains the latest frame
    at/before `drop_before_us` if target falls between frames. Audio path:
    skips audio packets immediately when `!audio_enabled`.
  - `frame_release`: thread-safe `av_frame_free` + `free(handle)`.

### 2. FFmpeg Standalone C Test (`yvidtrim-clibs/yvidtrim_ffmpeg_test.c`)
- Synthesize tiny self-contained temporary clips in `/tmp` via `libavformat`/
  `libavcodec` (a multi-GOP video+audio clip and an audio-only clip, unlinked on
  exit).
- Test NULL guards, invalid path error messages, container/stream probe fields,
  keyframe index ascending/dedup, precise seek, keyframe-only seek, audio
  enable/mute, video+audio stepping, audio-only stepping, and `frame_release`.

### 3. SDL3 Audio C Wrapper (`yvidtrim-clibs/yvidtrim_sdl3.[h|c|_test.c]`)
- Replace stub in `yvidtrim_sdl3.h` and `yvidtrim_sdl3.c`:
  - `yvidtrim_sdl3_AudioStream` (opaque).
  - `yvidtrim_sdl3_audio_init(void)` (`SDL_InitSubSystem(SDL_INIT_AUDIO)`),
    `yvidtrim_sdl3_audio_quit(void)` (`SDL_QuitSubSystem(SDL_INIT_AUDIO)`).
  - `yvidtrim_sdl3_audio_open(sample_rate, channels)` (default playback device
    in `SDL_AUDIO_F32`; returns `NULL` gracefully when no audio device exists).
  - `yvidtrim_sdl3_audio_close`, `yvidtrim_sdl3_audio_put`,
    `yvidtrim_sdl3_audio_clear`, `yvidtrim_sdl3_audio_pause`,
    `yvidtrim_sdl3_audio_resume`, `yvidtrim_sdl3_audio_queued_bytes`.
- Update `yvidtrim_sdl3_test.c` to test init/quit idempotence, all NULL guards,
  invalid params, and graceful no-device open/close behavior.

### 4. D Bindings & Meson Build Wiring
- **`source/yvidtrim/clibs/ffmpeg.d`** & **`source/yvidtrim/clibs/sdl3.d`**:
  - Hand-written `extern(C)` bindings matching both headers verbatim.
- **`yvidtrim-clibs/meson.build`**:
  - Add `sdl3` dep to `yvidtrim_sdl3_*`.
  - Add `libavformat`, `libavcodec`, `libavutil`, `libswresample`, `libswscale`
    deps, `yvidtrim_ffmpeg_lib`, `yvidtrim_ffmpeg_test`,
    `test('yvidtrim_ffmpeg')`, and `yvidtrim_ffmpeg_dep`.
- **Root `meson.build`**:
  - Add `'source/yvidtrim/clibs/ffmpeg.d'` to `yvidtrim_lib_src`.
  - Add `yvidtrim_ffmpeg_dep` to `dependencies` of BOTH `yvidtrim` and
    `yvidtrim_test_exe`.

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --reconfigure --checks
```
