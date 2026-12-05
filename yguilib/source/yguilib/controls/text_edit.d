/**
 * text_edit.d - Single-line text edit control (component + WidgetSystem).
 *
 * DESIGN
 * ------
 * A text edit is one widget (background, border, padding, `Focus`,
 * `CustomDraw`) with an attached `TextEditComponent`, built by
 * `TextEditBuilder`. The built-in `TextEditSystem` drives every such widget;
 * no per-widget registration is needed.
 *
 * - Model: the component tracks a `TextEditModel` (text, cursor and
 *   selection as UTF-8 byte indices). The widget never writes the model.
 * - Session: when the widget gains focus, a draft (`TextEditState`) starts
 *   from the model and SDL text input is started on the window. Keys,
 *   `textInput` and IME `textEditing` (preedit) events edit the draft only.
 * - Commit: Return / keypad Enter or focus loss sends the view event
 *   `editedEvent` (default `"textEdited"`) carrying a `TextEditPayload` in
 *   `ViewData.data`, through `passViewEvent` (parent ViewComponents can
 *   rename it). A commit is sent ALWAYS, even when the text is unchanged,
 *   so the controller can normalise or re-validate. After a commit the
 *   widget shows the model text again: the controller accepts by committing
 *   the model (the field then shows the new text) or rejects by doing
 *   nothing (the field shows the old model text).
 * - Return keeps the focus and ends the session; further typing or editing
 *   keys start a new session. Escape cancels: the draft is reset from the
 *   model and no event is sent.
 * - Keys: Left/Right/Home/End (Shift extends, Ctrl moves by word),
 *   Backspace/Delete (Ctrl deletes a word), Ctrl+A selects all. Handled
 *   keys are consumed; Tab, F6, other Ctrl combinations and every Alt/Gui
 *   combination are not.
 * - Mouse: a primary press on an enabled edit focuses it (normally already
 *   done by `FocusSystem`), starts a session if needed and places the
 *   caret; Shift+press extends (Shift state comes from the last key event,
 *   mouse events carry no modifiers), a double click selects a word, a
 *   triple click selects all. Dragging with the button held extends the
 *   selection (by words after a double click) on every motion event; a
 *   pointer past a content edge moves the caret into the hidden text,
 *   which scrolls it into view (no auto-scroll while the pointer rests).
 *   `CursorCapture.capture` keeps the drag alive outside the window. The
 *   press, drag motion and release are consumed; `InputSystem` runs first.
 * - Selection: after a handled event of a running session, a moved cursor
 *   is written to the model's `cursor` (no event; a later paste inserts
 *   there). One `selectionEvent` (default `"textSelection"`) with
 *   `ViewData.value = [cursor, selStart, selEnd, 0]` is sent only when the
 *   selection appeared, was cleared, or its start or end moved.
 * - Model sync: outside a session a new model version replaces the shown
 *   text and selection. During a session it replaces the draft only when
 *   the model text differs from the text seen at the last sync, so a
 *   controller storing the selection from `selectionEvent` keeps the draft.
 * - Drawing: the text is drawn by the `CustomDraw` delegate (no
 *   `TextLabel`), clipped to the content rect and shifted left by
 *   `scrollX`, which keeps the caret visible. Caret x positions come from a
 *   `CaretOffsets` cache rebuilt only when the shown text changes. The
 *   preedit is drawn at the caret and underlined; the caret follows it.
 * - Measuring: `TextEditComponent.measurer` (for headless tests) or, when
 *   null, the renderer with the style's font.
 * - Timers: a repeating caret-blink timer runs only during a session.
 * - `UiSystem.textInputActive()` is true while an enabled text edit has
 *   focus, so controllers can skip global single-key shortcuts.
 */
module yguilib.controls.text_edit;

import std.math : floor;
import yguilib.controls.internal.button_support : PressTracker;
import yguilib.controls.internal.text_edit_state : CaretOffsets,
  TextEditState;
import yguilib.events : AppEvent;
import yguilib.events.builder : ViewAppEventBuilder;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.model : ModelTracker, VersionedModel;
import yguilib.render : Renderer;
import yguilib.render.font : Font, defaultFontPtSize;
import yguilib.render.render_types : ColorF, PointF, RectF;
import yguilib.timercontrol : TimerId, invalidTimerId;
import yguilib.timers : TimerMode;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.component : WidgetComponent;
import yguilib.widget.input_components : CursorCapture;
import yguilib.widget.layout_components : Insets;
import yguilib.widget.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widget.widget_view : passViewEvent;
import yguilib.window : Window;

/// Model of a text edit: text, cursor and selection in UTF-8 byte indices.
final class TextEditModel : VersionedModel {
  string text;
  size_t cursor;
  /// Selection start (`selStart == selEnd` means no selection).
  size_t selStart;
  /// Selection end (exclusive, `selStart <= selEnd`).
  size_t selEnd;
}

/// Edited text sent as `ViewData.data` of the `editedEvent` view event.
final class TextEditPayload {
  string text;
  size_t cursor;
  size_t selStart;
  size_t selEnd;
}

/// Visual style of a text edit.
struct TextEditStyle {
  ColorF bg = ColorF(0.10f, 0.11f, 0.14f, 1.0f);
  ColorF border = ColorF(0.35f, 0.38f, 0.48f, 1.0f);
  ColorF text = ColorF(0.95f, 0.95f, 0.95f, 1.0f);
  ColorF selectionBg = ColorF(0.22f, 0.40f, 0.70f, 1.0f);
  ColorF caret = ColorF(0.95f, 0.95f, 0.95f, 1.0f);
  ColorF preeditUnderline = ColorF(0.95f, 0.80f, 0.30f, 1.0f);
  /// Font point size.
  float fontSize = defaultFontPtSize;
  /// Registered font name; empty uses the default font.
  string font;
  float cornerRadius = 4.0f;
  float borderWidth = 1.0f;
  Insets padding = Insets(4.0f, 6.0f, 4.0f, 6.0f);
  /// Caret width in logical pixels.
  float caretWidth = 1.0f;
  /// Caret blink half-period in milliseconds.
  uint blinkMs = 530;
}

/// Component marking a widget as a text edit handled by `TextEditSystem`.
final class TextEditComponent : WidgetComponent {
  /**
   * Tracker of the shown model. The widget writes only `cursor` (on every
   * caret move of a session); text and selection are the controller's.
   */
  ModelTracker!TextEditModel tracker;
  /// View event sent on commit; empty disables it.
  string editedEvent = "textEdited";
  /**
   * View event sent when the session's selection appeared, was cleared, or
   * its start or end moved (mouse, keys or text input; caret moves without
   * a selection send none), with `ViewData.value = [cursor, selStart,
   * selEnd, 0]`; empty disables it.
   */
  string selectionEvent = "textSelection";
  TextEditStyle style;
  /**
   * Measures the width of `text` in logical pixels. Null (default) measures
   * with the renderer and the style font; set a fake one in headless tests.
   */
  float delegate(string text) measurer;

  this(ModelTracker!TextEditModel tracker) {
    this.tracker = tracker;
  }

  /// True while an edit session (a draft not yet committed) is running.
  bool isEditing() const {
    return editing;
  }

  /// The shown text: the draft during a session, else the model text.
  string displayText() const {
    return draft.text;
  }

package(yguilib):
  /// True during an edit session.
  bool editing;
  /// True while the widget is the focused text edit.
  bool hasFocus;
  /// Shown text, cursor and selection (mirrors the model outside sessions).
  TextEditState draft;
  /// IME composition text drawn at the caret (empty when none).
  string preedit;
  /// Horizontal text scroll in logical pixels (>= 0).
  float scrollX = 0.0f;
  /// Caret blink phase: true while the caret is drawn.
  bool caretOn;
  /// Caret x positions of `draft.text`.
  CaretOffsets offsets;
  /// Model text seen by the last `resetDraftFromModel`.
  string syncedText;

