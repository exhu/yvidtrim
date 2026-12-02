/**
 * Declarative modal overlay widget trees for Help (`?`), Media Info
 * (`Ctrl+Alt+I`), and Smart Cut Export Output & Progress (`Ctrl+Enter`).
 */
module yvidtrim.uitree.overlays;

import std.typecons : Nullable;
import yguilib.controls.button : ButtonBuilder;
import yguilib.controls.scrollbars : ScrollbarBuilder, ScrollbarModel;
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
import yvidtrim.version_info : yvidtrimVersionBanner;

/// View event emitted when a modal dimmed backdrop is clicked.
enum overlayBackdropClickEvent = "yvidtrimOverlayBackdropClick";
/// View event emitted when a Help or Info Close button is clicked.
enum overlayCloseEvent = "yvidtrimOverlayClose";
/// View event emitted when the Help ScrollableArea layout/offset changes.
enum helpScrollChangedEvent = "yvidtrimHelpScrollChanged";
/// View event emitted when the Help vertical scrollbar moves.
enum helpScrollbarEvent = "yvidtrimHelpScrollbar";
/// View event emitted when the Info ScrollableArea layout/offset changes.
enum infoScrollChangedEvent = "yvidtrimInfoScrollChanged";
/// View event emitted when the Info vertical scrollbar moves.
enum infoScrollbarEvent = "yvidtrimInfoScrollbar";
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
    ~ "MOUSE CONTROLS\n"
    ~ "  Timeline bar     Click or drag thumb to seek; arrows step 1 frame\n"
    ~ "  Transport bar    Transport, marks, loop, mute, full, Info, ? buttons\n"
    ~ "  Hover hints      Hover buttons or truncated filename for tooltips\n"
    ~ "  Popups           Scroll with scrollbar or wheel; click backdrop/Close"
    ~ "\n\n" ~ yvidtrimVersionBanner();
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
  Widget helpScrollArea;
  Widget helpTextLabel;
  Widget helpScrollbar;

  Widget infoOverlay;
  Widget infoCard;
  Widget infoScrollArea;
  Widget infoTextLabel;
  Widget infoScrollbar;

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

  /// Tracked Help scrollbar model (initialized by `buildOverlays`).
  ref ModelTracker!ScrollbarModel helpSbTracker() return {
    return fHelpSbTracker.get;
  }

  /// Tracked Info scrollbar model (initialized by `buildOverlays`).
  ref ModelTracker!ScrollbarModel infoSbTracker() return {
    return fInfoSbTracker.get;
  }

  /// Tracked Export log VirtList model (initialized by `buildOverlays`).
  ref ModelTracker!VirtListModel exportListTracker() return {
    return fExportListTracker.get;
  }

private:
  Nullable!(ModelTracker!ScrollbarModel) fHelpSbTracker;
  Nullable!(ModelTracker!ScrollbarModel) fInfoSbTracker;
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
  string bodyRowName;
  string scrollAreaName;
  string scrollChangedEv;
  string textLabelName;
  string initialText;
  string scrollbarName;
  string scrollbarEv;
  float cardWidth;
  float cardHeight;
}

struct TextPopupRefs {
  Widget overlay;
  Widget card;
  Widget scrollArea;
  Widget textLabel;
  Widget scrollbar;
}

void buildHelpOverlay(UiSystem ui, Widget root, ref OverlayWidgets ow) {
  auto sbTracker = ModelTracker!ScrollbarModel(
    new ScrollbarModel().withRange(0, 0).withVisibleSize(1).withStepSize(24)
  );
  ow.fHelpSbTracker = ModelTracker!ScrollbarModel.from(sbTracker);
  TextPopupSpec spec;
  spec.overlayName = "helpOverlay";
  spec.cardName = "helpCard";
  spec.headerName = "helpHeader";
  spec.titleText = "Keyboard Shortcuts";
  spec.closeBtnName = "helpCloseBtn";
  spec.bodyRowName = "helpBodyRow";
  spec.scrollAreaName = "helpScrollArea";
  spec.scrollChangedEv = helpScrollChangedEvent;
  spec.textLabelName = "helpTextLabel";
  spec.initialText = helpShortcutsText();
  spec.scrollbarName = "helpScrollbar";
  spec.scrollbarEv = helpScrollbarEvent;
  spec.cardWidth = 640.0f;
  spec.cardHeight = 480.0f;

  TextPopupRefs refs = buildTextPopup(ui, root, spec, ow.helpSbTracker());
  ow.helpOverlay = refs.overlay;
  ow.helpCard = refs.card;
  ow.helpScrollArea = refs.scrollArea;
  ow.helpTextLabel = refs.textLabel;
  ow.helpScrollbar = refs.scrollbar;
}

