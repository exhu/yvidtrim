# Phase 02 of `vaapi-support`: CLI, session plumbing, logging, docs

Overview: `plans/vaapi-support.md`. Read `AGENTS.md` and `codestyle.md`
first. No commits. Do not touch the `meson.build` version line (user's
uncommitted change).

Prerequisite (done in phase 01): the C wrapper
`yvidtrim-clibs/yvidtrim_ffmpeg.{h,c}` and D binding
`source/yvidtrim/clibs/ffmpeg.d` now provide an `int flags` argument on
`yvidtrim_ffmpeg_player_open` (`YVIDTRIM_FFMPEG_OPEN_SW_DECODE = 1`) and
`yvidtrim_ffmpeg_player_hw_status(p, detail, cap)` returning
`yvidtrim_ffmpeg_HwStatus` (PENDING, VAAPI, SW_FORCED, SW_NO_VIDEO,
SW_CODEC, SW_DEVICE, SW_FORMAT, SW_TRANSFER). Read those files for exact
names. `openFfmpegPlayer` in `player.d` currently passes `0`.

Goal: `--sw-decode` CLI switch forces software decoding; otherwise VAAPI is
auto-used. The app writes an `info` log line saying which method is used
and why.

1. **`source/yvidtrim/cli.d`:**
   - Add `bool swDecode` to `CliOptions` (`:23`).
   - Add `"sw-decode", "Force software video decoding (disable VAAPI)",
     &opts.swDecode` to the getopt call (`:55-104`).
   - Extend the help-text unittest (`:157-266`) to check for `--sw-decode`.
   - Add a parse test: `--sw-decode` sets the field, and it defaults to
     false.
2. **`source/yvidtrim/media/player.d`:**
   - Add a `bool swDecode` field and a `withSwDecode(bool)` fluent setter
     to `PlayerSessionParams` (`:188-234`), following the existing `withX`
     pattern.
   - Pass it to `openFfmpegPlayer`, which maps it to the
     `SW_DECODE` flag.
   - Add a pure helper `string describeHwStatus(HwStatus, const(char)[]
     detail)` that produces the info lines:
     - `video decode: VAAPI (h264 via /dev/dri/renderD128)`
     - `video decode: software (forced by --sw-decode)`
     - `video decode: software (codec 'mpeg4' has no VAAPI support)`
     - `video decode: software (VAAPI device init failed: <err>)`
     - `video decode: software (VAAPI rejected hevc Main 10 1920x1080)`
     - `video decode: software (VAAPI frame download failed: <err>)`
     - `video decode: software (no video stream)`
   - Logging in `FfmpegFrameSource`:
     - Right after open, log final open-time states (FORCED, CODEC, DEVICE,
       NO_VIDEO) with `info`.
     - Keep the last logged status. After each video step, query
       `hw_status` and `info`-log when it is not PENDING and differs from
       the last logged value. This logs VAAPI or SW_FORMAT once at the
       first frame, and again if FFmpeg falls back later.
   - Add a unittest for `describeHwStatus` covering every enum value.
3. **`source/yvidtrim/app.d:62-64`:** add `.withSwDecode(opts.swDecode)`.
4. **Docs:**
   - README options list (`:24-29`): add `--sw-decode`, and mention that
     the info log shows which decode path is used.
   - ARCHITECTURE.md is at 249 of 250 lines, so make a net-zero edit. Amend
     the `yvidtrim-clibs/` line (`:71`) to read "FFmpeg decode (VAAPI w/
     sw fallback)".
   - Add a short note in `documentation/video_playback_architecture.md`
     under "Extension Points" (`:317`): the download path is implemented,
     and zero-copy is still future work.
5. **TODO.md:** remove line 1.
6. **Verify:**
   - Run `run_verify.d --checks`.
   - Smoke test with `SDL_LOGGING=app=info` and
     `run_verify.d --run yvidtrim -- <h264 clip>`. The log should say
     `video decode: VAAPI (...)`.
   - With `--sw-decode`, the log should say
     `software (forced by --sw-decode)`.
   - With an MPEG-4 Part 2 or VP8 clip, the log should give a codec or
     format reason.
   - Playback, seek and keyframe-only scrubbing should work in both modes.
   - CPU use in `top` should drop with VAAPI.
   - If the run requires a display, ask the user to do the visual check.

## Notes
- Keyframe-only seek (`skip_frame = AVDISCARD_NONKEY`) with VAAPI should
  be exercised in the smoke test if possible.
- Logging from the producer thread goes through std.logger to SDL_Log
  (thread-safe); no GUI calls.
- For the smoke test, a clip can be generated into the scratch dir with
  `ffmpeg -f lavfi -i testsrc2=size=1280x720:rate=30 -t 5 -c:v libx264`
  (and `-c:v mpeg4` for a codec-fallback clip). The app is a GUI; if it
  cannot run headless, report what was verified and leave the visual check
  to the user.

## Done when
- `run_verify.d --checks` passes; smoke-test log lines reported.
- Report: what changed, log lines observed, any deviation.
