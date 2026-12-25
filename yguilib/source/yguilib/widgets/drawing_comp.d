module yguilib.widgets.drawing_comp;

import yguilib.render.render_types : ColorF, PointF, ReliefFill;
import yguilib.style : BoxShadow, defaultBackgroundRadius,
  defaultBorderDashGap, defaultBorderDashLen, defaultBorderRadius,
  defaultBorderWidth, defaultTextLabelColor, reliefFlat,
  WidgetColors;
import yguilib.theme : isThemeColorArg, ThemeColor, themeColorFrom;
import yguilib.render.renderer : Renderer;
import yguilib.render.font : defaultFontPtSize;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.widget;
import colors = yguilib.render.render_types;

package(yguilib) import yguilib.widgets.internal.layout_text :
  TextAlignment, sanitizeSingleLine;

/// Side of a `Background` or `Border` that joins a neighbour: it has square
/// corners and no border line. Layout still reserves the border width there.
enum OpenSide {
  none,
  top,
  right,
  bottom,
  left,
}

class Background : WidgetComponent {
  enum Style {
    rect,
    round,
    none,
  }

  this(C)(C color, Style style, float cornerRadius) if (isThemeColorArg!C) {
    this.color = themeColorFrom(color);
    this.style = style;
    this.cornerRadius = cornerRadius;
  }

  Background withCornerRadius(float r) {
    this.cornerRadius = r;
    return this;
  }

  static Background rect(C)(C color) if (isThemeColorArg!C) {
    return new Background(color, Style.rect, defaultBackgroundRadius);
  }

  static Background round(C)(C color, float cornerRadius)
  if (isThemeColorArg!C) {
    return new Background(color, Style.round, cornerRadius);
  }

  ThemeColor color;
  Style style;
  float cornerRadius = defaultBackgroundRadius;
  /// Side with square corners; the drop shadow ignores it.
  OpenSide openSide = OpenSide.none;
  /// How raised (up to 1) or sunken (down to -1) the face and its border look
  /// with `ControlLook.relief`; 0 is flat.
  float relief = reliefFlat;
  /// Gradient direction of a raised face.
  ReliefFill reliefFill = ReliefFill.vertical;
  /// Optional drop shadow drawn under the background shape.
  BoxShadow shadow;
}

class TextLabel : WidgetComponent {
  // TODO RTL support
  alias Alignment = TextAlignment;

  this(C)(string caption, C color) if (isThemeColorArg!C) {
    this.caption = caption;
    this.color = themeColorFrom(color);
  }

  TextLabel withFontSize(float pt) {
    this.fontSize = pt;
    return this;
  }

  TextLabel withAlignment(Alignment align_) {
    this.alignment = align_;
    return this;
  }

  TextLabel withMultiline(bool multi) {
    this.multiline = multi;
    return this;
  }

  TextLabel withEllipsis(bool ellipsis) {
    this.overflowEllipsis = ellipsis;
    return this;
  }

  TextLabel withFont(string fontName) {
    this.font = fontName;
    return this;
  }

  /// Returns true when the last layout truncated or overflowed the text.
  bool getTruncated() const nothrow @safe {
    return layoutCache.valid && layoutCache.truncated;
  }

  // empty means default embedded font
  string font;
  // 0 or infinity must fallback to defaultFontPtSize
  float fontSize = defaultFontPtSize;
  string caption = "TextLabel";
  ThemeColor color = defaultTextLabelColor;
  /// When true, enables line wrapping and preserves explicit line breaks.
  /// When false, newlines ('\r\n', '\n', '\r') are replaced with spaces.
  bool multiline;
  /// When true, truncates overflowing text with "...".
  bool overflowEllipsis = true;
  /// Horizontal alignment of text within the content area.
  Alignment alignment = Alignment.left;
  /// Captions the label may show later, e.g. the items of a combobox: the
  /// auto width fits the widest, so changing to one does not resize.
  string[] sizeCaptions;

package(yguilib):
  import yguilib.widgets.internal.text_label_cache :
    TextLayoutCache, TextContentSizeCache;
  /// Cached text formatting used by the paint system.
  TextLayoutCache layoutCache;
  /// Cached measured content size used by the layout system.
  TextContentSizeCache contentSizeCache;
}

