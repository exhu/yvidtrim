#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Opaque handle to a probed media container. */
typedef struct yvidtrim_ffmpeg_Probe yvidtrim_ffmpeg_Probe;

/** Opaque handle to an active media demuxer + decoder session. */
typedef struct yvidtrim_ffmpeg_Player yvidtrim_ffmpeg_Player;

/** Opaque handle owning a decoded video frame buffer. */
typedef struct yvidtrim_ffmpeg_FrameHandle yvidtrim_ffmpeg_FrameHandle;

typedef enum yvidtrim_ffmpeg_StreamKind {
  YVIDTRIM_FFMPEG_STREAM_OTHER = 0,
  YVIDTRIM_FFMPEG_STREAM_VIDEO = 1,
  YVIDTRIM_FFMPEG_STREAM_AUDIO = 2,
  YVIDTRIM_FFMPEG_STREAM_SUBTITLE = 3,
} yvidtrim_ffmpeg_StreamKind;

typedef enum yvidtrim_ffmpeg_ColorSpace {
  YVIDTRIM_FFMPEG_COLOR_SPACE_UNKNOWN = 0,
  YVIDTRIM_FFMPEG_COLOR_SPACE_BT601 = 1,
  YVIDTRIM_FFMPEG_COLOR_SPACE_BT709 = 2,
  YVIDTRIM_FFMPEG_COLOR_SPACE_BT2020 = 3,
} yvidtrim_ffmpeg_ColorSpace;

typedef enum yvidtrim_ffmpeg_ColorRange {
  YVIDTRIM_FFMPEG_COLOR_RANGE_UNKNOWN = 0,
  YVIDTRIM_FFMPEG_COLOR_RANGE_LIMITED = 1,
  YVIDTRIM_FFMPEG_COLOR_RANGE_FULL = 2,
} yvidtrim_ffmpeg_ColorRange;

typedef struct yvidtrim_ffmpeg_StreamInfo {
  int stream_index;
  yvidtrim_ffmpeg_StreamKind kind;
  char codec_name[64];
  char profile_name[64];
  int level;
  int64_t bit_rate;
  /* Video fields (0 when non-video). */
  int width;
  int height;
  int fps_num;
  int fps_den;
  int avg_fps_num;
  int avg_fps_den;
  char pix_fmt_name[64];
  yvidtrim_ffmpeg_ColorSpace color_space;
  yvidtrim_ffmpeg_ColorRange color_range;
  char color_primaries[32];
  char color_trc[32];
  char color_matrix[32];
  /* Audio fields (0 when non-audio). */
  int sample_rate;
  int channels;
  char channel_layout[64];
  char sample_fmt_name[32];
  /* Metadata. */
  char language[16];
  int is_default;
  /* Display geometry of video streams (0 when non-video). */
  /* Clockwise degrees to turn a decoded frame upright: 0, 90, 180, 270. */
  int rotation;
  /* Sample (pixel) aspect ratio; 1/1 when unknown. */
  int sar_num;
  int sar_den;
} yvidtrim_ffmpeg_StreamInfo;

/**
 * Video keyframe found by yvidtrim_ffmpeg_probe_keyframes. Leading pictures
 * follow the keyframe in decode order but precede it in presentation order
 * (open GOP); they are counted up to the next keyframe.
 */
typedef struct yvidtrim_ffmpeg_Keyframe {
  /** Normalized PTS in microseconds. */
  int64_t pts_us;
  /** Index of the keyframe among the stream's packets, in decode order. */
  int64_t packet_index;
  /** Number of leading pictures. */
  int64_t leading_count;
  /** Earliest leading picture PTS in microseconds; pts_us when none. */
  int64_t leading_start_us;
} yvidtrim_ffmpeg_Keyframe;

typedef struct yvidtrim_ffmpeg_ContainerInfo {
  char format_name[128];
  int64_t duration_us;
  int64_t start_time_us;
  int64_t bit_rate;
  int stream_count;
  int primary_video_index;
  int primary_audio_index;
} yvidtrim_ffmpeg_ContainerInfo;

typedef enum yvidtrim_ffmpeg_StepKind {
  YVIDTRIM_FFMPEG_STEP_AGAIN = 0,
  YVIDTRIM_FFMPEG_STEP_VIDEO = 1,
  YVIDTRIM_FFMPEG_STEP_AUDIO = 2,
  YVIDTRIM_FFMPEG_STEP_EOF = 3,
  YVIDTRIM_FFMPEG_STEP_ERROR = 4,
} yvidtrim_ffmpeg_StepKind;

typedef enum yvidtrim_ffmpeg_PixFmt {
  YVIDTRIM_FFMPEG_PIX_RGBA8 = 0,
  YVIDTRIM_FFMPEG_PIX_I420 = 1,
  YVIDTRIM_FFMPEG_PIX_NV12 = 2,
} yvidtrim_ffmpeg_PixFmt;