  /// Resets the draft from the model; a non-empty model selection keeps
  /// the cursor at the edge equal to `cursor` (at `selEnd` otherwise).
  void resetDraftFromModel() {
    const m = tracker.model;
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
    auto p = new TextEditPayload();
    const sel = draft.selection();
    p.text = draft.text;
    p.cursor = draft.cursor;
    p.selStart = sel.start;
    p.selEnd = sel.end;
    return p;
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
    const float total = offsets.totalWidth() + preW;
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

/// Fluent builder for text edits; `tracker` is required.
struct TextEditBuilder {
  /// Sets the widget name (default `"textEdit"`).
  ref TextEditBuilder name(string widgetName) return {
    fName = widgetName;
    return this;
  }

  /// Sets the visual style.
  ref TextEditBuilder style(in TextEditStyle s) return {
    fStyle = s;
    return this;
  }

  /// Sets the tracked model (a new tracker sharing `t`'s model).
  ref TextEditBuilder tracker(ref ModelTracker!TextEditModel t) return {
    fComp = new TextEditComponent(ModelTracker!TextEditModel.from(t));
    return this;
  }

  /// Sets the view event sent on commit (empty disables it).
  ref TextEditBuilder editedEvent(string eventName) return {
    fEditedEvent = eventName;
    return this;
  }

  /// Sets the view event sent on selection changes (empty disables it).
  ref TextEditBuilder selectionEvent(string eventName) return {
    fSelectionEvent = eventName;
    return this;
  }

  /// Builds the text edit widget; `parent` may be null.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    assert(fComp !is null, "tracker() is required");
    TextEditComponent comp = fComp;
    comp.style = fStyle;
    comp.editedEvent = fEditedEvent;
    comp.selectionEvent = fSelectionEvent;
    comp.tracker.update();
    comp.resetDraftFromModel();
    return WidgetBuilder.make(ui)
      .parent(parent)
      .name(fName)
      .rect(rect)
      .fixedSize(rect.width, rect.height)
      .roundBg(fStyle.bg)
      .bgRadius(fStyle.cornerRadius)
      .roundBorder(fStyle.border)
      .borderRadius(fStyle.cornerRadius)
      .borderWidth(fStyle.borderWidth)
      .padding(fStyle.padding)
      .clipContents(true)
      .handleInput(true)
      .cursorCapture(CursorCapture.capture)
      .focus(false)
      .component(comp)
      .onDraw((Renderer r, in Widget w) {
        drawTextEdit(comp, r, w);
      })
      .build();
  }

private:
  TextEditComponent fComp;
  TextEditStyle fStyle;
  string fName = "textEdit";
  string fEditedEvent = "textEdited";
  string fSelectionEvent = "textSelection";
}

/// WidgetSystem editing the focused text edit (keys, text, IME, commit).
final class TextEditSystem : WidgetSystem {
  this() nothrow @safe {
  }

  override @property SystemPhase phases() const nothrow @safe {
    return SystemPhase.event | SystemPhase.update | SystemPhase.preLayout;
  }

  override void onUnregister() {
    stopBlink();
    stopTextInput();
    endDrag();
    focused = null;
    super.onUnregister();
  }

  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    pollFocus(ctx);
    if (event.kind == AppEvent.Kind.keyDown ||
        event.kind == AppEvent.Kind.keyUp) {
      keyMods = event.keyData.mod;
    }
    Widget pressed = null;
    if (event.kind == AppEvent.Kind.mouseButtonDown) {
      pressed = focusPressedEdit(event, ctx);
    }
    const CaretSnapshot before = caretSnapshot();
    bool consumed = false;
    switch (event.kind) {
    case AppEvent.Kind.keyDown:
      consumed = handleKeyDown(event.keyData, ctx);
      break;
    case AppEvent.Kind.textInput:
      consumed = handleTextInput(event.textData.text, ctx);
      break;
    case AppEvent.Kind.textEditing:
      consumed = handleTextEditing(event.textData.text, ctx);
      break;
    case AppEvent.Kind.mouseButtonDown:
      consumed = pressed !is null && handleMouseDown(event.mouse, ctx);
      break;
    case AppEvent.Kind.mouseMotion:
      consumed = handleMouseMotion(event.mouse, ctx);
      break;
    case AppEvent.Kind.mouseButtonUp:
      consumed = handleMouseUp(event.mouse);
      break;
    default:
      break;
    }
    if (consumed) {
      publishCaretChange(before, ctx);
    }
    return SystemEventResult(consumed, false);
  }

  override void update(ref WidgetSystemContext ctx) {
    syncModels(ctx);
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    pollFocus(ctx);
    syncModels(ctx);
  }

  override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
    if (id == invalidTimerId || id != blinkTimerId) {
      return;
    }
    auto comp = focusedComponent();
    if (comp is null || !comp.editing) {
      stopBlink();
      return;
    }
    comp.caretOn = !comp.caretOn;
    focused.update(WidgetUpdateScope.visuals);
  }

  override void onWidgetReleased(Widget w) {
    if (w !is null && w is dragEdit) {
      endDrag();
    }
    if (w is null || w !is focused) {
      return;
    }
    auto comp = focused.components.get!TextEditComponent();
    if (comp !is null) {
      comp.editing = false;
      comp.hasFocus = false;
      comp.preedit = null;
    }
    focused = null;
    stopBlink();
    stopTextInput();
  }

  /// Current caret-blink timer ID (or `invalidTimerId`).
  TimerId blinkTimer() const nothrow @safe {
    return blinkTimerId;
  }

  /// The focused text edit widget, or null.
  Widget focusedEdit() {
    return focused;
  }

