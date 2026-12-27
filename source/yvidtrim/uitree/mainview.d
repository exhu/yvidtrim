/**
 * Declarative widget tree construction for the `yvidtrim` main player window.
 */
module yvidtrim.uitree.mainview;

import yguilib.render.canvas : Canvas;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.render.renderer : Renderer;
import yguilib.style : ButtonStyle, ScrollbarStyle, WidgetColors;
import yguilib.theme : ColorRole, ThemeColor;
import yguilib.commands.registry : CommandDef;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.options : ActivationOptions, ControlOptions,
  SizeOptions;
import yguilib.controls.combobox : ComboBoxSelection;
import yguilib.controls.file_dialog : FileDialogBuilder, FileDialogMode,
  FileDialogResult, FileFilter, FileTypeIcon, videoFileIcon;
import yguilib.controls.message_box : MessageBoxBuilder, MessageBoxButtons,
  MessageBoxIcon, MessageBoxResult;
import yguilib.controls.scrollbars : DragState, ScrollbarBuilder,
  ScrollbarModel, ScrollPos;
import yguilib.controls.tabcontrol : TabIndex;
import yguilib.controls.ui_layers : UiLayers, UiLayersBuilder;
import yguilib.model_store : ModelHandle;
import std.typecons : Nullable;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.icon_comp : IconComponent, VectorIcon;
import yguilib.widgets.input_comp : CursorCapture, MouseEvent;
import yguilib.widgets.layout_comp : AlignItems, Anchor, AttachId,
  FlexDirection, FlexWrap, JustifyContent;
import yguilib.widgets.scroll_comp : ScrollableArea;
import yguilib.widgets.switcher_comp : SwitcherModel;
import yguilib.widgets.text_edit_comp : TextEditPayload;
import yguilib.widgets.tooltip_comp : Tooltip;
import yguilib.video.frame : VideoEos;
import yguilib.widgets.video_comp : videoRectFromArea, VideoFit,
  VideoPlacement, VideoPresented, VideoStream;
import yguilib.events.event_id : EventId;
import yguilib.events.payload : ViewEventDef;
import yvidtrim.commands : YvidtrimCommands;
import yvidtrim.media.geometry : PixelAspect;
import yvidtrim.model : CropRect;
import yvidtrim.uitree.busy_indicator : buildBusyIndicator,
  BusyIndicatorWidgets;
import yvidtrim.uitree.overlays : buildOverlays, OverlayEvents,
  OverlayWidgets;
import yvidtrim.uitree.theme : alwaysDarkButtonStyle, letterboxColor,
  TransportStyle, videoBadgeBg, videoBadgeBorder, videoOverlayText;
import yvidtrim.uitree.timeline : buildTimelineBar, TimelineWidgets;
import yvidtrim.zoom : zoomBarSize;

/// Registered event ids of the `yvidtrim` main window.
struct MainEvents {
  /// View event emitted by `VideoSurface` when a video frame is presented.
  ViewEventDef!VideoPresented videoPresented;
  /// View event emitted by `PlayerSession` on end-of-stream.
  ViewEventDef!VideoEos videoEos;
  /// View event emitted when the timeline scrubber changes position (ms).
  ViewEventDef!ScrollPos timelineSeek;
  /// View event emitted when thumb dragging starts or ends.
  ViewEventDef!DragState timelineDrag;
  /// View event emitted when the dimmed dialog layer backdrop is clicked.
  EventId overlayBackdropClick;
  /// View event emitted when a dialog Close or the Jump Cancel button is
  /// clicked.
  EventId overlayClose;
  /// View event emitted by the "Show tutorial" button of the Help dialog.
  EventId tutorialStart;
  /// View events that show the next / previous tutorial page.
  EventId tutorialNext, tutorialPrev;
  /// View event emitted when the jump-to-timecode field commits (Enter or
  /// focus loss).
  ViewEventDef!TextEditPayload jumpEdited;
  /// View event emitted when the jump dialog OK button is pressed.
  EventId jumpConfirm;
  /// View event emitted when the Export Cancel/Close button is clicked.
  EventId exportAction;
  /// View event posted from the background export worker to wake the main loop.
  EventId exportUpdate;
  /// View event posted from the screenshot worker when it is done.
  EventId screenshotDone;
  /// View event emitted when the Options dialog tab is switched.
  ViewEventDef!TabIndex optionsTabSwitch;
  /// View event emitted when the Options crop X field commits (Enter).
  ViewEventDef!TextEditPayload cropXEdited;
  /// View event emitted when the Options crop Y field commits (Enter).
  ViewEventDef!TextEditPayload cropYEdited;
  /// View event emitted when the Options crop W field commits (Enter).
  ViewEventDef!TextEditPayload cropWEdited;
  /// View event emitted when the Options crop H field commits (Enter).
  ViewEventDef!TextEditPayload cropHEdited;
  /// View event emitted when the Options scale W field commits (Enter).
  ViewEventDef!TextEditPayload scaleWEdited;
  /// View event emitted when the Options scale H field commits (Enter).
  ViewEventDef!TextEditPayload scaleHEdited;
  /// View event emitted when the UI scale dialog field commits.
  ViewEventDef!TextEditPayload uiScaleEdited;
  /// View event emitted when the Options UI scale "Adjust..." button is
  /// clicked.
  EventId uiScaleAdjust;
  /// View events of the UI scale dialog: "-", "+", Cancel and Confirm.
  EventId uiScaleDown, uiScaleUp, uiScaleCancel, uiScaleConfirm;
  /// View event emitted when the Options rotation combobox changes.
  ViewEventDef!ComboBoxSelection rotateAngleChanged;
  /// View events emitted by the Options Encode tab codec/quality controls.
  ViewEventDef!ComboBoxSelection videoCodecChanged;
  ViewEventDef!ComboBoxSelection proresProfileChanged;
  ViewEventDef!ComboBoxSelection audioCodecChanged;
  ViewEventDef!TextEditPayload videoQualityEdited;
  ViewEventDef!TextEditPayload audioBitrateEdited;
  /// View event emitted when the Options theme combobox changes.
  ViewEventDef!ComboBoxSelection themeChanged;
  /// View event emitted when the Options control look combobox changes.
  ViewEventDef!ComboBoxSelection controlLookChanged;
  /// View event emitted when the Options mouse open action combobox changes.
  ViewEventDef!ComboBoxSelection mouseOpenActionChanged;
  /// View event emitted when the pointer is pressed on the crop overlay.
  ViewEventDef!(MouseEvent.AppEventViewValue) cropMouseDown;
  /// View event emitted when the pointer moves on the crop overlay.
  ViewEventDef!(MouseEvent.AppEventViewValue) cropMouseMove;
  /// View event emitted when the pointer is released on the crop overlay.
  ViewEventDef!(MouseEvent.AppEventViewValue) cropMouseUp;
  /// View event emitted when the crop selection Apply button is clicked.
  EventId cropApply;
  /// View event emitted when the crop selection Cancel button is clicked.
  EventId cropCancel;
  /// View events of pan drags on the video viewport.
  ViewEventDef!(MouseEvent.AppEventViewValue) videoMouseDown,
    videoMouseDrag, videoMouseUp;
  /// View events of the wheel and of a pinch over the video viewport.
  ViewEventDef!(MouseEvent.AppEventViewValue) videoWheel, videoPinch;
  /// View events emitted when a pan scrollbar is moved.
  ViewEventDef!ScrollPos videoScrollX, videoScrollY;
  /// View event emitted when the video viewport is laid out at a new size.
  ViewEventDef!(ScrollableArea.AppEventViewValue) viewportResized;
  /// View event emitted when the open-file dialog finishes.
  ViewEventDef!FileDialogResult openFileResult;
  /// View event emitted when the confirm-open message box finishes.
  ViewEventDef!MessageBoxResult confirmOpenResult;
  /// View event emitted when the output-directory dialog finishes.
  ViewEventDef!FileDialogResult outputDirResult;
  /// View event emitted when the Options "Browse..." output dir button clicks.
  EventId outputDirBrowse;
  /// View event emitted when the Options output dir text field commits.
  ViewEventDef!TextEditPayload outputDirEdited;
  /// View event emitted when the Options "always use output dir" toggles.
  EventId useOutputDirToggle;
}