/** Flags for yvidtrim_ffmpeg_player_open (bitwise OR). */
typedef enum yvidtrim_ffmpeg_OpenFlags {
  /** Force software video decoding (skip VAAPI). */
  YVIDTRIM_FFMPEG_OPEN_SW_DECODE = 1,
} yvidtrim_ffmpeg_OpenFlags;

/** Video decode backend status and the reason for software fallback. */
typedef enum yvidtrim_ffmpeg_HwStatus {
  YVIDTRIM_FFMPEG_HW_PENDING = 0,     /* device ok, no frame yet  */
  YVIDTRIM_FFMPEG_HW_VAAPI = 1,       /* frames decoded on GPU    */
  YVIDTRIM_FFMPEG_HW_SW_FORCED = 2,   /* SW_DECODE flag           */
  YVIDTRIM_FFMPEG_HW_SW_NO_VIDEO = 3, /* audio-only open          */
  YVIDTRIM_FFMPEG_HW_SW_CODEC = 4,    /* codec has no VAAPI cfg   */
  YVIDTRIM_FFMPEG_HW_SW_DEVICE = 5,   /* av_hwdevice_ctx_create   */
  /* get_format: profile/size not offered by driver */
  YVIDTRIM_FFMPEG_HW_SW_FORMAT = 6,
  YVIDTRIM_FFMPEG_HW_SW_TRANSFER = 7  /* hw->sys download failed  */
} yvidtrim_ffmpeg_HwStatus;

typedef struct yvidtrim_ffmpeg_StepResult {
  yvidtrim_ffmpeg_StepKind kind;
  int64_t pts_us;
  int width;
  int height;
  yvidtrim_ffmpeg_PixFmt pix_fmt;
  yvidtrim_ffmpeg_ColorSpace color_space;
  yvidtrim_ffmpeg_ColorRange color_range;
  const uint8_t *planes[3];
  int pitches[3];
  yvidtrim_ffmpeg_FrameHandle *frame_handle;
  const float *samples_ptr;
  int byte_count;
  int frame_count;
  char err_msg[256];
} yvidtrim_ffmpeg_StepResult;

/**
 * Opens a media file and probes its container and stream metadata.
 *
 * @param path UTF-8 file path (must not be NULL; NULL returns NULL).
 * @param err_buf Optional buffer for error diagnostics (may be NULL).
 * @param err_cap Capacity of err_buf in bytes (ignored if err_buf is NULL).
 * @return Probe handle on success (free with yvidtrim_ffmpeg_probe_close),
 *   or NULL on failure.
 */
yvidtrim_ffmpeg_Probe *yvidtrim_ffmpeg_probe_open(
  const char *path,
  char *err_buf,
  size_t err_cap
);

/**
 * Fills container-level metadata from an open probe handle.
 *
 * @param probe Probe handle (NULL returns -1).
 * @param out Destination struct (NULL returns -1).
 * @return 0 on success, or -1 on invalid arguments.
 */
int yvidtrim_ffmpeg_probe_container(
  const yvidtrim_ffmpeg_Probe *probe,
  yvidtrim_ffmpeg_ContainerInfo *out
);

/**
 * Fills stream-level metadata for stream index idx.
 *
 * @param probe Probe handle (NULL returns -1).
 * @param idx Zero-based stream index.
 * @param out Destination struct (NULL returns -1).
 * @return 0 on success, or -1 on invalid arguments or out-of-range idx.
 */
int yvidtrim_ffmpeg_probe_stream(
  const yvidtrim_ffmpeg_Probe *probe,
  int idx,
  yvidtrim_ffmpeg_StreamInfo *out
);

/**
 * Scans packets of video stream vid_idx (demux-only, no decode) and collects
 * keyframes sorted by PTS, deduplicated, in normalized microseconds (>= 0).
 *
 * @param probe Probe handle (NULL returns -1).
 * @param vid_idx Video stream index.
 * @param keys_out Output pointer receiving allocated array (NULL returns -1;
 *   set to NULL if count is 0; free with yvidtrim_ffmpeg_free_keyframes).
 * @param count_out Output pointer receiving element count (NULL returns -1).
 * @param packet_count_out Output pointer receiving the number of packets of
 *   the video stream (NULL returns -1).
 * @return 0 on success, or -1 on invalid arguments or I/O error.
 */
int yvidtrim_ffmpeg_probe_keyframes(
  yvidtrim_ffmpeg_Probe *probe,
  int vid_idx,
  yvidtrim_ffmpeg_Keyframe **keys_out,
  size_t *count_out,
  int64_t *packet_count_out
);

/**
 * Frees an array allocated by yvidtrim_ffmpeg_probe_keyframes.
 *
 * @param keys Array pointer to free (NULL is ignored).
 */
void yvidtrim_ffmpeg_free_keyframes(yvidtrim_ffmpeg_Keyframe *keys);

/**
 * Closes a probe handle and releases its resources.
 *
 * @param probe Probe handle to close (NULL is ignored).
 */
void yvidtrim_ffmpeg_probe_close(yvidtrim_ffmpeg_Probe *probe);

