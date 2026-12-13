/* Private to yguilib_sdl3.c and its test. */
#ifndef YGUILIB_SDL3_PINCH_H
#define YGUILIB_SDL3_PINCH_H

/**
 * Turns the scale since the pinch began into the ratio since the previous
 * update. `previous` holds the last total, 1 when a pinch begins.
 */
static inline float yguilib_sdl3_pinch_ratio(float *previous, float total) {
  if (!(total > 0.0f)) {
    return 1.0f;
  }
  const float ratio = total / *previous;
  *previous = total;
  return ratio;
}

#endif
