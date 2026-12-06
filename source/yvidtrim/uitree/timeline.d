/**
 * Timeline scrub bar combining `ScrollbarBuilder` with `[In, Out]` marker
 * range and tick overlay rendering.
 */
module yvidtrim.uitree.timeline;

import yvidtrim.uitree.mainview : registerLegacyEventNames;
import yguilib.common : WidgetColors;
import yguilib.controls.scrollbars : ScrollbarBuilder, ScrollbarModel,
  ScrollbarStyle, ScrollbarTrackClick, ScrollbarWidgetView,
  scrollbarWidgetViewName;
import yguilib.model : ModelTracker;
import yguilib.render : Renderer;
import yguilib.render.canvas : Canvas;
import yguilib.render.canvas.path2d : Path2d;
import yguilib.render.canvas.types : FillStyle;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.layout_components : Anchor, FlexDirection, Size;

/// View event emitted when the timeline scrubber changes position (ms).
enum timelineSeekEvent = "yvidtrimTimelineSeek";

/// View event emitted when thumb dragging starts (`1`) or ends (`0`).
enum timelineDragEvent = "yvidtrimTimelineDrag";

/// Mutable marker and position state drawn by the timeline `CustomDraw` layer.
final class TimelineState {
  long durationUs;
  long markInUs;
  long markOutUs;
  long posUs;
}

/// Constructed widget handles for the timeline scrub bar.
struct TimelineWidgets {
  Widget root;
  Widget scrollbar;
  Widget markerOverlay;
  TimelineState state;
}

/**
 * Builds a full-width 28 px timeline scrub bar with a `Scrollbar` child and a
 * pass-through `CustomDraw` overlay painting the `[In, Out]` range highlight
 * and In/Out ticks aligned with the scrollbar track.
 *
 * `parent` is `@nullable` for isolated headless unit tests.
 */
TimelineWidgets buildTimelineBar(
  UiSystem ui,
  Widget parent,
  ref ModelTracker!ScrollbarModel sbTracker
) {
  assert(ui !is null, "UiSystem must not be null");
  registerLegacyEventNames(ui.events());

  auto root = WidgetBuilder.make(ui)
    .parent(parent)
    .name("timelineBar")
    .rect(RectF(0, 0, 1280, 28))
    .fractionWidth(1.0f)
    .fixedHeight(28.0f)
    .bg(ColorF(0.08f, 0.09f, 0.12f, 1.0f))
    .build();

  ScrollbarBuilder sb;
  Widget scrollbar = sb
    .name("timelineScrollbar")
    .modelTracker(sbTracker)
    .event(timelineSeekEvent)
    .dragEvent(timelineDragEvent)
    .direction(FlexDirection.row)
    .thickness(28.0f)
    .style(makeTimelineScrollbarStyle())
    .build(ui, root, RectF(0, 0, 1280, 28), ui);
  attachFillAnchors(scrollbar);

  Widget track = findScrollbarTrack(ui, scrollbar);
  auto state = new TimelineState();
  auto drawPath = new Path2d();

  auto markerOverlay = WidgetBuilder.make(ui)
    .parent(root)
    .name("timelineMarkerOverlay")
    .rect(RectF(0, 0, 1280, 28))
    .autoSize()
    .anchorLeft(0.0f)
    .anchorTop(0.0f)
    .anchorRight(0.0f)
    .anchorBottom(0.0f)
    .onDraw((Renderer r, in Widget w) {
      drawTimelineMarkers(r, w, track, state, drawPath);
    })
    .build();

  return TimelineWidgets(root, scrollbar, markerOverlay, state);
}

/**
 * Creates the timeline `ScrollbarModel` in milliseconds for a clip of
 * `durationUs` with frames of `frameDurationUs` (step; `< 1000` steps 1 ms).
 * Track clicks jump the thumb to the click and scrub while held.
 */
ScrollbarModel makeTimelineScrollbarModel(
  long durationUs,
  long frameDurationUs
) {
  const long maxMs = durationUs > 0 ? durationUs / 1000 : 0;
  const long visMs = maxMs > 40 ? maxMs / 40 : 1;
  const long stepMs = frameDurationUs >= 1000 ? frameDurationUs / 1000 : 1;
  return new ScrollbarModel()
    .withRange(0, maxMs)
    .withValue(0)
    .withVisibleSize(visMs)
    .withStepSize(stepMs)
    .withTrackClick(ScrollbarTrackClick.jump);
}

private:

ScrollbarStyle makeTimelineScrollbarStyle() {
  ScrollbarStyle style;
  style.thickness = 28.0f;
  style.arrowButtonSize = 24.0f;
  style.gap = 2.0f;
  style.trackPadding = 2.0f;
  style.minThumbSize = 14.0f;
  style.cornerRadius = 3.0f;
  style.thumbCornerRadius = 2.0f;
  style.trackBg = ColorF(0.10f, 0.12f, 0.16f, 1.0f);
  style.trackBorder = ColorF(0.22f, 0.25f, 0.32f, 1.0f);
  style.thumb = WidgetColors(
    ColorF(0.36f, 0.54f, 0.80f, 0.85f),
    ColorF(0.55f, 0.72f, 0.96f, 0.95f),
    ColorF(1.0f, 1.0f, 1.0f, 1.0f)
  );
  style.thumbDrag = WidgetColors(
    ColorF(0.46f, 0.68f, 0.96f, 0.95f),
    ColorF(0.70f, 0.86f, 1.0f, 1.0f),
    ColorF(1.0f, 1.0f, 1.0f, 1.0f)
  );
  return style;
}

