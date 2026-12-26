/// Application state model for `yvidtrim`.
module yvidtrim.model;

import yguilib.model : VersionedModel;
import yguilib.render.render_types : PointF;
import yvidtrim.zoom : ZoomState;
import yvidtrim.media.geometry : FrameSize, PixelAspect, squarePixelSize;
import yvidtrim.reencode : AudioCodec, audioBitrateDefault,
  defaultAudioCodec, defaultVideoCodec, isAudioCodecAllowed,
  isQuarterTurn, isVideoCodecAllowed, ProresProfile, ReencodeContainer,
  RotateAngle, VideoCodec, videoQualityRange;
import yvidtrim.smartcut.runner : ExportStatus;

/// Active tab page in the Export Options dialog.
enum OptionsTab {
  basic,
  crop,
  scale,
  rotate,
  encode,
  appearance,
}

/// Active modal overlay shown over the main player window.
enum OverlayKind {
  none,
  help,
  info,
  jumpTo,
  options,
  exportLog,
  uiScale,
  /// Arrows and labels over the controls of the main window.
  tutorial,
}

/// Number of pages of the tutorial overlay.
enum size_t tutorialPageCount = 3;

/// Viewport UI chrome and overlay timecode visibility mode.
enum ViewportUiMode {
  full,
  videoOnly,
  videoTimeTopLeft,
  videoTimeBottomRight,
}

/// What the step buttons of the transport bar do (the keys are unaffected).
enum StepMode {
  frame,
  halfSpeed,
  second,
}

/// Pixel-space crop rectangle within the source video frame.
struct CropRect {
  int x;
  int y;
  int w;
  int h;

  /// True when the rectangle covers the entire `vw` x `vh` frame.
  bool isFullFrame(int vw, int vh) const nothrow @safe @nogc {
    return x == 0 && y == 0 && w == vw && h == vh;
  }

  /// Returns a copy clamped to `[0, vw - 1]`, `[0, vh - 1]`,
  /// `[1, vw - x]`, `[1, vh - y]`. Returns zero rect if `vw <= 0 || vh <= 0`.
  CropRect clampToVideo(int vw, int vh) const nothrow @safe @nogc {
    import std.algorithm : clamp;

    if (vw <= 0 || vh <= 0) {
      return CropRect(0, 0, 0, 0);
    }
    const int nx = clamp(x, 0, vw - 1);
    const int ny = clamp(y, 0, vh - 1);
    const int nw = clamp(w, 1, vw - nx);
    const int nh = clamp(h, 1, vh - ny);
    return CropRect(nx, ny, nw, nh);
  }

  /// True when either width or height is odd.
  bool hasOddDimensions() const nothrow @safe @nogc {
    return (w & 1) != 0 || (h & 1) != 0;
  }

  /// Returns a copy with width and height rounded up to even integers.
  CropRect proposedEvenSize() const nothrow @safe @nogc {
    return CropRect(x, y, roundUpEven(w), roundUpEven(h));
  }
}

/// Largest width or height a typed scale value is clamped to.
enum int maxScaleDimension = 16_384;

/// Dimension of the scale size.
enum ScaleAxis {
  w,
  h,
}

/// Pixel dimensions of a scaled video frame.
struct ScaleSize {
  int w;
  int h;

  /// True when either width or height is odd.
  bool hasOddDimensions() const nothrow @safe @nogc {
    return (w & 1) != 0 || (h & 1) != 0;
  }

  /// Returns a copy with width and height rounded up to even integers.
  ScaleSize proposedEvenSize() const nothrow @safe @nogc {
    return ScaleSize(roundUpEven(w), roundUpEven(h));
  }
}

