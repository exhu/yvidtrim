#include "yguilib_sdl3_ttf.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

#ifndef FONT_PATH
#define FONT_PATH "yguilib/assets/yguilib/fonts/GoogleSansCode-Regular.ttf"
#endif

#ifndef CJK_FONT_PATH
#define CJK_FONT_PATH "yguilib/assets/yguilib/fonts/TestCjkSubset.otf"
#endif

// "a", U+65E5 (only in the CJK test font), "b"
#define MIXED_TEXT "a\xE6\x97\xA5" "b"
#define CJK_CHAR "\xE6\x97\xA5"

static void test_open_font_face(void) {
  assert(yguilib_sdl3_ttf_open_font_face(NULL, 0, 16.0f) == NULL);
  assert(yguilib_sdl3_ttf_open_font_face(FONT_PATH, 0, 0.0f) == NULL);
  assert(yguilib_sdl3_ttf_open_font_face(FONT_PATH, -1, 16.0f) == NULL);
  assert(yguilib_sdl3_ttf_open_font_face(FONT_PATH, 5, 16.0f) == NULL);
  assert(yguilib_sdl3_ttf_open_font_face("missing.ttf", 0, 16.0f) == NULL);

  yguilib_sdl3_ttf_Font *font = yguilib_sdl3_ttf_open_font_face(
    FONT_PATH, 0, 16.0f
  );
  assert(font != NULL);
  assert(yguilib_sdl3_ttf_is_scalable(font) == 1);
  assert(yguilib_sdl3_ttf_is_scalable(NULL) == 0);
  yguilib_sdl3_ttf_close_font(font);
}

// Checks that U+65E5 comes from `cjk` and sits on the baseline of `font`.
static void check_mixed_layout(
  yguilib_sdl3_ttf_Font *font,
  yguilib_sdl3_ttf_Font *cjk
) {
  yguilib_sdl3_ttf_GlyphQuad alone;
  assert(
    yguilib_sdl3_ttf_layout_text(cjk, CJK_CHAR, 3, &alone, 1, NULL, NULL) == 1
  );
  yguilib_sdl3_ttf_GlyphQuad q[4];
  int w = 0;
  int h = 0;
  assert(yguilib_sdl3_ttf_layout_text(font, MIXED_TEXT, 5, q, 4, &w, &h) == 3);
  assert(q[0].font == font && q[1].font == cjk && q[2].font == font);
  assert(q[1].glyph_index == alone.glyph_index);
  assert(q[1].dst_w == alone.dst_w && q[1].dst_h == alone.dst_h);
  assert(q[0].dst_x < q[1].dst_x && q[1].dst_x < q[2].dst_x);

  const int font_ascent = yguilib_sdl3_ttf_get_font_ascent(font);
  const int cjk_ascent = yguilib_sdl3_ttf_get_font_ascent(cjk);
  assert(font_ascent != cjk_ascent); // else the next check proves nothing
  assert(q[1].dst_y - font_ascent == alone.dst_y - cjk_ascent);

  int tw = 0;
  int th = 0;
  assert(yguilib_sdl3_ttf_get_text_size(font, MIXED_TEXT, 5, &tw, &th) == 0);
  assert(w == tw && h == th);

  yguilib_sdl3_ttf_Surface *surf = yguilib_sdl3_ttf_render_glyph(
    q[1].font, q[1].glyph_index
  );
  assert(surf != NULL);
  yguilib_sdl3_ttf_destroy_surface(surf);
}

static void test_fallback(void) {
  yguilib_sdl3_ttf_Font *font = yguilib_sdl3_ttf_open_font(FONT_PATH, 16.0f);
  yguilib_sdl3_ttf_Font *cjk = yguilib_sdl3_ttf_open_font_face(
    CJK_FONT_PATH, 0, 16.0f
  );
  assert(font != NULL && cjk != NULL);

  assert(yguilib_sdl3_ttf_has_glyph(NULL, 'a') == 0);
  assert(yguilib_sdl3_ttf_has_glyph(font, 'a') == 1);
  assert(yguilib_sdl3_ttf_has_glyph(font, 0x65E5) == 0);
  assert(yguilib_sdl3_ttf_has_glyph(cjk, 0x65E5) == 1);

  assert(yguilib_sdl3_ttf_add_fallback(NULL, cjk) == -1);
  assert(yguilib_sdl3_ttf_add_fallback(font, NULL) == -1);
  assert(yguilib_sdl3_ttf_add_fallback(font, font) == -1);
  assert(yguilib_sdl3_ttf_add_fallback(font, cjk) == 0);
  assert(yguilib_sdl3_ttf_has_glyph(font, 0x65E5) == 1);
  check_mixed_layout(font, cjk);

  // Outline and size: set on the fallback first.
  assert(yguilib_sdl3_ttf_set_font_outline(cjk, 2) == 0);
  assert(yguilib_sdl3_ttf_set_font_outline(font, 2) == 0);
  check_mixed_layout(font, cjk);
  assert(yguilib_sdl3_ttf_set_font_outline(cjk, 0) == 0);
  assert(yguilib_sdl3_ttf_set_font_outline(font, 0) == 0);
  assert(yguilib_sdl3_ttf_set_font_size(cjk, 32.0f) == 0);
  assert(yguilib_sdl3_ttf_set_font_size(font, 32.0f) == 0);
  check_mixed_layout(font, cjk);

  yguilib_sdl3_ttf_close_font(font);
  yguilib_sdl3_ttf_close_font(cjk);
}

