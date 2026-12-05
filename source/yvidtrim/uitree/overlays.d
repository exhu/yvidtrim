/**
 * Declarative modal overlay widget trees for Help (`?`), Media Info
 * (`Ctrl+Alt+I`), and Smart Cut Export Output & Progress (`Ctrl+Enter`).
 */
module yvidtrim.uitree.overlays;

import std.typecons : Nullable;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.scrollable_textbox : ScrollableTextBoxBuilder,
  ScrollableTextBoxModel;
import yguilib.controls.virtlist : VirtListBuilder, VirtListModel,
  VirtListStyle;
import yguilib.model : ModelTracker;
import yguilib.render : Renderer;
import yguilib.render.canvas : Canvas;
import yguilib.render.canvas.path2d : Path2d;
import yguilib.render.canvas.types : FillStyle;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.drawing_components : TextLabel;
import yguilib.widget.layout_components : AlignItems, Dimension,
  FlexDirection, JustifyContent, Size, SizingMode;
import yguilib.widget.virtlist_components : VirtListProvider;
import yvidtrim.version_info : yvidtrimAboutText;

/// View event emitted when a modal dimmed backdrop is clicked.
enum overlayBackdropClickEvent = "yvidtrimOverlayBackdropClick";
/// View event emitted when a Help or Info Close button is clicked.
enum overlayCloseEvent = "yvidtrimOverlayClose";
/// View event emitted when the Export VirtList visible window changes.
enum exportLogChangedEvent = "yvidtrimExportLogChanged";
/// View event emitted when the Export Cancel/Close button is clicked.
enum exportActionEvent = "yvidtrimExportAction";

/// Complete keyboard shortcuts and mouse controls text for the Help popup.
string helpShortcutsText() {
  return
    "PLAYBACK & J-K-L SHUTTLE\n"
    ~ "  Space            Play / Pause (1x <-> 0x)\n"
    ~ "  J                Shuttle backward (-1x, -2x, -4x, -8x, -16x, -32x)\n"
    ~ "  K                Stop / Pause shuttle (0x)\n"
    ~ "  L                Shuttle forward (+1x, +2x, +4x, +8x, +16x, +32x)\n"
    ~ "  K + tap J / L    Step backward / forward 1 frame\n"
    ~ "  K + hold J / L   Slow reverse (-0.5x) / slow forward (+0.5x)\n"
    ~ "\n"
    ~ "STEPPING & NAVIGATION\n"
    ~ "  [ / ]            Step backward / forward 1 frame\n"
    ~ "  Left / Right     Step backward / forward 1 frame\n"
    ~ "  Shift+Left/Right Step backward / forward 1 second\n"
    ~ "  Home / End       Jump to start (0) / end of media\n"
    ~ "\n"
    ~ "MARKS & LOOPING\n"
    ~ "  i / o            Set Mark In / Mark Out (auto-swaps if In > Out)\n"
    ~ "  Shift+I / O      Jump playhead to Mark In / Mark Out\n"
    ~ "  Shift+L          Toggle Loop between Mark In and Mark Out\n"
    ~ "\n"
    ~ "VIEW, AUDIO & WINDOW\n"
    ~ "  M                Toggle audio mute\n"
    ~ "  F                Toggle fullscreen window\n"
    ~ "  V                Cycle viewport UI (full / video / timecode corners)\n"
    ~ "\n"
    ~ "EXPORT, INFO & OVERLAYS\n"
    ~ "  Enter            Dump smart-cut ffmpeg commands to stdout\n"
    ~ "  Ctrl+Enter       Dump commands to stdout and run smart-cut export\n"
    ~ "  Ctrl+Alt+I       Toggle Media Information popup\n"
    ~ "  ? (Shift+/)      Toggle Keyboard Shortcuts Help popup\n"
    ~ "  Esc              Close popup, or exit fullscreen when none is open\n"
    ~ "  q                Quit (dumps unexported changed marks on exit)\n"
    ~ "\n"
    ~ "KEYBOARD FOCUS (popups only)\n"
    ~ "  Tab / Shift+Tab  Focus next / previous popup control\n"
    ~ "  F6 / Shift+F6    Focus next / previous popup area\n"
    ~ "  Enter / Space    Press the focused popup button\n"
    ~ "\n"
    ~ "MOUSE CONTROLS\n"
    ~ "  Timeline bar     Click or drag thumb to seek; arrows step 1 frame\n"
    ~ "  Transport bar    Transport, marks, loop, mute, full, Info, ? buttons\n"
    ~ "  Hover hints      Hover buttons or truncated filename for tooltips\n"
    ~ "  Popups           Scroll: j/k, Up/Down, PgUp/PgDn, Ctrl+Home/End,\n"
    ~ "                   wheel, or scrollbar; click backdrop/Close"
    ~ "\n\n" ~ yvidtrimAboutText();
}

