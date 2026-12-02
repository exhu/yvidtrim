# Phase 1: `yguilib` Extensions

Add two minimal, app-agnostic extensions to `yguilib/` to support `yvidtrim`
playback rate timer scaling and truncation-aware tooltip hints.

Read `codestyle.md` before writing code. Follow all rules strictly:
- Max 80 cols per line, 2-space indent, LF line endings, `{` on same line.
- No `get*`/`set*` prefixes, no consecutive caps in D names (except `clibs/`),
  no leading/trailing underscores, no default parameter values, no `out` params,
  no `public import`, `public:`/`protected:`/`private:` section labels,
  scoped heavy `std.*` imports, functions <= 50 lines, constructor non-null
  asserts + `invariant` blocks.
- `yguilib/` must never import/link `source/yvidtrim/` or `yvidtrim-clibs/`.
- Do NOT run `git commit` in this subagent.

## Tasks

### 1. `MediaClock.rate()` & `VideoSystem` Timer Scaling
- **`yguilib/source/yguilib/video/clock.d`**:
  - Add `float rate();` to `interface MediaClock`.
  - In `SystemClock`, change `float rate() const` to `float rate()` (matching
    `nowUs()` and `paused()`) so mutex-guarded implementations like
    `AudioMasterClock` can implement `MediaClock.rate()`.
    Keep `void rate(float r)`.
  - Add a unittest verifying `MediaClock.rate()` through the interface.
- **`yguilib/source/yguilib/widget/internal/video_system.d`**:
  - In `VideoSystem.rearmTimer(VideoStream s)`:
    - Compute `mediaDeltaUs = next.get - s.clock().nowUs()`.
    - Read `const float r = s.clock().rate();` and clamp divisor with
      `const float effRate = r > 0.01f ? r : 0.01f;`.
    - Compute `wallDeltaUs = cast(long)(cast(double)mediaDeltaUs / effRate)`.
    - Start timer with `timerIntervalMs(wallDeltaUs)`.
  - Update `FakeClock` in `version (unittest)` with `float fRate = 1.0f;` and
    `override float rate() { return fRate; }`.
  - Add headless `VideoRig` unit tests verifying:
    - `0.5x` doubles the wall timer interval.
    - `4x` quarters the wall timer interval.
    - `0.0f` rate clamps safely to `0.01f` without division by zero.

### 2. Truncation-Aware Hints in `TextLabel` & `Tooltip`
- **`yguilib/source/yguilib/widget/internal/layout_text.d`**:
  - Add `struct TextLayoutResult { FormattedTextLine[] lines; bool truncated; }`
    and private `struct RawLinesResult { string[] lines; bool truncated; }`.
  - Add `buildRawLinesResult(...)` reporting `truncated = true` when:
    - Single-line (`!params.multiline`): `params.availableWidth > 0.0f &&
      r.measureTextWithFont(single, font).x > params.availableWidth` (check the
      pre-ellipsized sanitized line width against `availableWidth`, or mark
      true when ellipsization occurred or unellipsized text overflows).
    - Multiline (`params.multiline`): `params.availableHeight > 0.0f &&
      fitCount < rawLines.length`.
  - Add `TextLayoutResult layoutTextResult(Renderer r, Font font,
    in TextLayoutParams params)`.
  - Keep `layoutTextLines(...)` returning
    `layoutTextResult(r, font, params).lines` for full backwards compatibility.
- **`yguilib/source/yguilib/widget/internal/text_label_cache.d`**:
  - Add `bool truncated;` field to `TextLayoutCache`, update `store` to record
    `truncated`, and have `layoutLines` call `layoutTextResult` and store both
    `lines` and `truncated`.
- **`yguilib/source/yguilib/widget/drawing_components.d`**:
  - Add `bool truncated() const nothrow @safe` returning
    `layoutCache.valid && layoutCache.truncated` on `TextLabel`.
  - Add unit tests confirming `tl.truncated()` is `false` when text fits and
    `true` on horizontal single-line overflow and vertical multiline overflow.
- **`yguilib/source/yguilib/controls/tooltip.d`**:
  - Add `bool onlyWhenTruncated = false;` on `Tooltip`.
  - Add static helpers (no default parameter values):
    - `static Tooltip whenTruncated(string hintText) nothrow @safe`
    - `static Tooltip captionWhenTruncated() nothrow @safe`
  - In `Tooltip.resolveText(const Widget owner)`: if `onlyWhenTruncated` is
    true, require `owner !is null && owner.components.textLabel !is null &&
    owner.components.textLabel.truncated()`, otherwise return `""`.
  - Add unit tests in `tooltip.d` covering `onlyWhenTruncated` with both
    fitting and truncated labels (explicit text and caption fallback).

## Verification
Run until passing with zero errors/warnings:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
