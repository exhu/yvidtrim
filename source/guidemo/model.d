/**
 * model.d - State model for guidemo application.
 */
module guidemo.model;

import yguilib.controls.message_box : MessageBoxButtons, MessageBoxIcon;
import yguilib.model : VersionedModel;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.layout_comp : AlignItems, FlexDirection, FlexWrap,
  JustifyContent;
import yguilib.widgets.video_comp : VideoFit;

/// Canonical order of demo pages in guidemo.
enum DemoPage : size_t {
  layoutPainter,
  textLabel,
  button,
  buttonSystem,
  tabControl,
  scrollbars,
  virtList,
  knob,
  simpleButton,
  canvas,
  gamepad,
  video,
  textEdit,
  popupMenu,
  dialogs,
  inputModes,
  messageBox,
  fileDialogs,
}

/// Display metadata for a single guidemo page.
struct DemoPageMeta {
  string tabTitle;
  string statusTitle;
}

/// Ordered metadata table indexed by DemoPage.
immutable DemoPageMeta[DemoPage.max + 1] demoPages = [
  DemoPage.layoutPainter: DemoPageMeta("Layout & Paint", "Layout"),
  DemoPage.textLabel: DemoPageMeta("TextLabel Demo", "TextLabel"),
  DemoPage.button: DemoPageMeta("Hover (Ctrl)", "Hover Buttons"),
  DemoPage.buttonSystem: DemoPageMeta("Hover (System)", "Hover System"),
  DemoPage.tabControl: DemoPageMeta("TabControl", "TabControl"),
  DemoPage.scrollbars: DemoPageMeta("Scrollbars", "Scrollbars"),
  DemoPage.virtList: DemoPageMeta("VirtList", "VirtList"),
  DemoPage.knob: DemoPageMeta("Knob (Lock)", "Knob"),
  DemoPage.simpleButton: DemoPageMeta("Button", "Button"),
  DemoPage.canvas: DemoPageMeta("Canvas", "Canvas"),
  DemoPage.gamepad: DemoPageMeta("Gamepad", "Gamepad"),
  DemoPage.video: DemoPageMeta("Video", "Video playback"),
  DemoPage.textEdit: DemoPageMeta("Text Edit", "Text Edit"),
  DemoPage.popupMenu: DemoPageMeta("Popup Menu", "Popup Menu"),
  DemoPage.dialogs: DemoPageMeta("Dialogs", "Dialogs"),
  DemoPage.inputModes: DemoPageMeta("Input Modes", "Input Modes"),
  DemoPage.messageBox: DemoPageMeta("Message Box", "Message Box"),
  DemoPage.fileDialogs: DemoPageMeta("File Dialogs", "File Dialogs"),
];

/// Model holding shared global state for the demo.
final class DemoModel : VersionedModel {
  size_t activePage = 0;
  /// Label of the debug draw mode cycled via Alt+F12 (`DebugDrawState`).
  string debugDrawLabel = "off";
  bool quitRequested = false;
  string statusText = "";
}

/// Model holding Page 1 (Layout & Painter) state.
final class LayoutPainterPageModel : VersionedModel {
  JustifyContent justify = JustifyContent.start;
  AlignItems alignItems = AlignItems.stretch;
  FlexDirection direction = FlexDirection.row;
  FlexWrap wrap = FlexWrap.nowrap;
  float gap = 8.0f;
  bool child2Visible = true;
  size_t textSampleIndex = 0;
  float alphaValue = 0.2f;
}

/// Model holding Page 2 (TextLabel Playground) state.
final class TextLabelPageModel : VersionedModel {
  bool labelMultiline = true;
  bool labelEllipsis = true;
  TextLabel.Alignment labelAlignment = TextLabel.Alignment.left;
  size_t labelSampleIndex = 0;
}

/// Model holding Page 3 (Hover Button Showcase) state.
final class ButtonPageModel : VersionedModel {
  size_t buttonClickCount = 0;
}

/// Model holding Page 4 (Hover System Showcase) state.
final class ButtonSystemPageModel : VersionedModel {
  size_t buttonClickCount = 0;
}

/// Model holding Page 5 (TabControl Showcase) state.
final class TabControlPageModel : VersionedModel {
  size_t subTab = 0;
  size_t verticalTab = 0;
  size_t dynamicTab = 0;
  size_t dynamicTabCount = 6;
  float viewportWidth = 580.0f;
  string lastEventName = "none";
  size_t lastEventIndex = 0;
}

/// Model holding Page 6 (Scrollbars Showcase) state.
final class ScrollbarsPageModel : VersionedModel {
  long hScroll = 0;
  long vScroll = 0;
  long liveValue = 250;
  size_t liveEventCount = 0;
  long releaseValue = 250;
  size_t releaseEventCount = 0;
  long jumpValue = 250;
  size_t jumpEventCount = 0;
  long playgroundValue = 200;
  float playgroundBarWidth = 570.0f;
}

