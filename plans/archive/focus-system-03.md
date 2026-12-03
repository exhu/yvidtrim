# Phase 03: apps, docs, TODO

Overview: [focus-system.md](focus-system.md). Read `AGENTS.md` and
`codestyle.md` first. Phases 01 and 02 are done. yguilib has:
- `FocusSystem`: Tab/Shift+Tab inside a group, F6/Shift+F6 between groups,
  mouse focus, `modalRoot` scope;
- a focus ring;
- `FocusControl` on `UiSystem`;
- focusable buttons with Enter/Space;
- focus-aware ScrollableTextBox.

App controllers see key events before the FocusSystem, so they must not
consume Tab or F6.

## Tasks
1. **guidemo page keys.** In `source/guidemo/controller.d`
   (`handleGlobalKeyDown`, `isKey(ev, Keycode.tab, ...)`):
   - plain Tab no longer switches pages;
   - Ctrl+Tab goes to the next page and Ctrl+Shift+Tab to the previous one,
     both wrapping (use `KeyShortcut`);
   - update any footer, help text or docs that mention Tab for pages (use
     the `search-code` skill).
2. **guidemo groups.**
   - Mark the page tab bar and the page content area as `focusRoot` groups
     with `focusGroupName`s (e.g. "pages", "content").
   - Note from phase 01: a `focusRoot` widget is itself a focusable member
     unless `skip` is set. Give container/panel group roots
     `focusSkip(true)`.
   - Make sure the button pages show Tab cycling between several buttons
     and F6 jumping between groups.
   - Make sure the scrollable textbox demo can be focused.
3. **yvidtrim.** In `source/yvidtrim/uitree/`:
   - Mark the tool areas that hold focusable controls as named focus groups.
   - If there are no focusable controls, change nothing and say so in the
     report.
   - Check that existing yvidtrim shortcuts don't consume Tab or F6.
4. **ARCHITECTURE.md**:
   - Update the input-dispatch diagram (FocusSystem: Tab/F6/click focus;
     FocusRingSystem in render).
   - Update the "Input flags" keyboard sentence (no longer "planned"; state
     the focus rules briefly).
   - Update the `widget/internal` listing.
   - Keep the file under 250 lines and 80 columns.
5. **TODO.md**: remove the first item ("implement focus system ...") and the
   `-- focus system (tab/shift-tab)` sub-bullet.

## Verification
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
- Run `run_verify.d --run guidemo` (with `SDL_LOGGING=app=trace`) at least
  as a launch smoke test. Interactive checks for the user:
  - Tab/Shift+Tab cycle the buttons and the ring follows.
  - F6/Shift+F6 jump between groups.
  - Enter/Space press the focused button.
  - Clicking focuses without a ring.
  - Ctrl+Tab switches pages.
  - Textbox keys go to the focused textbox.
