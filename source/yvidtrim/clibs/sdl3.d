/// Bindings to yvidtrim_sdl3 C library.
module yvidtrim.clibs.sdl3;

struct yvidtrim_sdl3_AudioStream;

extern(C) nothrow @nogc {
  /// Initializes SDL audio subsystem; idempotent. Returns 0 or -1.
  int yvidtrim_sdl3_audio_init();

  /// Shuts down SDL audio subsystem if initialized; idempotent.
  void yvidtrim_sdl3_audio_quit();

  /// Opens default playback device stream in interleaved F32 (starts paused).
  /// Returns null on invalid params, missing device, or error.
  yvidtrim_sdl3_AudioStream* yvidtrim_sdl3_audio_open(
    int sampleRate,
    int channels
  );

  /// Closes device and destroys stream; null is ignored.
  void yvidtrim_sdl3_audio_close(yvidtrim_sdl3_AudioStream* stream);

  /// Queues interleaved F32 bytes; stream and data must be non-null.
  /// Returns 0 on success or -1 on error.
  int yvidtrim_sdl3_audio_put(
    yvidtrim_sdl3_AudioStream* stream,
    const(void)* data,
    int byteLen
  );

  /// Discards queued audio bytes; null is ignored.
  void yvidtrim_sdl3_audio_clear(yvidtrim_sdl3_AudioStream* stream);

  /// Pauses playback on stream's device; null is ignored.
  void yvidtrim_sdl3_audio_pause(yvidtrim_sdl3_AudioStream* stream);

  /// Resumes playback on stream's device; null is ignored.
  void yvidtrim_sdl3_audio_resume(yvidtrim_sdl3_AudioStream* stream);

  /// Returns queued byte count (>= 0), or 0 if stream is null or on error.
  int yvidtrim_sdl3_audio_queued_bytes(yvidtrim_sdl3_AudioStream* stream);

  /// Sets stream gain (>= 0.0f finite); null or invalid gain returns -1.
  /// Returns 0 on success or -1 on error.
  int yvidtrim_sdl3_audio_set_gain(
    yvidtrim_sdl3_AudioStream* stream,
    float gain
  );

  /// Returns stream gain (>= 0.0f), or -1.0f if stream is null or on error.
  float yvidtrim_sdl3_audio_get_gain(yvidtrim_sdl3_AudioStream* stream);
}

unittest {
  yvidtrim_sdl3_audio_close(null);
  yvidtrim_sdl3_audio_clear(null);
  yvidtrim_sdl3_audio_pause(null);
  yvidtrim_sdl3_audio_resume(null);
  assert(yvidtrim_sdl3_audio_queued_bytes(null) == 0);
  assert(yvidtrim_sdl3_audio_set_gain(null, 1.0f) == -1);
  assert(yvidtrim_sdl3_audio_set_gain(null, -1.0f) == -1);
  assert(yvidtrim_sdl3_audio_set_gain(null, float.nan) == -1);
  assert(yvidtrim_sdl3_audio_set_gain(null, float.infinity) == -1);
  assert(yvidtrim_sdl3_audio_get_gain(null) == -1.0f);
  assert(yvidtrim_sdl3_audio_put(null, null, 0) == -1);
  assert(yvidtrim_sdl3_audio_open(0, 2) is null);
}
