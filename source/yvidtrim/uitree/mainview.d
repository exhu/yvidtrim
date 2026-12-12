/**
 * Declarative widget tree construction for the `yvidtrim` main player window.
 */
module yvidtrim.uitree.mainview;

import yguilib.render.render_types : ColorF, RectF;
import yguilib.style : WidgetColors;
import yguilib.commands.registry : CommandDef;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.scrollbars : DragState, ScrollbarModel, ScrollPos;
import yguilib.controls.ui_layers : UiLayers, UiLayersBuilder;
import yguilib.model : ModelTracker;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.layout_comp : AlignItems, JustifyContent;
import yguilib.widgets.switcher_comp : SwitcherModel;
import yguilib.widgets.text_edit_comp : TextEditPayload;
import yguilib.widgets.tooltip_comp : Tooltip;
import yguilib.video.frame : VideoEos;
import yguilib.widgets.video_comp : VideoFit, VideoPresented,
  VideoStream;
import yguilib.events.event_id : EventId;
import yguilib.events.payload : ViewEventDef;
import yvidtrim.commands : YvidtrimCommands;
import yvidtrim.uitree.busy_indicator : buildBusyIndicator,
  BusyIndicatorWidgets;
import yvidtrim.uitree.overlays : buildOverlays, OverlayWidgets;
import yvidtrim.uitree.timeline : buildTimelineBar, TimelineWidgets;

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
  /// View event emitted when a Help or Info Close button is clicked.
  EventId overlayClose;
  /// View event emitted when the jump-to-timecode field commits (Enter).
  ViewEventDef!TextEditPayload jumpEdited;
  /// View event emitted when the Export VirtList visible window changes.
  EventId exportLogChanged;
  /// View event emitted when the Export Cancel/Close button is clicked.
  EventId exportAction;
  /// View event posted from the background export worker to wake the main loop.
  EventId exportUpdate;
}

/// Resting colors for the Loop toggle button when loop is disabled.
enum loopOffColors = WidgetColors(
  ColorF(0.20f, 0.22f, 0.28f, 1.0f),
  ColorF(0.35f, 0.38f, 0.48f, 1.0f),
  ColorF(0.95f, 0.95f, 0.95f, 1.0f)
);

/// Resting colors for the Loop toggle button when loop is enabled.
enum loopOnColors = WidgetColors(
  ColorF(0.16f, 0.44f, 0.62f, 1.0f),
  ColorF(0.34f, 0.76f, 0.96f, 1.0f),
  ColorF(1.0f, 1.0f, 1.0f, 1.0f)
);

/// Resting colors for the Mute toggle button when audio is muted.
enum muteOnColors = WidgetColors(
  ColorF(0.58f, 0.20f, 0.20f, 1.0f),
  ColorF(0.88f, 0.36f, 0.36f, 1.0f),
  ColorF(1.0f, 1.0f, 1.0f, 1.0f)
);

/// Widget handles belonging to the `yvidtrim` main window tree.
struct MainViewWidgets {
  Widget root;
  Widget content;
  Widget videoViewport;
  Widget videoContentSwitcher;
  Widget videoSurface;
  Widget noVideoLabel;
  Widget hudBadge;
  BusyIndicatorWidgets busyIndicator;
  Widget videoTimecodeOverlay;
  TimelineWidgets timeline;
  Widget infoStrip;
  Widget timecodeLabel;
  Widget marksLabel;
  Widget filenameLabel;
  Widget transportBar;
  Widget playButton;
  Widget loopButton;
  Widget muteButton;
  Widget fullscreenButton;
  Widget dialogLayer;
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
  ref ModelTracker!ScrollbarModel sbTracker,
  in MainEvents events
) {
  assert(ui !is null, "UiSystem must not be null");

  MainViewWidgets widgets;
  buildRootLayers(ui, widgets, events.overlayBackdropClick);

  buildViewport(ui, widgets, stream, events.videoPresented.id);
  widgets.timeline = buildTimelineBar(
    ui, widgets.content, sbTracker,
    events.timelineSeek.id, events.timelineDrag.id
  );
  buildInfoStrip(ui, widgets);
  buildTransportBar(
    ui, widgets, ui.getCommands().getEventRegistry().set!YvidtrimCommands()
  );
  widgets.overlays = buildOverlays(
    ui, events.overlayClose, events.jumpEdited.id,
    events.exportLogChanged, events.exportAction
  );
  return widgets;
}

private:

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
    .bgColor(ColorF(0.06f, 0.07f, 0.09f, 1.0f))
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
  string caption;
  float width;
  CommandDef command;
}

