module yguilib.widgets.internal.layout_system;

package(yguilib):
import std.array : Appender;
import yguilib.internal.allochelpers : SmallBuffer;
import yguilib.render.renderer : Renderer;
import yguilib.render.render_types : PointF, RectF;
import yguilib.widgets.widget;
import yguilib.widgets.layout_comp;
import yguilib.widgets.system : SystemPhase, TwoPassWidgetSystem,
  WidgetSystem, WidgetSystemContext;
import yguilib.widgets.visible : VisibleWidget, VisibleWidgets;
import yguilib.widgets.internal.layout_axis : crossOuterSize,
  isOutOfFlow;
import yguilib.widgets.internal.layout_dimension : computeDimension,
  DimensionParams;
import yguilib.widgets.internal.layout_content_size : calcContentSize,
  calcPaddingAndBorder, tryCalcWrappedFlexContentSize;
import yguilib.widgets.internal.layout_flex : alignChildCrossAxis,
  arrangeMainAxis, breakFlexLines, calcContentRect, computeJustifyOffsets,
  FlexLine, JustifyOffsets, JustifyParams, resolveFractionSizes,
  updateFlexChildTextHeight, updateWrappedFlexCrossSize;
import yguilib.widgets.internal.layout_anchor : handleAnchorComp;

final class LayoutSystem : TwoPassWidgetSystem {
  this() nothrow @safe {
  }

  override int getPriority() const nothrow @safe {
    return layoutSystemPriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.layout;
  }

  override void layout(ref WidgetSystemContext ctx) {
    if (ctx.root is null || !ctx.root.visible ||
        ctx.unclippedWidgets.length == 0) {
      return;
    }
    runTwoPass(ctx.unclippedWidgets, ctx);

    // Re-measure auto-height flex parents after wrapped text changes child
    // heights during root-to-leaf flex layout.
    foreach_reverse (ref vw; ctx.unclippedWidgets) {
      Widget w = vw.widget;
      if (w is null || w.components.flexContainer is null ||
          hasVirtListAncestor(w)) {
        continue;
      }
      const Size szComp = w.components.size;
      if (szComp is null || szComp.height.mode != SizingMode.auto_) {
        continue;
      }
      const Anchor anchor = w.components.anchor;
      if (anchor !is null && !anchor.top.isNull && !anchor.bottom.isNull) {
        continue;
      }
      const float prevHeight = w.rect.height;
      const FlexContainer fc = w.components.flexContainer;
      PointF contentSize;
      if (fc.wrap == FlexWrap.wrap && fc.direction == FlexDirection.row) {
        const auto wrapped = tryCalcWrappedFlexContentSize(
          w, fc, calcContentRect(w).width
        );
        contentSize = wrapped.isNull
          ? calcContentSize(w, ctx.renderer)
          : wrapped.get();
      } else {
        contentSize = calcContentSize(w, ctx.renderer);
      }
      const PointF padBorder = calcPaddingAndBorder(
        szComp, w.components.border
      );
      DimensionParams hp;
      hp.withDim(szComp.height)
        .withCurrentVal(w.rect.height)
        .withContentDim(contentSize.y)
        .withPadBorder(padBorder.y)
        .withMinVal(szComp.minHeight)
        .withMaxVal(szComp.maxHeight);
      w.rect.height = computeDimension(hp);
      if (w.rect.height != prevHeight && anchor !is null) {
        handleAnchorComp(w);
      }
    }
  }

  override void processLeafToRoot(
    ref VisibleWidget vw,
    ref WidgetSystemContext ctx
  ) {
    if (hasVirtListAncestor(vw.widget)) {
      return;
    }
    if (sizesToLargest(vw.widget)) {
      measureHiddenChildren(vw.widget, ctx.renderer);
    }
    handleSizeCompForVisible(vw, ctx.renderer);
  }

  override void processRootToLeaf(
    ref VisibleWidget vw,
    ref WidgetSystemContext ctx
  ) {
    if (hasVirtListAncestor(vw.widget)) {
      return;
    }
    handleAnchorCompForVisible(vw);
    if (vw.widget !is null &&
        vw.widget.components.flexContainer !is null &&
        vw.widget.components.flexContainer.wrap == FlexWrap.wrap) {
      const RectF before = vw.widget.rect;
      updateWrappedFlexCrossSize(vw.widget);
      if (vw.widget.rect != before && vw.widget.components.anchor !is null) {
        handleAnchorComp(vw.widget);
      }
    }
    handleFlexContainerCompForVisible(vw, ctx.renderer);
  }

