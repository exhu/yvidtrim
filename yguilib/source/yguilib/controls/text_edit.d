/**
 * text_edit.d - Fluent builder for single-line text edit controls.
 *
 * `TextEditModel`, `TextEditPayload`, `TextEditStyle`, and
 * `TextEditComponent` live in `yguilib.widget.text_edit_comp`; the built-in
 * `TextEditSystem` (`yguilib.widget.internal.text_edit_system`) drives
 * editing and `WidgetPainterSystem` renders the component directly.
 */
module yguilib.controls.text_edit;

import yguilib.events.event_id : EventId, nullEventId;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : RectF;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget;
import yguilib.widget.builder : WidgetBuilder;
import yguilib.widget.input_components : CursorCapture;
import yguilib.widget.text_edit_comp : TextEditComponent, TextEditModel,
  TextEditStyle;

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

  /// Sets the view event sent on commit (null = `TextEditEvents.edited`).
  ref TextEditBuilder editedEvent(EventId id) return {
    fEditedEvent = id;
    return this;
  }

  /// Temporary string form of `editedEvent` (removed with the string
  /// names): the name must be registered when built.
  ref TextEditBuilder editedEvent(string eventName) return {
    fEditedEventName = eventName;
    return this;
  }

  /// Sets the view event sent on selection changes (null =
  /// `TextEditEvents.selection`).
  ref TextEditBuilder selectionEvent(EventId id) return {
    fSelectionEvent = id;
    return this;
  }

  /// Temporary string form of `selectionEvent` (see `editedEvent`).
  ref TextEditBuilder selectionEvent(string eventName) return {
    fSelectionEventName = eventName;
    return this;
  }

  /// Builds the text edit widget; `parent` may be null.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    assert(fComp !is null, "tracker() is required");
    TextEditComponent comp = fComp;
    comp.style = fStyle;
    comp.editedEvent = ui.events().resolveId(
      fEditedEvent, fEditedEventName, nullEventId
    );
    comp.selectionEvent = ui.events().resolveId(
      fSelectionEvent, fSelectionEventName, nullEventId
    );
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
      .textEditComponent(comp)
      .build();
  }

private:
  TextEditComponent fComp;
  TextEditStyle fStyle;
  string fName = "textEdit";
  EventId fEditedEvent;
  EventId fSelectionEvent;
  string fEditedEventName;
  string fSelectionEventName;
}

version (unittest) {
  TextEditModel modelWithText(string text) {
    auto m = new TextEditModel();
    m.text = text;
    m.cursor = text.length;
    m.selStart = text.length;
    m.selEnd = text.length;
    return m;
  }
}

// Builder naming, built-in component wiring (no CustomDraw), and defaults.
unittest {
  import yguilib.controls.testing : verifyAllNamed;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widget.internal.text_edit_system : acceptsTextInput;
  import yguilib.widget.layout_components : SizingMode;

  auto ui = makeHeadlessUiSystem();
  ui.events().register("test.nameSelected");
  auto m = modelWithText("hello");
  auto tracker = ModelTracker!TextEditModel(m);
  TextEditStyle st;
  st.fontSize = 18.0f;
  TextEditBuilder b;
  auto w = b.name("nameEdit")
    .style(st)
    .tracker(tracker)
    .editedEvent(ui.events().register("test.nameEdited"))
    .selectionEvent("test.nameSelected")
    .build(ui, null, RectF(5, 6, 120, 28));
  verifyAllNamed(w);
  assert(w.name == "nameEdit");
  assert(w.rect == RectF(5, 6, 120, 28));
  assert(w.components.size.width.mode == SizingMode.fixed);
  assert(w.components.size.padding == st.padding);
  assert(w.components.background !is null && w.components.border !is null);
  assert(w.components.focus !is null && !w.components.focus.focused);
  assert(w.components.customDraw is null);
  assert(w.components.textLabel is null);
  assert(w.handleInput && w.clipContents);
  auto comp = w.components.textEdit;
  assert(comp !is null);
  assert(comp.editedEvent == ui.events().find("test.nameEdited"));
  assert(comp.selectionEvent == ui.events().find("test.nameSelected"));
  assert(comp.style.fontSize == 18.0f);
  assert(comp.displayText() == "hello" && !comp.isEditing());
  assert(comp.draft.cursor == 5);
  assert(!comp.tracker.update());

  // Defaults: name; null events select the `TextEditEvents` ids.
  TextEditBuilder db;
  auto d = db.tracker(tracker).build(ui, null, RectF(0, 0, 80, 24));
  assert(d.name == "textEdit");
  auto dc = d.components.textEdit;
  assert(dc.editedEvent.isNull && dc.selectionEvent.isNull);
  assert(acceptsTextInput(d));
  d.inputEnabled = false;
  assert(!acceptsTextInput(d) && !acceptsTextInput(null));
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

// GL: a focused edit draws its caret after the text via WidgetPainterSystem;
// blink hides it.
unittest {
  import yguilib.controls.testing : DummyWidgetSystemHost;
  import yguilib.render.internal.gl_test_util : GlTestWindow, near;
  import yguilib.render.render_types : ColorF;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widget.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widget.internal.text_edit_system : TextEditSystem;
  import yguilib.widget.internal.widget_painter : WidgetPainterSystem;
  import yguilib.widget.system : WidgetSystemContext;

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
  auto sys = new TextEditSystem(host.registry);
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.window = gw.window();
  ctx.renderer = r;
  host.focusWidget(edit);
  sys.preLayout(ctx);
  auto comp = edit.components.textEdit;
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