/// Mutable state drawn by the `cropOverlay` `CustomDraw` layer.
final class CropOverlayState {
  bool cropEnabled;
  bool selectionActive;
  CropRect cropRect;
  int sourceWidth;
  int sourceHeight;
  PixelAspect sourceSar;
  /// Where the video is drawn in the overlay's area.
  VideoPlacement placement;
}

/// Computed screen-space geometry for the video crop overlay.
struct CropOverlayGeometry {
  RectF videoRect;
  RectF keptRect;
  RectF[4] dimStrips;
  RectF[8] handles;
}

/// Widget handles belonging to the `yvidtrim` main window tree.
struct MainViewWidgets {
  Widget root;
  Widget content;
  Widget videoViewport;
  Widget videoContentSwitcher;
  Nullable!(ModelHandle!SwitcherModel) videoContentHandle;
  Widget videoSurface;
  Widget noVideoLabel;
  Widget cropOverlay;
  CropOverlayState cropOverlayState;
  /// Reports the viewport size; has no looks.
  Widget videoSizeProbe;
  /// Pan scrollbars of a zoomed video, and their model handles.
  Widget videoScrollbarX, videoScrollbarY;
  Nullable!(ModelHandle!ScrollbarModel) videoScrollModelX, videoScrollModelY;
  Widget hudBadge;
  BusyIndicatorWidgets busyIndicator;
  Widget videoTimecodeOverlay;
  TimelineWidgets timeline;
  Widget infoStrip;
  Widget timecodeLabel;
  Widget marksLabel;
  Widget filenameLabel;
  Widget transportBar;
  /// Zoom, export mode and audio state below the transport bar.
  Widget statusBar;
  Widget statusZoomLabel;
  Widget statusModeLabel;
  Widget statusAudioIcon;
  /// Passing message such as a saved screenshot; hidden while empty.
  Widget statusMessageLabel;
  Widget cropHintPopup;
  Widget cropApplyButton;
  Widget cropCancelButton;
  Widget playButton;
  Widget loopButton;
  Widget stepModeButton;
  Widget muteButton;
  Widget fullscreenButton;
  Widget dialogLayer;
  Widget openFileCard;
  Widget outputDirCard;
  Widget confirmOpenBox;
  OverlayWidgets overlays;
  Widget popupMenuLayer;
  Widget tooltipLayer;
}

/**
 * Constructs the resizable `yvidtrim` main window widget tree.
 *
 * `stream` is `@nullable` for audio-only media and headless unit tests.
 */
MainViewWidgets makeMainViewWidgets(
  UiSystem ui,
  VideoStream stream,
  ModelHandle!ScrollbarModel sbHandle,
  in MainEvents events,
  in TransportStyle transportStyle
) {
  assert(ui !is null, "UiSystem must not be null");

  MainViewWidgets widgets;
  buildRootLayers(ui, widgets, events.overlayBackdropClick);

  buildViewport(ui, widgets, stream, events);
  widgets.timeline = buildTimelineBar(
    ui, widgets.content, sbHandle,
    events.timelineSeek.id, events.timelineDrag.id
  );
  const cmds = ui.getCommands().getEventRegistry().set!YvidtrimCommands();
  buildInfoStrip(ui, widgets, cmds, transportStyle);
  buildTransportBar(ui, widgets, cmds, transportStyle);
  buildStatusBar(ui, widgets, cmds, transportStyle);
  buildCropHintPopup(ui, widgets, events);
  OverlayEvents ovEvents;
  ovEvents.close = events.overlayClose;
  ovEvents.tutorialStart = events.tutorialStart;
  ovEvents.tutorialNext = events.tutorialNext;
  ovEvents.tutorialPrev = events.tutorialPrev;
  ovEvents.jumpEdited = events.jumpEdited.id;
  ovEvents.jumpConfirm = events.jumpConfirm;
  ovEvents.exportAction = events.exportAction;
  ovEvents.optionsTabSwitch = events.optionsTabSwitch.id;
  ovEvents.videoCodecChanged = events.videoCodecChanged.id;
  ovEvents.proresProfileChanged = events.proresProfileChanged.id;
  ovEvents.audioCodecChanged = events.audioCodecChanged.id;
  ovEvents.videoQualityEdited = events.videoQualityEdited.id;
  ovEvents.audioBitrateEdited = events.audioBitrateEdited.id;
  ovEvents.cropXEdited = events.cropXEdited.id;
  ovEvents.cropYEdited = events.cropYEdited.id;
  ovEvents.cropWEdited = events.cropWEdited.id;
  ovEvents.cropHEdited = events.cropHEdited.id;
  ovEvents.scaleWEdited = events.scaleWEdited.id;
  ovEvents.scaleHEdited = events.scaleHEdited.id;
  ovEvents.uiScaleEdited = events.uiScaleEdited.id;
  ovEvents.uiScaleAdjust = events.uiScaleAdjust;
  ovEvents.uiScaleDown = events.uiScaleDown;
  ovEvents.uiScaleUp = events.uiScaleUp;
  ovEvents.uiScaleCancel = events.uiScaleCancel;
  ovEvents.uiScaleConfirm = events.uiScaleConfirm;
  ovEvents.rotateAngleChanged = events.rotateAngleChanged.id;
  ovEvents.themeChanged = events.themeChanged.id;
  ovEvents.controlLookChanged = events.controlLookChanged.id;
  ovEvents.mouseOpenActionChanged = events.mouseOpenActionChanged.id;
  ovEvents.useOutputDirToggle = events.useOutputDirToggle;
  ovEvents.outputDirEdited = events.outputDirEdited.id;
  ovEvents.outputDirBrowse = events.outputDirBrowse;
  widgets.overlays = buildOverlays(ui, ovEvents);
  buildFileDialogs(ui, widgets, events);
  return widgets;
}

