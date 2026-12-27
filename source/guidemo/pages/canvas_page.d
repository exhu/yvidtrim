/**
 * canvas_page.d - Page 10 showcase for the Canvas 2D API drawn through
 * `CustomDraw` (`WidgetBuilder.onDraw`).
 *
 * Each section card hosts one widget whose delegate draws in content-local
 * coordinates via `r.getCanvas()`; `Renderer` calls inside a delegate use
 * absolute coordinates (the origin is the canvas transform `e/f`).
 *
 * Slot 7 cycles ([I]) through the Renderer interop section, the image
 * section (`Renderer.drawImage`/`drawImageRegion` and `Canvas.drawImage`
 * with a transform, a clip, a shadow and a tint), the offscreen section
 * (a cached `RenderTarget` drawing blitted several times) and the patterns
 * section (`Pattern` fills/strokes with repeat modes, transforms, tints and
 * a `RenderTarget` texture) and the text section (`fillText` alignment and
 * baselines, rotation, gradient fill, `strokeText`, shadow, maxWidth).
 * The sample PNG is decoded once; its `Texture` and the `RenderTarget`
 * are created lazily on the first draw and released by
 * `releaseGpuResources()` (main thread). A [P] request in the model is
 * saved as a PNG by the offscreen draw. The shadows section's hard shadow
 * blur comes from the model (cycled with [S]).
 */
module guidemo.pages.canvas_page;

import guidemo.assets : sampleImagePng;
import guidemo.common : makeSectionCard;
import guidemo.model : CanvasPageModel, CanvasSlot7;
import yguilib.model : ModelTracker;
import yguilib.render.renderer : Renderer;
import yguilib.render.canvas : Canvas;
import yguilib.render.path2d : Path2d;
import yguilib.render.canvas_types : FillRule, FillStyle, FontSpec, LineCap,
  LineDash, LineJoin, LinearGradient, Pattern, PatternRepeat, RadialGradient,
  Shadow, TextAlign, TextBaseline, TextDirection, Transform2d;
import yguilib.render.image : Image;
import yguilib.render.render_target : RenderTarget;
import yguilib.render.texture : Texture;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.switcher_comp : SwitcherModel;

/// Page 10 widget container showcasing Canvas paths, paints and clips.
final class CanvasPage {
  @disable this();

  /// Constructs CanvasPage with an externally created `modelTracker`.
  this(
    UiSystem ui,
    Widget parent,
    ref ModelTracker!CanvasPageModel modelTracker
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(parent !is null, "parent must not be null");
    this.ui = ui;
    tracker = ModelTracker!CanvasPageModel.from(modelTracker);
    auto swModel = new SwitcherModel();
    swModel.activeIndex = cast(size_t) tracker.getModel().slot7;
    slot7Tracker = ModelTracker!SwitcherModel(swModel);
    root = new Widget(ui.nextWidgetId());
    root.name = "canvasPage";
    root.rect = RectF(0, 0, 1280, 720);
    parent.addChild(root);
    ui.getModelStore().registerForWidget(root, swModel);

    // logs an error and returns null on failure; drawImages handles it
    sampleImage = Image.loadFromMemory(sampleImagePng);
    buildPaths();
    buildPaints();
    buildSections();
  }

  invariant {
    assert(root !is null);
  }

  /// Selects the slot 7 card from the model in `slot7Switcher`.
  /// Call from `Controller.update()`, never from `updateView()`.
  void syncModels() {
    syncSlot7();
  }

  /**
   * Marks the animated custom-draw widgets dirty when the model changed.
   * Returns true if they were invalidated.
   */
  bool update() {
    if (!tracker.update()) {
      return false;
    }
    strokesWidget.update(WidgetUpdateScope.visuals);
    transformsWidget.update(WidgetUpdateScope.visuals);
    // the blits rotate and a [P] request is consumed by the draw
    offscreenWidget.update(WidgetUpdateScope.visuals);
    patternsWidget.update(WidgetUpdateScope.visuals);
    textWidget.update(WidgetUpdateScope.visuals);
    // [S] changes the hard shadow blur
    shadowsWidget.update(WidgetUpdateScope.visuals);
    return true;
  }

  /// Returns the status bar text (key hints) for this page.
  string formatStatus() {
    const string anim = tracker.getModel().animating
      ? "[Space] Pause animation"
      : "[Space] Resume animation";
    static immutable string[CanvasSlot7.max + 1] next = [
      CanvasSlot7.interop: " | [I] Show images",
      CanvasSlot7.images: " | [I] Show offscreen",
      CanvasSlot7.offscreen: " | [I] Show patterns",
      CanvasSlot7.patterns: " | [I] Show text",
      CanvasSlot7.text: " | [I] Show interop",
    ];
    return anim ~ next[tracker.getModel().slot7] ~ statusTail;
  }

  /**
   * Destroys the GPU texture and render target; call on the main thread
   * with a live GL context. They are recreated by the next draw.
   */
  void releaseGpuResources() {
    if (sampleTexture !is null) {
      sampleTexture.destroy();
      sampleTexture = null;
    }
    if (offscreen !is null) {
      offscreen.destroy();
      offscreen = null;
    }
  }

  /// Returns the decoded sample image, or null if decoding failed.
  inout(Image) getImage() inout {
    return sampleImage;
  }

  /// Returns the page root widget.
  Widget getRootWidget() {
    return root;
  }

  /// Returns the custom-draw widgets in section order.
  Widget[] getDrawWidgets() {
    return sectionWidgets;
  }

  /// Returns whether the page is visible.
  bool getVisible() const {
    return root.visible;
  }

private:
  alias DrawFunc = void delegate(Renderer r, in Widget w);

