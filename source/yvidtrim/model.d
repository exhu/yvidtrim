/// Application state model for `yvidtrim`.
module yvidtrim.model;

import yguilib.model : VersionedModel;
import yvidtrim.reencode : ReencodeContainer;
import yvidtrim.smartcut.runner : ExportStatus;

/// Active tab page in the Export Options dialog.
enum OptionsTab {
  basic,
  crop,
}

/// Active modal overlay shown over the main player window.
enum OverlayKind {
  none,
  help,
  info,
  jumpTo,
  options,
  exportLog,
}

/// Viewport UI chrome and overlay timecode visibility mode.
enum ViewportUiMode {
  full,
  videoOnly,
  videoTimeTopLeft,
  videoTimeBottomRight,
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

private:

  static int roundUpEven(int v) nothrow @safe @nogc {
    if (v <= 0) {
      return 0;
    }
    if (v >= int.max) {
      return int.max - 1;
    }
    return (v + 1) & ~1;
  }
}

/// Shared GUI state synchronized between `MainController` and `MainView`.
final class MainModel : VersionedModel {
  bool hasVideo;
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
  string filename;
  string fullPath;
  string statusMessage;

  OverlayKind activeOverlay = OverlayKind.none;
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
}

/// Export options state synchronized across `yvidtrim` views and controllers.
final class OptionsModel : VersionedModel {
  /// When true (default), exported video keeps audio tracks; when false,
  /// audio tracks are omitted via ffmpeg `-an`.
  bool keepAudio = true;
  /// When true, export re-encodes with ffmpeg's defaults into
  /// `reencodeContainer`; when false (default), export is a smart cut.
  bool reencode;
  ReencodeContainer reencodeContainer = ReencodeContainer.mp4;
  /// When true, re-encode export crops video to `cropRect`.
  bool cropEnabled;
  CropRect cropRect;
  int sourceWidth;
  int sourceHeight;
  /// When true, appends an even-dimension pad filter after `crop`.
  bool cropPadEven;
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
