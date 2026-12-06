/**
 * Declarative widget tree construction for the `yvidtrim` main player window.
 */
module yvidtrim.uitree.mainview;

import yguilib.common : WidgetColors;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.scrollbars : ScrollbarModel;
import yguilib.controls.ui_layers : UiLayers, UiLayersBuilder;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.drawing_components : TextLabel;
import yguilib.widget.layout_components : AlignItems, JustifyContent;
import yguilib.widget.switcher_comp : SwitcherModel;
import yguilib.widget.tooltip_comp : Tooltip;
import yguilib.widget.video_components : VideoFit, VideoStream;
import yguilib.events.event_id : EventRegistry;
import yvidtrim.controller : exportUpdateEvent;
import yvidtrim.media.player : videoEosEvent;
import yvidtrim.uitree.busy_indicator : buildBusyIndicator,
  BusyIndicatorWidgets;
import yvidtrim.uitree.overlays : buildOverlays, exportActionEvent,
  exportLogChangedEvent, overlayBackdropClickEvent, overlayCloseEvent,
  OverlayWidgets;
import yvidtrim.uitree.timeline : buildTimelineBar, timelineDragEvent,
  timelineSeekEvent, TimelineWidgets;

/// View event emitted by `VideoSurface` when a video frame is presented.
enum videoPresentedEvent = "yvidtrimVideoPresented";

/// Transport and mark button view event names.
enum transportBeginEvent = "yvidtrimBegin";
enum transportRewindEvent = "yvidtrimRewind";
enum transportPrevFrameEvent = "yvidtrimPrevFrame";
enum transportPlayEvent = "yvidtrimPlay";
enum transportNextFrameEvent = "yvidtrimNextFrame";
enum transportForwardEvent = "yvidtrimForward";
enum transportEndEvent = "yvidtrimEnd";
enum transportMarkInEvent = "yvidtrimMarkIn";
enum transportMarkOutEvent = "yvidtrimMarkOut";
enum transportLoopEvent = "yvidtrimLoop";
enum transportMuteEvent = "yvidtrimMute";
enum transportFullscreenEvent = "yvidtrimFullscreen";
enum transportInfoEvent = "yvidtrimInfo";
enum transportHelpEvent = "yvidtrimHelp";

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
  ref ModelTracker!ScrollbarModel sbTracker
) {
  assert(ui !is null, "UiSystem must not be null");
  registerLegacyEventNames(ui.events());

  MainViewWidgets widgets;
  buildRootLayers(ui, widgets);

  buildViewport(ui, widgets, stream);
  widgets.timeline = buildTimelineBar(ui, widgets.content, sbTracker);
  buildInfoStrip(ui, widgets);
  buildTransportBar(ui, widgets);
  widgets.overlays = buildOverlays(ui);
  return widgets;
}

/// Temporary (removed in phase 5): registers every old string event-name
/// constant of yvidtrim, including `exportUpdateEvent` and `videoEosEvent`
/// which only reach the bridge from other threads, so the string-taking
/// builder overloads and the `ViewAppEventBuilder` bridge resolve them.
/// Idempotent; main thread only.
void registerLegacyEventNames(EventRegistry registry) {
  assert(registry !is null);
  static immutable string[] names = [
    videoPresentedEvent,
    transportBeginEvent,
    transportRewindEvent,
    transportPrevFrameEvent,
    transportPlayEvent,
    transportNextFrameEvent,
    transportForwardEvent,
    transportEndEvent,
    transportMarkInEvent,
    transportMarkOutEvent,
    transportLoopEvent,
    transportMuteEvent,
    transportFullscreenEvent,
    transportInfoEvent,
    transportHelpEvent,
    timelineSeekEvent,
    timelineDragEvent,
    overlayBackdropClickEvent,
    overlayCloseEvent,
    exportLogChangedEvent,
    exportActionEvent,
    exportUpdateEvent,
    videoEosEvent,
  ];
  foreach (name; names) {
    registry.register(name);
  }
}
private:

/**
 * Builds the default window UI tree:
 * `root -> content | dialogLayer | popupMenuLayer | tooltipLayer`.
 * The Help, Info and Export dialogs go under `dialogLayer`, whose backdrop
 * click emits `overlayBackdropClickEvent`.
 */
void buildRootLayers(UiSystem ui, ref MainViewWidgets widgets) {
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
  layersBuilder.dialog.backdropMouseDownEvent(overlayBackdropClickEvent);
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
  string eventName;
  string hint;
}

void buildViewport(
  UiSystem ui,
  ref MainViewWidgets widgets,
  VideoStream stream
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
    ui, widgets.videoContentSwitcher, stream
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
  VideoStream stream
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
    .tooltipComponent(Tooltip.captionWhenTruncated())
    .build();
}

void buildTransportBar(UiSystem ui, ref MainViewWidgets widgets) {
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

  addNavButtons(ui, bar, widgets);
  makeSeparator(ui, bar, "transportSep1");
  addMarkButtons(ui, bar, widgets);
  makeSeparator(ui, bar, "transportSep2");
  addUtilityButtons(ui, bar, widgets);
}

