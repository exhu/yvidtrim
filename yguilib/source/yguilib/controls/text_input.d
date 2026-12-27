/**
 * text_input.d - Fluent builder for single-line text input controls, plus
 * the optional right-click Cut/Copy/Paste `PopupMenu` wiring.
 *
 * `TextEditStyle` lives in `yguilib.style`; `TextEditModel`, `TextEditPayload`
 * and `TextEditComponent` in `yguilib.widgets.text_edit_comp`; the built-in
 * `TextEditSystem` (`yguilib.widgets.internal.text_edit_system`) drives
 * editing and clipboard shortcuts (`Ctrl+C`, `Ctrl+V`, `Ctrl+X`,
 * `Ctrl+Insert`, `Shift+Insert`, `Shift+Delete`) for every text input, and
 * `WidgetPainterSystem` renders the component directly.
 *
 * Context menu setup (only for inputs built with `contextMenu(true)`, the
 * default):
 * 1. Push `registerTextInput(ui)` once at startup (or
 *    `registerStandardControls(ui)`).
 * 2. Build the shared popup menu layer (`createPopupMenuLayer`), then one
 *    shared context menu on it via `TextInputMenuLayerBuilder`.
 * 3. Build each field with `TextInputBuilder`.
 */
module yguilib.controls.text_input;

import yguilib.controller : HandleResult;
import yguilib.controls.internal.common : ControlBase, FaceSpec, applyFace,
  assertEventRegistered, attachRenamedView, orDefault, registerWidgetViewPair;
import yguilib.controls.internal.composite_view : ModelHandleBinding,
  ensureViewWidgetRegistered, findBuilderView, findOwningView;
import yguilib.controls.options : ControlOptions, SizeOptions;
import yguilib.controls.popup_menu : MenuItem, PopupMenu, PopupMenuBuilder;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.model_store : ModelHandle;
import yguilib.render.render_types : PointF, RectF;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.input_comp : CursorCapture, MouseEvent;
import yguilib.widgets.layout_comp : Size;
import yguilib.widgets.internal.text_edit_system : ClipboardAction,
  TextEditSystem, acceptsTextInput;
import yguilib.style : PopupMenuStyle, reliefSunken, TextEditStyle;
import yguilib.widgets.text_edit_comp : TextEditComponent, TextEditModel;
import yguilib.widgets.widget_view : WidgetViewBase,
  WidgetViewControllerBase;

/// Registered name of `TextInputWidgetView` in `UiRegistry`.
enum textInputWidgetViewName = "TextInputWidgetView";

/// Registered name of `TextInputWidgetViewController` in `UiRegistry`.
enum textInputWidgetViewControllerName = "TextInputWidgetViewController";

/// Menu item identifiers for the text input context menu.
enum textInputCutItemId = "cut";
enum textInputCopyItemId = "copy";
enum textInputPasteItemId = "paste";

/// Event set of the text input control (prefix `"yguilib.textinput"`),
/// registered by `registerControlEvents`.
struct TextInputEvents {
  /// Internal mouse-down emitted by a `TextInput` widget before renaming.
  EventId mouseDownInternal;
  /// Translated mouse-down handled by `TextInputWidgetViewController`.
  EventId mouseDown;
  /// Context menu action handled by `TextInputWidgetViewController`.
  EventId menuAction;
  /// Context menu closed handled by `TextInputWidgetViewController`.
  EventId menuClosed;
}

/// WidgetView tracking registered `TextInput` widgets and their context menu.
final class TextInputWidgetView : WidgetViewBase {
  /// Attaches the shared context `menu` built by `TextInputMenuLayerBuilder`.
  void attachMenu(PopupMenu menu) {
    assert(menu !is null, "menu must not be null");
    fMenu = menu;
  }

  /// Returns the attached context menu, or null if none was built.
  PopupMenu getContextMenu() {
    return fMenu;
  }

  /// Detaches the menu if `w` (allowed to be null) is its root (panel).
  void detachMenuIfRoot(Widget w) {
    if (fMenu !is null && w !is null && fMenu.getRootWidget() is w) {
      fMenu = null;
    }
  }

private:
  PopupMenu fMenu;
}

