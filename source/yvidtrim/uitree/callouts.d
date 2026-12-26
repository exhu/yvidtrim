/**
 * Placement and entrance animation of the callouts of the tutorial overlay:
 * each is an arrow that points at a control and a label, or an info panel, at
 * the tail of the arrow.
 */
module yvidtrim.uitree.callouts;

import yguilib.commands.registry : CommandDef;
import yguilib.render.render_types : PointF, RectF;
import yguilib.theme : ThemeColor;
import yguilib.timers : AnimationTimer, AnimationWrapMode, displayFps,
  FrameTime;
import yguilib.widgets.layout_comp : AttachedTo;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext;
import yguilib.widgets.visible : VisibleWidgets;
import yguilib.widgets.widget : Widget, WidgetComponent, WidgetUpdateScope;

/// Thickness of the widget of an arrow, across its direction.
enum float arrowThickness = 16.0f;
/// Length of an arrow with a label of level 0 to the topmost control.
enum float firstArrowLength = 26.0f;
/// Gap between the labels of two levels.
enum float levelGap = 8.0f;
/// Duration of the entrance animation of a page in seconds.
enum float entranceSec = 0.5f;
/// The part of it that a single callout takes.
enum float calloutEntranceSec = 0.25f;

/// Where the label is, seen from its arrow.
enum LabelSide {
  /// The arrow points down; the label extends to the left of its end.
  left,
  /// The arrow points down; the label extends to the right of its end.
  right,
  /// The arrow points right, at the left edge of the control.
  before,
}

/// A row of an info panel: a name and what it stands for.
struct PanelRow {
  string name;
  string text;
  /// Their shortcuts are added to the text.
  const(CommandDef)[] commands;
}

struct CalloutSpec {
  /// `AttachId` of the control.
  string target;
  /// Where the arrow meets the control: 0 = its left, 1 = its right edge.
  float targetX;
  /// Down arrows use the other side if the label does not fit on this one.
  LabelSide side;
  /// Text of the label, or title of the info panel.
  string text;
  /// Its shortcut is added to the text; an empty id for none.
  CommandDef command;
  /// Rows of an info panel under the text; empty for a plain label.
  const(PanelRow)[] panelRows;
}

/// How much of an arrow is drawn, from its tail: 0 = nothing, 1 = all.
final class ArrowGrowth : WidgetComponent {
  float progress = 1.0f;
}

struct Callout {
  CalloutSpec spec;
  /// Grows during the entrance animation if it has an `ArrowGrowth`.
  Widget arrow;
  /// The label or the info panel.
  Widget label;
}

/// The callouts shown together.
struct CalloutPage {
  /// Parent of the arrows and labels; only its visibility selects the page.
  Widget root;
  Callout[] callouts;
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

/// Left top corner of `w` in the window, from the rects of this layout. `w`
/// may be null (returns 0, 0).
PointF windowPosFromWidget(const Widget w) {
  if (w is null) {
    return PointF(0.0f, 0.0f);
  }
  const PointF parentPos = windowPosFromWidget(w.getParent());
  return PointF(parentPos.x + w.rect.x, parentPos.y + w.rect.y);
}

/**
 * Sets the lengths and label sides of the arrows that point down, so that no
 * label covers another one or an arrow, wherever the wrapping bars put the
 * controls. Only the shown page is laid out. Runs between the systems that
 * place the controls and `AttachSystem`.
 *
 * Also runs the entrance animation of a page that has just been shown: the
 * arrows grow and the labels fade in, from left to right. It changes no rects,
 * and requests frames only until it ends. Any other page looks finished.
 */
final class CalloutLayoutSystem : WidgetSystem {
  /// The labels stay below `header`, which is shown on every page.
  this(Widget header, CalloutPage[] pages) {
    assert(header !is null, "header must not be null");
    fHeader = header;
    foreach (ref page; pages) {
      Callout[] down;
      foreach (ref c; page.callouts) {
        if (c.spec.side != LabelSide.before) {
          down ~= c;
        }
      }
      fPages ~= CalloutPage(page.root, down);
      fEntrances ~= PageEntrance.make(page);
    }
  }

