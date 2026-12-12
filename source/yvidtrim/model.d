/// Application state model for `yvidtrim`.
module yvidtrim.model;

import yguilib.model : VersionedModel;
import yvidtrim.reencode : ReencodeContainer;
import yvidtrim.smartcut.runner : ExportStatus;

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
}