/// Controller driving the context menu for `TextInput`.
final class TextInputWidgetViewController : WidgetViewControllerBase {
  @disable this();

  /// Constructs a `TextInputWidgetViewController` bound to `ui`.
  this(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    super(ui);
    fEvents = ui.getEvents().set!TextInputEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.view) {
      return handleViewEvent(ev);
    }
    return super.handleEvent(ev);
  }

  override void onWidgetReleased(Widget w) {
    if (w !is null && w is menuTarget) {
      if (PopupMenu menu = findContextMenu()) {
        menu.close();
      }
      menuTarget = null;
    }
    foreach (v; views) {
      if (auto tv = cast(TextInputWidgetView) v) {
        tv.detachMenuIfRoot(w);
      }
    }
    super.onWidgetReleased(w);
  }

private:
  TextInputEvents fEvents;

  HandleResult handleViewEvent(AppEvent ev) {
    const id = ev.getView().id;
    if (id == fEvents.mouseDown) {
      return handleMouseDown(ev);
    }
    if (id == fEvents.menuAction) {
      return handleMenuAction(ev);
    }
    if (id == fEvents.menuClosed) {
      return handleMenuClosed(ev);
    }
    return super.handleEvent(ev);
  }

  HandleResult handleMouseDown(AppEvent ev) {
    Widget target = ev.getView().viewWidget;
    if (!isOwnedTextInput(target)) {
      return super.handleEvent(ev);
    }
    const auto val = ev.getView().payload.get!(MouseEvent.AppEventViewValue)();
    if (val.buttons != rightMouseButton) {
      return HandleResult.consumed();
    }
    PopupMenu menu = findContextMenu();
    if (menu is null) {
      return HandleResult.consumed();
    }
    if (getUiSystem().getFocusedWidget() !is target) {
      getUiSystem().focusWidget(target);
    }
    syncMenuEnabled(menu, target);
    menuTarget = target;
    menu.open(PointF(val.windowX, val.windowY));
    return HandleResult.consumed();
  }

  HandleResult handleMenuAction(AppEvent ev) {
    PopupMenu menu = findContextMenu();
    if (menu is null || ev.getView().viewWidget !is menu.getRootWidget()) {
      return super.handleEvent(ev);
    }
    const size_t idx = ev.getView().payload.get!MenuItem().index;
    if (idx >= menu.getItemCount() || !isOwnedTextInput(menuTarget)) {
      return HandleResult.consumed();
    }
    const ClipboardAction action = clipboardActionFromItemId(menu.itemId(idx));
    auto sys = getUiSystem().findWidgetSystem!TextEditSystem();
    if (sys !is null) {
      sys.applyClipboardAction(menuTarget, action);
    }
    return HandleResult.consumed();
  }

  HandleResult handleMenuClosed(AppEvent ev) {
    PopupMenu menu = findContextMenu();
    if (menu is null || ev.getView().viewWidget !is menu.getRootWidget()) {
      return super.handleEvent(ev);
    }
    menuTarget = null;
    return HandleResult.consumed();
  }

  /// Syncs Cut/Copy/Paste enabled flags from `target`'s selection and the
  /// system clipboard.
  void syncMenuEnabled(PopupMenu menu, Widget target) {
    auto sys = getUiSystem().findWidgetSystem!TextEditSystem();
    const bool hasSel = sys !is null && sys.hasSelectionOf(target);
    const bool hasClip = getUiSystem().getClipboardText().length > 0;
    const comp = target.components.textEdit;
    const bool editable = comp !is null && !comp.readOnly;
    menu.setItemEnabled(cutMenuIndex, hasSel && editable);
    menu.setItemEnabled(copyMenuIndex, hasSel);
    menu.setItemEnabled(pasteMenuIndex, hasClip && editable);
  }

  /// True when `w` (allowed to be null) is a live, enabled widget registered
  /// in one of this controller's `TextInputWidgetView`s.
  bool isOwnedTextInput(Widget w) {
    return acceptsTextInput(w) &&
      findOwningView!TextInputWidgetView(views, w) !is null;
  }

  /// Returns the first attached `PopupMenu` from owned views, or null.
  PopupMenu findContextMenu() {
    foreach (v; views) {
      if (auto tv = cast(TextInputWidgetView) v) {
        if (PopupMenu m = tv.getContextMenu()) {
          return m;
        }
      }
    }
    return null;
  }

  /// Target `TextInput` widget for the currently open context menu, or null.
  Widget menuTarget;
}

