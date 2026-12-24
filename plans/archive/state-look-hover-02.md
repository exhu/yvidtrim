# Phase 2. Move guidemo over

Paths are relative to `source/guidemo/`.

## Fade buttons

Replace `AnimatedHoverButtonBuilder` + `HoverAnimConfig` with `ButtonBuilder`:

| Before                      | After                               |
|-----------------------------|-------------------------------------|
| `hoverBg`, `hoverBorder`    | `.hoverColors(bg, border)`          |
| `pressBg`                   | `.pressedColors(pressBg, border)`   |
| `actionEventId`             | `.action(id)`                       |

`border` in `pressedColors` is the hover border, so that it stays while pressed.

Users: `pages/button_system_page.d`, `pages/scrollbars_page.d`,
`pages/tabcontrol_page.d`, `pages/virtlist_page.d`.

## Wave buttons: `shimmer_system.d` (new, about 150 lines plus tests)

- `ShimmerComponent` (custom component): `baseBg`, `accentBg`, phase timer.
- `ShimmerSystem` (custom system):
  - Runs a 60 FPS timer only while some widget with the component has hover
    progress above 0; stops it when hidden, disabled or released.
  - Each tick: `applyHoverBg(w, lerpColor(baseBg, accentBg, wave))`, with the
    wave offset by the pointer position, as today.
- Four buttons use it: three on the gradient card and `sysPillWaveBtn`. They are
  `ButtonBuilder` buttons with the component added after `build`.
- Uses public yguilib API only.

## Clean up

- Delete `hover_button_system.d`; register `ShimmerSystem` in `guidemoapp.d`.
- `pages/button_system_page.d`: rewrite the card texts, which describe the old
  system. Keep the page name.
- Its test counts buttons by `AnimatedHoverButtonComponent`; use `PressAction`.
- Tests of the old system: ported in phase 1 or covered by `PressActionSystem`
  tests. Compare the list before deleting.

## Tests

- Shimmer: timer runs only while hovered; the background stays between the two
  colours; a press still wins; release and hide stop it.
- Page test: every button still has its tooltip and event.
