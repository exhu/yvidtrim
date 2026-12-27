/**
 * text_edit_comp.d - Built-in single-line text edit component, model and
 * payload types for `TextEditSystem` and `WidgetPainterSystem`.
 */
module yguilib.widgets.text_edit_comp;

import yguilib.events.event_id : EventId;
import yguilib.events.payload : ViewEventDef;
import yguilib.model : VersionedModel;
import yguilib.model_store : ModelHandle, ModelReader;
import yguilib.render.renderer : Renderer;
import yguilib.internal.serhelpers : SerIgnore;
import yguilib.style : TextEditStyle;
import yguilib.widgets.widget : WidgetComponent;
import yguilib.widgets.internal.text_edit_state : CaretOffsets,
  TextEditState;

/// Model of a text edit: text, cursor and selection in UTF-8 byte indices.
final class TextEditModel : VersionedModel {
  string text;
  size_t cursor;
  /// Selection start (`selStart == selEnd` means no selection).
  size_t selStart;
  /// Selection end (exclusive, `selStart <= selEnd`).
  size_t selEnd;
}

/// Edited text sent as `ViewData.payload` of the `editedEvent` view event.
struct TextEditPayload {
  string text;
  size_t cursor;
  size_t selStart;
  size_t selEnd;
}

/// Selection state sent as `ViewData.payload` of the `selectionEvent` view
/// event.
struct TextSelection {
  size_t cursor;
  size_t selStart;
  size_t selEnd;
}

/// Event set of `TextEditSystem` (prefix `"yguilib.textedit"`), registered by
/// its constructor; the defaults of `TextEditComponent.editedEvent` and
/// `selectionEvent`.
struct TextEditEvents {
  /// Sent on commit; `ViewData.payload` is a `TextEditPayload`.
  ViewEventDef!TextEditPayload edited;
  /// Sent when the selection changed; `ViewData.payload` is a `TextSelection`.
  ViewEventDef!TextSelection selection;
}

/// Component marking a widget as a text edit handled by `TextEditSystem`.
final class TextEditComponent : WidgetComponent {
  /**
   * Handle of the shown model. The widget writes only `cursor` (on every
   * caret move of a session); text and selection are the controller's.
   */
  @SerIgnore ModelHandle!TextEditModel modelHandle;
  /// Reader tracking changes of `modelHandle`.
  @SerIgnore ModelReader!TextEditModel reader;
  /// View event sent on commit; null = `TextEditEvents.edited`.
  EventId editedEvent;
  /// View event sent when the session's selection appeared, was cleared, or
  /// its start or end moved (mouse, keys or text input; caret moves without
  /// a selection send none), with `TextSelection` payload; null =
  /// `TextEditEvents.selection.id`.
  EventId selectionEvent;
  TextEditStyle style;
  /**
   * Measures the width of `text` in logical pixels. Null (default) measures
   * with the renderer and the style font; set a fake one in headless tests.
   */
  @SerIgnore float delegate(string text) measurer;
  /**
   * When true the text can be focused, selected and copied, but not changed:
   * typing, IME, deleting, cut and paste do nothing and no edited event is
   * sent. Drawn with `TextEditStyle.readOnlyText`.
   */
  bool readOnly;

  this(ModelHandle!TextEditModel handle) {
    modelHandle = handle;
    reader = handle.reader();
  }

  /// True while an edit session (a draft not yet committed) is running.
  bool isEditing() const {
    return editing;
  }

  /// The shown text: the draft during a session, else the model text.
  string getDisplayText() const {
    return draft.text;
  }

package(yguilib):
  /// True during an edit session.
  bool editing;
  /// True while the widget is the focused text edit.
  bool hasFocus;
  /// Shown text, cursor and selection (mirrors the model outside sessions).
  @SerIgnore TextEditState draft;
  /// IME composition text drawn at the caret (empty when none).
  string preedit;
  /// Horizontal text scroll in logical pixels (>= 0).
  float scrollX = 0.0f;
  /// Caret blink phase: true while the caret is drawn.
  bool caretOn;
  /// Caret x positions of `draft.text`.
  @SerIgnore CaretOffsets offsets;
  /// Model text seen by the last `resetDraftFromModel`.
  string syncedText;

  /// Resets the draft from the model; a non-empty model selection keeps
  /// the cursor at the edge equal to `cursor` (at `selEnd` otherwise).
  void resetDraftFromModel() {
    const m = reader.get();
    syncedText = m.text;
    size_t cursor = m.cursor;
    size_t anchor = m.cursor;
    if (m.selStart != m.selEnd) {
      if (m.cursor == m.selStart) {
        anchor = m.selEnd;
      } else {
        cursor = m.selEnd;
        anchor = m.selStart;
      }
    }
    draft.resetWithText(m.text, cursor, anchor);
  }

  /// Returns a payload built from the draft.
  TextEditPayload payloadFromDraft() const {
    const sel = draft.getSelection();
    return TextEditPayload(draft.text, draft.cursor, sel.start, sel.end);
  }

  /// True when text can be measured (`measurer` set or `r` not null).
  /// `r` is allowed to be null.
  bool canMeasure(Renderer r) const {
    return measurer !is null || r !is null;
  }

  /// Width of `text` via `measurer`, else `r` (allowed to be null: 0).
  float textWidth(Renderer r, string text) {
    if (text.length == 0) {
      return 0.0f;
    }
    if (measurer !is null) {
      return measurer(text);
    }
    if (r is null) {
      return 0.0f;
    }
    return r.measureTextWithFontName(text, style.fontSize, style.font).x;
  }

  /**
   * Rebuilds `offsets` when the shown text changed, then clamps `scrollX`
   * so that the caret stays inside a view `viewW` wide. No-op when nothing
   * can measure (`r` is allowed to be null).
   */
  void layoutCaret(Renderer r, float viewW) {
    if (!canMeasure(r)) {
      return;
    }
    if (!offsets.matchesText(draft.text)) {
      offsets.rebuild(draft.text, (string p) => textWidth(r, p));
    }
    const float preW = textWidth(r, preedit);
    const float caretX = offsets.xFromIndex(draft.cursor) + preW;
    const float total = offsets.getTotalWidth() + preW;
    const float cw = style.caretWidth;
    float s = scrollX;
    if (caretX - s > viewW - cw) {
      s = caretX - viewW + cw;
    }
    if (caretX - s < 0.0f) {
      s = caretX;
    }
    const float maxScroll = total + cw - viewW;
    if (s > maxScroll) {
      s = maxScroll;
    }
    scrollX = s > 0.0f ? s : 0.0f;
  }

  /// Caret x relative to the content origin (after the preedit, scrolled).
  float caretViewX(Renderer r) {
    return offsets.xFromIndex(draft.cursor) + textWidth(r, preedit) -
      scrollX;
  }
}
