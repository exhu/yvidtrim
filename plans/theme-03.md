# Theme, phase 3: guidemo

Overview: `plans/theme.md`. Do only this phase; earlier phases are done.

## Rules
- Read `AGENTS.md` and `codestyle.md` first. Follow the `gui-widget` and
  `build-and-test` skills. Keep existing comments.
- Run tests with a timeout and `SDL_VIDEODRIVER=offscreen`; never on the desktop.
- Do not commit, push, or start subagents. No other config file than a
  temporary one may be written: set `XDG_CONFIG_HOME` when running yvidtrim.

## Tasks
- Convert `view.d`, `common.d` and `pages/*` (about 500 literals) to roles or
  pairs. Move repeated ones (card, heading, hint text) into `common.d`.
- Resolve at draw or frame time in `shimmer_system.d`, `hover_button.d`, and the
  gamepad and input-modes drawings. `hover_button.d` also re-applies resting
  colors after a switch.
- Canvas page artwork keeps its colors on a fixed dark board.
- Add a `toggleTheme` command (Ctrl+T, if no page uses it), a header button, and
  the key in the footer hints. Not saved between launches.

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

## Notes from phases 1 and 2
- Roles and palettes: `yguilib/source/yguilib/{theme,style}.d`. Controls and
  text without explicit colors already follow the theme.
- `WidgetColors.fromRoles(bg, border, text)`; `fixedColorWidgets(root)` in
  `yguilib.widgets.test_fixture` lists widgets with leftover literals
  (`CustomDraw`, video and custom components are not checked).
- Frames are not cleared: the content layer background must cover the window;
  give it `windowBg`.
- `.bg(literal)` on a button leaves its text on role `text`, dark in the light
  theme: use a pair, a role or a full `ButtonStyle`.
- Set the text color of a widget with a `StateLook` through the look.
- `HoverButtonController` stores resolved `ColorF`s when a button is added, and
  the alpha chip in `layout_painter_page.d` writes back a fixed color.
