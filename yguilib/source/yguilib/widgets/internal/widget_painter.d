module yguilib.widgets.internal.widget_painter;

package(yguilib):

import std.math : floor;
import yguilib.render.renderer : Renderer;
import yguilib.render.path2d : Path2d;
import yguilib.render.canvas_types : FillStyle, LineCap, LineJoin, Shadow,
  StrokeStyle;
import yguilib.render.font : Font;
import yguilib.render.render_types : ColorF, DashPattern, PointF, RectF;
import yguilib.render.video_texture : VideoTexture;
import yguilib.style : CheckmarkStyle, ComboBoxArrowStyle,
  defaultTextLabelColor;
import yguilib.widgets.checkbox_comp : CheckboxComponent;
import yguilib.widgets.drawing_comp : Background, Border, TextLabel;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.text_edit_comp : TextEditComponent;
import yguilib.widgets.video_comp : VideoFit, VideoSurface, VideoOrientation;
import yguilib.widgets.system : SystemPhase, WidgetSystem,
  WidgetSystemContext;
import yguilib.widgets.visible : VisibleWidgets;
import yguilib.widgets.internal.layout_text : lineStepFromFont;
import yguilib.widgets.internal.text_label_cache : layoutLines, TextLayoutKey;

/**
 * System responsible for rendering visible widgets.
 *
 * Off-screen widgets and their children are culled during visibility
 * collection (taking parent-relative coordinates into account).
 * Therefore, if a parent widget is off-screen, neither the parent nor any of
 * its children are drawn, and no Renderer calls are performed for them.
 *
 * Widget.rect is parent-relative; the absolute screen rect is resolved by
 * collectVisible and passed to drawWidgets via VisibleWidget.absRect.
 */
final class WidgetPainterSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override int getPriority() const nothrow @safe {
    return painterSystemPriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.render;
  }

  override void render(ref WidgetSystemContext ctx) {
    if (ctx.renderer is null || ctx.visibleWidgets.length == 0) {
      return;
    }
    setDrawWidgets(ctx.visibleWidgets, ctx.renderer);
  }

  void drawTree(VisibleWidgets widgets, Renderer r) {
    assert(widgets !is null);
    assert(r !is null);

    setDrawWidgets(widgets, r);
    r.flush();
    foreach (ref vw; widgets) {
      vw.widget.setDirty(false);
    }
  }

