#include "yguilib_fontconfig.h"

#include <assert.h>
#include <stdio.h>

// Must pass without fontconfig and with any set of installed fonts.
int main(void) {
  char path[4096] = "unchanged";
  int face = -7;

  assert(yguilib_fontconfig_find_font('A', NULL, 10, &face) == -1);
  assert(yguilib_fontconfig_find_font('A', path, sizeof(path), NULL) == -1);
  // No room for any path: an error, or no font at all.
  assert(yguilib_fontconfig_find_font('A', path, 1, &face) <= 0);
  // A noncharacter is in no font.
  assert(
    yguilib_fontconfig_find_font(0x10FFFF, path, sizeof(path), &face) <= 0
  );
  assert(path[0] == 'u' && face == -7);

  const uint32_t chars[] = {'A', 0x65E5, 0xD55C, 0x0627, 0x0939, 0x1F600};
  for (int round = 0; round < 2; round++) {
    for (size_t i = 0; i < sizeof(chars) / sizeof(chars[0]); i++) {
      const int res = yguilib_fontconfig_find_font(
        chars[i], path, sizeof(path), &face
      );
      assert(res >= -1 && res <= 1);
      printf("U+%04X: %d %s\n", chars[i], res, res == 1 ? path : "");
      if (res == 1) {
        assert(face >= 0);
        FILE *f = fopen(path, "rb");
        assert(f != NULL);
        fclose(f);
      }
    }
    yguilib_fontconfig_quit(); // the second round loads it again
  }
  yguilib_fontconfig_quit();
  return 0;
}