  /// expects visibleWidgets to include clipped children as well
  void layoutTree(Widget root, Renderer r, VisibleWidgets visibleWidgets) {
    assert(root !is null);
    assert(r !is null);
    assert(visibleWidgets !is null);

    if (!root.visible || visibleWidgets.length == 0) {
      return;
    }

    oldRectBuf.clear();
    foreach (ref vw; visibleWidgets) {
      oldRectBuf ~= vw.widget.rect;
    }
    const RectF[] oldRects = oldRectBuf[];

    WidgetSystemContext ctx;
    ctx.root = root;
    ctx.renderer = r;
    ctx.unclippedWidgets = visibleWidgets;
    layout(ctx);

    // Mark dirty if rect changed, and reset layoutDirty
    foreach (size_t i, ref vw; visibleWidgets) {
      if (vw.widget.rect != oldRects[i]) {
        vw.widget.setDirty(true);
      }
      vw.widget.setLayoutDirty(false);
    }
    root.setLayoutDirty(false);
  }

package(yguilib):
  static void handleSizeCompForVisible(VisibleWidget vw, Renderer r) {
    handleSizeComp(vw.widget, r);
  }

  static void handleSizeComp(Widget w, Renderer r) {
    Size szComp = w.components.size;
    if (szComp is null) {
      return;
    }

    PointF contentSize;
    if (szComp.width.mode == SizingMode.auto_ ||
        szComp.height.mode == SizingMode.auto_) {
      contentSize = calcContentSize(w, r);
    }

    const PointF padBorder = calcPaddingAndBorder(szComp, w.components.border);

    DimensionParams wp;
    wp.withDim(szComp.width)
      .withCurrentVal(w.rect.width)
      .withContentDim(contentSize.x)
      .withPadBorder(padBorder.x)
      .withMinVal(szComp.minWidth)
      .withMaxVal(szComp.maxWidth);
    w.rect.width = computeDimension(wp);

    DimensionParams hp;
    hp.withDim(szComp.height)
      .withCurrentVal(w.rect.height)
      .withContentDim(contentSize.y)
      .withPadBorder(padBorder.y)
      .withMinVal(szComp.minHeight)
      .withMaxVal(szComp.maxHeight);
    w.rect.height = computeDimension(hp);
  }

  static void handleAnchorCompForVisible(VisibleWidget vw) {
    handleAnchorComp(vw.widget);
  }

  static void handleAnchorComp(Widget w) {
    .handleAnchorComp(w);
  }

  /// Arranges children for a visible widget's flex container component.
  void handleFlexContainerCompForVisible(VisibleWidget vw, Renderer r) {
    handleFlexContainerComp(vw.widget, r);
  }

  /// Arranges children of a flex container widget according to flexbox rules.
  void handleFlexContainerComp(Widget w, Renderer r) {
    if (w is null) {
      return;
    }
    FlexContainer flexComp = w.components.flexContainer;
    if (flexComp is null || w.getChildren().length == 0) {
      return;
    }

    Widget[] visibleChildren = collectVisibleFlexChildren(w);
    if (visibleChildren.length == 0) {
      clearChildBuf();
      return;
    }

    const bool isRow = flexComp.direction == FlexDirection.row;
    const RectF contentRect = calcContentRect(w);
    if (flexComp.wrap == FlexWrap.wrap) {
      handleWrappedFlexContainer(visibleChildren, flexComp, contentRect, r);
      clearChildBuf();
      return;
    }

    const float contentMainPos = isRow ? contentRect.x : contentRect.y;
    const float contentMainExtent = isRow ? contentRect.width :
      contentRect.height;
    const float contentCrossPos = isRow ? contentRect.y : contentRect.x;
    const float contentCrossExtent = isRow ? contentRect.height :
      contentRect.width;

    FlexCrossParams crossParams;
    crossParams.withIsRow(isRow)
      .withAlignItems(flexComp.alignItems)
      .withCrossBounds(contentCrossPos, contentCrossExtent);

    if (!isRow && flexComp.alignItems == AlignItems.stretch) {
      // Stretch column child widths and re-measure height-for-width children
      // before fraction heights are distributed.
      updateFlexChildrenCrossAndText(visibleChildren, crossParams, r);
      resolveFractionSizes(
        visibleChildren,
        isRow,
        contentMainExtent,
        flexComp.gap
      );
    } else {
      resolveFractionSizes(
        visibleChildren,
        isRow,
        contentMainExtent,
        flexComp.gap
      );
      updateFlexChildrenCrossAndText(visibleChildren, crossParams, r);
    }

    JustifyParams jp;
    jp.withJustify(flexComp.justify)
      .withChildren(visibleChildren)
      .withIsRow(isRow)
      .withMainBounds(contentMainPos, contentMainExtent)
      .withGap(flexComp.gap);
    const JustifyOffsets offsets = computeJustifyOffsets(jp);

    arrangeMainAxis(
      visibleChildren, isRow, offsets.startOffset, offsets.gapBetween
    );

    // Column with AlignItems.stretch already aligned cross axis above.
    if (isRow || flexComp.alignItems != AlignItems.stretch) {
      foreach (child; visibleChildren) {
        alignChildCrossAxis(
          child, isRow, flexComp.alignItems, contentCrossPos, contentCrossExtent
        );
      }
    }
    clearChildBuf();
  }

private:
  static bool sizesToLargest(const Widget w) nothrow @safe {
    const sw = w.components.switcher;
    return sw !is null && sw.sizeToLargest;
  }