private:
  /// Starts or ends sessions when the focused text edit changed.
  void pollFocus(ref WidgetSystemContext ctx) {
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    Widget cur = h !is null ? h.focusedWidget() : null;
    if (cur !is null && !acceptsTextInput(cur)) {
      cur = null;
    }
    if (cur is focused) {
      return;
    }
    if (focused !is null) {
      loseFocus(ctx);
    }
    if (cur !is null) {
      gainFocus(cur, ctx);
    }
  }

  void gainFocus(Widget w, ref WidgetSystemContext ctx) {
    focused = w;
    auto comp = w.components.get!TextEditComponent();
    comp.hasFocus = true;
    if (ctx.window !is null) {
      ctx.window.startTextInput();
      textInputWindow = ctx.window;
    }
    beginSession(w, comp, ctx);
  }

  void loseFocus(ref WidgetSystemContext ctx) {
    Widget w = focused;
    focused = null;
    endDrag();
    auto comp = w.components.get!TextEditComponent();
    if (comp !is null && !w.released) {
      comp.hasFocus = false;
      if (comp.editing) {
        commit(w, comp, ctx);
      } else {
        endSession(w, comp, ctx);
      }
    }
    stopBlink();
    stopTextInput();
  }

  void stopTextInput() {
    if (textInputWindow is null) {
      return;
    }
    textInputWindow.clearTextInputArea();
    textInputWindow.stopTextInput();
    textInputWindow = null;
  }

  /// Starts an edit session on `w` from the model.
  void beginSession(
    Widget w,
    TextEditComponent comp,
    ref WidgetSystemContext ctx
  ) {
    comp.resetDraftFromModel();
    comp.editing = true;
    comp.preedit = null;
    afterEdit(w, comp, ctx);
  }

  /// Ends the session of `w` and shows the model again.
  void endSession(
    Widget w,
    TextEditComponent comp,
    ref WidgetSystemContext ctx
  ) {
    comp.editing = false;
    comp.preedit = null;
    comp.caretOn = false;
    stopBlink();
    comp.resetDraftFromModel();
    refresh(w, comp, ctx);
  }

  /// Sends the draft as `editedEvent`, then ends the session.
  void commit(Widget w, TextEditComponent comp, ref WidgetSystemContext ctx) {
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (h !is null && comp.editedEvent.length > 0) {
      auto ev = ViewAppEventBuilder(comp.editedEvent)
        .widget(w)
        .data(comp.payloadFromDraft())
        .build();
      passViewEvent(h, w, ev);
    }
    endSession(w, comp, ctx);
  }

  /// Shows the caret (restarting its blink) and refreshes `w`.
  void afterEdit(
    Widget w,
    TextEditComponent comp,
    ref WidgetSystemContext ctx
  ) {
    stopBlink();
    blinkTimerId = startTimer(comp.style.blinkMs, TimerMode.repeat);
    comp.caretOn = true;
    refresh(w, comp, ctx);
  }

  /// Re-measures, scrolls to the caret, moves the IME area and redraws.
  void refresh(Widget w, TextEditComponent comp, ref WidgetSystemContext ctx) {
    const RectF content = w.contentArea();
    comp.layoutCaret(ctx.renderer, content.width);
    if (w is focused && textInputWindow !is null) {
      const RectF abs = absContentRect(w);
      const float cx = comp.canMeasure(ctx.renderer)
        ? comp.caretViewX(ctx.renderer)
        : 0.0f;
      textInputWindow.updateTextInputArea(
        cast(int) floor(abs.x),
        cast(int) floor(abs.y),
        cast(int) abs.width,
        cast(int) abs.height,
        cast(int) floor(cx)
      );
    }
    w.update(WidgetUpdateScope.visuals);
  }

  void stopBlink() {
    stopTimer(blinkTimerId);
  }

  /// Syncs every visible text edit and the focused one with its model.
  void syncModels(ref WidgetSystemContext ctx) {
    if (focused !is null) {
      syncModel(focused, ctx);
    }
    foreach (ref vw; ctx.visibleWidgets) {
      if (vw.widget !is null && vw.widget !is focused) {
        syncModel(vw.widget, ctx);
      }
    }
  }

  /// Shows a new model version; during a session only a changed model
  /// text replaces the draft (cursor or selection changes are ignored).
  void syncModel(Widget w, ref WidgetSystemContext ctx) {
    auto comp = w.components.get!TextEditComponent();
    if (comp is null || !comp.tracker.update()) {
      return;
    }
    if (comp.editing && comp.tracker.model.text == comp.syncedText) {
      return;
    }
    comp.resetDraftFromModel();
    refresh(w, comp, ctx);
  }

  TextEditComponent focusedComponent() {
    return focused !is null
      ? focused.components.get!TextEditComponent()
      : null;
  }

  /// Handles editing keys on the focused text edit. Returns true if the
  /// key was consumed.
  bool handleKeyDown(in AppEvent.KeyData k, ref WidgetSystemContext ctx) {
    auto comp = focusedComponent();
    if (comp is null || (k.mod & (Keymod.alt | Keymod.gui)) != 0) {
      return false;
    }
    const bool ctrl = (k.mod & Keymod.ctrl) != 0;
    if (isEnterKey(k) || isKey(k, Keycode.escape, Scancode.escape)) {
      if (ctrl || !comp.editing) {
        return false;
      }
      if (isEnterKey(k)) {
        commit(focused, comp, ctx);
      } else {
        endSession(focused, comp, ctx);
      }
      return true;
    }
    const KeyAction action = keyActionFromKey(k, ctrl);
    if (action == KeyAction.none) {
      return false;
    }
    if (!comp.editing) {
      beginSession(focused, comp, ctx);
    }
    applyKeyAction(comp.draft, action, (k.mod & Keymod.shift) != 0);
    afterEdit(focused, comp, ctx);
    return true;
  }

  /// Inserts committed text input. Returns true if consumed.
  bool handleTextInput(string text, ref WidgetSystemContext ctx) {
    auto comp = focusedComponent();
    if (comp is null) {
      return false;
    }
    if (!comp.editing) {
      beginSession(focused, comp, ctx);
    }
    comp.draft.insertText(text);
    comp.preedit = null;
    afterEdit(focused, comp, ctx);
    return true;
  }

  /// Stores the IME composition text. Returns true if consumed.
  bool handleTextEditing(string text, ref WidgetSystemContext ctx) {
    auto comp = focusedComponent();
    if (comp is null) {
      return false;
    }
    if (!comp.editing) {
      if (text.length == 0) {
        return true;
      }
      beginSession(focused, comp, ctx);
    }
    comp.preedit = text;
    afterEdit(focused, comp, ctx);
    return true;
  }

  /**
   * Returns the enabled text edit under a primary press, focused (through
   * the host when `FocusSystem` did not already focus it) so that its
   * session runs; null for other presses or when it cannot be focused.
   */
  Widget focusPressedEdit(in AppEvent event, ref WidgetSystemContext ctx) {
    if (event.mouse.button != primaryButton) {
      return null;
    }
    const p = PointF(event.mouse.x, event.mouse.y);
    auto hit = PressTracker!TextEditComponent.hitTest(ctx, p);
    if (hit.isNull || !acceptsTextInput(hit.get().widget)) {
      return null;
    }
    Widget w = hit.get().widget;
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (w !is focused && h !is null) {
      h.focusWidget(w);
      pollFocus(ctx);
    }
    return w is focused ? w : null;
  }

  /**
   * Places the caret of the focused edit at a primary press: Shift extends,
   * a double click selects a word, a triple click selects all. Starts a
   * drag. Returns true (consumed).
   */
  bool handleMouseDown(in AppEvent.MouseData m, ref WidgetSystemContext ctx) {
    auto comp = focusedComponent();
    if (!comp.editing) {
      beginSession(focused, comp, ctx);
    }
    const size_t index = indexFromPointer(focused, comp, m.x, ctx);
    const bool shift = (keyMods & Keymod.shift) != 0;
    dragEdit = focused;
    if (m.clicks >= 3) {
      comp.draft.selectAll();
      dragMode = DragMode.all;
    } else if (m.clicks == 2) {
      comp.draft.selectWordAt(index);
      wordStart = comp.draft.anchor;
      wordEnd = comp.draft.cursor;
      dragMode = DragMode.words;
    } else {
      comp.draft.moveTo(index, shift);
      dragMode = DragMode.chars;
    }
    afterEdit(focused, comp, ctx);
    return true;
  }

  /// Extends the selection of a running drag to the pointer. Returns true
  /// (consumed) while dragging.
  bool handleMouseMotion(
    in AppEvent.MouseData m,
    ref WidgetSystemContext ctx
  ) {
    if (dragEdit is null) {
      return false;
    }
    if (dragEdit !is focused || !acceptsTextInput(dragEdit) ||
        (m.state & primaryButtonMask) == 0) {
      // Focus moved, the edit got disabled or the release was missed.
      endDrag();
      return false;
    }
    auto comp = focusedComponent();
    if (!comp.editing || dragMode == DragMode.all) {
      return true;
    }
    const size_t index = indexFromPointer(focused, comp, m.x, ctx);
    if (dragMode == DragMode.words) {
      extendWordDrag(comp, index);
    } else {
      comp.draft.moveTo(index, true);
    }
    afterEdit(focused, comp, ctx);
    return true;
  }

  /// Ends a running drag on a primary release. Returns true (consumed)
  /// when a drag ended.
  bool handleMouseUp(in AppEvent.MouseData m) {
    if (m.button != primaryButton || dragEdit is null) {
      return false;
    }
    endDrag();
    return true;
  }

  void endDrag() {
    dragEdit = null;
    dragMode = DragMode.chars;
  }

  /// Selects whole words from the double-clicked word to the word at
  /// `index`.
  void extendWordDrag(TextEditComponent comp, size_t index) {
    TextEditState probe;
    probe.resetWithText(comp.draft.text, 0, 0);
    probe.selectWordAt(index);
    const string text = comp.draft.text;
    if (probe.anchor < wordStart) {
      comp.draft.resetWithText(text, probe.anchor, wordEnd);
    } else if (probe.cursor > wordEnd) {
      comp.draft.resetWithText(text, probe.cursor, wordStart);
    } else {
      comp.draft.resetWithText(text, wordEnd, wordStart);
    }
  }

  /**
   * Text index nearest to window x `windowX` in `w`. Outside the content
   * the index lies in the hidden text, so the caret scrolls into view.
   */
  size_t indexFromPointer(
    Widget w,
    TextEditComponent comp,
    float windowX,
    ref WidgetSystemContext ctx
  ) {
    const RectF content = absContentRectFromContext(w, ctx);
    comp.layoutCaret(ctx.renderer, content.width);
    return comp.offsets.indexFromX(windowX - content.x + comp.scrollX);
  }

  /// Cursor and selection of the focused edit (`w` null when none).
  CaretSnapshot caretSnapshot() {
    auto comp = focusedComponent();
    if (comp is null) {
      return CaretSnapshot.init;
    }
    const sel = comp.draft.selection();
    return CaretSnapshot(focused, comp.draft.cursor, sel.start, sel.end);
  }

  /**
   * After a handled input event of a running session: stores a moved
   * cursor in the model (no event, so a later paste knows where to insert)
   * and sends `selectionEvent` only when the selection appeared, was
   * cleared, or its start or end moved (see `selectionChanged`).
   */
  void publishCaretChange(
    in CaretSnapshot before,
    ref WidgetSystemContext ctx
  ) {
    auto comp = focusedComponent();
    if (comp is null || !comp.editing) {
      return;
    }
    const CaretSnapshot after = caretSnapshot();
    if (comp.tracker.model.cursor != after.cursor) {
      auto m = comp.tracker.edit();
      m.cursor = after.cursor;
      comp.tracker.commit(m);
    }
    if (comp.selectionEvent.length == 0 ||
        !selectionChanged(before, after)) {
      return;
    }
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (h is null) {
      return;
    }
    const ulong[AppEvent.ViewData.valueSize] value = [
      after.cursor, after.selStart, after.selEnd, 0
    ];
    auto ev = ViewAppEventBuilder(comp.selectionEvent)
      .widget(focused)
      .valueArray(value)
      .build();
    passViewEvent(h, focused, ev);
  }

  /// Widget with an active text input session; null when none.
  Widget focused;
  /// Text edit being drag-selected with the primary button; null when none.
  Widget dragEdit;
  DragMode dragMode = DragMode.chars;
  /// Double-clicked word range a word drag extends from.
  size_t wordStart;
  size_t wordEnd;
  /// Modifier state of the last key event (mouse events carry none).
  ushort keyMods;
  /// Window SDL text input was started on; null when stopped.
  Window textInputWindow;
  TimerId blinkTimerId = invalidTimerId;
}