/// Model holding Page 7 (VirtList Showcase) state.
final class VirtListPageModel : VersionedModel {
  size_t vItemsCount = 10000;
  size_t vFirstVisible = 0;
  size_t vVisibleCount = 0;
  size_t vActiveWidgets = 0;
  size_t vPooledWidgets = 0;
  size_t hItemsCount = 1200;
  size_t hFirstVisible = 0;
  size_t hVisibleCount = 0;
  size_t hActiveWidgets = 0;
  size_t hPooledWidgets = 0;
  size_t recycledStopsCount = 0;
  size_t activeVideosCount = 0;
  /// Horizontal VirtList viewport width in pixels (set by the controller).
  float hViewportWidth = 583.0f;
}

/// Model holding Page 8 (Knob / cursor lock showcase) state.
final class KnobPageModel : VersionedModel {
  float value = 0.0f;
  bool dragging = false;
}

/// Model holding Page 9 (plain push Button showcase) state.
final class SimpleButtonPageModel : VersionedModel {
  size_t clickCount = 0;
  bool targetEnabled = true;
  string lastAction = "none";
}

/// Model holding Page 10 (Canvas 2D API showcase) state.
final class CanvasPageModel : VersionedModel {
  /// Animated line dash offset in pixels.
  float dashOffset = 0.0f;
  /// Animated rotation of the transforms demo shape in radians.
  float rotation = 0.0f;
  /// Whether the dash/rotation animation timer runs.
  bool animating = true;
  /// Section shown in slot 7, cycled with [I].
  CanvasSlot7 slot7 = CanvasSlot7.images;
  /// Blur radius of the hard (initially blur 0) shadow, cycled with [S].
  int hardShadowBlur = 0;
  /// Incremented by each [P] request to save the offscreen image.
  uint offscreenSaveSerial = 0;
  /// PNG path for the latest offscreen save request.
  string offscreenSavePath;
}

/// Canvas page sections sharing slot 7, in [I] cycle order.
enum CanvasSlot7 {
  interop,
  images,
  offscreen,
  patterns,
  text,
}

/// Model holding Page 11 (Gamepad Canvas 2D showcase) state.
final class GamepadPageModel : VersionedModel {}

/// Model holding Page 12 (video playback showcase) state.
final class VideoPageModel : VersionedModel {
  /// True while the clock runs.
  bool playing = false;
  /// Pts of the shown frame (or the seek target) in microseconds.
  long positionUs = 0;
  /// Stream duration in microseconds.
  long durationUs = 60_000_000;
  /// Frames per second of the synthetic stream.
  int fps = 25;
  /// Queue generation of the last seek; older presented events are stale.
  uint pendingGeneration = 0;
  /// True while the progress scrollbar thumb is dragged.
  bool dragging = false;
  /// True when playback was paused by a drag and resumes when it ends.
  bool resumeAfterDrag = false;
  /// True once the producer reported the end of the stream for
  /// `pendingGeneration`; playback pauses at the last frame.
  bool endOfStream = false;
  /// Fit of the mirror view, cycled with [C].
  VideoFit mirrorFit = VideoFit.cover;
}

/// Model holding Page 13 (single-line text edit showcase) state.
final class TextEditPageModel : VersionedModel {
  /// Description of the last handled text edit event.
  string lastEvent = "none";
  /// Number of accepted commits.
  uint accepted = 0;
  /// Number of rejected commits.
  uint rejected = 0;
}

/// Model holding Page 14 (popup menu showcase) state.
final class PopupMenuPageModel : VersionedModel {
  /// Description of the last handled menu event.
  string lastEvent = "none";
  /// Number of activated menu items.
  uint activations = 0;
  /// Simulated clipboard state; the Edit menu's Paste item follows it.
  bool clipboardHasText = true;
  /// Checkable command state mirrored by checkbox, toggle button and menu.
  bool wordWrap = false;
}

/// Model holding Page 15 (nested modal dialogs showcase) state.
final class DialogsPageModel : VersionedModel {
  /// Description of the last handled dialog event.
  string lastEvent = "none";
  /// File name chosen in the nested dialog; empty until one is chosen.
  string fileName = "";
  /// Committed text of the title field of the first dialog.
  string title = "My clip";
  /// State of the "Keep subtitles" checkbox of the first dialog.
  bool keepSubtitles = false;
  /// Whether a backdrop click closes the top dialog (else it is ignored).
  bool backdropCloses = true;
}

/// Model holding Page 17 (message box showcase) state.
final class MessageBoxPageModel : VersionedModel {
  MessageBoxButtons buttons = MessageBoxButtons.yesNoCancel;
  MessageBoxIcon icon = MessageBoxIcon.question;
  /// Default button, 1 to 4.
  int defaultButton = 1;
  bool helpButton = false;
  bool longMessage = false;
  /// Result of the last message box, or "none".
  string lastResult = "none";
}

/// Model holding Page 18 (file dialogs showcase) state.
final class FileDialogsPageModel : VersionedModel {
  bool newFolderButton = true;
  bool previewPane = true;
  /// Result of the last dialog, safe to display, or "none".
  string lastResult = "none";
  /// Directory the next dialog starts in; empty for the home directory.
  string directory;
}