private:
  void setDrawWidgets(VisibleWidgets widgets, Renderer r) {
    bool activeClip = false;
    RectF activeClipRect;
    scope(exit) {
      if (activeClip) {
        r.popClipRect();
      }
    }
    foreach (ref vw; widgets) {
      if (!vw.hasClip) {
        if (activeClip) {
          r.popClipRect();
          activeClip = false;
        }
      } else if (!activeClip || vw.clipRect != activeClipRect) {
        if (activeClip) {
          r.popClipRect();
        }
        r.pushClipRect(vw.clipRect);
        activeClip = true;
        activeClipRect = vw.clipRect;
      }
      drawWidget(vw.widget, vw.absRect, r);
    }
  }

  static void drawWidget(Widget w, in RectF absRect, Renderer r) {
    if (w.components.background !is null) {
      drawBackground(w, absRect, r);
    }

    const RectF contentArea = w.getContentArea();
    const RectF absContentRect = RectF(
      absRect.x + contentArea.x,
      absRect.y + contentArea.y,
      contentArea.width,
      contentArea.height
    );

    if (w.components.videoSurface !is null) {
      drawVideoSurface(w, absContentRect, r);
    }

    drawContents(w, absContentRect, r);

    // The border outlines the outer box: drawn outside the content clip.
    if (w.components.border !is null) {
      drawBorder(w, absRect, r);
    }
  }

  /// Draws the text label, text edit, and custom drawing of `w`, clipped to
  /// `absContentRect` when `w.clipContents` is set.
  static void drawContents(Widget w, in RectF absContentRect, Renderer r) {
    if (w.clipContents) {
      r.pushClipRect(absContentRect);
    }
    scope(exit) {
      if (w.clipContents) {
        r.popClipRect();
      }
    }

    if (w.components.checkbox !is null) {
      drawCheckbox(w, absContentRect, r);
    } else if (w.components.popupMenuCheck !is null) {
      drawPopupMenuCheckLabel(w, absContentRect, r);
    } else if (w.components.comboBox !is null) {
      drawComboBox(w, absContentRect, r);
    } else if (w.components.icon !is null) {
      drawIcon(w, absContentRect, r);
    } else if (w.components.textLabel !is null) {
      drawTextLabel(w, absContentRect, r);
    }
    if (w.components.textEdit !is null) {
      drawTextEdit(w.components.textEdit, absContentRect, r);
    }
    drawCustom(w, absContentRect, r);
  }

  /**
   * Invokes the `CustomDraw` delegate with the canvas translated to the
   * content rect origin, so the delegate draws in content-local coordinates
   * via `r.getCanvas()`; `Renderer` calls stay absolute.
   */
  static void drawCustom(Widget w, in RectF absContentRect, Renderer r) {
    auto cd = w.components.customDraw;
    if (cd is null || cd.drawFunc is null) {
      return;
    }
    auto c = r.getCanvas();
    if (c is null) {
      // renderer not initialized: nothing can be drawn
      return;
    }
    c.save();
    scope(exit) c.restore();
    c.translate(PointF(absContentRect.x, absContentRect.y));
    cd.drawFunc(r, w);
  }

  /**
   * Where a frame of display size `vw` x `vh` (square pixels) lands in
   * `area`: `contain` fits it inside (letterbox or pillarbox), `cover` fills
   * `area` and overflows it (the caller clips), `stretch` is `area`. A
   * non-positive video size returns `area`.
   */
  static RectF fitRect(
    in RectF area, float vw, float vh, VideoFit fit
  ) pure nothrow @nogc @safe {
    if (vw <= 0 || vh <= 0 || fit == VideoFit.stretch) {
      return area;
    }
    const float sx = area.width / vw;
    const float sy = area.height / vh;
    const bool byWidth = fit == VideoFit.contain ? sx <= sy : sx >= sy;
    const float scale = byWidth ? sx : sy;
    const float w = vw * scale;
    const float h = vh * scale;
    return RectF(
      area.x + (area.width - w) * 0.5f, area.y + (area.height - h) * 0.5f,
      w, h
    );
  }

  /// Fills the content rect with the letterbox color and draws the
  /// stream's fitted frame, multiplied by the view's tint, clipped to
  /// it; nothing before the first upload.
  static void drawVideoSurface(
    Widget w, in RectF absContentRect, Renderer r
  ) {
    VideoSurface vs = w.components.videoSurface;
    VideoTexture tex = vs.getStream().tex;
    if (tex is null || !tex.hasFrame()) {
      return;
    }
    r.drawFillRect(absContentRect, vs.letterbox);
    const int vw = tex.getWidth();
    const int vh = tex.getHeight();
    const VideoOrientation o = vs.getStream().orientation;
    const RectF fitted = fitRect(
      absContentRect, o.displayWidthFromFrameSize(vw, vh),
      o.displayHeightFromFrameSize(vw, vh), vs.fit
    );
    r.pushClipRect(absContentRect);
    scope(exit) r.popClipRect();
    r.drawTurnedVideo(
      tex, fitted, RectF(0, 0, vw, vh), vs.tint, o.quarterTurns
    );
  }

  /// Reused path of background shadows (thread-local: main thread only).
  static Path2d shadowPath;

  /// Draws only the drop shadow of the background shape of `absRect`.
  static void drawBackgroundShadow(
    in Background comp, in RectF absRect, Renderer r
  ) {
    auto c = r.getCanvas();
    if (c is null || comp.style == Background.Style.none) {
      return;
    }
    if (shadowPath is null) {
      shadowPath = new Path2d();
    }
    shadowPath.clear();
    if (comp.style == Background.Style.round) {
      shadowPath.roundRect(absRect, comp.cornerRadius);
    } else {
      shadowPath.rect(absRect);
    }
    c.save();
    scope(exit) c.restore();
    Shadow s;
    s.offset = comp.shadow.offset;
    s.blur = comp.shadow.blur;
    s.color = comp.shadow.color;
    c.setShadow(s);
    c.fillShadowOnly(shadowPath);
  }

  static void drawBackground(Widget w, in RectF absRect, Renderer r) {
    auto comp = w.components.background;
    if (comp.shadow.isVisible()) {
      drawBackgroundShadow(comp, absRect, r);
    }
    final switch(comp.style) {
      case Background.Style.rect:
        r.drawFillRect(absRect, comp.color);
        break;
      case Background.Style.round:
        r.drawFillRoundRect(absRect, comp.cornerRadius, comp.color);
        break;
      case Background.Style.none:{}
    }
  }

  static void drawBorder(Widget w, in RectF absRect, Renderer r) {
    auto comp = w.components.border;
    final switch(comp.style) {
      case Border.Style.rect:
        r.drawRectWithWidth(absRect, comp.width, comp.color);
        break;
      case Border.Style.dashed:
        r.drawRectDashed(
          absRect, comp.width, DashPattern(comp.dashLen, comp.gap),
          comp.color
        );
        break;
      case Border.Style.round:
        r.drawRoundRect(absRect, comp.cornerRadius, comp.width, comp.color);
        break;
      case Border.Style.roundDashed:
        r.drawRoundRectDashed(
          absRect, comp.cornerRadius, comp.width,
          DashPattern(comp.dashLen, comp.gap), comp.color
        );
        break;
      case Border.Style.none:{}
    }
  }

  static void drawTextLabel(Widget w, in RectF absContentRect, Renderer r) {
    auto comp = w.components.textLabel;
    if (comp is null || comp.caption.length == 0 || r is null) {
      return;
    }
    if (absContentRect.width <= 0.0f || absContentRect.height <= 0.0f) {
      return;
    }
    Font font = r.font(comp.fontSize, comp.font);
    if (font is null) {
      return;
    }

    TextLayoutKey key;
    key.withSize(absContentRect.width, absContentRect.height)
      .withCaption(comp.caption)
      .withFont(font)
      .withMultiline(comp.multiline)
      .withEllipsis(comp.overflowEllipsis)
      .withAlignment(comp.alignment);

    auto lines = layoutLines(comp.layoutCache, r, font, key);

    const float lineStep = lineStepFromFont(r, font);

    foreach (size_t i, const ref line; lines) {
      if (line.text.length == 0) {
        continue;
      }
      const float lineX = absContentRect.x + line.xOffset;
      const float lineY = absContentRect.y + cast(float)i * lineStep;
      r.drawTextWithFont(line.text, PointF(lineX, lineY), comp.color, font);
    }
  }

  /// Draws the checkbox box, checkmark (when checked), and shifted caption.
  static void drawCheckbox(Widget w, in RectF absContentRect, Renderer r) {
    auto comp = w.components.checkbox;
    if (comp is null || r is null) {
      return;
    }
    const auto st = comp.style;
    const float boxSize = st.boxSize;
    const float boxX = floor(absContentRect.x);
    const float boxY = floor(
      absContentRect.y + (absContentRect.height - boxSize) * 0.5f
    );
    const RectF boxRect = RectF(boxX, boxY, boxSize, boxSize);

    const bool enabled = w.inputEnabled;
    const ColorF fillCol = !enabled
      ? st.disabledBoxBg
      : (comp.isPressed
        ? st.pressedBoxBg
        : (comp.checked ? st.checkedBoxBg : st.boxBg));
    const ColorF borderCol = !enabled
      ? st.disabledBoxBorder
      : (comp.checked ? st.checkedBoxBorder : st.boxBorder);
    const ColorF checkCol = enabled ? st.checkColor : st.disabledCheckColor;

    if (st.boxRadius > 0.0f) {
      r.drawFillRoundRect(boxRect, st.boxRadius, fillCol);
      if (st.borderWidth > 0.0f) {
        r.drawRoundRect(boxRect, st.boxRadius, st.borderWidth, borderCol);
      }
    } else {
      r.drawFillRect(boxRect, fillCol);
      if (st.borderWidth > 0.0f) {
        r.drawRectWithWidth(boxRect, st.borderWidth, borderCol);
      }
    }

    if (comp.checked) {
      drawCheckmark(r, boxRect, checkCol);
    }

    if (w.components.textLabel !is null) {
      const float shift = boxSize + st.boxGap;
      const float remW = absContentRect.width - shift;
      if (remW > 0.0f) {
        float labelY = absContentRect.y;
        float labelH = absContentRect.height;
        Font font = r.font(
          w.components.textLabel.fontSize, w.components.textLabel.font
        );
        if (font !is null) {
          const float lineH = lineStepFromFont(r, font);
          if (lineH < absContentRect.height) {
            labelY = floor(
              absContentRect.y + (absContentRect.height - lineH) * 0.5f
            );
            labelH = lineH;
          }
        }
        const RectF labelRect = RectF(
          absContentRect.x + shift, labelY, remW, labelH
        );
        drawTextLabel(w, labelRect, r);
      }
    }
  }

  /// Draws the combobox caption and, right of it, the drop-down chevron in
  /// the caption colour.
  static void drawComboBox(Widget w, in RectF absContentRect, Renderer r) {
    auto label = w.components.textLabel;
    if (label is null || r is null) {
      return;
    }
    const arrow = w.components.comboBox.arrow;
    RectF labelRect = absContentRect;
    labelRect.width -= arrow.gap + arrow.width;
    drawTextLabel(w, labelRect, r);
    drawComboBoxArrow(r, absContentRect, arrow, label.color);
  }

  /// Strokes a downward chevron at the right edge of `area`, centered
  /// vertically; the stroke stays inside `area`.
  static void drawComboBoxArrow(
    Renderer r,
    in RectF area,
    in ComboBoxArrowStyle arrow,
    ColorF color
  ) {
    auto c = r.getCanvas();
    if (c is null || area.width <= 0.0f || area.height <= 0.0f) {
      return;
    }
    const float half = arrow.strokeWidth * 0.5f;
    const float right = area.x + area.width - half;
    const float left = right - (arrow.width - arrow.strokeWidth);
    const float top = area.y + (area.height - arrow.height) * 0.5f + half;
    const float bottom = top + arrow.height - arrow.strokeWidth;
    scope Path2d path = new Path2d();
    path.moveTo(PointF(left, top));
    path.lineTo(PointF((left + right) * 0.5f, bottom));
    path.lineTo(PointF(right, top));
    c.save();
    scope(exit) c.restore();
    c.setStrokeStyle(StrokeStyle.solid(color));
    c.setLineWidth(arrow.strokeWidth);
    c.setLineCap(LineCap.round);
    c.setLineJoin(LineJoin.round);
    c.stroke(path);
  }

  /// Draws the icon of `w` centered in `area`, in the caption colour.
  static void drawIcon(Widget w, in RectF area, Renderer r) {
    import std.algorithm.comparison : min;

    auto icon = w.components.icon;
    auto c = r is null ? null : r.getCanvas();
    if (c is null || area.width <= 0.0f || area.height <= 0.0f) {
      return;
    }
    const float side = min(icon.style.size, area.width, area.height);
    const float factor = side / icon.getIcon().viewBox;
    const ColorF color = w.components.textLabel !is null
      ? w.components.textLabel.color : defaultTextLabelColor;
    c.save();
    scope(exit) c.restore();
    // Whole logic units keep the straight edges of the glyphs sharp.
    c.translate(PointF(
      floor(area.x + (area.width - side) * 0.5f),
      floor(area.y + (area.height - side) * 0.5f)
    ));
    c.scale(PointF(factor, factor));
    if (icon.getFillPath() !is null) {
      c.setFillStyle(FillStyle.solid(color));
      c.fill(icon.getFillPath());
    }
    c.setStrokeStyle(StrokeStyle.solid(color));
    c.setLineWidth(icon.style.strokeWidth / factor);
    c.setLineCap(LineCap.round);
    c.setLineJoin(LineJoin.round);
    if (icon.getFillPath() !is null) {
      // A stroked outline rounds the corners of the filled shapes.
      c.stroke(icon.getFillPath());
    }
    if (icon.getStrokePath() !is null) {
      c.stroke(icon.getStrokePath());
    }
  }

  /// Draws a popup menu row label with an optional leading checkmark column.
  static void drawPopupMenuCheckLabel(
    Widget w,
    in RectF absContentRect,
    Renderer r
  ) {
    auto mc = w.components.popupMenuCheck;
    if (mc is null || !mc.showColumn) {
      drawTextLabel(w, absContentRect, r);
      return;
    }
    if (mc.checked && r !is null) {
      const float sz = mc.columnWidth;
      const float cx = floor(absContentRect.x);
      const float cy = floor(
        absContentRect.y + (absContentRect.height - sz) * 0.5f
      );
      drawCheckmark(r, RectF(cx, cy, sz, sz), mc.color);
    }
    if (w.components.textLabel !is null) {
      const float shift = mc.columnWidth + mc.gap;
      const float remW = absContentRect.width - shift;
      if (remW > 0.0f) {
        const RectF labelRect = RectF(
          absContentRect.x + shift,
          absContentRect.y,
          remW,
          absContentRect.height
        );
        drawTextLabel(w, labelRect, r);
      }
    }
  }

  /// Draws a crisp vector checkmark inside `boxRect` using `Canvas`.
  static void drawCheckmark(Renderer r, in RectF boxRect, ColorF color) {
    auto c = r.getCanvas();
    if (c is null || boxRect.width <= 0.0f || boxRect.height <= 0.0f) {
      return;
    }
    enum mark = CheckmarkStyle.init;
    PointF inBox(in PointF p) {
      return PointF(
        boxRect.x + boxRect.width * p.x,
        boxRect.y + boxRect.height * p.y
      );
    }
    scope Path2d path = new Path2d();
    path.moveTo(inBox(mark.start));
    path.lineTo(inBox(mark.corner));
    path.lineTo(inBox(mark.end));
    c.save();
    scope(exit) c.restore();
    c.setStrokeStyle(StrokeStyle.solid(color));
    c.setLineWidth(boxRect.width * mark.strokeWidth);
    c.setLineCap(LineCap.round);
    c.setLineJoin(LineJoin.round);
    c.stroke(path);
  }

  /// Draws selection, text, IME preedit, and caret of `comp` inside
  /// `absContentRect` (clipped by `drawContents`).
  static void drawTextEdit(
    TextEditComponent comp,
    in RectF absContentRect,
    Renderer r
  ) {
    if (absContentRect.width <= 0.0f || absContentRect.height <= 0.0f) {
      return;
    }
    Font font = r.font(comp.style.fontSize, comp.style.font);
    if (font is null) {
      return;
    }
    comp.layoutCaret(r, absContentRect.width);
    const float textH = r.logicFromPixelsFloat(font.getHeight());
    const float y = floor(
      absContentRect.y + (absContentRect.height - textH) * 0.5f
    );
    const float x0 = absContentRect.x - comp.scrollX;
    const st = &comp.draft;

    if (comp.hasFocus && st.hasSelection()) {
      const sel = st.getSelection();
      const float sx = comp.offsets.xFromIndex(sel.start);
      const float ex = comp.offsets.xFromIndex(sel.end);
      r.drawFillRect(RectF(x0 + sx, y, ex - sx, textH), comp.style.selectionBg);
    }

    const ColorF tc = comp.style.text;
    if (comp.preedit.length == 0) {
      r.drawTextWithFont(st.text, PointF(x0, y), tc, font);
    } else {
      const float cx = comp.offsets.xFromIndex(st.cursor);
      const float pw = comp.textWidth(r, comp.preedit);
      r.drawTextWithFont(st.text[0 .. st.cursor], PointF(x0, y), tc, font);
      r.drawTextWithFont(comp.preedit, PointF(x0 + cx, y), tc, font);
      r.drawTextWithFont(
        st.text[st.cursor .. $], PointF(x0 + cx + pw, y), tc, font
      );
      const float lineH = comp.style.preeditUnderlineWidth;
      r.drawFillRect(
        RectF(x0 + cx, y + textH - lineH, pw, lineH),
        comp.style.preeditUnderline
      );
    }

    if (comp.editing && comp.caretOn) {
      const float caretX = floor(absContentRect.x + comp.caretViewX(r));
      r.drawFillRect(
        RectF(caretX, y, comp.style.caretWidth, textH),
        comp.style.caret
      );
    }
  }
}

