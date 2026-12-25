#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Finds an installed font that has a character. Only scalable fonts without
 * color glyphs are considered; the language of the environment decides
 * between regional variants. The first call loads the font configuration,
 * which takes some milliseconds.
 *
 * @param code_point Unicode code point.
 * @param path Buffer for the null-terminated path of the font file (NULL
 *             returns -1). Unchanged unless the result is 1.
 * @param cap Size of @p path in bytes.
 * @param face_index Output pointer for the face in the file, 0 unless it is
 *                   a collection (NULL returns -1). Unchanged unless the
 *                   result is 1.
 * @return 1 if found, 0 if no font has the character, or -1 on error: a too
 *         small buffer, no font configuration, or built without fontconfig.
 */
int yguilib_fontconfig_find_font(
  uint32_t code_point,
  char *path,
  size_t cap,
  int *face_index
);

/**
 * Frees the font configuration. A later find_font call loads it again.
 */
void yguilib_fontconfig_quit(void);

#ifdef __cplusplus
}
#endif