/// Shared GUI state synchronized between `MainController` and `MainView`.
final class MainModel : VersionedModel {
  /// False when launched without a file until one is opened.
  bool hasMedia = true;
  bool hasVideo;
  bool hasAudio;
  bool playing;
  double speed = 0.0;
  long positionUs;
  long durationUs;
  long frameDurationUs = 40_000;
  long markInUs;
  long markOutUs;
  bool loopEnabled;
  bool muted;
  bool seekBusy;
  bool fullscreen;
  ViewportUiMode viewportUiMode = ViewportUiMode.full;
  /// Effect of the previous / next step buttons.
  StepMode stepMode = StepMode.frame;
  string filename;
  string fullPath;
  string statusMessage;

  OverlayKind activeOverlay = OverlayKind.none;
  /// Page of the tutorial overlay, 0 .. `tutorialPageCount - 1`.
  size_t tutorialPage = 0;
  OptionsTab optionsTab = OptionsTab.basic;
  string infoText;
  string helpText;
  /// Rejection note of the jump-to-timecode input; empty when none.
  string jumpError;
  ExportStatus exportStatus = ExportStatus.idle;
  string exportTitle;
  string exportStepTitle;
  double exportProgress = 0.0;
  string exportProgressText;
  bool exportFinished;
  /// True while interactive crop selection mode is active on the viewport.
  bool cropSelectionActive;
  /// True while the viewport shows the video as exported.
  bool previewActive;
  /// Zoom and pan of the video viewport.
  ZoomState zoom;
  /// Size of the video viewport in logical units (0 until laid out).
  PointF viewportSize = PointF(0.0f, 0.0f);
  /// Physical pixels per logical unit.
  float pixelScaling = 1.0f;
  /// User UI scaling on top of the display scaling, in percent.
  int uiScalePercent = 100;
}

/// Export options state synchronized across `yvidtrim` views and controllers.
final class OptionsModel : VersionedModel {
  /// When true (default), exported video keeps audio tracks; when false,
  /// audio tracks are omitted via ffmpeg `-an`.
  bool keepAudio = true;
  /// When true, the Export button dumps the plan to stdout instead of
  /// exporting (the keyboard shortcuts are unaffected).
  bool exportButtonDumpsPlan;
  /// When true, export re-encodes with ffmpeg's defaults into
  /// `reencodeContainer`; when false (default), export is a smart cut.
  bool reencode;
  /// When true, a re-encoded export stream-copies the source audio.
  bool copyAudio;
  /// When true, a re-encoded export explicitly passes `videoCodec` flags.
  bool videoCodecEnabled;
  VideoCodec videoCodec = VideoCodec.x264;
  int videoCrf = 23;
  ProresProfile proresProfile = ProresProfile.lt;
  /// When true, a re-encoded export explicitly passes `audioCodec` flags.
  bool audioCodecEnabled;
  AudioCodec audioCodec = AudioCodec.aac;
  int audioBitrateKbps = 128;
  /// Configured output directory (used when `useOutputDir` is true).
  string outputDir;
  /// When true, export and saveFrame use `outputDir` unless CLI overrides.
  bool useOutputDir;
  ReencodeContainer reencodeContainer = ReencodeContainer.mp4;
  /// When true, re-encode export crops video to `cropRect`.
  bool cropEnabled;
  CropRect cropRect;
  int sourceWidth;
  int sourceHeight;
  /// Pixel shape of the source; `sourceWidth/Height` and crop are upright
  /// stored pixels.
  PixelAspect sourceSar;
  /// When true, appends an even-dimension pad filter after `crop`.
  bool cropPadEven;
  /// When true, re-encode export scales the (cropped) video to
  /// `outputScaleSize`.
  bool scaleEnabled;
  /// When true (default), the dimension other than `scaleDriver` follows the
  /// aspect ratio of `inputScaleSize`.
  bool scaleKeepAspect = true;
  /// When true, appends an even-dimension pad filter after `scale`.
  bool scalePadEven;
  /// Typed scale width; 0 follows the input size.
  int scaleW;
  /// Typed scale height; 0 follows the input size.
  int scaleH;
  /// Last typed dimension, which leads while `scaleKeepAspect` is set.
  ScaleAxis scaleDriver = ScaleAxis.w;
  /// When true, re-encode export mirrors the video left to right.
  bool flipHorizontal;
  /// When true, re-encode export mirrors the video top to bottom.
  bool flipVertical;
  /// When true, re-encode export turns the (cropped) video by `rotateAngle`.
  bool rotateEnabled;
  RotateAngle rotateAngle = RotateAngle.cw90;