unittest {
  import yguilib.clibs.sdl3;
  import yguilib.render.font : defaultFontPtSize;
  import yguilib.render.render_types : ColorF;
  import yguilib.widgets.drawing_comp : Background, Border,
    CustomDraw, TextLabel;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.layout_comp : Insets, Size;
  import yguilib.window : Window;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_widget_painter");
  win.create();
  scope(exit) win.destroy();

  auto renderer = new Renderer(320, 240, 1.0f);
  scope(exit) renderer.destroy();

  auto w = new Widget(1);
  w.rect = RectF(10, 20, 100, 80);
  w.components.background = Background.rect(ColorF(0.2f, 0.2f, 0.2f, 1.0f));
  w.components.border = Border.rect(ColorF(1.0f, 0.0f, 0.0f, 1.0f), 2.0f);
  w.components.border.width = 2.0f;
  w.components.size = new Size();
  w.components.size.padding = Insets(5, 5, 5, 5);
  w.components.textLabel = new TextLabel(
    "Hello",
    ColorF(1.0f, 1.0f, 1.0f, 1.0f)
  );
  w.clipContents = true;

  auto collector = new VisibleWidgetsCollector;
  auto widgets = collector.collectVisibleWithViewport(w, 320.0f, 240.0f, false);

  auto painter = new WidgetPainterSystem;
  assert(painter.getPriority() == WidgetSystem.painterSystemPriority);
  assert(painter.getPhases() == SystemPhase.render);
  painter.drawTree(widgets, renderer);

  assert(!w.getDirty());

  // Test TextLabel with custom fontSize (default font is never mutated)
  w.components.textLabel.fontSize = 24.0f;
  w.setDirty(true);
  widgets = collector.collectVisibleWithViewport(w, 320.0f, 240.0f, false);
  painter.drawTree(widgets, renderer);
  assert(renderer.getDefaultFont().getSize() == defaultFontPtSize);
  assert(renderer.font(24.0f, null).getSize() == 24.0f);

  // Test fallback when fontSize is 0.0f
  w.components.textLabel.fontSize = 0.0f;
  w.setDirty(true);
  widgets = collector.collectVisibleWithViewport(w, 320.0f, 240.0f, false);
  painter.drawTree(widgets, renderer);
  assert(renderer.getDefaultFont().getSize() == defaultFontPtSize);

  // Test fallback when fontSize is negative
  w.components.textLabel.fontSize = -5.0f;
  w.setDirty(true);
  widgets = collector.collectVisibleWithViewport(w, 320.0f, 240.0f, false);
  painter.drawTree(widgets, renderer);
  assert(renderer.getDefaultFont().getSize() == defaultFontPtSize);

  // Test fallback when fontSize is infinity
  w.components.textLabel.fontSize = float.infinity;
  w.setDirty(true);
  widgets = collector.collectVisibleWithViewport(w, 320.0f, 240.0f, false);
  painter.drawTree(widgets, renderer);
  assert(renderer.getDefaultFont().getSize() == defaultFontPtSize);

  // Test fallback when fontSize is NaN
  w.components.textLabel.fontSize = float.nan;
  w.setDirty(true);
  widgets = collector.collectVisibleWithViewport(w, 320.0f, 240.0f, false);
  painter.drawTree(widgets, renderer);
  assert(renderer.getDefaultFont().getSize() == defaultFontPtSize);

  // Test multiple widgets with different font sizes
  auto root = new Widget(2);
  root.rect = RectF(0, 0, 320, 240);
  auto child1 = new Widget(3);
  child1.rect = RectF(0, 0, 100, 30);
  root.addChild(child1);
  child1.components.textLabel = new TextLabel("Title", ColorF(1, 1, 1, 1));
  child1.components.textLabel.fontSize = 18.0f;

  auto child2 = new Widget(4);
  child2.rect = RectF(0, 35, 100, 30);
  root.addChild(child2);
  child2.components.textLabel = new TextLabel("Subtitle", ColorF(1, 1, 1, 1));
  child2.components.textLabel.fontSize = 14.0f;

  auto rootWidgets = collector.collectVisibleWithViewport(
    root, 320.0f, 240.0f, false
  );
  painter.drawTree(rootWidgets, renderer);
  assert(!child1.getDirty());
  assert(!child2.getDirty());

  // Test TextLabel with multiline and alignment rendering
  auto multiW = new Widget(5);
  multiW.rect = RectF(0, 0, 150, 80);
  auto multiTl = new TextLabel("Hello\nWorld\nMultiline", ColorF(1, 1, 1, 1));
  multiTl.multiline = true;
  multiTl.alignment = TextLabel.Alignment.center;
  multiW.components.textLabel = multiTl;
  auto multiWidgets = collector.collectVisibleWithViewport(
    multiW, 320.0f, 240.0f, false
  );
  painter.drawTree(multiWidgets, renderer);
  assert(!multiW.getDirty());

  // Test TextLabel with right alignment and overflowEllipsis
  auto rightW = new Widget(6);
  rightW.rect = RectF(0, 0, 50, 30);
  auto rightTl = new TextLabel(
    "Long text that truncates with ellipsis",
    ColorF(1, 1, 1, 1)
  );
  rightTl.alignment = TextLabel.Alignment.right;
  rightTl.overflowEllipsis = true;
  rightW.components.textLabel = rightTl;
  auto rightWidgets = collector.collectVisibleWithViewport(
    rightW, 320.0f, 240.0f, false
  );
  painter.drawTree(rightWidgets, renderer);
  assert(!rightW.getDirty());

  // CustomDraw: called once per draw with the canvas translated to the
  // absolute content rect origin; canvas state is restored afterwards
  auto cdRoot = new Widget(7);
  cdRoot.rect = RectF(0, 0, 320, 240);
  auto cdW = new Widget(8);
  cdW.rect = RectF(30, 40, 100, 60);
  cdW.components.size = new Size();
  cdW.components.size.padding = Insets(4, 6, 4, 6);
  cdRoot.addChild(cdW);
  size_t calls = 0;
  float seenE = -1;
  float seenF = -1;
  auto cd = new CustomDraw();
  cd.drawFunc = (Renderer rr, in Widget ww) {
    ++calls;
    assert(ww is cdW);
    const xf = rr.getCanvas().getTransform();
    seenE = xf.e;
    seenF = xf.f;
  };
  cdW.components.customDraw = cd;
  auto cdWidgets = collector.collectVisibleWithViewport(
    cdRoot, 320.0f, 240.0f, false
  );
  painter.drawTree(cdWidgets, renderer);
  assert(calls == 1);
  const RectF ca = cdW.getContentArea();
  assert(seenE == 30 + ca.x);
  assert(seenF == 40 + ca.y);
  assert(renderer.getCanvas().getTransform().isIdentity());

  // a null drawFunc is skipped
  cd.drawFunc = null;
  painter.drawTree(cdWidgets, renderer);
  assert(calls == 1);

  // Consecutive clipped text-only sibling widgets share 1 flush.
  auto clipParent = new Widget(9);
  clipParent.rect = RectF(10, 10, 200, 150);
  clipParent.clipChildren = true;
  foreach (i; 0 .. 3) {
    auto lbl = new Widget(10 + i);
    lbl.rect = RectF(4, 4 + i * 24, 180, 20);
    lbl.clipContents = false;
    lbl.components.textLabel = new TextLabel(
      "Sibling", ColorF(1, 1, 1, 1)
    );
    clipParent.addChild(lbl);
  }
  auto clippedWidgets = collector.collectVisibleWithViewport(
    clipParent, 320.0f, 240.0f, false
  );
  renderer.resetTextBatchStats();
  painter.drawTree(clippedWidgets, renderer);
  assert(renderer.getTextBatchStats().flushes == 1);
  assert(renderer.getTextBatchStats().flushedQuads > 0);

  // Rounded background and border styles (round, dashed, roundDashed)
  auto styledW = new Widget(20);
  styledW.rect = RectF(0, 0, 80, 40);
  styledW.components.background = Background.round(ColorF(0.2f, 0.3f, 0.4f, 1),
    6.0f);
  styledW.components.border = Border.roundDashed(ColorF(1, 1, 1, 1), 6.0f,
    2.0f);
  painter.drawTree(
    collector.collectVisibleWithViewport(styledW, 320.0f, 240.0f, false),
    renderer
  );
  styledW.components.border = Border.dashed(ColorF(1, 1, 1, 1), 1.5f, 4.0f,
    2.0f);
  painter.drawTree(
    collector.collectVisibleWithViewport(styledW, 320.0f, 240.0f, false),
    renderer
  );

  // Zero-sized absContentRect skips drawTextLabel safely
  auto zeroContentW = new Widget(21);
  zeroContentW.rect = RectF(0, 0, 0, 0);
  zeroContentW.components.textLabel = new TextLabel("Hidden", ColorF(1, 1, 1,
    1));
  painter.drawTree(
    collector.collectVisibleWithViewport(zeroContentW, 320.0f, 240.0f, false),
    renderer
  );

  // Exception in CustomDraw restores Canvas state and Renderer clip stack
  auto throwW = new Widget(22);
  throwW.rect = RectF(10, 10, 50, 50);
  throwW.clipContents = true;
  auto throwCd = new CustomDraw();
  throwCd.drawFunc = (Renderer rr, in Widget ww) {
    throw new Exception("custom draw failure");
  };
  throwW.components.customDraw = throwCd;
  bool caught = false;
  try {
    painter.drawTree(
      collector.collectVisibleWithViewport(throwW, 320.0f, 240.0f, false),
      renderer
    );
  } catch (Exception) {
    caught = true;
  }
  assert(caught);
  assert(renderer.getCanvas().getTransform().isIdentity());
}