  void buildSections() {
    addSection(0, 0, "1. Paths", "canvasPaths", &drawPaths);
    addSection(1, 0, "2. Fill rules", "canvasFillRules", &drawFillRules);
    strokesWidget = addSection(
      2, 0, "3. Strokes (caps, joins, dashes)", "canvasStrokes",
      &drawStrokes
    );
    transformsWidget = addSection(
      3, 0, "4. Transforms", "canvasTransforms", &drawTransforms
    );
    addSection(0, 1, "5. Clip", "canvasClip", &drawClip);
    addSection(1, 1, "6. Gradients", "canvasGradients", &drawGradients);
    slot7Switcher = WidgetBuilder.make(ui)
      .parent(root)
      .name("canvasSlot7Switcher")
      .rect(RectF(
        20 + 2 * (cardWidth + cardGap),
        68 + 1 * (cardHeight + cardGap),
        cardWidth,
        cardHeight
      ))
      .switcher(slot7Tracker)
      .build();
    interopWidget = addSectionIn(
      slot7Switcher, RectF(0, 0, cardWidth, cardHeight),
      "7. Canvas + Renderer interop", "canvasInterop", &drawInterop
    );
    shadowsWidget = addSection(
      3, 1, "8. Shadows", "canvasShadows", &drawShadows
    );
    // share slot 7 with the interop section, cycled with [I]
    imagesWidget = addSectionIn(
      slot7Switcher, RectF(0, 0, cardWidth, cardHeight),
      "9. Images (drawImage)", "canvasImages", &drawImages
    );
    offscreenWidget = addSectionIn(
      slot7Switcher, RectF(0, 0, cardWidth, cardHeight),
      "10. Offscreen (RenderTarget)", "canvasOffscreen",
      &drawOffscreen
    );
    patternsWidget = addSectionIn(
      slot7Switcher, RectF(0, 0, cardWidth, cardHeight),
      "11. Patterns", "canvasPatterns", &drawPatterns
    );
    textWidget = addSectionIn(
      slot7Switcher, RectF(0, 0, cardWidth, cardHeight),
      "12. Text (fillText)", "canvasText", &drawText
    );
  }

  /// Selects the slot 7 card from the model in `slot7Switcher`.
  void syncSlot7() {
    const size_t targetIdx = cast(size_t) tracker.getModel().slot7;
    if (slot7Tracker.getModel().activeIndex != targetIdx ||
        slot7Tracker.getModel().selectNone ||
        slot7Tracker.getModel().activeName.length > 0) {
      auto sm = slot7Tracker.edit();
      sm.selectIndex(targetIdx);
      slot7Tracker.commit(sm);
    }
  }

  Widget addSection(
    size_t col,
    size_t row,
    string title,
    string name,
    DrawFunc func
  ) {
    const RectF cardRect = RectF(
      20 + col * (cardWidth + cardGap),
      68 + row * (cardHeight + cardGap),
      cardWidth,
      cardHeight
    );
    return addSectionIn(root, cardRect, title, name, func);
  }

  Widget addSectionIn(
    Widget parent,
    RectF cardRect,
    string title,
    string name,
    DrawFunc func
  ) {
    auto card = makeSectionCard(ui, parent, cardRect, title, name ~ "Card");
    auto w = WidgetBuilder.make(ui)
      .parent(card)
      .name(name)
      .rect(RectF(12, 36, drawWidth, drawHeight))
      .roundBg(boardColor)
      .bgRadius(6.0f)
      .clipContents(true)
      .onDraw(func)
      .build();
    sectionWidgets ~= w;
    return w;
  }

  void buildPaths() {
    import std.math : PI, cos, sin;

    curves = new Path2d();
    curves.moveTo(PointF(10, 50));
    curves.quadraticCurveTo(PointF(60, -10), PointF(110, 50));
    curves.moveTo(PointF(130, 50));
    curves.bezierCurveTo(
      PointF(160, -10), PointF(210, 100), PointF(250, 20)
    );

    arcs = new Path2d();
    arcs.moveTo(PointF(55, 115));
    arcs.arc(PointF(55, 115), 40, -0.25f * PI, 1.25f * PI, false);
    arcs.closePath();

    arcToPath = new Path2d();
    arcToPath.moveTo(PointF(130, 80));
    arcToPath.arcTo(PointF(240, 80), PointF(240, 150), 35);
    arcToPath.lineTo(PointF(240, 150));

    ellipsePath = new Path2d();
    ellipsePath.ellipse(
      PointF(60, 195), PointF(50, 25), 0.3f, 0, 2 * PI, false
    );

    roundRectPath = new Path2d();
    roundRectPath.roundRect(RectF(130, 170, 120, 50), 14);

    star = new Path2d();
    foreach (i; 0 .. 5) {
      const float a = -0.5f * PI + i * 4 * PI / 5;
      const PointF p = PointF(55 * cos(a), 55 * sin(a));
      if (i == 0) {
        star.moveTo(p);
      } else {
        star.lineTo(p);
      }
    }
    star.closePath();

    buildStrokePaths();
    buildMiscPaths();
    buildImagePaths();
    buildPatternPaths();
    buildTextPaths();
  }

  void buildImagePaths() {
    import std.math : PI;

    imageClip = new Path2d();
    imageClip.arc(PointF(236, 128), 26, 0, 2 * PI, false);
  }

  void buildTextPaths() {
    textGuideV = new Path2d();
    textGuideV.moveTo(PointF(133, 0));
    textGuideV.lineTo(PointF(133, 56));
    textGuideH = new Path2d();
    textGuideH.moveTo(PointF(0, 80));
    textGuideH.lineTo(PointF(130, 80));
  }

  void buildPatternPaths() {
    import std.math : PI;

    patternTileRect = new Path2d();
    patternTileRect.roundRect(RectF(8, 16, 120, 74), 10);

    patternStripX = new Path2d();
    patternStripX.rect(RectF(142, 16, 116, 36));

    patternOnceRect = new Path2d();
    patternOnceRect.rect(RectF(142, 72, 116, 36));

    patternRotCircle = new Path2d();
    patternRotCircle.arc(PointF(46, 152), 36, 0, 2 * PI, false);

    patternStrokeWave = new Path2d();
    patternStrokeWave.moveTo(PointF(10, 218));
    patternStrokeWave.bezierCurveTo(
      PointF(34, 198), PointF(58, 236), PointF(83, 218)
    );
    patternStrokeWave.bezierCurveTo(
      PointF(108, 198), PointF(132, 236), PointF(156, 218)
    );

    patternRtRect = new Path2d();
    patternRtRect.roundRect(RectF(168, 134, 90, 90), 8);
  }

