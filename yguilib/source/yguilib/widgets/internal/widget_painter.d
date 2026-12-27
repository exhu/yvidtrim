module yguilib.widgets.internal.widget_painter;

package(yguilib):

import std.math : floor, round;
import yguilib.render.renderer : Renderer;
import yguilib.render.path2d : Path2d;
import yguilib.render.canvas_types : FillStyle, LineCap, LineJoin, Shadow,
  StrokeStyle;
import yguilib.render.font : Font;
import yguilib.render.render_types : ColorF, DashPattern, PointF, RectF,
  ReliefFill, ReliefShape;
import yguilib.render.video_texture : VideoTexture;
import yguilib.style : AccessKeyStyle, defaultTextLabelColor,
  reliefShadesFromKind;
import yguilib.theme : ControlLook, ThemePalette;
import yguilib.widgets.drawing_comp : Background, Border, OpenSide, TextLabel;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.text_edit_comp : TextEditComponent;
import yguilib.widgets.video_comp : videoRectFromArea, VideoFit,
  VideoSurface, VideoOrientation;
import yguilib.widgets.system : lookFromHost, paletteFromHost, SystemPhase,
  WidgetSystem, WidgetSystemContext;
import yguilib.widgets.visible : VisibleWidgets;
import yguilib.widgets.internal.layout_text : accessKeyPlaceFromLines,
  AccessKeyPlace, FormattedTextLine, lineStepFromFont;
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
    fLook = ctx.getLook();
    setDrawWidgets(ctx.visibleWidgets, ctx.renderer, ctx.getPalette());
  }

  void drawTree(VisibleWidgets widgets, Renderer r) {
    assert(widgets !is null);
    assert(r !is null);

    fLook = lookFromHost(host);
    setDrawWidgets(widgets, r, paletteFromHost(host));
    r.flush();
    foreach (ref vw; widgets) {
      vw.widget.setDirty(false);
    }
  }

