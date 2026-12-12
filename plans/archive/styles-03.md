# Phase 3: remaining look values and docs

## Goal
`yguilib/source/yguilib/style.d` (module `yguilib.style`, phases 1-2) is the
single source of built-in widget look. Move what is left, then update docs.
Pure refactor: every value stays identical; do not merge near-duplicates.

## Code (under `yguilib/source/yguilib/`)
- `widgets/internal/focus_ring_system.d`: add `FocusRingStyle` (color,
  lineWidth, inset, cornerRadius, with their doc comments) to `style.d`;
  replace the four public fields of `FocusRingSystem` with one public
  `FocusRingStyle style;` field and update all users.
- Named enums in `style.d` for primitive defaults: the round radius used by
  `roundBg` / `roundBorder` in `widgets/builder.d`, the `cornerRadius` field
  defaults of `Background` and `Border` (and the radius `Background.rect`
  passes) in `widgets/drawing_comp.d`, and the window clear color in
  `window.d`.
- Look literals inside `controls/` builders become fields of the owning
  `*Style`: scrollbar arrow padding, sink and border width; scrollbar track
  and thumb border widths; virtlist corner border width; tab arrow button
  padding; and any other color, radius, font size, padding or border width
  literal found outside unittests.

Stays in place: CGA palette, `defaultFontPtSize` (`render/font.d`),
debug-draw colors, transparent `ColorF(0, 0, 0, 0)`, zero radii/widths,
layout arithmetic (e.g. thumb inset derived from borders), behaviour
settings, and all app / guidemo custom colors.

## Docs
- `AGENTS.md`, rule "Widget components & systems": built-in widget look
  (colors, sizes, radii, paddings, `*Style` structs) lives in
  `yguilib.style`, not in `yguilib.common` or per module.
- `.agents/skills/gui-widget/SKILL.md`: same rule in the Tier 2 and Tier 3
  sections; app widgets may still define their own `*Style`.
- `ARCHITECTURE.md`: add `style.d` to the directory tree (file must stay
  under 250 lines).
- `TODO.md`: remove the "styles" item (the first bullet) only.

## Rules
- Read `codestyle.md` first. No `public import`; `style.d` must never import
  `yguilib.controls`. Do not commit.

## Verify
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
  Always use a timeout; do not tee test output to files.
- Search `widgets/` and `controls/` for `ColorF(` literals outside unittests;
  only transparent ones (and debug-draw) may remain. Report any others.
