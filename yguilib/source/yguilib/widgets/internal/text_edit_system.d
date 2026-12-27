/**
 * text_edit_system.d - Built-in `WidgetSystem` driving single-line text
 * edits (`TextEditComponent`): focus sessions, keys, clipboard shortcuts,
 * text input, IME preedit, mouse click/drag selection, model sync, and
 * caret blink.
 */
module yguilib.widgets.internal.text_edit_system;

import std.math : floor;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId, EventRegistry;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.internal.allochelpers : ReusableArray;
import yguilib.internal.common : absContentRect, hitTestTopmost,
  scopeRootFromRoot;
import yguilib.model_store : ModelSlotId;
import yguilib.render.render_types : PointF, RectF;
import yguilib.timers : invalidTimerId, TimerId, TimerMode;
import yguilib.widgets.widget : isEffectivelyEnabled, Widget, WidgetUpdateScope;
import yguilib.widgets.internal.press_support : defaultButtonFromRoot,
  isEnterKey;
import yguilib.widgets.internal.text_edit_state : TextEditState;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.text_edit_comp : TextEditComponent, TextEditEvents,
  TextSelection;
import yguilib.widgets.widget_view : passViewEvent;
import yguilib.window : Window;

package(yguilib):

/// WidgetSystem editing the focused text edit (keys, text, IME, commit).
final class TextEditSystem : WidgetSystem {
  /// Registers `TextEditEvents` in `registry` (not null) and keeps the ids.
  this(EventRegistry registry) {
    assert(registry !is null);
    fEvents = registry.registerSet!TextEditEvents("yguilib.textedit");
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.capture | SystemPhase.event | SystemPhase.preLayout;
  }

  override void onUnregister() {
    fWatched.clear();
    stopBlink();
    stopTextInput();
    endDrag();
    focused = null;
    needsRefresh = false;
    super.onUnregister();
  }

  /// Subscribes `w` (allowed to be null) to `onModelsChanged` when its
  /// `TextEditModel` is registered in the host's `ModelStore`.
  package(yguilib) void watchWidget(Widget w) {
    if (w is null || w.getReleased() || w.components.textEdit is null ||
        host is null || host.getModelStore() is null) {
      return;
    }
    const ModelSlotId slot =
      w.components.textEdit.tracker.getModel().getSlotId();
    if (slot.isNull) {
      return;
    }
    if (fWatched.addUnique(w)) {
      host.getModelStore().watchSystem(slot, this);
    }
  }