// A padded widget with clipContents draws its border over the full outer
// rect, while custom drawing stays clipped to the content rect.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, near;
  import yguilib.render.render_types : ColorF;
  import yguilib.widgets.drawing_comp : CustomDraw;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.layout_comp : Insets, Size;

  auto gw = GlTestWindow("test_widget_painter_border_clip");
  scope(exit) gw.destroy();
  scope(exit) gw.endTargets();
  Renderer r = gw.getRenderer();

  auto w = new Widget(1);
  w.rect = RectF(10, 20, 100, 80);
  w.components.background = Background.rect(ColorF(0, 0, 1, 1));
  w.components.border = Border.rect(ColorF(1, 0, 0, 1), 2.0f);
  w.components.size = new Size();
  w.components.size.padding = Insets(5, 5, 5, 5);
  w.clipContents = true;
  auto cd = new CustomDraw();
  cd.drawFunc = (Renderer rr, in Widget) {
    // Covers the whole widget; the content clip must cut it.
    rr.drawFillRect(RectF(0, 0, 320, 240), ColorF(0, 1, 0, 1));
  };
  w.components.customDraw = cd;

  r.clearFrame(ColorF(0, 0, 0, 1));
  auto collector = new VisibleWidgetsCollector;
  auto widgets = collector.collectVisibleWithViewport(w, 320, 240, false);
  auto painter = new WidgetPainterSystem;
  painter.drawTree(widgets, r);
  r.flush();

  // Border on all four sides, outside the content rect.
  assert(near(60, 20, 255, 0, 0, 8));
  assert(near(60, 99, 255, 0, 0, 8));
  assert(near(10, 60, 255, 0, 0, 8));
  assert(near(109, 60, 255, 0, 0, 8));
  // Padding keeps the background; content gets the custom fill.
  assert(near(13, 60, 0, 0, 255, 8));
  assert(near(60, 60, 0, 255, 0, 8));
  // Nothing outside the widget.
  assert(near(5, 60, 0, 0, 0, 8));
}