  void buildStrokePaths() {
    capLine = new Path2d();
    capLine.moveTo(PointF(0, 0));
    capLine.lineTo(PointF(90, 0));

    joinPath = new Path2d();
    joinPath.moveTo(PointF(0, 20));
    joinPath.lineTo(PointF(25, 0));
    joinPath.lineTo(PointF(50, 20));
    joinPath.lineTo(PointF(75, 0));

    sharpPath = new Path2d();
    sharpPath.moveTo(PointF(0, 0));
    sharpPath.lineTo(PointF(50, 10));
    sharpPath.lineTo(PointF(0, 20));

    dashLine = new Path2d();
    dashLine.moveTo(PointF(0, 0));
    dashLine.lineTo(PointF(246, 0));
  }

  void buildMiscPaths() {
    import std.math : PI;

    arrow = new Path2d();
    arrow.moveTo(PointF(-40, -15));
    arrow.lineTo(PointF(15, -15));
    arrow.lineTo(PointF(15, -30));
    arrow.lineTo(PointF(45, 0));
    arrow.lineTo(PointF(15, 30));
    arrow.lineTo(PointF(15, 15));
    arrow.lineTo(PointF(-40, 15));
    arrow.closePath();

    stripes = new Path2d();
    foreach (i; 0 .. 24) {
      stripes.rect(RectF(-60 + i * 16, -10, 8, 260));
    }

    circle = new Path2d();
    circle.arc(PointF(0, 0), 1, 0, 2 * PI, false);

    wave = new Path2d();
    wave.moveTo(PointF(10, 200));
    foreach (i; 0 .. 4) {
      const float x = 10 + i * 60;
      wave.bezierCurveTo(
        PointF(x + 20, 170), PointF(x + 40, 230), PointF(x + 60, 200)
      );
    }

    unitRect = new Path2d();
    unitRect.rect(RectF(0, 0, 1, 1));

    clipCircle = new Path2d();
    clipCircle.arc(PointF(70, 85), 60, 0, 2 * PI, false);
    nestedRect = new Path2d();
    nestedRect.rect(RectF(150, 25, 100, 120));
    nestedCircle = new Path2d();
    nestedCircle.arc(PointF(150, 85), 90, 0, 2 * PI, false);
    gradRect = new Path2d();
    gradRect.rect(RectF(10, 10, 110, 130));
    gradCircle = new Path2d();
    gradCircle.arc(PointF(195, 75), 60, 0, 2 * PI, false);

    shadowCard = new Path2d();
    shadowCard.roundRect(RectF(20, 20, 110, 80), 14);
    shadowBadge = new Path2d();
    shadowBadge.arc(PointF(200, 60), 38, 0, 2 * PI, false);
    shadowLine = new Path2d();
    shadowLine.moveTo(PointF(24, 160));
    shadowLine.bezierCurveTo(
      PointF(80, 120), PointF(160, 220), PointF(240, 160)
    );
  }

  void buildPaints() {
    LinearGradient lg;
    lg.p0 = PointF(10, 10);
    lg.p1 = PointF(120, 140);
    lg.addColorStop(0, ColorF(0.95f, 0.30f, 0.30f, 1))
      .addColorStop(0.5f, ColorF(0.95f, 0.90f, 0.30f, 1))
      .addColorStop(1, ColorF(0.30f, 0.60f, 0.95f, 1));
    linearFill = FillStyle.fromLinear(lg);

    // two-circle (focal) radial gradient: highlight off-center
    RadialGradient rg;
    rg.c0 = PointF(175, 55);
    rg.r0 = 4;
    rg.c1 = PointF(195, 75);
    rg.r1 = 60;
    rg.addColorStop(0, ColorF(1, 1, 1, 1))
      .addColorStop(0.4f, ColorF(0.50f, 0.80f, 0.95f, 1))
      .addColorStop(1, ColorF(0.10f, 0.20f, 0.50f, 1));
    radialFill = FillStyle.fromRadial(rg);

    LinearGradient sg;
    sg.p0 = PointF(10, 0);
    sg.p1 = PointF(250, 0);
    sg.addColorStop(0, ColorF(0.55f, 0.95f, 0.45f, 1))
      .addColorStop(1, ColorF(0.85f, 0.40f, 0.95f, 1));
    gradientStroke = FillStyle.fromLinear(sg);

    // star-local coordinates (radius 55 around the origin)
    LinearGradient og;
    og.p0 = PointF(-55, -55);
    og.p1 = PointF(55, 55);
    og.addColorStop(0, ColorF(1.0f, 0.85f, 0.30f, 1))
      .addColorStop(0.5f, ColorF(0.95f, 0.40f, 0.45f, 1))
      .addColorStop(1, ColorF(0.45f, 0.35f, 0.95f, 1));
    offscreenFill = FillStyle.fromLinear(og);

    LinearGradient tg;
    tg.p0 = PointF(130, 0);
    tg.p1 = PointF(250, 0);
    tg.addColorStop(0, ColorF(0.95f, 0.35f, 0.35f, 1))
      .addColorStop(0.5f, ColorF(0.95f, 0.90f, 0.30f, 1))
      .addColorStop(1, ColorF(0.35f, 0.65f, 0.95f, 1));
    textGradient = FillStyle.fromLinear(tg);
  }

  // Section 1: quadratic/cubic curves, arc, arcTo, ellipse, roundRect.
  void drawPaths(Renderer r, in Widget w) {
    auto c = r.getCanvas();
    c.setLineWidth(3);
    c.setStrokeStyle(FillStyle.solid(ColorF(0.40f, 0.75f, 1.0f, 1)));
    c.stroke(curves);
    c.setFillStyle(FillStyle.solid(ColorF(0.95f, 0.55f, 0.25f, 1)));
    c.fill(arcs);
    c.setStrokeStyle(FillStyle.solid(ColorF(0.55f, 0.95f, 0.55f, 1)));
    c.stroke(arcToPath);
    c.setFillStyle(FillStyle.solid(ColorF(0.80f, 0.45f, 0.95f, 1)));
    c.fill(ellipsePath);
    c.setFillStyle(FillStyle.solid(ColorF(0.25f, 0.45f, 0.70f, 1)));
    c.fill(roundRectPath);
    c.setLineWidth(2);
    c.setStrokeStyle(FillStyle.solid(ColorF(0.90f, 0.90f, 0.95f, 1)));
    c.stroke(roundRectPath);
  }

