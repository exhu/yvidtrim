# Phase 01: Dead Code, Visibility, Render Dedup & Test Cleanup

Part of [yguilib-simplify.md](yguilib-simplify.md).

## Goals
Remove verified dead symbols, tighten internal visibility, deduplicate
internal GL and test-host helpers, and move test-only render modules out of
production `yguilib_src`.

## Tasks

### 1. Remove Dead Symbols (Keep `VideoFrame` DMA-BUF & `VideoTransport`)
- `yguilib/source/yguilib/timers.d`: delete `StopWatchNs` (L170-221), `Timer`
  (L223-278), `DeltaTimer` (L281-316), and their unittests (L376-440,
  L505-526). Keep `TimerMode`, `TimerIntervalMs`, `AnimationWrapMode`,
  `AnimationTimer`.
- `yguilib/source/yguilib/widget/widget_view.d`: delete unused
  `DefaultWidgetViewController` (L84-89). Replace private `objectName`
  (L237-241) with `yguilib.serhelpers.shortTypeName`.
- `yguilib/source/yguilib/widget/package.d`: delete unused
  `ViewComponent.trackedModels` (L72).
- `yguilib/source/yguilib/widget/visible.d`: delete unused
  `findTopmostWithComponent` (L31-50) and its unittest.
- `yguilib/source/yguilib/uisystem.d`: remove `eventStatsEnabled` (L100-101)
  from `UiSystem` and its stub implementations in tests/mocks (keep internal
  stats tracking on `UiSystemImpl` if used by its own unittests).
- `yguilib/source/yguilib/render/render_types.d`: delete `alias Color =
  ColorF` (L53) and its unittest reference (L97).
- `yguilib/source/yguilib/render/package.d`: delete `alias defaultScaling =
  displayScaling` (L174; update `render/package_test.d:90,141`) and delete
  unused `Renderer.createFontFromFile` (L654).

### 2. Move Test-Only Render Modules Out of `yguilib_src`
- `yguilib/meson.build`: move `render/canvas/package_test.d` (L63),
  `render/internal/gl_test_util.d` (L70), `render/package_test.d` (L83), and
  `render/video_test.d` (L87) from `yguilib_src` to `yguilib_test_src`
  (L179-181). Reconfigure Meson if needed and verify all GL tests still run.

### 3. Render Internal Deduplication & Visibility
- `yguilib/source/yguilib/render/internal/gl_util.d`:
  - Extract `setLinearClampParams()` and replace the 4 identical `GL_LINEAR` +
    `GL_CLAMP_TO_EDGE` blocks (`gl_util.d:518-521,586-589,652-655` and
    `render/internal/offscreen.d:195-198`).
  - Extract `uploadDynamicBuffer()` and replace the 2 duplicate VBO
    grow-or-orphan + `glBufferSubData` blocks (`gl_util.d:137-147,248-262`).
- Deduplicate `Renderer.queryMaxTargetSize()` (`render/package.d:1398-1405`)
  and `OffscreenTarget.maxSize()` (`render/internal/offscreen.d:66-77`) into
  one shared helper in `render/internal/gl_util.d` or `offscreen.d`.
- `yguilib/source/yguilib/render/internal/gl_test_util.d`: remove redundant
  `px(int, int)` wrapper (L98-108) or migrate its callers to `readAt`.
- Tighten visibility:
  - `render/canvas/package.d:620-633`: move `assertDistinct` / `sameStorage`
    to `private:`.
  - `video/producer.d:287-294`: make `ProducerTestSource` and
    `waitForCondition` `package(yguilib.video)` under `version (unittest)`.
  - `window.d:107-112`: move `Window.requestScreenshot` to `package(yguilib)`.
  - `render/internal/*`: tighten `package(yguilib)` to `package(yguilib.render)`
    where symbols are only used inside `yguilib.render`.

### 4. Unify WidgetSystemHost Test Doubles
- Merge `DummyWidgetSystemHost` (`controls/testing.d:67-166`) timer tracking
  into `MockWidgetSystemHost` (`widget/test_fixture.d:28-105`), keeping
  `package(yguilib):`.
- Migrate all `controls/testing.d` callers to `widget/test_fixture.d`, remove
  `yguilib/source/yguilib/controls/testing.d`, and update `yguilib/meson.build`.

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