/// Registers `TextInputWidgetView` and `TextInputWidgetViewController` in
/// `ui` and returns the controller to push onto the stack.
TextInputWidgetViewController registerTextInput(UiSystem ui) {
  return registerWidgetViewPair!(
    TextInputWidgetView,
    TextInputWidgetViewController
  )(ui);
}

/// Fluent builder for single-line text inputs; `tracker` is required.
struct TextInputBuilder {
  /// Sets the widget name (default `"textInput"`).
  ref TextInputBuilder name(string widgetName) return {
    fBase.setName(widgetName);
    return this;
  }

  /// Sets the sizing; unset axes take the `build` rect size.
  ref TextInputBuilder sizing(SizeOptions s) return {
    fBase.setSizing(s);
    return this;
  }

  /// Sets visibility, focus, anchor and tooltip (an empty tooltip adds none).
  ref TextInputBuilder options(ControlOptions o) return {
    fOptions = o;
    return this;
  }

  /// Sets the visual style.
  ref TextInputBuilder style(in TextEditStyle s) return {
    fStyle = s;
    return this;
  }

  /// Sets the model instance.
  ref TextInputBuilder model(TextEditModel m) return {
    fModel.setModel(m);
    return this;
  }

  /// Sets the model handle.
  ref TextInputBuilder modelHandle(ModelHandle!TextEditModel h) return {
    fModel.setHandle(h);
    return this;
  }

  /// Sets the tracked model (a new tracker sharing `t`'s model).
  ref TextInputBuilder tracker(ref ModelTracker!TextEditModel t) return {
    fModel.setTracker(t);
    return this;
  }

  /// Sets the view event sent on commit (null = `TextEditEvents.edited`).
  ref TextInputBuilder editedEvent(EventId id) return {
    fEditedEvent = id;
    return this;
  }

  /// Sets the view event sent on selection changes (null =
  /// `TextEditEvents.selection`).
  ref TextInputBuilder selectionEvent(EventId id) return {
    fSelectionEvent = id;
    return this;
  }

  /// Sets an optional `UiRegistry` override; null falls back to `ui`.
  ref TextInputBuilder registry(UiRegistry reg) return {
    fRegistry = reg;
    return this;
  }

  /**
   * Sets whether the right-click Cut/Copy/Paste context menu wiring
   * (`TextInputWidgetView`) is attached (default true). Clipboard
   * shortcuts work either way.
   */
  ref TextInputBuilder contextMenu(bool enabled) return {
    fContextMenu = enabled;
    return this;
  }

  /// Builds the text input widget; `parent` may be null.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    auto rawModel = fModel.requireRaw("tracker() is required");
    assertEventRegistered(
      ui.getEvents(),
      fEditedEvent,
      "text input editedEvent is not registered in this registry"
    );
    assertEventRegistered(
      ui.getEvents(),
      fSelectionEvent,
      "text input selectionEvent is not registered in this registry"
    );
    auto comp = new TextEditComponent(ModelTracker!TextEditModel(rawModel));
    comp.style = fStyle;
    comp.editedEvent = fEditedEvent;
    comp.selectionEvent = fSelectionEvent;
    comp.tracker.update();
    comp.resetDraftFromModel();
    Size resolvedSize = fBase.sizing.resolveFixedRect(rect);
    auto b = fBase.startRoot(ui, parent, rect, resolvedSize).builder;
    applyFace(b, FaceSpec(
      fStyle.bg, fStyle.border, fStyle.borderWidth, fStyle.cornerRadius,
      reliefSunken
    ));
    fOptions.applyTo(b);
    fOptions.applyTooltipTo(b, false);
    Widget w = b.padding(fStyle.padding)
      .clipContents(true)
      .handleInput(true)
      .cursorCapture(CursorCapture.capture)
      .component(comp)
      .build();
    fModel.requireForWidget(ui, w, "tracker() is required");
    if (auto sys = ui.findWidgetSystem!TextEditSystem()) {
      sys.watchWidget(w);
    }
    if (fContextMenu) {
      attachContextMenu(ui, w);
    }
    return w;
  }