void attachFillAnchors(Widget scrollbar) {
  assert(scrollbar !is null, "scrollbar must not be null");
  auto anc = new Anchor();
  anc.left = 0.0f;
  anc.top = 0.0f;
  anc.right = 0.0f;
  anc.bottom = 0.0f;
  scrollbar.components.anchor = anc;
  scrollbar.components.size = Size.autoSize();
  scrollbar.update(WidgetUpdateScope.layout);
}

Widget findScrollbarTrack(UiSystem ui, Widget scrollbar) {
  if (auto sbv = cast(ScrollbarWidgetView)
      ui.widgetViews.findByName(scrollbarWidgetViewName)) {
    Widget t = sbv.track(scrollbar);
    if (t !is null) {
      return t;
    }
  }
  foreach (child; scrollbar.children) {
    if (child.name == "timelineScrollbarTrack") {
      return child;
    }
  }
  return null;
}

RectF resolveTrackRect(in Widget overlay, const Widget track) {
  if (track !is null) {
    const RectF tr = track.rect;
    const RectF ca = track.contentArea();
    if (ca.width > 0.0f && ca.height > 0.0f) {
      return RectF(tr.x + ca.x, tr.y + ca.y, ca.width, ca.height);
    }
  }
  return overlay.contentArea();
}

void drawTimelineMarkers(
  Renderer r,
  in Widget overlay,
  const Widget track,
  const TimelineState state,
  Path2d drawPath
) {
  import std.algorithm.comparison : clamp;

  if (r is null || state is null || drawPath is null || state.durationUs <= 0) {
    return;
  }
  Canvas c = r.canvas();
  if (c is null) {
    return;
  }
  const RectF area = resolveTrackRect(overlay, track);
  if (area.width < 2.0f || area.height <= 0.0f) {
    return;
  }

  const double dur = cast(double) state.durationUs;
  const double inRatio = clamp(cast(double) state.markInUs / dur, 0.0, 1.0);
  const double outRatio = clamp(cast(double) state.markOutUs / dur, 0.0, 1.0);
  const float xIn = area.x + cast(float)(inRatio * area.width);
  const float xOut = area.x + cast(float)(outRatio * area.width);

  if (xOut > xIn) {
    drawPath.clear();
    drawPath.rect(RectF(xIn, area.y, xOut - xIn, area.height));
    c.fillStyle(FillStyle.solid(ColorF(0.22f, 0.65f, 0.85f, 0.28f)));
    c.fill(drawPath);
  }

  const float maxTickX = area.x + area.width - 2.0f;
  const float inX = clamp(xIn - 1.0f, area.x, maxTickX);
  drawMarkerTick(c, drawPath, inX, area.y, area.height,
    ColorF(0.18f, 0.90f, 0.72f, 0.95f));

  const float outX = clamp(xOut - 1.0f, area.x, maxTickX);
  drawMarkerTick(c, drawPath, outX, area.y, area.height,
    ColorF(0.98f, 0.65f, 0.20f, 0.95f));
}

void drawMarkerTick(
  Canvas c,
  Path2d drawPath,
  float x,
  float y,
  float h,
  ColorF color
) {
  drawPath.clear();
  drawPath.rect(RectF(x, y, 2.0f, h));
  c.fillStyle(FillStyle.solid(color));
  c.fill(drawPath);
}

unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widget.layout_components : SizingMode;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  auto sbTracker = ModelTracker!ScrollbarModel(
    new ScrollbarModel().withRange(0, 60_000).withValue(0)
  );

  auto tw = buildTimelineBar(ui, null, sbTracker);
  assert(tw.root !is null);
  assert(tw.scrollbar !is null);
  assert(tw.markerOverlay !is null);
  assert(tw.state !is null);

  assert(tw.root.name == "timelineBar");
  assert(tw.root.components.size !is null);
  assert(tw.root.components.size.width.mode == SizingMode.fraction);
  assert(tw.root.components.size.height.mode == SizingMode.fixed);
  assert(tw.root.components.size.height.value == 28.0f);

  assert(!tw.markerOverlay.handleInput);
  assert(tw.markerOverlay.components.customDraw !is null);
  assert(tw.markerOverlay.components.anchor !is null);

  void verifyAllNamed(Widget w) {
    assert(w.name.length > 0, "Widget missing name");
    foreach (child; w.children) {
      verifyAllNamed(child);
    }
  }
  verifyAllNamed(tw.root);
}

// Timeline model: ms range, step and jump-mode track clicks.
unittest {
  auto m = makeTimelineScrollbarModel(60_000_000, 40_000);
  assert(m.min == 0);
  assert(m.max == 60_000);
  assert(m.value == 0);
  assert(m.visibleSize == 1_500);
  assert(m.stepSize == 40);
  assert(m.trackClick == ScrollbarTrackClick.jump);

  auto empty = makeTimelineScrollbarModel(0, 0);
  assert(empty.max == 0);
  assert(empty.visibleSize == 1);
  assert(empty.stepSize == 1);
  assert(empty.trackClick == ScrollbarTrackClick.jump);
}
