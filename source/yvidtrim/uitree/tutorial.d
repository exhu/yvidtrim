/**
 * Tutorial overlay: arrows and labels over the real controls of the main
 * window, shown as a transparent dialog card over the whole window.
 *
 * ```
 * tutorialCard (the whole window, closes on a press)
 *  +-- tutorialCloseHint (has the focus, closes on any key)
 *  +-- arrows, attached to the controls
 *  +-- labels, attached to the ends of the arrows
 * ```
 */
module yvidtrim.uitree.tutorial;

import yguilib.commands.registry : CommandDef;
import yguilib.events.event_id : EventId;
import yguilib.render.canvas : Canvas;
import yguilib.render.canvas_types : FillStyle, StrokeStyle;
import yguilib.render.path2d : Path2d;
import yguilib.render.render_types : PointF, RectF;
import yguilib.render.renderer : Renderer;
import yguilib.theme : ColorRole, ThemeColor, ThemeModel;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.input_comp : KeyEvents;
import yguilib.widgets.layout_comp : AlignItems, AttachedTo, JustifyContent;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext;
import yguilib.widgets.visible : VisibleWidgets;
import yguilib.widgets.widget : Widget;
import yvidtrim.commands : YvidtrimCommands;

/// Widgets of the tutorial overlay.
struct TutorialWidgets {
  /// The dialog card to pass to `showDialog`.
  Widget card;
  /// Focus it when the card is shown, so that any key closes the overlay.
  Widget closeHint;
}

/**
 * Builds the hidden tutorial card under `layer`, the dialog layer. `closeEvent`
 * is sent by a mouse or touch press anywhere and by any key. The controls are
 * found by their `AttachId`; a control that is not shown has no callout.
 */
TutorialWidgets buildTutorial(UiSystem ui, Widget layer, EventId closeEvent) {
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
    .onMouseDown(closeEvent)
    .build();
  tw.closeHint = buildCloseHint(ui, tw.card, closeEvent);

  const cmds = ui.getCommands().getEventRegistry().set!YvidtrimCommands();
  Callout[] callouts;
  foreach (ref const spec; calloutSpecs(cmds)) {
    callouts ~= Callout(spec, buildArrow(ui, tw.card, spec), null);
  }
  // After all arrows, so that the labels are drawn over them.
  foreach (ref c; callouts) {
    c.label = buildLabel(ui, tw.card, c.spec);
  }
  ui.registerWidgetSystem(new CalloutLayoutSystem(tw, callouts));
  return tw;
}

private:

enum float cardPadding = 8.0f;
/// Thickness of the widget of an arrow, across its direction.
enum float arrowThickness = 16.0f;
enum float zoomArrowLength = 36.0f;
/// Length of an arrow with a label of level 0 to the topmost control.
enum float firstArrowLength = 26.0f;
/// Gap between the labels of two levels.
enum float levelGap = 8.0f;
enum arrowColor = ThemeColor.fromRole(ColorRole.accent);
/// Keeps the arrows readable on any background.
enum arrowOutlineColor = ThemeColor.fromRole(ColorRole.onAccent);

/// Where the label is, seen from its arrow.
enum LabelSide {
  /// The arrow points down; the label extends to the left of its end.
  left,
  /// The arrow points down; the label extends to the right of its end.
  right,
  /// The arrow points right, at the left edge of the control.
  before,
}

struct CalloutSpec {
  /// `AttachId` of the control.
  string target;
  /// Where the arrow meets the control: 0 = its left, 1 = its right edge.
  float targetX;
  /// Down arrows use the other side if the label does not fit on this one.
  LabelSide side;
  string text;
  /// Its shortcut is added to the text; an empty id for none.
  CommandDef command;
}

struct Callout {
  CalloutSpec spec;
  Widget arrow;
  Widget label;
}