  /// Sizes the hidden children of `w`, which are not in the collected
  /// widget list. `r` may be null.
  static void measureHiddenChildren(Widget w, Renderer r) {
    foreach (child; w.getChildren()) {
      if (!child.visible) {
        measureSubtree(child, r);
      }
    }
  }

  /// Post-order size pass over a hidden subtree. Clears the layout dirty
  /// flags, which would otherwise stop later changes from propagating to
  /// the visible ancestors. `r` may be null.
  static void measureSubtree(Widget w, Renderer r) {
    if (w.components.virtList is null) {
      const bool allChildren = sizesToLargest(w);
      foreach (child; w.getChildren()) {
        if (allChildren || child.visible) {
          measureSubtree(child, r);
        }
      }
    }
    handleSizeComp(w, r);
    w.setLayoutDirty(false);
  }

  static bool hasVirtListAncestor(Widget w) nothrow @safe {
    Widget p = w is null ? null : w.getParent();
    while (p !is null) {
      if (p.components.virtList !is null) {
        return true;
      }
      p = p.getParent();
    }
    return false;
  }

  Appender!(Widget[]) childBuf;
  Appender!(RectF[]) oldRectBuf;

  struct FlexCrossParams {
    bool isRow;
    AlignItems alignItems = AlignItems.stretch;
    float contentCrossPos = 0.0f;
    float contentCrossExtent = 0.0f;

    ref FlexCrossParams withIsRow(bool isRow) return {
      this.isRow = isRow;
      return this;
    }

    ref FlexCrossParams withAlignItems(AlignItems alignItems) return {
      this.alignItems = alignItems;
      return this;
    }

    ref FlexCrossParams withCrossBounds(float pos, float extent) return {
      this.contentCrossPos = pos;
      this.contentCrossExtent = extent;
      return this;
    }
  }

  Widget[] collectVisibleFlexChildren(Widget w) {
    clearChildBuf();
    foreach (child; w.getChildren()) {
      if (child.visible && !isOutOfFlow(child)) {
        childBuf ~= child;
      }
    }
    return childBuf[];
  }

  void clearChildBuf() {
    foreach (ref elem; childBuf.data) {
      elem = null;
    }
    childBuf.clear();
  }

  static void updateFlexChildrenCrossAndText(
    Widget[] visibleChildren,
    in FlexCrossParams params,
    Renderer r
  ) {
    if (params.isRow) {
      foreach (child; visibleChildren) {
        const Size sz = child.components.size;
        if (sz !is null && sz.width.mode == SizingMode.fraction) {
          if (r !is null) {
            updateFlexChildTextHeight(child, r);
          }
          updateWrappedFlexCrossSize(child);
        }
      }
    } else if (params.alignItems == AlignItems.stretch) {
      foreach (child; visibleChildren) {
        alignChildCrossAxis(
          child, params.isRow, params.alignItems,
          params.contentCrossPos, params.contentCrossExtent
        );
        if (r !is null) {
          updateFlexChildTextHeight(child, r);
        }
        updateWrappedFlexCrossSize(child);
      }
    }
  }

  static void handleWrappedFlexContainer(
    Widget[] visibleChildren,
    const FlexContainer flexComp,
    RectF contentRect,
    Renderer r
  ) {
    import std.algorithm.comparison : max;

    const bool isRow = flexComp.direction == FlexDirection.row;
    const float contentMainPos = isRow ? contentRect.x : contentRect.y;
    const float contentMainExtent = isRow ? contentRect.width :
      contentRect.height;
    const float contentCrossPos = isRow ? contentRect.y : contentRect.x;
    const float crossGap = flexComp.effectiveCrossGap();

    SmallBuffer!(FlexLine, 16) lines;
    breakFlexLines(
      visibleChildren, isRow, contentMainExtent, flexComp.gap, lines
    );

    float currentCrossPos = contentCrossPos;
    foreach (line; lines[]) {
      Widget[] lineChildren = visibleChildren[line.start .. line.end];
      resolveFractionSizes(
        lineChildren, isRow, contentMainExtent, flexComp.gap
      );
      if (isRow) {
        foreach (child; lineChildren) {
          const Size sz = child.components.size;
          if (sz !is null && sz.width.mode == SizingMode.fraction) {
            if (r !is null) {
              updateFlexChildTextHeight(child, r);
            }
            updateWrappedFlexCrossSize(child);
          }
        }
      }

      float lineCross = 0.0f;
      foreach (child; lineChildren) {
        lineCross = max(lineCross, crossOuterSize(child, isRow));
      }

      JustifyParams jp;
      jp.withJustify(flexComp.justify)
        .withChildren(lineChildren)
        .withIsRow(isRow)
        .withMainBounds(contentMainPos, contentMainExtent)
        .withGap(flexComp.gap);
      const JustifyOffsets offsets = computeJustifyOffsets(jp);

      arrangeMainAxis(
        lineChildren, isRow, offsets.startOffset, offsets.gapBetween
      );
      foreach (child; lineChildren) {
        alignChildCrossAxis(
          child, isRow, flexComp.alignItems, currentCrossPos, lineCross
        );
      }
      currentCrossPos += lineCross + crossGap;
    }
  }
}