/**
 * Opens a media file for video and/or audio decoding. At least one of
 * video_idx or audio_idx must be >= 0 (pass -1 to disable a stream).
 *
 * @param path UTF-8 file path (must not be NULL; NULL returns NULL).
 * @param video_idx Video stream index, or -1 for audio-only.
 * @param audio_idx Audio stream index, or -1 for video-only.
 * @param flags Bitwise OR of yvidtrim_ffmpeg_OpenFlags; 0 tries VAAPI video
 *   decoding and falls back to software automatically.
 * @param err_buf Optional buffer for error diagnostics (may be NULL).
 * @param err_cap Capacity of err_buf in bytes (ignored if err_buf is NULL).
 * @return Player handle on success (free with yvidtrim_ffmpeg_player_close),
 *   or NULL on failure.
 */
yvidtrim_ffmpeg_Player *yvidtrim_ffmpeg_player_open(
  const char *path,
  int video_idx,
  int audio_idx,
  int flags,
  char *err_buf,
  size_t err_cap
);

/**
 * Reports the video decode backend and the reason for software fallback.
 * The decoder negotiates its pixel format lazily, so the result is PENDING
 * until the first video frame and may change if the stream renegotiates.
 *
 * @param player Player handle (NULL returns YVIDTRIM_FFMPEG_HW_SW_NO_VIDEO).
 * @param detail Optional buffer receiving a NUL-terminated detail string
 *   (codec name, profile and coded size, error text, or device node); may
 *   be NULL.
 * @param detail_cap Capacity of detail in bytes (ignored if detail is NULL).
 * @return Current hardware decode status.
 */
yvidtrim_ffmpeg_HwStatus yvidtrim_ffmpeg_player_hw_status(
  const yvidtrim_ffmpeg_Player *player,
  char *detail,
  size_t detail_cap
);

/**
 * Seeks the player to target_us (normalized >= 0), flushing decoder buffers.
 * When keyframe_only is non-zero, skips non-keyframes and disables pre-target
 * frame dropping; otherwise performs a precise seek retaining the latest frame
 * at or before target_us.
 *
 * @param player Player handle (NULL returns -1).
 * @param target_us Normalized target timestamp in microseconds.
 * @param keyframe_only Non-zero for keyframe-only decode mode, 0 for precise.
 * @return 0 on success, or -1 on error.
 */
int yvidtrim_ffmpeg_player_seek(
  yvidtrim_ffmpeg_Player *player,
  int64_t target_us,
  int keyframe_only
);

/**
 * Advances decoding up to budget_ms milliseconds until one video frame, one
 * audio chunk, EOF, budget expiry (AGAIN), or error occurs.
 * For STEP_VIDEO, the caller owns out->frame_handle and must free it with
 * yvidtrim_ffmpeg_frame_release. For STEP_AUDIO, out->samples_ptr is valid
 * until the next call on player.
 *
 * @param player Player handle (NULL returns -1).
 * @param budget_ms Wall-time budget in ms (<= 0 runs without time cap).
 * @param out Destination result struct (NULL returns -1).
 * @return 0 on success (VIDEO, AUDIO, AGAIN, EOF), or -1 on invalid arguments
 *   or error (sets out->kind to ERROR when out is non-NULL).
 */
int yvidtrim_ffmpeg_player_step(
  yvidtrim_ffmpeg_Player *player,
  int budget_ms,
  yvidtrim_ffmpeg_StepResult *out
);

/**
 * Enables or disables audio packet decoding (disabled skips audio packets).
 *
 * @param player Player handle (NULL is ignored).
 * @param enabled Non-zero to decode audio, 0 to skip audio packets.
 */
void yvidtrim_ffmpeg_player_set_audio_enabled(
  yvidtrim_ffmpeg_Player *player,
  int enabled
);

/**
 * Reports and resets the count of audio packets skipped because the audio
 * decoder rejected them as invalid data (for example a partial AC3 frame
 * after a seek in an AVI file). Such packets do not end decoding.
 *
 * @param player Player handle (NULL returns 0).
 * @param last_err Destination for the NUL-terminated reason of the last
 *   skip (NULL allowed; untouched when the count is 0).
 * @param last_err_cap Capacity of last_err in bytes.
 * @return Number of packets skipped since the previous call (>= 0).
 */
int yvidtrim_ffmpeg_player_take_audio_skips(
  yvidtrim_ffmpeg_Player *player,
  char *last_err,
  size_t last_err_cap
);

/**
 * Releases a video frame handle returned in yvidtrim_ffmpeg_StepResult.
 * Thread-safe; compatible with VideoFrame.release.
 *
 * @param handle Frame handle pointer (NULL is ignored).
 */
void yvidtrim_ffmpeg_frame_release(void *handle);

/**
 * Closes a player handle and frees all associated resources.
 *
 * @param player Player handle to close (NULL is ignored).
 */
void yvidtrim_ffmpeg_player_close(yvidtrim_ffmpeg_Player *player);

#ifdef __cplusplus
}
#endif