void addNavButtons(UiSystem ui, Widget bar, ref MainViewWidgets widgets) {
  static immutable TransportBtnSpec[7] specs = [
    TransportBtnSpec("btnBegin", "|<", 36.0f, transportBeginEvent,
      "Jump to start (Home)"),
    TransportBtnSpec("btnRewind", "<<", 36.0f, transportRewindEvent,
      "Shuttle backward (J)"),
    TransportBtnSpec("btnPrevFrame", "<|", 36.0f, transportPrevFrameEvent,
      "Previous frame ([ / Left)"),
    TransportBtnSpec("btnPlay", "Play", 64.0f, transportPlayEvent,
      "Play / Pause (Space / K)"),
    TransportBtnSpec("btnNextFrame", "|>", 36.0f, transportNextFrameEvent,
      "Next frame (] / Right)"),
    TransportBtnSpec("btnForward", ">>", 36.0f, transportForwardEvent,
      "Shuttle forward (L)"),
    TransportBtnSpec("btnEnd", ">|", 36.0f, transportEndEvent,
      "Jump to end (End)"),
  ];
  foreach (ref spec; specs) {
    Widget btn = makeTransportButton(ui, bar, spec);
    if (spec.name == "btnPlay") {
      widgets.playButton = btn;
    }
  }
}

void addMarkButtons(UiSystem ui, Widget bar, ref MainViewWidgets widgets) {
  static immutable TransportBtnSpec[3] specs = [
    TransportBtnSpec("btnMarkIn", "In", 42.0f, transportMarkInEvent,
      "Set Mark In (i)"),
    TransportBtnSpec("btnMarkOut", "Out", 46.0f, transportMarkOutEvent,
      "Set Mark Out (o)"),
    TransportBtnSpec("btnLoop", "Loop", 76.0f, transportLoopEvent,
      "Toggle loop between In and Out (Shift+L)"),
  ];
  foreach (ref spec; specs) {
    Widget btn = makeTransportButton(ui, bar, spec);
    if (spec.name == "btnLoop") {
      widgets.loopButton = btn;
    }
  }
}

void addUtilityButtons(UiSystem ui, Widget bar, ref MainViewWidgets widgets) {
  static immutable TransportBtnSpec[4] specs = [
    TransportBtnSpec("btnMute", "Mute", 58.0f, transportMuteEvent,
      "Toggle sound mute (M)"),
    TransportBtnSpec("btnFullscreen", "Full", 48.0f, transportFullscreenEvent,
      "Toggle fullscreen (F)"),
    TransportBtnSpec("btnInfo", "Info", 50.0f, transportInfoEvent,
      "Media Information (Ctrl+Alt+I)"),
    TransportBtnSpec("btnHelp", "?", 34.0f, transportHelpEvent,
      "Keyboard Shortcuts (?)"),
  ];
  foreach (ref spec; specs) {
    Widget btn = makeTransportButton(ui, bar, spec);
    if (spec.name == "btnMute") {
      widgets.muteButton = btn;
    } else if (spec.name == "btnFullscreen") {
      widgets.fullscreenButton = btn;
    }
  }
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
    .action(spec.eventName)
    .tooltipText(spec.hint)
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
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widget.layout_components : SizingMode;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));
  ui.pushController(registerScrollableTextBox(ui));
  auto sbTracker = ModelTracker!ScrollbarModel(new ScrollbarModel());
  auto widgets = makeMainViewWidgets(ui, null, sbTracker);

  assert(widgets.root !is null);
  assert(widgets.root.name == "mainRoot");
  assert(widgets.content !is null);
  assert(widgets.content.name == "mainContent");
  assert(widgets.videoViewport.parent is widgets.content);
  assert(widgets.timeline.root.parent is widgets.content);
  assert(widgets.infoStrip.parent is widgets.content);
  assert(widgets.transportBar.parent is widgets.content);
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
  assert(widgets.root.children.length == 4);
  assert(widgets.root.children[0] is widgets.content);
  assert(widgets.root.children[1] is widgets.dialogLayer);
  assert(widgets.root.children[2] is widgets.popupMenuLayer);
  assert(widgets.root.children[3] is widgets.tooltipLayer);
  assert(ui.dialogLayer() is widgets.dialogLayer);
  assert(ui.popupMenuLayer() is widgets.popupMenuLayer);
  assert(ui.tooltipLayer() is widgets.tooltipLayer);
  assert(widgets.dialogLayer.components.mouseEvent.mouseDown
    == ui.events().find(overlayBackdropClickEvent));
  foreach (card; [widgets.overlays.helpCard, widgets.overlays.infoCard,
      widgets.overlays.exportCard]) {
    assert(card.parent is widgets.dialogLayer);
  }

  // Nothing on the main screen (transport buttons, timeline scrollbar)
  // takes keyboard focus; only the modal dialogs do.
  void verifyNoFocus(Widget w) {
    if (w is widgets.dialogLayer || w is widgets.tooltipLayer) {
      return;
    }
    assert(w.components.focus is null, "Focusable main widget: " ~ w.name);
    foreach (child; w.children) {
      verifyNoFocus(child);
    }
  }
  verifyNoFocus(widgets.root);
  ui.focusWidget(widgets.playButton);
  assert(ui.focusedWidget() is null);
  // The shown dialog layer is the modal focus scope.
  showDialog(ui, widgets.overlays.helpCard);
  ui.focusWidget(widgets.overlays.helpTextBox);
  assert(ui.focusedWidget() is widgets.overlays.helpTextBox);
  assert(ui.focusGroupWithName("dialogLayer"));
  assert(ui.focusedWidget().isChildOf(widgets.overlays.helpCard));
  closeAllDialogs(ui);
  ui.clearFocus();

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.children) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(widgets.root);
}