/// VirtListProvider backing the Export output log with O(1) line recycling.
final class ExportLogProvider : VirtListProvider {
public:
  @disable this();

  /// Constructs an `ExportLogProvider` creating row widgets via `ui`.
  this(UiSystem ui) {
    assert(ui !is null, "UiSystem must not be null");
    fUi = ui;
  }

  invariant {
    assert(fUi !is null);
  }

  /// Appends `lines` to the log buffer.
  void appendLines(const(string)[] lines) {
    if (lines.length == 0) {
      return;
    }
    fLines.reserve(fLines.length + lines.length);
    foreach (line; lines) {
      fLines ~= line;
    }
  }

  /// Clears all buffered log lines.
  void clear() {
    fLines = null;
  }

  /// Number of buffered log lines.
  size_t count() const {
    return fLines.length;
  }

  /// Creates one reusable log line widget attached to `parent` (`@nullable`).
  Widget createItem(Widget parent) {
    return WidgetBuilder.make(fUi)
      .parent(parent)
      .name("exportLogLine")
      .rect(RectF(0, 0, 900, 20))
      .autoWidth()
      .minWidth(100.0f)
      .fixedHeight(20.0f)
      .paddingVh(2.0f, 6.0f)
      .text("")
      .textColor(ColorF(0.86f, 0.90f, 0.95f, 1.0f))
      .fontSize(12.0f)
      .textAlign(TextLabel.Alignment.left)
      .ellipsis(false)
      .build();
  }

  /// Binds log line `index` onto reusable row widget `w` (`@nullable`).
  void bindItem(Widget w, size_t index) {
    if (w is null || w.components.textLabel is null) {
      return;
    }
    const string nextText = index < fLines.length ? fLines[index] : "";
    if (w.components.textLabel.caption != nextText) {
      w.components.textLabel.caption = nextText;
      w.update(WidgetUpdateScope.content);
    }
  }

  override Widget createWidget(Widget parent) {
    return createItem(parent);
  }

  override void updateWidgetAt(Widget w, size_t index) {
    bindItem(w, index);
  }

  override void onWidgetRecycled(Widget w) {
  }

private:
  UiSystem fUi;
  string[] fLines;
}

/// Mutable normalized `[0.0 .. 1.0]` export progress state for `CustomDraw`.
final class ExportProgressState {
  double progress = 0.0;
  bool active;
  bool failed;
  bool cancelled;
}

/// References to all three modal overlay trees and interactive sub-widgets.
struct OverlayWidgets {
  Widget helpOverlay;
  Widget helpCard;
  Widget helpTextBox;

  Widget infoOverlay;
  Widget infoCard;
  Widget infoTextBox;

  Widget exportOverlay;
  Widget exportCard;
  Widget exportTitleLabel;
  Widget exportStepLabel;
  Widget exportVirtList;
  ExportLogProvider exportLogProvider;
  Widget exportProgressBar;
  ExportProgressState exportProgressState;
  Widget exportProgressLabel;
  Widget exportActionButton;

