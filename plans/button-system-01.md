# Phase 1. `StateLook`: the animation

- `widgets/state_look_comp.d`: `StateLook` component, taking from
  `ButtonComponent`: `style` (the existing `ButtonStyle`), `isChecked`, applied
  state, press timer/progress, `restColors`, `resetPress`, sync functions.
  `applyButtonRestColors` becomes `applyRestColors(w, colors)`.
- `widgets/internal/state_look_system.d`: `StateLookSystem`
  - `preLayout`: compare each visible widget's pressed (nearest `PressState`,
    `pressStateFromWidget`), enabled and checked state with what was applied;
    start a fade or apply colours. Repeat the enabled sync in `postLayout`.
  - `onTimer`: `stepComponent` / `applyPressVisuals` moved from `ButtonSystem`.
  - Reuse `ButtonAnimDriver` from `press_support.d`, renamed `WidgetAnimDriver`.
- Make the sink a paint offset (`gui-arc-review.md`, section 5): add
  `Widget.contentOffset`, used only in `widget_painter.d` for the content rect.
  Clamp it to the bottom padding as now. This removes `basePadding` and the
  up to four full layouts per click.
- `ButtonBuilder` adds `StateLook` and `PressState`. Until phase 2
  `ButtonSystem` still tracks presses and sets `PressState` via `PressMark`.