/**
 * Computes the screen-space video rect, kept crop rect, 4 non-overlapping
 * dimmed strips, and 8 handle rects inside `absArea` for `state`.
 */
CropOverlayGeometry computeCropOverlayGeometry(
  RectF absArea,
  const CropOverlayState state
) nothrow @nogc @safe {
  assert(state !is null, "CropOverlayState must not be null");
  CropOverlayGeometry geom;
  geom.videoRect = videoRectFromArea(
    absArea,
    PointF(
      state.sourceWidth * state.sourceSar.ratio(), state.sourceHeight
    ),
    state.placement
  );
  if (state.sourceWidth <= 0 || state.sourceHeight <= 0) {
    geom.keptRect = geom.videoRect;
    return geom;
  }
  const CropRect cr = state.cropRect.clampToVideo(
    state.sourceWidth, state.sourceHeight
  );
  const float scaleX = geom.videoRect.width / state.sourceWidth;
  const float scaleY = geom.videoRect.height / state.sourceHeight;
  const float kx = geom.videoRect.x + cr.x * scaleX;
  const float ky = geom.videoRect.y + cr.y * scaleY;
  const float kw = cr.w * scaleX;
  const float kh = cr.h * scaleY;
  geom.keptRect = RectF(kx, ky, kw, kh);

  const float vx = geom.videoRect.x;
  const float vy = geom.videoRect.y;
  const float vw = geom.videoRect.width;
  const float vr = vx + vw;
  const float vb = vy + geom.videoRect.height;
  const float kr = kx + kw;
  const float kb = ky + kh;

  geom.dimStrips[0] = RectF(vx, vy, vw, ky - vy);
  geom.dimStrips[1] = RectF(vx, kb, vw, vb - kb);
  geom.dimStrips[2] = RectF(vx, ky, kx - vx, kh);
  geom.dimStrips[3] = RectF(kr, ky, vr - kr, kh);

  const float hs = cropHandleHalfSize;
  const float sz = hs * 2.0f;
  const float mx = kx + kw * 0.5f;
  const float my = ky + kh * 0.5f;
  geom.handles[0] = RectF(kx - hs, ky - hs, sz, sz);
  geom.handles[1] = RectF(kr - hs, ky - hs, sz, sz);
  geom.handles[2] = RectF(kx - hs, kb - hs, sz, sz);
  geom.handles[3] = RectF(kr - hs, kb - hs, sz, sz);
  geom.handles[4] = RectF(mx - hs, ky - hs, sz, sz);
  geom.handles[5] = RectF(mx - hs, kb - hs, sz, sz);
  geom.handles[6] = RectF(kx - hs, my - hs, sz, sz);
  geom.handles[7] = RectF(kr - hs, my - hs, sz, sz);
  return geom;
}

private:

void buildFileDialogs(
  UiSystem ui,
  ref MainViewWidgets widgets,
  in MainEvents events
) {
  static immutable string[] videoPatterns = [
    "*.mp4", "*.mkv", "*.mov", "*.webm", "*.avi", "*.m4v", "*.ts", "*.mts",
    "*.m2ts", "*.flv", "*.wmv", "*.mpg", "*.mpeg", "*.ogv", "*.3gp",
  ];
  static immutable string[] videoSuffixes = [
    ".mp4", ".mkv", ".mov", ".webm", ".avi", ".m4v", ".ts", ".mts",
    ".m2ts", ".flv", ".wmv", ".mpg", ".mpeg", ".ogv", ".3gp",
  ];
  static immutable FileFilter[] filters = [
    FileFilter("Video files", videoPatterns),
    FileFilter("All files", ["*"]),
  ];
  static immutable FileTypeIcon[] typeIcons = [
    FileTypeIcon(videoSuffixes, videoFileIcon),
  ];

  FileDialogBuilder openB;
  widgets.openFileCard = openB
    .namePrefix("openFile")
    .mode(FileDialogMode.openFile)
    .title("Open Video File")
    .acceptText("Open")
    .filters(filters)
    .typeIcons(typeIcons)
    .event(events.openFileResult.id)
    .build(ui, widgets.dialogLayer);

  FileDialogBuilder outB;
  widgets.outputDirCard = outB
    .namePrefix("outputDir")
    .mode(FileDialogMode.selectDirectory)
    .title("Select Output Directory")
    .acceptText("Select")
    .newFolderButton(true)
    .event(events.outputDirResult.id)
    .build(ui, widgets.dialogLayer);

  MessageBoxBuilder confirmB;
  widgets.confirmOpenBox = confirmB
    .namePrefix("confirmOpen")
    .title("Unexported Marks")
    .message(
      "In/Out marks have been edited and not exported.\n"
      ~ "Open another file anyway?"
    )
    .buttons(MessageBoxButtons.yesNo)
    .defaultButton(2)
    .icon(MessageBoxIcon.question)
    .event(events.confirmOpenResult.id)
    .build(ui, widgets.dialogLayer);
}

enum statusTextColor = ThemeColor.fromRole(ColorRole.textMuted);
enum cropDimColor = ColorF(0.0f, 0.0f, 0.0f, 0.40f);
enum cropFrameColor = ColorF(1.0f, 1.0f, 1.0f, 0.95f);
enum cropHandleColor = ColorF(1.0f, 1.0f, 1.0f, 1.0f);
enum float statusBarHeight = 20.0f;
enum float cropFrameWidth = 3.0f;
enum float cropHandleHalfSize = 4.0f;

/**
 * Builds the default window UI tree:
 * `root -> content | dialogLayer | popupMenuLayer | tooltipLayer`.
 * The Help, Info and Export dialogs go under `dialogLayer`, whose backdrop
 * click emits `backdropClickEvent`.
 */
void buildRootLayers(
  UiSystem ui,
  ref MainViewWidgets widgets,
  EventId backdropClickEvent
) {
  UiLayersBuilder layersBuilder;
  layersBuilder
    .rootName("mainRoot")
    .rootRect(RectF(0, 0, 1280, 720));
  layersBuilder.content
    .name("mainContent")
    .bgColor(ThemeColor.fromRole(ColorRole.windowBg))
    .configure((WidgetBuilder b) {
      b.flexColumn()
        .gap(0.0f)
        .justify(JustifyContent.start)
        .alignItems(AlignItems.stretch);
    });
  layersBuilder.dialog.backdropMouseDownEvent(backdropClickEvent);
  UiLayers layers = layersBuilder.build(ui);
  widgets.root = layers.root;
  widgets.content = layers.content;
  widgets.dialogLayer = layers.dialogLayer;
  widgets.popupMenuLayer = layers.popupMenuLayer;
  widgets.tooltipLayer = layers.tooltipLayer;
}

struct TransportBtnSpec {
  string name;
  VectorIcon icon;
  float width;
  CommandDef command;
}