  /// Tracked Help text box model (initialized by `buildOverlays`).
  ref ModelTracker!ScrollableTextBoxModel helpTextBoxTracker() return {
    return fHelpTextBoxTracker.get;
  }

  /// Tracked Info text box model (initialized by `buildOverlays`).
  ref ModelTracker!ScrollableTextBoxModel infoTextBoxTracker() return {
    return fInfoTextBoxTracker.get;
  }

  /// Tracked Export log VirtList model (initialized by `buildOverlays`).
  ref ModelTracker!VirtListModel exportListTracker() return {
    return fExportListTracker.get;
  }

private:
  Nullable!(ModelTracker!ScrollableTextBoxModel) fHelpTextBoxTracker;
  Nullable!(ModelTracker!ScrollableTextBoxModel) fInfoTextBoxTracker;
  Nullable!(ModelTracker!VirtListModel) fExportListTracker;
}

/**
 * Builds the three full-window modal overlays (`helpOverlay`, `infoOverlay`,
 * `exportOverlay`), inserting them into `root` before `before` when both are
 * non-null (`root` and `before` are `@nullable` for isolated unit tests).
 */
OverlayWidgets buildOverlays(UiSystem ui, Widget root, Widget before) {
  assert(ui !is null, "UiSystem must not be null");
  const bool reinsertBefore =
    root !is null && before !is null && before.parent is root;
  if (reinsertBefore) {
    root.removeChild(before);
  }

  OverlayWidgets ow;
  buildHelpOverlay(ui, root, ow);
  buildInfoOverlay(ui, root, ow);
  buildExportOverlay(ui, root, ow);

  if (reinsertBefore) {
    root.addChild(before);
  }
  return ow;
}

private:

struct TextPopupSpec {
  string overlayName;
  string cardName;
  string headerName;
  string titleText;
  string closeBtnName;
  string textBoxName;
  string initialText;
  float cardWidth;
  float cardHeight;
}

struct TextPopupRefs {
  Widget overlay;
  Widget card;
  Widget textBox;
}

void buildHelpOverlay(UiSystem ui, Widget root, ref OverlayWidgets ow) {
  auto tracker = ModelTracker!ScrollableTextBoxModel(
    ScrollableTextBoxModel.withText(helpShortcutsText())
  );
  ow.fHelpTextBoxTracker = ModelTracker!ScrollableTextBoxModel.from(tracker);
  TextPopupSpec spec;
  spec.overlayName = "helpOverlay";
  spec.cardName = "helpCard";
  spec.headerName = "helpHeader";
  spec.titleText = "Keyboard Shortcuts";
  spec.closeBtnName = "helpCloseBtn";
  spec.textBoxName = "helpTextBox";
  spec.initialText = helpShortcutsText();
  spec.cardWidth = 640.0f;
  spec.cardHeight = 480.0f;

  TextPopupRefs refs = buildTextPopup(ui, root, spec, ow.helpTextBoxTracker());
  ow.helpOverlay = refs.overlay;
  ow.helpCard = refs.card;
  ow.helpTextBox = refs.textBox;
}

void buildInfoOverlay(UiSystem ui, Widget root, ref OverlayWidgets ow) {
  auto tracker = ModelTracker!ScrollableTextBoxModel(
    ScrollableTextBoxModel.withText("")
  );
  ow.fInfoTextBoxTracker = ModelTracker!ScrollableTextBoxModel.from(tracker);
  TextPopupSpec spec;
  spec.overlayName = "infoOverlay";
  spec.cardName = "infoCard";
  spec.headerName = "infoHeader";
  spec.titleText = "Media Information";
  spec.closeBtnName = "infoCloseBtn";
  spec.textBoxName = "infoTextBox";
  spec.initialText = "";
  spec.cardWidth = 640.0f;
  spec.cardHeight = 460.0f;

  TextPopupRefs refs = buildTextPopup(ui, root, spec, ow.infoTextBoxTracker());
  ow.infoOverlay = refs.overlay;
  ow.infoCard = refs.card;
  ow.infoTextBox = refs.textBox;
}

