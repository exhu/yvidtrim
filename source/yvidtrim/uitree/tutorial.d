/**
 * Tutorial overlay: pages of arrows and labels over the real controls of the
 * main window, shown as a transparent dialog card over the whole window.
 *
 * ```
 * tutorialCard (the whole window, a press shows the next page)
 *  +-- tutorialHeader (has the focus and the keys)
 *  |    +-- tutorialNav: previous, title with "1/3", next, X
 *  |    +-- tutorialHint
 *  +-- tutorialPage1 .. 3 (the whole card, only the current one is visible)
 *       +-- arrows, attached to the controls
 *       +-- labels and the info panel, attached to the ends of the arrows
 * ```
 */
module yvidtrim.uitree.tutorial;

import yguilib.commands.registry : CommandDef;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.dialog : dialogCloseButton;
import yguilib.controls.options : ActivationOptions, ControlOptions,
  SizeOptions;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : KeyChord, Keycode, Scancode;
import yguilib.render.canvas : Canvas;
import yguilib.render.canvas_types : FillStyle, StrokeStyle;
import yguilib.render.path2d : Path2d;
import yguilib.render.render_types : PointF, RectF;
import yguilib.render.renderer : Renderer;
import yguilib.theme : ColorRole, ThemeColor, ThemeModel;
import yguilib.uisystem : UiSystem;
import yguilib.utils.uiscale : UiScaleCommands;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.input_comp : KeyEvents;
import yguilib.widgets.layout_comp : AlignItems, AttachedTo, JustifyContent;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_sync : updateCaption, updateInputEnabled,
  updateVisibility;
import yvidtrim.commands : YvidtrimCommands;
import yvidtrim.model : tutorialPageCount;
import yvidtrim.uitree.callouts : ArrowGrowth, arrowThickness, attachAtSide,
  Callout, CalloutLayoutSystem, CalloutPage, CalloutSpec,
  firstArrowLength, LabelSide, PanelRow;

/// Widgets of the tutorial overlay.
struct TutorialWidgets {
  /// The dialog card to pass to `showDialog`.
  Widget card;
  /// Focus it when the card is shown, so that the keys change the page.
  Widget header;
  /// "Previous page" button, disabled on the first page.
  Widget prevBtn;
  /// Title and number of the page.
  Widget titleLabel;
  /// Containers of the callouts of each page.
  Widget[tutorialPageCount] pages;
}

/// Events sent by the tutorial overlay.
struct TutorialEvents {
  /// Shows the next page, or closes the overlay on the last one.
  EventId next;
  /// Shows the previous page.
  EventId prev;
  EventId close;
}

/**
 * Builds the hidden tutorial card under `layer`, the dialog layer, with the
 * first page shown. A mouse or touch press anywhere but on a button sends
 * `events.next`. The controls are found by their `AttachId`; a control that is
 * not shown has no callout.
 */
TutorialWidgets buildTutorial(
  UiSystem ui, Widget layer, in TutorialEvents events
) {
  assert(ui !is null, "UiSystem must not be null");
  assert(layer !is null, "dialog layer must not be null");

  TutorialWidgets tw;
  tw.card = WidgetBuilder.make(ui)
    .parent(layer)
    .name("tutorialCard")
    .autoSize()
    .anchorLeft(0.0f)
    .anchorTop(0.0f)
    .anchorRight(0.0f)
    .anchorBottom(0.0f)
    .paddingAll(cardPadding)
    // The label of the status bar reaches the bottom edge.
    .paddingBottom(0.0f)
    .flexColumn()
    .justify(JustifyContent.start)
    .alignItems(AlignItems.center)
    .visible(false)
    .onMouseDown(events.next)
    .build();
  buildHeader(ui, tw, events);

  CalloutPage[] pages;
  foreach (i, spec; pageSpecs(ui)) {
    pages ~= buildPage(ui, tw.card, i, spec);
    tw.pages[i] = pages[i].root;
  }
  ui.registerWidgetSystem(new CalloutLayoutSystem(tw.header, pages));
  showTutorialPage(tw, 0);
  return tw;
}

/// Makes the 0-based `page` the visible one and updates the header.
void showTutorialPage(ref TutorialWidgets tw, size_t page) {
  assert(page < tutorialPageCount, "no such tutorial page");
  foreach (i, root; tw.pages) {
    updateVisibility(root, i == page);
  }
  updateCaption(tw.titleLabel, pageCaption(page));
  updateInputEnabled(tw.prevBtn, page > 0);
}

private:

enum float cardPadding = 8.0f;
enum float zoomArrowLength = 36.0f;
/// Width of the first column of the info panel.
enum float panelNameWidth = 100.0f;
enum arrowColor = ThemeColor.fromRole(ColorRole.accent);
/// Keeps the arrows readable on any background.
enum arrowOutlineColor = ThemeColor.fromRole(ColorRole.onAccent);

