#include "yguilib_fontconfig.h"

#ifdef YGUILIB_HAVE_FONTCONFIG

#include <fontconfig/fontconfig.h>
#include <stdbool.h>
#include <string.h>

static FcConfig *s_config = NULL;

// Returns NULL if there is no memory.
static FcPattern *create_pattern(uint32_t code_point) {
  FcPattern *pattern = FcPatternCreate();
  FcCharSet *chars = FcCharSetCreate();
  const bool ok = pattern && chars && FcCharSetAddChar(chars, code_point) &&
    FcPatternAddCharSet(pattern, FC_CHARSET, chars) &&
    FcPatternAddString(
      pattern, FC_FAMILY, (const FcChar8 *)"sans-serif") &&
    FcPatternAddBool(pattern, FC_COLOR, FcFalse) &&
    FcPatternAddBool(pattern, FC_SCALABLE, FcTrue) &&
    FcConfigSubstitute(s_config, pattern, FcMatchPattern);
  if (chars) {
    FcCharSetDestroy(chars); // the pattern has its own reference
  }
  if (!ok) {
    if (pattern) {
      FcPatternDestroy(pattern);
    }
    return NULL;
  }
  FcDefaultSubstitute(pattern); // adds the language, among others
  return pattern;
}

// FcFontMatch returns the closest font even if it lacks what was asked for.
static bool is_usable(const FcPattern *font, uint32_t code_point) {
  FcCharSet *chars = NULL;
  if (FcPatternGetCharSet(font, FC_CHARSET, 0, &chars) != FcResultMatch ||
      !FcCharSetHasChar(chars, code_point)) {
    return false;
  }
  FcBool color = FcFalse;
  FcBool scalable = FcFalse;
  FcPatternGetBool(font, FC_COLOR, 0, &color);
  FcPatternGetBool(font, FC_SCALABLE, 0, &scalable);
  return color == FcFalse && scalable == FcTrue;
}

static int copy_result(
  const FcPattern *font,
  char *path,
  size_t cap,
  int *face_index
) {
  FcChar8 *file = NULL;
  if (FcPatternGetString(font, FC_FILE, 0, &file) != FcResultMatch) {
    return -1;
  }
  const size_t size = strlen((const char *)file) + 1;
  if (size > cap) {
    return -1;
  }
  int index = 0;
  FcPatternGetInteger(font, FC_INDEX, 0, &index);
  memcpy(path, file, size);
  *face_index = index & 0xFFFF; // the upper bits are a variable font instance
  return 1;
}

int yguilib_fontconfig_find_font(
  uint32_t code_point,
  char *path,
  size_t cap,
  int *face_index
) {
  if (!path || !face_index) {
    return -1;
  }
  if (!s_config) {
    s_config = FcInitLoadConfigAndFonts();
    if (!s_config) {
      return -1;
    }
  }
  FcPattern *pattern = create_pattern(code_point);
  if (!pattern) {
    return -1;
  }
  FcResult match_result = FcResultNoMatch;
  FcPattern *font = FcFontMatch(s_config, pattern, &match_result);
  FcPatternDestroy(pattern);
  if (!font) {
    return 0;
  }
  const int result = is_usable(font, code_point)
    ? copy_result(font, path, cap, face_index)
    : 0;
  FcPatternDestroy(font);
  return result;
}

void yguilib_fontconfig_quit(void) {
  // No FcFini: other libraries in the process may use fontconfig.
  if (s_config) {
    FcConfigDestroy(s_config);
    s_config = NULL;
  }
}

#else

int yguilib_fontconfig_find_font(
  uint32_t code_point,
  char *path,
  size_t cap,
  int *face_index
) {
  (void)code_point;
  (void)path;
  (void)cap;
  (void)face_index;
  return -1;
}

void yguilib_fontconfig_quit(void) {
}

#endif
