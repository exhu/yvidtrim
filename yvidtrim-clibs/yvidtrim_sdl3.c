#include "yvidtrim_sdl3.h"

#include <SDL3/SDL.h>
#include <math.h>

static int g_audio_initialized = 0;

int yvidtrim_sdl3_audio_init(void) {
  if (!g_audio_initialized) {
    if (!SDL_InitSubSystem(SDL_INIT_AUDIO)) {
      return -1;
    }
    g_audio_initialized = 1;
  }
  return 0;
}

void yvidtrim_sdl3_audio_quit(void) {
  if (g_audio_initialized) {
    SDL_QuitSubSystem(SDL_INIT_AUDIO);
    g_audio_initialized = 0;
  }
}

yvidtrim_sdl3_AudioStream *yvidtrim_sdl3_audio_open(
  int sample_rate,
  int channels
) {
  if (!g_audio_initialized || sample_rate <= 0 || channels <= 0) {
    return NULL;
  }
  SDL_AudioSpec spec;
  SDL_zero(spec);
  spec.format = SDL_AUDIO_F32;
  spec.channels = channels;
  spec.freq = sample_rate;
  SDL_AudioStream *const stream = SDL_OpenAudioDeviceStream(
    SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK,
    &spec,
    NULL,
    NULL
  );
  return (yvidtrim_sdl3_AudioStream *)stream;
}

void yvidtrim_sdl3_audio_close(yvidtrim_sdl3_AudioStream *stream) {
  if (stream) {
    SDL_DestroyAudioStream((SDL_AudioStream *)stream);
  }
}

int yvidtrim_sdl3_audio_put(
  yvidtrim_sdl3_AudioStream *stream,
  const void *data,
  int byte_len
) {
  if (!stream || !data || byte_len < 0) {
    return -1;
  }
  if (byte_len == 0) {
    return 0;
  }
  return SDL_PutAudioStreamData((SDL_AudioStream *)stream, data, byte_len)
    ? 0
    : -1;
}

void yvidtrim_sdl3_audio_clear(yvidtrim_sdl3_AudioStream *stream) {
  if (stream) {
    SDL_ClearAudioStream((SDL_AudioStream *)stream);
  }
}

void yvidtrim_sdl3_audio_pause(yvidtrim_sdl3_AudioStream *stream) {
  if (stream) {
    SDL_PauseAudioStreamDevice((SDL_AudioStream *)stream);
  }
}

void yvidtrim_sdl3_audio_resume(yvidtrim_sdl3_AudioStream *stream) {
  if (stream) {
    SDL_ResumeAudioStreamDevice((SDL_AudioStream *)stream);
  }
}

int yvidtrim_sdl3_audio_queued_bytes(yvidtrim_sdl3_AudioStream *stream) {
  if (!stream) {
    return 0;
  }
  const int queued = SDL_GetAudioStreamQueued((SDL_AudioStream *)stream);
  return queued < 0 ? 0 : queued;
}

int yvidtrim_sdl3_audio_set_gain(
  yvidtrim_sdl3_AudioStream *stream,
  float gain
) {
  if (!stream || !isfinite(gain) || gain < 0.0f) {
    return -1;
  }
  return SDL_SetAudioStreamGain((SDL_AudioStream *)stream, gain) ? 0 : -1;
}

float yvidtrim_sdl3_audio_get_gain(yvidtrim_sdl3_AudioStream *stream) {
  if (!stream) {
    return -1.0f;
  }
  return SDL_GetAudioStreamGain((SDL_AudioStream *)stream);
}