private:
  ModelHandleBinding!TextEditModel fModel;
  ControlBase fBase = ControlBase.withDefaultName("textInput");
  ControlOptions fOptions;
  TextEditStyle fStyle;
  EventId fEditedEvent;
  EventId fSelectionEvent;
  UiRegistry fRegistry;
  bool fContextMenu = true;

  /// Routes right mouse presses of `w` to `TextInputWidgetView`.
  void attachContextMenu(UiSystem ui, Widget w) {
    const ev = ui.getEvents().set!TextInputEvents();
    w.components.mouseEvent.mouseDown = ev.mouseDownInternal;
    attachRenamedView(
      w, textInputWidgetViewName, ev.mouseDownInternal, ev.mouseDown
    );

    if (auto view = findBuilderView!TextInputWidgetView(
      ui, fRegistry, textInputWidgetViewName
    )) {
      ensureViewWidgetRegistered(view, w);
    }
  }
}

/// Fluent builder for the shared Cut/Copy/Paste context menu used by
/// `TextInput` widgets, built on the shared popup menu layer.
struct TextInputMenuLayerBuilder {
  /// Sets the menu panel widget name (default `"textInputMenu"`).
  ref TextInputMenuLayerBuilder name(string layerName) return {
    fName = layerName;
    return this;
  }

  /// Sets the popup menu visual style.
  ref TextInputMenuLayerBuilder style(in PopupMenuStyle menuStyle) return {
    fStyle = menuStyle;
    return this;
  }

  /// Sets an optional `UiRegistry` override; null falls back to `ui`.
  ref TextInputMenuLayerBuilder registry(UiRegistry reg) return {
    fRegistry = reg;
    return this;
  }

  /// Builds the hidden menu on the shared popup menu layer
  /// `ui.getPopupMenuLayer()` (which must exist) and attaches it to
  /// `TextInputWidgetView`.
  PopupMenu build(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    PopupMenuBuilder b;
    PopupMenu menu = b
      .name(orDefault(fName, "textInputMenu"))
      .style(fStyle)
      .item(textInputCutItemId, "Cut", "Ctrl+X")
      .item(textInputCopyItemId, "Copy", "Ctrl+C")
      .item(textInputPasteItemId, "Paste", "Ctrl+V")
      .actionEvent(ui.getEvents().set!TextInputEvents().menuAction)
      .closedEvent(ui.getEvents().set!TextInputEvents().menuClosed)
      .build(ui);

    if (auto view = findBuilderView!TextInputWidgetView(
      ui, fRegistry, textInputWidgetViewName
    )) {
      view.attachMenu(menu);
    }
    return menu;
  }

private:
  PopupMenuStyle fStyle;
  string fName = "textInputMenu";
  UiRegistry fRegistry;
}

private:

/// Right mouse button index in SDL / `MouseEvent`.
enum ubyte rightMouseButton = 3;

/// Fixed item indices in the Cut/Copy/Paste context menu.
enum size_t cutMenuIndex = 0;
enum size_t copyMenuIndex = 1;
enum size_t pasteMenuIndex = 2;

ClipboardAction clipboardActionFromItemId(string id) nothrow @safe @nogc {
  switch (id) {
  case textInputCutItemId:
    return ClipboardAction.cut;
  case textInputCopyItemId:
    return ClipboardAction.copy;
  case textInputPasteItemId:
    return ClipboardAction.paste;
  default:
    return ClipboardAction.none;
  }
}