  override int getPriority() const nothrow @safe {
    return attachSystemPriority - 1;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.layout | SystemPhase.postLayout;
  }

  /// Progress of the entrance animation of the shown page; 1 when it has
  /// ended or no page is shown.
  float getEntranceProgress() const nothrow @safe {
    return fShownPage < 0 ? 1.0f : fEntrances[fShownPage].getProgress();
  }

  override void onWidgetReleased(Widget w) {
    foreach (i, ref page; fPages) {
      if (w is page.root) {
        page.callouts = null;
        fEntrances[i] = PageEntrance.init;
      }
    }
  }

  override void layout(ref WidgetSystemContext ctx) {
    foreach (ref page; fPages) {
      if (isPageShown(page)) {
        layoutPage(page, ctx.unclippedWidgets);
      }
    }
  }

  /// Starts the animation if another page is shown than after the last
  /// layout, before it is painted for the first time.
  override void postLayout(ref WidgetSystemContext ctx) {
    const ptrdiff_t shown = fPages.countUntil!(p => isPageShown(p));
    if (shown == fShownPage) {
      return;
    }
    if (fShownPage >= 0) {
      fEntrances[fShownPage].finish();
    }
    fShownPage = shown;
    if (shown < 0) {
      return;
    }
    fEntrances[shown].start(ctx.unclippedWidgets);
    requestFrame(displayFps);
    if (host is null || !host.isFrameRequested(this)) {
      // Nothing would ever make the callouts visible.
      fEntrances[shown].finish();
    }
  }

  override void onFrame(ref WidgetSystemContext ctx, in FrameTime time) {
    if (fShownPage < 0 || !fEntrances[fShownPage].isRunning()) {
      return;
    }
    fEntrances[fShownPage].step(time.dtSec);
    if (fEntrances[fShownPage].isRunning()) {
      requestFrame(displayFps);
    }
  }

private:
  import std.algorithm.comparison : max, min;
  import std.algorithm.searching : countUntil, maxElement, minElement;

  Widget fHeader;
  /// The pages with only the callouts whose arrow points down.
  CalloutPage[] fPages;
  /// The animations of `fPages`, with all callouts.
  PageEntrance[] fEntrances;
  /// Index of the page shown after the last layout, or -1.
  ptrdiff_t fShownPage = -1;

  static bool isPageShown(in CalloutPage page) {
    return page.callouts.length > 0 && isShown(page.root);
  }

  void layoutPage(ref CalloutPage page, VisibleWidgets widgets) {
    const PointF origin = windowPosFromWidget(page.root);
    const RectF area = page.root.getContentArea();
    Callout[] shown;
    float[] targetTops;
    CalloutSpan[] spans;
    float[] heights;
    foreach (ref c; page.callouts) {
      const Widget target = findTarget(widgets, c.spec.target);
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
      heights ~= c.label.rect.height;
    }
    if (shown.length == 0) {
      return;
    }
    chooseSides(spans, area);

    const size_t[] levels = levelsFromSpans(spans);
    const float firstTop = targetTops.minElement;
    const float headerBottom =
      windowPosFromWidget(fHeader).y + fHeader.rect.height - origin.y;
    const float lowest = firstTop - firstArrowLength;
    const float[] offsets =
      rowOffsets(levels, heights, lowest - headerBottom - levelGap);
    foreach (i, ref c; shown) {
      attachAtSide(c.label.components.attachedTo, spans[i].side);
      const float labelBottom = lowest - offsets[levels[i]];
      c.arrow.rect.height = targetTops[i] - labelBottom;
    }
  }

  /// Returns how far the bottom of each row is above that of row 0, from the
  /// rows and heights of the labels. All rows fit into `room`, if need be by
  /// moving closer: in a low window the labels may overlap rather than leave
  /// it.
  static float[] rowOffsets(
    in size_t[] levels, in float[] heights, float room
  ) {
    auto rowHeights = new float[levels.maxElement + 1];
    rowHeights[] = 0.0f;
    foreach (i, level; levels) {
      rowHeights[level] = max(rowHeights[level], heights[i]);
    }
    auto offsets = new float[rowHeights.length];
    offsets[0] = 0.0f;
    foreach (row; 1 .. offsets.length) {
      offsets[row] = offsets[row - 1] + rowHeights[row - 1] + levelGap;
    }
    const float topRoom = max(0.0f, room - rowHeights[$ - 1]);
    if (offsets[$ - 1] > topRoom) {
      offsets[] *= topRoom / offsets[$ - 1];
    }
    return offsets;
  }