TextPopupRefs buildTextPopup(
  UiSystem ui,
  Widget root,
  in TextPopupSpec spec,
  ref ModelTracker!ScrollableTextBoxModel boxTracker
) {
  TextPopupRefs refs;
  refs.overlay = makeBackdrop(ui, root, spec.overlayName);
  refs.card = makePopupCard(
    ui, refs.overlay, spec.cardName, spec.cardWidth, spec.cardHeight
  );
  buildPopupHeader(
    ui, refs.card, spec.headerName, spec.titleText, spec.closeBtnName
  );
  buildPopupScrollBody(ui, refs, spec, boxTracker);
  return refs;
}

Widget makeBackdrop(UiSystem ui, Widget parent, string name) {
  return WidgetBuilder.make(ui)
    .parent(parent)
    .name(name)
    .rect(RectF(0, 0, 1280, 720))
    .autoSize()
    .visible(false)
    .anchorLeft(0.0f)
    .anchorTop(0.0f)
    .anchorRight(0.0f)
    .anchorBottom(0.0f)
    .flexColumn()
    .justify(JustifyContent.center)
    .alignItems(AlignItems.center)
    .bg(ColorF(0.02f, 0.03f, 0.05f, 0.72f))
    .onMouseDown(overlayBackdropClickEvent)
    // While visible, the overlay is the focus scope and its only group.
    .focusModalRoot(true)
    .focusSkip(true)
    .focusGroupName(name)
    .build();
}

Widget makePopupCard(
  UiSystem ui,
  Widget backdrop,
  string name,
  float w,
  float h
) {
  return WidgetBuilder.make(ui)
    .parent(backdrop)
    .name(name)
    .rect(RectF(0, 0, w, h))
    .fixedSize(w, h)
    .paddingAll(16.0f)
    .flexColumn()
    .gap(10.0f)
    .justify(JustifyContent.start)
    .alignItems(AlignItems.stretch)
    .roundBg(ColorF(0.11f, 0.13f, 0.17f, 0.98f))
    .bgRadius(8.0f)
    .border(ColorF(0.32f, 0.38f, 0.48f, 1.0f))
    .borderWidth(1.0f)
    .handleInput(true)
    .build();
}

void buildPopupHeader(
  UiSystem ui,
  Widget card,
  string headerName,
  string titleText,
  string closeBtnName
) {
  auto header = WidgetBuilder.make(ui)
    .parent(card)
    .name(headerName)
    .rect(RectF(0, 0, 608, 30))
    .fractionWidth(1.0f)
    .fixedHeight(30.0f)
    .flexRow()
    .gap(12.0f)
    .justify(JustifyContent.spaceBetween)
    .alignItems(AlignItems.center)
    .build();

  WidgetBuilder.make(ui)
    .parent(header)
    .name(headerName ~ "Title")
    .rect(RectF(0, 0, 420, 24))
    .fractionWidth(1.0f)
    .minWidth(1.0f)
    .autoHeight()
    .text(titleText)
    .textColor(ColorF(0.95f, 0.97f, 1.0f, 1.0f))
    .fontSize(16.0f)
    .textAlign(TextLabel.Alignment.left)
    .build();

  ButtonBuilder btn;
  btn.name(closeBtnName)
    .text("Close")
    .fixedSize(76.0f, 28.0f)
    .radius(4.0f)
    .padding(4.0f, 10.0f)
    .fontSize(12.5f)
    .action(overlayCloseEvent)
    .build(ui, header, RectF(0, 0, 76, 28));
}

void buildPopupScrollBody(
  UiSystem ui,
  ref TextPopupRefs refs,
  in TextPopupSpec spec,
  ref ModelTracker!ScrollableTextBoxModel boxTracker
) {
  const float bodyW = spec.cardWidth - 32.0f;
  const float bodyH = spec.cardHeight - 72.0f;
  ScrollableTextBoxBuilder stb;
  refs.textBox = stb
    .name(spec.textBoxName)
    .modelTracker(boxTracker)
    .event("")
    .build(ui, refs.card, RectF(0, 0, bodyW, bodyH), ui);
  attachFlexFillSize(refs.textBox);
}

