module yguilib.widgets.internal.layout_content_size;

package(yguilib):
import std.typecons : Nullable;
import yguilib.render.renderer : Renderer;
import yguilib.render.font : Font;
import yguilib.render.render_types : PointF;
import yguilib.widgets.widget;
import yguilib.widgets.layout_comp;
import yguilib.widgets.drawing_comp;
import yguilib.widgets.internal.layout_axis : crossOuterSize,
  isOutOfFlow, mainOuterSize, wrapBaseMainOuterSize, wrapFitEpsilon;
import yguilib.widgets.internal.layout_dimension : clampDimension;
import yguilib.widgets.internal.text_label_cache : TextLayoutKey,
  textContentSize;
import yguilib.widgets.text_view_comp : TextViewComponent;

/// Returns border width if `borderComp` is non-null and visible, else 0.
/// `borderComp` may be null.
float borderWidthFromComponent(const Border borderComp) {
  import std.algorithm.comparison : max;
  if (borderComp !is null && borderComp.style != Border.Style.none) {
    return max(0.0f, borderComp.width);
  }
  return 0.0f;
}

/// Computes total horizontal and vertical padding + border inset.
/// `szComp` must not be null; `borderComp` may be null.
PointF calcPaddingAndBorder(
  const Size szComp,
  const Border borderComp
) {
  assert(szComp !is null);
  const float borderWidth = borderWidthFromComponent(borderComp);
  const float borderExtra = borderWidth * 2.0f;
  return PointF(
    szComp.padding.left + szComp.padding.right + borderExtra,
    szComp.padding.top + szComp.padding.bottom + borderExtra
  );
}

/// Computes intrinsic content size for `w`.
/// `r` may be null (text measurement yields (0, 0) when null).
PointF calcContentSize(Widget w, Renderer r) {
  if (w.components.scrollableArea !is null) {
    foreach (child; w.getChildren()) {
      if (child.visible && !isOutOfFlow(child)) {
        return PointF(child.rect.width, child.rect.height);
      }
    }
  }

  if (auto sw = w.components.switcher) {
    if (sw.sizeToLargest) {
      return calcLargestChildSize(w);
    }
  }

  FlexContainer flexComp = w.components.flexContainer;
  if (flexComp !is null) {
    const Nullable!PointF res = tryCalcFlexContentSize(w, flexComp);
    if (!res.isNull) {
      return res.get();
    }
  } else {
    const Nullable!PointF res = tryCalcChildrenBoundingBox(w);
    if (!res.isNull) {
      return res.get();
    }
  }

  float availableWidth = 0.0f;
  float availableHeight = 0.0f;

  if (w.components.size !is null) {
    const Size sz = w.components.size;
    const PointF padBorder = calcPaddingAndBorder(sz, w.components.border);
    availableWidth = availableTextExtent(
      sz.width, sz.minWidth, sz.maxWidth, padBorder.x
    );
    availableHeight = availableTextExtent(
      sz.height, sz.minHeight, sz.maxHeight, padBorder.y
    );
  }

  if (auto view = w.components.textView) {
    const bool fitWidth = view.fitContent && w.components.size !is null &&
      w.components.size.width.mode == SizingMode.auto_;
    return textViewContentSize(view, r, availableWidth, fitWidth);
  }

  PointF textSz = calcTextContentSize(
    w.components.textLabel,
    r,
    availableWidth,
    availableHeight
  );
  const TextLabel label = w.components.textLabel;
  if (label !is null && label.sizeCaptions.length > 0) {
    textSz.x = widestCaption(label, r, label.sizeCaptions, textSz.x);
  }
  return textSz;
}

/**
 * Size of the text of `view` wrapped to `availableWidth` (0 = not wrapped).
 * The width is `availableWidth`, or with `fitWidth` that of the widest row,
 * at most a positive `availableWidth`. `r` may be null (yields (0, 0) unless
 * `view` has a `measurer`).
 */
PointF textViewContentSize(
  TextViewComponent view,
  Renderer r,
  float availableWidth,
  bool fitWidth
) {
  import std.algorithm.comparison : min;
  import std.math.rounding : ceil;

  const rows = view.rowsFromWidth(r, availableWidth);
  if (rows.length == 0) {
    return PointF(0.0f, 0.0f);
  }
  float width = availableWidth;
  if (fitWidth) {
    width = ceil(view.widestRowWidth(r, rows));
    if (availableWidth > 0.0f) {
      width = min(width, availableWidth);
    }
  }
  return PointF(width, rows.length * view.rowStep(r));
}

