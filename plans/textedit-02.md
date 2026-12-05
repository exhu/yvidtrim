# Phase 2: TextEdit model, component, builder, system, keyboard and text

Overview: `plans/textedit.md`. Read `AGENTS.md`, `codestyle.md`,
`ARCHITECTURE.md` and the `gui-widget` skill
(`.agents/skills/gui-widget/SKILL.md`) first and follow them. Phase 1 created
`yguilib/source/yguilib/controls/internal/text_edit_state.d`
(`TextEditState`, `TextSelection`, `CaretOffsets`); build on it. Use the skill
scripts (search-code, inspect-tree, build-and-test), not raw shell grep or
find.

## Goal
Create `yguilib/source/yguilib/controls/text_edit.d`, a Tier 3 ECS control
(component plus system). Use `controls/button.d` as the template: look at
`ButtonSystem`, `focusedButton`, `handleKeyDown`, `isActivationKey`, and
`emitButtonAction` in `controls/internal/button_support.d`.

## Existing infrastructure (verified)
- `yguilib/model.d`:
  - `VersionedModel`
  - `ModelTracker!T`: `this(T)`, `static from(ref)`, `model()`, `edit()`,
    `commit(ref T)`, and `update()`, which is true once per new version
- `events/package.d`:
  - `AppEvent.Kind.textInput` and `textEditing`, read via `ev.textData`
    (`text`, `editStart`, `editLength`)
  - `keyData` (`key`, `mod`, `repeat`), `mouse`
  - `ViewData{eventName, widget, viewWidget, ulong[4] value, Object data}`.
    There is no string field, so send a payload object.
- `events/builder.d`: `ViewAppEventBuilder(name).widget(w).value(..)
  .data(obj).build()`.
- `widget/widget_view.d`: `passViewEvent(host, w, ev)`
  (`package(yguilib)`). It applies `ViewComponent` renames and sends the
  event.
- Keycodes and modifiers live in `clibs/sdl3.d` (`Keycode.left`, `right`,
  `home`, `end`, `backspace`, `delete_`, `return_`, `kpEnter`, `escape`,
  `a`; `Keymod.ctrl`, `shift`, `alt`, `gui`), with aliases in
  `events/keyboard.d`.
- `widget/system.d`:
  - `WidgetSystem` (phases, priority, `handleEvent(in AppEvent, ref
    WidgetSystemContext)`, `update`, `preLayout`, `onTimer(ctx, id, dt)`,
    `onWidgetReleased`)
  - protected `startTimer` and `stopTimer`
  - `WidgetSystemContext{host, window (nullable), root, renderer (nullable),
    visibleWidgets}`
  - The host is a `FocusControl` (`focusedWidget()`, `focusWidget`).
- `Focus` component (`widget/input_components.d`): a widget is focusable
  with it. `FocusSystem` (priority -100) consumes Tab and F6 and focuses on
  click. There is no focus callback, so poll `host.focusedWidget()`.
- `window.d`: `startTextInput()`, `stopTextInput()`,
  `updateTextInputArea(x, y, w, h, cursor)`, `clearTextInputArea()`.
  Nothing calls them yet.
- `TextLabel` (`widget/drawing_components.d:44`): `caption`, `fontSize`,
  `font`, `overflowEllipsis` (set it false), `alignment`.
- `CustomDraw` (`drawFunc(Renderer r, in Widget w)`): runs after the label
  inside canvas save, translate to the content origin, and restore. Direct
  `Renderer` calls are absolute.
  - Drawing: `r.drawFillRect`, `pushClipRect`/`popClipRect`.
  - Measuring: `r.measureTextWithFontName(text, pt, name)` or
    `measureTextWithFont`.
- The label draws at `absContentRect.x + xOffset` (`widget_painter.d:232`).
  For horizontal scrolling, either give the text its own drawing in
  `CustomDraw` (an empty label caption, then draw the text yourself with a
  scroll offset and a clip), or offset the label. Choose the simplest
  correct option.
- Built-in systems are registered in `UiSystemImpl`'s constructor
  (`internal/uisystem_impl.d` ~42-67, `new ButtonSystem()`). Register
  `TextEditSystem` the same way.

## Deliverables
1. **`final class TextEditModel : VersionedModel`**: `string text`, `size_t
   cursor`, `size_t selStart`, `size_t selEnd` (byte indices).