int main(void) {
  int init_res = yguilib_sdl3_ttf_init();
  assert(init_res == 0);
  assert(yguilib_sdl3_ttf_get_error() != NULL);

  // Invalid parameters
  assert(yguilib_sdl3_ttf_open_font(NULL, 16.0f) == NULL);
  assert(yguilib_sdl3_ttf_open_font("nonexistent_path.ttf", 16.0f) == NULL);
  assert(yguilib_sdl3_ttf_open_font_from_mem(NULL, 0, 16.0f) == NULL);

  // Open font from file
  yguilib_sdl3_ttf_Font *font = yguilib_sdl3_ttf_open_font(
    FONT_PATH,
    16.0f
  );
  assert(font != NULL);

  // Metrics
  int height = yguilib_sdl3_ttf_get_font_height(font);
  int ascent = yguilib_sdl3_ttf_get_font_ascent(font);
  int descent = yguilib_sdl3_ttf_get_font_descent(font);
  int line_skip = yguilib_sdl3_ttf_get_font_line_skip(font);
  assert(height > 0);
  assert(ascent > 0);
  assert(line_skip > 0);
  (void)descent;

  // Outline
  assert(yguilib_sdl3_ttf_get_font_outline(font) == 0);
  assert(yguilib_sdl3_ttf_set_font_outline(font, 2) == 0);
  assert(yguilib_sdl3_ttf_get_font_outline(font) == 2);
  assert(yguilib_sdl3_ttf_set_font_outline(font, -1) == -1);
  assert(yguilib_sdl3_ttf_set_font_outline(NULL, 1) == -1);
  assert(yguilib_sdl3_ttf_get_font_outline(NULL) == 0);
  assert(yguilib_sdl3_ttf_set_font_outline(font, 0) == 0);

  // Text size
  int w = 0;
  int h = 0;
  int size_res = yguilib_sdl3_ttf_get_text_size(font, "Hello", 5, &w, &h);
  assert(size_res == 0);
  assert(w > 0 && h > 0);

  int empty_w = -1;
  int empty_h = -1;
  int empty_res = yguilib_sdl3_ttf_get_text_size(
    font,
    "",
    0,
    &empty_w,
    &empty_h
  );
  assert(empty_res == 0);
  assert(empty_w == 0 && empty_h == 0);

  // Render text blended
  yguilib_sdl3_ttf_Surface *surf = yguilib_sdl3_ttf_render_text_blended(
    font,
    "Hello",
    5,
    255,
    255,
    255,
    255
  );
  assert(surf != NULL);

  int sw = 0;
  int sh = 0;
  int surf_size_res = yguilib_sdl3_ttf_get_surface_size(surf, &sw, &sh);
  assert(surf_size_res == 0);
  assert(sw > 0 && sh > 0);

  int pitch = yguilib_sdl3_ttf_get_surface_pitch(surf);
  assert(pitch >= sw * 4);

  const void *pixels = yguilib_sdl3_ttf_get_surface_pixels(surf);
  assert(pixels != NULL);

  yguilib_sdl3_ttf_destroy_surface(surf);

  // Layout
  yguilib_sdl3_ttf_GlyphQuad quads[8];
  int lw = 0;
  int lh = 0;
  assert(yguilib_sdl3_ttf_layout_text(font, "Hi", 2, quads, 8, &lw, &lh) == 2);
  int tw = 0;
  int th = 0;
  assert(yguilib_sdl3_ttf_get_text_size(font, "Hi", 2, &tw, &th) == 0);
  assert(lw == tw && lh == th);
  assert(yguilib_sdl3_ttf_layout_text(font, "Hi", 2, NULL, 0, NULL, NULL) == 2);
  for (int i = 0; i < 2; i++) {
    assert(quads[i].font == font);
    assert(quads[i].dst_x >= 0 && quads[i].dst_y >= 0);
    assert(quads[i].dst_x + quads[i].dst_w <= lw);
    assert(quads[i].dst_y + quads[i].dst_h <= lh);
  }
  assert(quads[1].dst_x > quads[0].dst_x);

  // Layout with outline matches the blended surface size
  assert(yguilib_sdl3_ttf_set_font_outline(font, 3) == 0);
  int ow = 0;
  int oh = 0;
  assert(yguilib_sdl3_ttf_layout_text(font, "Hi", 2, quads, 8, &ow, &oh) == 2);
  yguilib_sdl3_ttf_Surface *osurf = yguilib_sdl3_ttf_render_text_blended(
    font, "Hi", 2, 255, 255, 255, 255
  );
  assert(osurf != NULL);
  int osw = 0;
  int osh = 0;
  assert(yguilib_sdl3_ttf_get_surface_size(osurf, &osw, &osh) == 0);
  assert(ow == osw && oh == osh);
  yguilib_sdl3_ttf_destroy_surface(osurf);
  assert(yguilib_sdl3_ttf_set_font_outline(font, 0) == 0);

  // Glyph image
  assert(yguilib_sdl3_ttf_layout_text(font, "Hi", 2, quads, 8, &lw, &lh) == 2);
  yguilib_sdl3_ttf_Surface *gsurf = yguilib_sdl3_ttf_render_glyph(
    font, quads[0].glyph_index
  );
  assert(gsurf != NULL);
  assert(yguilib_sdl3_ttf_get_surface_pixels(gsurf) != NULL);
  int gw = 0;
  int gh = 0;
  assert(yguilib_sdl3_ttf_get_surface_size(gsurf, &gw, &gh) == 0);
  assert(gw >= quads[0].src_w && gh >= quads[0].src_h);
  yguilib_sdl3_ttf_destroy_surface(gsurf);

  // Empty string and invalid parameters
  assert(yguilib_sdl3_ttf_layout_text(font, "", 0, quads, 8, &lw, &lh) == 0);
  assert(lw == 0 && lh == 0);
  assert(yguilib_sdl3_ttf_layout_text(NULL, "a", 1, quads, 8, &lw, &lh) == -1);
  assert(yguilib_sdl3_ttf_render_glyph(NULL, 1) == NULL);

  yguilib_sdl3_ttf_close_font(font);

  test_open_font_face();
  test_fallback();

  // Open font from memory
  FILE *f = fopen(FONT_PATH, "rb");
  assert(f != NULL);
  fseek(f, 0, SEEK_END);
  long file_size = ftell(f);
  assert(file_size > 0);
  fseek(f, 0, SEEK_SET);

  char *buffer = (char *)malloc((size_t)file_size);
  assert(buffer != NULL);
  size_t read_bytes = fread(buffer, 1, (size_t)file_size, f);
  assert(read_bytes == (size_t)file_size);
  fclose(f);

  yguilib_sdl3_ttf_Font *mem_font = yguilib_sdl3_ttf_open_font_from_mem(
    buffer,
    (size_t)file_size,
    14.0f
  );
  assert(mem_font != NULL);

  int mem_w = 0;
  int mem_h = 0;
  assert(
    yguilib_sdl3_ttf_get_text_size(mem_font, "Test", 4, &mem_w, &mem_h) == 0
  );
  assert(mem_w > 0 && mem_h > 0);

  // In-place dynamic resizing test
  int initial_height = yguilib_sdl3_ttf_get_font_height(mem_font);
  assert(initial_height > 0);
  assert(yguilib_sdl3_ttf_set_font_size(mem_font, 28.0f) == 0);
  int resized_height = yguilib_sdl3_ttf_get_font_height(mem_font);
  assert(resized_height > initial_height);

  int resized_w = 0;
  int resized_h = 0;
  assert(
    yguilib_sdl3_ttf_get_text_size(mem_font, "Test", 4, &resized_w, &resized_h)
      == 0
  );
  assert(resized_w > mem_w && resized_h > mem_h);

  // Invalid parameters
  assert(yguilib_sdl3_ttf_set_font_size(NULL, 16.0f) == -1);
  assert(yguilib_sdl3_ttf_set_font_size(mem_font, -1.0f) == -1);
  assert(yguilib_sdl3_ttf_set_font_size(mem_font, 0.0f) == -1);

  yguilib_sdl3_ttf_close_font(mem_font);
  free(buffer);

  yguilib_sdl3_ttf_quit();
  return 0;
}
