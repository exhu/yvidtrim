/// Signed distance of `p` to a box of half size `b` with corner radius `r`,
/// centered at the origin; negative inside.
float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}
