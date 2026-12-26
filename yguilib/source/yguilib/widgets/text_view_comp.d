/**
 * text_view_comp.d - Built-in component of read-only, wrapped, selectable
 * multiline text, painted by `WidgetPainterSystem` and selected with the
 * mouse by `TextViewSystem`.
 */
module yguilib.widgets.text_view_comp;

import yguilib.internal.serhelpers : SerIgnore;
import yguilib.render.font : Font;
import yguilib.render.renderer : Renderer;
import yguilib.render.render_types : PointF;
import yguilib.theme : ColorRole, ThemeColor;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.widget : Widget, WidgetComponent;
import yguilib.widgets.internal.layout_text : lineStepFromFont, TextRange,
  wrapLineRanges;
import yguilib.widgets.internal.text_edit_state : CaretOffsets,
  TextEditState;

/**
 * Component showing `getText()`, by default wrapped to the widget width, with
 * a selection in UTF-8 byte indices. Rows are ranges of the text, so the
 * selected text has no line breaks added by wrapping.
 */
final class TextViewComponent : WidgetComponent {
  ThemeColor color = ThemeColor.fromRole(ColorRole.text);
  ThemeColor selectionBg = ThemeColor.fromRole(ColorRole.selectionBg);
  /// Font point size.
  float fontSize = 14.0f;
  /// Registered font name; empty uses the default font.
  string font;
  TextLabel.Alignment alignment = TextLabel.Alignment.left;
  /// Wraps rows to the width; false breaks rows only at line breaks.
  bool wrap = true;
  /**
   * An auto width is that of the widest row, at most `Size.maxWidth`, which
   * also is the wrap width.
   */
  bool fitContent;
  /**
   * The hittable widget whose presses select in this text; null means the
   * widget of this component.
   */
  @SerIgnore Widget pressTarget;
  /**
   * Measures the width of `text` in logical pixels. Null (default) measures
   * with the renderer and the font; set a fake one in headless tests,
   * together with `rowHeight`.
   */
  @SerIgnore float delegate(string text) measurer;
  /// Row height used with `measurer`.
  float rowHeight = 20.0f;

  /// The shown text.
  string getText() const nothrow @safe @nogc {
    return fText;
  }

  /**
   * Shows `text`. The selection is kept when `text` only appends to the
   * current text, else it is cleared. Returns true when the text changed.
   */
  bool setText(string text) {
    import std.algorithm.searching : startsWith;

    if (text == fText) {
      return false;
    }
    if (!text.startsWith(fText)) {
      fAnchor = 0;
      fCursor = 0;
    }
    fText = text;
    return true;
  }

  bool hasSelection() const nothrow @safe @nogc {
    return fAnchor != fCursor;
  }

  /// The fixed end of the selection.
  size_t getAnchor() const nothrow @safe @nogc {
    return fAnchor;
  }

  /// The moving end of the selection.
  size_t getCursor() const nothrow @safe @nogc {
    return fCursor;
  }

  /// Selects from `anchor` to `cursor`, both clamped to the text. Returns
  /// true when the selection changed.
  bool select(size_t anchor, size_t cursor) nothrow @safe @nogc {
    const size_t a = anchor < fText.length ? anchor : fText.length;
    const size_t c = cursor < fText.length ? cursor : fText.length;
    if (a == fAnchor && c == fCursor) {
      return false;
    }
    fAnchor = a;
    fCursor = c;
    return true;
  }

  bool selectAll() nothrow @safe @nogc {
    return select(0, fText.length);
  }

  /// The selected part of the text, empty without a selection.
  string getSelectedText() const nothrow @safe @nogc {
    return fAnchor < fCursor
      ? fText[fAnchor .. fCursor] : fText[fCursor .. fAnchor];
  }

  /// The word (or run of blanks or punctuation) at `index`, within its line.
  TextRange wordRangeAt(size_t index) const {
    const TextRange line = lineRangeAt(index);
    TextEditState probe;
    probe.resetWithText(fText[line.start .. line.end], 0, 0);
    probe.selectWordAt(index - line.start);
    const sel = probe.getSelection();
    return TextRange(line.start + sel.start, line.start + sel.end);
  }

