# Phase 05: Button Stack Refactor & `hover_button_system.d` Relocation

Part of [yguilib-simplify.md](yguilib-simplify.md).

## Goals
Resolve both `AGENTS.md` architecture violations in the button stack:
1. Move `controls/hover_button_system.d` out of `yguilib` into `source/guidemo/`
   as a user-extension `WidgetSystem` showcase.
2. Promote `ButtonComponent` to a built-in field on `WidgetComponents` and
   collapse duplicated button builder/config plumbing.

## Tasks

### 1. Move `hover_button_system.d` to `source/guidemo/`
- Move `yguilib/source/yguilib/controls/hover_button_system.d` to
  `source/guidemo/hover_button_system.d`
  (`module guidemo.hover_button_system;`).
- Replace any `package(yguilib)` internal imports it used (`button_support.d`,
  `press_support.d`, `controls/internal/common.d`) with clean public `yguilib`
  APIs (since it is now a true user-extension showcase in `guidemo`).
- Update `meson.build`, `yguilib/meson.build`, and `source/guidemo/` imports
  (`guidemoapp.d`, `button_system_page.d`, `scrollbars_page.d`,
  `tabcontrol_page.d`, `virtlist_page.d`).
- Keep its unittests wired into a Meson test target in root `meson.build`.

### 2. Promote `ButtonComponent` to Built-In `WidgetComponents` Field
- `yguilib/source/yguilib/widget/package.d`: add `ButtonComponent button;` to
  `WidgetComponents` (alongside other built-in component fields) and include it
  in `isBuiltinComponent!C`, `find!C`, and `WidgetComponents` serialization /
  cleanup helpers.
- `yguilib/source/yguilib/widget/internal/press_support.d`: switch
  `PressTracker.hitTest` (L170) from `has!C()` to `find!C()` (and remove
  unnecessary template parameterization if only `ButtonComponent` remains).
- Update `controls/button.d`, `widget/button_comp.d`, and
  `widget/internal/button_system.d` to read/write `w.components.button`
  directly instead of `w.components.set`/`get!ButtonComponent()`.

### 3. Collapse Button Builder & Styling Duplication
- Delete `yguilib/source/yguilib/controls/internal/button_support.d` and inline
  shared builder logic directly into `controls/button.d`.
- Merge `ButtonFace` and `ButtonBaseConfig` (in `controls/internal/common.d`)
  so `ButtonConfig` (`controls/button.d`) uses a single styling struct without
  the `applyButtonBaseFace` conversion adapter.
- Update `yguilib/meson.build`.

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