static immutable string[tutorialPageCount] pageTitles = [
  "Playback", "Cut and export", "Options and help",
];

/// The title of the 0-based `page` with its number, e.g. "1/3  Playback".
string pageCaption(size_t page) {
  import std.format : format;

  return format("%d/%d  %s", page + 1, tutorialPageCount, pageTitles[page]);
}

/// The callouts of each page.
CalloutSpec[][tutorialPageCount] pageSpecs(UiSystem ui) {
  alias Side = LabelSide;

  auto registry = ui.getCommands().getEventRegistry();
  const c = registry.set!YvidtrimCommands();
  const scale = registry.set!UiScaleCommands();
  return [
    [
      // Near the left edge, clear of the labels of the first buttons.
      CalloutSpec("timecodeLabel", 0.05f, Side.right,
        "Time, click to jump", c.jumpTo),
      CalloutSpec("btnPlay", 0.5f, Side.left, "Play", c.playPause),
      CalloutSpec("btnNextFrame", 0.5f, Side.left, "Next frame",
        c.stepFrameFwd),
      CalloutSpec("btnStepMode", 0.5f, Side.right,
        "Step by frame, half speed or second", c.cycleStepMode),
      CalloutSpec("timelineBar", 0.58f, Side.right,
        "Timeline, click or drag to seek", CommandDef.init),
      CalloutSpec("btnMute", 0.5f, Side.right, "Mute", c.mute),
      CalloutSpec("btnFullscreen", 0.5f, Side.right, "Fullscreen",
        c.fullscreen),
      CalloutSpec("statusZoomLabel", 0.0f, Side.before,
        "Zoom, click for 100% / fit", c.zoomToggle),
    ],
    [
      CalloutSpec("btnMarkIn", 0.5f, Side.left, "Start of the cut", c.markIn),
      CalloutSpec("btnMarkOut", 0.5f, Side.left, "End of the cut",
        c.markOut),
      CalloutSpec("btnLoop", 0.5f, Side.right, "Loop the cut", c.toggleLoop),
      CalloutSpec("btnResetMarks", 0.5f, Side.right, "Reset the cut",
        c.resetMarks),
      CalloutSpec("btnSaveFrame", 0.5f, Side.right, "Save the frame as PNG",
        c.saveFrame),
      CalloutSpec("btnExport", 0.5f, Side.right, "Export the cut",
        c.exportCut),
    ],
    [
      CalloutSpec("btnPreview", 0.5f, Side.left, "Preview of the export",
        c.preview),
      CalloutSpec("btnOptions", 0.5f, Side.left, "Options", c.options, [
        // The tabs of the Options dialog.
        PanelRow("Crop", "Keep a part of the picture", [c.cropSelect]),
        PanelRow("Scale", "Change the picture size", [c.scaleOptions]),
        PanelRow("Flip/Rotate", "Mirror or turn the picture", null),
        PanelRow("Encode",
          "Re-encode to MP4, WebM, MKV or MOV, pick codecs and quality",
          null),
        PanelRow("Appearance/Behaviour",
          "Theme, control look, file dialog click, UI scale",
          [scale.up, scale.down]),
      ]),
      CalloutSpec("btnInfo", 0.5f, Side.right, "Media info", c.info),
      CalloutSpec("btnHelp", 0.5f, Side.right, "Help", c.help),
    ],
  ];
}

/// The text of `row` with the shortcuts of its commands that have one.
string rowText(UiSystem ui, in PanelRow row) {
  import std.array : join;

  string[] keys;
  foreach (ref const command; row.commands) {
    const string key =
      shortShortcut(ui.getCommands().shortcutText(command.id));
    if (key.length > 0) {
      keys ~= key;
    }
  }
  return keys.length == 0 ? row.text : row.text ~ ": " ~ keys.join(", ");
}

/// The text of `spec` with the shortcut of its command, if it has one.
string captionFromSpec(UiSystem ui, in CalloutSpec spec) {
  if (spec.command.id.isNull) {
    return spec.text;
  }
  const string keys =
    shortShortcut(ui.getCommands().shortcutText(spec.command.id));
  return keys.length == 0 ? spec.text : spec.text ~ ": " ~ keys;
}

/// The first shortcut of `CommandRegistry.shortcutText` if all are too long.
string shortShortcut(string keys) {
  import std.string : indexOf;

  enum size_t maxLength = 12;
  const ptrdiff_t end = keys.indexOf(" / ");
  return keys.length <= maxLength || end < 0 ? keys : keys[0 .. end];
}

