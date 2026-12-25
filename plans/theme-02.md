# Theme, phase 2: Palettes and built-in controls (yguilib)

Overview: `plans/theme.md`. Do only this phase; earlier phases are done.

## Rules
- Read `AGENTS.md` and `codestyle.md` first. Follow the `gui-widget` and
  `build-and-test` skills. Keep existing comments.
- Run tests with a timeout and `SDL_VIDEODRIVER=offscreen`; never on the desktop.
- Do not commit, push, or start subagents. No other config file than a
  temporary one may be written: set `XDG_CONFIG_HOME` when running yvidtrim.

## Tasks
- Define both palettes and convert `style.d`, merging near-duplicates.
- `StateLook`: resting states store references. Fades mix *resolved* colors, so
  `step`/`showAnimatedColors` need the palette, and `StateLookSystem`
  re-applies its `lit` widgets in `onThemeChanged`.
- `tooltip_system.d`: `scaleAlpha` becomes `withAlphaFactor`.
- Fix the remaining direct color uses in popup menu, combobox, checkbox, tabs,
  scrollbars, `virtlist` and text box code.
- Check that `update_checker.d` hashes `ThemeColor` fields correctly.
- Test helper `fixedColorWidgets(root)`: lists widgets whose visible color is
  the same in both themes, to find literals that were missed.

## Done when
- `SDL_VIDEODRIVER=offscreen timeout 900 rdmd
  .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
- The tests below that concern this phase exist.

---

## Approach: resolve colors when painting

Widgets store a color *reference*; the painter looks up the color. This differs
from the review document, where every view re-assigns its colors after a switch.
With references a switch is one repaint, without layout, and recycled list rows,
closed menus and hidden pages cannot keep old colors.

```
ThemeModel.commit -> UiSystemImpl sees new version -> onThemeChanged(systems)
                  -> root.update(visuals) -> painter resolves each ThemeColor
```

**New `yguilib/source/yguilib/theme.d`** (types only)
- `enum ThemeKind { dark, light }`
- `enum ColorRole`: `none` plus purpose names, e.g. `windowBg`, `surface`,
  `surfaceSunken`, `controlBg`, `border`, `text`, `textMuted`, `textDisabled`,
  `accent`, `accentBorder`, `onAccent`, `danger`, `warning`, `focusRing`,
  `selectionBg`, `backdrop`, `shadow`
- `struct ThemePalette`: kind + one `ColorF` per role
- `struct ThemeColor`: a role, or a dark/light pair of literals, plus an alpha
  factor. A plain `ColorF` becomes a pair with equal halves.
  - constructor, `opAssign` and `opEquals` from `ColorF`, so struct defaults,
    assignments and existing test comparisons keep working
  - `fromRole(role)`, `fromPair(dark, light)`, `withAlphaFactor(f)`,
    `resolve(in ThemePalette)`, `isFixed()`
- `final class ThemeModel : VersionedModel`: `getKind`, `setKind` (no commit if
  unchanged), `getPalette`, `colorFrom(ThemeColor)`

**`style.d`** holds the values: `darkPalette`, `lightPalette`. All color fields
of the `*Style` structs, `WidgetColors` and `BoxShadow` become `ThemeColor` with
role defaults. Sizes and timings do not change.

**API compatibility.** D does not convert `ColorF` arguments implicitly. The
roughly 25 color setters and factories (`WidgetBuilder.bg/border/textColor/...`,
`ButtonBuilder`, dialog and layer builders, `Background`, `Border`, `TextLabel`)
become templates accepting `ColorF` or `ThemeColor`. The low-level `Renderer`
and `Canvas` keep using `ColorF` and know nothing about themes.

**Custom colors stay possible** on every widget, through builders and by direct
assignment (`w.components.background.color = ColorF(...)`, same for text label
and border), followed by `update(visuals)` as today. A `ColorF` is the same in
both themes; `fromPair` gives one custom color per theme. Code that reads a
component color as `ColorF` must resolve it with `ui.getTheme().colorFrom(...)`.
Font name, size and alignment are not part of the theme and do not change.

**Rules for colors**
- Use a role when the color has a purpose; use `fromPair` for decorative colors
  used once (most guidemo cards). This avoids an app-role registry.
- Anything drawn on top of the video stays dark in both themes: letterbox, crop
  frame and dim, HUD badge, crop hint, busy indicator, timecode-only view.
- `CustomDraw` delegates call `ui.getTheme().colorFrom(...)` when drawing.

## Verification

Automated: `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
with a timeout and `SDL_VIDEODRIVER=offscreen` (GL tests crash the live KWin).
New tests:
- `ThemeColor`: roles, pairs, alpha, comparison with `ColorF`
- custom `ColorF` background, border and text colors, set by builder and by
  assignment, are painted unchanged in both themes; a pair follows the theme
- both palettes: contrast at least 4.5:1 for text on its surfaces, 3:1 for muted
  text (disabled text exempt)
- a switch repaints pixels, runs no layout and reports no missed `update()`
- a switch while a button is hovered or pressed, and while a tooltip or popup
  menu is open
- `fixedColorWidgets` on the guidemo and yvidtrim trees returns only the listed
  over-video and artwork widgets
- config round trip that keeps other keys; bad values; choosing Light in the
  options changes `ThemeModel` and the file

Visual: offscreen screenshots of every guidemo page and of yvidtrim (main window,
each options tab, help, export) in both themes, checked by eye, including 800x480.

Manual, by the user: in yvidtrim choose Light, restart, and check it is kept; in
guidemo switch with Ctrl+T while the video plays and with a dialog open.

## Notes from phase 1
- Style color fields are already `ThemeColor` but hold the old dark literals;
  replace them with roles. The `tabActive*`, `tabInactive*`,
  `defaultTextLabelColor` and `defaultBuilderBorderColor` enums are still
  `ColorF`. `defaultVideoLetterbox` stays fixed.
- `StateLook` palettes and the tooltip alpha are done. Missing:
  `StateLookSystem.onThemeChanged` for looks in mid-fade.
- Contrast test exists in `style.d`; extend it to the pairs really used.
- Missing tests: `update_checker` with a changed role or pair; a switch with a
  tooltip or popup menu open, or a button hovered, pressed or in mid-fade.