// fitRect: contain letterboxes and pillarboxes, cover fills and overflows,
// stretch and a zero video size return the area.
unittest {
  import std.math : isClose;

  alias fit = WidgetPainterSystem.fitRect;
  const RectF area = RectF(10, 20, 200, 100);
  // 4:3 into 2:1 contain: pillarbox, height-limited.
  const RectF p = fit(area, 400, 300, VideoFit.contain);
  assert(isClose(p.x, 10 + (200 - 400.0f / 3) / 2) && p.y == 20);
  assert(isClose(p.width, 400.0f / 3) && p.height == 100);
  // 4:1 into 2:1 contain: letterbox, width-limited.
  assert(fit(area, 400, 100, VideoFit.contain) == RectF(10, 45, 200, 50));
  // Same aspect: exact fit.
  assert(fit(area, 20, 10, VideoFit.contain) == area);
  // 4:3 cover: fills the width, overflows vertically.
  const RectF c = fit(area, 400, 300, VideoFit.cover);
  assert(c == RectF(10, -5, 200, 150));
  // 4:1 cover: fills the height, overflows horizontally.
  assert(fit(area, 400, 100, VideoFit.cover) == RectF(-90, 20, 400, 100));
  assert(fit(area, 400, 300, VideoFit.stretch) == area);
  assert(fit(area, 0, 300, VideoFit.contain) == area);
  assert(fit(area, 400, 0, VideoFit.cover) == area);
}