  // Section 2: the same self-intersecting star with both fill rules.
  void drawFillRules(Renderer r, in Widget w) {
    auto c = r.getCanvas();
    c.setFillStyle(FillStyle.solid(ColorF(0.95f, 0.80f, 0.30f, 1)));
    c.setStrokeStyle(FillStyle.solid(ColorF(0.95f, 0.95f, 0.95f, 1)));
    c.setLineWidth(1.5f);
    drawStarWithRule(c, PointF(66, 110), FillRule.nonZero);
    drawStarWithRule(c, PointF(198, 110), FillRule.evenOdd);
    labelAt(r, "nonZero", PointF(40, 190));
    labelAt(r, "evenOdd", PointF(172, 190));
  }

  void drawStarWithRule(Canvas c, PointF center, FillRule rule) {
    c.save();
    c.translate(center);
    c.setFillRule(rule);
    c.fill(star);
    c.stroke(star);
    c.restore();
  }

  // Section 3: caps, joins, miter limit and animated dashes.
  void drawStrokes(Renderer r, in Widget w) {
    auto c = r.getCanvas();
    c.setStrokeStyle(FillStyle.solid(ColorF(0.40f, 0.85f, 0.95f, 1)));
    c.setLineWidth(10);
    static immutable LineCap[3] caps = [
      LineCap.butt, LineCap.round, LineCap.square,
    ];
    foreach (i, cap; caps) {
      c.save();
      c.translate(PointF(14, 12 + i * 24));
      c.setLineCap(cap);
      c.stroke(capLine);
      c.restore();
    }
    static immutable LineJoin[3] joins = [
      LineJoin.miter, LineJoin.round, LineJoin.bevel,
    ];
    c.setStrokeStyle(FillStyle.solid(ColorF(0.95f, 0.65f, 0.35f, 1)));
    c.setLineWidth(8);
    foreach (i, join; joins) {
      c.save();
      c.translate(PointF(160, 2 + i * 26));
      c.setLineJoin(join);
      c.stroke(joinPath);
      c.restore();
    }
    drawMiterSamples(c);
    drawDashSamples(c);
  }

  void drawMiterSamples(Canvas c) {
    c.setStrokeStyle(FillStyle.solid(ColorF(0.75f, 0.90f, 0.45f, 1)));
    c.setLineWidth(6);
    c.setLineJoin(LineJoin.miter);
    static immutable float[2] limits = [10.0f, 1.5f];
    foreach (i, limit; limits) {
      c.save();
      c.translate(PointF(20 + i * 130, 90));
      c.setMiterLimit(limit);
      c.stroke(sharpPath);
      c.restore();
    }
  }

  void drawDashSamples(Canvas c) {
    const float offset = tracker.getModel().dashOffset;
    static immutable float[2] dash0 = [14.0f, 6.0f];
    static immutable float[4] dash1 = [2.0f, 6.0f, 10.0f, 6.0f];
    c.save();
    c.setLineWidth(4);
    c.setLineCap(LineCap.butt);
    c.setLineDashOffset(offset);
    c.setStrokeStyle(FillStyle.solid(ColorF(0.95f, 0.95f, 0.55f, 1)));
    c.setLineDash(LineDash.fromSegments(dash0[]));
    c.translate(PointF(10, 140));
    c.stroke(dashLine);
    c.setLineCap(LineCap.round);
    c.setLineDash(LineDash.fromSegments(dash1[]));
    c.translate(PointF(0, 24));
    c.stroke(dashLine);
    c.setLineDashOffset(-offset);
    c.setLineWidth(8);
    c.setLineCap(LineCap.butt);
    c.setStrokeStyle(FillStyle.solid(ColorF(0.85f, 0.45f, 0.85f, 1)));
    c.setLineDash(LineDash.fromSegments(dash0[]));
    c.translate(PointF(0, 26));
    c.stroke(dashLine);
    c.restore();
  }

  // Section 4: rotation from the model plus a mirrored copy.
  void drawTransforms(Renderer r, in Widget w) {
    auto c = r.getCanvas();
    c.save();
    c.translate(PointF(70, 85));
    c.rotate(tracker.getModel().rotation);
    c.setFillStyle(FillStyle.solid(ColorF(0.35f, 0.75f, 0.95f, 1)));
    c.fill(arrow);
    c.restore();

    c.save();
    c.translate(PointF(195, 85));
    c.scale(PointF(-1, 1));
    c.setFillStyle(FillStyle.solid(ColorF(0.95f, 0.55f, 0.35f, 1)));
    c.fill(arrow);
    c.restore();

    c.save();
    c.translate(PointF(133, 180));
    c.rotate(-tracker.getModel().rotation);
    c.scale(PointF(1.1f, 0.5f));
    c.setFillStyle(FillStyle.solid(ColorF(0.60f, 0.90f, 0.50f, 1)));
    c.fill(arrow);
    c.restore();
    labelAt(r, "rotate", PointF(48, 0));
    labelAt(r, "scale(-1, 1)", PointF(155, 0));
  }

  // Section 5: stripes inside a circle clip, plus a nested clip.
  void drawClip(Renderer r, in Widget w) {
    auto c = r.getCanvas();
    c.save();
    c.clip(clipCircle);
    c.setFillStyle(FillStyle.solid(ColorF(0.95f, 0.80f, 0.30f, 1)));
    c.translate(PointF(70, 110));
    c.rotate(0.5f);
    c.translate(PointF(-70, -110));
    c.fill(stripes);
    c.restore();

    // nested clip: square, then circle (intersection)
    c.save();
    c.clip(nestedRect);
    c.clip(nestedCircle);
    c.setFillStyle(FillStyle.solid(ColorF(0.40f, 0.85f, 0.95f, 1)));
    c.fill(stripes);
    c.restore();
    labelAt(r, "circle", PointF(45, 180));
    labelAt(r, "rect + circle", PointF(150, 180));
  }

  // Section 6: linear and two-circle radial fills, gradient stroke.
  void drawGradients(Renderer r, in Widget w) {
    auto c = r.getCanvas();
    c.setFillStyle(linearFill);
    c.fill(gradRect);
    c.setFillStyle(radialFill);
    c.fill(gradCircle);
    c.setStrokeStyle(gradientStroke);
    c.setLineWidth(8);
    c.setLineCap(LineCap.round);
    c.stroke(wave);
  }