// Fixed sizing and null Size component handling
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem;
  auto w = fix.makeRootWithRect(RectF(10, 10, 50, 50));

  // No Size component -> rect remains untouched
  ls.handleSizeComp(w, null);
  assert(w.rect.width == 50);
  assert(w.rect.height == 50);

  // Fixed sizing
  auto sz = new Size;
  sz.width = Dimension(120, SizingMode.fixed);
  sz.height = Dimension(80, SizingMode.fixed);
  w.components.size = sz;

  ls.handleSizeComp(w, null);
  assert(w.rect.width == 120);
  assert(w.rect.height == 80);
}

// Auto sizing with padding and border
unittest {
  import yguilib.render.render_types : ColorF;
  import yguilib.widgets.drawing_comp : Border;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem;
  auto w = fix.makeRootWithRect(RectF(0, 0, 0, 0));

  auto sz = new Size;
  sz.width = Dimension(0, SizingMode.auto_);
  sz.height = Dimension(0, SizingMode.auto_);
  sz.padding = Insets(5, 10, 15, 20); // top=5, right=10, bottom=15, left=20
  w.components.size = sz;

  auto border = Border.rect(ColorF(1, 0, 0, 1), 3.0f);
  w.components.border = border;

  // Horizontal: padding (20+10) + border (3*2) = 36
  // Vertical: padding (5+15) + border (3*2) = 26
  ls.handleSizeComp(w, null);
  assert(w.rect.width == 36);
  assert(w.rect.height == 26);

  // Border.Style.none should not contribute to size
  border.style = Border.Style.none;
  ls.handleSizeComp(w, null);
  assert(w.rect.width == 30);
  assert(w.rect.height == 20);
}

// Min and max constraints and fraction initial sizing
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem;
  auto w = fix.makeRootWithRect(RectF(0, 0, 0, 0));

  auto sz = new Size;
  sz.width = Dimension(20, SizingMode.fixed);
  sz.height = Dimension(200, SizingMode.fixed);
  sz.minWidth = 50;
  sz.maxWidth = 100;
  sz.minHeight = 50;
  sz.maxHeight = 100;
  w.components.size = sz;

  // Clamped by minWidth (20 -> 50) and maxHeight (200 -> 100)
  ls.handleSizeComp(w, null);
  assert(w.rect.width == 50);
  assert(w.rect.height == 100);

  // Fraction mode sets initial size to minWidth / minHeight
  sz.width = Dimension(1, SizingMode.fraction);
  sz.height = Dimension(1, SizingMode.fraction);
  sz.minWidth = 40;
  sz.minHeight = 60;
  sz.maxWidth = 200;
  sz.maxHeight = 200;
  ls.handleSizeComp(w, null);
  assert(w.rect.width == 40);
  assert(w.rect.height == 60);

  // If minWidth > maxWidth, minWidth takes precedence
  sz.width = Dimension(80, SizingMode.fixed);
  sz.minWidth = 120;
  sz.maxWidth = 100;
  ls.handleSizeComp(w, null);
  assert(w.rect.width == 120);
}

// FlexContainer children intrinsic size calculation (row, column, gaps)
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem;
  auto parent = fix.makeRootWithRect(RectF(0, 0, 0, 0));

  auto parentSz = new Size;
  parentSz.width = Dimension(0, SizingMode.auto_);
  parentSz.height = Dimension(0, SizingMode.auto_);
  parent.components.size = parentSz;

  auto flex = new FlexContainer;
  flex.direction = FlexDirection.row;
  flex.gap = 10;
  parent.components.flexContainer = flex;

  auto c1 = fix.makeChildWithRect(parent, RectF(0, 0, 40, 25));
  auto c2 = fix.makeChildWithRect(parent, RectF(0, 0, 60, 35));
  auto cHidden = fix.makeChildWithRect(parent, RectF(0, 0, 100, 100));
  cHidden.visible = false;

  // Row: width = 40 + 60 + 10 = 110, height = max(25, 35) = 35
  ls.handleSizeComp(parent, null);
  assert(parent.rect.width == 110);
  assert(parent.rect.height == 35);

  // Column: width = max(40, 60) = 60, height = 25 + 35 + 10 = 70
  flex.direction = FlexDirection.column;
  ls.handleSizeComp(parent, null);
  assert(parent.rect.width == 60);
  assert(parent.rect.height == 70);
}

// Non-flex container with children: bounding box
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem;
  auto parent = fix.makeRootWithRect(RectF(0, 0, 0, 0));

  auto sz = new Size;
  sz.width = Dimension(0, SizingMode.auto_);
  sz.height = Dimension(0, SizingMode.auto_);
  parent.components.size = sz;

  // right=50, bottom=25
  auto c1 = fix.makeChildWithRect(parent, RectF(10, 5, 40, 20));
  // right=80, bottom=45
  auto c2 = fix.makeChildWithRect(parent, RectF(20, 15, 60, 30));

  ls.handleSizeComp(parent, null);
  assert(parent.rect.width == 80);
  assert(parent.rect.height == 45);
}

