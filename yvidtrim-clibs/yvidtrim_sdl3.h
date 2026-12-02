#pragma once

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Opaque handle to an SDL3 playback audio stream bound to the default
 * playback device (interleaved 32-bit float PCM).
 */
typedef struct yvidtrim_sdl3_AudioStream yvidtrim_sdl3_AudioStream;

/**
 * Initializes the SDL audio subsystem (SDL_INIT_AUDIO). Idempotent: repeated
 * calls after a successful init succeed without incrementing SDL's refcount.
 *
 * @return 0 on success, or -1 on failure.
 */
int yvidtrim_sdl3_audio_init(void);

/**
 * Shuts down the SDL audio subsystem if initialized by
 * yvidtrim_sdl3_audio_init. Idempotent and safe to call if not initialized.
 */
void yvidtrim_sdl3_audio_quit(void);

/**
 * Opens the default playback audio device stream in interleaved F32 format.
 * The opened device starts paused; call yvidtrim_sdl3_audio_resume to start
 * playback.
 *
 * @param sample_rate Sample rate in Hz (must be > 0).
 * @param channels Number of audio channels (must be > 0).
 * @return Stream handle on success (free with yvidtrim_sdl3_audio_close), or
 *   NULL if not initialized, parameters are invalid, no audio device exists,
 *   or opening fails.
 */
yvidtrim_sdl3_AudioStream *yvidtrim_sdl3_audio_open(
  int sample_rate,
  int channels
);

/**
 * Closes the audio device and destroys the stream.
 *
 * @param stream Stream handle to destroy (NULL is ignored).
 */
void yvidtrim_sdl3_audio_close(yvidtrim_sdl3_AudioStream *stream);

/**
 * Queues interleaved F32 PCM bytes into the audio stream.
 *
 * @param stream Target audio stream (must not be NULL; NULL returns -1).
 * @param data Pointer to PCM sample bytes (must not be NULL; NULL returns -1).
 * @param byte_len Number of bytes to queue (must be >= 0; < 0 returns -1).
 * @return 0 on success, or -1 on invalid arguments or SDL error.
 */
int yvidtrim_sdl3_audio_put(
  yvidtrim_sdl3_AudioStream *stream,
  const void *data,
  int byte_len
);

/**
 * Discards all buffered audio data currently queued in the stream.
 *
 * @param stream Target audio stream (NULL is ignored).
 */
void yvidtrim_sdl3_audio_clear(yvidtrim_sdl3_AudioStream *stream);

/**
 * Pauses playback on the audio device bound to the stream.
 *
 * @param stream Target audio stream (NULL is ignored).
 */
void yvidtrim_sdl3_audio_pause(yvidtrim_sdl3_AudioStream *stream);

/**
 * Resumes playback on the audio device bound to the stream.
 *
 * @param stream Target audio stream (NULL is ignored).
 */
void yvidtrim_sdl3_audio_resume(yvidtrim_sdl3_AudioStream *stream);

/**
 * Returns the number of bytes currently queued in the audio stream.
 *
 * @param stream Target audio stream (NULL returns 0).
 * @return Queued byte count (>= 0), or 0 if stream is NULL or on error.
 */
int yvidtrim_sdl3_audio_queued_bytes(yvidtrim_sdl3_AudioStream *stream);

/**
 * Sets the gain multiplier on the audio stream (0.0f is silent, 1.0f is unity).
 *
 * @param stream Target audio stream (NULL returns -1).
 * @param gain Non-negative finite gain multiplier (negative, NaN, or Inf
 *   returns -1).
 * @return 0 on success, or -1 on invalid arguments or SDL error.
 */
int yvidtrim_sdl3_audio_set_gain(
  yvidtrim_sdl3_AudioStream *stream,
  float gain
);

/**
 * Returns the current gain multiplier of the audio stream.
 *
 * @param stream Target audio stream (NULL returns -1.0f).
 * @return Current gain (>= 0.0f), or -1.0f if stream is NULL or on SDL error.
 */
float yvidtrim_sdl3_audio_get_gain(yvidtrim_sdl3_AudioStream *stream);

#ifdef __cplusplus
}
#endif