CalloutSpec[] calloutSpecs(in YvidtrimCommands c) {
  alias Side = LabelSide;
  return [
    // Near the left edge, clear of the labels of the first buttons.
    CalloutSpec("timecodeLabel", 0.05f, Side.right,
      "Time, click to jump", c.jumpTo),
    CalloutSpec("btnPlay", 0.5f, Side.left, "Play", c.playPause),
    CalloutSpec("btnNextFrame", 0.5f, Side.left, "Next frame",
      c.stepFrameFwd),
    CalloutSpec("btnMarkIn", 0.5f, Side.left, "Start of the cut", c.markIn),
    CalloutSpec("btnMarkOut", 0.5f, Side.right, "End of the cut", c.markOut),
    CalloutSpec("btnLoop", 0.5f, Side.right, "Loop the cut", c.toggleLoop),
    CalloutSpec("timelineBar", 0.58f, Side.right,
      "Timeline, click or drag to seek", CommandDef.init),
    CalloutSpec("btnExport", 0.5f, Side.right, "Export the cut",
      c.exportCut),
    CalloutSpec("btnOptions", 0.25f, Side.right, "Export options", c.options),
    CalloutSpec("btnHelp", 0.5f, Side.right, "Help", c.help),
    CalloutSpec("statusZoomLabel", 0.0f, Side.before,
      "Zoom, click for 100% / fit", c.zoomToggle),
  ];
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

Widget buildCloseHint(UiSystem ui, Widget card, EventId closeEvent) {
  auto keys = new KeyEvents();
  keys.anyKey = closeEvent;
  keys.capturesFocused = true;
  // Also closes if something takes the focus away.
  keys.worksUnfocused = true;
  return WidgetBuilder.make(ui)
    .parent(card)
    .name("tutorialCloseHint")
    .autoSize()
    .paddingVh(5.0f, 12.0f)
    .roundBg(ThemeColor.fromRole(ColorRole.surfaceRaised))
    .bgRadius(5.0f)
    .border(ThemeColor.fromRole(ColorRole.border))
    .borderWidth(1.0f)
    .text("Press any key or click to close")
    .textColor(ThemeColor.fromRole(ColorRole.text))
    .fontSize(15.0f)
    .ellipsis(false)
    .focus(false)
    .component(keys)
    .build();
}

Widget buildArrow(UiSystem ui, Widget card, in CalloutSpec spec) {
  const bool isDown = spec.side != LabelSide.before;
  auto path = new Path2d();
  ThemeModel theme = ui.getTheme();
  return WidgetBuilder.make(ui)
    .parent(card)
    .name(arrowName(spec))
    // `CalloutLayoutSystem` sets the height of an arrow that points down.
    .fixedSize(
      isDown ? arrowThickness : zoomArrowLength,
      isDown ? firstArrowLength : arrowThickness
    )
    .attachId(arrowName(spec))
    .attachedTo(
      spec.target,
      isDown ? PointF(0.5f, 1.0f) : PointF(1.0f, 0.5f),
      isDown ? PointF(spec.targetX, 0.0f) : PointF(spec.targetX, 0.5f)
    )
    .onDraw((Renderer r, in Widget w) {
      drawArrow(r.getCanvas(), path, w.getContentArea(), isDown, theme);
    })
    .build();
}

Widget buildLabel(UiSystem ui, Widget card, in CalloutSpec spec) {
  auto attached = new AttachedTo(arrowName(spec)).withKeepInParent(true);
  attachAtSide(attached, spec.side);
  return WidgetBuilder.make(ui)
    .parent(card)
    .name("tutorialLabel_" ~ spec.target)
    .autoSize()
    // The status bar is too low for more than the text.
    .paddingVh(spec.side == LabelSide.before ? 0.0f : 2.0f, 8.0f)
    .roundBg(ThemeColor.fromRole(ColorRole.surfaceRaised))
    .bgRadius(4.0f)
    .border(arrowColor)
    .borderWidth(1.0f)
    .text(captionFromSpec(ui, spec))
    .textColor(ThemeColor.fromRole(ColorRole.text))
    .fontSize(13.0f)
    .ellipsis(false)
    .component(attached)
    .build();
}

/// Attaches a label to the tail of its arrow.
void attachAtSide(AttachedTo label, LabelSide side) {
  final switch (side) {
    case LabelSide.left:
      label.withPivot(PointF(1.0f, 1.0f)).withTargetPoint(PointF(1.0f, 0));
      break;
    case LabelSide.right:
      label.withPivot(PointF(0, 1.0f)).withTargetPoint(PointF(0, 0));
      break;
    case LabelSide.before:
      label.withPivot(PointF(1.0f, 0.5f)).withTargetPoint(PointF(0, 0.5f));
      break;
  }
}

string arrowName(in CalloutSpec spec) {
  return "tutorialArrow_" ~ spec.target;
}

/// Draws an outlined arrow along `area`, pointing down or to the right.
void drawArrow(
  Canvas c,
  Path2d path,
  RectF area,
  bool isDown,
  const ThemeModel theme
) {
  enum float outline = 1.5f;
  enum float shaftHalf = 1.5f;
  enum float headHalf = 5.5f;
  enum float headLength = 9.0f;

  // `along` runs from the tail to the tip, `across` from the middle line.
  PointF at(float along, float across) {
    return isDown
      ? PointF(area.x + area.width / 2.0f + across, area.y + along)
      : PointF(area.x + along, area.y + area.height / 2.0f + across);
  }

  const float tip = (isDown ? area.height : area.width) - outline;
  const float neck = tip - headLength;
  path.clear();
  path.moveTo(at(0, -shaftHalf));
  path.lineTo(at(neck, -shaftHalf));
  path.lineTo(at(neck, -headHalf));
  path.lineTo(at(tip, 0));
  path.lineTo(at(neck, headHalf));
  path.lineTo(at(neck, shaftHalf));
  path.lineTo(at(0, shaftHalf));
  path.closePath();
  c.setStrokeStyle(StrokeStyle.solid(theme.colorFrom(arrowOutlineColor)));
  c.setLineWidth(2.0f * outline);
  c.stroke(path);
  c.setFillStyle(FillStyle.solid(theme.colorFrom(arrowColor)));
  c.fill(path);
}

/**
 * Sets the lengths and label sides of the arrows that point down, so that no
 * label covers another one or an arrow, wherever the wrapping bars put the
 * controls. Runs between the systems that place the controls and
 * `AttachSystem`.
 */
final class CalloutLayoutSystem : WidgetSystem {
  this(TutorialWidgets widgets, Callout[] callouts) {
    fWidgets = widgets;
    foreach (ref c; callouts) {
      if (c.spec.side != LabelSide.before) {
        fCallouts ~= c;
      }
    }
  }

  override int getPriority() const nothrow @safe {
    return attachSystemPriority - 1;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.layout;
  }

  override void onWidgetReleased(Widget w) {
    if (w is fWidgets.card) {
      fCallouts = null;
    }
  }

  override void layout(ref WidgetSystemContext ctx) {
    if (fCallouts.length == 0 || !isShown(fWidgets.card)) {
      return;
    }
    const PointF origin = windowPosFromWidget(fWidgets.card);
    const RectF area = fWidgets.card.getContentArea();
    Callout[] shown;
    float[] targetTops;
    CalloutSpan[] spans;
    float labelHeight = 0.0f;
    foreach (ref c; fCallouts) {
      const Widget target = findTarget(ctx.unclippedWidgets, c.spec.target);
      if (target is null) {
        continue;
      }
      const PointF pos = windowPosFromWidget(target);
      shown ~= c;
      targetTops ~= pos.y - origin.y;
      const float arrowX =
        pos.x - origin.x + c.spec.targetX * target.rect.width;
      spans ~=
        CalloutSpan.make(arrowX, c.label.rect.width, c.spec.side, area);
      labelHeight = max(labelHeight, c.label.rect.height);
    }
    if (shown.length == 0) {
      return;
    }
    chooseSides(spans, area);

    const size_t[] levels = levelsFromSpans(spans);
    const float firstTop = targetTops.minElement;
    const float room = firstTop - firstArrowLength - labelHeight -
      (fWidgets.closeHint.rect.y + fWidgets.closeHint.rect.height);
    // In a low window the labels may overlap rather than leave it.
    const float step = min(
      labelHeight + levelGap,
      max(0.0f, room - levelGap) / max(1, levels.maxElement)
    );
    foreach (i, ref c; shown) {
      attachAtSide(c.label.components.attachedTo, spans[i].side);
      const float labelBottom = firstTop - firstArrowLength - levels[i] * step;
      c.arrow.rect.height = targetTops[i] - labelBottom;
    }
  }

private:
  import std.algorithm.comparison : max, min;
  import std.algorithm.searching : maxElement, minElement;

  TutorialWidgets fWidgets;
  /// Callouts with an arrow that points down.
  Callout[] fCallouts;

  static bool isShown(const Widget w) {
    return w.visible && (w.getParent() is null || isShown(w.getParent()));
  }

  /// Returns the shown widget with the `AttachId` `name`, or null.
  static const(Widget) findTarget(VisibleWidgets widgets, string name) {
    foreach (ref vw; widgets) {
      const id = vw.widget.components.attachId;
      if (id !is null && id.name == name) {
        return vw.widget;
      }
    }
    return null;
  }

  /// Left top corner of `w` in the window, from the rects of this layout. `w`
  /// may be null (returns 0, 0).
  static PointF windowPosFromWidget(const Widget w) {
    if (w is null) {
      return PointF(0.0f, 0.0f);
    }
    const PointF parentPos = windowPosFromWidget(w.getParent());
    return PointF(parentPos.x + w.rect.x, parentPos.y + w.rect.y);
  }
}

/// Horizontal extent of a callout: its arrow and its label.
struct CalloutSpan {
  float arrowX;
  float left;
  float right;
  LabelSide side;
  /// The label had to be shifted to stay in the window.
  bool isShifted;

  /// The extent that `AttachSystem` gives to a label kept in `area`.
  static CalloutSpan make(
    float arrowX, float labelWidth, LabelSide side, RectF area
  ) {
    import std.algorithm.comparison : max, min;

    enum float half = arrowThickness / 2.0f;
    const float wanted = side == LabelSide.left
      ? arrowX + half - labelWidth : arrowX - half;
    const float left =
      max(area.x, min(wanted, area.x + area.width - labelWidth));
    return CalloutSpan(
      arrowX, left, left + labelWidth, side, left != wanted
    );
  }

  /// The same callout with the label on the other side of the arrow.
  CalloutSpan flipped(RectF area) const {
    return make(
      arrowX, right - left,
      side == LabelSide.left ? LabelSide.right : LabelSide.left, area
    );
  }

  /// True if the arrow of `other` would cross this label.
  bool coversArrowOf(in CalloutSpan other) const {
    enum float half = arrowThickness / 2.0f;
    return other.arrowX + half > left && other.arrowX - half < right;
  }

  bool overlaps(in CalloutSpan other) const {
    return left < other.right + levelGap && other.left < right + levelGap;
  }
}

/// Moves labels to the other side of their arrows if they do not fit, or if
/// they and another label cover the arrows of each other.
void chooseSides(CalloutSpan[] spans, RectF area) {
  size_t countConflicts(size_t i, in CalloutSpan span) {
    size_t count = 0;
    foreach (j, ref const other; spans) {
      if (j != i && span.coversArrowOf(other) && other.coversArrowOf(span)) {
        ++count;
      }
    }
    return count;
  }

  foreach (ref span; spans) {
    const CalloutSpan other = span.flipped(area);
    if (span.isShifted && !other.isShifted) {
      span = other;
    }
  }
  foreach (i, ref span; spans) {
    const CalloutSpan other = span.flipped(area);
    if (!other.isShifted &&
        countConflicts(i, other) < countConflicts(i, span)) {
      span = other;
    }
  }
}

/**
 * Returns the row of each label, 0 being the lowest. A label is above the
 * labels whose arrows it covers, and the labels of a row do not overlap. Two
 * labels that cover each other's arrow cannot both be satisfied (see
 * `chooseSides`).
 */
size_t[] levelsFromSpans(in CalloutSpan[] spans) {
  import std.algorithm.comparison : max;
  import std.algorithm.searching : countUntil;

  auto levels = new size_t[spans.length];
  auto placed = new bool[spans.length];

  bool isReady(size_t i) {
    foreach (j, ref const other; spans) {
      if (j != i && !placed[j] && spans[i].coversArrowOf(other)) {
        return false;
      }
    }
    return true;
  }

  /// The first label that can be placed, else the first one left.
  size_t nextIndex() {
    foreach (i; 0 .. spans.length) {
      if (!placed[i] && isReady(i)) {
        return i;
      }
    }
    return placed.countUntil(false);
  }

  bool isRowFree(size_t i, size_t level) {
    foreach (j, ref const other; spans) {
      if (placed[j] && levels[j] == level && spans[i].overlaps(other)) {
        return false;
      }
    }
    return true;
  }

  foreach (_; 0 .. spans.length) {
    const size_t i = nextIndex();
    size_t level = 0;
    foreach (j, ref const other; spans) {
      if (placed[j] && spans[i].coversArrowOf(other)) {
        level = max(level, levels[j] + 1);
      }
    }
    while (!isRowFree(i, level)) {
      ++level;
    }
    levels[i] = level;
    placed[i] = true;
  }
  return levels;
}

version (unittest) {
  import yguilib.app : App;
  import yguilib.commands.registry : CommandPayload;
  import yguilib.controller : DefaultController, Effects;
  import yguilib.controls.scrollbars : ScrollbarModel;
  import yguilib.events.app_event : AppEvent;
  import yguilib.events.keyboard : Keycode, Scancode;
  import yguilib.model : ModelTracker;
  import yguilib.timers : TimerId, TimerMode;
  import yvidtrim.media.shuttle : ShuttleController;
  import yvidtrim.model : MainModel, OverlayKind, ViewportUiMode;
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

    override Effects onTimer(TimerId id, float dt) {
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
  }

  /// The main window with a real event loop and a fake player.
  final class TutorialHarness {
    App app;
    UiSystem ui;
    MainEvents events;
    ModelTracker!MainModel model;
    ShuttleController shuttle;
    MainView view;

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
      model = ModelTracker!MainModel(m);
      auto scrollbar = ModelTracker!ScrollbarModel(new ScrollbarModel());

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
        .withModelTracker(model)
        .withScrollbarTracker(scrollbar)
        .withEvents(events);
      view = new MainView(vp);
      app.withRootWidget(view.getRootWidget());
      MainControllerParams cp;
      cp.withUi(ui)
        .withModelTracker(model)
        .withScrollbarTracker(scrollbar)
        .withEvents(events)
        .withView(view)
        .withShuttle(shuttle)
        .withMediaInfo(info)
        .withKeyframes(KeyframeIndex.init);
      ui.pushController(new MainController(cp));
    }

    void run(void delegate()[] steps) {
      ui.pushController(new StepController(ui, steps));
      app.run();
    }

    OverlayKind overlay() {
      return model.getModel().activeOverlay;
    }

    void openTutorial() {
      import yguilib.events.app_event : ViewAppEventBuilder;

      ui.sendAppEvent(ViewAppEventBuilder(events.tutorialStart).build());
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
    const PointF pos = CalloutLayoutSystem.windowPosFromWidget(w);
    return RectF(pos.x, pos.y, w.rect.width, w.rect.height);
  }

  bool isOverlapping(RectF a, RectF b) {
    return a.x < b.x + b.width && b.x < a.x + a.width &&
      a.y < b.y + b.height && b.y < a.y + a.height;
  }

  /// Asserts that every arrow touches its control, and that no label leaves
  /// the window or covers another label or the arrow of one.
  void checkCallouts(TutorialHarness h) {
    import std.math : abs;

    const cmds =
      h.ui.getCommands().getEventRegistry().set!YvidtrimCommands();
    const RectF window = windowRect(h.view.getRootWidget());
    RectF[] arrows;
    RectF[] labels;
    foreach (ref const spec; calloutSpecs(cmds)) {
      Widget target = findWidget(h.view.getRootWidget(), (w) {
        const id = w.components.attachId;
        return id !is null && id.name == spec.target;
      });
      assert(target !is null, "no target " ~ spec.target);
      const RectF t = windowRect(target);
      const RectF a = windowRect(h.find(arrowName(spec)));
      const RectF l = windowRect(h.find("tutorialLabel_" ~ spec.target));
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
    }
    const RectF hint = windowRect(h.find("tutorialCloseHint"));
    foreach (i, l; labels) {
      assert(!isOverlapping(l, hint));
      foreach (j; 0 .. labels.length) {
        if (j != i) {
          assert(!isOverlapping(l, labels[j]));
          assert(!isOverlapping(l, arrows[j]));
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
}

unittest {
  const area = RectF(0, 0, 400, 100);
  CalloutSpan span(float x, LabelSide side) {
    return CalloutSpan.make(x, 100, side, area);
  }

  // Labels to the right form a staircase; a separate one starts a new row 0.
  CalloutSpan[] row = [
    span(20, LabelSide.right), span(50, LabelSide.right),
    span(80, LabelSide.right), span(250, LabelSide.right),
  ];
  assert(levelsFromSpans(row) == [2, 1, 0, 0]);

  // At the edge the label is shifted, or put on the other side.
  assert(span(390, LabelSide.right).right == 400);
  CalloutSpan[] edge = [span(390, LabelSide.right)];
  chooseSides(edge, area);
  assert(edge[0].side == LabelSide.left && !edge[0].isShifted);

  // Two labels over the arrows of each other: one is turned away.
  CalloutSpan[] facing = [span(150, LabelSide.right),
    span(200, LabelSide.left)];
  chooseSides(facing, area);
  assert(!facing[0].coversArrowOf(facing[1]) ||
    !facing[1].coversArrowOf(facing[0]));

  // An unsolvable pair still gets two rows.
  CalloutSpan[] tight = [
    CalloutSpan(10, 0, 100), CalloutSpan(30, 0, 100)
  ];
  const levels = levelsFromSpans(tight);
  assert(levels[0] != levels[1]);
}

// Help button -> tutorial; it shows the bars hidden by the view mode, and a
// key, Esc or a click only close it.
unittest {
  auto h = new TutorialHarness(1280, 720);
  scope (exit) destroy(h.app);
  const cmds = h.ui.getCommands().getEventRegistry().set!YvidtrimCommands();
  Widget card = h.find("tutorialCard");
  Widget bar = h.find("transportBar");

  void assertOpen() {
    assert(h.overlay() == OverlayKind.tutorial);
    assert(card.visible && bar.visible);
    assert(h.ui.getFocusedWidget() is h.find("tutorialCloseHint"));
  }

  void assertClosed() {
    assert(h.overlay() == OverlayKind.none);
    assert(!card.visible && !bar.visible);
    assert(h.model.getModel().viewportUiMode == ViewportUiMode.videoOnly);
    assert(!h.shuttle.getState().playing);
    assert(h.shuttle.getState().positionUs == 0);
  }

  void delegate()[] steps = [
    { h.ui.getCommands().fire(cmds.help.id, CommandPayload.init); },
    {
      assert(h.overlay() == OverlayKind.help && !bar.visible);
      h.clickOn(h.find("helpHeaderExtraBtn"), 1);
    },
    { assert(!h.find("helpCard").visible); assertOpen(); },
    { checkCallouts(h); h.pressKey(Keycode.space, Scancode.space); },
    { assertClosed(); h.openTutorial(); },
    { assertOpen(); h.pressKey(Keycode.escape, Scancode.escape); },
    { assertClosed(); h.openTutorial(); },
    // Without the focus the keys still close it.
    { h.ui.clearFocus(); h.pressKey(Keycode.right, Scancode.right); },
    { assertClosed(); h.openTutorial(); },
    { h.ui.clearFocus(); h.pressKey(Keycode.escape, Scancode.escape); },
    { assertClosed(); h.openTutorial(); },
    // A click over a control does not reach it.
    { assertOpen(); h.clickOn(h.find("btnPlay"), 1); },
    { assertClosed(); h.openTutorial(); },
    { assertOpen(); h.clickOn(h.find("tutorialCloseHint"), 1); },
    { assertClosed(); h.openTutorial(); },
    { assertOpen(); h.clickOn(h.find("tutorialLabel_btnPlay"), 3); },
    { assertClosed(); },
  ];
  h.run(steps);
}

// The callouts stay apart when the transport bar wraps, and just before.
unittest {
  foreach (size; [[1000, 600], [900, 600], [800, 480]]) {
    auto h = new TutorialHarness(size[0], size[1]);
    scope (exit) destroy(h.app);
    h.run([{ h.openTutorial(); }, { checkCallouts(h); }]);
  }
}