void buildViewport(
  UiSystem ui,
  ref MainViewWidgets widgets,
  VideoStream stream,
  EventId videoPresentedEvent
) {
  widgets.videoViewport = WidgetBuilder.make(ui)
    .parent(widgets.content)
    .name("videoViewport")
    .rect(RectF(0, 0, 1280, 630))
    .fractionWidth(1.0f)
    .fractionHeight(1.0f)
    .minHeight(1.0f)
    .flexColumn()
    .justify(JustifyContent.center)
    .alignItems(AlignItems.center)
    .clipChildren(true)
    .bg(ColorF(0.03f, 0.03f, 0.04f, 1.0f))
    .build();

  auto swModel = new SwitcherModel();
  swModel.selectName(stream !is null ? "videoSurface" : "noVideoLabel");
  auto swTracker = ModelTracker!SwitcherModel(swModel);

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
    .switcher(swTracker)
    .build();

  widgets.videoSurface = makeVideoSurfaceWidget(
    ui, widgets.videoContentSwitcher, stream, videoPresentedEvent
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

  widgets.hudBadge = WidgetBuilder.make(ui)
    .parent(widgets.videoViewport)
    .name("hudBadge")
    .rect(RectF(12, 12, 80, 26))
    .autoSize()
    .anchorLeft(12.0f)
    .anchorTop(12.0f)
    .paddingVh(4.0f, 10.0f)
    .roundBg(ColorF(0.08f, 0.10f, 0.14f, 0.84f))
    .bgRadius(5.0f)
    .border(ColorF(0.32f, 0.42f, 0.56f, 0.90f))
    .borderWidth(1.0f)
    .text("")
    .textColor(ColorF(0.95f, 0.97f, 1.0f, 1.0f))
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

void buildInfoStrip(UiSystem ui, ref MainViewWidgets widgets) {
  widgets.infoStrip = WidgetBuilder.make(ui)
    .parent(widgets.content)
    .name("infoStrip")
    .rect(RectF(0, 0, 1280, 24))
    .fractionWidth(1.0f)
    .fixedHeight(24.0f)
    .paddingVh(0.0f, 12.0f)
    .flexRow()
    .gap(12.0f)
    .justify(JustifyContent.spaceBetween)
    .alignItems(AlignItems.center)
    .bg(ColorF(0.10f, 0.11f, 0.14f, 1.0f))
    .build();

  widgets.timecodeLabel = WidgetBuilder.make(ui)
    .parent(widgets.infoStrip)
    .name("timecodeLabel")
    .rect(RectF(0, 0, 280, 18))
    .autoSize()
    .text("00:00:00:00 / 00:00:00:00  frame 0  [0.0x]")
    .textColor(ColorF(0.92f, 0.94f, 0.98f, 1.0f))
    .fontSize(12.0f)
    .ellipsis(false)
    .build();

  widgets.marksLabel = WidgetBuilder.make(ui)
    .parent(widgets.infoStrip)
    .name("marksLabel")
    .rect(RectF(0, 0, 340, 18))
    .autoSize()
    .text("In 00:00:00:00  Out 00:00:00:00  (Dur 00:00:00:00)")
    .textColor(ColorF(0.74f, 0.84f, 0.95f, 1.0f))
    .fontSize(12.0f)
    .ellipsis(false)
    .build();

  widgets.filenameLabel = WidgetBuilder.make(ui)
    .parent(widgets.infoStrip)
    .name("filenameLabel")
    .rect(RectF(0, 0, 240, 18))
    .fractionWidth(1.0f)
    .minWidth(48.0f)
    .autoHeight()
    .text("")
    .textColor(ColorF(0.76f, 0.79f, 0.85f, 1.0f))
    .fontSize(12.0f)
    .textAlign(TextLabel.Alignment.right)
    .ellipsis(true)
    .component(Tooltip.captionWhenTruncated())
    .build();
}

void buildTransportBar(
  UiSystem ui,
  ref MainViewWidgets widgets,
  in YvidtrimCommands cmds
) {
  auto bar = WidgetBuilder.make(ui)
    .parent(widgets.content)
    .name("transportBar")
    .rect(RectF(0, 0, 1280, 38))
    .fractionWidth(1.0f)
    .fixedHeight(38.0f)
    .paddingVh(4.0f, 10.0f)
    .flexRow()
    .gap(6.0f)
    .justify(JustifyContent.center)
    .alignItems(AlignItems.center)
    .bg(ColorF(0.08f, 0.09f, 0.12f, 1.0f))
    .build();
  widgets.transportBar = bar;

  addNavButtons(ui, bar, widgets, cmds);
  makeSeparator(ui, bar, "transportSep1");
  addMarkButtons(ui, bar, widgets, cmds);
  makeSeparator(ui, bar, "transportSep2");
  addUtilityButtons(ui, bar, widgets, cmds);
}

void addNavButtons(
  UiSystem ui,
  Widget bar,
  ref MainViewWidgets widgets,
  in YvidtrimCommands cmds
) {
  const TransportBtnSpec[7] specs = [
    TransportBtnSpec("btnBegin", "|<", 36.0f, cmds.jumpStart),
    TransportBtnSpec("btnRewind", "<<", 36.0f, cmds.shuttleJ),
    TransportBtnSpec("btnPrevFrame", "<|", 36.0f, cmds.stepFrameBack),
    TransportBtnSpec("btnPlay", "Play", 64.0f, cmds.playPause),
    TransportBtnSpec("btnNextFrame", "|>", 36.0f, cmds.stepFrameFwd),
    TransportBtnSpec("btnForward", ">>", 36.0f, cmds.shuttleL),
    TransportBtnSpec("btnEnd", ">|", 36.0f, cmds.jumpEnd),
  ];
  foreach (ref const spec; specs) {
    Widget btn = makeTransportButton(ui, bar, spec);
    if (spec.name == "btnPlay") {
      widgets.playButton = btn;
    }
  }
}

void addMarkButtons(
  UiSystem ui,
  Widget bar,
  ref MainViewWidgets widgets,
  in YvidtrimCommands cmds
) {
  const TransportBtnSpec[3] specs = [
    TransportBtnSpec("btnMarkIn", "In", 42.0f, cmds.markIn),
    TransportBtnSpec("btnMarkOut", "Out", 46.0f, cmds.markOut),
    TransportBtnSpec("btnLoop", "Loop", 76.0f, cmds.toggleLoop),
  ];
  foreach (ref const spec; specs) {
    Widget btn = spec.name == "btnLoop"
      ? makeToggleTransportButton(ui, bar, spec, loopOnColors)
      : makeTransportButton(ui, bar, spec);
    if (spec.name == "btnLoop") {
      widgets.loopButton = btn;
    }
  }
}

void addUtilityButtons(
  UiSystem ui,
  Widget bar,
  ref MainViewWidgets widgets,
  in YvidtrimCommands cmds
) {
  const TransportBtnSpec[5] specs = [
    TransportBtnSpec("btnMute", "Mute", 58.0f, cmds.mute),
    TransportBtnSpec("btnFullscreen", "Full", 48.0f, cmds.fullscreen),
    TransportBtnSpec("btnOptions", "Opts", 52.0f, cmds.options),
    TransportBtnSpec("btnInfo", "Info", 50.0f, cmds.info),
    TransportBtnSpec("btnHelp", "?", 34.0f, cmds.help),
  ];
  foreach (ref const spec; specs) {
    Widget btn;
    if (spec.name == "btnMute") {
      btn = makeToggleTransportButton(ui, bar, spec, muteOnColors);
      widgets.muteButton = btn;
    } else if (spec.name == "btnFullscreen") {
      btn = makeToggleTransportButton(ui, bar, spec, loopOnColors);
      widgets.fullscreenButton = btn;
    } else {
      btn = makeTransportButton(ui, bar, spec);
    }
  }
}

Widget makeToggleTransportButton(
  UiSystem ui,
  Widget parent,
  in TransportBtnSpec spec,
  in WidgetColors checkedCols
) {
  ButtonBuilder b;
  return b.name(spec.name)
    .text(spec.caption)
    .fixedSize(spec.width, 28.0f)
    .radius(4.0f)
    .padding(4.0f, 8.0f)
    .fontSize(12.5f)
    .command(spec.command)
    .checkedColors(checkedCols)
    .focusable(false)
    .build(ui, parent, RectF(0, 0, spec.width, 28.0f));
}

Widget makeTransportButton(
  UiSystem ui,
  Widget parent,
  in TransportBtnSpec spec
) {
  ButtonBuilder b;
  return b.name(spec.name)
    .text(spec.caption)
    .fixedSize(spec.width, 28.0f)
    .radius(4.0f)
    .padding(4.0f, 8.0f)
    .fontSize(12.5f)
    .command(spec.command)
    // Every transport button has a keyboard shortcut, and Space/Enter
    // belong to the player, so the buttons never take keyboard focus.
    .focusable(false)
    .build(ui, parent, RectF(0, 0, spec.width, 28.0f));
}

Widget makeSeparator(UiSystem ui, Widget parent, string sepName) {
  return WidgetBuilder.make(ui)
    .parent(parent)
    .name(sepName)
    .rect(RectF(0, 0, 1, 22))
    .fixedSize(1.0f, 22.0f)
    .marginHorizontal(4.0f)
    .bg(ColorF(0.24f, 0.27f, 0.34f, 1.0f))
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
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  auto widgets = makeMainViewWidgets(ui, null, sbTracker, events);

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
  assert(widgets.infoStrip.components.size.height.mode == SizingMode.fixed);
  assert(widgets.transportBar.components.size.height.mode ==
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
