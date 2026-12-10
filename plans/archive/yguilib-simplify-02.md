# Phase 02: Tiny Module Merges & Internal Module Relocation

Part of [yguilib-simplify.md](yguilib-simplify.md).

## Goals
Eliminate tiny single-purpose modules, move internal-only modules out of public
directories, and fix the `VideoEos` media-to-widget boundary leak.

Use the `rename` skill conventions when moving modules and updating
`yguilib/meson.build` and imports across `yguilib/`, `source/guidemo/`,
`source/yvidtrim/`, `yguilib/examples/`, and `yguilib/benchmarks/`.

## Tasks

### 1. Merge Tiny Modules
- `yguilib/texthelpers.d` (`formatBytes`, 32 lines) -> move as `private` into
  `yguilib/internal/memstats.d`; delete `texthelpers.d`.
- `yguilib/assets.d` (`defaultTtfFontData`, 6 lines) -> move into
  `yguilib/internal/assets.d`; update `render/*` imports; delete `assets.d`.
- `yguilib/common.d` (`WidgetColors`, 14 lines) and `render/colors.d` (16 CGA
  enums, 19 lines) -> move into `render/render_types.d`; update all imports;
  delete `common.d` and `render/colors.d`.
- `yguilib/timercontrol.d` (`TimerId`, `invalidTimerId`, `TimerControl`, 56
  lines) -> merge into `yguilib/timers.d`; update all imports (and update
  `timercontrol.d` reference in `.agents/skills/check/scripts/check_style.d`
  so the timer-stop exclusion still applies to `timers.d`); delete
  `timercontrol.d`.
- `events/builder.d` (`ViewAppEventBuilder`, 119 lines) -> merge into
  `events/package.d`; update all imports; delete `events/builder.d`.
- `widget/component.d` (`WidgetComponent`, 5 lines) -> merge into
  `widget/package.d`; update all imports; delete `widget/component.d`.
- `video/helpers.d` (`progressMaxMs`, 17 lines) -> move as a `private`
  function (with its unittest) into its single caller
  `source/guidemo/pages/video_page.d` (`VideoPageTrackers.make()` runs before
  any `VideoTransport` exists, so it cannot use `lastFramePtsUs`); make sure
  `video_page.d` is in a guidemo Meson test target; delete `video/helpers.d`.
- Fix the stale "a yguilib `VideoTransport`" doc comment in
  `source/guidemo/pages/video_controller.d:4` (it now lives in
  `source/guidemo/pages/video_transport.d`).

### 2. Relocate Internal-Only & Boundary-Leaking Modules
- `yguilib/allochelpers.d` -> `yguilib/internal/allochelpers.d`
  (`package(yguilib):`).
- `yguilib/serhelpers.d` -> `yguilib/internal/serhelpers.d`
  (`package(yguilib):`).
- `render/font_manager.d` -> `render/internal/font_manager.d`
  (`package(yguilib.render):`).
- Move `VideoEos` from `widget/video_components.d:34-36` into
  `video/frame.d`; update `source/yvidtrim/media/player.d:543` and any other
  callers so `yvidtrim.media` no longer imports `yguilib.widget`.
- Move `controls/common.d`, `controls/composite_view.d`, and
  `controls/control_events.d` into `controls/internal/` (`package(yguilib):`).
  - Note: `findWidgetView` (currently in `controls/common.d`) is imported by 3
    unittests in `source/yvidtrim/`; move `findWidgetView` into public
    `widget/widget_view.d` (where `WidgetView` lives) so those tests stay
    clean without importing `controls/internal/`.

### 3. Build Config
- Update `yguilib/meson.build` for all added/moved/deleted `.d` files and
  verify every module with `unittest` blocks remains in a Meson test target.

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