/// Fills `tw.header`, `tw.prevBtn` and `tw.titleLabel`.
void buildHeader(UiSystem ui, ref TutorialWidgets tw, in TutorialEvents ev) {
  tw.header = WidgetBuilder.make(ui)
    .parent(tw.card)
    .name("tutorialHeader")
    .autoSize()
    .paddingVh(6.0f, 8.0f)
    .flexColumn()
    .gap(4.0f)
    .alignItems(AlignItems.center)
    .roundBg(ThemeColor.fromRole(ColorRole.surfaceRaised))
    .bgRadius(5.0f)
    .border(ThemeColor.fromRole(ColorRole.border))
    .borderWidth(1.0f)
    .focus(false)
    .component(makeHeaderKeys(ev))
    .build();
  Widget nav = WidgetBuilder.make(ui)
    .parent(tw.header)
    .name("tutorialNav")
    .autoSize()
    .flexRow()
    .gap(8.0f)
    .alignItems(AlignItems.center)
    .build();
  tw.prevBtn = buildHeaderButton(ui, nav, "tutorialPrevBtn", "<", ev.prev);
  tw.titleLabel = WidgetBuilder.make(ui)
    .parent(nav)
    .name("tutorialTitle")
    .autoSize()
    .text(pageCaption(0))
    .textColor(ThemeColor.fromRole(ColorRole.text))
    .fontSize(15.0f)
    .textAlign(TextLabel.Alignment.center)
    .ellipsis(false)
    .build();
  // The buttons stay in place when the page changes.
  foreach (page; 0 .. tutorialPageCount) {
    tw.titleLabel.components.textLabel.sizeCaptions ~= pageCaption(page);
  }
  buildHeaderButton(ui, nav, "tutorialNextBtn", ">", ev.next);
  dialogCloseButton("tutorialCloseBtn", ev.close, headerButtonHeight)
    // The header keeps the focus, and with it the keys.
    .options(ControlOptions().withFocusable(false))
    .build(ui, nav, RectF(0, 0, headerButtonHeight, headerButtonHeight));
  WidgetBuilder.make(ui)
    .parent(tw.header)
    .name("tutorialHint")
    .autoSize()
    .text("Click or Space: next, Left: back, Esc: close")
    .textColor(ThemeColor.fromRole(ColorRole.textMuted))
    .fontSize(12.0f)
    .ellipsis(false)
    .build();
}

KeyEvents makeHeaderKeys(in TutorialEvents ev) {
  KeyEvents.Binding bind(Keycode key, Scancode scancode, EventId event) {
    return KeyEvents.Binding(KeyChord(key, scancode, 0), event, false);
  }

  auto keys = new KeyEvents();
  keys.bindings = [
    bind(Keycode.space, Scancode.space, ev.next),
    bind(Keycode.return_, Scancode.return_, ev.next),
    bind(Keycode.kpEnter, Scancode.kpEnter, ev.next),
    bind(Keycode.right, Scancode.right, ev.next),
    bind(Keycode.left, Scancode.left, ev.prev),
    bind(Keycode.backspace, Scancode.backspace, ev.prev),
  ];
  keys.capturesFocused = true;
  // Also work if something takes the focus away.
  keys.worksUnfocused = true;
  return keys;
}

/// Height of the buttons of the tutorial header.
enum float headerButtonHeight = 26.0f;

Widget buildHeaderButton(
  UiSystem ui, Widget parent, string name, string text, EventId event
) {
  enum float minWidth = 34.0f;
  ButtonBuilder b;
  return b.name(name)
    .text(text)
    .radius(4.0f)
    .padding(3.0f, 10.0f)
    .sizing(SizeOptions()
      .withAutoWidth()
      .withMinWidth(minWidth)
      .withFixedHeight(headerButtonHeight))
    .activation(ActivationOptions.fromAction(event))
    // The header keeps the focus, and with it the keys.
    .options(ControlOptions().withFocusable(false))
    .build(ui, parent, RectF(0, 0, minWidth, headerButtonHeight));
}

/// Builds the hidden 0-based `page` with its arrows and labels.
CalloutPage buildPage(
  UiSystem ui, Widget card, size_t page, CalloutSpec[] specs
) {
  CalloutPage result;
  result.root = WidgetBuilder.make(ui)
    .parent(card)
    .name(pageName(page))
    .autoSize()
    .anchorLeft(0.0f)
    .anchorTop(0.0f)
    .anchorRight(0.0f)
    .anchorBottom(0.0f)
    .visible(false)
    .build();
  foreach (ref spec; specs) {
    result.callouts ~=
      Callout(spec, buildArrow(ui, result.root, page, spec), null);
  }
  // After all arrows, so that the labels are drawn over them.
  foreach (ref c; result.callouts) {
    c.label = c.spec.panelRows.length > 0
      ? buildPanel(ui, result.root, page, c.spec)
      : buildLabel(ui, result.root, page, c.spec);
  }
  return result;
}

