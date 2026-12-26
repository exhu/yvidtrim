module yguilib.widgets.internal.layout_text;

package(yguilib):
import std.array : replace;
import std.string : indexOfAny, splitLines, stripRight;

import yguilib.render.renderer : Renderer;
import yguilib.render.font : Font;
import yguilib.render.render_types : PointF;
import yguilib.widgets.internal.graphemes : boundaryFromIndex, graphemeEndFrom;

/// A formatted single line of text with measured width and horizontal offset.
struct FormattedTextLine {
  string text;
  float width = 0.0f;
  float xOffset = 0.0f;
}

/// Result of laying out text lines, including whether text was truncated.
struct TextLayoutResult {
  FormattedTextLine[] lines;
  bool truncated;
}

/// Horizontal text alignment options.
enum TextAlignment {
  left,
  center,
  right,
}

/// Parameters for `layoutTextLines` and `measureTextContentSize`.
struct TextLayoutParams {
  string caption;
  bool multiline;
  bool overflowEllipsis;
  TextAlignment alignment = TextAlignment.left;
  float availableWidth = 0.0f;
  float availableHeight = 0.0f;

  ref TextLayoutParams withCaption(string caption) return {
    this.caption = caption;
    return this;
  }

  ref TextLayoutParams withMultiline(bool multiline) return {
    this.multiline = multiline;
    return this;
  }

  ref TextLayoutParams withEllipsis(bool overflowEllipsis) return {
    this.overflowEllipsis = overflowEllipsis;
    return this;
  }

  ref TextLayoutParams withAlignment(TextAlignment alignment) return {
    this.alignment = alignment;
    return this;
  }

  ref TextLayoutParams withAvailableSize(float width, float height) return {
    this.availableWidth = width;
    this.availableHeight = height;
    return this;
  }
}

/// Normalizes newlines ('\r\n', '\r', '\n') to spaces.
string sanitizeSingleLine(string text) {
  if (text.indexOfAny("\r\n") < 0) {
    return text;
  }
  return text.replace("\r\n", " ").replace("\r", " ").replace("\n", " ");
}

/// Place of an access key in laid out text: bytes `[start, end)` of a line.
struct AccessKeyPlace {
  size_t line;
  size_t start;
  size_t end;

  /// True if the key is not in the text.
  bool isNone() const nothrow @safe @nogc {
    return start == end;
  }
}

/**
 * Returns the letter to underline for the access key `key` (lower-case ASCII):
 * the first one that starts a word, else the first one, ignoring case. `lines`
 * is the layout of `caption`. There is none if the ellipsis has cut it off.
 */
AccessKeyPlace accessKeyPlaceFromLines(
  in FormattedTextLine[] lines, string caption, bool multiline, char key
) {
  if (!multiline) {
    const string whole = sanitizeSingleLine(caption);
    const KeyIndex found = accessKeyIndexFromText(whole, key);
    if (lines.length == 0 || found.index < 0) {
      return AccessKeyPlace.init;
    }
    // Another occurrence is no substitute for the cut one.
    const string shown = lines[0].text;
    const size_t end = found.index + 1;
    return shown.length >= end && shown[0 .. end] == whole[0 .. end]
      ? AccessKeyPlace(0, found.index, graphemeEndFrom(shown, found.index))
      : AccessKeyPlace.init;
  }
  AccessKeyPlace first;
  foreach (i, const ref line; lines) {
    const KeyIndex found = accessKeyIndexFromText(line.text, key);
    if (found.index < 0 || (!first.isNone() && !found.startsWord)) {
      continue;
    }
    first = AccessKeyPlace(
      i, found.index, graphemeEndFrom(line.text, found.index)
    );
    if (found.startsWord) {
      break;
    }
  }
  return first;
}

/// Byte index of an access key in a text.
struct KeyIndex {
  /// -1 if the key is not in the text.
  ptrdiff_t index = -1;
  bool startsWord;
}