void buildViewport(
  UiSystem ui,
  ref MainViewWidgets widgets,
  VideoStream stream,
  in MainEvents events
) {
  widgets.videoViewport = WidgetBuilder.make(ui)
    .parent(widgets.content)
    .name("videoViewport")
    .attachId("videoViewport")
    .rect(RectF(0, 0, 1280, 630))
    .fractionWidth(1.0f)
    .fractionHeight(1.0f)
    .minHeight(1.0f)
    .flexColumn()
    .justify(JustifyContent.center)
    .alignItems(AlignItems.center)
    .clipChildren(true)
    .bg(letterboxColor)
    .onMouseDown(events.videoMouseDown.id)
    .onMouseDrag(events.videoMouseDrag.id, CursorCapture.capture)
    .onMouseUp(events.videoMouseUp.id)
    .onMouseWheel(events.videoWheel.id)
    .onPinch(events.videoPinch.id)
    .build();

  widgets.videoSizeProbe = WidgetBuilder.make(ui)
    .parent(widgets.videoViewport)
    .name("videoSizeProbe")
    .rect(RectF(0, 0, 1280, 630))
    .autoSize()
    .anchorLeft(0.0f)
    .anchorTop(0.0f)
    .anchorRight(0.0f)
    .anchorBottom(0.0f)
    .scrollableArea()
    .onScrollChanged(events.viewportResized.id)
    .build();

  auto swModel = new SwitcherModel();
  swModel.selectName(stream !is null ? "videoSurface" : "noVideoLabel");
  auto swHandle = ui.getModelStore().registerForWidget(
    widgets.videoViewport, swModel
  );
  widgets.videoContentHandle = swHandle;

  widgets.videoContentSwitcher = WidgetBuilder.make(ui)
    .parent(widgets.videoViewport)
    .name("videoContentSwitcher")
    .rect(RectF(0, 0, 1280, 630))
    .autoSize()
    .anchorLeft(0.0f)
    .anchorTop(0.0f)
    .anchorRight(0.0f)
    .anchorBottom(0.0f)
    .flexColumn()
    .justify(JustifyContent.center)
    .alignItems(AlignItems.center)
    .switcherHandle(swHandle)
    .build();

  widgets.videoSurface = makeVideoSurfaceWidget(
    ui, widgets.videoContentSwitcher, stream, events.videoPresented.id
  );

  widgets.noVideoLabel = WidgetBuilder.make(ui)
    .parent(widgets.videoContentSwitcher)
    .name("noVideoLabel")
    .rect(RectF(0, 0, 120, 32))
    .autoSize()
    .visible(stream is null)
    .text("No video")
    .textColor(ColorF(0.62f, 0.66f, 0.74f, 1.0f))
    .fontSize(22.0f)
    .textAlign(TextLabel.Alignment.center)
    .build();

  auto cropState = new CropOverlayState();
  widgets.cropOverlayState = cropState;
  widgets.cropOverlay = WidgetBuilder.make(ui)
    .parent(widgets.videoViewport)
    .name("cropOverlay")
    .rect(RectF(0, 0, 1280, 630))
    .autoSize()
    .anchorLeft(0.0f)
    .anchorTop(0.0f)
    .anchorRight(0.0f)
    .anchorBottom(0.0f)
    .visible(false)
    .onMouseDown(events.cropMouseDown.id)
    .onMouseDrag(events.cropMouseMove.id, CursorCapture.capture)
    .onMouseUp(events.cropMouseUp.id)
    .handleInput(false)
    .onDraw((Renderer r, in Widget w) {
      drawCropOverlay(r, w, cropState);
    })
    .build();

  buildVideoScrollbars(ui, widgets, events);

  widgets.hudBadge = WidgetBuilder.make(ui)
    .parent(widgets.videoViewport)
    .name("hudBadge")
    .rect(RectF(12, 12, 80, 26))
    .autoSize()
    .anchorLeft(12.0f)
    .anchorTop(12.0f)
    .paddingVh(4.0f, 10.0f)
    .roundBg(videoBadgeBg)
    .bgRadius(5.0f)
    .border(videoBadgeBorder)
    .borderWidth(1.0f)
    .text("")
    .textColor(videoOverlayText)
    .fontSize(13.0f)
    .visible(false)
    .build();

  widgets.busyIndicator = buildBusyIndicator(ui, widgets.videoViewport);

  widgets.videoTimecodeOverlay = WidgetBuilder.make(ui)
    .parent(widgets.videoViewport)
    .name("videoTimecodeOverlay")
    .rect(RectF(12, 12, 120, 26))
    .autoSize()
    .anchorLeft(12.0f)
    .anchorTop(12.0f)
    .paddingVh(4.0f, 8.0f)
    .bg(ColorF(0.0f, 0.0f, 0.0f, 1.0f))
    .text("")
    .textColor(ColorF(1.0f, 1.0f, 1.0f, 1.0f))
    .fontSize(15.0f)
    .ellipsis(false)
    .visible(false)
    .build();
}

/// The pan scrollbars along the bottom and right edges, hidden until needed.
void buildVideoScrollbars(
  UiSystem ui,
  ref MainViewWidgets widgets,
  in MainEvents events
) {
  widgets.videoScrollModelX = ui.getModelStore().registerForWidget(
    widgets.videoViewport, new ScrollbarModel()
  );
  widgets.videoScrollModelY = ui.getModelStore().registerForWidget(
    widgets.videoViewport, new ScrollbarModel()
  );
  widgets.videoScrollbarX = makeVideoScrollbar(
    ui, widgets.videoViewport, FlexDirection.row,
    widgets.videoScrollModelX.get(), events.videoScrollX.id
  );
  widgets.videoScrollbarY = makeVideoScrollbar(
    ui, widgets.videoViewport, FlexDirection.column,
    widgets.videoScrollModelY.get(), events.videoScrollY.id
  );
}

Widget makeVideoScrollbar(
  UiSystem ui,
  Widget parent,
  FlexDirection direction,
  ModelHandle!ScrollbarModel modelHandle,
  EventId changed
) {
  const bool isRow = direction == FlexDirection.row;
  ScrollbarStyle style;
  style.thickness = zoomBarSize;
  style.arrowButtonSize = zoomBarSize;
  style.gap = 1.0f;
  style.trackPadding = 2.0f;

  ScrollbarBuilder sb;
  Widget bar = sb
    .name(isRow ? "videoScrollbarX" : "videoScrollbarY")
    .modelHandle(modelHandle)
    .event(changed)
    .direction(direction)
    .thickness(zoomBarSize)
    .style(style)
    .build(
      ui, parent,
      RectF(0, 0, isRow ? 0 : zoomBarSize, isRow ? zoomBarSize : 0)
    );
  auto anchor = new Anchor();
  anchor.right = 0.0f;
  anchor.bottom = 0.0f;
  if (isRow) {
    anchor.left = 0.0f;
  } else {
    anchor.top = 0.0f;
  }
  bar.components.anchor = anchor;
  bar.visible = false;
  bar.update(WidgetUpdateScope.layout);
  return bar;
}