void buildInfoOverlay(UiSystem ui, Widget root, ref OverlayWidgets ow) {
  auto sbTracker = ModelTracker!ScrollbarModel(
    new ScrollbarModel().withRange(0, 0).withVisibleSize(1).withStepSize(24)
  );
  ow.fInfoSbTracker = ModelTracker!ScrollbarModel.from(sbTracker);
  TextPopupSpec spec;
  spec.overlayName = "infoOverlay";
  spec.cardName = "infoCard";
  spec.headerName = "infoHeader";
  spec.titleText = "Media Information";
  spec.closeBtnName = "infoCloseBtn";
  spec.bodyRowName = "infoBodyRow";
  spec.scrollAreaName = "infoScrollArea";
  spec.scrollChangedEv = infoScrollChangedEvent;
  spec.textLabelName = "infoTextLabel";
  spec.initialText = "";
  spec.scrollbarName = "infoScrollbar";
  spec.scrollbarEv = infoScrollbarEvent;
  spec.cardWidth = 640.0f;
  spec.cardHeight = 460.0f;

  TextPopupRefs refs = buildTextPopup(ui, root, spec, ow.infoSbTracker());
  ow.infoOverlay = refs.overlay;
  ow.infoCard = refs.card;
  ow.infoScrollArea = refs.scrollArea;
  ow.infoTextLabel = refs.textLabel;
  ow.infoScrollbar = refs.scrollbar;
}

TextPopupRefs buildTextPopup(
  UiSystem ui,
  Widget root,
  in TextPopupSpec spec,
  ref ModelTracker!ScrollbarModel sbTracker
) {
  TextPopupRefs refs;
  refs.overlay = makeBackdrop(ui, root, spec.overlayName);
  refs.card = makePopupCard(
    ui, refs.overlay, spec.cardName, spec.cardWidth, spec.cardHeight
  );
  buildPopupHeader(
    ui, refs.card, spec.headerName, spec.titleText, spec.closeBtnName
  );
  buildPopupScrollBody(ui, refs, spec, sbTracker);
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
  ref ModelTracker!ScrollbarModel sbTracker
) {
  auto row = WidgetBuilder.make(ui)
    .parent(refs.card)
    .name(spec.bodyRowName)
    .rect(RectF(0, 0, 608, 390))
    .fractionWidth(1.0f)
    .fractionHeight(1.0f)
    .minHeight(1.0f)
    .flexRow()
    .gap(6.0f)
    .justify(JustifyContent.start)
    .alignItems(AlignItems.stretch)
    .build();

  refs.scrollArea = WidgetBuilder.make(ui)
    .parent(row)
    .name(spec.scrollAreaName)
    .rect(RectF(0, 0, 584, 390))
    .fractionWidth(1.0f)
    .minWidth(1.0f)
    .fractionHeight(1.0f)
    .minHeight(1.0f)
    .paddingAll(10.0f)
    .roundBg(ColorF(0.07f, 0.09f, 0.12f, 1.0f))
    .bgRadius(6.0f)
    .border(ColorF(0.22f, 0.26f, 0.34f, 1.0f))
    .borderWidth(1.0f)
    .scrollableArea()
    .onScrollChanged(spec.scrollChangedEv)
    .build();

  refs.textLabel = WidgetBuilder.make(ui)
    .parent(refs.scrollArea)
    .name(spec.textLabelName)
    .rect(RectF(0, 0, 552, 200))
    .fixedWidth(552.0f)
    .autoHeight()
    .text(spec.initialText)
    .textColor(ColorF(0.88f, 0.91f, 0.96f, 1.0f))
    .fontSize(13.0f)
    .textAlign(TextLabel.Alignment.left)
    .multiline(true)
    .ellipsis(false)
    .build();

  ScrollbarBuilder sb;
  refs.scrollbar = sb
    .name(spec.scrollbarName)
    .modelTracker(sbTracker)
    .event(spec.scrollbarEv)
    .direction(FlexDirection.column)
    .thickness(18.0f)
    .build(ui, row, RectF(0, 0, 18, 390), ui);
  attachVerticalFlexSize(refs.scrollbar, 18.0f);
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

void attachVerticalFlexSize(Widget scrollbar, float width) {
  auto sz = new Size();
  sz.width = Dimension(width, SizingMode.fixed);
  sz.height = Dimension(1.0f, SizingMode.fraction);
  sz.minHeight = 1.0f;
  scrollbar.components.size = sz;
  scrollbar.update(WidgetUpdateScope.layout);
}

void attachFlexFillSize(Widget virtList) {
  auto sz = new Size();
  sz.width = Dimension(1.0f, SizingMode.fraction);
  sz.height = Dimension(1.0f, SizingMode.fraction);
  sz.minWidth = 1.0f;
  sz.minHeight = 1.0f;
  virtList.components.size = sz;
  virtList.update(WidgetUpdateScope.layout);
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
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.controls.tooltip : TooltipLayerBuilder;
  import yguilib.controls.virtlist : registerVirtList;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widget.layout_components : SizingMode;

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

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  ui.pushController(registerVirtList(ui));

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
  }
  assert(ow.helpScrollArea.components.scrollableArea !is null);
  assert(ow.infoScrollArea.components.scrollableArea !is null);
  assert(ow.helpTextLabel.components.textLabel.multiline);
  assert(ow.infoTextLabel.components.textLabel.multiline);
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
