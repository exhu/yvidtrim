/**
 * Headless, GL-free editing logic for a single-line text edit widget:
 * caret and selection state, grapheme and word movement, deletion, and a
 * cache of caret x positions for hit-testing and drawing.
 */
module yguilib.widgets.internal.text_edit_state;

import yguilib.internal.allochelpers : ReusableArray;

package(yguilib):

/// Normalized selection range in UTF-8 byte indices (`start <= end`).
struct TextSelection {
  size_t start;
  size_t end;
}

/**
 * Editing state of a single-line text field.
 *
 * `text`, `cursor` and `anchor` are public for cheap reads; `cursor` and
 * `anchor` are UTF-8 byte indices that must stay on grapheme boundaries.
 * `anchor == cursor` means nothing is selected. Use the methods (or
 * `resetWithText`) to change them so that invariant holds.
 */
struct TextEditState {
  string text;
  size_t cursor;
  size_t anchor;

  /// Returns the normalized selection (empty when `!hasSelection()`).
  TextSelection getSelection() const {
    return cursor < anchor
      ? TextSelection(cursor, anchor)
      : TextSelection(anchor, cursor);
  }

  /// True when a non-empty range is selected.
  bool hasSelection() const {
    return cursor != anchor;
  }

  /**
   * Replaces the selection with `s` and places the cursor after it. `\r`,
   * `\n` and `\r\n` become single spaces since the field is single-line.
   */
  void insertText(string s) {
    const sel = getSelection();
    const ins = singleLineFromText(s);
    text = text[0 .. sel.start] ~ ins ~ text[sel.end .. $];
    cursor = nextBoundaryFromIndex(text, sel.start + ins.length);
    anchor = cursor;
  }

  /// Deletes the selection, or the grapheme before the cursor.
  void deleteBackward() {
    if (hasSelection()) {
      deleteSelection();
      return;
    }
    if (cursor == 0) {
      return;
    }
    removeRange(graphemeStartBefore(text, cursor), cursor);
  }

  /// Deletes the selection, or the grapheme after the cursor.
  void deleteForward() {
    if (hasSelection()) {
      deleteSelection();
      return;
    }
    if (cursor >= text.length) {
      return;
    }
    removeRange(cursor, graphemeEndFrom(text, cursor));
  }

  /// Deletes the selection, or back to the previous word start.
  void deleteWordBackward() {
    if (hasSelection()) {
      deleteSelection();
      return;
    }
    removeRange(wordLeftFromIndex(text, cursor), cursor);
  }

  /// Deletes the selection, or forward to the next word end.
  void deleteWordForward() {
    if (hasSelection()) {
      deleteSelection();
      return;
    }
    removeRange(cursor, wordRightFromIndex(text, cursor));
  }

  /**
   * Moves one grapheme left. Without `extend`, an existing selection
   * collapses to its start instead.
   */
  void moveLeft(bool extend) {
    if (!extend && hasSelection()) {
      collapseTo(getSelection().start);
      return;
    }
    const target = cursor == 0 ? 0 : graphemeStartBefore(text, cursor);
    placeCursor(target, extend);
  }

  /**
   * Moves one grapheme right. Without `extend`, an existing selection
   * collapses to its end instead.
   */
  void moveRight(bool extend) {
    if (!extend && hasSelection()) {
      collapseTo(getSelection().end);
      return;
    }
    const target = cursor >= text.length
      ? text.length
      : graphemeEndFrom(text, cursor);
    placeCursor(target, extend);
  }

  /// Moves to the previous word start (skips whitespace, then one class run).
  void moveWordLeft(bool extend) {
    placeCursor(wordLeftFromIndex(text, cursor), extend);
  }

  /// Moves to the next word end (skips whitespace, then one class run).
  void moveWordRight(bool extend) {
    placeCursor(wordRightFromIndex(text, cursor), extend);
  }

  /// Moves to the start of the text.
  void moveHome(bool extend) {
    placeCursor(0, extend);
  }

  /// Moves to the end of the text.
  void moveEnd(bool extend) {
    placeCursor(text.length, extend);
  }