Widget makeVideoSurfaceWidget(
  UiSystem ui,
  Widget parent,
  VideoStream stream,
  EventId videoPresentedEvent
) {
  auto b = WidgetBuilder.make(ui)
    .parent(parent)
    .name("videoSurface")
    .rect(RectF(0, 0, 1280, 630))
    .autoSize()
    .anchorLeft(0.0f)
    .anchorTop(0.0f)
    .anchorRight(0.0f)
    .anchorBottom(0.0f)
    .visible(stream !is null);
  if (stream !is null) {
    b.videoSurface(stream)
      .videoFit(VideoFit.contain)
      .videoPresentedEvent(videoPresentedEvent);
  }
  return b.build();
}

void buildInfoStrip(
  UiSystem ui,
  ref MainViewWidgets widgets,
  in YvidtrimCommands cmds,
  in TransportStyle style
) {
  widgets.infoStrip = WidgetBuilder.make(ui)
    .parent(widgets.content)
    .name("infoStrip")
    .rect(RectF(0, 0, 1280, style.infoStripHeight))
    .fractionWidth(1.0f)
    .autoHeight()
    .minHeight(style.infoStripHeight)
    .paddingVh(2.0f, 12.0f)
    .flexRow()
    .flexWrap(FlexWrap.wrap)
    .gap(12.0f)
    .crossGap(4.0f)
    .justify(JustifyContent.spaceBetween)
    .alignItems(AlignItems.center)
    .bg(ThemeColor.fromRole(ColorRole.surfaceSunken))
    .build();

  // A button, so it looks clickable; it runs the same command as `G`.
  ButtonBuilder tc;
  widgets.timecodeLabel = tc
    .name("timecodeLabel")
    .style(style.button)
    .text("00:00:00:00 / 00:00:00:00  frame 0  [0.0x]")
    .fontSize(style.timecodeFontSize)
    .radius(style.buttonRadius)
    .padding(style.buttonPadding.top, style.timecodePaddingX)
    .sizing(SizeOptions.fixed(style.timecodeWidth, style.timecodeHeight))
    .activation(ActivationOptions.fromCommand(cmds.jumpTo))
    .options(ControlOptions().withFocusable(false))
    .build(ui, widgets.infoStrip, RectF(0, 0, 0, style.timecodeHeight));
  setAttachId(widgets.timecodeLabel);

  widgets.marksLabel = WidgetBuilder.make(ui)
    .parent(widgets.infoStrip)
    .name("marksLabel")
    .rect(RectF(0, 0, 340, 18))
    .autoSize()
    .text("In 00:00:00:00  Out 00:00:00:00  (Dur 00:00:00:00)")
    .textColor(ThemeColor.fromRole(ColorRole.text))
    .fontSize(12.0f)
    .ellipsis(false)
    .build();

  widgets.filenameLabel = WidgetBuilder.make(ui)
    .parent(widgets.infoStrip)
    .name("filenameLabel")
    .rect(RectF(0, 0, 240, 18))
    .fractionWidth(1.0f)
    .minWidth(160.0f)
    .autoHeight()
    .text("")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.0f)
    .textAlign(TextLabel.Alignment.right)
    .ellipsis(true)
    .component(Tooltip.captionWhenTruncated())
    .build();
}

void buildTransportBar(
  UiSystem ui,
  ref MainViewWidgets widgets,
  in YvidtrimCommands cmds,
  in TransportStyle style
) {
  auto bar = WidgetBuilder.make(ui)
    .parent(widgets.content)
    .name("transportBar")
    .rect(RectF(0, 0, 1280, style.barHeight))
    .fractionWidth(1.0f)
    .autoHeight()
    .minHeight(style.barHeight)
    .paddingVh(style.barPadding.top, style.barPadding.left)
    .flexRow()
    .flexWrap(FlexWrap.wrap)
    .gap(style.gap)
    .justify(JustifyContent.center)
    .alignItems(AlignItems.center)
    .bg(style.barBg)
    .build();
  widgets.transportBar = bar;

  addNavButtons(ui, bar, widgets, cmds, style);
  makeSeparator(ui, bar, "transportSep1", style);
  addMarkButtons(ui, bar, widgets, cmds, style);
  makeSeparator(ui, bar, "transportSep2", style);
  addUtilityButtons(ui, bar, widgets, cmds, style);
}

void addNavButtons(
  UiSystem ui,
  Widget bar,
  ref MainViewWidgets widgets,
  in YvidtrimCommands cmds,
  in TransportStyle style
) {
  const icons = style.icons;
  const float w = style.buttonWidth;
  const TransportBtnSpec[8] specs = [
    TransportBtnSpec("btnBegin", icons.skipStart, w, cmds.jumpStart),
    TransportBtnSpec("btnRewind", icons.rewind, w, cmds.shuttleJ),
    TransportBtnSpec("btnPrevFrame", icons.stepBack, w, cmds.stepFrameBack),
    TransportBtnSpec(
      "btnPlay", icons.play, style.playButtonWidth, cmds.playPause
    ),
    TransportBtnSpec("btnNextFrame", icons.stepForward, w, cmds.stepFrameFwd),
    TransportBtnSpec("btnForward", icons.fastForward, w, cmds.shuttleL),
    TransportBtnSpec("btnEnd", icons.skipEnd, w, cmds.jumpEnd),
    TransportBtnSpec(
      "btnStepMode", icons.stepModeFrame, w, cmds.cycleStepMode
    ),
  ];
  foreach (ref const spec; specs) {
    Widget btn = makeTransportButton(
      ui, bar, spec, style, style.button.checked
    );
    if (spec.name == "btnPlay") {
      widgets.playButton = btn;
    } else if (spec.name == "btnStepMode") {
      widgets.stepModeButton = btn;
    }
  }
}

void addMarkButtons(
  UiSystem ui,
  Widget bar,
  ref MainViewWidgets widgets,
  in YvidtrimCommands cmds,
  in TransportStyle style
) {
  const icons = style.icons;
  const float w = style.buttonWidth;
  const TransportBtnSpec[6] specs = [
    TransportBtnSpec("btnMarkIn", icons.markIn, w, cmds.markIn),
    TransportBtnSpec(
      "btnJumpMarkIn", icons.jumpMarkIn, w, cmds.jumpMarkIn
    ),
    TransportBtnSpec(
      "btnJumpMarkOut", icons.jumpMarkOut, w, cmds.jumpMarkOut
    ),
    TransportBtnSpec("btnMarkOut", icons.markOut, w, cmds.markOut),
    TransportBtnSpec("btnLoop", icons.loop, w, cmds.toggleLoop),
    TransportBtnSpec("btnResetMarks", icons.resetMarks, w, cmds.resetMarks),
  ];
  foreach (ref const spec; specs) {
    Widget btn = makeTransportButton(ui, bar, spec, style, style.loopOn);
    if (spec.name == "btnLoop") {
      widgets.loopButton = btn;
    }
  }
}

