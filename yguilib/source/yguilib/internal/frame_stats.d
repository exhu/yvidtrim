/**
 * Optional per-frame telemetry: draw calls, clip changes, layouts and their
 * CPU time. Compiled in only with `version (FrameTelemetry)`, enabled in DUB
 * `debug` and `unittest` build types; for release timings build with
 * `dub build --build=release --d-version=FrameTelemetry`. Without the version
 * every entry point is an empty stub.
 *
 * While frames are rendered, one summary line per second is logged at trace
 * level (`SDL_LOGGING=app=trace`). The debug draw overlay shows the numbers
 * of the current frame. Main thread only.
 */
module yguilib.internal.frame_stats;

package(yguilib):

/// Counters of one frame; layouts since the last frame are included.
struct FrameStats {
  /// All GL draw calls, those for text included.
  uint drawCalls;
  uint textDrawCalls;
  uint glyphQuads;
  /// Times the scissor rect was changed or turned off.
  uint clipChanges;
  uint layouts;
  /// Layouts that changed no rect. A controller may have set new rects itself
  /// before the layout, as the scrollbars do for the thumb.
  uint idleLayouts;
  /// Pre-layout passes executed.
  uint preLayouts;
  /// Times `updateAndRender()` entered without rendering a frame.
  uint noOpUpdates;
  /// Times a `preLayout` system triggered unclipped widget re-collection.
  uint unclippedRecollects;
  /// Widgets the layouts went through, and those whose rect they changed.
  uint layoutWidgets;
  uint movedWidgets;
  /// CPU time; that of the GPU is not known.
  long preLayoutNs;
  long layoutNs;
  long renderNs;

  /// Text of the debug draw overlay.
  string describe() const {
    import std.format : format;

    return format(
      "draw calls %d (text %d, glyphs %d), clip changes %d, layouts %d",
      drawCalls, textDrawCalls, glyphQuads, clipChanges, layouts
    );
  }
}

/// Sums and maxima of `FrameStats` over some frames.
struct FrameStatsSummary {
  uint frames;
  FrameStats sum;
  uint maxDrawCalls;
  long maxPreLayoutNs;
  long maxLayoutNs;
  long maxRenderNs;

  void add(in FrameStats f) {
    frames++;
    addCounters(f);
  }

  /// Accumulates counters from a no-op window without counting a frame.
  void addNoOp(in FrameStats f) {
    addCounters(f);
  }

  /// One log line; averages are per frame, for phases per pass.
  string describe(double seconds) const {
    import std.format : format;

    const double f = frames > 0 ? frames : 1;
    const double p = sum.preLayouts > 0 ? sum.preLayouts : 1;
    const double l = sum.layouts > 0 ? sum.layouts : 1;
    return format(
      "Frame stats: %d frames in %.1f s | draw calls avg %.0f max %d "
      ~ "(text %.0f, glyphs %.0f), clip changes %.0f | "
      ~ "render avg %.2f max %.2f ms | "
      ~ "preLayout %d (recollect %d), avg %.3f max %.3f ms | "
      ~ "no-op updates %d | layouts %d (no rect changed in %d), "
      ~ "widgets %.0f, moved %.1f, avg %.3f max %.3f ms",
      frames, seconds, sum.drawCalls / f, maxDrawCalls,
      sum.textDrawCalls / f, sum.glyphQuads / f, sum.clipChanges / f,
      sum.renderNs / f / 1e6, maxRenderNs / 1e6,
      sum.preLayouts, sum.unclippedRecollects,
      sum.preLayoutNs / p / 1e6, maxPreLayoutNs / 1e6,
      sum.noOpUpdates, sum.layouts, sum.idleLayouts,
      sum.layoutWidgets / l, sum.movedWidgets / l,
      sum.layoutNs / l / 1e6, maxLayoutNs / 1e6
    );
  }

private:
  void addCounters(in FrameStats f) {
    import std.algorithm.comparison : max;

    static foreach (i; 0 .. FrameStats.tupleof.length) {
      sum.tupleof[i] += f.tupleof[i];
    }
    maxDrawCalls = max(maxDrawCalls, f.drawCalls);
    maxPreLayoutNs = max(maxPreLayoutNs, f.preLayoutNs);
    maxLayoutNs = max(maxLayoutNs, f.layoutNs);
    maxRenderNs = max(maxRenderNs, f.renderNs);
  }
}