/// Returns the first `key` (lower-case ASCII) in `text` that starts a word,
/// else the first one, ignoring case.
KeyIndex accessKeyIndexFromText(string text, char key) {
  import std.ascii : toLower;
  import std.typecons : Yes;
  import std.uni : isAlphaNum, isMark;
  import std.utf : decode;

  KeyIndex found;
  bool inWord = false;
  size_t i = 0;
  while (i < text.length) {
    const size_t start = i;
    const dchar c = decode!(Yes.useReplacementDchar)(text, i);
    if (toLower(c) == key && (!inWord || found.index < 0)) {
      found = KeyIndex(start, !inWord);
      if (!inWord) {
        return found;
      }
    }
    inWord = isAlphaNum(c) || isMark(c) ||
      (inWord && (c == '\'' || c == '\u2019'));
  }
  return found;
}

/// Truncates text with ellipsis ("...", "..", ".") if exceeding availableWidth.
string truncateWithEllipsis(
  Renderer r,
  Font font,
  string text,
  float availableWidth
) {
  return truncateWithEllipsisImpl(r, font, text, availableWidth, false);
}

/// Truncates text and always appends ellipsis ("...", "..", ".") even if
/// `text` alone fits within `availableWidth`.
string truncateForceEllipsis(
  Renderer r,
  Font font,
  string text,
  float availableWidth
) {
  return truncateWithEllipsisImpl(r, font, text, availableWidth, true);
}

/// Byte range `[start, end)` of one wrapped row in its source text.
struct TextRange {
  size_t start;
  size_t end;
}

/// Breaks a single line of text into wrapped lines fitting availableWidth.
string[] wrapLine(
  Renderer r,
  Font font,
  string line,
  float availableWidth
) {
  if (r is null || font is null) {
    return [line];
  }
  const ranges = wrapLineRanges(
    line, availableWidth,
    (string s) => r.measureTextWithFont(s, font).x
  );
  string[] lines;
  lines.reserve(ranges.length);
  foreach (range; ranges) {
    lines ~= line[range.start .. range.end];
  }
  return lines;
}

/**
 * Wraps the single line `line` to `availableWidth`, returning the byte range
 * of each row in `line`. Rows break at blanks (which are left out of both
 * rows) or, for too long words, between graphemes. Leading indentation stays
 * with the first word. Returns at least one range.
 */
TextRange[] wrapLineRanges(
  string line,
  float availableWidth,
  scope float delegate(string text) measure
) {
  assert(measure !is null);
  const whole = TextRange(0, line.length);
  if (!(availableWidth > 0.0f) || line.length == 0 ||
      measure(line) <= availableWidth) {
    return [whole];
  }
  TextRange[] words = wordRanges(line);
  if (words.length == 0) {
    return [whole];
  }

  TextRange[] rows;
  TextRange cur;
  bool open = false;

  void startRow(TextRange word) {
    cur = word;
    open = true;
    while (measure(line[cur.start .. cur.end]) > availableWidth) {
      const string rest = line[cur.start .. cur.end];
      size_t fit = longestFitFromText(rest, (size_t end) =>
        measure(rest[0 .. end]) <= availableWidth);
      if (fit == 0) {
        fit = graphemeEndFrom(rest, 0);
      }
      if (fit == rest.length) {
        return;
      }
      rows ~= TextRange(cur.start, cur.start + fit);
      cur.start += fit;
    }
  }

  foreach (word; words) {
    if (!open) {
      startRow(word);
    } else if (measure(line[cur.start .. word.end]) <= availableWidth) {
      cur.end = word.end;
    } else {
      rows ~= cur;
      startRow(word);
    }
  }
  if (open) {
    rows ~= cur;
  }
  return rows;
}

/// Returns the vertical distance between consecutive text lines in logic units.
float lineStepFromFont(Renderer r, Font font) {
  if (r is null || font is null) {
    return 0.0f;
  }
  float step = r.logicFromPixelsFloat(
    font.getLineSkip() > 0 ? font.getLineSkip() : font.getHeight()
  );
  if (step <= 0.0f) {
    step = font.getSize();
  }
  return step;
}

/// Returns the height of the first line of text in logic units.
float firstLineHeightFromFont(Renderer r, Font font, float lineStep) {
  if (r is null || font is null) {
    return 0.0f;
  }
  const float firstLineH = r.measureTextWithFont("A", font).y;
  return firstLineH > 0.0f ? firstLineH : lineStep;
}

