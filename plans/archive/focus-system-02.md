# Phase 02: focus ring + key actions (yguilib)

Overview: [focus-system.md](focus-system.md). Read `AGENTS.md` and
`codestyle.md` first. Phase 01 is done: `FocusSystem`
(`widget/internal/focus_system.d`) tracks the focused widget and
`focusVisible()`. `FocusControl` (`focusWidget`, `focusGroupWithName`,
`focusedWidget`, `clearFocus`) is available on `UiSystem` and on
`WidgetSystemHost`.

## Tasks
1. **Focus ring.** Add a new `widget/internal/focus_ring_system.d`:
   - Render-phase only. Add `focusRingSystemPriority = 50` in
     `widget/system.d` (between painter 0 and debug 100).
   - When FocusSystem reports a focused widget and `focusVisible()` is true,
     stroke its `VisibleWidget.absRect` from `ctx.visibleWidgets`,
     honouring `clipRect` (renderer `pushClipRect`). Skip drawing if the
     widget is not in the visible list.
   - Draw it like `widget/internal/debug_draw_system.d` does.
   - Style (color, width, inset, corner radius) lives as fields with sane
     defaults (a clear accent outline that is visible on dark and light
     backgrounds).
   - Register it in `internal/uisystem_impl.d` (in release builds too).
   - Make sure a focus or focus-visible change repaints: mark the old and
     new widgets with `update(visuals)` and repaint the root when needed.
2. **Buttons.** In `controls/button.d`:
   - `ButtonBuilder` attaches `Focus` by default, with a `.focusable(bool)`
     opt-out.
   - Scrollbar arrow buttons (`controls/scrollbars.d`) and TabControl arrow
     buttons (`controls/tabcontrol.d`) opt out; tabs stay focusable.
   - `ButtonSystem` handles Enter/Space (also keypad Enter) when
     `host.focusedWidget()` has a `ButtonComponent` and `inputEnabled`:
     - keyDown starts the press visuals (and `.press` trigger fires);
     - keyUp fires `actionEvent` for the `.release` trigger;
     - the key is consumed;
     - `ButtonRepeat` works while the key is held, as with the mouse.
   - Reuse the existing press-animation and `actionEvent` path; don't
     duplicate it.
3. **ScrollableTextBox.** In `controls/scrollable_textbox.d`:
   - Textbox root widgets get `Focus` by default.
   - `findKeyboardTarget` first tries the focused widget, or its nearest
     ancestor that is a textbox entry, then the existing fallbacks.
   - The controller needs focus access: pass it in the same way the
     `UiRegistry` is passed (see `registry`), or through an existing host.
4. **Tests**:
   - Enter/Space fire `actionEvent` only on the focused button.
   - A disabled focused button does nothing.
   - Arrow buttons are not focusable.
   - The textbox key target follows focus.
   - The ring system's draw decision follows keyboard vs mouse focus (test
     the state without GL). For any GL test, add
     `while (r.inTarget()) r.endTarget();` in a `scope(exit)` declared after
     the `destroy()` ones.
   - Every new module with unittests needs a Meson test entry using the
     shared `test_main.d`.

## Constraints
- `codestyle.md`: no overloads, no default params, 80 columns, `invariant`
  for non-null fields.
- `yguilib` stays independent of the apps. Internal modules use
  `package(yguilib):`.

## Done when
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