  // Section 7: Renderer primitives interleaved with Canvas fills.
  void drawInterop(Renderer r, in Widget w) {
    auto c = r.getCanvas();
    const PointF o = origin(c);
    r.drawFillRoundRect(
      RectF(o.x + 10, o.y + 20, 150, 90), 12,
      ColorF(0.20f, 0.35f, 0.55f, 1)
    );
    c.setFillStyle(FillStyle.solid(ColorF(0.95f, 0.55f, 0.25f, 0.85f)));
    c.save();
    c.translate(PointF(150, 95));
    c.scale(PointF(60, 60));
    c.fill(circle);
    c.restore();
    r.drawTextWithFont(
      "Renderer text over Canvas", PointF(o.x + 20, o.y + 85),
      ColorF(1, 1, 1, 1), r.font(14.0f, null)
    );
    c.setFillStyle(FillStyle.solid(ColorF(0.55f, 0.95f, 0.55f, 0.5f)));
    c.save();
    c.translate(PointF(60, 160));
    c.scale(PointF(200, 50));
    c.fill(unitRect);
    c.restore();
    r.drawFillRoundRect(
      RectF(o.x + 30, o.y + 175, 120, 24), 6,
      ColorF(0.85f, 0.40f, 0.85f, 0.9f)
    );
  }

  // Section 8: blurred, hard (blur 0) and stroke shadows.
  void drawShadows(Renderer r, in Widget w) {
    auto c = r.getCanvas();
    c.save();
    Shadow soft;
    soft.offset = PointF(4, 6);
    soft.blur = 14;
    soft.color = ColorF(0, 0, 0, 0.75f);
    c.setShadow(soft);
    c.setFillStyle(FillStyle.solid(ColorF(0.35f, 0.60f, 0.90f, 1)));
    c.fill(shadowCard);

    Shadow hard;
    hard.offset = PointF(8, 8);
    hard.blur = tracker.getModel().hardShadowBlur;
    hard.color = ColorF(0.95f, 0.45f, 0.25f, 0.9f);
    c.setShadow(hard);
    c.setFillStyle(FillStyle.solid(ColorF(0.95f, 0.85f, 0.35f, 1)));
    c.fill(shadowBadge);

    Shadow glow;
    glow.offset = PointF(0, 4);
    glow.blur = 8;
    glow.color = ColorF(0.30f, 0.95f, 0.55f, 0.8f);
    c.setShadow(glow);
    c.setStrokeStyle(FillStyle.solid(ColorF(0.85f, 1, 0.90f, 1)));
    c.setLineWidth(6);
    c.setLineCap(LineCap.round);
    c.stroke(shadowLine);
    c.restore();
    labelAt(r, "blur 14", PointF(48, 108));
    labelAt(r, getHardBlurLabel(), PointF(178, 108));
    labelAt(r, "stroke", PointF(110, 205));
  }

  /// "blur N" label of the hard shadow, cached until the blur changes.
  string getHardBlurLabel() {
    import std.conv : to;

    const int blur = tracker.getModel().hardShadowBlur;
    if (hardBlurText is null || hardBlurTextValue != blur) {
      hardBlurText = "blur " ~ blur.to!string;
      hardBlurTextValue = blur;
    }
    return hardBlurText;
  }

  // Section 9: the sample texture 1:1, tinted, src quadrant and 2x.
  void drawImages(Renderer r, in Widget w) {
    if (sampleImage is null) {
      labelAt(r, "sample.png failed to decode", PointF(8, 0));
      return;
    }
    if (sampleTexture is null) {
      sampleTexture = r.createTexture(sampleImage);
    }
    const ColorF opaque = ColorF(1, 1, 1, 1);
    const float w1 = sampleImage.getWidth();
    const float h1 = sampleImage.getHeight();
    labelAt(r, "1:1", PointF(8, 0));
    r.drawImage(sampleTexture, destAt(r, PointF(8, 16), w1, h1), opaque);
    labelAt(r, "tint 50%", PointF(88, 0));
    r.drawImage(
      sampleTexture, destAt(r, PointF(88, 16), w1, h1),
      ColorF(1, 1, 1, 0.5f)
    );
    labelAt(r, "src quadrant", PointF(168, 0));
    r.drawImageRegion(
      sampleTexture, destAt(r, PointF(168, 16), w1, h1),
      RectF(0, 0, w1 / 2, h1 / 2), opaque
    );
    labelAt(r, "2x", PointF(8, 88));
    r.drawImage(
      sampleTexture, destAt(r, PointF(8, 104), w1 * 2, h1 * 2), opaque
    );
    drawCanvasImages(r.getCanvas(), w1, h1);
    labelAt(r, "Canvas", PointF(150, 84));
    labelAt(r, "shadow+tint", PointF(196, 176));
  }

  // Section 9, right column: Canvas.drawImage transformed, clipped and
  // shadowed + tinted.
  void drawCanvasImages(Canvas c, float w1, float h1) {
    c.save();
    c.translate(PointF(176, 130));
    c.rotate(0.45f);
    c.scale(PointF(0.6f, 0.6f));
    c.drawImage(sampleTexture, RectF(-w1 / 2, -h1 / 2, w1, h1));
    c.restore();

    c.save();
    c.clip(imageClip);
    c.drawImage(sampleTexture, RectF(204, 96, w1, h1));
    c.restore();

    c.save();
    Shadow soft;
    soft.offset = PointF(4, 5);
    soft.blur = 8;
    soft.color = ColorF(0, 0, 0, 0.8f);
    c.setShadow(soft);
    c.drawImageTinted(
      sampleTexture, RectF(150, 170, 40, 40),
      ColorF(0.55f, 0.85f, 1.0f, 0.9f)
    );
    c.restore();
  }

