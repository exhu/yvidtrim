/**
 * Shader pipeline that draws a video frame from its plane textures
 * (RGBA, I420 or NV12) as a textured quad, converting YUV to RGB in the
 * fragment shader (`yuv.frag.glsl`, with the texture vertex shader).
 */
module yguilib.render.internal.yuv_pipeline;

package(yguilib.render):

import glad2.gles2;
import yguilib.internal.assets : texVertexShaderSource,
  yuvFragmentShaderSource;
import yguilib.render.internal.gl_util : ProgramMesh, ProgramTracker,
  Vec2UniformCache, uploadAndDrawDynamic;
import yguilib.render.internal.pipelines : TextureMode, TexturePipeline,
  TexturedQuad, Viewport, turnedQuadVertices;
import yguilib.video.frame : VideoPixelFormat, YuvMatrix, YuvRange,
  planeCount, planeSize;

/// Plane textures and color description of one presented frame.
struct YuvPlanes {
  /// Plane texture ids (unused planes are 0); plane 0 is non-zero.
  GLuint[3] ids;
  VideoPixelFormat format;
  YuvMatrix matrix;
  YuvRange range;
  /// Luma size in pixels (positive).
  int width;
  int height;
}

/**
 * YUV to RGB conversion: `rgb = mat * (yuv - offset)` with components
 * normalized to [0, 1]. `mat` is column-major (`mat[col * 3 + row]`), as
 * `glUniformMatrix3fv` expects with `transpose` false.
 */
struct YuvCoefficients {
  float[9] mat;
  float[3] offset;
}

/**
 * Draws video planes (see `YuvPlanes`) as a textured quad. Samplers use
 * texture units 0..2; the straight-alpha blend of `TexturePipeline` is
 * used.
 */
struct YuvPipeline {
  ProgramMesh mesh;
  GLint uResolutionLoc = -1;
  GLint uColorLoc = -1;
  GLint uLayoutLoc = -1;
  GLint uMatrixLoc = -1;
  GLint uOffsetLoc = -1;
  GLint uChromaScaleLoc = -1;

  /// `programs` (the renderer's program tracker) must outlive the pipeline.
  void initialize(ProgramTracker* programs) {
    assert(programs !is null);
    fPrograms = programs;
    mesh = ProgramMesh.vec4(texVertexShaderSource, yuvFragmentShaderSource);
    uResolutionLoc = mesh.uniform("uResolution\0");
    uColorLoc = mesh.uniform("uColor\0");
    uLayoutLoc = mesh.uniform("uLayout\0");
    uMatrixLoc = mesh.uniform("uYuvToRgb\0");
    uOffsetLoc = mesh.uniform("uOffset\0");
    uChromaScaleLoc = mesh.uniform("uChromaScale\0");
    fPrograms.use(mesh.program);
    glUniform1i(mesh.uniform("uY\0"), 0);
    glUniform1i(mesh.uniform("uU\0"), 1);
    glUniform1i(mesh.uniform("uV\0"), 2);
  }

  void destroy() {
    mesh.destroy();
    fMatrixEpoch = 0;
  }

  /**
   * Draws `q` sampling the planes of `p` with straight-alpha blending;
   * stencil state is left unchanged. Binds units 0..2 and afterwards
   * unbinds them, leaving unit 0 active. A zero plane 0 draws nothing.
   */
  void draw(
    in YuvPlanes p, in TexturedQuad q, int quarterTurns, in Viewport vp
  ) {
    if (p.ids[0] == 0 || p.width <= 0 || p.height <= 0) {
      return;
    }
    TexturePipeline.setupBlendForMode(TextureMode.straight);
    fPrograms.use(mesh.program);
    fResolution.upload(uResolutionLoc, vp.vw, vp.vh, fPrograms.getEpoch());
    glUniform4f(uColorLoc, q.color.r, q.color.g, q.color.b, q.color.a);
    glUniform1i(uLayoutLoc, layoutOf(p.format));
    uploadColorUniforms(p);

    const int planes = planeCount(p.format);
    foreach (i; 0 .. planes) {
      glActiveTexture(GL_TEXTURE0 + i);
      glBindTexture(GL_TEXTURE_2D, p.ids[i]);
    }
    const float[24] vertices =
      turnedQuadVertices(q.dest, q.uv, quarterTurns);
    uploadAndDrawDynamic(GL_TRIANGLES, mesh.va, vertices[], 6);
    foreach_reverse (i; 0 .. planes) {
      glActiveTexture(GL_TEXTURE0 + i);
      glBindTexture(GL_TEXTURE_2D, 0);
    }
  }

