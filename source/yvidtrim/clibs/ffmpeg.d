/// Bindings to yvidtrim_ffmpeg C library.
module yvidtrim.clibs.ffmpeg;

struct yvidtrim_ffmpeg_Probe;
struct yvidtrim_ffmpeg_Player;
struct yvidtrim_ffmpeg_FrameHandle;

enum yvidtrim_ffmpeg_StreamKind : int {
  other = 0,
  video = 1,
  audio = 2,
  subtitle = 3,
}

enum yvidtrim_ffmpeg_ColorSpace : int {
  unknown = 0,
  bt601 = 1,
  bt709 = 2,
  bt2020 = 3,
}

enum yvidtrim_ffmpeg_ColorRange : int {
  unknown = 0,
  limited = 1,
  full = 2,
}

extern(C) struct yvidtrim_ffmpeg_StreamInfo {
  int stream_index;
  yvidtrim_ffmpeg_StreamKind kind;
  char[64] codec_name;
  char[64] profile_name;
  int level;
  long bit_rate;
  int width;
  int height;
  int fps_num;
  int fps_den;
  int avg_fps_num;
  int avg_fps_den;
  char[64] pix_fmt_name;
  yvidtrim_ffmpeg_ColorSpace color_space;
  yvidtrim_ffmpeg_ColorRange color_range;
  char[32] color_primaries;
  char[32] color_trc;
  char[32] color_matrix;
  int sample_rate;
  int channels;
  char[64] channel_layout;
  char[32] sample_fmt_name;
  char[16] language;
  int is_default;
  int rotation;
  int sar_num;
  int sar_den;
}

/// Video keyframe with its decode-order position and leading pictures.
extern(C) struct yvidtrim_ffmpeg_Keyframe {
  long pts_us;
  long packet_index;
  long leading_count;
  long leading_start_us;
}

extern(C) struct yvidtrim_ffmpeg_ContainerInfo {
  char[128] format_name;
  long duration_us;
  long start_time_us;
  long bit_rate;
  int stream_count;
  int primary_video_index;
  int primary_audio_index;
}

enum yvidtrim_ffmpeg_StepKind : int {
  again = 0,
  video = 1,
  audio = 2,
  eof = 3,
  error = 4,
}

enum yvidtrim_ffmpeg_PixFmt : int {
  rgba8 = 0,
  i420 = 1,
  nv12 = 2,
}

/// Flags for yvidtrim_ffmpeg_player_open (bitwise OR).
enum yvidtrim_ffmpeg_OpenFlags : int {
  /// Force software video decoding (skip VAAPI).
  swDecode = 1,
}

/// Video decode backend status and the reason for software fallback.
enum yvidtrim_ffmpeg_HwStatus : int {
  pending = 0,
  vaapi = 1,
  swForced = 2,
  swNoVideo = 3,
  swCodec = 4,
  swDevice = 5,
  swFormat = 6,
  swTransfer = 7,
}

extern(C) struct yvidtrim_ffmpeg_StepResult {
  yvidtrim_ffmpeg_StepKind kind;
  long pts_us;
  int width;
  int height;
  yvidtrim_ffmpeg_PixFmt pix_fmt;
  yvidtrim_ffmpeg_ColorSpace color_space;
  yvidtrim_ffmpeg_ColorRange color_range;
  const(ubyte)*[3] planes;
  int[3] pitches;
  yvidtrim_ffmpeg_FrameHandle* frame_handle;
  const(float)* samples_ptr;
  int byte_count;
  int frame_count;
  char[256] err_msg;
}

static if ((void*).sizeof == 8) {
  static assert(yvidtrim_ffmpeg_StreamInfo.sizeof == 480);
  static assert(yvidtrim_ffmpeg_StreamInfo.is_default.offsetof == 464);
  static assert(yvidtrim_ffmpeg_StreamInfo.rotation.offsetof == 468);
  static assert(yvidtrim_ffmpeg_ContainerInfo.sizeof == 168);
  static assert(
    yvidtrim_ffmpeg_ContainerInfo.primary_audio_index.offsetof == 160
  );
  static assert(yvidtrim_ffmpeg_StepResult.sizeof == 360);
  static assert(yvidtrim_ffmpeg_StepResult.err_msg.offsetof == 104);
}

