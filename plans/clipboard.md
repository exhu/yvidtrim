# Plan: text clipboard API on UiSystem

TODO.md item 1: add text clipboard support (via SDL3) to `UiSystem`: send
text to the clipboard, get text from the clipboard (or null). TODO item 2
(composite input widget with cut/copy/paste) builds on this API.

## Decisions
- API lives on `UiSystem` via a small `ClipboardControl` interface (like
  `FocusControl`).
- Empty clipboard reads as `null`, never `""`.
- Headless `UiSystem` (no main window) uses an in-memory clipboard so
  clipboard code is unit-testable without SDL.
- Text only; no primary selection, no MIME data.

## Phases
| # | File             | Scope                                     | Status  |
|---|------------------|-------------------------------------------|---------|
| 1 | clipboard-01.md  | C wrapper, D binding, UiSystem API, tests | done    |

## Verification
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`

When the work is done, remove item 1 from TODO.md (phase 1).