version (unittest) {
  import yguilib.controls.ui_layers : createPopupMenuLayer;
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.layout_comp : Anchor, Dimension;
  import yguilib.widgets.test_fixture : verifyAllNamed;
  import yguilib.widgets.widget_view : findWidgetView;

  TextEditModel makeTestModel(string text) {
    auto m = new TextEditModel();
    m.text = text;
    m.cursor = text.length;
    m.selStart = text.length;
    m.selEnd = text.length;
    return m;
  }

  AppEvent makeKeyDown(Keycode kc, Scancode sc, ushort mod, bool repeat) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, kc, sc, mod, repeat)
    );
  }

  void startFocusSession(UiSystemImpl ui, Widget w) {
    import yguilib.widgets.system : WidgetSystemContext;

    ui.focusWidget(w);
    auto sys = ui.findWidgetSystem!TextEditSystem();
    assert(sys !is null);
    WidgetSystemContext ctx;
    ctx.host = ui;
    sys.preLayout(ctx);
  }

  AppEvent makeMouseDownViewEv(
    UiSystemImpl ui, Widget w, ubyte button, float x, float y
  ) {
    MouseEvent.PackParams p;
    p.withButtons(button).withInside(true).withWindowPos(x, y);
    const auto val = MouseEvent.AppEventViewValue.pack(p);
    return ViewAppEventBuilder(ui.getEvents().set!TextInputEvents().mouseDown)
      .widget(w)
      .viewWidget(w)
      .payload(val)
      .build();
  }
}

// Builder naming, built-in component wiring (no CustomDraw), and defaults;
// contextMenu(false) attaches no view wiring.
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.layout_comp : SizingMode;

  auto ui = makeHeadlessUiSystem();
  const selEv = ui.getEvents().register("test.nameSelected");
  auto m = makeTestModel("hello");
  auto tracker = ModelTracker!TextEditModel(m);
  TextEditStyle st;
  st.fontSize = 18.0f;
  TextInputBuilder b;
  auto w = b.name("nameEdit")
    .style(st)
    .tracker(tracker)
    .editedEvent(ui.getEvents().register("test.nameEdited"))
    .selectionEvent(selEv)
    .contextMenu(false)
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
  assert(w.components.view is null);
  assert(w.handleInput && w.clipContents);
  auto comp = w.components.textEdit;
  assert(comp !is null);
  assert(comp.editedEvent == ui.getEvents().find("test.nameEdited"));
  assert(comp.selectionEvent == ui.getEvents().find("test.nameSelected"));
  assert(comp.style.fontSize == 18.0f);
  assert(comp.getDisplayText() == "hello" && !comp.isEditing());
  assert(comp.draft.cursor == 5);
  assert(!comp.tracker.update());

  // Defaults: name; null events select the `TextEditEvents` ids.
  TextInputBuilder db;
  auto d = db.tracker(tracker).build(ui, null, RectF(0, 0, 80, 24));
  assert(d.name == "textInput");

  // Fluent single-axis sizing preserves fixed height and style padding.
  TextInputBuilder fb;
  auto fw = fb.tracker(tracker)
    .sizing(SizeOptions().withFractionWidth(1.0f))
    .contextMenu(false)
    .build(ui, null, RectF(0, 0, 80, 26));
  assert(fw.components.size.width == Dimension(1.0f, SizingMode.fraction));
  assert(fw.components.size.height == Dimension(26.0f, SizingMode.fixed));
  assert(fw.components.size.padding == TextEditStyle.init.padding);
  auto dc = d.components.textEdit;
  assert(dc.editedEvent.isNull && dc.selectionEvent.isNull);
  assert(d.components.view !is null);
  assert(acceptsTextInput(d));
  d.inputEnabled = false;
  assert(!acceptsTextInput(d) && !acceptsTextInput(null));
}

// TextInputBuilder control options; each build gets its own component.
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto m = makeTestModel("abc");
  auto tracker = ModelTracker!TextEditModel(m);
  auto anchor = new Anchor();
  TextInputBuilder b;
  b.tracker(tracker).contextMenu(false);
  auto plain = b.build(ui, null, RectF(0, 0, 80, 24));
  auto w = b.options(ControlOptions()
      .withVisible(false)
      .withFocusable(false)
      .withAnchor(anchor)
      .withTooltipText("Name"))
    .build(ui, null, RectF(0, 0, 80, 24));
  assert(!w.visible && w.components.focus is null);
  assert(w.components.anchor is anchor);
  assert(w.components.tooltip.text == "Name");
  assert(plain.visible && plain.components.focus !is null);
  assert(plain.components.anchor is null && plain.components.tooltip is null);
  assert(plain.components.textEdit !is w.components.textEdit);

  auto bare = b.options(ControlOptions().withTooltipText(""))
    .build(ui, null, RectF(0, 0, 80, 24));
  assert(bare.components.tooltip is null);
}