void addUtilityButtons(
  UiSystem ui,
  Widget bar,
  ref MainViewWidgets widgets,
  in YvidtrimCommands cmds,
  in TransportStyle style
) {
  const icons = style.icons;
  const float w = style.buttonWidth;
  const TransportBtnSpec[9] specs = [
    TransportBtnSpec("btnOpen", icons.openFile, w, cmds.openFile),
    TransportBtnSpec("btnSaveFrame", icons.saveFrame, w, cmds.saveFrame),
    TransportBtnSpec("btnMute", icons.volume, w, cmds.mute),
    TransportBtnSpec("btnPreview", icons.preview, w, cmds.preview),
    TransportBtnSpec(
      "btnFullscreen", icons.fullscreenEnter, w, cmds.fullscreen
    ),
    TransportBtnSpec("btnExport", icons.exportFile, w, cmds.exportCut),
    TransportBtnSpec(
      "btnOptions", icons.options, style.optionsButtonWidth, cmds.options
    ),
    TransportBtnSpec("btnInfo", icons.info, w, cmds.info),
    TransportBtnSpec("btnHelp", icons.help, w, cmds.help),
  ];
  foreach (ref const spec; specs) {
    const WidgetColors checked = spec.name == "btnMute"
      ? style.muteOn : style.fullscreenOn;
    Widget btn = makeTransportButton(ui, bar, spec, style, checked);
    if (spec.name == "btnMute") {
      widgets.muteButton = btn;
    } else if (spec.name == "btnFullscreen") {
      widgets.fullscreenButton = btn;
    }
  }
}

/// `checked` colours apply only to buttons of checkable commands.
Widget makeTransportButton(
  UiSystem ui,
  Widget parent,
  in TransportBtnSpec spec,
  in TransportStyle style,
  in WidgetColors checked
) {
  ButtonBuilder b;
  Widget btn = b.name(spec.name)
    .style(style.button)
    .icon(spec.icon, style.icon)
    .sizing(SizeOptions.fixed(spec.width, style.buttonHeight))
    .radius(style.buttonRadius)
    .padding(style.buttonPadding.top, style.buttonPadding.left)
    .activation(ActivationOptions.fromCommand(spec.command))
    .checkedColors(checked)
    // Every transport button has a keyboard shortcut, and Space/Enter
    // belong to the player, so the buttons never take keyboard focus.
    .options(ControlOptions().withFocusable(false))
    .build(ui, parent, RectF(0, 0, spec.width, style.buttonHeight));
  setAttachId(btn);
  return btn;
}

/// Makes `w` a target of the tutorial overlay, under its own name.
void setAttachId(Widget w) {
  w.components.attachId = new AttachId(w.name);
}

void drawCropOverlay(
  Renderer r,
  in Widget w,
  const CropOverlayState state
) {
  if (r is null || state is null) {
    return;
  }
  if (!state.cropEnabled && !state.selectionActive) {
    return;
  }
  if (state.sourceWidth <= 0 || state.sourceHeight <= 0) {
    return;
  }
  const RectF localArea = w.getContentArea();
  if (localArea.width <= 0.0f || localArea.height <= 0.0f) {
    return;
  }
  Canvas c = r.getCanvas();
  if (c is null) {
    return;
  }
  // CustomDraw translates Canvas to absContentRect origin, while Renderer
  // draw calls expect absolute window coordinates.
  const auto xf = c.getTransform();
  const RectF absArea = RectF(
    xf.e, xf.f, localArea.width, localArea.height
  );
  const auto geom = computeCropOverlayGeometry(absArea, state);
  // A zoomed video, and its crop frame, reach beyond the overlay.
  r.pushClipRect(absArea);
  scope(exit) r.popClipRect();

  foreach (ref const strip; geom.dimStrips) {
    if (strip.width > 0.0f && strip.height > 0.0f) {
      r.drawFillRect(strip, cropDimColor);
    }
  }
  if (!state.selectionActive) {
    return;
  }
  r.drawRectWithWidth(geom.keptRect, cropFrameWidth, cropFrameColor);
  foreach (ref const handle; geom.handles) {
    r.drawFillRect(handle, cropHandleColor);
  }
}

void buildCropHintPopup(
  UiSystem ui,
  ref MainViewWidgets widgets,
  in MainEvents events
) {
  widgets.cropHintPopup = WidgetBuilder.make(ui)
    .parent(widgets.content)
    .name("cropHintPopup")
    .rect(RectF(0, 0, 520, 40))
    .autoSize()
    .anchorLeft(12.0f)
    .anchorRight(12.0f)
    // Above the status bar, which stays readable.
    .anchorBottom(statusBarHeight + 2.0f)
    .paddingVh(4.0f, 12.0f)
    .flexRow()
    .gap(8.0f)
    .alignItems(AlignItems.center)
    // Opaque: a light transport bar must not show through.
    .roundBg(ColorF(0.08f, 0.10f, 0.14f, 1.0f))
    .bgRadius(6.0f)
    .border(ColorF(0.34f, 0.60f, 0.88f, 0.95f))
    .borderWidth(1.5f)
    .handleInput(true)
    .visible(false)
    .build();

  WidgetBuilder.make(ui)
    .parent(widgets.cropHintPopup)
    .name("cropHintLabel")
    .rect(RectF(0, 0, 320, 22))
    .fractionWidth(1.0f)
    .minWidth(1.0f)
    .autoHeight()
    .text(
      "Crop selection: drag frame sides/corners • "
      ~ "Enter: Apply • Esc: Cancel"
    )
    .textColor(videoOverlayText)
    .fontSize(13.5f)
    .textAlign(TextLabel.Alignment.left)
    .ellipsis(true)
    .build();

  ButtonStyle applyStyle;
  applyStyle.normal = ButtonStyle.init.checked;
  applyStyle.pressed = WidgetColors(
    ColorF(0.11f, 0.32f, 0.48f, 1.0f),
    ColorF(0.45f, 0.82f, 1.0f, 1.0f),
    ColorF(1.0f, 1.0f, 1.0f, 1.0f)
  );

  ButtonBuilder applyBtn;
  widgets.cropApplyButton = applyBtn
    .name("cropApplyButton")
    .text("Apply")
    .style(alwaysDarkButtonStyle(applyStyle))
    .sizing(SizeOptions()
      .withAutoWidth()
      .withMinWidth(76.0f)
      .withFixedHeight(32.0f))
    .radius(4.0f)
    .padding(4.0f, 12.0f)
    .fontSize(13.0f)
    .activation(ActivationOptions.fromAction(events.cropApply))
    .options(ControlOptions().withFocusable(false))
    .build(ui, widgets.cropHintPopup, RectF(0, 0, 76.0f, 32.0f));

  ButtonBuilder cancelBtn;
  widgets.cropCancelButton = cancelBtn
    .name("cropCancelButton")
    .text("Cancel")
    .style(alwaysDarkButtonStyle(ButtonStyle.init))
    .sizing(SizeOptions()
      .withAutoWidth()
      .withMinWidth(76.0f)
      .withFixedHeight(32.0f))
    .radius(4.0f)
    .padding(4.0f, 12.0f)
    .fontSize(13.0f)
    .activation(ActivationOptions.fromAction(events.cropCancel))
    .options(ControlOptions().withFocusable(false))
    .build(ui, widgets.cropHintPopup, RectF(0, 0, 76.0f, 32.0f));
}