// WidgetPainterSystem draws TextEditComponent selection, preedit and caret
// directly without CustomDraw.
unittest {
  import yguilib.model : ModelTracker;
  import yguilib.render.internal.gl_test_util : GlTestWindow, near;
  import yguilib.style : TextEditStyle;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.layout_comp : Insets, Size;
  import yguilib.widgets.text_edit_comp : TextEditModel;

  auto gw = GlTestWindow("test_widget_painter_text_edit");
  scope(exit) gw.destroy();
  scope(exit) gw.endTargets();
  Renderer r = gw.getRenderer();

  auto model = new TextEditModel();
  model.text = "Hi";
  model.cursor = 2;
  model.selStart = 0;
  model.selEnd = 2;
  auto comp = new TextEditComponent(ModelTracker!TextEditModel(model));
  TextEditStyle st;
  st.selectionBg = ColorF(0, 0, 1, 1);
  st.caret = ColorF(0, 1, 0, 1);
  st.caretWidth = 2.0f;
  comp.style = st;
  comp.tracker.update();
  comp.resetDraftFromModel();
  comp.hasFocus = true;
  comp.editing = true;
  comp.caretOn = true;

  auto w = new Widget(1);
  w.rect = RectF(10, 10, 200, 30);
  w.components.size = new Size();
  w.components.size.padding = Insets(4, 6, 4, 6);
  w.clipContents = true;
  w.components.textEdit = comp;
  assert(w.components.customDraw is null);

  r.clearFrame(ColorF(0, 0, 0, 1));
  auto collector = new VisibleWidgetsCollector;
  auto widgets = collector.collectVisibleWithViewport(w, 320, 240, false);
  auto painter = new WidgetPainterSystem;
  painter.drawTree(widgets, r);
  r.flush();

  const RectF ca = w.getContentArea();
  const float hiW = r.measureTextWithFontName("Hi", st.fontSize, null).x;
  const int cx = cast(int)(10 + ca.x + hiW) + 1;
  const int cy = cast(int)(10 + ca.y + ca.height * 0.5f);
  // Caret is drawn in green right after "Hi".
  assert(near(cx, cy, 0, 255, 0, 8));
}