  // Section 10: a cached offscreen drawing blitted with Canvas.drawImage.
  void drawOffscreen(Renderer r, in Widget w) {
    if (!syncOffscreen(r)) {
      labelAt(r, "render target unavailable", PointF(8, 0));
      return;
    }
    Texture t = offscreen.getTexture();
    auto c = r.getCanvas();
    labelAt(r, "1:1", PointF(8, 0));
    c.drawImage(t, RectF(8, 16, offscreenSize, offscreenSize));

    labelAt(r, "rotate", PointF(150, 0));
    c.save();
    c.translate(PointF(186, 70));
    c.rotate(tracker.getModel().rotation);
    c.drawImage(t, RectF(-40, -40, offscreenSize, offscreenSize));
    c.restore();

    labelAt(r, "small", PointF(8, 108));
    c.drawImage(t, RectF(8, 124, 32, 32));
    c.drawImageTinted(t, RectF(48, 124, 32, 32), ColorF(1, 1, 1, 0.5f));

    labelAt(r, "shadow 1.2x", PointF(130, 130));
    c.save();
    Shadow soft;
    soft.offset = PointF(5, 6);
    soft.blur = 10;
    soft.color = ColorF(0, 0, 0, 0.8f);
    c.setShadow(soft);
    c.drawImageRegion(t, pixelRect(offscreen), RectF(150, 140, 96, 96));
    c.restore();
    saveOffscreenIfRequested();
  }

  // Section 11: Pattern fills/strokes (repeat modes, transform, tint, RT).
  void drawPatterns(Renderer r, in Widget w) {
    if (sampleImage is null) {
      labelAt(r, "sample.png failed to decode", PointF(8, 0));
      return;
    }
    if (sampleTexture is null) {
      sampleTexture = r.createTexture(sampleImage);
    }
    auto c = r.getCanvas();
    drawPatternRepeats(r, c);
    drawPatternAnimAndStroke(r, c);
    if (syncOffscreen(r)) {
      drawRtPattern(r, c);
    }
  }

  void drawPatternRepeats(Renderer r, Canvas c) {
    // 1. repeat (0.4x) in a rounded rect with a soft drop shadow
    labelAt(r, "repeat", PointF(8, 0));
    c.save();
    Shadow soft;
    soft.offset = PointF(3, 4);
    soft.blur = 8;
    soft.color = ColorF(0, 0, 0, 0.7f);
    c.setShadow(soft);
    auto repPat = Pattern.fromTexture(sampleTexture, PatternRepeat.repeat)
      .withTransform(
        Transform2d.translation(PointF(8, 16))
          * Transform2d.scaling(PointF(0.4f, 0.4f))
      );
    c.setFillStyle(FillStyle.fromPattern(repPat));
    c.fill(patternTileRect);
    c.restore();

    // 2. repeatX strip and noRepeat single tile (0.5x)
    labelAt(r, "repeatX", PointF(142, 0));
    auto stripPat = Pattern.fromTexture(sampleTexture, PatternRepeat.repeatX)
      .withTransform(
        Transform2d.translation(PointF(142, 16))
          * Transform2d.scaling(PointF(0.5f, 0.5f))
      );
    c.setFillStyle(FillStyle.fromPattern(stripPat));
    c.fill(patternStripX);

    labelAt(r, "noRepeat", PointF(142, 56));
    auto oncePat = Pattern.fromTexture(sampleTexture, PatternRepeat.noRepeat)
      .withTransform(
        Transform2d.translation(PointF(142, 72))
          * Transform2d.scaling(PointF(0.5f, 0.5f))
      );
    c.setFillStyle(FillStyle.fromPattern(oncePat));
    c.fill(patternOnceRect);
    c.setStrokeStyle(FillStyle.solid(ColorF(0.45f, 0.50f, 0.58f, 0.6f)));
    c.setLineWidth(1);
    c.stroke(patternOnceRect);
  }

  void drawPatternAnimAndStroke(Renderer r, Canvas c) {
    // 3. animated rotated pattern with a blue-ish tint
    labelAt(r, "rot+tint", PointF(8, 98));
    const Transform2d rotXf = Transform2d.translation(PointF(46, 152))
      * Transform2d.rotation(tracker.getModel().rotation)
      * Transform2d.scaling(PointF(0.45f, 0.45f));
    auto rotPat = Pattern.fromTexture(sampleTexture, PatternRepeat.repeat)
      .withTransform(rotXf)
      .withTint(ColorF(0.60f, 0.85f, 1.0f, 1.0f));
    c.setFillStyle(FillStyle.fromPattern(rotPat));
    c.fill(patternRotCircle);

    // 4. pattern stroke along a wave
    labelAt(r, "stroke", PointF(8, 194));
    c.save();
    auto strokePat = Pattern.fromTexture(sampleTexture, PatternRepeat.repeat)
      .withTransform(Transform2d.scaling(PointF(0.35f, 0.35f)));
    c.setStrokeStyle(FillStyle.fromPattern(strokePat));
    c.setLineWidth(10);
    c.setLineCap(LineCap.round);
    c.stroke(patternStrokeWave);
    c.restore();
  }

  void drawRtPattern(Renderer r, Canvas c) {
    Texture rtTex = offscreen.getTexture();
    if (rtTex is null || rtTex.getWidth() <= 0 || rtTex.getHeight() <= 0) {
      return;
    }
    labelAt(r, "RT pattern", PointF(168, 118));
    const float sx = 32.0f / rtTex.getWidth();
    const float sy = 32.0f / rtTex.getHeight();
    auto rtPat = Pattern.fromTexture(rtTex, PatternRepeat.repeat)
      .withTransform(
        Transform2d.translation(PointF(168, 134))
          * Transform2d.scaling(PointF(sx, sy))
      );
    c.setFillStyle(FillStyle.fromPattern(rtPat));
    c.fill(patternRtRect);
  }

  // Section 12: alignment/baseline guides, rotation, gradient fill, outline
  // stroke, shadow and maxWidth squeezing.
  void drawText(Renderer r, in Widget w) {
    auto c = r.getCanvas();
    drawTextAlignments(c);
    drawTextEffects(c);
  }