  /// True when the chosen options cannot be exported by a smart cut.
  bool requiresReencode() const nothrow @safe @nogc {
    return reencode || cropEnabled || scaleEnabled || flipHorizontal
      || flipVertical || rotateEnabled;
  }

  /// Replaces codecs not valid for `reencodeContainer` with its defaults.
  void normalizeCodecsForContainer() pure nothrow @safe @nogc {
    if (!isVideoCodecAllowed(reencodeContainer, videoCodec)) {
      videoCodec = defaultVideoCodec(reencodeContainer);
      const q = videoQualityRange(videoCodec);
      if (q.hasCrf) {
        videoCrf = q.defaultCrf;
      }
    }
    if (!isAudioCodecAllowed(reencodeContainer, audioCodec)) {
      audioCodec = defaultAudioCodec(reencodeContainer);
      const int kbps = audioBitrateDefault(audioCodec);
      if (kbps > 0) {
        audioBitrateKbps = kbps;
      }
    }
  }

  /// True when the enabled rotation swaps width and height.
  bool isTurnedSideways() const nothrow @safe @nogc {
    return rotateEnabled && isQuarterTurn(rotateAngle);
  }

  /// Frame size entering the scale filter: the crop size or the source size,
  /// turned by the rotation.
  ScaleSize inputScaleSize() const nothrow @safe @nogc {
    const ScaleSize size = cropEnabled
      ? ScaleSize(cropRect.w, cropRect.h)
      : ScaleSize(sourceWidth, sourceHeight);
    return isTurnedSideways() ? ScaleSize(size.h, size.w) : size;
  }

  /// Pixel shape of the frame entering the scale filter.
  PixelAspect inputScaleSar() const nothrow @safe @nogc {
    return isTurnedSideways() ? sourceSar.inverted() : sourceSar;
  }

  /// Frame size the scale filter produces from `inputScaleSize`, in square
  /// pixels: untyped dimensions follow the display size of the input.
  ScaleSize outputScaleSize() const nothrow @safe @nogc {
    const ScaleSize input = inputScaleSize();
    const PixelAspect sar = inputScaleSar();
    const FrameSize shown = squarePixelSize(FrameSize(input.w, input.h), sar);
    if (!scaleKeepAspect) {
      return ScaleSize(
        scaleW > 0 ? scaleW : shown.w, scaleH > 0 ? scaleH : shown.h
      );
    }
    const bool byWidth = scaleDriver == ScaleAxis.w;
    const int typed = byWidth ? scaleW : scaleH;
    if (typed <= 0 || input.w <= 0 || input.h <= 0) {
      return ScaleSize(shown.w, shown.h);
    }
    // Display aspect of the input: `aspectW : aspectH`.
    const long aspectW = cast(long) input.w * sar.num;
    const long aspectH = cast(long) input.h * sar.den;
    return byWidth
      ? ScaleSize(typed, proportionalDimension(typed, aspectH, aspectW))
      : ScaleSize(proportionalDimension(typed, aspectW, aspectH), typed);
  }

  /// Applies `value` (at least 1, clamped to `maxScaleDimension`) typed into
  /// the `axis` field. Without `scaleKeepAspect` the other one stays as is.
  void setScaleDimension(ScaleAxis axis, int value) nothrow @safe @nogc {
    import std.algorithm : clamp;

    if (!scaleKeepAspect) {
      freezeScaleSize();
    }
    const int clamped = clamp(value, 1, maxScaleDimension);
    if (axis == ScaleAxis.w) {
      scaleW = clamped;
    } else {
      scaleH = clamped;
    }
    scaleDriver = axis;
  }

