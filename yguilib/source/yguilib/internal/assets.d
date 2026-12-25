/// assets of implementation details of the rendering pipeline
/// or other systems belong to this package
module yguilib.internal.assets;

package(yguilib):

/// Default UI font data (TTF), used when no font is given explicitly.
immutable string defaultTtfFontData =
  import("yguilib/fonts/GoogleSansCode-Regular.ttf");
/**
 * Common start of every vertex shader: `#version` (must come first) and
 * the shared `logicToClip` helper. Vertex shader files omit `#version`.
 */
enum string vertPrelude = "#version 300 es\n"
  ~ import("yguilib/shaders/common/logic_to_clip.glsl");

/// Common start of the fragment shaders using `sdRoundBox`; their files omit
/// `#version` and the precision.
enum string roundBoxFragPrelude =
  "#version 300 es\nprecision highp float;\n"
  ~ import("yguilib/shaders/common/round_box.glsl");

enum string colorVertexShaderSource =
  vertPrelude ~ import("yguilib/shaders/color.vert.glsl");
enum string colorFragmentShaderSource =
  import("yguilib/shaders/color.frag.glsl");

enum string texVertexShaderSource =
  vertPrelude ~ import("yguilib/shaders/texture.vert.glsl");
enum string texFragmentShaderSource =
  import("yguilib/shaders/texture.frag.glsl");

/// Video plane sampling and YUV to RGB; pairs with the texture vertex shader.
enum string yuvFragmentShaderSource =
  import("yguilib/shaders/yuv.frag.glsl");

enum string textVertexShaderSource =
  vertPrelude ~ import("yguilib/shaders/text.vert.glsl");
enum string textFragmentShaderSource =
  import("yguilib/shaders/text.frag.glsl");

enum string rrVertexShaderSource =
  vertPrelude ~ import("yguilib/shaders/roundrect.vert.glsl");
enum string rrFragmentShaderSource =
  roundBoxFragPrelude ~ import("yguilib/shaders/roundrect.frag.glsl");

/// Relief look; pairs with the round rect vertex shader.
enum string reliefFragmentShaderSource =
  roundBoxFragPrelude ~ import("yguilib/shaders/relief.frag.glsl");

enum string paintVertexShaderSource =
  vertPrelude ~ import("yguilib/shaders/paint.vert.glsl");
enum string paintFragmentShaderSource =
  import("yguilib/shaders/paint.frag.glsl");

enum string blurFragmentShaderSource =
  import("yguilib/shaders/blur.frag.glsl");

enum string patternFragmentShaderSource =
  import("yguilib/shaders/pattern.frag.glsl");

/// Vertex shader of the alpha-masked gradient/pattern program variants.
enum string paintMaskVertexShaderSource =
  vertPrelude ~ import("yguilib/shaders/paint_mask.vert.glsl");

/**
 * `fragSource` with `#define MASK 1` after its `#version` line, selecting
 * the alpha-mask variant of `paint.frag.glsl` and `pattern.frag.glsl`.
 */
template withMaskDefine(string fragSource) {
  static assert(
    fragSource.length >= "#version 300 es\n".length &&
      fragSource[0 .. "#version 300 es\n".length] == "#version 300 es\n",
    "Fragment shader must start with '#version 300 es\\n'"
  );
  enum string withMaskDefine =
    "#version 300 es\n#define MASK 1\n"
    ~ fragSource["#version 300 es\n".length .. $];
}