Widget buildArrow(
  UiSystem ui, Widget root, size_t page, in CalloutSpec spec
) {
  const bool isDown = spec.side != LabelSide.before;
  auto path = new Path2d();
  auto growth = new ArrowGrowth();
  ThemeModel theme = ui.getTheme();
  return WidgetBuilder.make(ui)
    .parent(root)
    .name(arrowName(page, spec))
    // `CalloutLayoutSystem` sets the height of an arrow that points down.
    .fixedSize(
      isDown ? arrowThickness : zoomArrowLength,
      isDown ? firstArrowLength : arrowThickness
    )
    .attachId(arrowName(page, spec))
    .attachedTo(
      spec.target,
      isDown ? PointF(0.5f, 1.0f) : PointF(1.0f, 0.5f),
      isDown ? PointF(spec.targetX, 0.0f) : PointF(spec.targetX, 0.5f)
    )
    .component(growth)
    .onDraw((Renderer r, in Widget w) {
      const arrow = ArrowShape(w.getContentArea(), isDown, growth.progress);
      drawArrow(r.getCanvas(), path, arrow, theme);
    })
    .build();
}

Widget buildLabel(
  UiSystem ui, Widget root, size_t page, in CalloutSpec spec
) {
  // The status bar is too low for more than the text.
  const float padding = spec.side == LabelSide.before ? 0.0f : 2.0f;
  return labelBuilder(ui, root, page, spec)
    .paddingVh(padding, 8.0f)
    .text(captionFromSpec(ui, spec))
    .textColor(ThemeColor.fromRole(ColorRole.text))
    .fontSize(13.0f)
    .ellipsis(false)
    .build();
}

/// Builds the info panel: the caption of `spec` over a table of its rows.
Widget buildPanel(
  UiSystem ui, Widget root, size_t page, in CalloutSpec spec
) {
  Widget panel = labelBuilder(ui, root, page, spec)
    .paddingVh(6.0f, 10.0f)
    .flexColumn()
    .gap(3.0f)
    .alignItems(AlignItems.start)
    .build();
  const string name = labelName(page, spec);
  panelText(ui, panel, name ~ "Title", captionFromSpec(ui, spec))
    .fontSize(15.0f)
    .build();
  foreach (ref const row; spec.panelRows) {
    Widget line = WidgetBuilder.make(ui)
      .parent(panel)
      .name(name ~ row.name)
      .autoSize()
      .flexRow()
      .build();
    panelText(ui, line, name ~ row.name ~ "Name", row.name)
      .fixedWidth(panelNameWidth)
      .build();
    panelText(ui, line, name ~ row.name ~ "Text", rowText(ui, row))
      .textColor(ThemeColor.fromRole(ColorRole.textMuted))
      .build();
  }
  return panel;
}

WidgetBuilder panelText(
  UiSystem ui, Widget parent, string name, string text
) {
  return WidgetBuilder.make(ui)
    .parent(parent)
    .name(name)
    .autoSize()
    .text(text)
    .textColor(ThemeColor.fromRole(ColorRole.text))
    .fontSize(13.0f)
    .ellipsis(false);
}

/// The box of a label or of the info panel, attached to its arrow.
WidgetBuilder labelBuilder(
  UiSystem ui, Widget root, size_t page, in CalloutSpec spec
) {
  auto attached =
    new AttachedTo(arrowName(page, spec)).withKeepInParent(true);
  attachAtSide(attached, spec.side);
  return WidgetBuilder.make(ui)
    .parent(root)
    .name(labelName(page, spec))
    .autoSize()
    .roundBg(ThemeColor.fromRole(ColorRole.surfaceRaised))
    .bgRadius(4.0f)
    .border(arrowColor)
    .borderWidth(1.0f)
    .component(attached);
}

/// Name of the 0-based `page`, also the prefix of its arrows and labels.
string pageName(size_t page) {
  import std.conv : to;

  return "tutorialPage" ~ to!string(page + 1);
}

string arrowName(size_t page, in CalloutSpec spec) {
  return pageName(page) ~ "Arrow_" ~ spec.target;
}

string labelName(size_t page, in CalloutSpec spec) {
  return pageName(page) ~ "Label_" ~ spec.target;
}

struct ArrowShape {
  /// The place of the whole arrow.
  RectF area;
  /// Points down, else to the right.
  bool isDown;
  /// The drawn part of its length, from the tail: 0 = nothing, 1 = all.
  float progress;
}