/// Lays out lines of text with wrapping, truncation, and alignment
/// offsets, reporting whether any text was truncated.
TextLayoutResult layoutTextResult(
  Renderer r,
  Font font,
  in TextLayoutParams params
) {
  if (r is null || font is null || params.caption.length == 0) {
    return TextLayoutResult([], false);
  }

  const RawLinesResult raw = buildRawLinesResult(r, font, params);

  FormattedTextLine[] result;
  result.reserve(raw.lines.length);
  foreach (lineStr; raw.lines) {
    const float w = r.measureTextWithFont(lineStr, font).x;
    float xOff = 0.0f;
    final switch (params.alignment) {
      case TextAlignment.left:
        xOff = 0.0f;
        break;
      case TextAlignment.center:
        xOff = params.availableWidth > 0.0f
          ? (params.availableWidth - w) * 0.5f : 0.0f;
        break;
      case TextAlignment.right:
        xOff = params.availableWidth > 0.0f
          ? params.availableWidth - w : 0.0f;
        break;
    }
    result ~= FormattedTextLine(lineStr, w, xOff);
  }
  return TextLayoutResult(result, raw.truncated);
}

/// Lays out lines of text with wrapping, truncation, and alignment offsets.
FormattedTextLine[] layoutTextLines(
  Renderer r,
  Font font,
  in TextLayoutParams params
) {
  return layoutTextResult(r, font, params).lines;
}

/// Measures the bounding content size for given text layout parameters.
PointF measureTextContentSize(
  Renderer r,
  Font font,
  in TextLayoutParams params
) {
  if (r is null || font is null || params.caption.length == 0) {
    return PointF(0.0f, 0.0f);
  }

  const string[] rawLines = buildRawLines(r, font, params);
  if (rawLines.length == 0) {
    return PointF(0.0f, 0.0f);
  }

  float maxW = 0.0f;
  foreach (lineStr; rawLines) {
    const float w = r.measureTextWithFont(lineStr, font).x;
    if (w > maxW) {
      maxW = w;
    }
  }

  const float lineStep = lineStepFromFont(r, font);
  const float firstLineH = firstLineHeightFromFont(r, font, lineStep);

  const float totalH = rawLines.length > 1
    ? (cast(float)(rawLines.length - 1)) * lineStep + firstLineH
    : firstLineH;

  import std.algorithm.comparison : max;
  return PointF(max(0.0f, maxW), max(0.0f, totalH));
}

private:

/// Ranges of the blank-separated words of `line`; the first one starts at 0,
/// so it keeps the indentation. Empty for a blank line.
TextRange[] wordRanges(string line) {
  TextRange[] words;
  size_t start = 0;
  bool inWord = false;
  foreach (i; 0 .. line.length) {
    const bool blank = line[i] == ' ' || line[i] == '\t';
    if (blank && inWord) {
      words ~= TextRange(start, i);
      inWord = false;
    } else if (!blank && !inWord) {
      start = words.length == 0 ? 0 : i;
      inWord = true;
    }
  }
  if (inWord) {
    words ~= TextRange(start, line.length);
  }
  return words;
}

string truncateWithEllipsisImpl(
  Renderer r,
  Font font,
  string text,
  float availableWidth,
  bool forceEllipsis
) {
  if (!(availableWidth > 0.0f) || text.length == 0) {
    return "";
  }
  if (r is null || font is null) {
    return text;
  }
  if (!forceEllipsis &&
      r.measureTextWithFont(text, font).x <= availableWidth) {
    return text;
  }

  const float ellipsisW = r.measureTextWithFont("...", font).x;
  if (ellipsisW > availableWidth) {
    if (r.measureTextWithFont("..", font).x <= availableWidth) {
      return "..";
    }
    if (r.measureTextWithFont(".", font).x <= availableWidth) {
      return ".";
    }
    return "";
  }

  char[256] stackBuf = void;
  bool fitsWithEllipsis(size_t byteIdx) {
    const size_t totalLen = byteIdx + 3;
    if (totalLen <= stackBuf.length) {
      stackBuf[0 .. byteIdx] = text[0 .. byteIdx];
      stackBuf[byteIdx .. totalLen] = "...";
      return r.measureTextWithFont(
        cast(string)stackBuf[0 .. totalLen], font
      ).x <= availableWidth;
    }
    return r.measureTextWithFont(
      text[0 .. byteIdx] ~ "...", font
    ).x <= availableWidth;
  }

  const size_t bestIdx = longestFitFromText(text, &fitsWithEllipsis);
  if (bestIdx == 0) {
    return "...";
  }

  const string prefix = stripRight(text[0 .. bestIdx]);
  return prefix ~ "...";
}