package(yguilib):

/// True when `w` (allowed to be null) is a live, enabled text edit.
bool acceptsTextInput(Widget w) {
  return w !is null && !w.released && w.inputEnabled &&
    w.components.get!TextEditComponent() !is null;
}

private:

/// Primary (left) mouse button index and its `MouseData.state` bit.
enum ubyte primaryButton = 1;
enum uint primaryButtonMask = 1;

/// What a mouse drag extends by.
enum DragMode {
  chars,
  words,
  /// Started by a triple click: everything stays selected.
  all,
}

/// Cursor and selection of a text edit before an input event.
struct CaretSnapshot {
  /// The focused text edit; null when none.
  Widget w;
  size_t cursor;
  size_t selStart;
  size_t selEnd;
}

/**
 * True when the selection appeared, was cleared, or (while present) its
 * start or end moved between `before` and `after`. A `before` of another
 * widget counts as no selection.
 */
bool selectionChanged(in CaretSnapshot before, in CaretSnapshot after) {
  const bool hadSel = before.w is after.w &&
    before.selStart != before.selEnd;
  const bool hasSel = after.selStart != after.selEnd;
  if (hadSel != hasSel) {
    return true;
  }
  return hasSel &&
    (before.selStart != after.selStart || before.selEnd != after.selEnd);
}

enum KeyAction {
  none,
  left,
  right,
  wordLeft,
  wordRight,
  home,
  end,
  backspace,
  deleteForward,
  wordBackspace,
  wordDelete,
  selectAll,
}

bool isKey(in AppEvent.KeyData k, Keycode key, Scancode sc) {
  return k.key == key || k.scancode == sc;
}

bool isEnterKey(in AppEvent.KeyData k) {
  return isKey(k, Keycode.return_, Scancode.return_) ||
    isKey(k, Keycode.kpEnter, Scancode.kpEnter);
}

/// Maps an editing key (Ctrl state `ctrl`) to its action.
KeyAction keyActionFromKey(in AppEvent.KeyData k, bool ctrl) {
  if (isKey(k, Keycode.left, Scancode.left)) {
    return ctrl ? KeyAction.wordLeft : KeyAction.left;
  }
  if (isKey(k, Keycode.right, Scancode.right)) {
    return ctrl ? KeyAction.wordRight : KeyAction.right;
  }
  if (isKey(k, Keycode.home, Scancode.home)) {
    return KeyAction.home;
  }
  if (isKey(k, Keycode.end, Scancode.end)) {
    return KeyAction.end;
  }
  if (isKey(k, Keycode.backspace, Scancode.backspace)) {
    return ctrl ? KeyAction.wordBackspace : KeyAction.backspace;
  }
  if (isKey(k, Keycode.delete_, Scancode.delete_)) {
    return ctrl ? KeyAction.wordDelete : KeyAction.deleteForward;
  }
  // Letters match by keycode only (layout-dependent shortcut).
  if (ctrl && k.key == Keycode.a) {
    return KeyAction.selectAll;
  }
  return KeyAction.none;
}

void applyKeyAction(ref TextEditState st, KeyAction action, bool extend) {
  final switch (action) {
  case KeyAction.none:
    break;
  case KeyAction.left:
    st.moveLeft(extend);
    break;
  case KeyAction.right:
    st.moveRight(extend);
    break;
  case KeyAction.wordLeft:
    st.moveWordLeft(extend);
    break;
  case KeyAction.wordRight:
    st.moveWordRight(extend);
    break;
  case KeyAction.home:
    st.moveHome(extend);
    break;
  case KeyAction.end:
    st.moveEnd(extend);
    break;
  case KeyAction.backspace:
    st.deleteBackward();
    break;
  case KeyAction.deleteForward:
    st.deleteForward();
    break;
  case KeyAction.wordBackspace:
    st.deleteWordBackward();
    break;
  case KeyAction.wordDelete:
    st.deleteWordForward();
    break;
  case KeyAction.selectAll:
    st.selectAll();
    break;
  }
}

/// Absolute content rect of `w` from the sum of ancestor rect offsets.
RectF absContentRect(Widget w) {
  float x = 0.0f;
  float y = 0.0f;
  for (Widget p = w; p !is null; p = p.parent) {
    x += p.rect.x;
    y += p.rect.y;
  }
  const RectF ca = w.contentArea();
  return RectF(x + ca.x, y + ca.y, ca.width, ca.height);
}

/// Absolute content rect of `w` from its `VisibleWidget.absRect` in `ctx`,
/// else from `absContentRect`.
RectF absContentRectFromContext(Widget w, ref WidgetSystemContext ctx) {
  foreach (ref vw; ctx.visibleWidgets) {
    if (vw.widget is w) {
      const RectF ca = w.contentArea();
      return RectF(
        vw.absRect.x + ca.x, vw.absRect.y + ca.y, ca.width, ca.height
      );
    }
  }
  return absContentRect(w);
}

/**
 * `CustomDraw` delegate body: selection, text, preedit and caret of `comp`.
 * The canvas is translated to the absolute content origin; Renderer calls
 * are absolute, clipped to the content rect by the painter.
 */