void buildExportOverlay(UiSystem ui, Widget root, ref OverlayWidgets ow) {
  ow.exportOverlay = makeBackdrop(ui, root, "exportOverlay");
  ow.exportCard = makePopupCard(
    ui, ow.exportOverlay, "exportCard", 1088.0f, 576.0f
  );
  buildExportHeader(ui, ow);
  buildExportLogList(ui, ow);
  buildExportFooter(ui, ow);
}

void buildExportHeader(UiSystem ui, ref OverlayWidgets ow) {
  auto header = WidgetBuilder.make(ui)
    .parent(ow.exportCard)
    .name("exportHeader")
    .rect(RectF(0, 0, 1056, 44))
    .fractionWidth(1.0f)
    .fixedHeight(44.0f)
    .flexColumn()
    .gap(4.0f)
    .justify(JustifyContent.center)
    .alignItems(AlignItems.stretch)
    .build();

  ow.exportTitleLabel = WidgetBuilder.make(ui)
    .parent(header)
    .name("exportTitleLabel")
    .rect(RectF(0, 0, 1056, 22))
    .fractionWidth(1.0f)
    .fixedHeight(22.0f)
    .text("Export")
    .textColor(ColorF(0.95f, 0.97f, 1.0f, 1.0f))
    .fontSize(15.0f)
    .textAlign(TextLabel.Alignment.left)
    .ellipsis(true)
    .build();

  ow.exportStepLabel = WidgetBuilder.make(ui)
    .parent(header)
    .name("exportStepLabel")
    .rect(RectF(0, 0, 1056, 18))
    .fractionWidth(1.0f)
    .fixedHeight(18.0f)
    .text("Idle")
    .textColor(ColorF(0.70f, 0.80f, 0.94f, 1.0f))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .ellipsis(true)
    .build();
}

void buildExportLogList(UiSystem ui, ref OverlayWidgets ow) {
  auto listTracker = ModelTracker!VirtListModel(new VirtListModel());
  ow.fExportListTracker = ModelTracker!VirtListModel.from(listTracker);
  ow.exportLogProvider = new ExportLogProvider(ui);

  VirtListStyle listStyle;
  listStyle.scrollbarThickness = 16.0f;
  listStyle.scrollbarGap = 4.0f;
  listStyle.itemGap = 1.0f;
  listStyle.defaultItemMainSize = 20.0f;
  listStyle.cornerRadius = 6.0f;

  VirtListBuilder vb;
  ow.exportVirtList = vb
    .name("exportLogList")
    .modelTracker(ow.exportListTracker())
    .provider(ow.exportLogProvider)
    .event(exportLogChangedEvent)
    .direction(FlexDirection.column)
    .gap(1.0f)
    .defaultItemSize(20.0f)
    .stretchCrossAxis(false)
    .style(listStyle)
    .build(ui, ow.exportCard, RectF(0, 0, 1056, 440), ui);
  attachFlexFillSize(ow.exportVirtList);
}

void buildExportFooter(UiSystem ui, ref OverlayWidgets ow) {
  auto footer = WidgetBuilder.make(ui)
    .parent(ow.exportCard)
    .name("exportFooter")
    .rect(RectF(0, 0, 1056, 48))
    .fractionWidth(1.0f)
    .fixedHeight(48.0f)
    .flexColumn()
    .gap(6.0f)
    .justify(JustifyContent.center)
    .alignItems(AlignItems.stretch)
    .build();

  auto pState = new ExportProgressState();
  auto drawPath = new Path2d();
  ow.exportProgressState = pState;

  ow.exportProgressBar = WidgetBuilder.make(ui)
    .parent(footer)
    .name("exportProgressBar")
    .rect(RectF(0, 0, 1056, 12))
    .fractionWidth(1.0f)
    .fixedHeight(12.0f)
    .roundBg(ColorF(0.08f, 0.10f, 0.14f, 1.0f))
    .bgRadius(4.0f)
    .border(ColorF(0.24f, 0.29f, 0.38f, 1.0f))
    .borderWidth(1.0f)
    .onDraw((Renderer r, in Widget w) {
      drawExportProgressBar(r, w, pState, drawPath);
    })
    .build();

  buildExportStatusRow(ui, footer, ow);
}