  /**
   * Capture pass: while an enabled text edit is focused, consumes text and
   * IME events and every key down without Ctrl/Alt/Gui (printable keys
   * too: their text arrives as `textInput`), so 1-key app shortcuts never
   * fire while typing. F-keys, and Enter/Esc outside an editing session,
   * pass through, as does Enter after its commit in a dialog with a default
   * button; Ctrl shortcuts pass unless they edit. Clipboard
   * shortcuts (`Ctrl+C/V/X`, `Ctrl+Insert`, `Shift+Insert`,
   * `Shift+Delete`) are consumed when the focused edit is in the focus
   * scope (the active modal root, if any).
   */
  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    pollFocus(ctx);
    if (event.getKind() == AppEvent.Kind.keyDown ||
        event.getKind() == AppEvent.Kind.keyUp) {
      keyMods = event.getKeyData().mod;
    }
    auto comp = getFocusedComponent();
    if (comp is null) {
      return SystemEventResult(false, false);
    }
    if (event.getKind() == AppEvent.Kind.keyDown) {
      const ClipboardAction clip = clipboardActionFromKey(event.getKeyData());
      if (clip != ClipboardAction.none && focusedInScope(ctx)) {
        return handleClipboardKey(event.getKeyData(), clip, ctx);
      }
    }
    const CaretSnapshot before = caretSnapshot();
    bool consumed = false;
    switch (event.getKind()) {
    case AppEvent.Kind.keyDown:
      consumed = handleKeyDown(event.getKeyData(), ctx) ||
        capturesKey(event.getKeyData(), comp.editing);
      break;
    case AppEvent.Kind.textInput:
      consumed = handleTextInput(event.getTextData().text, ctx);
      break;
    case AppEvent.Kind.textEditing:
      consumed = handleTextEditing(event.getTextData().text, ctx);
      break;
    default:
      break;
    }
    if (consumed) {
      publishCaretChange(before, ctx);
    }
    return SystemEventResult(consumed, false);
  }

  /// Bubble pass: mouse press/drag/release editing.
  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    pollFocus(ctx);
    Widget pressed = null;
    if (event.getKind() == AppEvent.Kind.mouseButtonDown) {
      pressed = focusPressedEdit(event, ctx);
    }
    const CaretSnapshot before = caretSnapshot();
    bool consumed = false;
    switch (event.getKind()) {
    case AppEvent.Kind.mouseButtonDown:
      consumed = pressed !is null && handleMouseDown(event.getMouse(), ctx);
      break;
    case AppEvent.Kind.mouseMotion:
      consumed = handleMouseMotion(event.getMouse(), ctx);
      break;
    case AppEvent.Kind.mouseButtonUp:
      consumed = handleMouseUp(event.getMouse());
      break;
    default:
      break;
    }
    if (consumed) {
      publishCaretChange(before, ctx);
    }
    return SystemEventResult(consumed, false);
  }

  override bool onModelsChanged(ref WidgetSystemContext ctx) {
    if (focused !is null) {
      syncModel(focused, ctx);
    }
    foreach (w; fWatched[]) {
      if (w !is null && !w.getReleased() && w !is focused) {
        syncModel(w, ctx);
      }
    }
    return false;
  }

  override void preLayout(ref WidgetSystemContext ctx) {
    pollFocus(ctx);
    syncModels(ctx);
    if (needsRefresh && focused !is null) {
      needsRefresh = false;
      auto comp = getFocusedComponent();
      if (comp !is null) {
        refresh(focused, comp, ctx);
      }
    }
  }

  override void onTimer(ref WidgetSystemContext ctx, TimerId id, float dt) {
    if (id == invalidTimerId || id != blinkTimerId) {
      return;
    }
    auto comp = getFocusedComponent();
    if (comp is null || !comp.editing) {
      stopBlink();
      return;
    }
    comp.caretOn = !comp.caretOn;
    focused.update(WidgetUpdateScope.visuals);
  }

  override void onWidgetReleased(Widget w) {
    if (w !is null) {
      unwatchWidget(w);
    }
    if (w !is null && w is dragEdit) {
      endDrag();
    }
    if (w is null || w !is focused) {
      return;
    }
    auto comp = focused.components.textEdit;
    if (comp !is null) {
      comp.editing = false;
      comp.hasFocus = false;
      comp.preedit = null;
    }
    focused = null;
    needsRefresh = false;
    stopBlink();
    stopTextInput();
  }

  /// Current caret-blink timer ID (or `invalidTimerId`).
  TimerId getBlinkTimer() const nothrow @safe {
    return blinkTimerId;
  }

  /// The focused text edit widget, or null.
  Widget getFocusedEdit() {
    return focused;
  }

  /// Returns the selected UTF-8 slice of `w`, or null when none or when
  /// `w` (allowed to be null) is not a live, enabled text edit.
  string selectedTextOf(Widget w) const {
    if (!acceptsTextInput(w)) {
      return null;
    }
    const comp = w.components.textEdit;
    if (!comp.draft.hasSelection()) {
      return null;
    }
    const sel = comp.draft.getSelection();
    return comp.draft.text[sel.start .. sel.end];
  }

  /// True when `w` (allowed to be null) is a live, enabled text edit with
  /// a non-empty selection.
  bool hasSelectionOf(Widget w) const {
    return acceptsTextInput(w) && w.components.textEdit.draft.hasSelection();
  }

  /**
   * Cuts the current selection of `w` and returns the removed text, or
   * null when nothing was selected or `w` (allowed to be null) is not a
   * live, enabled text edit.
   */
  string cutSelection(Widget w) {
    if (!acceptsTextInput(w) || w.components.textEdit.readOnly) {
      return null;
    }
    syncFocusFromHost();
    auto comp = w.components.textEdit;
    if (!comp.draft.hasSelection()) {
      return null;
    }
    const CaretSnapshot before = caretSnapshot();
    if (!comp.editing) {
      comp.resetDraftFromModel();
      comp.editing = true;
    }
    const sel = comp.draft.getSelection();
    const string removed = comp.draft.text[sel.start .. sel.end];
    comp.draft.deleteBackward();
    finishExternalEdit(w, comp, before);
    return removed;
  }

  /**
   * Inserts `text` at the caret of `w` (replacing any selection). No-op
   * when `text` is empty or `w` (allowed to be null) is not a live,
   * enabled text edit.
   */
  void pasteText(Widget w, string text) {
    if (text.length == 0 || !acceptsTextInput(w)
        || w.components.textEdit.readOnly) {
      return;
    }
    syncFocusFromHost();
    auto comp = w.components.textEdit;
    const CaretSnapshot before = caretSnapshot();
    if (!comp.editing) {
      comp.resetDraftFromModel();
      comp.editing = true;
    }
    comp.draft.insertText(text);
    finishExternalEdit(w, comp, before);
  }

  /**
   * Applies clipboard `action` on `target` (allowed to be null) through the
   * host clipboard. Returns true when the text draft was mutated; false
   * when nothing changed, there is no host, or `target` is not a live,
   * enabled text edit.
   */
  bool applyClipboardAction(Widget target, ClipboardAction action) {
    if (host is null || !acceptsTextInput(target)) {
      return false;
    }
    final switch (action) {
    case ClipboardAction.none:
      return false;
    case ClipboardAction.copy:
      const string selected = selectedTextOf(target);
      if (selected.length > 0) {
        host.setClipboardText(selected);
      }
      return false;
    case ClipboardAction.cut:
      const string removed = cutSelection(target);
      if (removed.length == 0) {
        return false;
      }
      host.setClipboardText(removed);
      return true;
    case ClipboardAction.paste:
      const string clip = host.getClipboardText();
      if (clip.length == 0 || target.components.textEdit.readOnly) {
        return false;
      }
      pasteText(target, clip);
      return true;
    }
  }