void buildStatusBar(
  UiSystem ui,
  ref MainViewWidgets widgets,
  in YvidtrimCommands cmds,
  in TransportStyle style
) {
  widgets.statusBar = WidgetBuilder.make(ui)
    .parent(widgets.content)
    .name("statusBar")
    .rect(RectF(0, 0, 1280, statusBarHeight))
    .fractionWidth(1.0f)
    .fixedHeight(statusBarHeight)
    .flexRow()
    .gap(16.0f)
    .justify(JustifyContent.center)
    .alignItems(AlignItems.center)
    .bg(style.barBg)
    .build();

  // A button, so it looks clickable; it toggles 100% / fit.
  ButtonBuilder zoomBtn;
  widgets.statusZoomLabel = zoomBtn
    .name("statusZoomLabel")
    .style(style.button)
    .text("100%")
    .fontSize(12.0f)
    .radius(style.buttonRadius)
    .padding(0.0f, 8.0f)
    .sizing(SizeOptions()
      .withAutoWidth()
      .withMinWidth(48.0f)
      .withFixedHeight(statusBarHeight - 2.0f))
    .activation(ActivationOptions.fromCommand(cmds.zoomToggle))
    .options(ControlOptions().withFocusable(false))
    .build(ui, widgets.statusBar, RectF(0, 0, 48, statusBarHeight - 2.0f));
  setAttachId(widgets.statusZoomLabel);
  widgets.statusModeLabel =
    makeStatusLabel(ui, widgets.statusBar, "statusModeLabel", "Smartcut");

  auto icon = new IconComponent();
  icon.style = style.icon;
  icon.setIcon(style.icons.audioKept);
  widgets.statusAudioIcon = WidgetBuilder.make(ui)
    .parent(widgets.statusBar)
    .name("statusAudioIcon")
    .rect(RectF(0, 0, 20, 18))
    .fixedSize(20.0f, 18.0f)
    .text("")
    .textColor(statusTextColor)
    .component(icon)
    .component(Tooltip.withText(""))
    .build();
  widgets.statusMessageLabel =
    makeStatusLabel(ui, widgets.statusBar, "statusMessageLabel", "");
  widgets.statusMessageLabel.visible = false;
}

Widget makeStatusLabel(
  UiSystem ui,
  Widget parent,
  string name,
  string caption
) {
  return WidgetBuilder.make(ui)
    .parent(parent)
    .name(name)
    .rect(RectF(0, 0, 64, 16))
    .autoSize()
    .text(caption)
    .textColor(statusTextColor)
    .fontSize(12.0f)
    .ellipsis(false)
    .build();
}

Widget makeSeparator(
  UiSystem ui,
  Widget parent,
  string sepName,
  in TransportStyle style
) {
  return WidgetBuilder.make(ui)
    .parent(parent)
    .name(sepName)
    .rect(RectF(0, 0, 1, style.separatorHeight))
    .fixedSize(1.0f, style.separatorHeight)
    .marginHorizontal(style.separatorMargin)
    .bg(style.separator)
    .build();
}

