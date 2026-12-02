# Phase 01 of `vaapi-support`: C wrapper + D binding

Overview: `plans/vaapi-support.md`. Read `AGENTS.md`, `codestyle.md`, and the
`wrap-c-lib` skill (`.agents/skills/wrap-c-lib/SKILL.md`) first.

Goal: add VAAPI hardware decoding with automatic software fallback and a
queryable status + reason to the FFmpeg C wrapper, with the D binding
updated so the whole build stays green. Do NOT touch `meson.build` version
(the user has an uncommitted change there). No commits.

Background: decoded VAAPI frames are downloaded to system memory
(`av_hwframe_transfer_data`, normally NV12) so the existing NV12 GL upload
path is reused; yguilib does not change. Only FFmpeg headers are needed
(`libavutil/hwcontext.h`); no libva dependency.

Files: `yvidtrim-clibs/yvidtrim_ffmpeg.{h,c}`, `yvidtrim_ffmpeg_test.c`,
`source/yvidtrim/clibs/ffmpeg.d`, `source/yvidtrim/media/player.d`
(caller only). Use the `wrap-c-lib` skill rules: prefixes, NULL docs,
third-party headers only in the `.c` file.

1. **API (.h).**
   - Add the flags enum `YVIDTRIM_FFMPEG_OPEN_SW_DECODE = 1`.
   - Add an `int flags` parameter to `yvidtrim_ffmpeg_player_open` (after
     `audio_idx`).
   - Add a status query that also reports the reason:
     ```c
     typedef enum {
       YVIDTRIM_FFMPEG_HW_PENDING = 0,     /* device ok, no frame yet  */
       YVIDTRIM_FFMPEG_HW_VAAPI = 1,       /* frames decoded on GPU    */
       YVIDTRIM_FFMPEG_HW_SW_FORCED = 2,   /* SW_DECODE flag           */
       YVIDTRIM_FFMPEG_HW_SW_NO_VIDEO = 3, /* audio-only open          */
       YVIDTRIM_FFMPEG_HW_SW_CODEC = 4,    /* codec has no VAAPI cfg   */
       YVIDTRIM_FFMPEG_HW_SW_DEVICE = 5,   /* av_hwdevice_ctx_create   */
       YVIDTRIM_FFMPEG_HW_SW_FORMAT = 6,   /* get_format: profile/size
                                              not offered by driver    */
       YVIDTRIM_FFMPEG_HW_SW_TRANSFER = 7  /* hw->sys download failed  */
     } yvidtrim_ffmpeg_HwStatus;
     yvidtrim_ffmpeg_HwStatus yvidtrim_ffmpeg_player_hw_status(
       const yvidtrim_ffmpeg_Player *p, char *detail, size_t detail_cap);
     ```
   - `detail` may be NULL. When given, it receives the codec name, the
     profile and coded size, the `av_err2str` text of the error, or the
     device node.
   - A NULL player returns SW_NO_VIDEO.
2. **Player struct (.c:35-61).**
   - Add `AVBufferRef *hw_device_ctx`, `enum AVPixelFormat hw_pix_fmt`,
     `AVFrame *hw_sw_frame`, `yvidtrim_ffmpeg_HwStatus hw_status` and
     `char hw_detail[128]`.
   - Free the new resources in `player_close`.
3. **Hardware setup.** Add a new static helper `try_init_vaapi(p, dec, ctx)`,
   called for video only. Pass the player or flags through
   `init_player_codecs` to `open_decoder`. Keep each function under 50
   lines.
   - If the `SW_DECODE` flag is set, set SW_FORCED and return.
   - Scan `avcodec_get_hw_config(dec, i)` for
     `AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX` with VAAPI. If none matches,
     set SW_CODEC with the codec name as detail.
   - Call `av_hwdevice_ctx_create(&dev, VAAPI, NULL, NULL, 0)`. If it fails,
     set SW_DEVICE with the error text as detail.
   - On success:
     - Set `ctx->hw_device_ctx = av_buffer_ref(dev)`, `ctx->opaque = p`,
       `ctx->get_format = vaapi_get_format`, and status PENDING.
     - Skip `thread_count = 0`. Frame threading with hwaccel only adds
       surfaces and latency.
   - `vaapi_get_format`:
     - Return `p->hw_pix_fmt` if it is offered, and set status VAAPI.
     - Otherwise return the first non-hwaccel format, which is FFmpeg's
       software fallback. Set SW_FORMAT with the codec, profile name and
       coded WxH as detail.
   - FFmpeg calls `get_format` lazily, so the final decision is only known
     after the first video frame. It can change again if the stream
     renegotiates.
4. **Download.** At the top of `handle_decoded_video` (`.c:860`), when
   `frame->format == p->hw_pix_fmt`:
   - Call `av_frame_unref(hw_sw_frame)`, then
     `av_hwframe_transfer_data(hw_sw_frame, frame, 0)`, then
     `av_frame_copy_props(hw_sw_frame, frame)`.
   - Continue with `hw_sw_frame`. Do the download before the `held_*`
     clones, so that no hardware surfaces are held and the pool cannot run
     out with the 6-frame queue.
   - NV12 goes through the existing clone path. P010 (10-bit) goes to the
     existing `convert_to_i420` sws branch, with no new code.
   - On a transfer failure, set SW_TRANSFER and return a STEP_ERROR.
5. **D binding `clibs/ffmpeg.d`.**
   - Update the `player_open` signature.
   - Add the flag constant, the `HwStatus` enum and the `hw_status`
     declaration.
   - Update the null-arg unittest (`:183`).
   - `StepResult` is unchanged, so the size asserts stay as they are.
6. **`player.d` `openFfmpegPlayer` (`:523`).** Temporarily pass `0`
   (auto). Phase 02 wires the real flag and the logging.
7. **C test (`yvidtrim_ffmpeg_test.c`).**
   - The existing `step_to_eof` asserts I420 (`:316`), so open with
     `SW_DECODE` there and assert SW_FORCED.
   - Add `test_hw_auto_decodes`:
     - Open with flags 0 and step to EOF.
     - Accept I420 or NV12 with valid planes, so the test passes with or
       without a GPU.
     - After the first frame, assert that the status is not PENDING, and
       print it with its detail.
   - Check that an audio-only open reports SW_NO_VIDEO.
   - Check that `hw_status(NULL, ...)` is safe.
8. **Verify:** `rdmd .agents/skills/build-and-test/scripts/run_verify.d
   --checks`.

## Done when
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
  passes (static checks, build, all meson tests).
- Report: what changed, the hw status the new C test printed on this
  machine, and any deviation from this file.