/**
 * Returns the end of the longest prefix of `text` for which `fits(end)` is
 * true, found by bisection, or 0 if there is none. Only whole graphemes are
 * tried, so none is ever split.
 */
size_t longestFitFromText(
  string text,
  scope bool delegate(size_t end) fits
) {
  assert(fits !is null);
  size_t low = 0; // `low` and `high` are always grapheme boundaries
  size_t high = text.length;
  while (low < high) {
    size_t mid = boundaryFromIndex(text, low + (high - low + 1) / 2);
    if (mid == low) {
      mid = graphemeEndFrom(text, low);
    }
    if (fits(mid)) {
      low = mid;
    } else {
      high = boundaryFromIndex(text, mid - 1);
    }
  }
  return low;
}

struct RawLinesResult {
  string[] lines;
  bool truncated;
}

string[] buildRawLines(
  Renderer r,
  Font font,
  in TextLayoutParams params
) {
  return buildRawLinesResult(r, font, params).lines;
}

RawLinesResult buildRawLinesResult(
  Renderer r,
  Font font,
  in TextLayoutParams params
) {
  if (!params.multiline) {
    string single = sanitizeSingleLine(params.caption);
    const bool overflows = r !is null && font !is null &&
      params.availableWidth > 0.0f &&
      r.measureTextWithFont(single, font).x > params.availableWidth;
    if (params.overflowEllipsis && params.availableWidth > 0.0f) {
      single = truncateWithEllipsis(r, font, single, params.availableWidth);
    }
    return RawLinesResult([single], overflows);
  }
  return buildMultilineRawLines(r, font, params);
}

RawLinesResult buildMultilineRawLines(
  Renderer r,
  Font font,
  in TextLayoutParams params
) {
  string[] paragraphs = splitLines(params.caption);
  if (paragraphs.length == 0) {
    paragraphs = [""];
  }
  string[] rawLines;
  foreach (para; paragraphs) {
    if (params.availableWidth > 0.0f) {
      rawLines ~= wrapLine(r, font, para, params.availableWidth);
    } else {
      rawLines ~= para;
    }
  }
  if (!(params.availableHeight > 0.0f) || rawLines.length == 0) {
    return RawLinesResult(rawLines, false);
  }

  const float lineStep = lineStepFromFont(r, font);
  const float firstLineH = firstLineHeightFromFont(r, font, lineStep);
  size_t fitCount = 0;
  for (size_t i = 0; i < rawLines.length; i++) {
    if (cast(float)i * lineStep + firstLineH <= params.availableHeight) {
      fitCount = i + 1;
    } else {
      break;
    }
  }
  if (fitCount >= rawLines.length) {
    return RawLinesResult(rawLines, false);
  }
  if (fitCount == 0) {
    return RawLinesResult([], true);
  }
  if (params.overflowEllipsis) {
    const string last = rawLines[fitCount - 1];
    if (!(params.availableWidth > 0.0f)) {
      rawLines[fitCount - 1] = last ~ "...";
    } else if (r.measureTextWithFont(last ~ "...", font).x <=
        params.availableWidth) {
      rawLines[fitCount - 1] = last ~ "...";
    } else {
      rawLines[fitCount - 1] = truncateForceEllipsis(
        r, font, last, params.availableWidth
      );
    }
  }
  return RawLinesResult(rawLines[0 .. fitCount], true);
}