// The combobox chevron is stroked in the caption colour at the right edge of
// the content rect, pointing down.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, near;
  import yguilib.render.render_types : ColorF;
  import yguilib.widgets.combobox_comp : ComboBoxComponent;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;

  auto gw = GlTestWindow("test_widget_painter_combo_arrow");
  scope(exit) gw.destroy();
  scope(exit) gw.endTargets();
  Renderer r = gw.getRenderer();

  auto w = new Widget(1);
  w.rect = RectF(10, 20, 100, 40);
  w.components.textLabel = new TextLabel("", ColorF(0, 1, 0, 1));
  w.components.comboBox = new ComboBoxComponent();
  w.components.comboBox.arrow = ComboBoxArrowStyle(20, 12, 4, 8);

  r.clearFrame(ColorF(0, 0, 0, 1));
  auto collector = new VisibleWidgetsCollector;
  auto widgets = collector.collectVisibleWithViewport(w, 320, 240, false);
  auto painter = new WidgetPainterSystem;
  painter.drawTree(widgets, r);
  r.flush();

  // Chevron spans x 90..110, y 34..46.
  assert(near(100, 43, 0, 255, 0, 8)); // tip
  assert(near(92, 36, 0, 255, 0, 8));  // left end
  assert(near(108, 36, 0, 255, 0, 8)); // right end
  assert(near(100, 36, 0, 0, 0, 8));   // open top
  assert(near(92, 44, 0, 0, 0, 8));    // below the left arm
}