void drawTextEdit(TextEditComponent comp, Renderer r, in Widget w) {
  Font font = r.font(comp.style.fontSize, comp.style.font);
  if (font is null) {
    return;
  }
  const RectF content = w.contentArea();
  comp.layoutCaret(r, content.width);
  const xf = r.canvas().transform();
  const float textH = r.logicFromPixelsFloat(font.height);
  const float y = floor(xf.f + (content.height - textH) * 0.5f);
  const float x0 = xf.e - comp.scrollX;
  const st = &comp.draft;

  if (comp.hasFocus && st.hasSelection()) {
    const sel = st.selection();
    const float sx = comp.offsets.xFromIndex(sel.start);
    const float ex = comp.offsets.xFromIndex(sel.end);
    r.drawFillRect(RectF(x0 + sx, y, ex - sx, textH), comp.style.selectionBg);
  }

  const ColorF tc = comp.style.text;
  if (comp.preedit.length == 0) {
    r.drawTextWithFont(st.text, PointF(x0, y), tc, font);
  } else {
    const float cx = comp.offsets.xFromIndex(st.cursor);
    const float pw = comp.textWidth(r, comp.preedit);
    r.drawTextWithFont(st.text[0 .. st.cursor], PointF(x0, y), tc, font);
    r.drawTextWithFont(comp.preedit, PointF(x0 + cx, y), tc, font);
    r.drawTextWithFont(st.text[st.cursor .. $], PointF(x0 + cx + pw, y), tc,
      font);
    r.drawFillRect(
      RectF(x0 + cx, y + textH - 1.0f, pw, 1.0f),
      comp.style.preeditUnderline
    );
  }

  if (comp.editing && comp.caretOn) {
    const float caretX = floor(xf.e + comp.caretViewX(r));
    r.drawFillRect(
      RectF(caretX, y, comp.style.caretWidth, textH),
      comp.style.caret
    );
  }
}

version (unittest) {
  import yguilib.controls.testing : DummyWidgetSystemHost;
  import yguilib.widget.visible : VisibleWidget;

  AppEvent keyDownEv(Keycode kc, Scancode sc, ushort mod) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, kc, sc, mod, false)
    );
  }

  AppEvent textInputEv(string text) {
    return AppEvent.textEvent(
      AppEvent.Kind.textInput,
      AppEvent.TextData(1, text)
    );
  }

  /// Fake monospace measurer: 10 logical pixels per code point.
  float monoWidth(string s) {
    import std.range : walkLength;

    return 10.0f * s.walkLength;
  }

  TextEditModel modelWithText(string text) {
    auto m = new TextEditModel();
    m.text = text;
    m.cursor = text.length;
    m.selStart = text.length;
    m.selEnd = text.length;
    return m;
  }

  /// Text edit + system + dummy host wired for headless tests.
  final class EditFixture {
    TextEditModel model;
    Widget edit;
    TextEditComponent comp;
    TextEditSystem sys;
    DummyWidgetSystemHost host;
    WidgetSystemContext ctx;

    this(string text) {
      import yguilib.uisystem : makeHeadlessUiSystem;

      model = modelWithText(text);
      auto tracker = ModelTracker!TextEditModel(model);
      TextEditBuilder b;
      edit = b.name("nameEdit")
        .tracker(tracker)
        .build(makeHeadlessUiSystem(), null, RectF(0, 0, 112, 28));
      comp = edit.components.get!TextEditComponent();
      comp.measurer = (string s) => monoWidth(s);
      host = new DummyWidgetSystemHost();
      sys = new TextEditSystem();
      sys.onRegister(host);
      ctx.host = host;
      // Shown at (20, 30): the content origin is (27, 35).
      ctx.visibleWidgets = [
        VisibleWidget(edit, RectF(20, 30, 112, 28), false, RectF.init)
      ];
    }

    SystemEventResult send(AppEvent ev) {
      return sys.handleEvent(ev, ctx);
    }

    SystemEventResult key(Keycode kc, Scancode sc, ushort mod) {
      return send(keyDownEv(kc, sc, mod));
    }

    void focus() {
      host.focusWidget(edit);
      sys.preLayout(ctx);
    }

    /// Primary button press at window (`x`, `y`) with `clicks` clicks.
    SystemEventResult press(float x, float y, ubyte clicks) {
      AppEvent.MouseData m;
      m.x = x;
      m.y = y;
      m.button = 1;
      m.down = true;
      m.clicks = clicks;
      return send(AppEvent.mouseEvent(AppEvent.Kind.mouseButtonDown, m));
    }

    /// Pointer motion to window (`x`, `y`) with button mask `state`.
    SystemEventResult motion(float x, float y, uint state) {
      AppEvent.MouseData m;
      m.x = x;
      m.y = y;
      m.state = state;
      return send(AppEvent.mouseEvent(AppEvent.Kind.mouseMotion, m));
    }

    /// Primary button release at window (`x`, `y`).
    SystemEventResult release(float x, float y) {
      AppEvent.MouseData m;
      m.x = x;
      m.y = y;
      m.button = 1;
      m.clicks = 1;
      return send(AppEvent.mouseEvent(AppEvent.Kind.mouseButtonUp, m));
    }

    /// Sent view events named `name`.
    AppEvent[] eventsNamed(string name) {
      AppEvent[] res;
      foreach (ref ev; host.sentEvents) {
        assert(ev.kind == AppEvent.Kind.view);
        if (ev.view.eventName == name) {
          res ~= ev;
        }
      }
      return res;
    }

    /// Number of sent view events named `name`.
    size_t countNamed(string name) {
      return eventsNamed(name).length;
    }

    /// Payload of the only sent event named `name`.
    TextEditPayload onlyPayload(string name) {
      auto evs = eventsNamed(name);
      assert(evs.length == 1);
      assert(evs[0].view.widget is edit);
      auto p = cast(TextEditPayload) evs[0].view.data;
      assert(p !is null);
      return p;
    }

    /// `[cursor, selStart, selEnd]` of the only `textSelection` event; clears
    /// the sent events.
    size_t[3] onlySelection() {
      auto evs = eventsNamed("textSelection");
      assert(evs.length == 1);
      assert(evs[0].view.widget is edit);
      const v = evs[0].view.value;
      assert(v[3] == 0);
      host.sentEvents = null;
      return [cast(size_t) v[0], cast(size_t) v[1], cast(size_t) v[2]];
    }

    /// Commits `m`'s changes made by `dg` (as a controller would).
    void editModel(scope void delegate(TextEditModel) dg) {
      model.edit();
      dg(model);
      model.commit();
    }

    /// Moves the model caret to 0 (no scroll when text overflows).
    void caretToStart() {
      editModel((TextEditModel m) {
        m.cursor = 0;
        m.selStart = 0;
        m.selEnd = 0;
      });
      sys.update(ctx);
    }
  }
}

// Builder naming, components and initial model text.
unittest {
  import yguilib.controls.testing : verifyAllNamed;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widget.layout_components : SizingMode;

  auto ui = makeHeadlessUiSystem();
  auto m = modelWithText("hello");
  auto tracker = ModelTracker!TextEditModel(m);
  TextEditStyle st;
  st.fontSize = 18.0f;
  TextEditBuilder b;
  auto w = b.name("nameEdit")
    .style(st)
    .tracker(tracker)
    .editedEvent("nameEdited")
    .selectionEvent("nameSelected")
    .build(ui, null, RectF(5, 6, 120, 28));
  verifyAllNamed(w);
  assert(w.name == "nameEdit");
  assert(w.rect == RectF(5, 6, 120, 28));
  assert(w.components.size.width.mode == SizingMode.fixed);
  assert(w.components.size.padding == st.padding);
  assert(w.components.background !is null && w.components.border !is null);
  assert(w.components.focus !is null && !w.components.focus.focused);
  assert(w.components.customDraw !is null);
  assert(w.components.textLabel is null);
  assert(w.handleInput && w.clipContents);
  auto comp = w.components.get!TextEditComponent();
  assert(comp !is null);
  assert(comp.editedEvent == "nameEdited");
  assert(comp.selectionEvent == "nameSelected");
  assert(comp.style.fontSize == 18.0f);
  assert(comp.displayText() == "hello" && !comp.isEditing());
  assert(comp.draft.cursor == 5);
  assert(!comp.tracker.update());

  // Defaults: name and event names.
  TextEditBuilder db;
  auto d = db.tracker(tracker).build(ui, null, RectF(0, 0, 80, 24));
  assert(d.name == "textEdit");
  auto dc = d.components.get!TextEditComponent();
  assert(dc.editedEvent == "textEdited");
  assert(dc.selectionEvent == "textSelection");
  assert(acceptsTextInput(d));
  d.inputEnabled = false;
  assert(!acceptsTextInput(d) && !acceptsTextInput(null));
}

