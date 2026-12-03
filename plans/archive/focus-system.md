# Plan: focus system (TODO.md item 1)

## Context
`FocusSystem` (`yguilib/source/yguilib/widget/internal/focus_system.d`) and
`FocusControl.push/popFocusRoot` (`uisystem_impl.d`) are stubs. The `Focus`
component (`widget/input_components.d`) and the builder setters
(`builder.d` `focus/focusSkip/focusRoot`) exist, but nothing uses them. The
TODO asks for:
- focus groups: Tab/Shift+Tab cycle inside a group;
- a hotkey to jump between groups;
- explicit focus by group name;
- mouse focus.

A group starts at a widget whose `Focus.focusRoot` is set. It covers that
widget and its descendants, up to the next nested `focusRoot`.

Decisions:
- F6 / Shift+F6 jumps between groups.
- guidemo page cycling moves from Tab to Ctrl+Tab / Ctrl+Shift+Tab.
- FocusSystem draws the focus ring (focus-visible), and also sends
  focusIn/focusOut view events.
- Enter/Space presses the focused button, and ScrollableTextBox scroll keys
  go to the focused textbox first.
- The focus tree comes from the widget tree only: `pushFocusRoot`/
  `popFocusRoot` are removed. `modalRoot` sets the scope.

## Phases
| # | File | Scope | Status |
|---|------|-------|--------|
| 01 | [focus-system-01.md](focus-system-01.md) | Core FocusSystem + API | done |
| 02 | [focus-system-02.md](focus-system-02.md) | Focus ring + key actions | done |
| 03 | [focus-system-03.md](focus-system-03.md) | Apps, docs, TODO | done |

## Verification
- After each phase, run
  `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`.
- Smoke-test steps are listed in phase 03.
