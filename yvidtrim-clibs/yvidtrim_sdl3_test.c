#include "yvidtrim_sdl3.h"

#include <assert.h>
#include <math.h>
#include <stddef.h>

static void test_null_guards(void) {
  const float silence[4] = {0.0f, 0.0f, 0.0f, 0.0f};
  yvidtrim_sdl3_audio_close(NULL);
  assert(yvidtrim_sdl3_audio_put(NULL, NULL, 0) == -1);
  assert(yvidtrim_sdl3_audio_put(NULL, silence, (int)sizeof(silence)) == -1);
  yvidtrim_sdl3_audio_clear(NULL);
  yvidtrim_sdl3_audio_pause(NULL);
  yvidtrim_sdl3_audio_resume(NULL);
  assert(yvidtrim_sdl3_audio_queued_bytes(NULL) == 0);
  assert(yvidtrim_sdl3_audio_set_gain(NULL, 1.0f) == -1);
  assert(yvidtrim_sdl3_audio_get_gain(NULL) == -1.0f);
}

static void test_stream_operations(yvidtrim_sdl3_AudioStream *stream) {
  const float samples[8] = {0.0f};
  assert(yvidtrim_sdl3_audio_put(stream, NULL, 16) == -1);
  assert(yvidtrim_sdl3_audio_put(stream, samples, -1) == -1);
  assert(yvidtrim_sdl3_audio_put(stream, samples, 0) == 0);
  assert(
    yvidtrim_sdl3_audio_put(stream, samples, (int)sizeof(samples)) == 0
  );
  assert(yvidtrim_sdl3_audio_queued_bytes(stream) >= 0);
  assert(yvidtrim_sdl3_audio_set_gain(stream, -0.5f) == -1);
  assert(yvidtrim_sdl3_audio_set_gain(stream, NAN) == -1);
  assert(yvidtrim_sdl3_audio_set_gain(stream, INFINITY) == -1);
  assert(yvidtrim_sdl3_audio_set_gain(stream, -INFINITY) == -1);
  assert(yvidtrim_sdl3_audio_set_gain(stream, 0.0f) == 0);
  assert(yvidtrim_sdl3_audio_get_gain(stream) == 0.0f);
  assert(yvidtrim_sdl3_audio_set_gain(stream, 1.0f) == 0);
  assert(yvidtrim_sdl3_audio_get_gain(stream) == 1.0f);
  yvidtrim_sdl3_audio_pause(stream);
  yvidtrim_sdl3_audio_resume(stream);
  yvidtrim_sdl3_audio_clear(stream);
  assert(yvidtrim_sdl3_audio_queued_bytes(stream) == 0);
  yvidtrim_sdl3_audio_close(stream);
}

int main(void) {
  test_null_guards();

  /* Quit before init and open before init must be safe. */
  yvidtrim_sdl3_audio_quit();
  assert(yvidtrim_sdl3_audio_open(48000, 2) == NULL);

  /* Idempotent init. */
  assert(yvidtrim_sdl3_audio_init() == 0);
  assert(yvidtrim_sdl3_audio_init() == 0);

  /* Invalid parameter guards. */
  assert(yvidtrim_sdl3_audio_open(0, 2) == NULL);
  assert(yvidtrim_sdl3_audio_open(-48000, 2) == NULL);
  assert(yvidtrim_sdl3_audio_open(48000, 0) == NULL);
  assert(yvidtrim_sdl3_audio_open(48000, -1) == NULL);
  test_null_guards();

  /* Open default device (may be NULL in headless no-audio environments). */
  yvidtrim_sdl3_AudioStream *stream = yvidtrim_sdl3_audio_open(48000, 2);
  if (stream != NULL) {
    test_stream_operations(stream);
  }

  /* Idempotent quit and clean re-init cycle. */
  yvidtrim_sdl3_audio_quit();
  yvidtrim_sdl3_audio_quit();
  assert(yvidtrim_sdl3_audio_open(48000, 2) == NULL);
  assert(yvidtrim_sdl3_audio_init() == 0);
  yvidtrim_sdl3_audio_quit();
  return 0;
}