class Border : WidgetComponent {
  enum Style {
    rect,
    dashed,
    round,
    roundDashed,
    none,
  }

  this(C)(C color, float width, Style style) if (isThemeColorArg!C) {
    this.color = themeColorFrom(color);
    this.width = width;
    this.style = style;
  }

  Border withCornerRadius(float r) {
    this.cornerRadius = r;
    return this;
  }

  Border withDashes(float dashLen, float gap) {
    this.dashLen = dashLen;
    this.gap = gap;
    return this;
  }

  static Border rect(C)(C color, float width) if (isThemeColorArg!C) {
    return new Border(color, width, Style.rect);
  }

  static Border round(C)(C color, float cornerRadius, float width)
  if (isThemeColorArg!C) {
    auto b = new Border(color, width, Style.round);
    b.cornerRadius = cornerRadius;
    return b;
  }

  static Border dashed(C)(
    C color,
    float width,
    float dashLen,
    float gap
  ) if (isThemeColorArg!C) {
    auto b = new Border(color, width, Style.dashed);
    b.dashLen = dashLen;
    b.gap = gap;
    return b;
  }

  static Border roundDashed(C)(C color, float cornerRadius, float width)
  if (isThemeColorArg!C) {
    auto b = new Border(color, width, Style.roundDashed);
    b.cornerRadius = cornerRadius;
    return b;
  }

  ThemeColor color;
  Style style;
  /// logical points
  float width = defaultBorderWidth;
  float dashLen = defaultBorderDashLen;
  float gap = defaultBorderDashGap;
  float cornerRadius = defaultBorderRadius;
  /// Side drawn without a line and with square corners.
  OpenSide openSide = OpenSide.none;
}

/**
 * Custom content painter invoked by the widget painter after the text label,
 * inside the `clipContents` clip. The delegate draws through `r.getCanvas()` in
 * content-local coordinates (the canvas is translated to the absolute
 * content rect origin, read it with `r.getCanvas().getTransform()` e/f); direct
 * `Renderer` calls stay in absolute logic coordinates. Canvas state changes
 * are undone by a surrounding save/restore.
 */
class CustomDraw : WidgetComponent {
  void delegate(Renderer r, in Widget w) drawFunc;
}

class DebugDrawComponent : WidgetComponent {
  /// can be disabled or enabled on runtime
  bool enabled = true;
  /// should visible=false widgets be drawn
  bool drawHidden = false;
  /// if true enables debug draw for children widgets as if they have the same
  /// DebugDrawComponent, so that it's enough to add DebugDrawComponent with
  /// recursive=true only to the root widget to visualize the whole tree.
  bool recursive;
  /// text and frame color
  ColorF fgColor = colors.yellow;
  /// if widget is invisible use that color
  ColorF hiddenFgColor = ColorF(
    colors.yellow.r, colors.yellow.g, colors.yellow.b, 0.4
  );
  /// text background color
  ColorF bgColor = colors.black;
  ColorF hiddenBgColor = ColorF(
    colors.black.r, colors.black.g, colors.black.b, 0.4
  );
}