// Focus starts a session; text input and Return send one textEdited event;
// a rejected commit shows the model text again; an accepted one shows it.
unittest {
  auto f = new EditFixture("hello");
  assert((f.sys.phases & SystemPhase.event) != 0);
  assert((f.sys.phases & SystemPhase.update) != 0);
  assert((f.sys.phases & SystemPhase.preLayout) != 0);

  // Nothing focused: text and keys pass through.
  assert(!f.send(textInputEv("x")).consumed);
  assert(!f.key(Keycode.left, Scancode.left, 0).consumed);
  assert(f.comp.displayText() == "hello");

  f.focus();
  assert(f.sys.focusedEdit() is f.edit);
  assert(f.comp.isEditing() && f.comp.hasFocus && f.comp.caretOn);
  assert(f.host.isTimerActive(f.sys.blinkTimer()));
  assert(f.host.timerMeta[f.sys.blinkTimer()].intervalMs == 530);
  assert(f.host.timerMeta[f.sys.blinkTimer()].mode == TimerMode.repeat);

  assert(f.send(textInputEv(" world")).consumed);
  assert(f.comp.displayText() == "hello world");
  assert(f.comp.draft.cursor == 11);
  assert(f.countNamed("textEdited") == 0);
  assert(f.model.text == "hello");

  // Blink toggles the caret.
  f.sys.onTimer(f.ctx, f.sys.blinkTimer(), 0.53f);
  assert(!f.comp.caretOn);
  f.sys.onTimer(f.ctx, f.sys.blinkTimer(), 0.53f);
  assert(f.comp.caretOn);

  // Return commits, ends the session, keeps focus; rejected -> model text.
  const TimerId blinkId = f.sys.blinkTimer();
  assert(f.key(Keycode.return_, Scancode.return_, 0).consumed);
  auto p = f.onlyPayload("textEdited");
  assert(p.text == "hello world");
  assert(p.cursor == 11 && p.selStart == 11 && p.selEnd == 11);
  assert(!f.comp.isEditing() && !f.comp.caretOn);
  assert(f.comp.displayText() == "hello");
  assert(!f.host.isTimerActive(blinkId));
  assert(f.sys.focusedEdit() is f.edit);

  // Return and Escape outside a session pass through.
  assert(!f.key(Keycode.return_, Scancode.return_, 0).consumed);
  assert(!f.key(Keycode.kpEnter, Scancode.kpEnter, 0).consumed);
  assert(!f.key(Keycode.escape, Scancode.escape, 0).consumed);
  assert(f.countNamed("textEdited") == 1);

  // Typing restarts a session from the model; keypad Enter commits.
  f.host.sentEvents = null;
  assert(f.send(textInputEv("!")).consumed);
  assert(f.comp.isEditing() && f.comp.displayText() == "hello!");
  assert(f.key(Keycode.kpEnter, Scancode.kpEnter, 0).consumed);
  p = f.onlyPayload("textEdited");
  assert(p.text == "hello!");

  // The controller accepts: the update phase shows the new model text.
  f.editModel((TextEditModel m) {
    m.text = p.text;
    m.cursor = p.cursor;
    m.selStart = p.selStart;
    m.selEnd = p.selEnd;
  });
  f.sys.update(f.ctx);
  assert(f.comp.displayText() == "hello!" && !f.comp.isEditing());
  f.sys.onUnregister();
}

// Escape cancels; Ctrl+Left and Shift+Right edit the selection; editing
// keys restart a session; model selection seeds the draft.
unittest {
  enum ushort ctrl = Keymod.lctrl;
  enum ushort shift = Keymod.lshift;
  auto f = new EditFixture("foo bar");
  f.focus();
  f.send(textInputEv("X"));
  assert(f.comp.displayText() == "foo barX");
  assert(f.key(Keycode.escape, Scancode.escape, 0).consumed);
  assert(f.countNamed("textEdited") == 0);
  assert(!f.comp.isEditing() && f.comp.displayText() == "foo bar");

  // Ctrl+Left starts a session and moves by word; Shift+Right selects.
  assert(f.key(Keycode.left, Scancode.left, ctrl).consumed);
  assert(f.comp.isEditing() && f.comp.draft.cursor == 4);
  assert(f.key(Keycode.right, Scancode.right, shift).consumed);
  assert(f.comp.draft.anchor == 4 && f.comp.draft.cursor == 5);
  assert(f.key(Keycode.right, Scancode.right, ctrl | shift).consumed);
  assert(f.comp.draft.anchor == 4 && f.comp.draft.cursor == 7);
  assert(f.key(Keycode.home, Scancode.home, 0).consumed);
  assert(f.comp.draft.cursor == 0 && !f.comp.draft.hasSelection());
  assert(f.key(Keycode.end, Scancode.end, shift).consumed);
  assert(f.comp.draft.anchor == 0 && f.comp.draft.cursor == 7);
  assert(f.key(Keycode.left, Scancode.left, 0).consumed);
  assert(f.comp.draft.cursor == 0 && !f.comp.draft.hasSelection());

  // Typing over a selection replaces it.
  f.key(Keycode.right, Scancode.right, ctrl | shift);
  f.send(textInputEv("baz"));
  assert(f.comp.displayText() == "baz bar");

  // Deletion keys and Ctrl+A.
  f.key(Keycode.end, Scancode.end, 0);
  assert(f.key(Keycode.backspace, Scancode.backspace, ctrl).consumed);
  assert(f.comp.displayText() == "baz ");
  f.key(Keycode.backspace, Scancode.backspace, 0);
  assert(f.comp.displayText() == "baz");
  f.key(Keycode.home, Scancode.home, 0);
  assert(f.key(Keycode.delete_, Scancode.delete_, 0).consumed);
  assert(f.comp.displayText() == "az");
  f.send(textInputEv("b. c"));
  f.key(Keycode.home, Scancode.home, 0);
  f.key(Keycode.delete_, Scancode.delete_, ctrl);
  assert(f.comp.displayText() == ". caz");
  assert(f.key(Keycode.a, Scancode.a, ctrl).consumed);
  assert(f.comp.draft.anchor == 0 && f.comp.draft.cursor == 5);
  assert(!f.key(Keycode.a, Scancode.a, 0).consumed);

  // Return reports the selection.
  f.key(Keycode.left, Scancode.left, 0);
  f.key(Keycode.right, Scancode.right, shift);
  f.key(Keycode.return_, Scancode.return_, 0);
  auto p = f.onlyPayload("textEdited");
  assert(p.text == ". caz");
  assert(p.selStart == 0 && p.selEnd == 1 && p.cursor == 1);

  // A model selection seeds the next session (cursor at selStart).
  f.editModel((TextEditModel m) {
    m.text = "abcdef";
    m.selStart = 1;
    m.selEnd = 4;
    m.cursor = 1;
  });
  f.sys.update(f.ctx);
  f.key(Keycode.right, Scancode.right, shift);
  assert(f.comp.draft.anchor == 4 && f.comp.draft.cursor == 2);
  f.sys.onUnregister();
}

// Keys that must pass through: Tab, F6, other Ctrl and Alt/Gui combos.
unittest {
  auto f = new EditFixture("abc");
  f.focus();
  assert(!f.key(Keycode.tab, Scancode.tab, 0).consumed);
  assert(!f.key(Keycode.tab, Scancode.tab, Keymod.lshift).consumed);
  assert(!f.key(Keycode.f6, Scancode.f6, 0).consumed);
  assert(!f.key(Keycode.c, Scancode.c, Keymod.lctrl).consumed);
  assert(!f.key(Keycode.left, Scancode.left, Keymod.lalt).consumed);
  assert(!f.key(Keycode.a, Scancode.a, Keymod.lgui).consumed);
  assert(!f.key(Keycode.return_, Scancode.return_, Keymod.lctrl).consumed);
  assert(!f.key(Keycode.escape, Scancode.escape, Keymod.lctrl).consumed);
  assert(f.comp.isEditing() && f.countNamed("textEdited") == 0);
  f.sys.onUnregister();
}