  void drawTextAlignments(Canvas c) {
    c.save();
    c.setFontSpec(FontSpec(13.0f, null));
    // guide lines at the anchor
    c.setLineWidth(1);
    c.setStrokeStyle(FillStyle.solid(ColorF(0.95f, 0.45f, 0.45f, 0.7f)));
    c.stroke(textGuideV);
    c.stroke(textGuideH);
    c.setFillStyle(FillStyle.solid(ColorF(0.90f, 0.92f, 0.98f, 1)));
    static immutable TextAlign[3] aligns = [
      TextAlign.left, TextAlign.center, TextAlign.right,
    ];
    foreach (i, a; aligns) {
      c.setTextAlign(a);
      c.setTextBaseline(TextBaseline.alphabetic);
      c.fillText(textAlignNames[i], PointF(133, 18 + i * 16));
    }
    c.setTextAlign(TextAlign.left);
    static immutable TextBaseline[3] bases = [
      TextBaseline.top, TextBaseline.middle, TextBaseline.alphabetic,
    ];
    foreach (i, b; bases) {
      c.setTextBaseline(b);
      c.fillText(textBaseNames[i], PointF(8 + i * 40, 80));
    }
    c.setTextBaseline(TextBaseline.alphabetic);
    c.setDirection(TextDirection.rtl);
    c.setTextAlign(TextAlign.start);
    c.fillText("rtl start", PointF(258, 100));
    c.restore();
  }

  void drawTextEffects(Canvas c) {
    c.save();
    c.setFontSpec(FontSpec(22.0f, null));
    c.setTextBaseline(TextBaseline.middle);
    c.setTextAlign(TextAlign.center);

    // rotated text around its anchor
    c.save();
    c.translate(PointF(60, 160));
    c.rotate(tracker.getModel().rotation);
    c.setFillStyle(FillStyle.solid(ColorF(0.95f, 0.80f, 0.30f, 1)));
    c.fillText("Rotate", PointF(0, 0));
    c.restore();

    // gradient fill
    c.setFillStyle(textGradient);
    c.setFontSpec(FontSpec(26.0f, null));
    c.fillText("Gradient", PointF(190, 130));

    // outline-only stroked text, then filled text with a drop shadow
    c.save();
    c.setFontSpec(FontSpec(26.0f, null));
    c.setLineWidth(1.5f);
    c.setStrokeStyle(FillStyle.solid(ColorF(0.55f, 0.90f, 1.0f, 1)));
    c.strokeText("Stroke", PointF(60, 205));
    Shadow sh;
    sh.offset = PointF(3, 4);
    sh.blur = 5;
    sh.color = ColorF(0, 0, 0, 0.85f);
    c.setShadow(sh);
    c.setFillStyle(FillStyle.solid(ColorF(0.95f, 0.55f, 0.35f, 1)));
    c.fillText("Shadow", PointF(190, 170));
    c.restore();

    // maxWidth squeezes the text horizontally
    c.setFontSpec(FontSpec(16.0f, null));
    c.setFillStyle(FillStyle.solid(ColorF(0.60f, 0.95f, 0.60f, 1)));
    c.fillTextWithMaxWidth("maxWidth 60 squeezed", PointF(190, 210), 60);
    c.restore();
  }

  /**
   * Creates the render target or keeps it in sync with the display scale,
   * redrawing it when it is new or was reallocated.
   * Returns: false if no valid target is available.
   */
  bool syncOffscreen(Renderer r) {
    bool dirty = false;
    if (offscreen is null) {
      offscreen = r.createRenderTarget(offscreenSize, offscreenSize, true);
      if (offscreen is null) {
        return false;
      }
      dirty = true;
    } else {
      const int pw = offscreen.getPixelWidth();
      const int ph = offscreen.getPixelHeight();
      r.resizeRenderTarget(offscreen, offscreenSize, offscreenSize);
      dirty = pw != offscreen.getPixelWidth()
      || ph != offscreen.getPixelHeight();
    }
    if (!offscreen.isValid()) {
      return false;
    }
    if (dirty) {
      renderOffscreen(r);
    }
    return true;
  }

  /// Draws the gradient star, its stroke and a label into the target.
  void renderOffscreen(Renderer r) {
    r.beginTarget(offscreen, true);
    auto c = r.getCanvas();
    c.save();
    c.translate(PointF(40, 42));
    c.scale(PointF(0.62f, 0.62f));
    c.setFillStyle(offscreenFill);
    c.fill(star);
    c.setLineWidth(4);
    c.setLineJoin(LineJoin.round);
    c.setStrokeStyle(FillStyle.solid(ColorF(1, 1, 1, 0.9f)));
    c.stroke(star);
    c.restore();
    r.drawTextWithFont(
      "RT", PointF(31, 34), ColorF(0.10f, 0.10f, 0.20f, 1),
      r.font(14.0f, null)
    );
    r.endTarget();
  }

  /// Saves the target as a PNG once per new [P] request in the model.
  void saveOffscreenIfRequested() {
    import std.logger : errorf, infof;

    const uint serial = tracker.getModel().offscreenSaveSerial;
    if (serial == savedSerial) {
      return;
    }
    savedSerial = serial;
    const string path = tracker.getModel().offscreenSavePath;
    auto img = offscreen.toImage();
    if (img is null || !img.savePng(path)) {
      errorf("offscreen: failed to save %s", path);
      return;
    }
    infof("offscreen: saved %dx%d image to %s", img.getWidth(), img.getHeight(),
      path);
  }

  /// Whole texture of `rt` in pixels.
  static RectF pixelRect(RenderTarget rt) {
    return RectF(0, 0, rt.getPixelWidth(), rt.getPixelHeight());
  }

  /// Absolute logic rect of size `w` x `h` at canvas-local `pos`.
  static RectF destAt(Renderer r, PointF pos, float w, float h) {
    const PointF p = r.getCanvas().getTransform().apply(pos);
    return RectF(p.x, p.y, w, h);
  }

  /// Absolute logic position of the current canvas origin.
  static PointF origin(Canvas c) {
    return c.getTransform().apply(PointF(0, 0));
  }

  /// Draws `text` with the Renderer at canvas-local `pos`.
  static void labelAt(Renderer r, string text, PointF pos) {
    const Transform2d xf = r.getCanvas().getTransform();
    r.drawTextWithFont(
      text, xf.apply(pos), ColorF(0.80f, 0.85f, 0.92f, 1),
      r.font(13.0f, null)
    );
  }

  /// Status hints after the [I] hint.
  enum string statusTail = " | [P] Save offscreen PNG | [S] Shadow blur";
  /// Board behind the drawings, dark in all themes like their colors.
  enum boardColor = ColorF(0.13f, 0.15f, 0.18f, 1.0f);
  enum float cardWidth = 290;
  enum float cardHeight = 280;
  enum float cardGap = 20;
  enum float drawWidth = 266;
  enum float drawHeight = 232;
  /// Offscreen target size in logic units (square).
  enum float offscreenSize = 80;