unittest {
  assert(sanitizeSingleLine("Hello\r\nWorld") == "Hello World");
  assert(sanitizeSingleLine("Line1\nLine2\rLine3") == "Line1 Line2 Line3");
  assert(sanitizeSingleLine("SingleLine") == "SingleLine");

  import yguilib.clibs.sdl3 : yguilib_sdl3_init, yguilib_sdl3_quit;
  import yguilib.window : Window;

  yguilib_sdl3_init();
  scope(exit) yguilib_sdl3_quit();

  auto win = new Window(320, 240, "test_layout_text");
  win.create();
  scope(exit) win.destroy();

  auto r = new Renderer(320, 240, 1.0f);
  scope(exit) r.destroy();

  auto font = r.getDefaultFont();
  assert(font !is null);

  TextLayoutParams makeParams(
    string cap,
    bool multi,
    bool ell,
    TextAlignment al,
    float w,
    float h
  ) {
    TextLayoutParams p;
    p.withCaption(cap)
      .withMultiline(multi)
      .withEllipsis(ell)
      .withAlignment(al)
      .withAvailableSize(w, h);
    return p;
  }

  // Single line without overflow
  auto lines1 = layoutTextLines(
    r, font,
    makeParams("Hello", false, true, TextAlignment.left, 200.0f, 100.0f)
  );
  assert(lines1.length == 1);
  assert(lines1[0].text == "Hello");
  assert(lines1[0].xOffset == 0.0f);

  // Single line with newlines when multiline is false
  auto linesNewlines = layoutTextLines(
    r, font,
    makeParams(
      "Hello\r\nWorld", false, true, TextAlignment.left, 200.0f, 100.0f
    )
  );
  assert(linesNewlines.length == 1);
  assert(linesNewlines[0].text == "Hello World");

  // Single line with overflowEllipsis == true
  const float fullW = r.measureTextWithFont(
    "Long text that should overflow", font
  ).x;
  auto linesOverflow = layoutTextLines(
    r, font,
    makeParams(
      "Long text that should overflow", false, true,
      TextAlignment.left, fullW * 0.5f, 100.0f
    )
  );
  assert(linesOverflow.length == 1);
  assert(linesOverflow[0].text.length >= 3);
  assert(linesOverflow[0].text[$ - 3 .. $] == "...");
  assert(linesOverflow[0].width <= fullW * 0.5f);

  // Single line with overflowEllipsis == false
  auto linesNoEllipsis = layoutTextLines(
    r, font,
    makeParams(
      "Long text that should overflow", false, false,
      TextAlignment.left, fullW * 0.5f, 100.0f
    )
  );
  assert(linesNoEllipsis.length == 1);
  assert(linesNoEllipsis[0].text == "Long text that should overflow");

  // Alignment: left, center, right
  auto linesCenter = layoutTextLines(
    r, font,
    makeParams("Centered", false, true, TextAlignment.center, 200.0f, 100.0f)
  );
  assert(linesCenter.length == 1);
  const float expectedCenter = (200.0f - linesCenter[0].width) * 0.5f;
  assert(linesCenter[0].xOffset == expectedCenter);

  auto linesRight = layoutTextLines(
    r, font,
    makeParams("Right", false, true, TextAlignment.right, 200.0f, 100.0f)
  );
  assert(linesRight.length == 1);
  const float expectedRight = 200.0f - linesRight[0].width;
  assert(linesRight[0].xOffset == expectedRight);

  // Multiline: explicit breaks
  auto linesMulti = layoutTextLines(
    r, font,
    makeParams(
      "Line 1\nLine 2\r\nLine 3", true, true,
      TextAlignment.left, 200.0f, 100.0f
    )
  );
  assert(linesMulti.length == 3);
  assert(linesMulti[0].text == "Line 1");
  assert(linesMulti[1].text == "Line 2");
  assert(linesMulti[2].text == "Line 3");

  // Multiline: word wrapping
  const float wrapW = r.measureTextWithFont("Word one word two", font).x + 5.0f;
  auto linesWrap = layoutTextLines(
    r, font,
    makeParams(
      "Word one word two word three word four", true, true,
      TextAlignment.left, wrapW, 500.0f
    )
  );
  assert(linesWrap.length >= 2);
  foreach (const ref l; linesWrap) {
    assert(l.width <= wrapW);
  }

  // Multiline: vertical truncation with overflowEllipsis == true
  const float lineStep = lineStepFromFont(r, font);
  const float firstLineH = firstLineHeightFromFont(r, font, lineStep);
  const float limitH = lineStep + firstLineH + 2.0f;
  auto linesVertTrunc = layoutTextLines(
    r, font,
    makeParams(
      "Line 1\nLine 2\r\nLine 3", true, true,
      TextAlignment.left, 200.0f, limitH
    )
  );
  assert(linesVertTrunc.length == 2);
  assert(linesVertTrunc[1].text[$ - 3 .. $] == "...");

  // Multiline: vertical overflow when last visible line is near availW
  const float nearW = r.measureTextWithFont("Line 2", font).x + 1.0f;
  auto linesNearTrunc = layoutTextLines(
    r, font,
    makeParams(
      "Line 1\nLine 2\nLine 3", true, true,
      TextAlignment.left, nearW, limitH
    )
  );
  assert(linesNearTrunc.length == 2);
  assert(linesNearTrunc[1].text.length >= 3);
  assert(linesNearTrunc[1].text[$ - 3 .. $] == "...");
  assert(linesNearTrunc[1].width <= nearW);

  // Multiline: vertical truncation with overflowEllipsis == false
  auto linesVertNoTrunc = layoutTextLines(
    r, font,
    makeParams(
      "Line 1\nLine 2\r\nLine 3", true, false,
      TextAlignment.left, 200.0f, limitH
    )
  );
  assert(linesVertNoTrunc.length == 2);
  assert(linesVertNoTrunc[1].text == "Line 2");

  // NaN width guards
  assert(truncateWithEllipsis(r, font, "Hello", float.nan) == "");
  assert(wrapLine(r, font, "Hello", float.nan) == ["Hello"]);

  // Leading indentation & whitespace-only lines preserved in wrapLine
  const float narrowW = r.measureTextWithFont("  hello", font).x + 2.0f;
  auto indented = wrapLine(r, font, "  hello world", narrowW);
  assert(indented.length >= 2);
  assert(indented[0][0 .. 2] == "  ");
  assert(wrapLine(r, font, "    ", 10.0f) == ["    "]);

  // Rows are ranges of the source: runs of blanks inside a row are kept.
  float mono(string s) {
    return s.length * 10.0f;
  }

  assert(wrapLineRanges("ab  cd ef", 60.0f, &mono) ==
    [TextRange(0, 6), TextRange(7, 9)]);
  assert(wrapLineRanges("abcdefgh ij", 30.0f, &mono) ==
    [TextRange(0, 3), TextRange(3, 6), TextRange(6, 8), TextRange(9, 11)]);
  assert(wrapLineRanges("", 30.0f, &mono) == [TextRange(0, 0)]);

  // UTF-8 multibyte truncation & long-word breaking
  const string utf8 = "Привет мир тест";
  const float utf8HalfW = r.measureTextWithFont(utf8, font).x * 0.5f;
  const string utf8Trunc = truncateWithEllipsis(r, font, utf8, utf8HalfW);
  assert(utf8Trunc.length >= 3 && utf8Trunc[$ - 3 .. $] == "...");
  import std.utf : validate;
  validate(utf8Trunc);
  auto utf8Broken =
    wrapLine(r, font, "ПриветМирДлинноеСлово", utf8HalfW);
  assert(utf8Broken.length >= 2);
  foreach (part; utf8Broken) {
    validate(part);
  }

  // Wrapping and truncation keep graphemes whole at every width.
  foreach (g; ["e\u0301", "\U0001F1E9\U0001F1EA"]) {
    import std.array : join, replicate;

    const string word = g.replicate(12);
    const float wordW = r.measureTextWithFont(word, font).x;
    foreach (i; 1 .. 40) {
      const float w = wordW * i / 40;
      const parts = wrapLine(r, font, word, w);
      assert(parts.length > 1 && parts.join == word);
      foreach (part; parts) {
        assert(part.length > 0 && part.length % g.length == 0);
      }
      const string cut = truncateWithEllipsis(r, font, word, w);
      if (cut.length > 3) {
        assert((cut.length - 3) % g.length == 0);
      }
    }
  }

  // Malformed UTF-8, as in some file names, does not throw.
  foreach (bad; ["clip\xFF\xFEname.mp4", "abcdefgh\xF0\x9F"]) {
    const float w = r.measureTextWithFont("clip", font).x;
    wrapLine(r, font, bad, w);
    truncateWithEllipsis(r, font, bad, w);
  }

  // measureTextContentSize tests
  const PointF sizeSingle = measureTextContentSize(
    r, font,
    makeParams("Hello World", false, false, TextAlignment.left, 0.0f, 0.0f)
  );
  assert(sizeSingle.x == r.measureTextWithFont("Hello World", font).x);
  assert(sizeSingle.y == firstLineH);

  // measureTextContentSize with ellipsis
  const PointF sizeTrunc = measureTextContentSize(
    r, font,
    makeParams(
      "Long text that should overflow", false, true,
      TextAlignment.left, fullW * 0.5f, 0.0f
    )
  );
  assert(sizeTrunc.x <= fullW * 0.5f);
  assert(sizeTrunc.y == firstLineH);

  // measureTextContentSize with multiline wrapping
  const PointF sizeMultiWrap = measureTextContentSize(
    r, font,
    makeParams(
      "Word one word two word three word four", true, true,
      TextAlignment.left, wrapW, 0.0f
    )
  );
  assert(sizeMultiWrap.x <= wrapW);
  assert(sizeMultiWrap.y > firstLineH);

  // layoutTextResult truncation reporting
  const auto resFit = layoutTextResult(
    r, font,
    makeParams("Hello", false, true, TextAlignment.left, 200.0f, 100.0f)
  );
  assert(!resFit.truncated);

  const auto resSingleOverflow = layoutTextResult(
    r, font,
    makeParams(
      "Long text that should overflow", false, true,
      TextAlignment.left, fullW * 0.5f, 100.0f
    )
  );
  assert(resSingleOverflow.truncated);

  const auto resSingleNoEllipsis = layoutTextResult(
    r, font,
    makeParams(
      "Long text that should overflow", false, false,
      TextAlignment.left, fullW * 0.5f, 100.0f
    )
  );
  assert(resSingleNoEllipsis.truncated);

  const auto resMultiFit = layoutTextResult(
    r, font,
    makeParams(
      "Line 1\nLine 2\nLine 3", true, true,
      TextAlignment.left, 200.0f, 200.0f
    )
  );
  assert(!resMultiFit.truncated);

  const auto resMultiVertTrunc = layoutTextResult(
    r, font,
    makeParams(
      "Line 1\nLine 2\nLine 3", true, true,
      TextAlignment.left, 200.0f, limitH
    )
  );
  assert(resMultiVertTrunc.truncated);
}