private:
  TextEditEvents fEvents;

  /// True when the focused edit lies in the focus scope of `ctx.root` (the
  /// active modal root, else the root); always true without a root.
  bool focusedInScope(ref WidgetSystemContext ctx) {
    if (ctx.root is null) {
      return true;
    }
    Widget scopeRoot = scopeRootFromRoot(ctx.root);
    return scopeRoot !is null &&
      (focused is scopeRoot || focused.isChildOf(scopeRoot));
  }

  /// Applies a clipboard shortcut on the focused edit; a repeat is consumed
  /// as a no-op. Requests a view update when the draft changed.
  SystemEventResult handleClipboardKey(
    in AppEvent.KeyData k,
    ClipboardAction action,
    ref WidgetSystemContext ctx
  ) {
    if (k.repeat) {
      return SystemEventResult(true, false);
    }
    const bool changed = applyClipboardAction(focused, action);
    if (changed) {
      WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
      if (h !is null) {
        h.sendAppEvent(AppEvent.makeNoRepeatUpdate());
      }
    }
    return SystemEventResult(true, changed);
  }

  /// Starts or ends sessions when the focused text edit changed.
  void pollFocus(ref WidgetSystemContext ctx) {
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    Widget cur = h !is null ? h.getFocusedWidget() : null;
    if (cur !is null && !acceptsTextInput(cur)) {
      cur = null;
    }
    if (cur is focused) {
      if (focused !is null && textInputWindow is null &&
          ctx.window !is null) {
        ctx.window.startTextInput();
        textInputWindow = ctx.window;
      }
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
    auto comp = w.components.textEdit;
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
    auto comp = w.components.textEdit;
    if (comp !is null && !w.getReleased()) {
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

  /// Sends the draft as `editedEvent` (unless read-only), then ends the
  /// session.
  void commit(Widget w, TextEditComponent comp, ref WidgetSystemContext ctx) {
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (h !is null && !comp.readOnly) {
      const id = comp.editedEvent.isNull
        ? fEvents.edited.id : comp.editedEvent;
      auto ev = ViewAppEventBuilder(id)
        .widget(w)
        .payload(comp.payloadFromDraft())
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
    const RectF content = w.getContentArea();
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
      watchWidget(focused);
      syncModel(focused, ctx);
    }
    foreach (ref vw; ctx.getPreLayoutWidgets()) {
      if (vw.widget !is null && vw.widget.components.textEdit !is null) {
        watchWidget(vw.widget);
        if (vw.widget !is focused) {
          syncModel(vw.widget, ctx);
        }
      }
    }
  }

  void unwatchWidget(Widget w) {
    if (!fWatched.removeFirst(w)) {
      return;
    }
    if (w.components.textEdit is null || host is null ||
        host.getModelStore() is null) {
      return;
    }
    const ModelSlotId slot =
      w.components.textEdit.tracker.getModel().getSlotId();
    if (slot.isNull || !host.getModelStore().isAlive(slot)) {
      return;
    }
    foreach (other; fWatched[]) {
      if (other.components.textEdit !is null &&
          other.components.textEdit.tracker.getModel().getSlotId() == slot) {
        return;
      }
    }
    host.getModelStore().unwatchSystem(slot, this);
  }

  /// Shows a new model version; during a session only a changed model
  /// text replaces the draft (cursor or selection changes are ignored).
  void syncModel(Widget w, ref WidgetSystemContext ctx) {
    auto comp = w.components.textEdit;
    if (comp is null || !comp.tracker.update()) {
      return;
    }
    if (comp.editing && comp.tracker.getModel().text == comp.syncedText) {
      return;
    }
    comp.resetDraftFromModel();
    refresh(w, comp, ctx);
  }

  TextEditComponent getFocusedComponent() {
    return focused !is null ? focused.components.textEdit : null;
  }

  /// Handles editing keys on the focused text edit. Returns true if the
  /// key was consumed.
  bool handleKeyDown(in AppEvent.KeyData k, ref WidgetSystemContext ctx) {
    auto comp = getFocusedComponent();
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
        // `KeyActivationSystem` then presses the default button.
        return defaultButtonFromRoot(ctx.root) is null;
      }
      endSession(focused, comp, ctx);
      return true;
    }
    const KeyAction action = keyActionFromKey(k, ctrl);
    if (action == KeyAction.none) {
      return false;
    }
    if (!comp.editing) {
      beginSession(focused, comp, ctx);
    }
    if (comp.readOnly && isDeleteAction(action)) {
      return true;
    }
    applyKeyAction(comp.draft, action, (k.mod & Keymod.shift) != 0);
    afterEdit(focused, comp, ctx);
    return true;
  }

  /// Inserts committed text input. Returns true if consumed.
  bool handleTextInput(string text, ref WidgetSystemContext ctx) {
    auto comp = getFocusedComponent();
    if (comp is null) {
      return false;
    }
    if (comp.readOnly) {
      return true;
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
    auto comp = getFocusedComponent();
    if (comp is null) {
      return false;
    }
    if (comp.readOnly) {
      return true;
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
    if (event.getMouse().button != primaryButton) {
      return null;
    }
    const p = PointF(event.getMouse().x, event.getMouse().y);
    auto hit = hitTestTopmost(ctx, p);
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
    auto comp = getFocusedComponent();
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
    auto comp = getFocusedComponent();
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
    auto comp = getFocusedComponent();
    if (comp is null) {
      return CaretSnapshot.init;
    }
    const sel = comp.draft.getSelection();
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
    auto comp = getFocusedComponent();
    if (comp is null || !comp.editing) {
      return;
    }
    const CaretSnapshot after = caretSnapshot();
    if (comp.tracker.getModel().cursor != after.cursor) {
      auto m = comp.tracker.edit();
      m.cursor = after.cursor;
      comp.tracker.commit(m);
    }
    if (!selectionChanged(before, after)) {
      return;
    }
    WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
    if (h is null) {
      return;
    }
    const id = comp.selectionEvent.isNull
      ? fEvents.selection.id : comp.selectionEvent;
    auto ev = ViewAppEventBuilder(id)
      .widget(focused)
      .payload(TextSelection(after.cursor, after.selStart, after.selEnd))
      .build();
    passViewEvent(h, focused, ev);
  }

  /// Syncs `focused` with `host.getFocusedWidget()` outside a pipeline pass.
  void syncFocusFromHost() {
    WidgetSystemContext ctx;
    ctx.host = host;
    pollFocus(ctx);
  }

  /// Restarts caret blink, schedules a layout refresh and publishes caret
  /// changes after a programmatic edit (cut/paste).
  void finishExternalEdit(
    Widget w,
    TextEditComponent comp,
    in CaretSnapshot before
  ) {
    comp.preedit = null;
    stopBlink();
    blinkTimerId = startTimer(comp.style.blinkMs, TimerMode.repeat);
    comp.caretOn = true;
    needsRefresh = true;
    w.update(WidgetUpdateScope.visuals);
    WidgetSystemContext ctx;
    ctx.host = host;
    publishCaretChange(before, ctx);
  }

  /// Widget with an active text input session; null when none.
  Widget focused;
  /// True when a programmatic edit needs `refresh` on the next `preLayout`.
  bool needsRefresh;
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
  ReusableArray!Widget fWatched;
}

/// True when `w` (allowed to be null) is a live, enabled text edit.
bool acceptsTextInput(Widget w) {
  return w !is null && !w.getReleased() && isEffectivelyEnabled(w) &&
    w.components.textEdit !is null;
}

/// Clipboard operation triggered by a shortcut or context menu item.
enum ClipboardAction {
  none,
  copy,
  cut,
  paste,
}

/// Maps a clipboard shortcut key (`Ctrl+C/V/X`, `Ctrl+Insert`,
/// `Shift+Insert`, `Shift+Delete`; no other modifiers) to its action.
ClipboardAction clipboardActionFromKey(
  in AppEvent.KeyData k
) nothrow @safe @nogc {
  const ubyte g = modGroupsFromKeyMod(k.mod);
  if (g == modCtrl) {
    if (k.key == Keycode.c ||
        k.key == Keycode.insert || k.scancode == Scancode.insert) {
      return ClipboardAction.copy;
    }
    if (k.key == Keycode.x) {
      return ClipboardAction.cut;
    }
    if (k.key == Keycode.v) {
      return ClipboardAction.paste;
    }
  } else if (g == modShift) {
    if (k.key == Keycode.insert || k.scancode == Scancode.insert) {
      return ClipboardAction.paste;
    }
    if (k.key == Keycode.delete_ || k.scancode == Scancode.delete_) {
      return ClipboardAction.cut;
    }
  }
  return ClipboardAction.none;
}

private:

/// Modifier group bitmask (side-independent, ignores lock bits).
enum ubyte modCtrl = 0x01;
enum ubyte modShift = 0x02;
enum ubyte modAlt = 0x04;
enum ubyte modGui = 0x08;

ubyte modGroupsFromKeyMod(ushort mods) nothrow @safe @nogc {
  ubyte g = 0;
  if (mods & Keymod.ctrl) {
    g |= modCtrl;
  }
  if (mods & Keymod.shift) {
    g |= modShift;
  }
  if (mods & Keymod.alt) {
    g |= modAlt;
  }
  if (mods & Keymod.gui) {
    g |= modGui;
  }
  return g;
}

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

/// True for F1..F24 (by keycode or scancode).
bool isFunctionKey(in AppEvent.KeyData k) {
  return (k.key >= Keycode.f1 && k.key <= Keycode.f12) ||
    (k.key >= Keycode.f13 && k.key <= Keycode.f24) ||
    (k.scancode >= Scancode.f1 && k.scancode <= Scancode.f12) ||
    (k.scancode >= Scancode.f13 && k.scancode <= Scancode.f24);
}

/**
 * True if a focused text edit swallows key `k` that it did not act on:
 * any key without Ctrl/Alt/Gui except F-keys, Tab (focus navigation), and
 * Enter/Esc outside an editing session (`editing` false).
 */
bool capturesKey(in AppEvent.KeyData k, bool editing) {
  if ((k.mod & (Keymod.ctrl | Keymod.alt | Keymod.gui)) != 0 ||
      isFunctionKey(k) || isKey(k, Keycode.tab, Scancode.tab)) {
    return false;
  }
  if (!editing && (isEnterKey(k) ||
      isKey(k, Keycode.escape, Scancode.escape))) {
    return false;
  }
  return true;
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

/// True when `action` removes text.
bool isDeleteAction(KeyAction action) nothrow @safe @nogc {
  return action >= KeyAction.backspace && action <= KeyAction.wordDelete;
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

/// Absolute content rect of `w` from its `VisibleWidget.absRect` in `ctx`,
/// else from `absContentRect`.
RectF absContentRectFromContext(Widget w, ref WidgetSystemContext ctx) {
  foreach (ref vw; ctx.visibleWidgets) {
    if (vw.widget is w) {
      const RectF ca = w.getContentArea();
      return RectF(
        vw.absRect.x + ca.x, vw.absRect.y + ca.y, ca.width, ca.height
      );
    }
  }
  return absContentRect(w);
}

version (unittest) {
  import yguilib.model : ModelTracker;
  import yguilib.style : TextEditStyle;
  import yguilib.uisystem : makeHeadlessUiSystem, UiSystem;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.input_comp : CursorCapture;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.widgets.text_edit_comp : TextEditModel, TextEditPayload,
    TextSelection;
  import yguilib.widgets.visible : VisibleWidget;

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

  /// Text edit + system + mock host wired for headless tests.
  final class EditFixture {
    TextEditModel model;
    Widget edit;
    TextEditComponent comp;
    TextEditSystem sys;
    MockWidgetSystemHost host;
    WidgetSystemContext ctx;
    /// Headless UI system the edit was built with.
    UiSystem ui;

    this(string text) {
      ui = makeHeadlessUiSystem();
      model = modelWithText(text);
      auto tracker = ModelTracker!TextEditModel(model);
      comp = new TextEditComponent(ModelTracker!TextEditModel.from(tracker));
      TextEditStyle st;
      comp.style = st;
      comp.tracker.update();
      comp.resetDraftFromModel();
      edit = WidgetBuilder.make(ui)
        .name("nameEdit")
        .rect(RectF(0, 0, 112, 28))
        .fixedSize(112, 28)
        .roundBg(st.bg)
        .bgRadius(st.cornerRadius)
        .roundBorder(st.border)
        .borderRadius(st.cornerRadius)
        .borderWidth(st.borderWidth)
        .padding(st.padding)
        .clipContents(true)
        .handleInput(true)
        .cursorCapture(CursorCapture.capture)
        .focus(false)
        .component(comp)
        .build();
      comp.measurer = (string s) => monoWidth(s);
      host = new MockWidgetSystemHost();
      sys = new TextEditSystem(host.registry);
      sys.onRegister(host);
      ctx.host = host;
      // Shown at (20, 30): the content origin is (27, 35).
      ctx.visibleWidgets = [
        VisibleWidget(edit, RectF(20, 30, 112, 28), false, RectF.init)
      ];
    }

    /// Runs the capture pass, then the bubble pass unless captured.
    SystemEventResult send(AppEvent ev) {
      const SystemEventResult cap = sys.handleCaptureEvent(ev, ctx);
      if (cap.consumed) {
        return cap;
      }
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
        assert(ev.getKind() == AppEvent.Kind.view);
        if (ev.getView().id == host.registry.find(name)) {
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
      assert(evs[0].getView().widget is edit);
      return evs[0].getView().payload.get!TextEditPayload();
    }

    /// `[cursor, selStart, selEnd]` of the only `textSelection` event; clears
    /// the sent events.
    size_t[3] onlySelection() {
      auto evs = eventsNamed("yguilib.textedit.selection");
      assert(evs.length == 1);
      assert(evs[0].getView().widget is edit);
      const s = evs[0].getView().payload.get!TextSelection();
      host.sentEvents = null;
      return [s.cursor, s.selStart, s.selEnd];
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
      sys.preLayout(ctx);
    }
  }
}

// Focus starts a session; text input and Return send one textEdited event;
// a rejected commit shows the model text again; an accepted one shows it.
unittest {
  auto f = new EditFixture("hello");
  assert((f.sys.getPhases() & SystemPhase.capture) != 0);
  assert((f.sys.getPhases() & SystemPhase.event) != 0);
  assert((f.sys.getPhases() & SystemPhase.update) == 0);
  assert((f.sys.getPhases() & SystemPhase.preLayout) != 0);

  // Nothing focused: text and keys pass through.
  assert(!f.send(textInputEv("x")).consumed);
  assert(!f.key(Keycode.left, Scancode.left, 0).consumed);
  assert(f.comp.getDisplayText() == "hello");

  f.focus();
  assert(f.sys.getFocusedEdit() is f.edit);
  assert(f.comp.isEditing() && f.comp.hasFocus && f.comp.caretOn);
  assert(f.host.isTimerActive(f.sys.getBlinkTimer()));
  assert(f.host.timerMeta[f.sys.getBlinkTimer()].intervalMs == 530);
  assert(f.host.timerMeta[f.sys.getBlinkTimer()].mode == TimerMode.repeat);

  assert(f.send(textInputEv(" world")).consumed);
  assert(f.comp.getDisplayText() == "hello world");
  assert(f.comp.draft.cursor == 11);
  assert(f.countNamed("yguilib.textedit.edited") == 0);
  assert(f.model.text == "hello");

  // Blink toggles the caret.
  f.sys.onTimer(f.ctx, f.sys.getBlinkTimer(), 0.53f);
  assert(!f.comp.caretOn);
  f.sys.onTimer(f.ctx, f.sys.getBlinkTimer(), 0.53f);
  assert(f.comp.caretOn);

  // Return commits, ends the session, keeps focus; rejected -> model text.
  const TimerId blinkId = f.sys.getBlinkTimer();
  assert(f.key(Keycode.return_, Scancode.return_, 0).consumed);
  auto p = f.onlyPayload("yguilib.textedit.edited");
  assert(p.text == "hello world");
  assert(p.cursor == 11 && p.selStart == 11 && p.selEnd == 11);
  assert(!f.comp.isEditing() && !f.comp.caretOn);
  assert(f.comp.getDisplayText() == "hello");
  assert(!f.host.isTimerActive(blinkId));
  assert(f.sys.getFocusedEdit() is f.edit);

  // Return and Escape outside a session pass through.
  assert(!f.key(Keycode.return_, Scancode.return_, 0).consumed);
  assert(!f.key(Keycode.kpEnter, Scancode.kpEnter, 0).consumed);
  assert(!f.key(Keycode.escape, Scancode.escape, 0).consumed);
  assert(f.countNamed("yguilib.textedit.edited") == 1);

  // Focused (no session): printable keys are captured (their text comes
  // as textInput) without editing; F-keys and Ctrl/Alt shortcuts pass.
  assert(f.key(Keycode.q, Scancode.q, 0).consumed);
  assert(f.key(Keycode.m, Scancode.m, Keymod.lshift).consumed);
  assert(!f.comp.isEditing());
  assert(!f.key(Keycode.f5, Scancode.f5, 0).consumed);
  assert(!f.key(Keycode.f13, Scancode.f13, 0).consumed);
  assert(!f.key(Keycode.q, Scancode.q, Keymod.lctrl).consumed);
  assert(!f.key(Keycode.q, Scancode.q, Keymod.lalt).consumed);
  assert(f.countNamed("yguilib.textedit.edited") == 1);

  // Typing restarts a session from the model; keypad Enter commits.
  f.host.sentEvents = null;
  assert(f.send(textInputEv("!")).consumed);
  assert(f.comp.isEditing() && f.comp.getDisplayText() == "hello!");
  assert(f.key(Keycode.kpEnter, Scancode.kpEnter, 0).consumed);
  p = f.onlyPayload("yguilib.textedit.edited");
  assert(p.text == "hello!");

  // The controller accepts: preLayout/onModelsChanged shows the new model text.
  f.editModel((TextEditModel m) {
    m.text = p.text;
    m.cursor = p.cursor;
    m.selStart = p.selStart;
    m.selEnd = p.selEnd;
  });
  f.sys.preLayout(f.ctx);
  assert(f.comp.getDisplayText() == "hello!" && !f.comp.isEditing());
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
  assert(f.comp.getDisplayText() == "foo barX");
  assert(f.key(Keycode.escape, Scancode.escape, 0).consumed);
  assert(f.countNamed("yguilib.textedit.edited") == 0);
  assert(!f.comp.isEditing() && f.comp.getDisplayText() == "foo bar");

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
  assert(f.comp.getDisplayText() == "baz bar");

  // Deletion keys and Ctrl+A.
  f.key(Keycode.end, Scancode.end, 0);
  assert(f.key(Keycode.backspace, Scancode.backspace, ctrl).consumed);
  assert(f.comp.getDisplayText() == "baz ");
  f.key(Keycode.backspace, Scancode.backspace, 0);
  assert(f.comp.getDisplayText() == "baz");
  f.key(Keycode.home, Scancode.home, 0);
  assert(f.key(Keycode.delete_, Scancode.delete_, 0).consumed);
  assert(f.comp.getDisplayText() == "az");
  f.send(textInputEv("b. c"));
  f.key(Keycode.home, Scancode.home, 0);
  f.key(Keycode.delete_, Scancode.delete_, ctrl);
  assert(f.comp.getDisplayText() == ". caz");
  assert(f.key(Keycode.a, Scancode.a, ctrl).consumed);
  assert(f.comp.draft.anchor == 0 && f.comp.draft.cursor == 5);
  // A plain printable key is captured but edits nothing (its text comes
  // as textInput).
  assert(f.key(Keycode.a, Scancode.a, 0).consumed);
  assert(f.comp.draft.anchor == 0 && f.comp.draft.cursor == 5);
  assert(f.comp.getDisplayText() == ". caz");

  // Return reports the selection.
  f.key(Keycode.left, Scancode.left, 0);
  f.key(Keycode.right, Scancode.right, shift);
  f.key(Keycode.return_, Scancode.return_, 0);
  auto p = f.onlyPayload("yguilib.textedit.edited");
  assert(p.text == ". caz");
  assert(p.selStart == 0 && p.selEnd == 1 && p.cursor == 1);

  // A model selection seeds the next session (cursor at selStart).
  f.editModel((TextEditModel m) {
    m.text = "abcdef";
    m.selStart = 1;
    m.selEnd = 4;
    m.cursor = 1;
  });
  f.sys.preLayout(f.ctx);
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
  assert(!f.key(Keycode.s, Scancode.s, Keymod.lctrl).consumed);
  assert(!f.key(Keycode.left, Scancode.left, Keymod.lalt).consumed);
  assert(!f.key(Keycode.a, Scancode.a, Keymod.lgui).consumed);
  assert(!f.key(Keycode.return_, Scancode.return_, Keymod.lctrl).consumed);
  assert(!f.key(Keycode.escape, Scancode.escape, Keymod.lctrl).consumed);
  assert(f.comp.isEditing() && f.countNamed("yguilib.textedit.edited") == 0);
  f.sys.onUnregister();
}

// Focus loss commits; disabling counts as focus loss; outside model
// changes replace the draft; release stops the blink timer; preedit.
unittest {
  auto f = new EditFixture("abc");
  f.focus();
  f.send(textInputEv("d"));
  const TimerId blinkId = f.sys.getBlinkTimer();
  f.host.clearFocus();
  assert(!f.send(AppEvent(AppEvent.Kind.update)).consumed);
  auto p = f.onlyPayload("yguilib.textedit.edited");
  assert(p.text == "abcd");
  assert(!f.comp.isEditing() && !f.comp.hasFocus);
  assert(f.comp.getDisplayText() == "abc");
  assert(!f.host.isTimerActive(blinkId));
  assert(f.sys.getFocusedEdit() is null);

  // Focus loss without a session sends nothing.
  f.host.sentEvents = null;
  f.focus();
  f.key(Keycode.return_, Scancode.return_, 0);
  f.host.sentEvents = null;
  f.host.clearFocus();
  f.sys.preLayout(f.ctx);
  assert(f.countNamed("yguilib.textedit.edited") == 0);

  // Disabled while focused: commits and ignores further text.
  f.focus();
  f.send(textInputEv("e"));
  f.edit.inputEnabled = false;
  assert(!f.send(textInputEv("f")).consumed);
  assert(f.onlyPayload("yguilib.textedit.edited").text == "abce");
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
  f.sys.preLayout(f.ctx);
  assert(f.comp.isEditing() && f.comp.getDisplayText() == "new");
  assert(f.comp.draft.cursor == 1);

  // Preedit is stored, then cleared by committed text.
  auto editing = AppEvent.textEvent(
    AppEvent.Kind.textEditing, AppEvent.TextData(1, "ka", 2, 0)
  );
  assert(f.send(editing).consumed);
  assert(f.comp.preedit == "ka" && f.comp.getDisplayText() == "new");
  f.send(textInputEv("K"));
  assert(f.comp.preedit.length == 0 && f.comp.getDisplayText() == "nKew");

  // Releasing the edited widget ends the session without an event.
  const TimerId id = f.sys.getBlinkTimer();
  assert(f.host.isTimerActive(id));
  f.sys.onWidgetReleased(f.edit);
  assert(!f.host.isTimerActive(id) && f.sys.getFocusedEdit() is null);
  assert(!f.comp.isEditing());
  assert(f.countNamed("yguilib.textedit.edited") == 0);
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
  assert(f.comp.getDisplayText() == "abcde");
  const size_t[3] sel = f.onlySelection();
  assert(sel == [4, 4, 5]);
  f.editModel((TextEditModel m) {
    m.cursor = sel[0];
    m.selStart = sel[1];
    m.selEnd = sel[2];
  });
  f.sys.preLayout(f.ctx);
  assert(f.comp.isEditing() && f.comp.getDisplayText() == "abcde");
  assert(f.comp.draft.anchor == 5 && f.comp.draft.cursor == 4);
  assert(f.model.text == "abc");

  // Return still commits the intact draft.
  f.key(Keycode.return_, Scancode.return_, 0);
  assert(f.onlyPayload("yguilib.textedit.edited").text == "abcde");
  assert(f.comp.getDisplayText() == "abc");

  // Outside a session a selection-only change is shown.
  f.editModel((TextEditModel m) {
    m.cursor = 1;
    m.selStart = 1;
    m.selEnd = 1;
  });
  f.sys.preLayout(f.ctx);
  assert(f.comp.draft.cursor == 1);

  // A model text change during a session replaces the draft.
  f.send(textInputEv("x"));
  assert(f.comp.getDisplayText() == "axbc");
  f.editModel((TextEditModel m) {
    m.text = "zz";
    m.cursor = 2;
    m.selStart = 2;
    m.selEnd = 2;
  });
  f.sys.preLayout(f.ctx);
  assert(f.comp.isEditing() && f.comp.getDisplayText() == "zz");
  f.sys.onUnregister();
}

// Horizontal scrolling keeps the caret inside the content width.
unittest {
  // 112 wide, padding 6 + 6, border 1 + 1: content is 98 wide.
  auto f = new EditFixture("");
  const float viewW = f.edit.getContentArea().width;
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
  assert(f.comp.getDisplayText().length == 0 && f.comp.scrollX == 0.0f);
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
  assert(f.sys.getFocusedEdit() is null && !f.comp.isEditing());
  assert(f.host.sentEvents.length == 0);

  // Without FocusSystem the system focuses through the host.
  assert(f.press(xAt(3) + 2, 40, 1).consumed);
  assert(f.host.getFocusedWidget() is f.edit && f.comp.isEditing());
  assert(f.comp.draft.cursor == 3 && !f.comp.draft.hasSelection());
  // A caret move without a selection: model cursor only, no event.
  assert(f.countNamed("yguilib.textedit.selection") == 0);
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
  assert(
    f.countNamed("yguilib.textedit.selection") == 0 && f.model.cursor == 2
  );
  f.send(textInputEv("Y"));
  assert(
    f.countNamed("yguilib.textedit.selection") == 0 && f.model.cursor == 3
  );
  assert(f.comp.getDisplayText() == "XoYo bar baz");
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
  assert(f.countNamed("yguilib.textedit.selection") == 0);
  assert(f.countNamed("yguilib.textedit.edited") == 1);
  f.host.sentEvents = null;

  f.sys.onUnregister();
}

// Programmatic selection queries, cutSelection, pasteText, and preLayout sync.
unittest {
  auto f = new EditFixture("hello world");
  assert(!f.sys.hasSelectionOf(null));
  assert(f.sys.selectedTextOf(null) is null);
  assert(f.sys.cutSelection(null) is null);
  f.sys.pasteText(null, "x");

  // Focus and select "world" (bytes 6..11).
  f.focus();
  f.comp.draft.resetWithText("hello world", 11, 6);
  assert(f.sys.hasSelectionOf(f.edit));
  assert(f.sys.selectedTextOf(f.edit) == "world");

  // Cut removes selection, emits selectionEvent, updates cursor, schedules
  // preLayout refresh.
  f.host.sentEvents = null;
  assert(f.sys.cutSelection(f.edit) == "world");
  assert(f.comp.getDisplayText() == "hello ");
  assert(!f.sys.hasSelectionOf(f.edit));
  assert(f.sys.selectedTextOf(f.edit) is null);
  assert(f.model.cursor == 6);
  assert(f.onlySelection() == [6, 6, 6]);
  assert(f.sys.cutSelection(f.edit) is null);

  // Empty paste is a no-op; non-empty paste normalizes newlines and scrolls
  // on preLayout.
  f.host.sentEvents = null;
  f.sys.pasteText(f.edit, "");
  assert(f.comp.getDisplayText() == "hello ");
  f.sys.pasteText(f.edit, "D\r\nlang");
  assert(f.comp.getDisplayText() == "hello D lang");
  assert(f.model.cursor == 12);
  assert(f.host.sentEvents.length == 0);

  // preLayout runs refresh (scrollX adjusts for wider text in 100px view).
  f.sys.preLayout(f.ctx);
  assert(f.comp.scrollX > 0.0f);

  // Paste over a selection replaces it and emits selectionEvent.
  f.comp.draft.selectAll();
  f.host.sentEvents = null;
  f.sys.pasteText(f.edit, "ok");
  assert(f.comp.getDisplayText() == "ok");
  assert(f.onlySelection() == [2, 2, 2]);
  assert(f.model.cursor == 2);

  // Disabled edit ignores cut and paste.
  f.comp.draft.selectAll();
  f.edit.inputEnabled = false;
  assert(!f.sys.hasSelectionOf(f.edit));
  assert(f.sys.selectedTextOf(f.edit) is null);
  assert(f.sys.cutSelection(f.edit) is null);
  f.sys.pasteText(f.edit, "nope");
  assert(f.comp.getDisplayText() == "ok");
  f.sys.onUnregister();
}

// Clipboard shortcuts: Ctrl+C/V/X, Ctrl+Insert, Shift+Insert, Shift+Delete;
// edge cases (no selection, empty clipboard, repeat, extra modifiers, focus
// outside the modal scope); applyClipboardAction.
unittest {
  import yguilib.widgets.input_comp : Focus;

  auto f = new EditFixture("hello world");
  SystemEventResult clipKey(Keycode kc, Scancode sc, ushort mod, bool rep) {
    return f.send(AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, kc, sc, mod, rep)
    ));
  }

  // Nothing focused: not consumed.
  assert(!clipKey(Keycode.c, Scancode.c, Keymod.lctrl, false).consumed);

  // Ctrl+C copies the selection "world" (6..11).
  f.focus();
  f.comp.draft.resetWithText("hello world", 11, 6);
  const copy = clipKey(Keycode.c, Scancode.c, Keymod.lctrl, false);
  assert(copy.consumed && !copy.requestPipelinePass);
  assert(f.host.getClipboardText() == "world");
  assert(f.comp.getDisplayText() == "hello world");

  // Extra modifier (Ctrl+Shift+C) does not match (and is not captured).
  assert(!clipKey(
    Keycode.c, Scancode.c, Keymod.lctrl | Keymod.lshift, false
  ).consumed);

  // Ctrl+X cuts and requests an update.
  f.comp.draft.resetWithText("hello world", 5, 0);
  f.host.sentEvents = null;
  const cut = clipKey(Keycode.x, Scancode.x, Keymod.rctrl, false);
  assert(cut.consumed && cut.requestPipelinePass);
  assert(f.host.getClipboardText() == "hello");
  assert(f.comp.getDisplayText() == " world");

  // Ctrl+V (lock bits ignored) pastes at the caret.
  const paste = clipKey(
    Keycode.v, Scancode.v, Keymod.lctrl | Keymod.caps, false
  );
  assert(paste.consumed && paste.requestPipelinePass);
  assert(f.comp.getDisplayText() == "hello world");

  // A repeat is consumed as a no-op.
  const rep = clipKey(Keycode.v, Scancode.v, Keymod.lctrl, true);
  assert(rep.consumed && !rep.requestPipelinePass);
  assert(f.comp.getDisplayText() == "hello world");

  // Ctrl+Insert copies; Shift+Delete cuts.
  f.comp.draft.resetWithText("hello world", 11, 6);
  assert(clipKey(
    Keycode.insert, Scancode.insert, Keymod.lctrl, false
  ).consumed);
  assert(f.host.getClipboardText() == "world");
  f.comp.draft.resetWithText("hello world", 5, 0);
  assert(clipKey(
    Keycode.delete_, Scancode.delete_, Keymod.lshift, false
  ).consumed);
  assert(f.host.getClipboardText() == "hello");
  assert(f.comp.getDisplayText() == " world");

  // Shift+Delete without a selection is consumed but never deletes forward.
  const cutEmpty = clipKey(
    Keycode.delete_, Scancode.delete_, Keymod.rshift, false
  );
  assert(cutEmpty.consumed && !cutEmpty.requestPipelinePass);
  assert(f.comp.getDisplayText() == " world");

  // Shift+Insert pastes.
  assert(clipKey(
    Keycode.insert, Scancode.insert, Keymod.lshift, false
  ).consumed);
  assert(f.comp.getDisplayText() == "hello world");

  // An empty clipboard paste is consumed as a no-op.
  f.host.setClipboardText("");
  const pasteEmpty = clipKey(Keycode.v, Scancode.v, Keymod.lctrl, false);
  assert(pasteEmpty.consumed && !pasteEmpty.requestPipelinePass);
  assert(f.comp.getDisplayText() == "hello world");

  // An edit outside the active modal root ignores clipboard shortcuts.
  auto root = WidgetBuilder.make(f.ui)
    .name("root")
    .rect(RectF(0, 0, 640, 480))
    .build();
  auto modal = WidgetBuilder.make(f.ui)
    .name("modal")
    .rect(RectF(0, 0, 640, 480))
    .build();
  root.addChild(f.edit);
  root.addChild(modal);
  modal.components.focus = new Focus();
  modal.components.focus.modalRoot = true;
  f.ctx.root = root;
  f.comp.draft.resetWithText("hello world", 5, 0);
  assert(!clipKey(Keycode.c, Scancode.c, Keymod.lctrl, false).consumed);
  assert(f.host.getClipboardText() is null);
  modal.components.focus.modalRoot = false;
  assert(clipKey(Keycode.c, Scancode.c, Keymod.lctrl, false).consumed);
  assert(f.host.getClipboardText() == "hello");
  f.ctx.root = null;

  // applyClipboardAction: copy, cut, paste, none; null and disabled targets.
  f.comp.draft.resetWithText("hello world", 11, 6);
  assert(!f.sys.applyClipboardAction(f.edit, ClipboardAction.copy));
  assert(f.host.getClipboardText() == "world");
  assert(f.sys.applyClipboardAction(f.edit, ClipboardAction.cut));
  assert(f.comp.getDisplayText() == "hello ");
  assert(f.sys.applyClipboardAction(f.edit, ClipboardAction.paste));
  assert(f.comp.getDisplayText() == "hello world");
  assert(!f.sys.applyClipboardAction(f.edit, ClipboardAction.none));
  assert(!f.sys.applyClipboardAction(null, ClipboardAction.paste));
  f.edit.inputEnabled = false;
  assert(!f.sys.applyClipboardAction(f.edit, ClipboardAction.paste));
  f.sys.onUnregister();
}

// Disabling an ancestor ends the session like disabling the edit itself.
unittest {
  auto f = new EditFixture("abc");
  auto parent = WidgetBuilder.make(f.ui)
    .name("panel")
    .rect(RectF(0, 0, 200, 100))
    .build();
  parent.addChild(f.edit);
  f.focus();
  f.send(textInputEv("d"));
  parent.inputEnabled = false;
  assert(!f.send(textInputEv("e")).consumed);
  assert(f.onlyPayload("yguilib.textedit.edited").text == "abcd");
  assert(!f.comp.isEditing());
  assert(!f.press(30, 40, 1).consumed);
  f.sys.onUnregister();
}

// A read-only edit can be selected and copied, but nothing changes its text
// and no edited event is sent.
unittest {
  auto f = new EditFixture("abc");
  f.comp.readOnly = true;
  f.focus();
  f.key(Keycode.a, Scancode.a, Keymod.lctrl);
  f.key(Keycode.c, Scancode.c, Keymod.lctrl);
  assert(f.host.getClipboardText() == "abc");

  assert(f.send(textInputEv("z")).consumed);
  f.send(AppEvent.textEvent(
    AppEvent.Kind.textEditing, AppEvent.TextData(1, "ka", 2, 0)
  ));
  f.key(Keycode.backspace, Scancode.backspace, 0);
  f.key(Keycode.delete_, Scancode.delete_, 0);
  f.key(Keycode.x, Scancode.x, Keymod.lctrl);
  f.host.setClipboardText("new");
  f.key(Keycode.v, Scancode.v, Keymod.lctrl);
  assert(f.sys.cutSelection(f.edit) is null);
  f.sys.pasteText(f.edit, "new");
  assert(f.comp.getDisplayText() == "abc" && f.comp.preedit.length == 0);
  assert(f.host.getClipboardText() == "new");

  f.key(Keycode.return_, Scancode.return_, 0);
  f.host.clearFocus();
  f.send(AppEvent(AppEvent.Kind.update));
  assert(f.countNamed("yguilib.textedit.edited") == 0);
}

// ModelStore-driven onModelsChanged syncs watched text edits without
// SystemPhase.update, and onWidgetReleased unwatches the slot.
unittest {
  import yguilib.model_store : ModelStore;

  auto f = new EditFixture("init");
  auto store = new ModelStore();
  f.host.modelStore = store;
  store.registerForWidget(f.edit, f.model);
  f.sys.watchWidget(f.edit);
  assert((f.sys.getPhases() & SystemPhase.update) == 0);

  f.editModel((TextEditModel m) {
    m.text = "updated";
    m.cursor = 7;
    m.selStart = 7;
    m.selEnd = 7;
  });
  assert(!f.sys.onModelsChanged(f.ctx));
  assert(f.comp.getDisplayText() == "updated");

  f.sys.onWidgetReleased(f.edit);
  f.editModel((TextEditModel m) {
    m.text = "ignored";
    m.cursor = 7;
    m.selStart = 7;
    m.selEnd = 7;
  });
  assert(!f.sys.onModelsChanged(f.ctx));
  assert(f.comp.getDisplayText() == "updated");
  f.sys.onUnregister();
}