  static bool isShown(const Widget w) {
    return w.visible && (w.getParent() is null || isShown(w.getParent()));
  }
}

private:

/// Returns the shown widget with the `AttachId` `name`, or null.
const(Widget) findTarget(VisibleWidgets widgets, string name) {
  foreach (ref vw; widgets) {
    const id = vw.widget.components.attachId;
    if (id !is null && id.name == name) {
      return vw.widget;
    }
  }
  return null;
}

/// A widget of a label or info panel with its unfaded colors.
struct FadedWidget {
  Widget widget;
  ThemeColor background;
  ThemeColor border;
  ThemeColor text;

  static FadedWidget make(Widget w) {
    FadedWidget result;
    result.widget = w;
    if (w.components.background !is null) {
      result.background = w.components.background.color;
    }
    if (w.components.border !is null) {
      result.border = w.components.border.color;
    }
    if (w.components.textLabel !is null) {
      result.text = w.components.textLabel.color;
    }
    return result;
  }

  /// Shows the colors with their alpha multiplied by `opacity`.
  void show(float opacity) {
    if (widget.components.background !is null) {
      widget.components.background.color = background.withAlphaFactor(opacity);
    }
    if (widget.components.border !is null) {
      widget.components.border.color = border.withAlphaFactor(opacity);
    }
    if (widget.components.textLabel !is null) {
      widget.components.textLabel.color = text.withAlphaFactor(opacity);
    }
    widget.update(WidgetUpdateScope.visuals);
  }
}

/// The entrance animation of one callout.
struct CalloutEntrance {
  string target;
  Widget arrow;
  /// The label or info panel with all its descendants.
  FadedWidget[] label;
  /// Seconds from the start of the page to the start of this callout.
  float delaySec = 0.0f;

  static CalloutEntrance make(Callout c) {
    CalloutEntrance result;
    result.target = c.spec.target;
    result.arrow = c.arrow;

    void addTree(Widget w) {
      result.label ~= FadedWidget.make(w);
      foreach (child; w.getChildren()) {
        addTree(child);
      }
    }

    addTree(c.label);
    return result;
  }

  /// Shows the state `elapsedSec` after the start of the page.
  void show(float elapsedSec) {
    import std.algorithm.comparison : clamp;

    const float linear =
      clamp((elapsedSec - delaySec) / calloutEntranceSec, 0.0f, 1.0f);
    // Fast at first, then slowing down.
    const float progress = 1.0f - (1.0f - linear) * (1.0f - linear);
    if (auto growth = arrow.components.get!ArrowGrowth()) {
      growth.progress = progress;
      arrow.update(WidgetUpdateScope.visuals);
    }
    foreach (ref w; label) {
      w.show(progress);
    }
  }
}

/// The entrance animation of a page. Finished until `start`.
struct PageEntrance {
  static PageEntrance make(CalloutPage page) {
    PageEntrance result;
    foreach (ref c; page.callouts) {
      result.fCallouts ~= CalloutEntrance.make(c);
    }
    return result;
  }

  bool isRunning() const nothrow @safe {
    return !fTimer.getPaused();
  }

  float getProgress() const nothrow @safe {
    return isRunning() ? fTimer.getProgress() : 1.0f;
  }

  /// Hides the callouts and starts over. `widgets` are the shown ones, with
  /// the arrows in their final places.
  void start(VisibleWidgets widgets) {
    setDelays(widgets);
    fTimer.start(entranceSec, AnimationWrapMode.once);
    fTimer.setPaused(false);
    show();
  }

  void step(float dtSec) {
    fTimer.update(dtSec);
    show();
  }

  /// Ends the animation at once with everything shown.
  void finish() {
    if (isRunning()) {
      fTimer.setPaused(true);
      show();
    }
  }

private:
  CalloutEntrance[] fCallouts;
  AnimationTimer fTimer;