unittest {
  // Test sanitizeSingleLine
  assert(sanitizeSingleLine("Hello\r\nWorld") == "Hello World");
  assert(sanitizeSingleLine("Line1\nLine2\rLine3") == "Line1 Line2 Line3");
  assert(sanitizeSingleLine("SingleLine") == "SingleLine");

  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.widgets.internal.text_label_cache : layoutLines, TextLayoutKey;
  import yguilib.window : Window;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_drawing_components");
  win.create();
  scope(exit) win.destroy();

  auto r = new Renderer(320, 240, 1.0f);
  scope(exit) r.destroy();

  auto font = r.getDefaultFont();
  assert(font !is null);

  TextLayoutKey keyFromLabel(
    const TextLabel tl,
    float availW,
    float availH
  ) {
    TextLayoutKey k;
    k.withSize(availW, availH)
      .withCaption(tl.caption)
      .withFont(font)
      .withMultiline(tl.multiline)
      .withEllipsis(tl.overflowEllipsis)
      .withAlignment(tl.alignment);
    return k;
  }

  // Single line without overflow
  auto tl1 = new TextLabel("Hello", ColorF(1, 1, 1, 1));
  auto lines1 = layoutLines(
    tl1.layoutCache, r, font, keyFromLabel(tl1, 200.0f, 100.0f)
  );
  assert(lines1.length == 1);
  assert(lines1[0].text == "Hello");
  assert(lines1[0].xOffset == 0.0f);

  // Single line with newlines when multiline is false
  auto tlNewlines = new TextLabel("Hello\r\nWorld", ColorF(1, 1, 1, 1));
  auto linesNewlines = layoutLines(
    tlNewlines.layoutCache, r, font, keyFromLabel(tlNewlines, 200.0f, 100.0f)
  );
  assert(linesNewlines.length == 1);
  assert(linesNewlines[0].text == "Hello World");

  // Single line with overflowEllipsis == true
  const float fullW = r.measureTextWithFont(
    "Long text that should overflow", font
  ).x;
  auto tlOverflow = new TextLabel(
    "Long text that should overflow",
    ColorF(1, 1, 1, 1)
  );
  auto linesOverflow = layoutLines(
    tlOverflow.layoutCache, r, font,
    keyFromLabel(tlOverflow, fullW * 0.5f, 100.0f)
  );
  assert(linesOverflow.length == 1);
  assert(linesOverflow[0].text.length >= 3);
  assert(linesOverflow[0].text[$ - 3 .. $] == "...");
  assert(linesOverflow[0].width <= fullW * 0.5f);

  // Single line with overflowEllipsis == false
  tlOverflow.overflowEllipsis = false;
  auto linesNoEllipsis = layoutLines(
    tlOverflow.layoutCache, r, font,
    keyFromLabel(tlOverflow, fullW * 0.5f, 100.0f)
  );
  assert(linesNoEllipsis.length == 1);
  assert(linesNoEllipsis[0].text == "Long text that should overflow");

  // Alignment: left, center, right
  auto tlAlign = new TextLabel("Centered", ColorF(1, 1, 1, 1));
  tlAlign.alignment = TextLabel.Alignment.center;
  auto linesCenter = layoutLines(
    tlAlign.layoutCache, r, font, keyFromLabel(tlAlign, 200.0f, 100.0f)
  );
  assert(linesCenter.length == 1);
  const float expectedCenter = (200.0f - linesCenter[0].width) * 0.5f;
  assert(linesCenter[0].xOffset == expectedCenter);

  tlAlign.alignment = TextLabel.Alignment.right;
  auto linesRight = layoutLines(
    tlAlign.layoutCache, r, font, keyFromLabel(tlAlign, 200.0f, 100.0f)
  );
  assert(linesRight.length == 1);
  const float expectedRight = 200.0f - linesRight[0].width;
  assert(linesRight[0].xOffset == expectedRight);

  // Multiline: explicit breaks
  auto tlMulti = new TextLabel("Line 1\nLine 2\r\nLine 3", ColorF(1, 1, 1, 1));
  tlMulti.multiline = true;
  auto linesMulti = layoutLines(
    tlMulti.layoutCache, r, font, keyFromLabel(tlMulti, 200.0f, 100.0f)
  );
  assert(linesMulti.length == 3);
  assert(linesMulti[0].text == "Line 1");
  assert(linesMulti[1].text == "Line 2");
  assert(linesMulti[2].text == "Line 3");

  // Multiline: word wrapping
  auto tlWrap = new TextLabel(
    "Word one word two word three word four",
    ColorF(1, 1, 1, 1)
  );
  tlWrap.multiline = true;
  const float wrapW = r.measureTextWithFont("Word one word two", font).x + 5.0f;
  auto linesWrap = layoutLines(
    tlWrap.layoutCache, r, font, keyFromLabel(tlWrap, wrapW, 500.0f)
  );
  assert(linesWrap.length >= 2);
  foreach (const ref l; linesWrap) {
    assert(l.width <= wrapW);
  }

  // Multiline: vertical truncation with overflowEllipsis == true
  float lineStep = r.logicFromPixelsFloat(
    font.getLineSkip() > 0 ? font.getLineSkip() : font.getHeight()
  );
  float firstLineH = r.measureTextWithFont("A", font).y;
  // Fit exactly 2 lines
  float limitH = lineStep + firstLineH + 2.0f;
  auto linesVertTrunc = layoutLines(
    tlMulti.layoutCache, r, font, keyFromLabel(tlMulti, 200.0f, limitH)
  );
  assert(linesVertTrunc.length == 2);
  assert(linesVertTrunc[1].text[$ - 3 .. $] == "...");

  // Multiline: vertical truncation with overflowEllipsis == false
  tlMulti.overflowEllipsis = false;
  auto linesVertNoTrunc = layoutLines(
    tlMulti.layoutCache, r, font, keyFromLabel(tlMulti, 200.0f, limitH)
  );
  assert(linesVertNoTrunc.length == 2);
  assert(linesVertNoTrunc[1].text == "Line 2");

  // Test layoutLines caching
  auto tlCache = new TextLabel("Cached line", ColorF(1, 1, 1, 1));
  auto linesC1 = layoutLines(
    tlCache.layoutCache, r, font, keyFromLabel(tlCache, 200.0f, 100.0f)
  );
  auto linesC2 = layoutLines(
    tlCache.layoutCache, r, font, keyFromLabel(tlCache, 200.0f, 100.0f)
  );
  assert(linesC1.ptr == linesC2.ptr);

  // Changing caption invalidates cache
  tlCache.caption = "Updated line";
  auto linesC3 = layoutLines(
    tlCache.layoutCache, r, font, keyFromLabel(tlCache, 200.0f, 100.0f)
  );
  assert(linesC3.length == 1);
  assert(linesC3[0].text == "Updated line");
  assert(linesC3.ptr != linesC1.ptr);

  // getTruncated() reports false before layout, false when fitting,
  // and true on horizontal single-line or vertical multiline overflow.
  auto tlUnlaid = new TextLabel("Unlaid", ColorF(1, 1, 1, 1));
  assert(!tlUnlaid.getTruncated());

  assert(!tl1.getTruncated());

  tlOverflow.overflowEllipsis = true;
  layoutLines(
    tlOverflow.layoutCache, r, font,
    keyFromLabel(tlOverflow, fullW * 0.5f, 100.0f)
  );
  assert(tlOverflow.getTruncated());

  tlOverflow.overflowEllipsis = false;
  layoutLines(
    tlOverflow.layoutCache, r, font,
    keyFromLabel(tlOverflow, fullW * 0.5f, 100.0f)
  );
  assert(tlOverflow.getTruncated());

  layoutLines(
    tlMulti.layoutCache, r, font, keyFromLabel(tlMulti, 200.0f, 100.0f)
  );
  assert(!tlMulti.getTruncated());

  layoutLines(
    tlMulti.layoutCache, r, font, keyFromLabel(tlMulti, 200.0f, limitH)
  );
  assert(tlMulti.getTruncated());
}

