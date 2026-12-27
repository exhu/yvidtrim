/**
 * Timeline scrub bar combining `ScrollbarBuilder` with `[In, Out]` marker
 * range, tick and playhead arrow overlay rendering.
 */
module yvidtrim.uitree.timeline;

import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.style : ScrollbarStyle;
import yguilib.theme : ColorRole, ThemeColor, ThemeModel;
import yguilib.controls.options : SizeOptions;
import yguilib.controls.scrollbars : ScrollbarBuilder, ScrollbarModel,
  ScrollbarTrackClick, ScrollbarWidgetView, scrollbarWidgetViewName;
import yguilib.events.event_id : EventId;
import yguilib.model_store : ModelHandle;
import yguilib.render.renderer : Renderer;
import yguilib.render.canvas : Canvas;
import yguilib.render.path2d : Path2d;
import yguilib.render.canvas_types : FillStyle;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.layout_comp : Anchor, FlexDirection, Size;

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
 * pass-through `CustomDraw` overlay painting the `[In, Out]` range highlight,
 * In/Out ticks and the playhead arrow. All of them use the scale of the
 * thumb centre, so the arrow marks the middle of the thumb.
 *
 * `parent` is `@nullable` for isolated headless unit tests.
 */
TimelineWidgets buildTimelineBar(
  UiSystem ui,
  Widget parent,
  ModelHandle!ScrollbarModel sbHandle,
  EventId seekEvent,
  EventId dragEvent
) {
  assert(ui !is null, "UiSystem must not be null");

  auto root = WidgetBuilder.make(ui)
    .parent(parent)
    .name("timelineBar")
    .attachId("timelineBar")
    .rect(RectF(0, 0, 1280, 28))
    .fractionWidth(1.0f)
    .fixedHeight(28.0f)
    .bg(ThemeColor.fromRole(ColorRole.surface))
    .build();

  ScrollbarBuilder sb;
  Widget scrollbar = sb
    .name("timelineScrollbar")
    .modelHandle(sbHandle)
    .event(seekEvent)
    .dragEvent(dragEvent)
    .direction(FlexDirection.row)
    .thickness(28.0f)
    .style(makeTimelineScrollbarStyle())
    .sizing(SizeOptions.autoSize())
    .build(ui, root, RectF(0, 0, 1280, 28));
  attachFillAnchors(scrollbar);

  Widget track = findScrollbarTrack(ui, scrollbar);
  Widget thumb = findScrollbarThumb(ui, scrollbar);
  auto state = new TimelineState();
  TimelineMarkerSources sources;
  sources.track = track;
  sources.thumb = thumb;
  sources.state = state;
  sources.theme = ui.getTheme();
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
      drawTimelineMarkers(r, w, sources, drawPath);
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

/// Colours of the `[In, Out]` range, its ticks and the playhead arrow.
enum markRangeColor = ThemeColor.fromPair(
  ColorF(0.22f, 0.65f, 0.85f, 0.28f), ColorF(0.06f, 0.48f, 0.76f, 0.28f)
);
/// ditto
enum markInColor = ThemeColor.fromPair(
  ColorF(0.18f, 0.90f, 0.72f, 0.95f), ColorF(0.00f, 0.50f, 0.38f, 1.0f)
);
/// ditto
enum markOutColor = ThemeColor.fromPair(
  ColorF(0.98f, 0.65f, 0.20f, 0.95f), ColorF(0.78f, 0.38f, 0.00f, 1.0f)
);
/// ditto
enum playheadColor = ThemeColor.fromPair(
  ColorF(1.0f, 0.32f, 0.38f, 1.0f), ColorF(0.84f, 0.08f, 0.16f, 1.0f)
);

/// What the marker overlay reads when it draws.
struct TimelineMarkerSources {
  /// Track and thumb of the scrollbar; the track may be null.
  Widget track, thumb;
  TimelineState state;
  ThemeModel theme;
}

ScrollbarStyle makeTimelineScrollbarStyle() {
  ScrollbarStyle style;
  style.thickness = 28.0f;
  style.arrowButtonSize = 24.0f;
  style.gap = 2.0f;
  style.trackPadding = 2.0f;
  style.minThumbSize = 14.0f;
  style.cornerRadius = 3.0f;
  style.thumbCornerRadius = 2.0f;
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
  scrollbar.update(WidgetUpdateScope.layout);
}

Widget findScrollbarTrack(UiSystem ui, Widget scrollbar) {
  if (auto sbv = cast(ScrollbarWidgetView)
      ui.getWidgetViews().findByName(scrollbarWidgetViewName)) {
    Widget t = sbv.track(scrollbar);
    if (t !is null) {
      return t;
    }
  }
  foreach (child; scrollbar.getChildren()) {
    if (child.name == "timelineScrollbarTrack") {
      return child;
    }
  }
  return null;
}

Widget findScrollbarThumb(UiSystem ui, Widget scrollbar) {
  auto sbv = cast(ScrollbarWidgetView)
    ui.getWidgetViews().findByName(scrollbarWidgetViewName);
  assert(sbv !is null, "scrollbar widget view must be registered");
  Widget thumb = sbv.thumb(scrollbar);
  assert(thumb !is null, "timeline scrollbar must have a thumb");
  return thumb;
}

/// X of the thumb centre when the scrollbar is at `us`, inside `area`.
float timelinePixelFromUs(
  long us, long durationUs, RectF area, float thumbLen
) {
  import std.algorithm.comparison : clamp;

  assert(durationUs > 0, "duration must be positive");
  const double ratio = clamp(cast(double) us / durationUs, 0.0, 1.0);
  const float len = clamp(thumbLen, 0.0f, area.width);
  return area.x + len / 2.0f + cast(float)(ratio * (area.width - len));
}

RectF resolveTrackRect(in Widget overlay, const Widget track) {
  if (track !is null) {
    const RectF tr = track.rect;
    const RectF ca = track.getContentArea();
    if (ca.width > 0.0f && ca.height > 0.0f) {
      return RectF(tr.x + ca.x, tr.y + ca.y, ca.width, ca.height);
    }
  }
  return overlay.getContentArea();
}

void drawTimelineMarkers(
  Renderer r,
  in Widget overlay,
  in TimelineMarkerSources sources,
  Path2d drawPath
) {
  import std.algorithm.comparison : clamp;

  const TimelineState state = sources.state;
  if (r is null || state is null || drawPath is null || state.durationUs <= 0) {
    return;
  }
  Canvas c = r.getCanvas();
  if (c is null) {
    return;
  }
  const RectF area = resolveTrackRect(overlay, sources.track);
  if (area.width < 2.0f || area.height <= 0.0f) {
    return;
  }

  float pixelFromUs(long us) {
    return timelinePixelFromUs(
      us, state.durationUs, area, sources.thumb.rect.width
    );
  }

  const ThemeModel theme = sources.theme;
  const float xIn = pixelFromUs(state.markInUs);
  const float xOut = pixelFromUs(state.markOutUs);

  if (xOut > xIn) {
    drawPath.clear();
    drawPath.rect(RectF(xIn, area.y, xOut - xIn, area.height));
    c.setFillStyle(FillStyle.solid(theme.colorFrom(markRangeColor)));
    c.fill(drawPath);
  }

  const float maxTickX = area.x + area.width - 2.0f;
  const float inX = clamp(xIn - 1.0f, area.x, maxTickX);
  drawMarkerTick(c, drawPath, inX, area.y, area.height,
    theme.colorFrom(markInColor));

  const float outX = clamp(xOut - 1.0f, area.x, maxTickX);
  drawMarkerTick(c, drawPath, outX, area.y, area.height,
    theme.colorFrom(markOutColor));

  c.setFillStyle(FillStyle.solid(theme.colorFrom(playheadColor)));
  drawPlayheadArrow(c, drawPath, pixelFromUs(state.posUs), area.y, area.height);
}

/// Downward arrow over the full track height, centred on `x`, in the current
/// fill style.
void drawPlayheadArrow(
  Canvas c,
  Path2d drawPath,
  float x,
  float y,
  float h
) {
  enum float headHalfWidth = 5.0f;
  enum float headHeight = 7.0f;

  drawPath.clear();
  drawPath.moveTo(PointF(x - headHalfWidth, y));
  drawPath.lineTo(PointF(x + headHalfWidth, y));
  drawPath.lineTo(PointF(x, y + headHeight));
  drawPath.closePath();
  drawPath.rect(RectF(x - 1.0f, y, 2.0f, h));
  c.fill(drawPath);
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
  c.setFillStyle(FillStyle.solid(color));
  c.fill(drawPath);
}

unittest {
  import yguilib.controls.scrollbars : registerScrollbars;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.layout_comp : SizingMode;

  auto ui = makeHeadlessUiSystem();
  ui.pushController(registerScrollbars(ui));
  auto sbHandle = ui.getModelStore().registerShared(
    new ScrollbarModel().withRange(0, 60_000).withValue(0)
  );

  const seekEv = ui.getEvents().register("test.timeline.seek");
  const dragEv = ui.getEvents().register("test.timeline.drag");
  auto tw = buildTimelineBar(ui, null, sbHandle, seekEv, dragEv);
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
    foreach (child; w.getChildren()) {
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

// Playhead x follows the thumb centre and clamps to the clip.
unittest {
  const area = RectF(10, 0, 200, 24);
  assert(timelinePixelFromUs(0, 1_000, area, 20) == 20);
  assert(timelinePixelFromUs(500, 1_000, area, 20) == 110);
  assert(timelinePixelFromUs(1_000, 1_000, area, 20) == 200);
  assert(timelinePixelFromUs(-50, 1_000, area, 20) == 20);
  assert(timelinePixelFromUs(2_000, 1_000, area, 20) == 200);
  assert(timelinePixelFromUs(0, 1_000, area, 300) == 110);
}
