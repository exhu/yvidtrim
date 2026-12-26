/**
 * Shaded rounded rectangle of the relief look, lit from the top (or from the
 * left with `uAxis` = x). `uRelief` in [-1, 1] scales the shading: raised
 * above 0, sunken below. Pairs with `roundrect.vert.glsl`.
 *
 * Fill mode (`uLineWidth` 0), raised: a gradient with the plain color in the
 * middle, and a highlight line `uInset` inside the edge. Sunken: the plain
 * color with a shadow along the lit edge and the sides.
 * Outline mode: the line darkens away from the light, or towards it if sunken.
 */
uniform vec4 uColor;
uniform vec2 uHalfSize;
uniform float uRadius;
uniform float uLineWidth;
uniform float uInset;     // border width covering the edge of a fill
uniform float uPixelSize; // 1.0 / totalScaling
uniform float uRelief;
uniform vec2 uAxis;       // direction of the light: (0, 1) or (1, 0)
uniform vec2 uSpan;       // center and half length of the gradient on uAxis
// 0 = edges only, 1 = light to dark, 2 = light fading to the plain color
uniform int uGradient;
uniform vec4 uShades;     // gradient light, gradient dark, highlight, shadow
uniform float uLineShade;

in vec2 vLocalPos;
out vec4 fragColor;

const float highlightWidth = 1.0;
const float shadowSize = 3.0;

/// Coverage of the inside of a shape; square shapes keep crisp edges.
float insideFromDistance(float d) {
  if (uRadius > 0.0) {
    float aa = uPixelSize * 0.5;
    return 1.0 - smoothstep(-aa, aa, d);
  }
  return clamp(0.5 - d / uPixelSize, 0.0, 1.0);
}

/// Outward direction at the edge nearest to `p`.
vec2 edgeNormal(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  vec2 n;
  if (q.x > 0.0 && q.y > 0.0) {
    n = normalize(q);
  } else {
    n = q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
  }
  return n * sign(p);
}

vec3 shadeFace(vec3 color, float t) {
  vec2 b = max(uHalfSize - uInset, vec2(0.0));
  float r = max(uRadius - uInset, 0.0);
  if (uRelief < 0.0) {
    float d = sdRoundBox(vLocalPos - uAxis * shadowSize * 0.5, b, r);
    float depth = clamp(1.0 + (d - shadowSize * 0.5) / shadowSize, 0.0, 1.0);
    return mix(color, vec3(0.0), depth * depth * uShades.w * -uRelief);
  }
  if (uGradient == 2) {
    color = mix(color, vec3(1.0), (0.5 - 0.5 * t) * uShades.x * uRelief);
  } else if (uGradient == 1) {
    color = t < 0.0
      ? mix(color, vec3(1.0), -t * uShades.x * uRelief)
      : mix(color, vec3(0.0), t * uShades.y * uRelief);
  }
  float d = sdRoundBox(vLocalPos, b, r);
  float line = clamp(0.5 - d / uPixelSize, 0.0, 1.0)
    * clamp(0.5 + (d + highlightWidth) / uPixelSize, 0.0, 1.0);
  float lit = 0.5 - 0.5 * dot(edgeNormal(vLocalPos, b, r), uAxis);
  return mix(color, vec3(1.0), line * lit * uShades.z * uRelief);
}

void main() {
  float d = sdRoundBox(vLocalPos, uHalfSize, uRadius);
  float alpha = insideFromDistance(d);
  // -1 at the lit edge, 1 at the opposite one.
  float t = clamp(
    (dot(vLocalPos, uAxis) - uSpan.x) / max(uSpan.y, 0.0001), -1.0, 1.0
  );
  vec3 color = uColor.rgb;
  if (uLineWidth > 0.0) {
    alpha -= insideFromDistance(d + uLineWidth);
    float shade = 0.5 + 0.5 * t * sign(uRelief);
    color = mix(color, vec3(0.0), shade * uLineShade * abs(uRelief));
  } else {
    color = shadeFace(color, t);
  }
  if (alpha <= 0.0) {
    discard;
  }
  fragColor = vec4(color, uColor.a * alpha);
}