  void show() {
    const float elapsedSec = getProgress() * entranceSec;
    foreach (ref c; fCallouts) {
      c.show(elapsedSec);
    }
  }

  /// Spreads the starts of the callouts evenly, from left to right. A callout
  /// without its control is not shown and takes no turn.
  void setDelays(VisibleWidgets widgets) {
    import std.algorithm.sorting : sort;

    static struct Turn {
      size_t index;
      float x;
    }

    Turn[] turns;
    foreach (i, ref c; fCallouts) {
      c.delaySec = 0.0f;
      if (findTarget(widgets, c.target) !is null) {
        turns ~= Turn(i, windowPosFromWidget(c.arrow).x);
      }
    }
    turns.sort!((a, b) => a.x < b.x);
    foreach (order, turn; turns) {
      if (order > 0) {
        fCallouts[turn.index].delaySec =
          (entranceSec - calloutEntranceSec) * order / (turns.length - 1);
      }
    }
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
    // Shifting it is better than a conflict.
    if (countConflicts(i, other) < countConflicts(i, span)) {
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

// A label at the edge is shifted if that ends a conflict.
unittest {
  const area = RectF(0, 0, 400, 100);
  CalloutSpan[] spans = [
    CalloutSpan.make(370, 85, LabelSide.left, area),
    CalloutSpan.make(300, 100, LabelSide.right, area),
  ];
  assert(spans[0].coversArrowOf(spans[1]) && spans[1].coversArrowOf(spans[0]));
  chooseSides(spans, area);
  assert(spans[0].side == LabelSide.right && spans[0].isShifted);
  assert(spans[1].side == LabelSide.right);
  assert(levelsFromSpans(spans) == [0, 1]);
}

// The rows are as high as their highest label, and closer in a low window.
unittest {
  alias offsets = CalloutLayoutSystem.rowOffsets;
  const size_t[] levels = [0, 1, 1, 2];
  const float[] heights = [20, 20, 100, 20];
  assert(offsets(levels, heights, 500) == [0, 28, 136]);
  assert(offsets(levels, heights, 88) == [0, 14, 68]);
  assert(offsets(levels, heights, 0) == [0, 0, 0]);
  assert(offsets([0], [20], 0) == [0]);
}

version (unittest) {
  import yguilib.render.render_types : ColorF;
  import yguilib.theme : ColorRole;
  import yguilib.uisystem : makeHeadlessUiSystem, UiSystem;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.visible : VisibleWidget;

  enum textColor = ThemeColor.fromRole(ColorRole.text);
  enum rowColor = ThemeColor.fromRole(ColorRole.textMuted).withAlphaFactor(0.5f);
  enum faceColor = ThemeColor.fromPair(ColorF(0, 0, 0, 1), ColorF(1, 1, 1, 1));

  /// Two pages of callouts whose arrows are at `arrowXs`.
  struct EntranceTree {
    UiSystem ui;
    WidgetSystemContext ctx;
    CalloutPage[] pages;
    CalloutLayoutSystem system;

    static EntranceTree make(in float[] arrowXs) {
      EntranceTree t;
      t.ui = makeHeadlessUiSystem();
      foreach (page; 0 .. 2) {
        CalloutPage p;
        p.root = WidgetBuilder.make(t.ui).name("page").build();
        p.root.visible = false;
        foreach (x; arrowXs) {
          p.callouts ~= t.makeCallout(p.root, x);
        }
        t.pages ~= p;
      }
      Widget header = WidgetBuilder.make(t.ui).name("header").build();
      t.system = new CalloutLayoutSystem(header, t.pages);
      return t;
    }

    Callout makeCallout(Widget root, float x) {
      import std.conv : to;

      Callout c;
      c.spec.target = "target" ~ x.to!string;
      Widget target = WidgetBuilder.make(ui).name("target")
        .attachId(c.spec.target).build();
      ctx.unclippedWidgets ~=
        VisibleWidget(target, RectF.init, false, RectF.init);
      c.arrow = WidgetBuilder.make(ui).parent(root).name("arrow")
        .rect(RectF(x, 0, arrowThickness, 20))
        .component(new ArrowGrowth()).build();
      c.label = WidgetBuilder.make(ui).parent(root).name("label")
        .roundBg(faceColor).border(textColor).build();
      WidgetBuilder.make(ui).parent(c.label).name("row")
        .text("row").textColor(rowColor).build();
      return c;
    }

    /// Shows the 0-based `page`, or none for -1.
    void show(ptrdiff_t page) {
      foreach (i, ref p; pages) {
        p.root.visible = i == page;
      }
      system.postLayout(ctx);
    }

    void tick(float dtSec) {
      system.onFrame(ctx, FrameTime(0, dtSec));
    }

    float[] growths(size_t page) {
      float[] result;
      foreach (ref c; pages[page].callouts) {
        result ~= c.arrow.components.get!ArrowGrowth().progress;
      }
      return result;
    }

    /// Asserts that every callout of `page` has its own colors and arrow.
    void assertUnfaded(size_t page) {
      foreach (ref c; pages[page].callouts) {
        assert(c.arrow.components.get!ArrowGrowth().progress == 1.0f);
        assert(c.label.components.background.color == faceColor);
        assert(c.label.components.border.color == textColor);
        const row = c.label.getChildren()[0];
        assert(row.components.textLabel.color == rowColor);
      }
    }

    void assertInvisible(size_t page) {
      foreach (ref c; pages[page].callouts) {
        assert(c.arrow.components.get!ArrowGrowth().progress == 0.0f);
        assert(!c.label.components.background.color.isVisible());
        assert(!c.label.components.border.color.isVisible());
        const row = c.label.getChildren()[0];
        assert(!row.components.textLabel.color.isVisible());
      }
    }
  }
}

// The callouts enter from left to right, whatever their order, and end with
// their own colors. Every change is marked for painting.
unittest {
  import yguilib.widgets.update_checker : UpdateChecker;

  auto t = EntranceTree.make([200, 10, 100]);
  t.system.onRegister(t.ui);
  t.assertUnfaded(0);
  t.show(0);
  assert(t.system.getEntranceProgress() == 0.0f);
  assert(t.ui.isFrameRequested(t.system));
  t.assertInvisible(0);

  auto checker = new UpdateChecker();
  float last = 0.0f;
  bool isStaggered = false;
  foreach (_; 0 .. 9) {
    checker.settle(t.pages[0].root);
    t.tick(0.05f);
    checker.assertNoneMissed(t.pages[0].root);
    const float progress = t.system.getEntranceProgress();
    assert(progress > last && progress < 1.0f);
    last = progress;
    const float[] g = t.growths(0);
    assert(g[1] >= g[2] && g[2] >= g[0]);
    isStaggered |= g[1] > g[2] && g[2] > g[0];
  }
  assert(isStaggered);
  t.tick(0.1f);
  assert(t.system.getEntranceProgress() == 1.0f);
  t.assertUnfaded(0);

  // Another layout of the same page does not start it again.
  t.show(0);
  assert(t.system.getEntranceProgress() == 1.0f);
}

// A page change or reopening restarts it, also halfway; a hidden page is left
// with its own colors.
unittest {
  auto t = EntranceTree.make([10, 100]);
  t.system.onRegister(t.ui);
  t.show(0);
  t.tick(0.2f);
  t.show(1);
  assert(t.system.getEntranceProgress() == 0.0f);
  t.assertUnfaded(0);
  t.assertInvisible(1);
  t.tick(0.2f);
  t.show(-1);
  t.assertUnfaded(1);
  t.tick(0.2f);
  t.assertUnfaded(1);
  t.show(1);
  assert(t.system.getEntranceProgress() == 0.0f);
  t.assertInvisible(1);

  // A released page is forgotten.
  t.system.onWidgetReleased(t.pages[1].root);
  t.tick(0.2f);
  t.system.postLayout(t.ctx);
  assert(t.system.getEntranceProgress() == 1.0f);
}

// Without a source of frames everything is shown at once.
unittest {
  auto t = EntranceTree.make([10, 100]);
  t.show(0);
  assert(t.system.getEntranceProgress() == 1.0f);
  t.assertUnfaded(0);
}