// An icon replaces the caption and is filled and stroked in its colour,
// centered in the content rect.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, near;
  import yguilib.render.render_types : ColorF;
  import yguilib.style : IconStyle;
  import yguilib.widgets.icon_comp : IconComponent, VectorIcon;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;

  auto gw = GlTestWindow("test_widget_painter_icon");
  scope(exit) gw.destroy();
  scope(exit) gw.endTargets();
  Renderer r = gw.getRenderer();

  auto w = new Widget(1);
  w.rect = RectF(10, 20, 100, 40);
  w.components.textLabel = new TextLabel("", ColorF(0, 1, 0, 1));
  w.components.icon = new IconComponent();
  w.components.icon.style = IconStyle(24, 4);
  w.components.icon.setIcon(
    VectorIcon("M2 2H10V22H2Z", "M18 2V22")
  );

  r.clearFrame(ColorF(0, 0, 0, 1));
  auto collector = new VisibleWidgetsCollector;
  auto widgets = collector.collectVisibleWithViewport(w, 320, 240, false);
  auto painter = new WidgetPainterSystem;
  painter.drawTree(widgets, r);
  r.flush();

  // The 24x24 icon box starts at (48, 28).
  assert(near(54, 40, 0, 255, 0, 8)); // filled bar
  assert(near(66, 40, 0, 255, 0, 8)); // stroked line
  assert(near(62, 40, 0, 0, 0, 8));   // gap between them
  assert(near(40, 40, 0, 0, 0, 8));   // outside the box
}