unittest {
  import yguilib.controls.dialog : closeAllDialogs, showDialog;
  import yguilib.controls.register : registerStandardControls;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.layout_comp : SizingMode;
  import yvidtrim.commands : registerYvidtrimCommands;

  auto ui = makeHeadlessUiSystem();
  registerStandardControls(ui);
  registerYvidtrimCommands(ui);
  const events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
  auto sbHandle = ui.getModelStore().registerShared(new ScrollbarModel());
  auto widgets = makeMainViewWidgets(
    ui, null, sbHandle, events, TransportStyle.init
  );

  assert(widgets.root !is null);
  assert(widgets.root.name == "mainRoot");
  assert(widgets.content !is null);
  assert(widgets.content.name == "mainContent");
  assert(widgets.videoViewport.getParent() is widgets.content);
  assert(widgets.timeline.root.getParent() is widgets.content);
  assert(widgets.infoStrip.getParent() is widgets.content);
  assert(widgets.transportBar.getParent() is widgets.content);
  assert(widgets.videoViewport.components.size !is null);
  assert(widgets.videoViewport.components.size.height.mode ==
    SizingMode.fraction);
  assert(widgets.timeline.root.components.size.height.mode ==
    SizingMode.fixed);
  assert(widgets.infoStrip.components.size.height.mode == SizingMode.auto_);
  assert(widgets.infoStrip.components.size.minHeight ==
    TransportStyle.init.infoStripHeight);
  assert(widgets.infoStrip.components.flexContainer.wrap == FlexWrap.wrap);
  assert(widgets.transportBar.components.size.height.mode ==
    SizingMode.auto_);
  assert(widgets.transportBar.components.size.minHeight ==
    TransportStyle.init.barHeight);
  assert(widgets.transportBar.components.flexContainer !is null);
  assert(widgets.transportBar.components.flexContainer.wrap == FlexWrap.wrap);
  const cmds = ui.getCommands().getEventRegistry().set!YvidtrimCommands();
  assert(widgets.timecodeLabel.getParent() is widgets.infoStrip);
  assert(
    widgets.timecodeLabel.components.pressAction.command == cmds.jumpTo.id
  );
  // A fixed size: its text changes on every frame and must not need a layout.
  assert(widgets.timecodeLabel.components.size.width.mode ==
    SizingMode.fixed);
  assert(widgets.timecodeLabel.components.size.height.mode ==
    SizingMode.fixed);
  assert(widgets.videoContentSwitcher !is null);
  assert(widgets.videoContentSwitcher.components.switcher !is null);
  assert(
    widgets.videoContentSwitcher.components.switcher.activeChild(
      widgets.videoContentSwitcher
    ) is widgets.noVideoLabel
  );
  assert(widgets.noVideoLabel.visible);
  assert(!widgets.videoSurface.visible);
  assert(widgets.cropOverlay !is null);
  assert(widgets.cropOverlay.name == "cropOverlay");
  assert(widgets.cropOverlay.getParent() is widgets.videoViewport);
  assert(!widgets.cropOverlay.visible);
  assert(!widgets.cropOverlay.handleInput);
  assert(widgets.cropOverlay.components.mouseEvent !is null);
  assert(
    widgets.cropOverlay.components.mouseEvent.mouseDown
      == events.cropMouseDown.id
  );
  assert(
    widgets.cropOverlay.components.mouseEvent.mouseDrag
      == events.cropMouseMove.id
  );
  auto viewportMouse = widgets.videoViewport.components.mouseEvent;
  assert(viewportMouse.mouseWheel == events.videoWheel.id);
  assert(viewportMouse.pinch == events.videoPinch.id);
  assert(viewportMouse.mouseDrag == events.videoMouseDrag.id);
  assert(!widgets.videoScrollbarX.visible);
  assert(widgets.statusBar.getParent() is widgets.content);
  assert(widgets.statusAudioIcon.components.icon !is null);
  assert(widgets.statusAudioIcon.components.tooltip !is null);
  assert(!widgets.videoScrollbarY.visible);
  assert(
    widgets.cropOverlay.components.mouseEvent.mouseUp
      == events.cropMouseUp.id
  );
  assert(widgets.cropOverlay.components.customDraw !is null);
  assert(widgets.cropOverlayState !is null);
  assert(widgets.cropHintPopup !is null);
  assert(widgets.cropHintPopup.name == "cropHintPopup");
  assert(widgets.cropHintPopup.getParent() is widgets.content);
  assert(widgets.cropHintPopup.handleInput);
  assert(!widgets.cropHintPopup.visible);
  assert(widgets.cropApplyButton !is null);
  assert(widgets.cropApplyButton.name == "cropApplyButton");
  assert(widgets.cropApplyButton.getParent() is widgets.cropHintPopup);
  assert(widgets.cropApplyButton.components.pressAction !is null);
  assert(
    widgets.cropApplyButton.components.pressAction.event == events.cropApply
  );
  assert(widgets.cropCancelButton !is null);
  assert(widgets.cropCancelButton.name == "cropCancelButton");
  assert(widgets.cropCancelButton.getParent() is widgets.cropHintPopup);
  assert(widgets.cropCancelButton.components.pressAction !is null);
  assert(
    widgets.cropCancelButton.components.pressAction.event == events.cropCancel
  );
  assert(widgets.videoTimecodeOverlay !is null);
  assert(widgets.videoTimecodeOverlay.name == "videoTimecodeOverlay");
  assert(!widgets.videoTimecodeOverlay.visible);
  assert(widgets.busyIndicator.root !is null);
  assert(widgets.busyIndicator.state !is null);
  assert(widgets.busyIndicator.root.name == "busyIndicator");
  assert(!widgets.busyIndicator.root.visible);
  assert(widgets.muteButton !is null);
  assert(widgets.muteButton.name == "btnMute");
  assert(widgets.fullscreenButton !is null);
  assert(widgets.fullscreenButton.name == "btnFullscreen");
  assert(widgets.overlays.helpCard !is null);
  assert(widgets.overlays.infoCard !is null);
  assert(widgets.overlays.exportCard !is null);
  assert(widgets.tooltipLayer !is null);
  // content | dialogLayer | popupMenuLayer | tooltipLayer (topmost last).
  assert(widgets.root.getChildren().length == 4);
  assert(widgets.root.getChildren()[0] is widgets.content);
  assert(widgets.root.getChildren()[1] is widgets.dialogLayer);
  assert(widgets.root.getChildren()[2] is widgets.popupMenuLayer);
  assert(widgets.root.getChildren()[3] is widgets.tooltipLayer);
  assert(ui.getDialogLayer() is widgets.dialogLayer);
  assert(ui.getPopupMenuLayer() is widgets.popupMenuLayer);
  assert(ui.getTooltipLayer() is widgets.tooltipLayer);
  assert(widgets.dialogLayer.components.mouseEvent.mouseDown
    == events.overlayBackdropClick);
  foreach (card; [widgets.overlays.helpCard, widgets.overlays.infoCard,
      widgets.overlays.exportCard]) {
    assert(card.getParent() is widgets.dialogLayer);
  }

  // Nothing on the main screen (transport buttons, timeline scrollbar)
  // takes keyboard focus; only the modal dialogs do.
  void verifyNoFocus(Widget w) {
    if (w is widgets.dialogLayer || w is widgets.tooltipLayer) {
      return;
    }
    assert(w.components.focus is null, "Focusable main widget: " ~ w.name);
    foreach (child; w.getChildren()) {
      verifyNoFocus(child);
    }
  }
  verifyNoFocus(widgets.root);
  ui.focusWidget(widgets.playButton);
  assert(ui.getFocusedWidget() is null);
  // The shown dialog layer is the modal focus scope.
  showDialog(ui, widgets.overlays.helpCard);
  ui.focusWidget(widgets.overlays.helpTextBox);
  assert(ui.getFocusedWidget() is widgets.overlays.helpTextBox);
  assert(ui.focusGroupWithName("dialogLayer"));
  assert(ui.getFocusedWidget().isChildOf(widgets.overlays.helpCard));
  closeAllDialogs(ui);
  ui.clearFocus();

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.getChildren()) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(widgets.root);
}

unittest {
  // computeCropOverlayGeometry produces 4 non-overlapping strips & 8 handles.
  auto st = new CropOverlayState();
  st.cropEnabled = true;
  st.selectionActive = true;
  st.sourceWidth = 100;
  st.sourceHeight = 50;
  st.cropRect = CropRect(20, 10, 50, 25);
  const auto geom = computeCropOverlayGeometry(RectF(10, 20, 200, 100), st);
  assert(geom.videoRect == RectF(10, 20, 200, 100));
  assert(geom.keptRect == RectF(50, 40, 100, 50));
  assert(geom.dimStrips[0] == RectF(10, 20, 200, 20));
  assert(geom.dimStrips[1] == RectF(10, 90, 200, 30));
  assert(geom.dimStrips[2] == RectF(10, 40, 40, 50));
  assert(geom.dimStrips[3] == RectF(150, 40, 60, 50));
  assert(geom.handles[0] == RectF(46, 36, 8, 8));
  assert(geom.handles[3] == RectF(146, 86, 8, 8));
  assert(geom.handles[4] == RectF(96, 36, 8, 8));
  assert(geom.handles[7] == RectF(146, 61, 8, 8));
}

unittest {
  // CustomDraw Canvas translation vs Renderer absolute coordinate space:
  // verify computeCropOverlayGeometry maps local crop coords into an offset
  // absArea (representing Canvas transform e/f) and drawCropOverlay guards.
  auto st = new CropOverlayState();
  st.cropEnabled = true;
  st.selectionActive = true;
  st.sourceWidth = 100;
  st.sourceHeight = 50;
  st.cropRect = CropRect(10, 5, 80, 40);

  const auto geom = computeCropOverlayGeometry(
    RectF(20.0f, 30.0f, 200.0f, 100.0f), st
  );
  assert(geom.videoRect == RectF(20.0f, 30.0f, 200.0f, 100.0f));
  assert(geom.keptRect == RectF(40.0f, 40.0f, 160.0f, 80.0f));
  drawCropOverlay(null, new Widget(2), st);
}
