/**
 * Shader pipeline of the relief look: rounded rectangles with a gradient,
 * highlight or inner shadow, and their shaded outlines (`relief.frag.glsl`,
 * with the round rect vertex shader).
 */
module yguilib.render.internal.relief_pipeline;

package(yguilib.render):

import glad2.gles2;
import yguilib.internal.assets : reliefFragmentShaderSource,
  rrVertexShaderSource;
import yguilib.render.internal.gl_util : ProgramMesh, ProgramTracker,
  Vec2UniformCache, setupAlphaBlendState, uploadAndDrawDynamic;
import yguilib.render.internal.pipelines : quadVertices, Viewport;
import yguilib.render.render_types : ColorF, isFiniteRect, RectF, ReliefFill,
  ReliefShape;

/// Draws a `ReliefShape`.
struct ReliefPipeline {
  ProgramMesh mesh;
  GLint uResolutionLoc = -1;
  GLint uColorLoc = -1;
  GLint uHalfSizeLoc = -1;
  GLint uRadiusLoc = -1;
  GLint uLineWidthLoc = -1;
  GLint uInsetLoc = -1;
  GLint uPixelSizeLoc = -1;
  GLint uReliefLoc = -1;
  GLint uAxisLoc = -1;
  GLint uSpanLoc = -1;
  GLint uGradientLoc = -1;
  GLint uShadesLoc = -1;
  GLint uLineShadeLoc = -1;

  /// `programs` (the renderer's program tracker) must outlive the pipeline.
  void initialize(ProgramTracker* programs) {
    assert(programs !is null);
    fPrograms = programs;
    mesh = ProgramMesh.vec4(rrVertexShaderSource, reliefFragmentShaderSource);
    uResolutionLoc = mesh.uniform("uResolution\0");
    uColorLoc = mesh.uniform("uColor\0");
    uHalfSizeLoc = mesh.uniform("uHalfSize\0");
    uRadiusLoc = mesh.uniform("uRadius\0");
    uLineWidthLoc = mesh.uniform("uLineWidth\0");
    uInsetLoc = mesh.uniform("uInset\0");
    uPixelSizeLoc = mesh.uniform("uPixelSize\0");
    uReliefLoc = mesh.uniform("uRelief\0");
    uAxisLoc = mesh.uniform("uAxis\0");
    uSpanLoc = mesh.uniform("uSpan\0");
    uGradientLoc = mesh.uniform("uGradient\0");
    uShadesLoc = mesh.uniform("uShades\0");
    uLineShadeLoc = mesh.uniform("uLineShade\0");
  }

  void destroy() {
    mesh.destroy();
  }

  /// Draws `s` with alpha blending; an empty rect draws nothing.
  void draw(in ReliefShape s, in ColorF color, in Viewport vp) {
    import std.algorithm.comparison : clamp, min;

    const RectF rect = s.rect;
    if (!isFiniteRect(rect) || !(rect.width > 0.0f && rect.height > 0.0f)) {
      return;
    }
    const float halfW = rect.width * 0.5f;
    const float halfH = rect.height * 0.5f;
    const float px = vp.scale > 0.0f ? 1.0f / vp.scale : 1.0f;
    // Room for the anti-aliased edge.
    const float margin = px * 2.0f;
    const RectF dest = RectF(
      rect.x - margin, rect.y - margin,
      rect.width + margin * 2.0f, rect.height + margin * 2.0f
    );
    const RectF local = RectF(
      -halfW - margin, -halfH - margin, dest.width, dest.height
    );

    setupAlphaBlendState();
    fPrograms.use(mesh.program);
    fResolution.upload(uResolutionLoc, vp.vw, vp.vh, fPrograms.getEpoch());
    glUniform4f(uColorLoc, color.r, color.g, color.b, color.a);
    glUniform2f(uHalfSizeLoc, halfW, halfH);
    glUniform1f(uRadiusLoc, clamp(s.radius, 0.0f, min(halfW, halfH)));
    glUniform1f(uLineWidthLoc, s.lineWidth);
    glUniform1f(uInsetLoc, s.inset);
    glUniform1f(uPixelSizeLoc, px);
    glUniform1f(uReliefLoc, clamp(s.relief, -1.0f, 1.0f));
    const bool isAcross = s.fill == ReliefFill.horizontal ||
      s.fill == ReliefFill.horizontalFade;
    glUniform2f(uAxisLoc, isAcross ? 1.0f : 0.0f, isAcross ? 0.0f : 1.0f);
    const RectF span = s.gradientRect.width > 0.0f &&
      s.gradientRect.height > 0.0f ? s.gradientRect : rect;
    const float center = isAcross
      ? span.x + span.width * 0.5f - rect.x - halfW
      : span.y + span.height * 0.5f - rect.y - halfH;
    glUniform2f(
      uSpanLoc, center, (isAcross ? span.width : span.height) * 0.5f
    );
    glUniform1i(uGradientLoc, gradientModeFromFill(s.fill));
    glUniform4f(
      uShadesLoc, s.shades.light, s.shades.dark, s.shades.highlight,
      s.shades.innerShadow
    );
    glUniform1f(uLineShadeLoc, s.shades.border);

    const float[24] vertices = quadVertices(dest, local);
    uploadAndDrawDynamic(GL_TRIANGLES, mesh.va, vertices, 6);
  }

private:
  /// `uGradient` value of `relief.frag.glsl`.
  static int gradientModeFromFill(ReliefFill fill) nothrow @safe @nogc {
    final switch (fill) {
      case ReliefFill.none:
        return 0;
      case ReliefFill.vertical:
      case ReliefFill.horizontal:
        return 1;
      case ReliefFill.verticalFade:
      case ReliefFill.horizontalFade:
        return 2;
    }
  }

  ProgramTracker* fPrograms;
  Vec2UniformCache fResolution;
}