/// Draws an outlined arrow along `arrow.area`.
void drawArrow(
  Canvas c, Path2d path, in ArrowShape arrow, const ThemeModel theme
) {
  import std.algorithm.comparison : min;

  enum float outline = 1.5f;
  enum float shaftHalf = 1.5f;
  enum float headHalf = 5.5f;
  enum float headLength = 9.0f;

  if (arrow.progress <= 0.0f) {
    return;
  }
  const RectF area = arrow.area;
  const bool isDown = arrow.isDown;

  // `along` runs from the tail to the tip, `across` from the middle line.
  PointF at(float along, float across) {
    return isDown
      ? PointF(area.x + area.width / 2.0f + across, area.y + along)
      : PointF(area.x + along, area.y + area.height / 2.0f + across);
  }

  const float tip =
    ((isDown ? area.height : area.width) - outline) * arrow.progress;
  // The head of a very short arrow is smaller.
  const float headScale = min(1.0f, tip / headLength);
  const float neck = tip - headLength * headScale;
  const float headSide = headHalf * headScale;
  path.clear();
  path.moveTo(at(0, -shaftHalf));
  path.lineTo(at(neck, -shaftHalf));
  path.lineTo(at(neck, -headSide));
  path.lineTo(at(tip, 0));
  path.lineTo(at(neck, headSide));
  path.lineTo(at(neck, shaftHalf));
  path.lineTo(at(0, shaftHalf));
  path.closePath();
  c.setStrokeStyle(StrokeStyle.solid(theme.colorFrom(arrowOutlineColor)));
  c.setLineWidth(2.0f * outline);
  c.stroke(path);
  c.setFillStyle(FillStyle.solid(theme.colorFrom(arrowColor)));
  c.fill(path);
}