// TextLabel measurement and layoutTree bottom-up flow
unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.render.render_types : ColorF;
  import yguilib.widgets.drawing_comp : TextLabel;
  import yguilib.window : Window;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.test_fixture : WidgetFixture;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_layout_text");
  win.create();
  scope(exit) win.destroy();

  auto r = new Renderer(320, 240, 1.0f);
  scope(exit) r.destroy();

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem;
  auto collector = new VisibleWidgetsCollector;

  auto labelWidget = fix.makeRootWithRect(RectF(0, 0, 10, 10));
  auto labelSz = new Size;
  labelSz.width = Dimension(0, SizingMode.auto_);
  labelSz.height = Dimension(0, SizingMode.auto_);
  labelSz.padding = Insets(2, 4, 2, 4);
  labelWidget.components.size = labelSz;
  labelWidget.components.textLabel = new TextLabel("Test", ColorF(1, 1, 1, 1));

  PointF textDims = r.measureTextWithFont("Test", null);
  assert(textDims.x > 0);
  assert(textDims.y > 0);

  auto visible = collector.collectVisibleWithRenderer(labelWidget, r, true);
  ls.layoutTree(labelWidget, r, visible);

  assert(labelWidget.rect.width == textDims.x + 8);
  assert(labelWidget.rect.height == textDims.y + 4);

  // Test TextLabel with custom fontSize (24pt)
  auto bigLabelWidget = fix.makeRootWithRect(RectF(0, 0, 10, 10));
  auto bigLabelSz = new Size;
  bigLabelSz.width = Dimension(0, SizingMode.auto_);
  bigLabelSz.height = Dimension(0, SizingMode.auto_);
  bigLabelSz.padding = Insets(2, 4, 2, 4);
  bigLabelWidget.components.size = bigLabelSz;
  bigLabelWidget.components.textLabel =
    new TextLabel("Test", ColorF(1, 1, 1, 1));
  bigLabelWidget.components.textLabel.fontSize = 24.0f;

  PointF bigTextDims = r.measureTextWithFontName("Test", 24.0f, null);
  assert(bigTextDims.x > textDims.x);
  assert(bigTextDims.y > textDims.y);

  auto bigVisible = collector.collectVisibleWithRenderer(
    bigLabelWidget, r, true
  );
  ls.layoutTree(bigLabelWidget, r, bigVisible);

  assert(labelWidget.rect.width == textDims.x + 8);
  assert(bigLabelWidget.rect.width == bigTextDims.x + 8);
  assert(bigLabelWidget.rect.height == bigTextDims.y + 4);
}

// Anchored widget inside flex container is out-of-flow
unittest {
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem;
  auto parent = fix.makeRootWithRect(RectF(0, 0, 200, 100));

  auto flex = new FlexContainer;
  flex.direction = FlexDirection.row;
  flex.gap = 10;
  parent.components.flexContainer = flex;

  // Regular flex children
  auto c1 = fix.makeChildWithRect(parent, RectF(0, 0, 40, 20));
  auto c2 = fix.makeChildWithRect(parent, RectF(0, 0, 50, 20));

  // Anchored child positioned at bottom-right
  auto anchorChild = fix.makeChildWithRect(parent, RectF(0, 0, 30, 30));
  auto a = new Anchor;
  a.right = 0.0f;
  a.bottom = 0.0f;
  anchorChild.components.anchor = a;

  ls.handleAnchorComp(anchorChild);
  ls.handleFlexContainerComp(parent, null);

  // Flex children are laid out sequentially along main axis ignoring
  // the out-of-flow anchorChild.
  assert(c1.rect.x == 0);
  assert(c2.rect.x == 50); // 40 + gap 10

  // Anchored child is at bottom-right of parent
  assert(anchorChild.rect.x == 170); // 200 - 30
  assert(anchorChild.rect.y == 70);  // 100 - 30
}