unittest {
  // Test Background builder & factories
  auto bgRound = Background.round(ColorF(1, 0, 0, 1), 8.0f);
  assert(bgRound.style == Background.Style.round);
  assert(bgRound.cornerRadius == 8.0f);

  auto bgRect = Background.rect(ColorF(0, 1, 0, 1))
    .withCornerRadius(4.0f);
  assert(bgRect.style == Background.Style.rect);
  assert(bgRect.cornerRadius == 4.0f);

  // Test Border builder & factories
  auto bRound = Border.round(ColorF(0, 0, 1, 1), 6.0f, 2.0f);
  assert(bRound.style == Border.Style.round);
  assert(bRound.cornerRadius == 6.0f);
  assert(bRound.width == 2.0f);

  auto bDashed = Border.dashed(ColorF(1, 1, 0, 1), 1.5f, 6.0f, 3.0f);
  assert(bDashed.style == Border.Style.dashed);
  assert(bDashed.dashLen == 6.0f);
  assert(bDashed.gap == 3.0f);

  // Test TextLabel builder
  auto tl = new TextLabel("Title", ColorF(1, 1, 1, 1))
    .withFontSize(16.0f)
    .withAlignment(TextLabel.Alignment.center)
    .withMultiline(true)
    .withEllipsis(false);
  assert(tl.caption == "Title");
  assert(tl.fontSize == 16.0f);
  assert(tl.alignment == TextLabel.Alignment.center);
  assert(tl.multiline);
  assert(!tl.overflowEllipsis);
}