version (FrameTelemetry) {
  enum bool hasFrameTelemetry = true;

  /// Records one GL draw call that is not text.
  void telemetryDraw() nothrow @nogc {
    current.drawCalls++;
  }

  /// Records one GL draw call of `glyphQuads` glyphs.
  void telemetryTextDraw(size_t glyphQuads) nothrow @nogc {
    current.drawCalls++;
    current.textDrawCalls++;
    current.glyphQuads += cast(uint)glyphQuads;
  }

  void telemetryClipChange() nothrow @nogc {
    current.clipChanges++;
  }

  /// Time stamp for `telemetryLayout` and `telemetryRender`.
  long telemetryNowNs() nothrow @nogc {
    import core.time : MonoTime, ticksToNSecs;

    return ticksToNSecs(MonoTime.currTime.ticks);
  }

  /// Records a `preLayout` pass that began at `startNs`.
  void telemetryPreLayout(long startNs, uint unclippedRecollects) {
    current.preLayouts++;
    current.unclippedRecollects += unclippedRecollects;
    current.preLayoutNs += telemetryNowNs() - startNs;
  }

  /// Records an `updateAndRender()` call that did not render a frame.
  void telemetryNoOpUpdate() {
    current.noOpUpdates++;
    const long nowNs = telemetryNowNs();
    if (summaryStartNs == 0) {
      summaryStartNs = nowNs;
    }
    if (nowNs - summaryStartNs >= 1_000_000_000) {
      summary.addNoOp(current);
      current = FrameStats.init;
      flushSummaryIfDue(nowNs);
    }
  }

  /// Records a layout that began at `startNs`.
  void telemetryLayout(long startNs, size_t widgets, size_t moved) {
    current.layouts++;
    current.idleLayouts += moved == 0 ? 1 : 0;
    current.layoutWidgets += cast(uint)widgets;
    current.movedWidgets += cast(uint)moved;
    current.layoutNs += telemetryNowNs() - startNs;
  }

  /// Records a render phase that began at `startNs`.
  void telemetryRender(long startNs) {
    current.renderNs += telemetryNowNs() - startNs;
  }

  /// Counters since the last `telemetryEndFrame`.
  FrameStats getFrameStats() nothrow @nogc {
    return current;
  }

  /// Ends the frame: resets the counters and logs a summary when a second
  /// has passed since the last one.
  void telemetryEndFrame() {
    const long nowNs = telemetryNowNs();
    summary.add(current);
    current = FrameStats.init;
    flushSummaryIfDue(nowNs);
  }
} else {
  enum bool hasFrameTelemetry = false;

  void telemetryDraw() nothrow @nogc {}
  void telemetryTextDraw(size_t) nothrow @nogc {}
  void telemetryClipChange() nothrow @nogc {}
  long telemetryNowNs() nothrow @nogc { return 0; }
  void telemetryPreLayout(long, uint) {}
  void telemetryNoOpUpdate() {}
  void telemetryLayout(long, size_t, size_t) {}
  void telemetryRender(long) {}
  FrameStats getFrameStats() nothrow @nogc { return FrameStats.init; }
  void telemetryEndFrame() {}
}

private:

version (FrameTelemetry) {
  FrameStats current;
  FrameStatsSummary summary;
  long summaryStartNs;

  void flushSummaryIfDue(long nowNs) {
    import std.logger : tracef;

    if (summaryStartNs == 0) {
      summaryStartNs = nowNs;
    }
    if (nowNs - summaryStartNs >= 1_000_000_000) {
      tracef("%s", summary.describe((nowNs - summaryStartNs) / 1e9));
      summary = FrameStatsSummary.init;
      summaryStartNs = nowNs;
    }
  }
}

unittest {
  import std.algorithm.searching : canFind;

  telemetryEndFrame();
  telemetryDraw();
  telemetryTextDraw(12);
  telemetryClipChange();
  telemetryPreLayout(telemetryNowNs(), 2);
  telemetryNoOpUpdate();
  telemetryLayout(telemetryNowNs(), 10, 0);
  telemetryLayout(telemetryNowNs(), 10, 3);
  const FrameStats s = getFrameStats();
  assert(s.drawCalls == 2 && s.textDrawCalls == 1 && s.glyphQuads == 12);
  assert(s.clipChanges == 1 && s.layouts == 2 && s.idleLayouts == 1);
  assert(s.preLayouts == 1 && s.unclippedRecollects == 2);
  assert(s.noOpUpdates == 1 && s.preLayoutNs >= 0);
  assert(s.layoutWidgets == 20 && s.movedWidgets == 3 && s.layoutNs >= 0);
  assert(s.describe().canFind("draw calls 2 (text 1, glyphs 12)"));
  telemetryEndFrame();
  assert(getFrameStats() == FrameStats.init);

  FrameStatsSummary sum;
  assert(sum.describe(1).canFind("0 frames"));
  sum.add(s);
  FrameStats big;
  big.drawCalls = 10;
  sum.add(big);
  assert(sum.frames == 2 && sum.maxDrawCalls == 10);
  assert(sum.describe(1).canFind("draw calls avg 6 max 10"));
  assert(sum.describe(1).canFind("preLayout 1 (recollect 2)"));
  assert(sum.describe(1).canFind("no-op updates 1"));

  FrameStats noOp;
  noOp.noOpUpdates = 3;
  sum.addNoOp(noOp);
  assert(sum.frames == 2 && sum.sum.noOpUpdates == 4);
}