  /**
   * Moves the cursor to `index`, clamped to the text and snapped back to a
   * grapheme boundary.
   */
  void moveTo(size_t index, bool extend) {
    placeCursor(boundaryFromIndex(text, index), extend);
  }

  /// Selects the whole text, cursor at the end.
  void selectAll() {
    anchor = 0;
    cursor = text.length;
  }

  /**
   * Selects the run of same-class characters (word, whitespace or
   * punctuation) around `index`; cursor goes to the run's end. At the text
   * end the run before `index` is used.
   */
  void selectWordAt(size_t index) {
    const i = boundaryFromIndex(text, index);
    if (text.length == 0) {
      collapseTo(0);
      return;
    }
    const cls = i < text.length
      ? charClassAt(text, i)
      : charClassBefore(text, i);
    size_t start = i;
    while (start > 0 && charClassBefore(text, start) == cls) {
      start = graphemeStartBefore(text, start);
    }
    size_t end = i;
    while (end < text.length && charClassAt(text, end) == cls) {
      end = graphemeEndFrom(text, end);
    }
    anchor = start;
    cursor = end;
  }

  /**
   * Replaces the text and sets `cursor` and `anchor`, each clamped to the
   * text and snapped back to a grapheme boundary.
   */
  void resetWithText(string text, size_t cursor, size_t anchor) {
    this.text = text;
    this.cursor = boundaryFromIndex(text, cursor);
    this.anchor = boundaryFromIndex(text, anchor);
  }

private:
  void placeCursor(size_t target, bool extend) {
    cursor = target;
    if (!extend) {
      anchor = target;
    }
  }

  void collapseTo(size_t index) {
    cursor = index;
    anchor = index;
  }

  void deleteSelection() {
    const sel = getSelection();
    removeRange(sel.start, sel.end);
  }

  void removeRange(size_t start, size_t end) {
    text = text[0 .. start] ~ text[end .. $];
    // The joined parts can form one grapheme, e.g. two flag halves.
    collapseTo(nextBoundaryFromIndex(text, start));
  }
}

/// Caret x position at a grapheme boundary.
struct CaretStop {
  size_t byteIndex;
  float x = 0;
}

/**
 * Caches the x position of every grapheme boundary of a text so caret
 * drawing and click hit-testing avoid re-measuring. Not copyable.
 */
struct CaretOffsets {
  /**
   * Measures each prefix `text[0 .. boundary]` with `measure` and stores
   * the boundary positions (boundary 0 has x = 0). Reuses the storage.
   */
  void rebuild(string text, scope float delegate(string prefix) measure) {
    assert(measure !is null);
    fText = text;
    stops.clear();
    stops.reserve(text.length + 1);
    stops.push(CaretStop(0, 0));
    size_t i = 0;
    while (i < text.length) {
      i = graphemeEndFrom(text, i);
      stops.push(CaretStop(i, measure(text[0 .. i])));
    }
  }

  /**
   * True when the cache was built from this exact string (same memory and
   * length), so the caller can skip `rebuild`.
   */
  bool matchesText(string text) const {
    return !stops.empty
      && text.ptr is fText.ptr
      && text.length == fText.length;
  }