// Multiline TextLabel auto-height layout
unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.render.render_types : ColorF;
  import yguilib.widgets.drawing_comp : TextLabel;
  import yguilib.window : Window;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.test_fixture : WidgetFixture;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_layout_multiline");
  win.create();
  scope(exit) win.destroy();

  auto r = new Renderer(320, 240, 1.0f);
  scope(exit) r.destroy();

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem;
  auto collector = new VisibleWidgetsCollector;

  // Single line TextLabel with newline when multiline is false
  auto sWidget = fix.makeRootWithRect(RectF(0, 0, 10, 10));
  auto sSize = new Size;
  sSize.width = Dimension(0, SizingMode.auto_);
  sSize.height = Dimension(0, SizingMode.auto_);
  sWidget.components.size = sSize;
  sWidget.components.textLabel = new TextLabel(
    "Hello\r\nWorld",
    ColorF(1, 1, 1, 1)
  );

  auto sVisible = collector.collectVisibleWithRenderer(sWidget, r, true);
  ls.layoutTree(sWidget, r, sVisible);
  PointF expectedSingle = r.measureTextWithFont("Hello World", null);
  assert(sWidget.rect.width == expectedSingle.x);
  assert(sWidget.rect.height == expectedSingle.y);

  // Multiline TextLabel with explicit breaks
  auto mWidget = fix.makeRootWithRect(RectF(0, 0, 10, 10));
  auto mSize = new Size;
  mSize.width = Dimension(0, SizingMode.auto_);
  mSize.height = Dimension(0, SizingMode.auto_);
  mWidget.components.size = mSize;
  auto mLabel = new TextLabel("Line 1\nLine 2", ColorF(1, 1, 1, 1));
  mLabel.multiline = true;
  mWidget.components.textLabel = mLabel;

  auto mVisible = collector.collectVisibleWithRenderer(mWidget, r, true);
  ls.layoutTree(mWidget, r, mVisible);
  assert(mWidget.rect.height > expectedSingle.y);

  // Multiline TextLabel with fixed width and auto height (wrapping)
  auto wrapWidget = fix.makeRootWithRect(RectF(0, 0, 10, 10));
  auto wrapSize = new Size;
  float line1W = r.measureTextWithFont("Word one word two", null).x;
  wrapSize.width = Dimension(line1W + 5.0f, SizingMode.fixed);
  wrapSize.height = Dimension(0, SizingMode.auto_);
  wrapWidget.components.size = wrapSize;
  auto wrapLabel = new TextLabel(
    "Word one word two word three word four",
    ColorF(1, 1, 1, 1)
  );
  wrapLabel.multiline = true;
  wrapWidget.components.textLabel = wrapLabel;

  auto wrapVisible = collector.collectVisibleWithRenderer(wrapWidget, r, true);
  ls.layoutTree(wrapWidget, r, wrapVisible);
  assert(wrapWidget.rect.width == line1W + 5.0f);
  assert(wrapWidget.rect.height > expectedSingle.y);
}

// TextLabel with Size.maxWidth under SizingMode.auto_ and flex column stretch
unittest {
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.render.render_types : ColorF;
  import yguilib.widgets.drawing_comp : TextLabel;
  import yguilib.window : Window;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.test_fixture : WidgetFixture;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_layout_max_width");
  win.create();
  scope(exit) win.destroy();

  auto r = new Renderer(320, 240, 1.0f);
  scope(exit) r.destroy();

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem;
  auto collector = new VisibleWidgetsCollector;

  // Single-line with Size.maxWidth and ellipsis
  auto singleW = fix.makeRootWithRect(RectF(0, 0, 10, 10));
  auto singleSz = new Size;
  singleSz.width = Dimension(0, SizingMode.auto_);
  singleSz.height = Dimension(0, SizingMode.auto_);
  const float fullW = r.measureTextWithFont(
    "A very long text that must truncate", null
  ).x;
  singleSz.maxWidth = fullW * 0.5f;
  singleW.components.size = singleSz;
  auto singleLabel = new TextLabel(
    "A very long text that must truncate",
    ColorF(1, 1, 1, 1)
  );
  singleLabel.overflowEllipsis = true;
  singleW.components.textLabel = singleLabel;

  auto singleVis = collector.collectVisibleWithRenderer(singleW, r, true);
  ls.layoutTree(singleW, r, singleVis);
  assert(singleW.rect.width <= singleSz.maxWidth);

  // Multiline with Size.maxWidth and auto width/height
  auto multiW = fix.makeRootWithRect(RectF(0, 0, 10, 10));
  auto multiSz = new Size;
  multiSz.width = Dimension(0, SizingMode.auto_);
  multiSz.height = Dimension(0, SizingMode.auto_);
  const float twoWordsW = r.measureTextWithFont("Word one word two", null).x;
  multiSz.maxWidth = twoWordsW + 5.0f;
  multiW.components.size = multiSz;
  auto multiLabel = new TextLabel(
    "Word one word two word three word four",
    ColorF(1, 1, 1, 1)
  );
  multiLabel.multiline = true;
  multiW.components.textLabel = multiLabel;

  auto multiVis = collector.collectVisibleWithRenderer(multiW, r, true);
  ls.layoutTree(multiW, r, multiVis);
  assert(multiW.rect.width <= multiSz.maxWidth);
  const float singleH = r.measureTextWithFont("Word", null).y;
  assert(multiW.rect.height > singleH);

  // Flex column with stretch and multiline text child
  auto colParent = fix.makeRootWithRect(RectF(0, 0, twoWordsW + 10.0f, 300));
  auto colSz = new Size;
  colSz.width = Dimension(twoWordsW + 10.0f, SizingMode.fixed);
  colSz.height = Dimension(300, SizingMode.fixed);
  colParent.components.size = colSz;

  auto flex = new FlexContainer;
  flex.direction = FlexDirection.column;
  flex.alignItems = AlignItems.stretch;
  flex.gap = 5.0f;
  colParent.components.flexContainer = flex;

  auto textChild = fix.makeChildWithRect(colParent, RectF(0, 0, 10, 10));
  auto textSz = new Size;
  textSz.width = Dimension(0, SizingMode.auto_);
  textSz.height = Dimension(0, SizingMode.auto_);
  textChild.components.size = textSz;
  auto label = new TextLabel(
    "Word one word two word three word four",
    ColorF(1, 1, 1, 1)
  );
  label.multiline = true;
  textChild.components.textLabel = label;

  auto secondChild = fix.makeChildWithRect(colParent, RectF(0, 0, 10, 20));
  auto secondSz = new Size;
  secondSz.width = Dimension(0, SizingMode.auto_);
  secondSz.height = Dimension(20, SizingMode.fixed);
  secondChild.components.size = secondSz;

  auto colVis = collector.collectVisibleWithRenderer(colParent, r, true);
  ls.layoutTree(colParent, r, colVis);

  assert(textChild.rect.width == twoWordsW + 10.0f);
  assert(textChild.rect.height > singleH);
  // secondChild must be below textChild, without overlap!
  assert(secondChild.rect.y >= textChild.rect.height + 5.0f);
}

