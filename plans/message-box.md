# MessageBox-like dialogs for yguilib

## Context
TODO.md asks for Win32 `MessageBox` equivalents in yguilib (all options,
vector icons) with a guidemo demo tab. yguilib already has the dialog stack
(`controls/dialog.d`) but no ready-made message box. You also asked for the
message text to be selectable read-only text in the normal (not muted)
colour, with optional wrap/multiline.

## Scope
- Button sets: OK, OK/Cancel, Abort/Retry/Ignore, Yes/No/Cancel, Yes/No,
  Retry/Cancel, Cancel/Try Again/Continue; optional Help (box stays open).
- Icons: none, error, question, warning, info. One colour with the symbol
  cut out, theme coloured.
- Default button 1-4 (Help counts as the last one); Enter presses it unless
  another button has focus.
- Esc and header Close: Cancel if present; OK for an OK-only box; otherwise
  Esc is ignored and there is no Close button (Win32 rules).
- Ctrl+C copies the selected message text, or else title + message + button
  captions.
- Letter keys (no underlines drawn): Y N, A R I, T C, H for Help.
- Left out: arrow-key focus, right alignment, RTL, system/task modality and
  other OS-window flags.

## Phases
| Phase | File | Status |
|-------|------|--------|
| 1. Selectable read-only text | `message-box-01.md` | done |
| 2. Message box control | `message-box-02.md` | pending |
| 3. Guidemo tab, docs | `message-box-03.md` | pending |

## Verification
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
- Unittests: every button set and its results, Esc rules, default button via
  Enter, letter keys, both Ctrl+C cases, selection, wrap and fit sizing.
- Run `_build/guidemo` and check by hand: all icons in the three themes,
  mouse selection, long text wrapping, Tab order.