  /**
   * Returns the x of the boundary at `byteIndex`; a mid-grapheme index
   * uses the preceding boundary, and indices past the end use the last.
   * Returns 0 before the first `rebuild`.
   */
  float xFromIndex(size_t byteIndex) const {
    if (stops.empty) {
      return 0;
    }
    const s = stops[];
    size_t lo = 0;
    size_t hi = s.length;
    // Find the last stop with byteIndex <= the requested index.
    while (hi - lo > 1) {
      const mid = lo + (hi - lo) / 2;
      if (s[mid].byteIndex <= byteIndex) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return s[lo].x;
  }

  /**
   * Returns the byte index of the boundary nearest to `x`: positions at or
   * past the midpoint between two boundaries go to the right one. Clamped
   * to the first and last boundaries. Returns 0 before the first `rebuild`.
   */
  size_t indexFromX(float x) const {
    if (stops.empty) {
      return 0;
    }
    const s = stops[];
    // Find the first stop with x >= the requested x.
    size_t lo = 0;
    size_t hi = s.length;
    while (lo < hi) {
      const mid = lo + (hi - lo) / 2;
      if (s[mid].x < x) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo == 0) {
      return s[0].byteIndex;
    }
    if (lo == s.length) {
      return s[$ - 1].byteIndex;
    }
    const midX = (s[lo - 1].x + s[lo].x) * 0.5f;
    return x < midX ? s[lo - 1].byteIndex : s[lo].byteIndex;
  }

  /// Width of the whole text (0 before the first `rebuild`).
  float getTotalWidth() const {
    return stops.empty ? 0 : stops[$ - 1].x;
  }

private:
  string fText;
  ReusableArray!CaretStop stops;
}

private:

enum CharClass {
  space,
  word,
  punct,
}

CharClass charClassFromChar(dchar c) {
  import std.uni : isAlphaNum, isWhite;

  if (isWhite(c)) {
    return CharClass.space;
  }
  if (c == '_' || isAlphaNum(c)) {
    return CharClass.word;
  }
  return CharClass.punct;
}

CharClass charClassAt(string text, size_t index) {
  import std.utf : decode;

  size_t i = index;
  return charClassFromChar(decode(text, i));
}

CharClass charClassBefore(string text, size_t index) {
  return charClassAt(text, graphemeStartBefore(text, index));
}

size_t wordLeftFromIndex(string text, size_t index) {
  size_t i = index;
  while (i > 0 && charClassBefore(text, i) == CharClass.space) {
    i = graphemeStartBefore(text, i);
  }
  if (i == 0) {
    return 0;
  }
  const cls = charClassBefore(text, i);
  while (i > 0 && charClassBefore(text, i) == cls) {
    i = graphemeStartBefore(text, i);
  }
  return i;
}

size_t wordRightFromIndex(string text, size_t index) {
  size_t i = index;
  while (i < text.length && charClassAt(text, i) == CharClass.space) {
    i = graphemeEndFrom(text, i);
  }
  if (i >= text.length) {
    return text.length;
  }
  const cls = charClassAt(text, i);
  while (i < text.length && charClassAt(text, i) == cls) {
    i = graphemeEndFrom(text, i);
  }
  return i;
}

/// Clamps `index` to `text` and snaps it back to a grapheme boundary.
size_t boundaryFromIndex(string text, size_t index) {
  return index >= text.length
    ? text.length
    : graphemeStartBefore(text, index + 1);
}

/// Clamps `index` to `text` and moves it on to the next grapheme boundary
/// unless it is on one already.
size_t nextBoundaryFromIndex(string text, size_t index) {
  const start = boundaryFromIndex(text, index);
  return start >= index ? start : graphemeEndFrom(text, start);
}

/// Returns the end of the grapheme that starts at `index`, which must be a
/// grapheme boundary before the end of `text`.
size_t graphemeEndFrom(string text, size_t index) {
  import std.uni : graphemeStride;

  assert(index < text.length);
  const next = index + 1;
  if (text[index] < 0x80 && text[index] != '\r' &&
      (next == text.length || text[next] < 0x80)) {
    return next; // plain ASCII, the common case
  }
  return index + graphemeStride(text, index);
}

/**
 * Returns the start of the grapheme that contains the byte before `index`
 * (`0 < index <= text.length`). Graphemes can only be found going forward
 * (flags are pairs, for example), so this scans from the closest earlier
 * place that is always a boundary: between two ASCII characters.
 */
size_t graphemeStartBefore(string text, size_t index) {
  assert(index > 0 && index <= text.length);
  size_t start = index - 1;
  while (start > 0 && (text[start] >= 0x80 || text[start - 1] >= 0x80 ||
      text[start] == '\n')) {
    start--;
  }
  while (true) {
    const end = graphemeEndFrom(text, start);
    if (end >= index) {
      return start;
    }
    start = end;
  }
}

/// Returns `s` with `\r\n`, `\r` and `\n` each replaced by one space.
string singleLineFromText(string s) {
  import std.algorithm.searching : any;

  if (!s.any!(c => c == '\r' || c == '\n')) {
    return s;
  }
  char[] result;
  result.reserve(s.length);
  for (size_t i = 0; i < s.length; i++) {
    const c = s[i];
    if (c == '\r' && i + 1 < s.length && s[i + 1] == '\n') {
      continue;
    }
    result ~= (c == '\r' || c == '\n') ? ' ' : c;
  }
  return cast(string) result;
}

version (unittest) {
  TextEditState stateWithText(string text, size_t cursor, size_t anchor) {
    TextEditState st;
    st.resetWithText(text, cursor, anchor);
    return st;
  }
}

unittest {
  // Insert into empty, then in the middle, then replace a selection.
  TextEditState st;
  st.insertText("hello");
  assert(st.text == "hello" && st.cursor == 5 && !st.hasSelection());
  st.moveTo(2, false);
  st.insertText("XY");
  assert(st.text == "heXYllo" && st.cursor == 4);
  st.moveTo(1, false);
  st.moveTo(4, true);
  assert(st.getSelection() == TextSelection(1, 4));
  st.insertText("_");
  assert(st.text == "h_llo" && st.cursor == 2 && st.anchor == 2);
}

unittest {
  // Newlines become spaces.
  TextEditState st;
  st.insertText("a\r\nb\nc\rd");
  assert(st.text == "a b c d");
  assert(st.cursor == 7);
}

unittest {
  // Backspace and delete at the edges.
  auto st = stateWithText("abc", 0, 0);
  st.deleteBackward();
  assert(st.text == "abc" && st.cursor == 0);
  st.deleteForward();
  assert(st.text == "bc" && st.cursor == 0);
  st.moveEnd(false);
  st.deleteForward();
  assert(st.text == "bc" && st.cursor == 2);
  st.deleteBackward();
  assert(st.text == "b" && st.cursor == 1);
}

unittest {
  // With a selection, deletes remove only the selection.
  auto st = stateWithText("foo bar baz", 4, 7);
  st.deleteWordBackward();
  assert(st.text == "foo  baz" && st.cursor == 4 && st.anchor == 4);
  st = stateWithText("foo bar baz", 7, 4);
  st.deleteForward();
  assert(st.text == "foo  baz" && st.cursor == 4);
}

unittest {
  // Multibyte stepping and deleting whole graphemes.
  // "a"=1, "é"=2, "€"=3, "😀"=4, "b"=1 bytes.
  enum s = "aé€😀b";
  static assert(s.length == 11);
  auto st = stateWithText(s, 0, 0);
  size_t[] seen;
  foreach (_; 0 .. 6) {
    st.moveRight(false);
    seen ~= st.cursor;
  }
  assert(seen == [1, 3, 6, 10, 11, 11]);
  seen = [];
  foreach (_; 0 .. 6) {
    st.moveLeft(false);
    seen ~= st.cursor;
  }
  assert(seen == [10, 6, 3, 1, 0, 0]);

  st.moveTo(10, false);
  st.deleteBackward();
  assert(st.text == "aé€b" && st.cursor == 6);
  st.moveTo(1, false);
  st.deleteForward();
  assert(st.text == "a€b" && st.cursor == 1);

  // moveTo snaps into a grapheme back to its start.
  st = stateWithText(s, 0, 0);
  st.moveTo(8, false);
  assert(st.cursor == 6);
  st.moveTo(100, false);
  assert(st.cursor == 11);
}

unittest {
  // Word movement across "foo bar.baz  qux".
  //  0123456789012345
  enum s = "foo bar.baz  qux";
  auto st = stateWithText(s, 0, 0);
  size_t[] seen;
  foreach (_; 0 .. 7) {
    st.moveWordRight(false);
    seen ~= st.cursor;
  }
  assert(seen == [3, 7, 8, 11, 16, 16, 16]);
  seen = [];
  foreach (_; 0 .. 7) {
    st.moveWordLeft(false);
    seen ~= st.cursor;
  }
  assert(seen == [13, 8, 7, 4, 0, 0, 0]);
}

unittest {
  // Word deletion across "foo bar.baz  qux".
  enum s = "foo bar.baz  qux";
  auto st = stateWithText(s, s.length, s.length);
  st.deleteWordBackward();
  assert(st.text == "foo bar.baz  " && st.cursor == 13);
  st.deleteWordBackward();
  assert(st.text == "foo bar." && st.cursor == 8);
  st.deleteWordBackward();
  assert(st.text == "foo bar" && st.cursor == 7);

  st = stateWithText(s, 0, 0);
  st.deleteWordForward();
  assert(st.text == " bar.baz  qux" && st.cursor == 0);
  st.deleteWordForward();
  assert(st.text == ".baz  qux");
  st.moveTo(4, false);
  st.deleteWordForward();
  assert(st.text == ".baz" && st.cursor == 4);
}

unittest {
  // Extending selections and collapsing on plain Left/Right.
  auto st = stateWithText("hello world", 2, 2);
  st.moveRight(true);
  st.moveRight(true);
  assert(st.getSelection() == TextSelection(2, 4) && st.cursor == 4);
  st.moveLeft(false);
  assert(st.cursor == 2 && !st.hasSelection());

  st.moveWordRight(true);
  assert(st.anchor == 2 && st.cursor == 5);
  st.moveRight(false);
  assert(st.cursor == 5 && !st.hasSelection());

  // Backward selection: cursor before anchor.
  st.moveLeft(true);
  st.moveLeft(true);
  assert(st.getSelection() == TextSelection(3, 5) && st.cursor == 3);
  st.moveRight(false);
  assert(st.cursor == 5 && st.anchor == 5);

  st.moveHome(true);
  assert(st.getSelection() == TextSelection(0, 5));
  st.moveEnd(true);
  assert(st.getSelection() == TextSelection(5, 11));
  st.moveHome(false);
  assert(st.cursor == 0 && !st.hasSelection());
}

unittest {
  // selectWordAt, selectAll and resetWithText clamping.
  enum s = "foo bar.baz  qux";
  auto st = stateWithText(s, 0, 0);
  st.selectWordAt(5);
  assert(st.getSelection() == TextSelection(4, 7) && st.cursor == 7);
  st.selectWordAt(7);
  assert(st.getSelection() == TextSelection(7, 8));
  st.selectWordAt(12);
  assert(st.getSelection() == TextSelection(11, 13));
  st.selectWordAt(s.length);
  assert(st.getSelection() == TextSelection(13, 16));
  st.selectWordAt(1000);
  assert(st.getSelection() == TextSelection(13, 16));

  st.selectAll();
  assert(st.anchor == 0 && st.cursor == s.length);

  st = stateWithText("", 0, 0);
  st.selectWordAt(3);
  assert(st.cursor == 0 && st.anchor == 0);
  st.selectAll();
  assert(!st.hasSelection());

  st = stateWithText("aé€", 50, 4);
  assert(st.cursor == 6 && st.anchor == 3);
  st = stateWithText("aé€", 2, 0);
  assert(st.cursor == 1 && st.anchor == 0);
}

unittest {
  // CaretOffsets with a fake monospace measurer.
  import std.range : walkLength;

  const string s = "aé€😀b";
  float measure(string p) {
    return 10.0f * p.walkLength;
  }

  CaretOffsets co;
  assert(!co.matchesText(s));
  assert(co.getTotalWidth() == 0 && co.indexFromX(5) == 0);
  co.rebuild(s, &measure);
  assert(co.matchesText(s));
  assert(!co.matchesText(s[0 .. 3]));
  assert(!co.matchesText("aé€😀b".idup));
  assert(co.getTotalWidth() == 50);

  assert(co.xFromIndex(0) == 0);
  assert(co.xFromIndex(1) == 10);
  assert(co.xFromIndex(3) == 20);
  assert(co.xFromIndex(6) == 30);
  assert(co.xFromIndex(10) == 40);
  assert(co.xFromIndex(11) == 50);
  assert(co.xFromIndex(8) == 30); // mid-grapheme -> preceding boundary
  assert(co.xFromIndex(99) == 50);

  assert(co.indexFromX(-20) == 0);
  assert(co.indexFromX(4.9f) == 0);
  assert(co.indexFromX(5) == 1); // midpoint goes right
  assert(co.indexFromX(14) == 1);
  assert(co.indexFromX(16) == 3);
  assert(co.indexFromX(30) == 6);
  assert(co.indexFromX(44) == 10);
  assert(co.indexFromX(46) == 11);
  assert(co.indexFromX(500) == 11);

  // Rebuild reuses storage and handles empty text.
  co.rebuild("", &measure);
  assert(co.getTotalWidth() == 0);
  assert(co.indexFromX(30) == 0 && co.xFromIndex(3) == 0);
}

version (unittest) {
  // Graphemes of several code points, with their UTF-8 lengths.
  enum accentE = "e\u0301"; // 3: e, combining acute
  enum family = "\U0001F469\u200D\U0001F469\u200D\U0001F467"; // 18: ZWJ
  enum thumb = "\U0001F44D\U0001F3FD"; // 8: thumbs up, skin tone
  enum flagDe = "\U0001F1E9\U0001F1EA"; // 8: two regional indicators
  enum flagFr = "\U0001F1EB\U0001F1F7"; // 8
}

unittest {
  // Left and Right step over whole graphemes, also between adjacent flags.
  enum s = "a" ~ accentE ~ family ~ thumb ~ flagDe ~ flagFr ~ "b";
  const size_t[] bounds = [0, 1, 4, 22, 30, 38, 46, 47];
  static assert(s.length == 47);
  auto st = stateWithText(s, 0, 0);
  foreach (b; bounds[1 .. $]) {
    st.moveRight(false);
    assert(st.cursor == b);
  }
  foreach_reverse (b; bounds[0 .. $ - 1]) {
    st.moveLeft(false);
    assert(st.cursor == b);
  }

  // Any index inside a grapheme snaps back to its start.
  size_t expected = 0;
  foreach (i; 0 .. s.length + 1) {
    if (expected + 1 < bounds.length && bounds[expected + 1] == i) {
      expected++;
    }
    st.moveTo(i, false);
    assert(st.cursor == bounds[expected]);
  }
}

unittest {
  // Backspace and Delete remove whole graphemes.
  auto st = stateWithText("a" ~ family ~ flagDe ~ flagFr, 100, 100);
  st.deleteBackward();
  assert(st.text == "a" ~ family ~ flagDe);
  st.deleteBackward();
  assert(st.text == "a" ~ family);
  st.deleteBackward();
  assert(st.text == "a" && st.cursor == 1);

  st = stateWithText(accentE ~ thumb ~ "b", 0, 0);
  st.deleteForward();
  assert(st.text == thumb ~ "b" && st.cursor == 0);
  st.deleteForward();
  assert(st.text == "b" && st.cursor == 0);
}

unittest {
  // The cursor stays on a boundary when an edit joins its neighbours.
  auto st = stateWithText(flagDe[4 .. $], 0, 0);
  st.insertText(flagDe[0 .. 4]);
  assert(st.text == flagDe && st.cursor == 8 && st.anchor == 8);

  st = stateWithText(flagDe[0 .. 4] ~ "x" ~ flagDe[4 .. $], 5, 5);
  st.deleteBackward();
  assert(st.text == flagDe && st.cursor == 8 && st.anchor == 8);

  // A combining mark typed on its own joins the letter before it.
  st = stateWithText("e", 1, 1);
  st.insertText("\u0301");
  assert(st.cursor == 3);
  st.moveLeft(false);
  assert(st.cursor == 0);
}

unittest {
  // A combining mark does not end a word.
  enum s = "caf" ~ accentE ~ "s ok"; // "cafés" is 7 bytes long
  auto st = stateWithText(s, 0, 0);
  st.moveWordRight(false);
  assert(st.cursor == 7);
  st.moveWordLeft(false);
  assert(st.cursor == 0);
  st.selectWordAt(4);
  assert(st.getSelection() == TextSelection(0, 7));
  st.deleteWordForward();
  assert(st.text == " ok");
}

unittest {
  // Caret stops exist only between graphemes; CR LF is one grapheme.
  float measure(string p) {
    return p.length;
  }

  CaretOffsets co;
  co.rebuild("a" ~ family ~ "b", &measure);
  assert(co.indexFromX(9) == 1 && co.indexFromX(11) == 19);
  assert(co.xFromIndex(8) == 1 && co.xFromIndex(19) == 19);

  assert(boundaryFromIndex("a\r\nb", 2) == 1);
  assert(graphemeStartBefore("a\r\nb", 3) == 1);
}
