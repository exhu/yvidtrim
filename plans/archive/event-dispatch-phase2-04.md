# Phase 04: Docs, `TODO.md` Cleanup, and Full Verification

Update architecture/API documentation to match the new dispatch behavior, remove
the completed `TODO.md` item, and run full verification.

## Changes

1. **Documentation updates:**
   - Update `ARCHITECTURE.md` (keeping under 250 lines) if any new
     `WidgetSystem` (e.g. `TextInputKeySystem`) or `MouseEvent.mouseWheel`
     data-flow detail belongs there.
   - Update docstrings in `yguilib/source/yguilib/widget/widget_view.d`,
     `yguilib/source/yguilib/controls/dialog.d`, and
     `yguilib/source/yguilib/controls/popup_menu.d` to reflect that composite
     controllers rely on `WidgetSystem`s + `AppEvent.Kind.view` rather than
     `inputUnderModal = true`.
   - Mark `documentation/event-dispatch-followup.md` as resolved or update its
     status if kept as reference.
2. **`TODO.md` cleanup:**
   - Remove the `event-dispatch phase 2 follow-up` item from `TODO.md`.
3. **Final verification:**
   - Run `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`.
   - Smoke-test `yvidtrim` and `guidemo` if needed via `run_verify.d --run`.

## Verification

- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` exits `0`
  with all static checks, build, and Meson tests passing.