/// Largest outer width and height among the in-flow children of `w`,
/// visible or not.
PointF calcLargestChildSize(const Widget w) {
  import std.algorithm.comparison : max;
  PointF size = PointF(0.0f, 0.0f);
  foreach (child; w.getChildren()) {
    if (!isOutOfFlow(child)) {
      size.x = max(size.x, crossOuterSize(child, false));
      size.y = max(size.y, mainOuterSize(child, false));
    }
  }
  return size;
}

/// Width of the widest of `captions` in the font of `tl`, at least
/// `minWidth`, rounded up so that the widest one is not ellipsized.
/// `tl` and `r` may be null (returns `minWidth`).
float widestCaption(
  const TextLabel tl,
  Renderer r,
  const string[] captions,
  float minWidth
) {
  import std.algorithm.comparison : max;
  import std.math.rounding : ceil;
  Font font = (tl is null || r is null)
    ? null : r.font(tl.fontSize, tl.font);
  if (font is null) {
    return minWidth;
  }
  float width = minWidth;
  foreach (caption; captions) {
    width = max(width, r.measureTextWithFont(caption, font).x);
  }
  return ceil(width);
}

/// Computes intrinsic content size of a flex container's visible flow children.
Nullable!PointF tryCalcFlexContentSize(
  const Widget w,
  const FlexContainer flexComp
) {
  import std.algorithm.comparison : max;
  if (w.getChildren().length == 0) {
    return Nullable!PointF.init;
  }

  const bool isRow = flexComp.direction == FlexDirection.row;
  if (flexComp.wrap == FlexWrap.wrap) {
    const Nullable!float availMain = availableFlexMainExtent(w, isRow);
    if (!availMain.isNull) {
      return tryCalcWrappedFlexContentSize(w, flexComp, availMain.get());
    }
  }

  size_t visibleCount = 0;
  float mainSum = 0.0f;
  float crossMax = 0.0f;

  foreach (child; w.getChildren()) {
    if (!child.visible || isOutOfFlow(child)) {
      continue;
    }
    const float mainDim = mainOuterSize(child, isRow);
    const float crossDim = crossOuterSize(child, isRow);
    mainSum += mainDim;
    crossMax = max(crossMax, crossDim);
    visibleCount++;
  }

  if (visibleCount == 0) {
    return Nullable!PointF.init;
  }

  if (visibleCount > 1) {
    mainSum += flexComp.gap * (visibleCount - 1);
  }

  const PointF size = isRow
    ? PointF(mainSum, crossMax)
    : PointF(crossMax, mainSum);
  return Nullable!PointF(size);
}

/// Computes content size of a wrapping flex container constrained to
/// `availMainExtent` along its main axis.
Nullable!PointF tryCalcWrappedFlexContentSize(
  const Widget w,
  const FlexContainer flexComp,
  float availMainExtent
) {
  import std.algorithm.comparison : max;
  if (w.getChildren().length == 0) {
    return Nullable!PointF.init;
  }

  const bool isRow = flexComp.direction == FlexDirection.row;
  const float gap = flexComp.gap;
  const float crossGap = flexComp.effectiveCrossGap();

  size_t lineCount = 0;
  size_t lineItems = 0;
  float lineMain = 0.0f;
  float lineCross = 0.0f;
  float maxLineMain = 0.0f;
  float totalCross = 0.0f;

  foreach (child; w.getChildren()) {
    if (!child.visible || isOutOfFlow(child)) {
      continue;
    }
    const float itemMain = wrapBaseMainOuterSize(child, isRow);
    const float itemCross = crossOuterSize(child, isRow);

    if (lineItems == 0) {
      lineMain = itemMain;
      lineCross = itemCross;
      lineItems = 1;
    } else if (lineMain + gap + itemMain <= availMainExtent + wrapFitEpsilon) {
      lineMain += gap + itemMain;
      lineCross = max(lineCross, itemCross);
      lineItems++;
    } else {
      maxLineMain = max(maxLineMain, lineMain);
      totalCross += lineCross;
      lineCount++;
      lineMain = itemMain;
      lineCross = itemCross;
      lineItems = 1;
    }
  }

  if (lineItems == 0) {
    return Nullable!PointF.init;
  }

  maxLineMain = max(maxLineMain, lineMain);
  totalCross += lineCross;
  lineCount++;

  if (lineCount > 1) {
    totalCross += crossGap * (lineCount - 1);
  }

  const PointF size = isRow
    ? PointF(maxLineMain, totalCross)
    : PointF(totalCross, maxLineMain);
  return Nullable!PointF(size);
}