  /**
   * Conversion for matrix `m` and range `r` (pure). Limited range maps
   * Y from [16, 235] and chroma from [16, 240]; full range only centers
   * chroma at 128.
   */
  static YuvCoefficients yuvCoefficients(
    YuvMatrix m, YuvRange r
  ) nothrow @nogc pure @safe {
    float kr;
    float kb;
    final switch (m) {
      case YuvMatrix.bt601:
        kr = 0.299f;
        kb = 0.114f;
        break;
      case YuvMatrix.bt709:
        kr = 0.2126f;
        kb = 0.0722f;
        break;
      case YuvMatrix.bt2020:
        kr = 0.2627f;
        kb = 0.0593f;
        break;
    }
    const bool limited = r == YuvRange.limited;
    const float ys = limited ? 255.0f / 219.0f : 1.0f;
    const float cs = limited ? 255.0f / 224.0f : 1.0f;
    const float kg = 1.0f - kr - kb;
    const float[9] mat = [
      // column 0: Y
      ys, ys, ys,
      // column 1: U (Cb)
      0.0f, -2.0f * kb * (1.0f - kb) / kg * cs, 2.0f * (1.0f - kb) * cs,
      // column 2: V (Cr)
      2.0f * (1.0f - kr) * cs, -2.0f * kr * (1.0f - kr) / kg * cs, 0.0f,
    ];
    const float[3] offset = [
      limited ? 16.0f / 255.0f : 0.0f, 128.0f / 255.0f, 128.0f / 255.0f
    ];
    return YuvCoefficients(mat, offset);
  }

private:
  /// Uploads matrix, offset and chroma scale unless cached this epoch.
  void uploadColorUniforms(in YuvPlanes p) {
    float sx = 1.0f;
    float sy = 1.0f;
    if (p.format != VideoPixelFormat.rgba8) {
      const cs = planeSize(p.format, 1, p.width, p.height);
      sx = (p.width * 0.5f) / cs.width;
      sy = (p.height * 0.5f) / cs.height;
    }
    const uint epoch = fPrograms.getEpoch();
    if (epoch == fMatrixEpoch && p.matrix == fMatrix && p.range == fRange
        && sx == fChromaX && sy == fChromaY) {
      return;
    }
    const YuvCoefficients c = yuvCoefficients(p.matrix, p.range);
    glUniformMatrix3fv(uMatrixLoc, 1, GL_FALSE, c.mat.ptr);
    glUniform3f(uOffsetLoc, c.offset[0], c.offset[1], c.offset[2]);
    glUniform2f(uChromaScaleLoc, sx, sy);
    fMatrix = p.matrix;
    fRange = p.range;
    fChromaX = sx;
    fChromaY = sy;
    fMatrixEpoch = epoch;
  }

  /// `uLayout` value of `yuv.frag.glsl`.
  static int layoutOf(VideoPixelFormat f) nothrow @nogc pure @safe {
    final switch (f) {
      case VideoPixelFormat.rgba8:
        return 0;
      case VideoPixelFormat.i420:
        return 1;
      case VideoPixelFormat.nv12:
        return 2;
    }
  }

  ProgramTracker* fPrograms;
  Vec2UniformCache fResolution;
  /// Epoch of the cached color uniforms (0: none uploaded).
  uint fMatrixEpoch;
  YuvMatrix fMatrix;
  YuvRange fRange;
  float fChromaX = float.nan;
  float fChromaY = float.nan;
}

version (unittest) {
  /// `c` applied to 8-bit `y, u, v`, as 0..255 floats (unclamped).
  float[3] applyYuv(in YuvCoefficients c, int y, int u, int v) {
    const float[3] d = [y / 255.0f - c.offset[0], u / 255.0f - c.offset[1],
      v / 255.0f - c.offset[2]];
    float[3] rgb;
    foreach (row; 0 .. 3) {
      rgb[row] = 255.0f * (c.mat[row] * d[0] + c.mat[3 + row] * d[1]
        + c.mat[6 + row] * d[2]);
    }
    return rgb;
  }

  bool nearRgb(in float[3] rgb, float r, float g, float b, float tol) {
    import std.math : abs;

    return abs(rgb[0] - r) <= tol && abs(rgb[1] - g) <= tol
      && abs(rgb[2] - b) <= tol;
  }
}

// yuvCoefficients: limited and full range reference values (no GL).
unittest {
  alias coeffs = YuvPipeline.yuvCoefficients;
  const lim709 = coeffs(YuvMatrix.bt709, YuvRange.limited);
  assert(nearRgb(applyYuv(lim709, 235, 128, 128), 255, 255, 255, 0.5f));
  assert(nearRgb(applyYuv(lim709, 16, 128, 128), 0, 0, 0, 0.5f));
  // 100% red (Y=63, U=102, V=240) and 75% red (Y=51, U=109, V=212).
  assert(nearRgb(applyYuv(lim709, 63, 102, 240), 255, 0, 0, 2.0f));
  assert(nearRgb(applyYuv(lim709, 51, 109, 212), 191, 0, 0, 2.0f));

  const full601 = coeffs(YuvMatrix.bt601, YuvRange.full);
  assert(nearRgb(applyYuv(full601, 255, 128, 128), 255, 255, 255, 0.5f));
  assert(nearRgb(applyYuv(full601, 0, 128, 128), 0, 0, 0, 0.5f));
  // Full-range BT.601 red: Y=76, U=85, V=255; green: Y=150, U=44, V=21.
  assert(nearRgb(applyYuv(full601, 76, 85, 255), 255, 0, 0, 2.0f));
  assert(nearRgb(applyYuv(full601, 150, 44, 21), 0, 255, 0, 2.0f));
  assert(full601.offset[0] == 0.0f);

  const lim2020 = coeffs(YuvMatrix.bt2020, YuvRange.limited);
  assert(nearRgb(applyYuv(lim2020, 235, 128, 128), 255, 255, 255, 0.5f));
  // Column-major: Y column is uniform, U has no red term, V no blue.
  assert(lim2020.mat[0] == lim2020.mat[1] && lim2020.mat[1] == lim2020.mat[2]);
  assert(lim2020.mat[3] == 0.0f && lim2020.mat[8] == 0.0f);
}