// Focus loss commits; disabling counts as focus loss; outside model
// changes replace the draft; release stops the blink timer; preedit.
unittest {
  auto f = new EditFixture("abc");
  f.focus();
  f.send(textInputEv("d"));
  const TimerId blinkId = f.sys.blinkTimer();
  f.host.clearFocus();
  assert(!f.send(AppEvent(AppEvent.Kind.update)).consumed);
  auto p = f.onlyPayload("textEdited");
  assert(p.text == "abcd");
  assert(!f.comp.isEditing() && !f.comp.hasFocus);
  assert(f.comp.displayText() == "abc");
  assert(!f.host.isTimerActive(blinkId));
  assert(f.sys.focusedEdit() is null);

  // Focus loss without a session sends nothing.
  f.host.sentEvents = null;
  f.focus();
  f.key(Keycode.return_, Scancode.return_, 0);
  f.host.sentEvents = null;
  f.host.clearFocus();
  f.sys.preLayout(f.ctx);
  assert(f.countNamed("textEdited") == 0);

  // Disabled while focused: commits and ignores further text.
  f.focus();
  f.send(textInputEv("e"));
  f.edit.inputEnabled = false;
  assert(!f.send(textInputEv("f")).consumed);
  assert(f.onlyPayload("textEdited").text == "abce");
  f.edit.inputEnabled = true;
  f.host.sentEvents = null;

  // An outside model change replaces the draft of a running session.
  f.sys.preLayout(f.ctx);
  assert(f.comp.isEditing());
  f.send(textInputEv("zz"));
  f.editModel((TextEditModel m) {
    m.text = "new";
    m.cursor = 1;
    m.selStart = 1;
    m.selEnd = 1;
  });
  f.sys.update(f.ctx);
  assert(f.comp.isEditing() && f.comp.displayText() == "new");
  assert(f.comp.draft.cursor == 1);

  // Preedit is stored, then cleared by committed text.
  auto editing = AppEvent.textEvent(
    AppEvent.Kind.textEditing, AppEvent.TextData(1, "ka", 2, 0)
  );
  assert(f.send(editing).consumed);
  assert(f.comp.preedit == "ka" && f.comp.displayText() == "new");
  f.send(textInputEv("K"));
  assert(f.comp.preedit.length == 0 && f.comp.displayText() == "nKew");

  // Releasing the edited widget ends the session without an event.
  const TimerId id = f.sys.blinkTimer();
  assert(f.host.isTimerActive(id));
  f.sys.onWidgetReleased(f.edit);
  assert(!f.host.isTimerActive(id) && f.sys.focusedEdit() is null);
  assert(!f.comp.isEditing());
  assert(f.countNamed("textEdited") == 0);
  f.sys.onUnregister();
}

// A controller storing the selection from textSelection in the model keeps
// the typed draft; a later model text change still replaces it.
unittest {
  auto f = new EditFixture("abc");
  f.focus();
  f.send(textInputEv("de"));
  f.host.sentEvents = null;
  f.key(Keycode.left, Scancode.left, Keymod.lshift);
  assert(f.comp.displayText() == "abcde");
  const size_t[3] sel = f.onlySelection();
  assert(sel == [4, 4, 5]);
  f.editModel((TextEditModel m) {
    m.cursor = sel[0];
    m.selStart = sel[1];
    m.selEnd = sel[2];
  });
  f.sys.update(f.ctx);
  f.sys.preLayout(f.ctx);
  assert(f.comp.isEditing() && f.comp.displayText() == "abcde");
  assert(f.comp.draft.anchor == 5 && f.comp.draft.cursor == 4);
  assert(f.model.text == "abc");

  // Return still commits the intact draft.
  f.key(Keycode.return_, Scancode.return_, 0);
  assert(f.onlyPayload("textEdited").text == "abcde");
  assert(f.comp.displayText() == "abc");

  // Outside a session a selection-only change is shown.
  f.editModel((TextEditModel m) {
    m.cursor = 1;
    m.selStart = 1;
    m.selEnd = 1;
  });
  f.sys.update(f.ctx);
  assert(f.comp.draft.cursor == 1);

  // A model text change during a session replaces the draft.
  f.send(textInputEv("x"));
  assert(f.comp.displayText() == "axbc");
  f.editModel((TextEditModel m) {
    m.text = "zz";
    m.cursor = 2;
    m.selStart = 2;
    m.selEnd = 2;
  });
  f.sys.update(f.ctx);
  assert(f.comp.isEditing() && f.comp.displayText() == "zz");
  f.sys.onUnregister();
}

// Horizontal scrolling keeps the caret inside the content width.
unittest {
  // 112 wide, padding 6 + 6, border 1 + 1: content is 98 wide.
  auto f = new EditFixture("");
  const float viewW = f.edit.contentArea().width;
  assert(viewW == 98.0f);
  f.focus();
  f.send(textInputEv("0123456789abcdef"));
  // Caret at 160, view 98, caret width 1: scrolled to 63.
  assert(f.comp.scrollX == 63.0f);
  assert(f.comp.caretViewX(null) == 97.0f);
  f.key(Keycode.home, Scancode.home, 0);
  assert(f.comp.scrollX == 0.0f);
  f.key(Keycode.end, Scancode.end, 0);
  assert(f.comp.scrollX == 63.0f);
  // Deleting near the end pulls the text back (no empty tail).
  f.key(Keycode.backspace, Scancode.backspace, Keymod.lctrl);
  assert(f.comp.displayText().length == 0 && f.comp.scrollX == 0.0f);
  f.sys.onUnregister();
}

// Mouse: presses outside are ignored; a click focuses and places the caret;
// Shift+click extends; a drag selects and scrolls past the content edges;
// one selection event per change.
unittest {
  // Content origin x is 27; 10 px per character; mid-cell rounds right.
  float xAt(size_t index) {
    return 27.0f + 10.0f * index;
  }

  auto f = new EditFixture("hello world");
  f.caretToStart();
  assert(!f.press(10, 40, 1).consumed);
  assert(!f.press(xAt(3), 10, 1).consumed);
  assert(!f.motion(xAt(3), 40, 1).consumed);
  assert(f.sys.focusedEdit() is null && !f.comp.isEditing());
  assert(f.host.sentEvents.length == 0);

  // Without FocusSystem the system focuses through the host.
  assert(f.press(xAt(3) + 2, 40, 1).consumed);
  assert(f.host.focusedWidget() is f.edit && f.comp.isEditing());
  assert(f.comp.draft.cursor == 3 && !f.comp.draft.hasSelection());
  // A caret move without a selection: model cursor only, no event.
  assert(f.countNamed("textSelection") == 0);
  assert(f.model.cursor == 3);
  f.host.sentEvents = null;
  assert(f.release(xAt(3), 40).consumed);
  assert(!f.release(xAt(3), 40).consumed);
  // Clicking the same spot changes nothing: consumed, no event.
  assert(f.press(xAt(3) - 4, 40, 1).consumed);
  assert(f.release(xAt(3), 40).consumed);
  assert(f.host.sentEvents.length == 0);

  // Shift+click extends from the anchor (Shift from the last key event).
  f.key(Keycode.lshift, Scancode.lshift, Keymod.lshift);
  assert(f.press(xAt(8), 40, 1).consumed);
  assert(f.comp.draft.anchor == 3 && f.comp.draft.cursor == 8);
  assert(f.onlySelection() == [8, 3, 8]);
  f.release(xAt(8), 40);
  f.send(AppEvent.keyEvent(
    AppEvent.Kind.keyUp,
    AppEvent.KeyData(1, Keycode.lshift, Scancode.lshift, 0, false)
  ));
  f.press(xAt(1), 40, 1);
  assert(f.onlySelection() == [1, 1, 1]);

  // Drag: each motion event extends; unchanged motion sends nothing.
  assert(f.motion(xAt(4), 40, 1).consumed);
  assert(f.onlySelection() == [4, 1, 4]);
  assert(f.motion(xAt(4) + 1, 50, 1).consumed);
  assert(f.host.sentEvents.length == 0);
  assert(f.motion(xAt(2), 40, 1).consumed);
  assert(f.onlySelection() == [2, 1, 2]);
  // Past the right edge: caret at the end, scrolled into view.
  assert(f.motion(200, 40, 1).consumed);
  assert(f.onlySelection() == [11, 1, 11]);
  assert(f.comp.scrollX == 13.0f);
  // Past the left edge: into the hidden text, scrolled back.
  assert(f.motion(xAt(0) - 15, 40, 1).consumed);
  assert(f.onlySelection() == [0, 0, 1]);
  assert(f.comp.scrollX == 0.0f);
  assert(f.release(0, 40).consumed);
  assert(!f.motion(xAt(5), 40, 0).consumed);
  assert(f.comp.draft.anchor == 1 && f.comp.draft.cursor == 0);

  // A missed release: motion without the button ends the drag.
  f.press(xAt(2), 40, 1);
  f.host.sentEvents = null;
  assert(!f.motion(xAt(6), 40, 0).consumed);
  assert(!f.motion(xAt(6), 40, 1).consumed);
  assert(f.comp.draft.cursor == 2 && f.host.sentEvents.length == 0);

  // Other buttons and disabled edits are ignored.
  AppEvent.MouseData rm;
  rm.x = xAt(5);
  rm.y = 40;
  rm.button = 3;
  rm.clicks = 1;
  assert(!f.send(AppEvent.mouseEvent(AppEvent.Kind.mouseButtonDown, rm))
    .consumed);
  f.edit.inputEnabled = false;
  assert(!f.press(xAt(5), 40, 1).consumed);
  f.sys.onUnregister();
}