// UiSystem.getTextInputActive() follows focus of an enabled text input.
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 320, 240))
    .build();
  auto m = makeTestModel("abc");
  auto tracker = ModelTracker!TextEditModel(m);
  TextInputBuilder b;
  auto edit = b.tracker(tracker).build(ui, root, RectF(10, 10, 100, 28));
  auto other = WidgetBuilder.make(ui)
    .parent(root)
    .name("other")
    .rect(RectF(10, 50, 100, 28))
    .focus(false)
    .build();

  assert(!ui.getTextInputActive());
  ui.focusWidget(edit);
  assert(ui.getFocusedWidget() is edit);
  assert(ui.getTextInputActive());
  edit.inputEnabled = false;
  assert(!ui.getTextInputActive());
  edit.inputEnabled = true;
  ui.focusWidget(other);
  assert(!ui.getTextInputActive());
  ui.clearFocus();
  assert(!ui.getTextInputActive());
}

// GL: a focused input draws its caret after the text via
// WidgetPainterSystem; blink hides it.
unittest {
  import yguilib.render.internal.gl_test_util : GlTestWindow, near;
  import yguilib.render.render_types : ColorF;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.internal.collect_visible : VisibleWidgetsCollector;
  import yguilib.widgets.internal.widget_painter : WidgetPainterSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;

  auto gw = GlTestWindow("test_text_input");
  scope(exit) gw.destroy();
  scope(exit) gw.endTargets();
  auto r = gw.getRenderer();

  auto m = makeTestModel("Hi");
  auto tracker = ModelTracker!TextEditModel(m);
  TextEditStyle st;
  st.bg = ColorF(0, 0, 0, 1);
  st.caret = ColorF(0, 1, 0, 1);
  st.caretWidth = 2.0f;
  auto host = new MockWidgetSystemHost();
  host.getModelStore().registerShared(m);
  TextInputBuilder b;
  auto edit = b.style(st)
    .tracker(tracker)
    .contextMenu(false)
    .build(makeHeadlessUiSystem(), null, RectF(10, 10, 200, 30));
  auto sys = new TextEditSystem(host.registry);
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.window = gw.getWindow();
  ctx.renderer = r;
  host.focusWidget(edit);
  sys.preLayout(ctx);
  auto comp = edit.components.textEdit;
  assert(comp.isEditing() && comp.caretOn);

  auto collector = new VisibleWidgetsCollector;
  auto painter = new WidgetPainterSystem;
  const RectF ca = edit.getContentArea();
  const float hiW = r.measureTextWithFontName("Hi", st.fontSize, null).x;
  const int cx = cast(int)(10 + ca.x + hiW) + 1;
  const int cy = cast(int)(10 + ca.y + ca.height * 0.5f);

  void paint() {
    r.clearFrame(ColorF(0, 0, 0, 1));
    edit.setDirty(true);
    auto widgets = collector.collectVisibleWithViewport(
      edit, 320.0f, 240.0f, false
    );
    painter.drawTree(widgets, r);
    r.flush();
  }

  paint();
  assert(near(cx, cy, 0, 255, 0, 8));
  sys.onTimer(ctx, sys.getBlinkTimer(), 0.53f);
  assert(!comp.caretOn);
  paint();
  assert(near(cx, cy, 0, 0, 0, 8));

  // Focus loss stops text input on the window and commits.
  host.clearFocus();
  sys.preLayout(ctx);
  assert(host.sentEvents.length == 1);
  sys.onUnregister();
}

