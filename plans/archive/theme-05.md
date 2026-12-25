# Theme, phase 5: yvidtrim Appearance tab and saved setting

Overview: `plans/theme.md`. Do only this phase; earlier phases are done.

## Rules
- Read `AGENTS.md` and `codestyle.md` first. Follow the `gui-widget` and
  `build-and-test` skills. Keep existing comments.
- Run tests with a timeout and `SDL_VIDEODRIVER=offscreen`; never on the desktop.
- Do not commit, push, or start subagents. No other config file than a
  temporary one may be written: set `XDG_CONFIG_HOME` when running yvidtrim.

## Tasks
- `user_config.d`: `loadTheme` / `saveTheme`, key `"theme": "dark"|"light"`,
  built like `loadUiScalePercent` / `saveUiScalePercent` on `updateConfigJson`.
  Missing or invalid values give dark, invalid ones with a warning.
- `app.d`: apply the saved theme before the view is built; pass the controller
  a store callback, like `storeUiScale`.
- `model.d`: `OptionsTab.appearance` as the last tab.
- `overlays.d`: "Appearance" page with a "Theme:" combobox (pattern:
  `buildRotateSection`) and the moved `buildUiScaleSection`. Six tabs need a
  narrower button or a wider card; the dialog must still fit 800x480.
- `controller.d`: handle `themeChanged` in the way of `rotateAngleChanged`; the
  change applies and saves at once. `ThemeModel` is the only source of truth.
- `view.d`: sync the combobox from `ThemeModel`; close its menu in
  `syncOptionsTab` and `syncDialogs`; add the tab to `firstWidgetOfTab`. Returning
  from the UI scale dialog must reopen the Appearance tab.
- Docs: `ARCHITECTURE.md` (stay under 250 lines), the look rule in `AGENTS.md`,
  and `gui-arc-review.md` 8.2 and section 9.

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

## Notes from earlier phases
- All widgets already follow `ui.getTheme()` (`ThemeModel.setKind/getKind`);
  `fixedColorWidgets` allowlist test is in `source/yvidtrim/view.d`.
- Screenshot driver (outside the repo):
  `/tmp/claude-1000/s/011680395817/scratchpad/yvt/` (`build.sh`,
  `run.sh OUTDIR [args]`, `src/shooter.d`, `sheet.sh`). Its `sed` hooks into
  the `view.update();` line of `app.d`; the UI scale scene uses `tab(0)` and
  must move to the new tab.
- `ARCHITECTURE.md` is at its line limit: replace lines, do not add.
