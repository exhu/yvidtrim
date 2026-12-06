# Phase 03: Standardize `widget/*_comp.d` Names & Axis Dedup

Part of [yguilib-simplify.md](yguilib-simplify.md).

## Goals
Make all component modules under `yguilib/source/yguilib/widget/` follow the
consistent `*_comp.d` naming convention (keeping `controls/` filenames as-is),
and consolidate duplicated main/cross axis geometry helpers.

## Tasks

### 1. Rename `widget/*_components.d` -> `widget/*_comp.d`
Use the `rename` skill workflow to rename modules, update `module` declarations,
update `yguilib/meson.build`, and update all imports across `yguilib/`,
`source/guidemo/`, `source/yvidtrim/`, `yguilib/examples/`, and
`yguilib/benchmarks/`:
- `widget/data_components.d` -> `widget/data_comp.d`
- `widget/drawing_components.d` -> `widget/drawing_comp.d`
- `widget/input_components.d` -> `widget/input_comp.d`
- `widget/layout_components.d` -> `widget/layout_comp.d`
- `widget/scroll_components.d` -> `widget/scroll_comp.d`
- `widget/video_components.d` -> `widget/video_comp.d`
- `widget/virtlist_components.d` -> `widget/virtlist_comp.d`

Keep existing `*_comp.d` files (`button_comp.d`, `dialog_layer_comp.d`,
`popup_menu_comp.d`, `switcher_comp.d`, `text_edit_comp.d`, `tooltip_comp.d`).
Keep explicit imports everywhere (no `public import`, no `alias` re-exports).

### 2. Consolidate Axis Geometry Helpers
- Review `controls/internal/axis.d` (`struct Axis`) and
  `widget/internal/layout_axis.d` (free functions on `bool isRow`).
- Move the shared `struct Axis` (or shared coordinate/rect projection helpers)
  into `yguilib/internal/common.d` (or `widget/internal/layout_axis.d` as
  `package(yguilib):`), keep widget-layout-specific helpers in
  `widget/internal/layout_axis.d` and control-specific arrow helpers in
  `controls/` (e.g. `controls/internal/common.d` or `scrollbars.d`).
- Delete `controls/internal/axis.d` if fully subsumed and update
  `yguilib/meson.build`.

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