extern(C) nothrow @nogc {
  /// Opens media file for probing; path must be non-null, errBuf may be null.
  /// Returns null on failure. Free with yvidtrim_ffmpeg_probe_close.
  yvidtrim_ffmpeg_Probe* yvidtrim_ffmpeg_probe_open(
    const(char)* path,
    char* errBuf,
    size_t errCap
  );

  /// Fills container info; probe and outInfo must be non-null. Returns 0 or -1.
  int yvidtrim_ffmpeg_probe_container(
    const(yvidtrim_ffmpeg_Probe)* probe,
    yvidtrim_ffmpeg_ContainerInfo* outInfo
  );

  /// Fills stream info for idx; probe and outInfo must be non-null.
  /// Returns 0 on success or -1 on error.
  int yvidtrim_ffmpeg_probe_stream(
    const(yvidtrim_ffmpeg_Probe)* probe,
    int idx,
    yvidtrim_ffmpeg_StreamInfo* outInfo
  );

  /**
   * Scans video stream keyframes sorted by PTS in us and the stream's packet
   * count; probe, keysOut, countOut and packetCountOut must be non-null.
   * Free keysOut with yvidtrim_ffmpeg_free_keyframes. Returns 0 or -1.
   */
  int yvidtrim_ffmpeg_probe_keyframes(
    yvidtrim_ffmpeg_Probe* probe,
    int vidIdx,
    yvidtrim_ffmpeg_Keyframe** keysOut,
    size_t* countOut,
    long* packetCountOut
  );

  /// Frees array returned by yvidtrim_ffmpeg_probe_keyframes; null ignored.
  void yvidtrim_ffmpeg_free_keyframes(yvidtrim_ffmpeg_Keyframe* keys);

  /// Closes probe handle; null is ignored.
  void yvidtrim_ffmpeg_probe_close(yvidtrim_ffmpeg_Probe* probe);

  /// Opens player for videoIdx and/or audioIdx (-1 disables); path non-null.
  /// flags: 0 (auto VAAPI, SW fallback) or yvidtrim_ffmpeg_OpenFlags bits.
  /// errBuf may be null. Returns null on failure. Free with player_close.
  yvidtrim_ffmpeg_Player* yvidtrim_ffmpeg_player_open(
    const(char)* path,
    int videoIdx,
    int audioIdx,
    int flags,
    char* errBuf,
    size_t errCap
  );

  /// Returns the video decode backend status (PENDING until the first video
  /// frame); null player returns swNoVideo. detail may be null, otherwise it
  /// receives a NUL-terminated reason (codec, profile/size, error, device).
  yvidtrim_ffmpeg_HwStatus yvidtrim_ffmpeg_player_hw_status(
    const(yvidtrim_ffmpeg_Player)* player,
    char* detail,
    size_t detailCap
  );

  /// Seeks player to targetUs (>= 0); player must be non-null. Returns 0 or -1.
  int yvidtrim_ffmpeg_player_seek(
    yvidtrim_ffmpeg_Player* player,
    long targetUs,
    int keyframeOnly
  );

  /// Advances decoding up to budgetMs; player and outRes must be non-null.
  /// Returns 0 on VIDEO/AUDIO/AGAIN/EOF, or -1 on invalid args or ERROR.
  int yvidtrim_ffmpeg_player_step(
    yvidtrim_ffmpeg_Player* player,
    int budgetMs,
    yvidtrim_ffmpeg_StepResult* outRes
  );

  /// Enables/disables audio packet decoding; null player is ignored.
  void yvidtrim_ffmpeg_player_set_audio_enabled(
    yvidtrim_ffmpeg_Player* player,
    int enabled
  );

  /// Returns and resets the count of invalid audio packets skipped since the
  /// last call; null player returns 0. lastErr may be null, otherwise it
  /// receives the NUL-terminated reason of the last skip (when count > 0).
  int yvidtrim_ffmpeg_player_take_audio_skips(
    yvidtrim_ffmpeg_Player* player,
    char* lastErr,
    size_t lastErrCap
  );

  /// Releases a frame handle from StepResult (thread-safe); null is ignored.
  void yvidtrim_ffmpeg_frame_release(void* handle);

  /// Closes player handle; null is ignored.
  void yvidtrim_ffmpeg_player_close(yvidtrim_ffmpeg_Player* player);
}

unittest {
  char[64] err = '\0';
  assert(yvidtrim_ffmpeg_probe_open(null, err.ptr, err.length) is null);
  assert(yvidtrim_ffmpeg_probe_container(null, null) == -1);
  assert(yvidtrim_ffmpeg_probe_stream(null, 0, null) == -1);
  assert(yvidtrim_ffmpeg_probe_keyframes(null, 0, null, null, null) == -1);
  yvidtrim_ffmpeg_free_keyframes(null);
  yvidtrim_ffmpeg_probe_close(null);

  assert(
    yvidtrim_ffmpeg_player_open(null, 0, -1, 0, err.ptr, err.length) is null
  );
  err[0] = 'x';
  assert(
    yvidtrim_ffmpeg_player_hw_status(null, err.ptr, err.length)
      == yvidtrim_ffmpeg_HwStatus.swNoVideo
  );
  assert(err[0] == '\0');
  assert(
    yvidtrim_ffmpeg_player_hw_status(null, null, 0)
      == yvidtrim_ffmpeg_HwStatus.swNoVideo
  );
  assert(yvidtrim_ffmpeg_player_seek(null, 0, 0) == -1);
  assert(yvidtrim_ffmpeg_player_step(null, 0, null) == -1);
  yvidtrim_ffmpeg_player_set_audio_enabled(null, 0);
  assert(yvidtrim_ffmpeg_player_take_audio_skips(null, null, 0) == 0);
  yvidtrim_ffmpeg_frame_release(null);
  yvidtrim_ffmpeg_player_close(null);
}