  /// Sets `scaleKeepAspect`; clearing it keeps the current output size.
  void setScaleKeepAspect(bool keep) nothrow @safe @nogc {
    if (!keep) {
      freezeScaleSize();
    }
    scaleKeepAspect = keep;
  }

private:

  void freezeScaleSize() nothrow @safe @nogc {
    const ScaleSize size = outputScaleSize();
    scaleW = size.w;
    scaleH = size.h;
  }
}

private:

int roundUpEven(int v) nothrow @safe @nogc {
  if (v <= 0) {
    return 0;
  }
  if (v >= int.max) {
    return int.max - 1;
  }
  return (v + 1) & ~1;
}

/// `value * num / den` rounded, within `[1, maxScaleDimension]`.
int proportionalDimension(
  int value, long num, long den
) nothrow @safe @nogc {
  import std.algorithm : clamp;

  const long scaled = (value * num + den / 2) / den;
  return cast(int) clamp(scaled, 1L, cast(long) maxScaleDimension);
}

unittest {
  auto opts = new OptionsModel();
  opts.sourceWidth = 1920;
  opts.sourceHeight = 1080;
  assert(!opts.scaleEnabled && opts.scaleKeepAspect && !opts.scalePadEven);
  assert(opts.outputScaleSize() == ScaleSize(1920, 1080));

  // Either typed dimension leads; the other follows the source aspect.
  opts.setScaleDimension(ScaleAxis.w, 1280);
  assert(opts.outputScaleSize() == ScaleSize(1280, 720));
  opts.setScaleDimension(ScaleAxis.h, 480);
  assert(opts.outputScaleSize() == ScaleSize(853, 480));

  // With Crop on, the crop rectangle gives the aspect, also after changes.
  opts.cropEnabled = true;
  opts.cropRect = CropRect(0, 0, 500, 500);
  assert(opts.outputScaleSize() == ScaleSize(480, 480));
  opts.cropRect = CropRect(0, 0, 400, 200);
  assert(opts.outputScaleSize() == ScaleSize(960, 480));

  // Without aspect both are fixed; turning it back on follows the driver.
  opts.setScaleKeepAspect(false);
  opts.cropEnabled = false;
  assert(opts.outputScaleSize() == ScaleSize(960, 480));
  opts.setScaleDimension(ScaleAxis.w, 101);
  assert(opts.outputScaleSize() == ScaleSize(101, 480));
  opts.setScaleKeepAspect(true);
  assert(opts.outputScaleSize() == ScaleSize(101, 57));

  opts.setScaleDimension(ScaleAxis.h, 1_000_000);
  assert(opts.outputScaleSize()
    == ScaleSize(maxScaleDimension, maxScaleDimension));
  opts.setScaleDimension(ScaleAxis.w, 0);
  assert(opts.outputScaleSize() == ScaleSize(1, 1));

  assert(ScaleSize(101, 57).hasOddDimensions());
  assert(ScaleSize(101, 57).proposedEvenSize() == ScaleSize(102, 58));
  assert(!ScaleSize(102, 58).hasOddDimensions());
}

unittest {
  // Anamorphic source: the output keeps the display aspect in square pixels.
  auto opts = new OptionsModel();
  opts.sourceWidth = 720;
  opts.sourceHeight = 576;
  opts.sourceSar = PixelAspect(16, 15);
  assert(opts.outputScaleSize() == ScaleSize(768, 576));
  opts.setScaleDimension(ScaleAxis.w, 384);
  assert(opts.outputScaleSize() == ScaleSize(384, 288));
  opts.setScaleDimension(ScaleAxis.h, 576);
  assert(opts.outputScaleSize() == ScaleSize(768, 576));
  opts.cropEnabled = true;
  opts.cropRect = CropRect(0, 0, 360, 576);
  assert(opts.outputScaleSize() == ScaleSize(384, 576));

  // Without aspect, the untyped dimension takes the display size.
  auto free = new OptionsModel();
  free.sourceWidth = 720;
  free.sourceHeight = 576;
  free.sourceSar = PixelAspect(16, 15);
  free.scaleKeepAspect = false;
  free.scaleH = 100;
  assert(free.outputScaleSize() == ScaleSize(768, 100));
}

