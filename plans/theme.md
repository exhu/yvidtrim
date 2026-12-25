# Theme model, light theme and live switching

## Context

Colors in `yguilib.style` and both apps are literal `ColorF` values copied into
widget components at build time, so a theme cannot change while the app runs
(`documentation/gui-arc-review.md` 8.2, step 3 of its order of work).

Outcome: a dark and a light theme that switch live in guidemo and yvidtrim. In
yvidtrim the choice is on a new "Appearance" options tab and is saved in
`config.json` like the UI scale.

Decisions made with the user:
- Themes are Dark (default) and Light. No "follow system" option.
- Near-duplicate dark colors are merged into about 30-40 named colors; slight
  shifts in the dark look are accepted.
- The UI scale controls move from the Basic tab to the Appearance tab.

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

## Phases

Each phase runs in a fresh subagent given its phase file. Commit to
`main` after each phase; never push.

| Phase | Content | Status |
|-------|---------|--------|
| [01](theme-01.md) | Theme types and paint-time lookup (yguilib) | done |
| [02](theme-02.md) | Palettes and built-in controls (yguilib) | done |
| [03](theme-03.md) | guidemo | done |
| [04](theme-04.md) | yvidtrim colors | todo |
| [05](theme-05.md) | yvidtrim Appearance tab and saved setting | todo |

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

## Risks
- Wide type change in phase 1: the templates and `ColorF` comparison limit it,
  but some call sites building `WidgetColors(...)` will need edits.
- Light values are chosen by eye and contrast tests, and will likely need a
  round of adjustment after you have seen the screenshots.

## Not included
Follow-system and high-contrast themes, user-defined themes, a focused state in
`StateLook`, and a command-line theme option.