/// Computes bounding box of visible in-flow children including margins.
Nullable!PointF tryCalcChildrenBoundingBox(const Widget w) {
  if (w.getChildren().length == 0) {
    return Nullable!PointF.init;
  }

  size_t visibleCount = 0;
  PointF boundingSize = PointF(0.0f, 0.0f);
  foreach (child; w.getChildren()) {
    if (!child.visible || isOutOfFlow(child)) {
      continue;
    }
    import std.algorithm.comparison : max;
    const Size csz = child.components.size;
    const float mr = csz !is null ? csz.margin.right : 0.0f;
    const float mb = csz !is null ? csz.margin.bottom : 0.0f;
    boundingSize.x = max(boundingSize.x, child.rect.x + child.rect.width + mr);
    boundingSize.y = max(boundingSize.y, child.rect.y + child.rect.height + mb);
    visibleCount++;
  }

  if (visibleCount == 0) {
    return Nullable!PointF.init;
  }

  return Nullable!PointF(boundingSize);
}

/// Measures and caches text content size for `tl`.
/// `tl` and `r` may be null (returns (0, 0)).
PointF calcTextContentSize(
  TextLabel tl,
  Renderer r,
  float availableWidth,
  float availableHeight
) {
  if (tl is null || r is null || tl.caption.length == 0) {
    return PointF(0.0f, 0.0f);
  }

  Font font = r.font(tl.fontSize, tl.font);
  if (font is null) {
    return PointF(0.0f, 0.0f);
  }

  TextLayoutKey key;
  key.withSize(availableWidth, availableHeight)
    .withCaption(tl.caption)
    .withFont(font)
    .withMultiline(tl.multiline)
    .withEllipsis(tl.overflowEllipsis);

  return textContentSize(tl.contentSizeCache, r, font, key);
}

private:

Nullable!float availableFlexMainExtent(const Widget w, bool isRow) {
  import std.algorithm.comparison : max;
  import std.typecons : nullable;
  const Size sz = w.components.size;
  if (sz is null) {
    return Nullable!float.init;
  }
  const PointF padBorder = calcPaddingAndBorder(sz, w.components.border);
  const Dimension dim = isRow ? sz.width : sz.height;
  const float minVal = isRow ? sz.minWidth : sz.minHeight;
  const float maxVal = isRow ? sz.maxWidth : sz.maxHeight;
  const float pb = isRow ? padBorder.x : padBorder.y;

  if (dim.mode == SizingMode.fixed) {
    const float clamped = clampDimension(dim.value, minVal, maxVal);
    return nullable(max(0.0f, clamped - pb));
  }
  if (maxVal < float.infinity && maxVal > 0.0f) {
    return nullable(max(0.0f, maxVal - pb));
  }
  return Nullable!float.init;
}

float availableTextExtent(
  const Dimension dim,
  float minVal,
  float maxVal,
  float padBorder
) {
  import std.algorithm.comparison : max;
  if (dim.mode == SizingMode.fixed) {
    const float clamped = clampDimension(dim.value, minVal, maxVal);
    return max(0.0f, clamped - padBorder);
  }
  if (maxVal < float.infinity && maxVal > 0.0f) {
    return max(0.0f, maxVal - padBorder);
  }
  return 0.0f;
}