version (unittest) {
  import yguilib.app : App;
  import yguilib.commands.registry : CommandPayload;
  import yguilib.controller : DefaultController, Effects;
  import yguilib.controls.scrollbars : ScrollbarModel;
  import yguilib.events.app_event : AppEvent;
  import yguilib.model_store : ModelHandle;
  import yguilib.timers : TimerId, TimerMode;
  import yguilib.widgets.system : SystemPhase, WidgetSystem,
    WidgetSystemContext;
  import yvidtrim.media.shuttle : ShuttleController;
  import yvidtrim.model : MainModel, OverlayKind, ViewportUiMode;
  import yvidtrim.uitree.callouts : windowPosFromWidget;
  import yvidtrim.uitree.mainview : MainEvents;
  import yvidtrim.view : MainView;

  /// Runs one step per timer tick, so that each sees the results of the
  /// events of the one before, and then quits.
  final class StepController : DefaultController {
    this(UiSystem ui, void delegate()[] steps) {
      super(ui);
      fSteps = steps;
    }

    override void onPush() {
      startTimer(20, TimerMode.repeat);
    }

    /// Delays the next step until `isReady`.
    void waitFor(bool delegate() isReady) {
      fIsReady = isReady;
      fWaitTicks = 0;
    }

    override Effects onTimer(TimerId id, float dt) {
      enum uint maxWaitTicks = 500;
      if (fIsReady !is null && !fIsReady()) {
        assert(++fWaitTicks < maxWaitTicks, "waited too long");
        return Effects();
      }
      fIsReady = null;
      if (fSteps.length == 0) {
        sendAppEvent(AppEvent(AppEvent.Kind.appQuit));
        return Effects();
      }
      auto step = fSteps[0];
      fSteps = fSteps[1 .. $];
      step();
      return Effects();
    }

  private:
    void delegate()[] fSteps;
    /// Null when not waiting.
    bool delegate() fIsReady;
    uint fWaitTicks;
  }

  /// Records the entrance progress and the rects of the overlay at every
  /// paint.
  final class PaintProbe : WidgetSystem {
    float[] painted;
    RectF[][] paintedRects;

    this(CalloutLayoutSystem callouts, Widget card) {
      assert(callouts !is null, "callouts must not be null");
      assert(card !is null, "card must not be null");
      fCallouts = callouts;
      fCard = card;
    }

    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.render;
    }

    override void render(ref WidgetSystemContext ctx) {
      painted ~= fCallouts.getEntranceProgress();
      RectF[] rects;
      addRects(fCard, rects);
      paintedRects ~= rects;
    }

  private:
    CalloutLayoutSystem fCallouts;
    Widget fCard;

    /// Adds the rects of the shown widgets of the tree of `w`.
    static void addRects(const Widget w, ref RectF[] rects) {
      if (w.visible) {
        rects ~= w.rect;
        foreach (child; w.getChildren()) {
          addRects(child, rects);
        }
      }
    }
  }

  /// The main window with a real event loop and a fake player.
  final class TutorialHarness {
    App app;
    UiSystem ui;
    MainEvents events;
    ModelHandle!MainModel model;
    ShuttleController shuttle;
    MainView view;
    StepController stepper;

    this(int width, int height) {
      import yguilib.controls.register : registerStandardControls;
      import yvidtrim.commands : registerYvidtrimCommands;
      import yvidtrim.controller : MainController, MainControllerParams;
      import yvidtrim.media.probe : KeyframeIndex, MediaInfo, StreamInfo,
        StreamKind;
      import yvidtrim.media.shuttle : FakeTransportHost, ShuttleParams;
      import yvidtrim.view : MainViewParams;

      app = App.makeAppWithTitleWh("tutorial_test", width, height);
      ui = app.getUi();
      registerStandardControls(ui);
      registerYvidtrimCommands(ui);
      events = ui.getEvents().registerSet!MainEvents("yvidtrim.main");
      auto m = new MainModel();
      m.viewportUiMode = ViewportUiMode.videoOnly;
      m.hasVideo = true;
      model = ui.getModelStore().registerShared(m);
      auto scrollbar = ui.getModelStore().registerShared(new ScrollbarModel());

      MediaInfo info;
      info.path = "/tmp/tutorial_sample.mp4";
      info.durationUs = 10_000_000;
      info.frameDurationUs = 40_000;
      info.lastPositionUs = 9_960_000;
      info.primaryVideoIndex = 0;
      StreamInfo video;
      video.kind = StreamKind.video;
      video.width = 1280;
      video.height = 720;
      info.streams = [video];
      ShuttleParams sp;
      sp.withHost(new FakeTransportHost())
        .withKeyframes(KeyframeIndex.init)
        .withDurationUs(info.durationUs)
        .withFrameDurationUs(info.frameDurationUs)
        .withLastPositionUs(info.lastPositionUs)
        .withHasVideo(true);
      shuttle = new ShuttleController(sp);

      MainViewParams vp;
      vp.withUi(ui)
        .withMainReader(model.reader())
        .withScrollbarHandle(scrollbar)
        .withEvents(events);
      view = new MainView(vp);
      app.withRootWidget(view.getRootWidget());
      MainControllerParams cp;
      cp.withUi(ui)
        .withModelHandle(model)
        .withScrollbarHandle(scrollbar)
        .withEvents(events)
        .withView(view)
        .withShuttle(shuttle)
        .withMediaInfo(info)
        .withKeyframes(KeyframeIndex.init);
      ui.pushController(new MainController(cp));
    }

    void run(void delegate()[] steps) {
      stepper = new StepController(ui, steps);
      ui.pushController(stepper);
      app.run();
    }

    OverlayKind overlay() {
      return model.get().activeOverlay;
    }

    void openTutorial() {
      send(events.tutorialStart);
    }

    void send(EventId id) {
      import yguilib.events.app_event : ViewAppEventBuilder;

      ui.sendAppEvent(ViewAppEventBuilder(id).build());
    }

    void pressKey(Keycode key, Scancode scancode) {
      const k = AppEvent.KeyData(0, key, scancode, 0, false);
      ui.sendAppEvent(AppEvent.keyEvent(AppEvent.Kind.keyDown, k));
      ui.sendAppEvent(AppEvent.keyEvent(AppEvent.Kind.keyUp, k));
    }

    /// Presses and releases `button` over the middle of `w`.
    void clickOn(const Widget w, ubyte button) {
      const RectF r = windowRect(w);
      AppEvent.MouseData m;
      m.x = r.x + r.width / 2.0f;
      m.y = r.y + r.height / 2.0f;
      m.button = button;
      ui.sendAppEvent(AppEvent.mouseEvent(AppEvent.Kind.mouseButtonDown, m));
      ui.sendAppEvent(AppEvent.mouseEvent(AppEvent.Kind.mouseButtonUp, m));
    }

    Widget find(string name) {
      Widget w = findWidget(view.getRootWidget(), (x) => x.name == name);
      assert(w !is null, "no widget " ~ name);
      return w;
    }

    /// Asserts that the tutorial shows the 0-based `page` and only it.
    void assertPage(size_t page) {
      assert(overlay() == OverlayKind.tutorial);
      assert(find("tutorialCard").visible && find("transportBar").visible);
      assert(model.get().tutorialPage == page);
      foreach (i; 0 .. tutorialPageCount) {
        assert(find(pageName(i)).visible == (i == page));
      }
      assert(find("tutorialTitle").components.textLabel.caption ==
        pageCaption(page));
      assert(find("tutorialPrevBtn").inputEnabled == (page > 0));
    }

    /// Asserts that the tutorial is closed and nothing reached the player.
    void assertClosed() {
      assert(overlay() == OverlayKind.none);
      assert(!find("tutorialCard").visible && !find("transportBar").visible);
      assert(model.get().viewportUiMode == ViewportUiMode.videoOnly);
      assert(!shuttle.getState().playing);
      assert(shuttle.getState().positionUs == 0);
    }
  }

  /// Returns the first widget that `matches`, or null.
  Widget findWidget(Widget root, bool delegate(Widget) matches) {
    if (matches(root)) {
      return root;
    }
    foreach (child; root.getChildren()) {
      if (auto found = findWidget(child, matches)) {
        return found;
      }
    }
    return null;
  }

  RectF windowRect(const Widget w) {
    const PointF pos = windowPosFromWidget(w);
    return RectF(pos.x, pos.y, w.rect.width, w.rect.height);
  }

  bool isOverlapping(RectF a, RectF b) {
    return a.x < b.x + b.width && b.x < a.x + a.width &&
      a.y < b.y + b.height && b.y < a.y + a.height;
  }

  /// Asserts for the shown 0-based `page` that every arrow touches its
  /// control, and that no label or panel leaves the window or covers another
  /// one, the arrow of one or the header.
  void checkCallouts(TutorialHarness h, size_t page) {
    import std.math : abs;

    const RectF window = windowRect(h.view.getRootWidget());
    RectF[] arrows;
    RectF[] labels;
    string[] names;
    foreach (ref const spec; pageSpecs(h.ui)[page]) {
      Widget target = findWidget(h.view.getRootWidget(), (w) {
        const id = w.components.attachId;
        return id !is null && id.name == spec.target;
      });
      assert(target !is null, "no target " ~ spec.target);
      const RectF t = windowRect(target);
      const RectF a = windowRect(h.find(arrowName(page, spec)));
      const RectF l = windowRect(h.find(labelName(page, spec)));
      const PointF tip = spec.side == LabelSide.before
        ? PointF(a.x + a.width, a.y + a.height / 2.0f)
        : PointF(a.x + a.width / 2.0f, a.y + a.height);
      const PointF aim = spec.side == LabelSide.before
        ? PointF(t.x, t.y + t.height / 2.0f)
        : PointF(t.x + spec.targetX * t.width, t.y);
      assert(
        abs(tip.x - aim.x) < 0.1f && abs(tip.y - aim.y) < 0.1f, spec.target
      );
      assert(a.height > 0 && l.width > 0 && l.height > 0, spec.target);
      assert(l.x >= 0 && l.x + l.width <= window.width, spec.target);
      assert(l.y >= 0 && l.y + l.height <= window.height, spec.target);
      arrows ~= a;
      labels ~= l;
      names ~= spec.target;
    }
    const RectF header = windowRect(h.find("tutorialHeader"));
    foreach (i, l; labels) {
      assert(!isOverlapping(l, header), names[i]);
      foreach (j; 0 .. labels.length) {
        if (j != i) {
          const string pair = names[i] ~ " over " ~ names[j];
          assert(!isOverlapping(l, labels[j]), pair);
          assert(!isOverlapping(l, arrows[j]), pair ~ " arrow");
        }
      }
    }
  }
}