// Double click selects a word and drags by words; triple click selects
// all; selection events from keys and text; empty name disables them.
unittest {
  float xAt(size_t index) {
    return 27.0f + 10.0f * index;
  }

  auto f = new EditFixture("foo bar baz");
  f.caretToStart();
  f.focus();
  f.press(xAt(5), 40, 1);
  f.host.sentEvents = null;
  assert(f.press(xAt(5), 40, 2).consumed);
  assert(f.comp.draft.anchor == 4 && f.comp.draft.cursor == 7);
  assert(f.onlySelection() == [7, 4, 7]);
  f.motion(xAt(9), 40, 1);
  assert(f.onlySelection() == [11, 4, 11]);
  f.motion(xAt(1), 40, 1);
  assert(f.onlySelection() == [0, 0, 7]);
  f.motion(xAt(5) + 1, 40, 1);
  assert(f.onlySelection() == [7, 4, 7]);
  f.release(xAt(5), 40);

  assert(f.press(xAt(5), 40, 3).consumed);
  assert(f.onlySelection() == [11, 0, 11]);
  assert(f.motion(xAt(1), 40, 1).consumed);
  assert(f.host.sentEvents.length == 0);
  f.release(xAt(1), 40);

  // Keys: one event per change; a key that changes nothing sends none.
  enum ushort shift = Keymod.lshift;
  f.key(Keycode.home, Scancode.home, 0);
  assert(f.onlySelection() == [0, 0, 0]);
  assert(f.key(Keycode.home, Scancode.home, 0).consumed);
  assert(f.host.sentEvents.length == 0);
  f.key(Keycode.right, Scancode.right, shift);
  assert(f.onlySelection() == [1, 0, 1]);
  f.send(textInputEv("X"));
  assert(f.onlySelection() == [1, 1, 1]);
  // Caret moves and typing without a selection: no event, but the model
  // cursor follows (for a later paste).
  f.key(Keycode.right, Scancode.right, 0);
  assert(f.countNamed("textSelection") == 0 && f.model.cursor == 2);
  f.send(textInputEv("Y"));
  assert(f.countNamed("textSelection") == 0 && f.model.cursor == 3);
  assert(f.comp.displayText() == "XoYo bar baz");
  // Moving an existing selection's end sends one event per change.
  f.key(Keycode.right, Scancode.right, shift);
  assert(f.onlySelection() == [4, 3, 4]);
  f.key(Keycode.right, Scancode.right, shift);
  assert(f.onlySelection() == [5, 3, 5]);
  f.key(Keycode.left, Scancode.left, 0);
  assert(f.onlySelection() == [3, 3, 3]);
  assert(f.model.cursor == 3);
  // Ending the session (Return, Escape) sends no selection event.
  f.key(Keycode.return_, Scancode.return_, 0);
  assert(f.countNamed("textSelection") == 0);
  assert(f.countNamed("textEdited") == 1);
  f.host.sentEvents = null;

  f.comp.selectionEvent = null;
  f.press(xAt(2), 40, 2);
  f.key(Keycode.end, Scancode.end, 0);
  assert(f.host.sentEvents.length == 0);
  f.sys.onUnregister();
}

// UiSystem.textInputActive() follows focus of an enabled text edit.
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 320, 240))
    .build();
  auto m = modelWithText("abc");
  auto tracker = ModelTracker!TextEditModel(m);
  TextEditBuilder b;
  auto edit = b.tracker(tracker).build(ui, root, RectF(10, 10, 100, 28));
  auto other = WidgetBuilder.make(ui)
    .parent(root)
    .name("other")
    .rect(RectF(10, 50, 100, 28))
    .focus(false)
    .build();

  assert(!ui.textInputActive());
  ui.focusWidget(edit);
  assert(ui.focusedWidget() is edit);
  assert(ui.textInputActive());
  edit.inputEnabled = false;
  assert(!ui.textInputActive());
  edit.inputEnabled = true;
  ui.focusWidget(other);
  assert(!ui.textInputActive());
  ui.clearFocus();
  assert(!ui.textInputActive());
}

// GL: a focused edit draws its caret after the text; blink hides it.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, near;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widget.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widget.internal.widget_painter : WidgetPainterSystem;

  auto gw = GlTestWindow("test_text_edit");
  scope(exit) gw.destroy();
  scope(exit) gw.endTargets();
  auto r = gw.renderer();

  auto m = modelWithText("Hi");
  auto tracker = ModelTracker!TextEditModel(m);
  TextEditStyle st;
  st.bg = ColorF(0, 0, 0, 1);
  st.caret = ColorF(0, 1, 0, 1);
  st.caretWidth = 2.0f;
  TextEditBuilder b;
  auto edit = b.style(st)
    .tracker(tracker)
    .build(makeHeadlessUiSystem(), null, RectF(10, 10, 200, 30));

  auto host = new DummyWidgetSystemHost();
  auto sys = new TextEditSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.window = gw.window();
  ctx.renderer = r;
  host.focusWidget(edit);
  sys.preLayout(ctx);
  auto comp = edit.components.get!TextEditComponent();
  assert(comp.isEditing() && comp.caretOn);

  auto collector = new VisibleWidgetsCollector;
  auto painter = new WidgetPainterSystem;
  const RectF ca = edit.contentArea();
  const float hiW = r.measureTextWithFontName("Hi", st.fontSize, null).x;
  const int cx = cast(int)(10 + ca.x + hiW) + 1;
  const int cy = cast(int)(10 + ca.y + ca.height * 0.5f);

  void paint() {
    r.clearFrame(ColorF(0, 0, 0, 1));
    edit.dirty = true;
    auto widgets = collector.collectVisibleWithViewport(
      edit, 320.0f, 240.0f, false
    );
    painter.drawTree(widgets, r);
    r.flush();
  }

  paint();
  assert(near(cx, cy, 0, 255, 0, 8));
  sys.onTimer(ctx, sys.blinkTimer(), 0.53f);
  assert(!comp.caretOn);
  paint();
  assert(near(cx, cy, 0, 0, 0, 8));

  // Focus loss stops text input on the window and commits.
  host.clearFocus();
  sys.preLayout(ctx);
  assert(host.sentEvents.length == 1);
  sys.onUnregister();
}