// Builder naming, registration, ViewComponent wiring, and menu layer setup.
unittest {
  auto ui = new UiSystemImpl(null);
  auto ctrl = registerTextInput(ui);
  ui.pushController(ctrl);

  auto root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 640, 480))
    .build();
  auto model = makeTestModel("hello");
  auto tracker = ModelTracker!TextEditModel(model);
  const searchEdited = ui.getEvents().register("test.searchEdited");
  const searchSelection = ui.getEvents().register("test.searchSelection");

  TextInputBuilder b;
  Widget input = b.name("searchInput")
    .tracker(tracker)
    .editedEvent(searchEdited)
    .selectionEvent(searchSelection)
    .build(ui, root, RectF(10, 20, 200, 30));

  TextInputMenuLayerBuilder mb;
  createPopupMenuLayer(ui, root);
  PopupMenu menu = mb.name("searchMenu").build(ui);

  verifyAllNamed(root);
  assert(input.name == "searchInput");
  assert(input.components.textEdit !is null);
  assert(input.components.textEdit.editedEvent == searchEdited);
  assert(input.components.textEdit.selectionEvent == searchSelection);
  assert(input.components.mouseEvent.mouseDown ==
    ui.getEvents().set!TextInputEvents().mouseDownInternal);
  assert(input.components.view !is null);
  assert(input.components.view.widgetViewName == textInputWidgetViewName);

  auto view = findWidgetView!TextInputWidgetView(ui, textInputWidgetViewName);
  assert(view !is null);
  assert(view.isWidgetRegistered(input));
  assert(view.getContextMenu() is menu);
  assert(menu.getItemCount() == 3);
  assert(menu.itemId(0) == textInputCutItemId);
  assert(menu.itemId(1) == textInputCopyItemId);
  assert(menu.itemId(2) == textInputPasteItemId);
}

// Clipboard shortcuts through the capture pipeline: an input without the
// context menu has them too; the controller ignores raw key events; inside
// a modal dialog the dialog input handles Shift+Delete before deletion.
unittest {
  import yguilib.widgets.input_comp : Focus;

  auto ui = new UiSystemImpl(null);
  auto ctrl = registerTextInput(ui);
  ui.pushController(ctrl);

  auto root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 640, 480))
    .build();
  auto rawModel = makeTestModel("raw text");
  auto rawTracker = ModelTracker!TextEditModel(rawModel);
  Widget rawEdit = TextInputBuilder()
    .name("rawEdit")
    .tracker(rawTracker)
    .contextMenu(false)
    .build(ui, root, RectF(10, 50, 200, 30));

  startFocusSession(ui, rawEdit);
  rawEdit.components.textEdit.draft.selectAll();
  assert(!ctrl.handleEvent(
    makeKeyDown(Keycode.c, Scancode.c, Keymod.lctrl, false)
  ).consume);
  assert(ui.getSystemPipeline().handleCaptureEvent(
    makeKeyDown(Keycode.c, Scancode.c, Keymod.lctrl, false),
    null
  ).consumed);
  assert(ui.getClipboardText() == "raw text");

  Widget dialogLayer = WidgetBuilder.make(ui)
    .name("dialogLayer")
    .rect(RectF(0, 0, 640, 480))
    .handleInput(true)
    .build();
  root.addChild(dialogLayer);
  dialogLayer.components.focus = new Focus();
  dialogLayer.components.focus.modalRoot = true;

  auto dlgModel = makeTestModel("modal text");
  auto dlgTracker = ModelTracker!TextEditModel(dlgModel);
  Widget dlgInput = TextInputBuilder()
    .name("dlgInput")
    .tracker(dlgTracker)
    .build(ui, dialogLayer, RectF(20, 20, 200, 30));

  startFocusSession(ui, dlgInput);
  auto dlgComp = dlgInput.components.textEdit;
  dlgComp.draft.resetWithText("modal text", 5, 0);
  assert(ui.getSystemPipeline().handleCaptureEvent(
    makeKeyDown(Keycode.delete_, Scancode.delete_, Keymod.lshift, false),
    null
  ).consumed);
  assert(ui.getClipboardText() == "modal");
  assert(dlgComp.getDisplayText() == " text");
  assert(ui.getSystemPipeline().handleCaptureEvent(
    makeKeyDown(Keycode.v, Scancode.v, Keymod.lctrl, false),
    null
  ).consumed);
  assert(dlgComp.getDisplayText() == "modal text");
}