  UiSystem ui;
  ModelTracker!CanvasPageModel tracker;
  ModelTracker!SwitcherModel slot7Tracker;
  Widget root;
  Widget slot7Switcher;
  Widget strokesWidget;
  Widget transformsWidget;
  Widget interopWidget;
  Widget shadowsWidget;
  Widget imagesWidget;
  Widget offscreenWidget;
  Widget patternsWidget;
  Widget textWidget;
  Widget[] sectionWidgets;
  Image sampleImage;
  Texture sampleTexture;
  /// Cached offscreen drawing (section 10), null until the first draw.
  RenderTarget offscreen;
  /// Last `offscreenSaveSerial` handled by the offscreen draw.
  uint savedSerial;
  /// Cached `getHardBlurLabel()` text and the blur it was built for.
  string hardBlurText;
  int hardBlurTextValue;
  Path2d curves;
  Path2d arcs;
  Path2d arcToPath;
  Path2d ellipsePath;
  Path2d roundRectPath;
  Path2d star;
  Path2d capLine;
  Path2d joinPath;
  Path2d sharpPath;
  Path2d dashLine;
  Path2d arrow;
  Path2d stripes;
  Path2d circle;
  Path2d wave;
  Path2d unitRect;
  Path2d clipCircle;
  Path2d nestedRect;
  Path2d nestedCircle;
  Path2d gradRect;
  Path2d gradCircle;
  Path2d shadowCard;
  Path2d shadowBadge;
  Path2d shadowLine;
  Path2d imageClip;
  Path2d patternTileRect;
  Path2d patternStripX;
  Path2d patternOnceRect;
  Path2d patternRotCircle;
  Path2d patternStrokeWave;
  Path2d patternRtRect;
  Path2d textGuideV;
  Path2d textGuideH;
  static immutable string[3] textAlignNames = [
    "left", "center", "right",
  ];
  static immutable string[3] textBaseNames = [
    "top", "mid", "alpha",
  ];
  FillStyle linearFill;
  FillStyle radialFill;
  FillStyle gradientStroke;
  FillStyle offscreenFill;
  FillStyle textGradient;
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto root = new Widget(ui.nextWidgetId());
  auto tracker = ModelTracker!CanvasPageModel(new CanvasPageModel());
  auto page = new CanvasPage(ui, root, tracker);
  assert(page.getRootWidget().getParent() is root);
  assert(page.getDrawWidgets().length == 12);
  foreach (w; page.getDrawWidgets()) {
    assert(w.components.customDraw !is null);
    assert(w.components.customDraw.drawFunc !is null);
  }
  assert(
    page.formatStatus()
      == "[Space] Pause animation | [I] Show offscreen"
      ~ " | [P] Save offscreen PNG | [S] Shadow blur"
  );

  // the sample PNG decodes once; slot 7 switcher selects images
  assert(page.getImage() !is null);
  assert(page.getImage().getWidth() == 64 && page.getImage().getHeight() == 64);
  const Widget imagesCard = page.imagesWidget.getParent();
  const Widget interopCard = page.interopWidget.getParent();
  const Widget offscreenCard = page.offscreenWidget.getParent();
  const Widget patternsCard = page.patternsWidget.getParent();
  const Widget textCard = page.textWidget.getParent();
  auto slot7Sw = page.slot7Switcher.components.switcher;
  assert(slot7Sw !is null);
  assert(slot7Sw.activeChild(page.slot7Switcher) is imagesCard);
  assert(imagesCard.rect == interopCard.rect);
  assert(offscreenCard.rect == interopCard.rect);
  assert(patternsCard.rect == interopCard.rect);
  assert(textCard.rect == interopCard.rect);
  // the top-left corner is red (orientation marker)
  const ubyte[] px = page.getImage().pixels;
  assert(px[0] > 200 && px[1] < 80 && px[2] < 80 && px[3] == 255);
  page.releaseGpuResources();

  // a model change marks the animated widgets dirty
  page.update();
  assert(!page.update());
  auto m = tracker.edit();
  m.rotation = 1.0f;
  tracker.commit(m);
  assert(page.update());
  assert(!page.update());

  // the slot 7 model value selects exactly one card
  m = tracker.edit();
  m.slot7 = CanvasSlot7.interop;
  tracker.commit(m);
  page.syncModels();
  assert(page.update());
  assert(slot7Sw.activeChild(page.slot7Switcher) is interopCard);
  assert(
    page.formatStatus() == "[Space] Pause animation | [I] Show images"
      ~ " | [P] Save offscreen PNG | [S] Shadow blur"
  );
  m = tracker.edit();
  m.slot7 = CanvasSlot7.offscreen;
  tracker.commit(m);
  page.syncModels();
  assert(page.update());
  assert(slot7Sw.activeChild(page.slot7Switcher) is offscreenCard);
  assert(
    page.formatStatus() == "[Space] Pause animation | [I] Show patterns"
      ~ " | [P] Save offscreen PNG | [S] Shadow blur"
  );
  m = tracker.edit();
  m.slot7 = CanvasSlot7.patterns;
  tracker.commit(m);
  page.syncModels();
  assert(page.update());
  assert(slot7Sw.activeChild(page.slot7Switcher) is patternsCard);
  assert(
    page.formatStatus() == "[Space] Pause animation | [I] Show text"
      ~ " | [P] Save offscreen PNG | [S] Shadow blur"
  );
  m = tracker.edit();
  m.slot7 = CanvasSlot7.text;
  tracker.commit(m);
  page.syncModels();
  assert(page.update());
  assert(slot7Sw.activeChild(page.slot7Switcher) is textCard);

  // the hard shadow label follows the model blur
  assert(page.getHardBlurLabel() == "blur 0");
  m = tracker.edit();
  m.hardShadowBlur = 12;
  tracker.commit(m);
  assert(page.update());
  assert(page.getHardBlurLabel() == "blur 12");
  assert(
    page.formatStatus() == "[Space] Pause animation | [I] Show interop"
      ~ " | [P] Save offscreen PNG | [S] Shadow blur"
  );
}