void buildExportStatusRow(
  UiSystem ui,
  Widget footer,
  ref OverlayWidgets ow
) {
  auto row = WidgetBuilder.make(ui)
    .parent(footer)
    .name("exportStatusRow")
    .rect(RectF(0, 0, 1056, 28))
    .fractionWidth(1.0f)
    .fixedHeight(28.0f)
    .flexRow()
    .gap(12.0f)
    .justify(JustifyContent.spaceBetween)
    .alignItems(AlignItems.center)
    .build();

  ow.exportProgressLabel = WidgetBuilder.make(ui)
    .parent(row)
    .name("exportProgressLabel")
    .rect(RectF(0, 0, 940, 20))
    .fractionWidth(1.0f)
    .minWidth(1.0f)
    .autoHeight()
    .text("0%")
    .textColor(ColorF(0.86f, 0.90f, 0.96f, 1.0f))
    .fontSize(12.5f)
    .textAlign(TextLabel.Alignment.left)
    .ellipsis(true)
    .build();

  ButtonBuilder btn;
  ow.exportActionButton = btn
    .name("exportActionBtn")
    .text("Cancel")
    .fixedSize(84.0f, 28.0f)
    .radius(4.0f)
    .padding(4.0f, 12.0f)
    .fontSize(12.5f)
    .action(exportActionEvent)
    .build(ui, row, RectF(0, 0, 84, 28));
}

void attachFlexFillSize(Widget w) {
  auto sz = new Size();
  sz.width = Dimension(1.0f, SizingMode.fraction);
  sz.height = Dimension(1.0f, SizingMode.fraction);
  sz.minWidth = 1.0f;
  sz.minHeight = 1.0f;
  w.components.size = sz;
  w.update(WidgetUpdateScope.layout);
}

void drawExportProgressBar(
  Renderer r,
  in Widget w,
  const ExportProgressState state,
  Path2d drawPath
) {
  import std.algorithm.comparison : clamp;

  if (r is null || state is null || drawPath is null) {
    return;
  }
  Canvas c = r.canvas();
  if (c is null) {
    return;
  }
  const RectF area = w.contentArea();
  if (area.width <= 0.0f || area.height <= 0.0f) {
    return;
  }
  const double ratio = clamp(state.progress, 0.0, 1.0);
  const float fillW = cast(float)(area.width * ratio);
  if (fillW <= 0.0f) {
    return;
  }
  drawPath.clear();
  drawPath.rect(RectF(area.x, area.y, fillW, area.height));
  c.fillStyle(FillStyle.solid(progressFillColor(state)));
  c.fill(drawPath);
}

ColorF progressFillColor(const ExportProgressState state) {
  if (state.failed) {
    return ColorF(0.84f, 0.28f, 0.28f, 1.0f);
  }
  if (state.cancelled) {
    return ColorF(0.86f, 0.62f, 0.22f, 1.0f);
  }
  if (!state.active && state.progress >= 1.0) {
    return ColorF(0.24f, 0.78f, 0.46f, 1.0f);
  }
  return ColorF(0.24f, 0.68f, 0.92f, 1.0f);
}