// Letter of an access key: a word start wins, else the first occurrence.
unittest {
  ptrdiff_t indexIn(string text, char key) {
    return accessKeyIndexFromText(text, key).index;
  }

  assert(indexIn("Copy", 'c') == 0);
  assert(indexIn("Export button dumps", 'd') == 14);
  assert(indexIn("Export", 'p') == 2);
  assert(indexIn("Export", 'z') == -1);
  assert(indexIn("", 'a') == -1);
  assert(indexIn("Save (2)", '2') == 6);
  assert(indexIn("Don't trim", 't') == 6);
  // A letter after a non-ASCII one does not start a word.
  assert(indexIn("\u00e9a a", 'a') == 4);
  assert(indexIn("bad\xFF name", 'n') == 5);

  FormattedTextLine[] linesFrom(string[] texts...) {
    FormattedTextLine[] lines;
    foreach (text; texts) {
      lines ~= FormattedTextLine(text);
    }
    return lines;
  }

  const string caption = "Hidden dumps";
  assert(accessKeyPlaceFromLines(linesFrom(caption), caption, false, 'd') ==
    AccessKeyPlace(0, 7, 8));
  // Cut off by the ellipsis: the other "d" is no hint.
  assert(accessKeyPlaceFromLines(
    linesFrom("Hidd..."), caption, false, 'd'
  ).isNone());
  assert(accessKeyPlaceFromLines(
    linesFrom("Hidd..."), caption, false, 'h'
  ) == AccessKeyPlace(0, 0, 1));
  assert(accessKeyPlaceFromLines([], caption, false, 'h').isNone());
  assert(accessKeyPlaceFromLines(
    linesFrom("Hidden", "", "dumps"), "Hidden\n\ndumps", true, 'd'
  ) == AccessKeyPlace(2, 0, 1));
  assert(accessKeyPlaceFromLines(
    linesFrom("Hidden", "items"), "Hidden\nitems", true, 'e'
  ) == AccessKeyPlace(0, 4, 5));
}
