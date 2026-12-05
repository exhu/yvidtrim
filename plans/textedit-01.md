# Phase 1: pure text edit state and caret offsets

Overview: `plans/textedit.md`. Read `AGENTS.md` and `codestyle.md` first and
follow them. In particular:
- no overloads, no default parameter values, no `out` parameters
- 80 columns, 2-space indent
- `package(yguilib):` in `internal/` modules
- use the skill scripts (search-code, inspect-tree, build-and-test), not raw
  shell grep, find, or chains

## Goal
Create `yguilib/source/yguilib/controls/internal/text_edit_state.d`
(module `yguilib.controls.internal.text_edit_state`). It holds the headless,
GL-free editing logic for a single-line text edit widget. Phase 2 builds the
widget system on top of it.

## API (adjust names only if codestyle requires it)
- `struct TextSelection { size_t start; size_t end; }` (start <= end).
- `struct TextEditState`
  - Fields: `string text`, `size_t cursor`, `size_t anchor`.
    - All three are UTF-8 byte indices, always on code-point boundaries.
    - `anchor == cursor` means nothing is selected.
  - `TextSelection selection() const`; `bool hasSelection() const`.
  - `void insertText(string s)` replaces the selection and moves the cursor
    after the insert. Newlines (`\r`, `\n`) become spaces because the field
    is single-line.
  - `void deleteBackward()`, `void deleteForward()`, `void
    deleteWordBackward()` and `void deleteWordForward()`.
    - With a selection, each of them deletes the selection only.
  - Movement, each taking `bool extend`. When it is false, the selection is
    cleared: Left and Right collapse to the selection edge, as in common
    editors.
    - `moveLeft`, `moveRight`
    - `moveWordLeft`, `moveWordRight`
    - `moveHome`, `moveEnd`
  - `void moveTo(size_t index, bool extend)` (clamps to the text and snaps to
    a code-point boundary).
  - `void selectAll()`, `void selectWordAt(size_t index)`.
  - `void resetWithText(string text, size_t cursor, size_t anchor)` (clamps
    and snaps).
  - Step by code point with `std.utf.stride` and `strideBack`.
  - Word classes: alphanumeric (`std.uni.isAlphaNum`) or `_` counts as a
    word, whitespace as space, anything else as punctuation.
  - A word move skips whitespace, then a run of the same class.
- `struct CaretOffsets`: caches the x position of each code-point boundary.
  - `void rebuild(string text, scope float delegate(string prefix) measure)`
    measures each prefix `text[0 .. boundary]` and stores `(byteIndex, x)`
    pairs in a reused array. Boundary 0 has x = 0.
  - `bool matchesText(string text) const` (the caller skips the rebuild when
    the text is unchanged; compare by identity and length).
  - `float xFromIndex(size_t byteIndex) const`.
  - `size_t indexFromX(float x) const`: the nearest boundary (midpoint
    rule), clamped.
  - `float totalWidth() const`.

## Tests (unittest blocks in the module)
Use a fake monospace measurer, `(string p) => 10.0f * p.walkLength`.
Cover:
- inserting and replacing a selection
- backspace and delete at the edges
- multibyte text (`"aé€😀b"`): stepping and deleting whole code points
- word movement and deletion across `"foo bar.baz  qux"`
- `extend` selections and collapsing on a plain Left or Right
- `selectWordAt`, `selectAll`, and `resetWithText` clamping
- `CaretOffsets`: `indexFromX` midpoint rounding and clamping beyond the
  ends, and `xFromIndex` on multibyte text

## Build
Add the file to `yguilib/meson.build` `yguilib_src`, next to the other
`controls/internal/*.d` entries. Its tests run in the existing `yguilib_test`.

## Verify
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` must
  pass.
- Report the files changed and the test results.