private:
  enum float selectedBreakWidth = 4.0f;
  /// How far the shading of an edge reaches into a face, at most.
  enum float reliefEdgeExtent = 8.0f;

  /// Look of the controls in the current pass.
  ControlLook fLook;

  void setDrawWidgets(
    VisibleWidgets widgets, Renderer r, const ref ThemePalette palette
  ) {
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
      drawWidget(vw.widget, vw.absRect, r, palette);
      if (vw.widget.components.textView !is null) {
        drawTextView(
          vw.widget, vw.absRect, vw.hasClip ? vw.clipRect : vw.absRect,
          r, palette
        );
      }
    }
  }

  /**
   * Draws the selection and the rows of the text view of `w` that show in
   * `shown`; long texts cost only their visible part.
   */
  static void drawTextView(
    Widget w, in RectF absRect, in RectF shown, Renderer r,
    const ref ThemePalette palette
  ) {
    auto view = w.components.textView;
    const RectF area = w.getContentArea();
    const float x = absRect.x + area.x + w.contentOffset.x;
    const float y = absRect.y + area.y + w.contentOffset.y;
    const rows = view.rowsFromWidth(r, area.width);
    const float step = view.rowStep(r);
    Font font = view.resolveFont(r);
    if (font is null || rows.length == 0 || !(step > 0.0f)) {
      return;
    }
    const float above = shown.y - y;
    size_t i = above > 0.0f ? cast(size_t)(above / step) : 0;
    // Unwrapped rows may be wider than the view.
    const bool clipRows = !view.wrap;
    if (clipRows) {
      r.pushClipRect(RectF(x, y, area.width, area.height));
    }
    scope(exit) {
      if (clipRows) {
        r.popClipRect();
      }
    }
    const ColorF color = view.color.resolve(palette);
    const ColorF selectionColor = view.selectionBg.resolve(palette);
    const size_t a = view.getAnchor();
    const size_t c = view.getCursor();
    const size_t from = a < c ? a : c;
    const size_t to = a < c ? c : a;
    const string text = view.getText();
    for (; i < rows.length && y + i * step < shown.y + shown.height; i++) {
      const row = rows[i];
      const float rowX = x + view.rowOffset(r, row, area.width);
      const float rowY = y + i * step;
      if (from < to && from <= row.end && to > row.start) {
        const float left = view.xFromIndex(r, row, from);
        // A selected line break shows as a short stub.
        const float right = view.xFromIndex(r, row, to) +
          (to > row.end ? selectedBreakWidth : 0.0f);
        if (right > left) {
          r.drawFillRect(
            RectF(rowX + left, rowY, right - left, step), selectionColor
          );
        }
      }
      if (row.end > row.start) {
        r.drawTextWithFont(
          text[row.start .. row.end], PointF(rowX, rowY), color, font
        );
      }
    }
  }

  void drawWidget(
    Widget w, in RectF absRect, Renderer r, const ref ThemePalette palette
  ) {
    if (w.components.background !is null) {
      drawBackground(w, absRect, r, palette);
    }

    const RectF contentArea = w.getContentArea();
    const RectF absContentRect = RectF(
      absRect.x + contentArea.x + w.contentOffset.x,
      absRect.y + contentArea.y + w.contentOffset.y,
      contentArea.width,
      contentArea.height
    );

    if (w.components.videoSurface !is null) {
      drawVideoSurface(w, absContentRect, r, palette);
    }

    drawContents(w, absContentRect, r, palette);

    // The border outlines the outer box: drawn outside the content clip.
    if (w.components.border !is null) {
      drawBorder(w, absRect, r, palette);
    }
  }

  /// Draws the text label, text edit, and custom drawing of `w`, clipped to
  /// `absContentRect` when `w.clipContents` is set.
  static void drawContents(
    Widget w, in RectF absContentRect, Renderer r,
    const ref ThemePalette palette
  ) {
    if (w.clipContents) {
      r.pushClipRect(absContentRect);
    }
    scope(exit) {
      if (w.clipContents) {
        r.popClipRect();
      }
    }

    if (w.components.icon !is null) {
      drawIcon(w, absContentRect, r, palette);
    } else if (w.components.textLabel !is null) {
      drawTextLabel(w, absContentRect, r, palette);
    }
    if (w.components.textEdit !is null) {
      drawTextEdit(w.components.textEdit, absContentRect, r, palette);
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

  /// Fills the content rect with the letterbox color and draws the
  /// stream's fitted frame, multiplied by the view's tint, clipped to
  /// it; nothing before the first upload.
  static void drawVideoSurface(
    Widget w, in RectF absContentRect, Renderer r,
    const ref ThemePalette palette
  ) {
    VideoSurface vs = w.components.videoSurface;
    VideoTexture tex = vs.getStream().tex;
    if (tex is null || !tex.hasFrame()) {
      return;
    }
    r.drawFillRect(absContentRect, vs.letterbox.resolve(palette));
    const int vw = tex.getWidth();
    const int vh = tex.getHeight();
    const VideoOrientation o = vs.getStream().orientation;
    RectF fitted = videoRectFromArea(
      absContentRect, vs.transform.displaySizeFromFrameSize(o, vw, vh),
      vs.getPlacement()
    );
    if (vs.fit == VideoFit.zoom) {
      // Whole physical pixels keep a 1:1 video sharp.
      const float px = r.getTotalScaling();
      fitted.x = round(fitted.x * px) / px;
      fitted.y = round(fitted.y * px) / px;
    }
    r.pushClipRect(absContentRect);
    scope(exit) r.popClipRect();
    r.drawTurnedVideo(
      tex, fitted, vs.transform.sourceRectFromFrameSize(o, vw, vh),
      vs.tint.resolve(palette),
      vs.transform.quarterTurnsFromOrientation(o)
    );
  }

  /// Reused path of background shadows (thread-local: main thread only).
  static Path2d shadowPath;

  /// Draws only the drop shadow of the background shape of `absRect`.
  static void drawBackgroundShadow(
    in Background comp, in RectF absRect, Renderer r,
    const ref ThemePalette palette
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
    s.color = comp.shadow.color.resolve(palette);
    c.setShadow(s);
    c.fillShadowOnly(shadowPath);
  }

  /// `rect` extended by `extent` past its open side `side`.
  static RectF extendedRectFromSide(
    in RectF rect, OpenSide side, float extent
  ) {
    final switch (side) {
    case OpenSide.none:
      return rect;
    case OpenSide.top:
      return RectF(
        rect.x, rect.y - extent, rect.width, rect.height + extent
      );
    case OpenSide.right:
      return RectF(rect.x, rect.y, rect.width + extent, rect.height);
    case OpenSide.bottom:
      return RectF(rect.x, rect.y, rect.width, rect.height + extent);
    case OpenSide.left:
      return RectF(
        rect.x - extent, rect.y, rect.width + extent, rect.height
      );
    }
  }

  /**
   * Clip rect cutting a shape extended past `side` back to `rect`. The open
   * edge is rounded to whole pixels at `scale`, like the edge of a filled
   * rect: the scissor alone would snap it outward over the neighbour.
   */
  static RectF openClipFromSide(in RectF rect, OpenSide side, float scale) {
    // Keeps the outward snapping of the scissor on the rounded pixel.
    enum float margin = 0.01f;
    const float right = rect.x + rect.width;
    const float bottom = rect.y + rect.height;
    final switch (side) {
    case OpenSide.none:
      return rect;
    case OpenSide.top:
      const float top = (round(rect.y * scale) + margin) / scale;
      return RectF(rect.x, top, rect.width, bottom - top);
    case OpenSide.right:
      const float endX = (round(right * scale) - margin) / scale;
      return RectF(rect.x, rect.y, endX - rect.x, rect.height);
    case OpenSide.bottom:
      const float endY = (round(bottom * scale) - margin) / scale;
      return RectF(rect.x, rect.y, rect.width, endY - rect.y);
    case OpenSide.left:
      const float left = (round(rect.x * scale) + margin) / scale;
      return RectF(left, rect.y, right - left, rect.height);
    }
  }

  /// True if the face of `w` is drawn with relief shading.
  bool isShaded(in Widget w) const {
    const bg = w.components.background;
    return fLook == ControlLook.relief && bg !is null &&
      bg.relief != 0.0f && bg.style != Background.Style.none;
  }

  /// Draws the background of `w` with relief shading into `rect`, which may
  /// reach past the widget rect `absRect` on an open side.
  static void drawReliefFace(
    in Widget w, in RectF rect, in RectF absRect, Renderer r,
    const ref ThemePalette palette
  ) {
    const bg = w.components.background;
    const border = w.components.border;
    ReliefShape s;
    s.rect = rect;
    s.radius = bg.style == Background.Style.round ? bg.cornerRadius : 0.0f;
    s.inset = border is null || border.style == Border.Style.none
      ? 0.0f : border.width;
    s.relief = bg.relief;
    s.fill = bg.reliefFill;
    s.gradientRect = absRect;
    s.shades = reliefShadesFromKind(palette.kind);
    r.drawRelief(s, bg.color.resolve(palette));
  }

  /// Draws the border of `w`, whose face is shaded. A square border follows
  /// the corners of a rounded background.
  static void drawReliefBorder(
    in Widget w, in RectF rect, Renderer r, const ref ThemePalette palette
  ) {
    const bg = w.components.background;
    const border = w.components.border;
    if (!(border.width > 0.0f)) {
      return;
    }
    ReliefShape s;
    s.rect = rect;
    if (border.style == Border.Style.round) {
      s.radius = border.cornerRadius;
    } else if (bg.style == Background.Style.round) {
      s.radius = bg.cornerRadius;
    }
    s.lineWidth = border.width;
    s.relief = bg.relief;
    s.fill = bg.reliefFill;
    s.shades = reliefShadesFromKind(palette.kind);
    r.drawRelief(s, border.color.resolve(palette));
  }

  void drawBackground(
    Widget w, in RectF absRect, Renderer r, const ref ThemePalette palette
  ) {
    auto comp = w.components.background;
    if (comp.shadow.isVisible()) {
      drawBackgroundShadow(comp, absRect, r, palette);
    }
    const bool shaded = isShaded(w);
    void drawShape(in RectF rect) {
      if (shaded) {
        drawReliefFace(w, rect, absRect, r, palette);
      } else {
        drawBackgroundShape(comp, rect, r, palette);
      }
    }

    if (comp.openSide == OpenSide.none) {
      drawShape(absRect);
      return;
    }
    r.pushClipRect(
      openClipFromSide(absRect, comp.openSide, r.getTotalScaling())
    );
    scope(exit) r.popClipRect();
    // One more unit moves the anti-aliased edge fully behind the clip.
    float extent = comp.cornerRadius + 1.0f;
    if (shaded) {
      // Also moves the shading of the far edge there.
      extent += reliefEdgeExtent;
    }
    drawShape(extendedRectFromSide(absRect, comp.openSide, extent));
  }

  static void drawBackgroundShape(
    in Background comp, in RectF absRect, Renderer r,
    const ref ThemePalette palette
  ) {
    final switch(comp.style) {
      case Background.Style.rect:
        r.drawFillRect(absRect, comp.color.resolve(palette));
        break;
      case Background.Style.round:
        r.drawFillRoundRect(
          absRect, comp.cornerRadius, comp.color.resolve(palette)
        );
        break;
      case Background.Style.none:{}
    }
  }

  void drawBorder(
    Widget w, in RectF absRect, Renderer r, const ref ThemePalette palette
  ) {
    auto comp = w.components.border;
    if (comp.openSide == OpenSide.none) {
      const bool isSolid = comp.style == Border.Style.rect ||
        comp.style == Border.Style.round;
      if (isSolid && isShaded(w)) {
        drawReliefBorder(w, absRect, r, palette);
      } else {
        drawBorderShape(comp, absRect, r, palette);
      }
      return;
    }
    r.pushClipRect(
      openClipFromSide(absRect, comp.openSide, r.getTotalScaling())
    );
    scope(exit) r.popClipRect();
    const float extent = comp.cornerRadius + comp.width + 1.0f;
    drawBorderShape(
      comp, extendedRectFromSide(absRect, comp.openSide, extent), r, palette
    );
  }

  static void drawBorderShape(
    in Border comp, in RectF absRect, Renderer r,
    const ref ThemePalette palette
  ) {
    final switch(comp.style) {
      case Border.Style.rect:
        r.drawRectWithWidth(absRect, comp.width, comp.color.resolve(palette));
        break;
      case Border.Style.dashed:
        r.drawRectDashed(
          absRect, comp.width, DashPattern(comp.dashLen, comp.gap),
          comp.color.resolve(palette)
        );
        break;
      case Border.Style.round:
        r.drawRoundRect(
          absRect, comp.cornerRadius, comp.width, comp.color.resolve(palette)
        );
        break;
      case Border.Style.roundDashed:
        r.drawRoundRectDashed(
          absRect, comp.cornerRadius, comp.width,
          DashPattern(comp.dashLen, comp.gap), comp.color.resolve(palette)
        );
        break;
      case Border.Style.none:{}
    }
  }

  static void drawTextLabel(
    Widget w, in RectF absContentRect, Renderer r,
    const ref ThemePalette palette
  ) {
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
    const ColorF color = comp.color.resolve(palette);

    foreach (size_t i, const ref line; lines) {
      if (line.text.length == 0) {
        continue;
      }
      const float lineX = absContentRect.x + line.xOffset;
      const float lineY = absContentRect.y + cast(float)i * lineStep;
      r.drawTextWithFont(line.text, PointF(lineX, lineY), color, font);
    }
    if (w.components.accessKey !is null && w.components.accessKey.isShown) {
      drawAccessKey(w, lines, absContentRect, r, color);
    }
  }

  /// Underlines the letter of the access key of `w` in the laid out `lines` of
  /// its caption, if it is there.
  static void drawAccessKey(
    Widget w, in FormattedTextLine[] lines, in RectF absContentRect,
    Renderer r, ColorF color
  ) {
    import std.algorithm.comparison : max;

    const label = w.components.textLabel;
    Font font = r.font(label.fontSize, label.font);
    const AccessKeyPlace place = accessKeyPlaceFromLines(
      lines, label.caption, label.multiline, w.components.accessKey.key
    );
    const float scale = r.getTotalScaling();
    if (place.isNone() || !(scale > 0.0f)) {
      return;
    }
    const line = lines[place.line];
    const AccessKeyStyle style;
    const string text = line.text;
    const float left = r.measureTextWithFont(text[0 .. place.start], font).x;
    const float right = r.measureTextWithFont(text[0 .. place.end], font).x;
    // In whole pixels from the text origin, which is rounded in the same way.
    const float originX = round((absContentRect.x + line.xOffset) * scale);
    const float originY = round(
      (absContentRect.y + place.line * lineStepFromFont(r, font)) * scale
    );
    const float x = originX + round(left * scale);
    const float y = originY + font.getAscent() + round(style.gap * scale);
    const float width = max(1.0f, round((right - left) * scale));
    const float height = max(1.0f, round(style.lineWidth * scale));
    r.drawFillRect(
      RectF(x / scale, y / scale, width / scale, height / scale), color
    );
  }

  /// Draws the icon of `w` centered in `area`, in the caption colour.
  static void drawIcon(
    Widget w, in RectF area, Renderer r, const ref ThemePalette palette
  ) {
    import std.algorithm.comparison : min;

    auto icon = w.components.icon;
    auto c = r is null ? null : r.getCanvas();
    if (c is null || area.width <= 0.0f || area.height <= 0.0f) {
      return;
    }
    const float side = min(icon.style.size, area.width, area.height);
    const float factor = side / icon.getIcon().viewBox;
    const ColorF color = w.components.textLabel !is null
      ? w.components.textLabel.color.resolve(palette)
      : defaultTextLabelColor.resolve(palette);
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

  /// Draws selection, text, IME preedit, and caret of `comp` inside
  /// `absContentRect` (clipped by `drawContents`).
  static void drawTextEdit(
    TextEditComponent comp,
    in RectF absContentRect,
    Renderer r,
    const ref ThemePalette palette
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
      r.drawFillRect(
        RectF(x0 + sx, y, ex - sx, textH),
        comp.style.selectionBg.resolve(palette)
      );
    }

    const ColorF tc = (comp.readOnly
      ? comp.style.readOnlyText : comp.style.text).resolve(palette);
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
        comp.style.preeditUnderline.resolve(palette)
      );
    }

    if (comp.editing && comp.caretOn) {
      const float caretX = floor(absContentRect.x + comp.caretViewX(r));
      r.drawFillRect(
        RectF(caretX, y, comp.style.caretWidth, textH),
        comp.style.caret.resolve(palette)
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
  cdW.contentOffset = PointF(1, 2);
  painter.drawTree(cdWidgets, renderer);
  assert(seenE == 31 + ca.x && seenF == 42 + ca.y);
  assert(renderer.getCanvas().getTransform().isIdentity());

  // a null drawFunc is skipped
  cd.drawFunc = null;
  painter.drawTree(cdWidgets, renderer);
  assert(calls == 2);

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

// The open side of a rounded widget has no border line and square corners, and
// nothing is drawn past it; the other sides keep their line.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, near;
  import yguilib.widgets.drawing_comp : applyOpenSide;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;

  auto gw = GlTestWindow("test_widget_painter_open_side");
  scope(exit) gw.destroy();
  scope(exit) gw.endTargets();
  Renderer r = gw.getRenderer();

  auto w = new Widget(1);
  w.rect = RectF(10, 20, 100, 80);
  w.components.background = Background.round(ColorF(0, 0, 1, 1), 8.0f);
  w.components.border = Border.round(ColorF(1, 0, 0, 1), 8.0f, 2.0f);
  auto collector = new VisibleWidgetsCollector;
  auto painter = new WidgetPainterSystem;

  /// Middle of each side line, in the order of `OpenSide` from `top`.
  static immutable int[2][4] lines = [[60, 20], [109, 60], [60, 99], [10, 60]];
  /// The pixels next to them outside the widget.
  static immutable int[2][4] outside = [
    [60, 19], [110, 60], [60, 100], [9, 60]
  ];
  /// A corner pixel on each open side, and the opposite rounded corner.
  static immutable int[2][4] square = [
    [10, 20], [109, 20], [109, 99], [10, 99]
  ];
  static immutable int[2][4] rounded = [
    [109, 99], [10, 99], [10, 20], [109, 20]
  ];
  foreach (side; OpenSide.top .. OpenSide.max + 1) {
    applyOpenSide(w, cast(OpenSide) side);
    r.clearFrame(ColorF(0, 0, 0, 1));
    painter.drawTree(
      collector.collectVisibleWithViewport(w, 320, 240, false), r
    );
    r.flush();
    foreach (i; 0 .. 4) {
      const bool isOpen = i + 1 == side;
      const int red = isOpen ? 0 : 255;
      // The line is anti-aliased; the open edge is not.
      const int tol = isOpen ? 8 : 60;
      assert(near(lines[i][0], lines[i][1], red, 0, 255 - red, tol));
      assert(near(outside[i][0], outside[i][1], 0, 0, 0, 8));
    }
    // The side line runs straight into the open side.
    assert(near(square[side - 1][0], square[side - 1][1], 255, 0, 0, 60));
    assert(near(rounded[side - 1][0], rounded[side - 1][1], 0, 0, 0, 8));
  }
}

// At a fractional scale the open edge is rounded, not snapped outward.
unittest {
  const RectF rect = RectF(0, 10, 50, 21);
  const RectF clip = WidgetPainterSystem.openClipFromSide(
    rect, OpenSide.bottom, 1.25f
  );
  // 31 * 1.25 = 38.75 -> 39; 33 * 1.25 = 41.25 -> 41.
  const float end = (clip.y + clip.height) * 1.25f;
  assert(end > 38.0f && end <= 39.0f);
  const RectF low = WidgetPainterSystem.openClipFromSide(
    RectF(0, 10, 50, 23), OpenSide.bottom, 1.25f
  );
  const float lowEnd = (low.y + low.height) * 1.25f;
  assert(lowEnd > 40.0f && lowEnd <= 41.0f);
}

// WidgetPainterSystem draws TextEditComponent selection, preedit and caret
// directly without CustomDraw.
unittest {
  import yguilib.model_store : ModelHandle;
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
  auto comp = new TextEditComponent(ModelHandle!TextEditModel(model));
  TextEditStyle st;
  st.selectionBg = ColorF(0, 0, 1, 1);
  st.caret = ColorF(0, 1, 0, 1);
  st.caretWidth = 2.0f;
  comp.style = st;
  comp.reader.changed();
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
