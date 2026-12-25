/**
 * Grapheme boundaries in UTF-8 text. A grapheme is what a reader sees as one
 * character; it can have several code points (emoji sequences, flags, letters
 * with combining marks). Used by text editing, wrapping and truncation.
 *
 * Malformed UTF-8 (possible in file names) does not throw: each broken
 * sequence counts as one grapheme.
 */
module yguilib.widgets.internal.graphemes;

package(yguilib):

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
  import std.utf : UTFException;

  assert(index < text.length);
  const next = index + 1;
  if (text[index] < 0x80 && text[index] != '\r' &&
      (next == text.length || text[next] < 0x80)) {
    return next; // plain ASCII, the common case
  }
  try {
    return index + graphemeStride(text, index);
  } catch (UTFException) {
    size_t end = next;
    while (end < text.length && (text[end] & 0xC0) == 0x80) {
      end++;
    }
    return end;
  }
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

unittest {
  // "e" + combining acute (3 bytes), a flag (8 bytes), then ASCII.
  enum s = "e\u0301\U0001F1E9\U0001F1EAb";
  static assert(s.length == 12);
  assert(graphemeEndFrom(s, 0) == 3 && graphemeEndFrom(s, 3) == 11);
  assert(graphemeStartBefore(s, 12) == 11);
  assert(graphemeStartBefore(s, 11) == 3 && graphemeStartBefore(s, 3) == 0);
  assert(boundaryFromIndex(s, 7) == 3 && nextBoundaryFromIndex(s, 7) == 11);
  assert(boundaryFromIndex(s, 99) == 12 && nextBoundaryFromIndex(s, 3) == 3);
  assert(boundaryFromIndex("", 0) == 0);

  // CR LF is one grapheme.
  assert(boundaryFromIndex("a\r\nb", 2) == 1);
  assert(graphemeStartBefore("a\r\nb", 3) == 1);
}

unittest {
  // Malformed UTF-8: every step advances and nothing throws.
  foreach (s; ["a\xFFb", "\x80\x80", "ab\xF0\x9F", "e\xCC", "\xFF\xFE"]) {
    size_t i = 0;
    while (i < s.length) {
      const end = graphemeEndFrom(s, i);
      assert(end > i && end <= s.length);
      assert(graphemeStartBefore(s, end) == i);
      i = end;
    }
  }
}