// Verifies LayoutSystem priority and phases.
unittest {
  auto ls = new LayoutSystem();
  assert(ls.getPriority() == WidgetSystem.layoutSystemPriority);
  assert(ls.getPhases() == SystemPhase.layout);
}

// Dual-anchored auto-size flex container keeps full stretched height.
unittest {
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem();
  auto collector = new VisibleWidgetsCollector();

  auto root = fix.makeRootWithRect(RectF(0, 0, 1280, 720));

  auto backdrop = fix.makeChildWithRect(root, RectF(0, 0, 1280, 720));
  auto bSz = new Size();
  bSz.width = Dimension(0, SizingMode.auto_);
  bSz.height = Dimension(0, SizingMode.auto_);
  backdrop.components.size = bSz;

  auto anchor = new Anchor();
  anchor.left = 0.0f;
  anchor.top = 0.0f;
  anchor.right = 0.0f;
  anchor.bottom = 0.0f;
  backdrop.components.anchor = anchor;

  auto flex = new FlexContainer();
  flex.direction = FlexDirection.column;
  flex.justify = JustifyContent.center;
  flex.alignItems = AlignItems.center;
  backdrop.components.flexContainer = flex;

  auto card = fix.makeChildWithRect(backdrop, RectF(0, 0, 640, 480));
  auto cSz = new Size();
  cSz.width = Dimension(640, SizingMode.fixed);
  cSz.height = Dimension(480, SizingMode.fixed);
  card.components.size = cSz;

  auto vis = collector.collectVisibleWithViewport(root, 1280, 720, true);
  WidgetSystemContext ctx;
  ctx.root = root;
  ctx.unclippedWidgets = vis;
  ls.layout(ctx);

  assert(backdrop.rect == RectF(0, 0, 1280, 720));
  assert(card.rect == RectF(320, 120, 640, 480));

  // Verify resize updates both backdrop and centered card.
  root.rect = RectF(0, 0, 1600, 900);
  vis = collector.collectVisibleWithViewport(root, 1600, 900, true);
  ctx.unclippedWidgets = vis;
  ls.layout(ctx);

  assert(backdrop.rect == RectF(0, 0, 1600, 900));
  assert(card.rect == RectF(480, 210, 640, 480));
}

// Wrapping row inside flexColumn grows height and resizes fraction sibling
unittest {
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem();
  auto collector = new VisibleWidgetsCollector();

  auto root = fix.makeRootWithRect(RectF(0, 0, 220, 300));
  auto rootSz = Size.fixed(220, 300);
  root.components.size = rootSz;
  root.components.flexContainer = FlexContainer.column(0.0f)
    .withAlign(AlignItems.stretch);

  auto mainArea = fix.makeChildWithRect(root, RectF(0, 0, 0, 0));
  mainArea.components.size = Size.fraction(1.0f, 1.0f);

  auto wrapBar = fix.makeChildWithRect(root, RectF(0, 0, 0, 0));
  auto barSz = new Size();
  barSz.width = Dimension(1.0f, SizingMode.fraction);
  barSz.height = Dimension(0.0f, SizingMode.auto_);
  barSz.padding = Insets.vh(4.0f, 10.0f); // innerW = 220 - 20 = 200
  wrapBar.components.size = barSz;
  wrapBar.components.flexContainer = FlexContainer.row(10.0f)
    .withWrap(FlexWrap.wrap)
    .withJustify(JustifyContent.center)
    .withAlign(AlignItems.center);

  // 3 items x 80px + 2 gaps x 10px = 260 > 200 -> 2 rows:
  // Row 1: 2 items (170px), Row 2: 1 item (80px)
  // Bar height: 4 + 28 + 10 + 28 + 4 = 74
  Widget[3] btns;
  foreach (i; 0 .. 3) {
    btns[i] = fix.makeChildWithRect(wrapBar, RectF(0, 0, 80, 28));
    btns[i].components.size = Size.fixed(80, 28);
  }

  auto vis = collector.collectVisibleWithViewport(root, 220, 300, true);
  WidgetSystemContext ctx;
  ctx.root = root;
  ctx.unclippedWidgets = vis;
  ls.layout(ctx);

  assert(wrapBar.rect.width == 220);
  assert(wrapBar.rect.height == 74);
  assert(mainArea.rect.height == 226); // 300 - 74
  assert(wrapBar.rect.y == 226);
  assert(btns[0].rect.y == 4);
  assert(btns[1].rect.y == 4);
  assert(btns[2].rect.y == 42); // 4 + 28 + 10

  // Widen root to 300 -> all 3 fit on 1 row -> bar height = 4 + 28 + 4 = 36
  rootSz.width = Dimension(300, SizingMode.fixed);
  root.rect.width = 300;
  vis = collector.collectVisibleWithViewport(root, 300, 300, true);
  ctx.unclippedWidgets = vis;
  ls.layout(ctx);

  assert(wrapBar.rect.width == 300);
  assert(wrapBar.rect.height == 36);
  assert(mainArea.rect.height == 264); // 300 - 36
  assert(wrapBar.rect.y == 264);
  assert(btns[0].rect.y == 4 && btns[1].rect.y == 4 && btns[2].rect.y == 4);
}