unittest {
  import yguilib.render.render_types : ColorF, RectF;
  import yguilib.widgets.scroll_comp : ScrollableArea;
  import yguilib.widgets.test_fixture : WidgetFixture;

  // borderWidthFromComponent
  assert(borderWidthFromComponent(null) == 0.0f);
  auto bNone = new Border(ColorF(1, 1, 1, 1), 5.0f, Border.Style.none);
  assert(borderWidthFromComponent(bNone) == 0.0f);
  auto bRect = Border.rect(ColorF(1, 1, 1, 1), 3.0f);
  assert(borderWidthFromComponent(bRect) == 3.0f);

  // calcPaddingAndBorder
  auto sz = new Size;
  sz.padding = Insets(2, 4, 6, 8);
  assert(calcPaddingAndBorder(sz, bRect) == PointF(18.0f, 14.0f));

  auto fix = new WidgetFixture();

  // tryCalcChildrenBoundingBox includes child margins
  auto boxParent = fix.makeRootWithRect(RectF(0, 0, 0, 0));
  auto c1 = fix.makeChildWithRect(boxParent, RectF(10, 5, 40, 20));
  auto c1Sz = new Size;
  c1Sz.margin = Insets(1, 6, 8, 2); // right=6, bottom=8
  c1.components.size = c1Sz;
  const auto bbox = tryCalcChildrenBoundingBox(boxParent);
  assert(!bbox.isNull);
  assert(bbox.get() == PointF(56.0f, 33.0f));

  // calcContentSize prefers ScrollableArea child
  auto scrollParent = fix.makeRootWithRect(RectF(0, 0, 100, 100));
  scrollParent.components.scrollableArea = new ScrollableArea();
  fix.makeChildWithRect(scrollParent, RectF(0, 0, 250, 180));
  assert(calcContentSize(scrollParent, null) == PointF(250.0f, 180.0f));

  // calcContentSize with TextLabel caches result in contentSizeCache
  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.window : Window;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_layout_content_size");
  win.create();
  scope(exit) win.destroy();

  auto r = new Renderer(320, 240, 1.0f);
  scope(exit) r.destroy();

  auto textWidget = fix.makeRootWithRect(RectF(0, 0, 0, 0));
  auto textSz = new Size;
  textSz.width = Dimension(0, SizingMode.auto_);
  textSz.height = Dimension(0, SizingMode.auto_);
  textWidget.components.size = textSz;
  auto tl = new TextLabel("Cached", ColorF(1, 1, 1, 1));
  textWidget.components.textLabel = tl;

  const PointF measured = calcContentSize(textWidget, r);
  assert(measured.x > 0.0f);
  assert(tl.contentSizeCache.valid);
  assert(tl.contentSizeCache.size == measured);
}

// Wrapped flex content size with fixed width and finite maxWidth
unittest {
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto parent = fix.makeRootWithRect(RectF(0, 0, 0, 0));
  auto fc = FlexContainer.row(10.0f)
    .withWrap(FlexWrap.wrap)
    .withCrossGap(8.0f);
  parent.components.flexContainer = fc;

  auto sz = new Size();
  sz.width = Dimension(200.0f, SizingMode.fixed);
  sz.height = Dimension(0.0f, SizingMode.auto_);
  sz.padding = Insets.vh(4.0f, 10.0f); // availW = 200 - 20 = 180
  parent.components.size = sz;

  // Row 1: 80 + 10 + 80 = 170 <= 180 (height 30)
  // Row 2: 80 (height 40)
  fix.makeChildWithRect(parent, RectF(0, 0, 80, 20));
  fix.makeChildWithRect(parent, RectF(0, 0, 80, 30));
  fix.makeChildWithRect(parent, RectF(0, 0, 80, 40));

  const auto content = tryCalcFlexContentSize(parent, fc);
  assert(!content.isNull);
  assert(content.get() == PointF(170.0f, 78.0f)); // 30 + 8 + 40

  // Auto width + maxWidth=200 gives same wrapped result
  sz.width = Dimension(0.0f, SizingMode.auto_);
  sz.maxWidth = 200.0f;
  const auto maxContent = tryCalcFlexContentSize(parent, fc);
  assert(!maxContent.isNull);
  assert(maxContent.get() == PointF(170.0f, 78.0f));
}

// Text view sizing: fixed width, fitted width and its cap.
unittest {
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.test_fixture : WidgetFixture;

  auto fix = new WidgetFixture();
  auto w = fix.makeRootWithRect(RectF(0, 0, 0, 0));
  auto sz = new Size;
  sz.width = Dimension(0.0f, SizingMode.auto_);
  sz.height = Dimension(0.0f, SizingMode.auto_);
  w.components.size = sz;
  auto view = new TextViewComponent();
  view.measurer = (string s) => s.length * 10.0f;
  view.setText("ab cd ef\ngh");
  w.components.textView = view;

  // Without `fitContent` an auto width stays 0 and nothing wraps.
  assert(calcContentSize(w, null) == PointF(0.0f, 40.0f));

  view.fitContent = true;
  assert(calcContentSize(w, null) == PointF(80.0f, 40.0f));
  sz.maxWidth = 70.0f;
  assert(calcContentSize(w, null) == PointF(50.0f, 60.0f));
  // The fitted width gives the same rows as the cap.
  assert(view.rowsFromWidth(null, 50.0f).length == 3);
  sz.padding = Insets.all(5.0f);
  assert(calcContentSize(w, null) == PointF(50.0f, 60.0f));

  view.wrap = false;
  assert(calcContentSize(w, null) == PointF(60.0f, 40.0f));

  view.wrap = true;
  sz.width = Dimension(40.0f, SizingMode.fixed);
  assert(calcContentSize(w, null) == PointF(30.0f, 80.0f));

  view.setText("");
  assert(calcContentSize(w, null) == PointF(0.0f, 0.0f));
}