  /// The unwrapped line holding `index`, without its line break.
  TextRange lineRangeAt(size_t index) const nothrow @safe @nogc {
    size_t start = index < fText.length ? index : fText.length;
    size_t end = start;
    while (start > 0 && !isBreak(fText[start - 1])) {
      start--;
    }
    while (end < fText.length && !isBreak(fText[end])) {
      end++;
    }
    return TextRange(start, end);
  }

package(yguilib):
  /**
   * Returns the rows of the text wrapped to `width`, rebuilding them as
   * needed (only from the last line on when text was appended). Empty while
   * nothing can measure (`r` is allowed to be null).
   */
  const(TextRange)[] rowsFromWidth(Renderer r, float width) {
    import std.algorithm.searching : startsWith;

    Font f = resolveFont(r);
    if (measurer is null && f is null) {
      return null;
    }
    const ulong fontId = f !is null ? f.getId() : 0;
    const float scaled = f !is null ? f.getScaledSize() : 0.0f;
    const bool sameLayout = width == fRowsWidth && fontId == fRowsFontId &&
      scaled == fRowsFontSize && wrap == fRowsWrap;
    if (sameLayout && fRowsText is fText) {
      return fRows;
    }
    size_t from = 0;
    if (sameLayout && fRowsText.length > 0 && fText.startsWith(fRowsText)) {
      from = fRowsText.length - 1;
      while (from > 0 && !isBreak(fRowsText[from - 1])) {
        from--;
      }
      while (fRows.length > 0 && fRows[$ - 1].start >= from) {
        fRows.length--;
      }
      fRows.assumeSafeAppend();
    } else {
      fRows = null;
    }
    // A width of 0 keeps each line in one row.
    wrapFrom(from, wrap ? width : 0.0f, (string s) => textWidth(r, f, s));
    fRowsText = fText;
    fRowsWidth = width;
    fRowsFontId = fontId;
    fRowsFontSize = scaled;
    fRowsWrap = wrap;
    return fRows;
  }

  /// Width of the widest of `rows` (`r` is allowed to be null with a
  /// `measurer`).
  float widestRowWidth(Renderer r, const TextRange[] rows) {
    import std.algorithm.comparison : max;

    Font f = resolveFont(r);
    float widest = 0.0f;
    foreach (row; rows) {
      widest = max(widest, textWidth(r, f, fText[row.start .. row.end]));
    }
    return widest;
  }

  /// Distance between rows (`r` is allowed to be null with a `measurer`).
  float rowStep(Renderer r) {
    return measurer !is null ? rowHeight : lineStepFromFont(r, resolveFont(r));
  }

  /// The font of the text, or null without a renderer.
  Font resolveFont(Renderer r) {
    return r is null ? null : r.font(fontSize, font);
  }

  /// X offset of `row` in a view `width` wide, by the alignment.
  float rowOffset(Renderer r, in TextRange row, float width) {
    if (alignment == TextLabel.Alignment.left) {
      return 0.0f;
    }
    const float free = width -
      textWidth(r, resolveFont(r), fText[row.start .. row.end]);
    return alignment == TextLabel.Alignment.center ? free * 0.5f : free;
  }

  /// Width of the part of `row` before `index` (clamped to the row).
  float xFromIndex(Renderer r, in TextRange row, size_t index) {
    const size_t end = index < row.start ? row.start
      : (index > row.end ? row.end : index);
    return textWidth(r, resolveFont(r), fText[row.start .. end]);
  }