// Right-click context menu: enabled flags, Cut/Copy/Paste activation,
// focus preservation, and widget/menu release hygiene.
unittest {
  auto ui = new UiSystemImpl(null);
  auto ctrl = registerTextInput(ui);
  ui.pushController(ctrl);

  auto root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 640, 480))
    .build();
  auto model = makeTestModel("abcdef");
  auto tracker = ModelTracker!TextEditModel(model);
  TextInputBuilder b;
  Widget input = b.name("menuInput")
    .tracker(tracker)
    .build(ui, root, RectF(10, 10, 200, 30));

  TextInputMenuLayerBuilder mb;
  Widget layer = createPopupMenuLayer(ui, root);
  PopupMenu menu = mb.name("ctxMenu").build(ui);
  assert(menu.getRootWidget().getParent() is layer);

  // Left click internal event is consumed without opening the menu.
  assert(ctrl.handleEvent(makeMouseDownViewEv(ui, input, 1, 20, 20)).consume);
  assert(!menu.isOpen());

  // Right click with no selection and empty clipboard: all 3 items disabled.
  assert(ctrl.handleEvent(makeMouseDownViewEv(ui, input, 3, 25, 25)).consume);
  assert(ui.getFocusedWidget() is input);
  assert(menu.isOpen());
  assert(!menu.getItemEnabled(cutMenuIndex));
  assert(!menu.getItemEnabled(copyMenuIndex));
  assert(!menu.getItemEnabled(pasteMenuIndex));
  menu.close();

  // Select "bcd" (1..4) and right-click: Cut & Copy enabled, Paste disabled.
  startFocusSession(ui, input);
  auto comp = input.components.textEdit;
  comp.draft.resetWithText("abcdef", 4, 1);
  assert(ctrl.handleEvent(makeMouseDownViewEv(ui, input, 3, 25, 25)).consume);
  assert(menu.isOpen());
  assert(menu.getItemEnabled(cutMenuIndex));
  assert(menu.getItemEnabled(copyMenuIndex));
  assert(!menu.getItemEnabled(pasteMenuIndex));

  // Activate Copy via menu action event.
  auto copyEv = ViewAppEventBuilder(
    ui.getEvents().set!TextInputEvents().menuAction)
    .widget(menu.getRootWidget())
    .viewWidget(menu.getRootWidget())
    .payload(MenuItem(copyMenuIndex))
    .build();
  assert(ctrl.handleEvent(copyEv).consume);
  assert(ui.getClipboardText() == "bcd");
  assert(comp.getDisplayText() == "abcdef");
  menu.close();

  // Right-click again: now Paste is enabled too; activate Cut.
  assert(ctrl.handleEvent(makeMouseDownViewEv(ui, input, 3, 25, 25)).consume);
  assert(menu.getItemEnabled(pasteMenuIndex));
  auto cutEv =
    ViewAppEventBuilder(ui.getEvents().set!TextInputEvents().menuAction)
    .widget(menu.getRootWidget())
    .viewWidget(menu.getRootWidget())
    .payload(MenuItem(cutMenuIndex))
    .build();
  assert(ctrl.handleEvent(cutEv).consume);
  assert(ui.getClipboardText() == "bcd");
  assert(comp.getDisplayText() == "aef");
  menu.close();

  // Right-click and activate Paste (re-inserts "bcd" at index 1).
  assert(ctrl.handleEvent(makeMouseDownViewEv(ui, input, 3, 25, 25)).consume);
  auto pasteEv = ViewAppEventBuilder(
    ui.getEvents().set!TextInputEvents().menuAction)
    .widget(menu.getRootWidget())
    .viewWidget(menu.getRootWidget())
    .payload(MenuItem(pasteMenuIndex))
    .build();
  assert(ctrl.handleEvent(pasteEv).consume);
  assert(comp.getDisplayText() == "abcdef");
  assert(ui.getFocusedWidget() is input);

  // Releasing the target while menu is open closes the menu cleanly.
  assert(menu.isOpen());
  ui.releaseWidget(input);
  assert(!menu.isOpen());

  // Releasing the menu layer detaches it from the view.
  auto view = findWidgetView!TextInputWidgetView(ui, textInputWidgetViewName);
  assert(view.getContextMenu() is menu);
  ui.releaseWidget(menu.getRootWidget());
  assert(view.getContextMenu() is null);
}