unittest {
  // A user key binding would be shown too: the captions use the registry.
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yvidtrim.commands : registerYvidtrimCommands;

  auto ui = makeHeadlessUiSystem();
  const cmds = registerYvidtrimCommands(ui);
  const spec = CalloutSpec("t", 0.5f, LabelSide.left, "Play", cmds.playPause);
  assert(captionFromSpec(ui, spec) == "Play: Space");
  const plain = CalloutSpec("t", 0.5f, LabelSide.left, "X", CommandDef.init);
  assert(captionFromSpec(ui, plain) == "X");
  assert(shortShortcut("? / Shift+/") == "? / Shift+/");
  assert(shortShortcut("Ctrl+Return / Ctrl+Keypad Enter") == "Ctrl+Return");

  assert(rowText(ui, PanelRow("R", "Crop", [cmds.cropSelect])) == "Crop: C");
  assert(rowText(ui, PanelRow("R", "Turn", [cmds.rotate])) == "Turn");
  const PanelRow[] rows = pageSpecs(ui)[2][1].panelRows;
  assert(rowText(ui, rows[$ - 1]) ==
    "Theme, control look, file dialog click, UI scale: Ctrl+=, Ctrl+-");
  assert(pageCaption(0) == "1/3  Playback");
}

// Help button -> tutorial; it shows the bars hidden by the view mode. Every
// page is reached with the keys, and Esc closes at any page.
unittest {
  auto h = new TutorialHarness(1280, 720);
  scope (exit) destroy(h.app);
  const cmds = h.ui.getCommands().getEventRegistry().set!YvidtrimCommands();

  void press(string key)() {
    h.pressKey(__traits(getMember, Keycode, key),
      __traits(getMember, Scancode, key));
  }

  h.run([
    { h.ui.getCommands().fire(cmds.help.id, CommandPayload.init); },
    {
      assert(h.overlay() == OverlayKind.help);
      assert(!h.find("transportBar").visible);
      h.clickOn(h.find("helpHeaderExtraBtn"), 1);
    },
    {
      assert(!h.find("helpCard").visible);
      assert(h.ui.getFocusedWidget() is h.find("tutorialHeader"));
      h.assertPage(0);
      checkCallouts(h, 0);
      // Previous on the first page and other keys do nothing.
      press!"left"();
      press!"backspace"();
      press!"i"();
      press!"home"();
      press!"tab"();
    },
    { h.assertPage(0); press!"space"(); },
    { h.assertPage(1); checkCallouts(h, 1); press!"return_"(); },
    { h.assertPage(2); checkCallouts(h, 2); press!"left"(); },
    { h.assertPage(1); press!"backspace"(); },
    { h.assertPage(0); press!"right"(); },
    { h.assertPage(1); press!"kpEnter"(); },
    { h.assertPage(2); press!"space"(); },
    // Next on the last page closed it; it opens at the first page again.
    { h.assertClosed(); h.openTutorial(); },
    { h.assertPage(0); press!"right"(); },
    { h.assertPage(1); press!"escape"(); },
    { h.assertClosed(); h.openTutorial(); },
    // The keys also work without the focus.
    { h.assertPage(0); h.ui.clearFocus(); press!"right"(); },
    { h.assertPage(1); h.ui.clearFocus(); press!"escape"(); },
    { h.assertClosed(); h.send(h.events.tutorialNext); },
    // A late event does not open it.
    { h.assertClosed(); },
  ]);
}