2. **`final class TextEditPayload`**: `text`, `cursor`, `selStart`,
   `selEnd`. Sent as `ViewData.data` of the edited event.
3. **`TextEditComponent : WidgetComponent`**. It holds:
   - the model tracker
   - `editedEvent` (default `"textEdited"`) and `selectionEvent` (default
     `"textSelection"`); phase 3 sends the latter
   - style colours: text, selection background, caret, preedit underline
   - session state:
     - `bool editing`
     - `TextEditState draft`
     - `string preedit`
     - `float scrollX`
     - `bool caretOn`
     - `CaretOffsets offsets`
     - an injectable measurer delegate, so that headless tests can use a
       fake monospace one; the default measures via the renderer
4. **`TextEditStyle`** and a fluent **`TextEditBuilder`**:
   - methods: `name`, `style`, `tracker(ref ModelTracker!TextEditModel)`,
     `editedEvent`, `selectionEvent`
   - `build(UiSystem ui, Widget parent, RectF rect)`: one named widget with
     background, border, padding, `Focus`, `handleInput`, the component, and
     `CustomDraw`
5. **`TextEditSystem : WidgetSystem`** (phases event, update and preLayout;
   priority 0 is fine):
   - **Focus polling** (`handleEvent` and `preLayout`). When the focused
     widget with the component changes:
     - gain:
       - start a session from the model: the draft text, with cursor and
         anchor from the model selection
       - `ctx.window.startTextInput()` and `updateTextInputArea` with the
         caret rect (skip when `window` is null)
       - start the caret-blink timer (repeating, about 530 ms) and show the
         caret
     - loss: commit, then `stopTextInput` and `clearTextInputArea`, stop the
       timer, and redraw
   - **Keys** (only when a session is active; handle repeats):
     - Left, Right, Home, End (Shift extends, Ctrl moves by word)
     - Backspace and Delete (Ctrl deletes a word); Ctrl+A selects all
     - Return or keypad Enter commits and ends the session but keeps focus;
       further typing restarts a session
     - Escape cancels: reset the draft from the model and end the session
     - Consume what you handle. Never consume Tab or F6. Leave other
       Ctrl/Alt/Gui combinations unconsumed.
   - **Text:** `textInput` calls `draft.insertText` and clears the preedit.
     `textEditing` stores the preedit, drawn at the caret and underlined.
     Consume both while a session is active.
   - **Commit:** build `TextEditPayload` from the draft and send
     `editedEvent` via `ViewAppEventBuilder(...).widget(w).data(p)` and
     `passViewEvent`. Commit only when the draft text differs from the model
     text, or always; document the choice. Recommended: always, so the
     controller can normalise. After a commit, display the model text again.
   - **Model sync** (`update` phase, `tracker.update()`):
     - not editing: show the model text and selection
     - editing: an outside model change replaces the draft
   - Keep the caret visible by adjusting `scrollX`. Rebuild `offsets` only
     when the text changes.
   - Redraw with `w.update(WidgetUpdateScope.visuals)` for caret and
     selection, or `content` when the label caption changes.
   - Never render per event in hot paths beyond marking dirty.
   - `onWidgetReleased`: end the session and stop the timer if the widget
     was being edited.
6. **`UiSystem.textInputActive()`** (`uisystem.d`): true when the focused
   widget has a `TextEditComponent` and `inputEnabled`. Implement it in
   `UiSystemImpl` and in whatever `makeHeadlessUiSystem()` returns. Mind
   yguilib module import cycles; a scoped import is fine.
7. Add `controls/text_edit.d` to `yguilib/meson.build` `yguilib_src`.

## Tests
- Headless, with `makeHeadlessUiSystem()` and the fake measurer:
  - builder naming and components
  - focus, then text input, then Return produces one `textEdited` event with
    the payload text
  - Escape cancel; Ctrl+Left and Shift+Right editing
  - a rejected commit (model unchanged) shows the model text again
  - `textInputActive()` true and false
  - Tab is not consumed
- Look at how other tests capture sent events: `controls/testing.d` mock
  hosts and the `button.d` tests.
- If a GL test is feasible (pattern in `widget/drawing_components.d:215`),
  add one rendering a focused edit. Put `while (r.inTarget())
  r.endTarget();` in a `scope(exit)` declared after the `destroy()` ones.
  Always use timeouts.

## Verify
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`
- `rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit`

Both must pass. Report the files changed, design choices, and results.