unittest {
  // A quarter turn swaps the frame entering the scale, with its pixel shape.
  auto opts = new OptionsModel();
  opts.sourceWidth = 720;
  opts.sourceHeight = 576;
  opts.sourceSar = PixelAspect(16, 15);
  assert(!opts.requiresReencode());
  opts.rotateEnabled = true;
  assert(opts.requiresReencode());
  assert(opts.inputScaleSize() == ScaleSize(576, 720));
  assert(opts.outputScaleSize() == ScaleSize(576, 768));
  opts.setScaleDimension(ScaleAxis.w, 288);
  assert(opts.outputScaleSize() == ScaleSize(288, 384));
  opts.rotateAngle = RotateAngle.ccw90;
  assert(opts.outputScaleSize() == ScaleSize(288, 384));
  opts.rotateAngle = RotateAngle.half180;
  assert(opts.outputScaleSize() == ScaleSize(288, 216));

  auto flipped = new OptionsModel();
  flipped.flipHorizontal = true;
  assert(flipped.requiresReencode());
  flipped.flipHorizontal = false;
  flipped.flipVertical = true;
  assert(flipped.requiresReencode());
}

unittest {
  const full = CropRect(0, 0, 1920, 1080);
  assert(full.isFullFrame(1920, 1080));
  assert(!full.isFullFrame(1280, 720));
  assert(!full.hasOddDimensions());
  assert(full.proposedEvenSize() == full);

  const odd = CropRect(10, 20, 101, 203);
  assert(odd.hasOddDimensions());
  assert(odd.proposedEvenSize() == CropRect(10, 20, 102, 204));
  assert(CropRect(0, 0, 1, 2).hasOddDimensions());
  assert(CropRect(0, 0, 2, 1).hasOddDimensions());
  assert(CropRect(0, 0, 0, 0).proposedEvenSize() == CropRect(0, 0, 0, 0));

  assert(CropRect(-5, -10, 5000, 5000).clampToVideo(1920, 1080)
    == CropRect(0, 0, 1920, 1080));
  assert(CropRect(2000, 1200, 0, -3).clampToVideo(1920, 1080)
    == CropRect(1919, 1079, 1, 1));
  assert(CropRect(100, 100, 200, 200).clampToVideo(0, 1080)
    == CropRect(0, 0, 0, 0));

  auto opts = new OptionsModel();
  assert(!opts.cropEnabled);
  assert(!opts.cropPadEven);
  assert(opts.sourceWidth == 0 && opts.sourceHeight == 0);
  auto main = new MainModel();
  assert(!main.cropSelectionActive);
  assert(main.optionsTab == OptionsTab.basic);
}

unittest {
  auto opts = new OptionsModel();
  assert(!opts.videoCodecEnabled && !opts.audioCodecEnabled);
  assert(opts.videoCodec == VideoCodec.x264 && opts.videoCrf == 23);
  assert(opts.proresProfile == ProresProfile.lt);
  assert(opts.audioCodec == AudioCodec.aac && opts.audioBitrateKbps == 128);

  opts.reencodeContainer = ReencodeContainer.mkv;
  opts.normalizeCodecsForContainer();
  assert(opts.videoCodec == VideoCodec.av1 && opts.videoCrf == 31);
  assert(opts.audioCodec == AudioCodec.opus && opts.audioBitrateKbps == 96);

  opts.reencodeContainer = ReencodeContainer.mov;
  opts.normalizeCodecsForContainer();
  assert(opts.videoCodec == VideoCodec.prores);
  assert(opts.audioCodec == AudioCodec.pcm);

  opts.reencodeContainer = ReencodeContainer.mp4;
  opts.normalizeCodecsForContainer();
  assert(opts.videoCodec == VideoCodec.x264 && opts.videoCrf == 23);
  assert(opts.audioCodec == AudioCodec.aac && opts.audioBitrateKbps == 128);
}