// The buttons, and clicks elsewhere: any button of the mouse shows the next
// page, and a click over a control does not reach it.
unittest {
  auto h = new TutorialHarness(1280, 720);
  scope (exit) destroy(h.app);
  h.run([
    { h.openTutorial(); },
    { h.assertPage(0); h.clickOn(h.find("tutorialPrevBtn"), 1); },
    // A header button does not send the event of the card too.
    { h.assertPage(0); h.clickOn(h.find("tutorialNextBtn"), 1); },
    { h.assertPage(1); h.clickOn(h.find("tutorialPrevBtn"), 1); },
    { h.assertPage(0); h.clickOn(h.find("btnPlay"), 1); },
    { h.assertPage(1); h.clickOn(h.find("tutorialPage2Label_btnLoop"), 3); },
    { h.assertPage(2); h.clickOn(h.find("tutorialPage3Label_btnOptions"), 1); },
    { h.assertClosed(); h.openTutorial(); },
    { h.assertPage(0); h.clickOn(h.find("tutorialHint"), 1); },
    { h.assertPage(1); h.clickOn(h.find("tutorialCloseBtn"), 1); },
    { h.assertClosed(); },
  ]);
}

// The callouts stay apart when the transport bar wraps, and just before.
unittest {
  foreach (size; [[1000, 600], [900, 600], [800, 480]]) {
    auto h = new TutorialHarness(size[0], size[1]);
    scope (exit) destroy(h.app);
    size_t checkedCount = 0;
    void checkPage() {
      h.assertPage(checkedCount);
      checkCallouts(h, checkedCount);
      ++checkedCount;
      h.send(h.events.tutorialNext);
    }

    h.run([
      { h.openTutorial(); }, &checkPage, &checkPage, &checkPage,
      { h.assertClosed(); },
    ]);
    assert(checkedCount == tutorialPageCount);
  }
}

// The entrance animation: the first paint of every page has nothing of its
// callouts yet, the last one has them all, and then no frame is requested.
unittest {
  import std.algorithm.sorting : isSorted;

  auto h = new TutorialHarness(1280, 720);
  scope (exit) destroy(h.app);
  auto callouts = h.ui.findWidgetSystem!CalloutLayoutSystem();
  auto probe = new PaintProbe(callouts, h.find("tutorialCard"));
  h.ui.registerWidgetSystem(probe);
  size_t checkedCount = 0;

  bool isIdle() {
    return !h.ui.isFrameRequested(callouts);
  }

  void start(EventId event) {
    probe.painted = null;
    probe.paintedRects = null;
    h.send(event);
    h.stepper.waitFor(() => probe.painted.length > 1 && isIdle());
  }

  void checkEntered() {
    assert(probe.painted[0] == 0.0f && probe.painted[$ - 1] == 1.0f);
    assert(probe.painted.isSorted && probe.painted.length > 3);
    // Only the look changes, not the layout.
    foreach (rects; probe.paintedRects) {
      assert(rects == probe.paintedRects[0]);
    }
    ++checkedCount;
  }

  /// Sends `event` in the middle of the animation.
  void interrupt(EventId event) {
    h.stepper.waitFor(() => callouts.getEntranceProgress() > 0.2f);
    h.stepper.fSteps = (() => start(event)) ~ h.stepper.fSteps;
  }

  h.run([
    { start(h.events.tutorialStart); },
    { checkEntered(); start(h.events.tutorialNext); },
    { checkEntered(); h.assertPage(1); h.send(h.events.tutorialNext); },
    { interrupt(h.events.tutorialPrev); },
    { checkEntered(); h.assertPage(1); h.send(h.events.tutorialPrev); },
    // Closed halfway; the first page starts again when it is reopened.
    {
      h.stepper.waitFor(() => callouts.getEntranceProgress() > 0.2f);
    },
    { h.send(h.events.overlayClose); h.stepper.waitFor(&isIdle); },
    {
      h.assertClosed();
      assert(callouts.getEntranceProgress() == 1.0f);
      start(h.events.tutorialStart);
    },
    { checkEntered(); h.assertPage(0); },
  ]);
  assert(checkedCount == 4);
}