/// Applies background, border, and text colors to `w`.
/// `w` is allowed to be null (no-op).
void applyColors(Widget w, in WidgetColors c) {
  if (w is null || w.getReleased()) {
    return;
  }
  bool changed = false;
  if (w.components.background !is null &&
      w.components.background.color != c.bg) {
    w.components.background.color = c.bg;
    changed = true;
  }
  if (w.components.border !is null && w.components.border.color != c.border) {
    w.components.border.color = c.border;
    changed = true;
  }
  if (w.components.textLabel !is null &&
      w.components.textLabel.color != c.text) {
    w.components.textLabel.color = c.text;
    changed = true;
  }
  if (changed) {
    w.update(WidgetUpdateScope.visuals);
  }
}

/// Sets how raised the background of `w` looks (`Background.relief`), if it has
/// one.
void applyRelief(Widget w, float relief) {
  assert(w !is null, "w must not be null");
  assert(relief >= -1.0f && relief <= 1.0f, "relief must be in [-1, 1]");
  auto bg = w.components.background;
  if (bg !is null && bg.relief != relief) {
    bg.relief = relief;
    w.update(WidgetUpdateScope.visuals);
  }
}

/// Sets the gradient of the background of `w`, if it has one.
void applyReliefFill(Widget w, ReliefFill fill) {
  assert(w !is null, "w must not be null");
  auto bg = w.components.background;
  if (bg !is null && bg.reliefFill != fill) {
    bg.reliefFill = fill;
    w.update(WidgetUpdateScope.visuals);
  }
}

/// Sets the open side of the background and border of `w`, if present.
void applyOpenSide(Widget w, OpenSide side) {
  assert(w !is null, "w must not be null");
  auto bg = w.components.background;
  auto border = w.components.border;
  bool changed = false;
  if (bg !is null && bg.openSide != side) {
    bg.openSide = side;
    changed = true;
  }
  if (border !is null && border.openSide != side) {
    border.openSide = side;
    changed = true;
  }
  if (changed) {
    w.update(WidgetUpdateScope.visuals);
  }
}

/// Applies background and border colors to `w`.
/// `w` is allowed to be null (no-op).
void applyBgAndBorderColors(B, R)(Widget w, B bg, R border)
if (isThemeColorArg!B && isThemeColorArg!R) {
  if (w is null || w.getReleased()) {
    return;
  }
  bool changed = false;
  if (w.components.background !is null &&
      w.components.background.color != bg) {
    w.components.background.color = bg;
    changed = true;
  }
  if (w.components.border !is null && w.components.border.color != border) {
    w.components.border.color = border;
    changed = true;
  }
  if (changed) {
    w.update(WidgetUpdateScope.visuals);
  }
}