  /**
   * Text index nearest to `p`, relative to the content origin of a view
   * `width` wide: above the text it is 0, below it the text length.
   */
  size_t indexFromPoint(Renderer r, PointF p, float width) {
    const rows = rowsFromWidth(r, width);
    const float step = rowStep(r);
    if (rows.length == 0 || !(step > 0.0f) || p.y < 0.0f) {
      return 0;
    }
    const size_t i = cast(size_t)(p.y / step);
    if (i >= rows.length) {
      return fText.length;
    }
    const TextRange row = rows[i];
    Font f = resolveFont(r);
    CaretOffsets offsets;
    offsets.rebuild(
      fText[row.start .. row.end], (string s) => textWidth(r, f, s)
    );
    return row.start + offsets.indexFromX(p.x - rowOffset(r, row, width));
  }

private:
  string fText = "";
  size_t fAnchor;
  size_t fCursor;
  TextRange[] fRows;
  string fRowsText;
  float fRowsWidth = -1.0f;
  float fRowsFontSize = 0.0f;
  ulong fRowsFontId = 0;
  bool fRowsWrap = true;

  static bool isBreak(char c) nothrow @safe @nogc {
    return c == '\n' || c == '\r';
  }

  float textWidth(Renderer r, Font f, string s) {
    if (s.length == 0) {
      return 0.0f;
    }
    if (measurer !is null) {
      return measurer(s);
    }
    return f is null ? 0.0f : r.measureTextWithFont(s, f).x;
  }

  /// Appends the rows of the lines starting at `from`. A final line break
  /// adds no empty row.
  void wrapFrom(
    size_t from, float width, scope float delegate(string) measure
  ) {
    size_t start = from;
    while (start < fText.length) {
      size_t end = start;
      while (end < fText.length && !isBreak(fText[end])) {
        end++;
      }
      foreach (row; wrapLineRanges(fText[start .. end], width, measure)) {
        fRows ~= TextRange(start + row.start, start + row.end);
      }
      const bool crLf = end + 1 < fText.length && fText[end] == '\r' &&
        fText[end + 1] == '\n';
      start = end + (crLf ? 2 : 1);
    }
  }
}

version (unittest) {
  /// A component measuring 10 logical pixels per byte, 20 per row.
  private TextViewComponent makeMonoView(string text) {
    auto c = new TextViewComponent();
    c.measurer = (string s) => s.length * 10.0f;
    c.setText(text);
    return c;
  }
}

unittest {
  auto c = makeMonoView("ab cd\nef\n");
  assert(c.rowsFromWidth(null, 30.0f) ==
    [TextRange(0, 2), TextRange(3, 5), TextRange(6, 8)]);

  // Appending keeps the selection and the rows before the last line.
  assert(c.select(1, 7));
  assert(c.getSelectedText() == "b cd\ne");
  assert(c.setText("ab cd\nef\ngh"));
  assert(c.getSelectedText() == "b cd\ne");
  assert(c.rowsFromWidth(null, 30.0f) == [
    TextRange(0, 2), TextRange(3, 5), TextRange(6, 8), TextRange(9, 11)
  ]);

  // Other text clears it.
  assert(c.setText("other"));
  assert(!c.hasSelection());
  assert(!c.setText("other"));
}

unittest {
  auto c = makeMonoView("ab cd\n\nef gh");
  assert(c.rowsFromWidth(null, 20.0f).length == 5);
  c.wrap = false;
  const rows = c.rowsFromWidth(null, 20.0f);
  assert(rows == [TextRange(0, 5), TextRange(6, 6), TextRange(7, 12)]);
  assert(c.widestRowWidth(null, rows) == 50.0f);
  c.wrap = true;
  assert(c.rowsFromWidth(null, 20.0f).length == 5);
}

unittest {
  auto c = makeMonoView("one two\nthree");
  assert(c.indexFromPoint(null, PointF(11.0f, 5.0f), 200.0f) == 1);
  assert(c.indexFromPoint(null, PointF(500.0f, 5.0f), 200.0f) == 7);
  assert(c.indexFromPoint(null, PointF(0.0f, 25.0f), 200.0f) == 8);
  assert(c.indexFromPoint(null, PointF(0.0f, -1.0f), 200.0f) == 0);
  assert(c.indexFromPoint(null, PointF(0.0f, 99.0f), 200.0f) == 13);
  assert(c.wordRangeAt(5) == TextRange(4, 7));
  assert(c.wordRangeAt(10) == TextRange(8, 13));
  assert(c.lineRangeAt(2) == TextRange(0, 7));
}
