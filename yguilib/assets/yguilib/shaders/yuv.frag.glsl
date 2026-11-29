#version 300 es

precision highp float;

// Video planes: rgba uses uY only; i420 samples Y, U, V from the red
// channel of uY, uU, uV; nv12 samples U, V from uU.rg.
uniform sampler2D uY;
uniform sampler2D uU;
uniform sampler2D uV;
// 0 rgba, 1 i420, 2 nv12
uniform int uLayout;
// YUV to RGB (column-major) applied to (yuv - uOffset)
uniform mat3 uYuvToRgb;
uniform vec3 uOffset;
// Luma texcoord to chroma texcoord scale (odd sizes round chroma up)
uniform vec2 uChromaScale;
uniform vec4 uColor;
in vec2 vTexCoord;
out vec4 fragColor;

void main() {
  if (uLayout == 0) {
    fragColor = texture(uY, vTexCoord) * uColor;
    return;
  }
  vec2 c = vTexCoord * uChromaScale;
  vec3 yuv;
  yuv.x = texture(uY, vTexCoord).r;
  if (uLayout == 1) {
    yuv.y = texture(uU, c).r;
    yuv.z = texture(uV, c).r;
  } else {
    yuv.yz = texture(uU, c).rg;
  }
  vec3 rgb = clamp(uYuvToRgb * (yuv - uOffset), 0.0, 1.0);
  fragColor = vec4(rgb, 1.0) * uColor;
}
