/// Application state model for `yvidtrim`.
module yvidtrim.model;

import yguilib.model : VersionedModel;
import yvidtrim.smartcut.runner : ExportStatus;

/// Active modal overlay shown over the main player window.
enum OverlayKind {
  none,
  help,
  info,
  jumpTo,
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