unittest {
  import std.algorithm.searching : canFind;
  import yguilib.controls.common : findWidgetView;
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.scrollable_textbox : registerScrollableTextBox,
    ScrollableTextBoxWidgetView, scrollableTextBoxWidgetViewName;
  import yguilib.controls.tooltip : TooltipLayerBuilder;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widget.layout_components : SizingMode;
  import yvidtrim.version_info : yvidtrimRepoUrl, yvidtrimVersionBanner;

  const string help = helpShortcutsText();
  assert(help.canFind("Space"));
  assert(help.canFind("Ctrl+Enter"));
  assert(help.canFind("Ctrl+Alt+I"));
  assert(help.canFind("Shift+L"));
  assert(help.canFind("Toggle audio mute"));
  assert(help.canFind("Toggle fullscreen window"));
  assert(help.canFind("Cycle viewport UI"));
  assert(help.canFind("exit fullscreen"));
  assert(help.canFind(yvidtrimVersionBanner()));
  assert(help.canFind(yvidtrimAboutText()));
  assert(help.canFind(yvidtrimRepoUrl));

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));
  ui.pushController(registerScrollableTextBox(ui));

  auto root = WidgetBuilder.make(ui)
    .name("testRoot")
    .rect(RectF(0, 0, 1280, 720))
    .flexColumn()
    .build();
  TooltipLayerBuilder tb;
  auto tipLayer = tb.name("tooltipLayer").build(ui, root);

  auto ow = buildOverlays(ui, root, tipLayer);
  assert(root.children.length == 4);
  assert(root.children[0] is ow.helpOverlay);
  assert(root.children[1] is ow.infoOverlay);
  assert(root.children[2] is ow.exportOverlay);
  assert(root.children[3] is tipLayer);

  foreach (ov; [ow.helpOverlay, ow.infoOverlay, ow.exportOverlay]) {
    assert(!ov.visible);
    assert(ov.handleInput);
    assert(ov.components.anchor !is null);
    // Each overlay is a non-focusable modal focus scope named like it.
    assert(ov.components.focus !is null);
    assert(ov.components.focus.modalRoot);
    assert(ov.components.focus.skip);
    assert(ov.components.focus.focusGroupName == ov.name);
  }

  // A visible overlay scopes focus to its Close button and text box.
  ow.helpOverlay.visible = true;
  ui.focusWidget(ow.helpTextBox);
  assert(ui.focusedWidget() is ow.helpTextBox);
  assert(ui.focusGroupWithName("helpOverlay"));
  assert(ui.focusedWidget() is ow.helpTextBox); // remembered member
  // The info overlay is hidden, so it is not in the focus scope.
  assert(!ui.focusGroupWithName("infoOverlay"));
  ui.clearFocus();
  ow.helpOverlay.visible = false;
  assert(ow.helpTextBox.components.size.width.mode == SizingMode.fraction);
  assert(ow.helpTextBox.components.size.height.mode == SizingMode.fraction);
  assert(ow.infoTextBox.components.size.width.mode == SizingMode.fraction);
  assert(ow.infoTextBox.components.size.height.mode == SizingMode.fraction);

  auto stbv = findWidgetView!ScrollableTextBoxWidgetView(
    ui, scrollableTextBoxWidgetViewName
  );
  assert(stbv !is null);
  assert(stbv.scrollArea(ow.helpTextBox).components.scrollableArea !is null);
  assert(stbv.scrollArea(ow.infoTextBox).components.scrollableArea !is null);
  assert(stbv.textLabel(ow.helpTextBox).components.textLabel.multiline);
  assert(stbv.textLabel(ow.infoTextBox).components.textLabel.multiline);
  assert(ow.exportVirtList.components.size.width.mode == SizingMode.fraction);
  assert(ow.exportVirtList.components.size.height.mode == SizingMode.fraction);
  assert(ow.exportProgressBar.components.customDraw !is null);
  assert(ow.exportActionButton.components.textLabel.caption == "Cancel");

  ow.exportLogProvider.appendLines(["line 1", "line 2"]);
  assert(ow.exportLogProvider.count() == 2);
  auto item = ow.exportLogProvider.createItem(null);
  ow.exportLogProvider.bindItem(item, 1);
  assert(item.components.textLabel.caption == "line 2");
  ow.exportLogProvider.clear();
  assert(ow.exportLogProvider.count() == 0);

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.children) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(root);
}