// Dual-anchored wrapping row grows auto height based on anchored width
unittest {
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem();
  auto collector = new VisibleWidgetsCollector();

  auto root = fix.makeRootWithRect(RectF(0, 0, 200, 200));
  auto bar = fix.makeChildWithRect(root, RectF(0, 0, 0, 0));
  bar.components.size = Size.autoSize();
  bar.components.anchor = new Anchor()
    .withLeft(10.0f)
    .withRight(10.0f)
    .withBottom(5.0f);
  bar.components.flexContainer = FlexContainer.row(10.0f)
    .withWrap(FlexWrap.wrap)
    .withAlign(AlignItems.start);

  // Anchored width = 180; 2 x 100 wraps into 2 rows -> height = 20 + 10 + 20
  auto c1 = fix.makeChildWithRect(bar, RectF(0, 0, 100, 20));
  c1.components.size = Size.fixed(100, 20);
  auto c2 = fix.makeChildWithRect(bar, RectF(0, 0, 100, 20));
  c2.components.size = Size.fixed(100, 20);

  auto vis = collector.collectVisibleWithViewport(root, 200, 200, true);
  WidgetSystemContext ctx;
  ctx.root = root;
  ctx.unclippedWidgets = vis;
  ls.layout(ctx);

  assert(bar.rect.width == 180);
  assert(bar.rect.height == 50);
  assert(bar.rect.y == 145); // 200 - 5 - 50
  assert(c1.rect == RectF(0, 0, 100, 20));
  assert(c2.rect == RectF(0, 30, 100, 20));
}


// A sizeToLargest switcher keeps the size of its largest child, hidden ones
// included, and follows changes made inside a hidden child.
unittest {
  import yguilib.model : ModelTracker;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.switcher_comp : SwitcherComponent, SwitcherModel;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto ls = new LayoutSystem();
  auto collector = new VisibleWidgetsCollector();

  auto root = fix.makeRootWithRect(RectF(0, 0, 400, 400));
  auto box = fix.makeChildWithRect(root, RectF(0, 0, 0, 0));
  box.components.size = Size.autoSize();
  box.components.flexContainer = FlexContainer.column(0.0f);
  auto tracker = ModelTracker!SwitcherModel(new SwitcherModel());
  auto sw = new SwitcherComponent(ModelTracker!SwitcherModel.from(tracker));
  box.components.switcher = sw;

  auto shown = fix.makeChildWithRect(box, RectF(0, 0, 100, 30));
  shown.components.size = Size.fixed(100, 30);
  auto hidden = fix.makeChildWithRect(box, RectF(0, 0, 0, 0));
  hidden.components.size = Size.autoSize();
  hidden.components.flexContainer = FlexContainer.column(0.0f);
  auto item = fix.makeChildWithRect(hidden, RectF(0, 0, 150, 80));
  item.components.size = Size.fixed(150, 80);
  hidden.visible = false;

  // layout() without a renderer, then clear the flags as layoutTree does.
  void relayout() {
    auto visible = collector.collectVisibleWithViewport(root, 400, 400, true);
    WidgetSystemContext ctx;
    ctx.root = root;
    ctx.unclippedWidgets = visible;
    ls.layout(ctx);
    foreach (ref vw; visible) {
      vw.widget.setLayoutDirty(false);
    }
  }

  relayout();
  assert(box.rect.width == 100 && box.rect.height == 30);

  sw.sizeToLargest = true;
  relayout();
  assert(box.rect.width == 150 && box.rect.height == 80);
  assert(!root.isTreeLayoutDirty());

  // Growing content of the hidden child reaches the visible ancestors.
  item.components.size = Size.fixed(150, 120);
  item.update(WidgetUpdateScope.layout);
  assert(root.isTreeLayoutDirty());
  relayout();
  assert(box.rect.height == 120);
}
