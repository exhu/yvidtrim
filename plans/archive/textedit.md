# Plan: single-line TextEdit component + guidemo page

TODO.md item 1: a single-line text edit control backed by a `VersionedModel`.
While focused, the widget edits a local draft. When editing finishes (Enter
or focus lost) it sends a `textEdited` view event carrying the new text. The
controller validates it, then commits it to the model or rejects it, and the
field shows the model text.

Requirements:
- cursor and selection display taken from the model fields
- mouse drag and double-click selection, with selection events
- cursor-moving keys
- typing over a selection

Clipboard support is out of scope; it belongs to the later composite widget.

## Decisions
- Key routing: `UiSystem.textInputActive()` is a query flag. Controllers with
  global shortcuts (guidemo `DemoController`: digits, Q, Esc) skip them while
  it is true. Key and text events still reach `TextEditSystem` through the
  normal pipeline.
- Replacing a selection only edits the draft. The controller sees the result
  in the same `textEdited` event when editing finishes.
- Text measuring: per-prefix measurement cached in `CaretOffsets`, with an
  injected measurer so tests can run headless.

## Phases
| # | File                | Scope                                   | Status  |
|---|---------------------|-----------------------------------------|---------|
| 1 | textedit-01.md      | Pure edit state + caret offsets         | done    |
| 2 | textedit-02.md      | Model, component, builder, system, keys | done    |
| 3 | textedit-03.md      | Mouse selection + selection events      | done    |
| 4 | textedit-04.md      | guidemo page, DemoController, docs      | done    |

## Verification (every phase)
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
- `rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit`

When the work is done, remove item 1 from TODO.md (phase 4).
