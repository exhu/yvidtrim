/**
 * text_input.d - Reusable composite single-line text input control combining
 * `TextEditBuilder` / `TextEditSystem` with clipboard shortcuts (`Ctrl+C`,
 * `Ctrl+V`, `Ctrl+X`, `Ctrl+Insert`, `Shift+Insert`, `Shift+Delete`) and a
 * right-click Cut/Copy/Paste `PopupMenu`.
 *
 * Setup:
 * 1. Push `registerTextInput(ui)` once at startup.
 * 2. Build the shared popup menu layer (`createPopupMenuLayer`), then one
 *    shared context menu on it via `TextInputMenuLayerBuilder`.
 * 3. Build each field with `TextInputBuilder`.
 */
module yguilib.controls.text_input;

import yguilib.controller : HandleResult;
import yguilib.controls.common : findWidgetView, orDefault,
  registerWidgetViewPair;
import yguilib.controls.composite_view : ensureViewWidgetRegistered,
  findOwningView, resolveBuilderRegistry;
import yguilib.controls.popup_menu : MenuItem, PopupMenu, PopupMenuBuilder;
import yguilib.controls.text_edit : TextEditBuilder;
import yguilib.events : AppEvent;
import yguilib.events.event_id : EventId, EventRegistry;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.internal.common : scopeRootFromRoot;
import yguilib.model : ModelTracker;
import yguilib.render.render_types : PointF, RectF;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widget : ViewComponent, Widget, WidgetUpdateScope;
import yguilib.widget.input_components : MouseEvent;
import yguilib.widget.internal.text_edit_system : TextEditSystem,
  acceptsTextInput;
import yguilib.widget.popup_menu_comp : PopupMenuStyle;
import yguilib.widget.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widget.text_edit_comp : TextEditModel, TextEditStyle;
import yguilib.widget.widget_view : WidgetViewBase, WidgetViewControllerBase;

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

/// Registers `TextInputEvents` in `registry`.
void registerTextInputEvents(EventRegistry registry) {
  registry.registerSet!TextInputEvents("yguilib.textinput");
}

/// WidgetView tracking registered `TextInput` widgets and their context menu.
final class TextInputWidgetView : WidgetViewBase {
  /// Attaches the shared context `menu` built by `TextInputMenuLayerBuilder`.
  void attachMenu(PopupMenu menu) {
    assert(menu !is null, "menu must not be null");
    fMenu = menu;
  }

  /// Returns the attached context menu, or null if none was built.
  PopupMenu contextMenu() {
    return fMenu;
  }

  /// Detaches the menu if `w` (allowed to be null) is its root (panel).
  void detachMenuIfRoot(Widget w) {
    if (fMenu !is null && w !is null && fMenu.rootWidget() is w) {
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
    fEvents = ui.events().set!TextInputEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.kind == AppEvent.Kind.view) {
      return handleViewEvent(ev);
    }
    return super.handleEvent(ev);
  }

  /**
   * Handles clipboard shortcuts (`Ctrl+C/V/X`, `Ctrl+Insert`,
   * `Shift+Insert`, `Shift+Delete`) for the focused `TextInput` within
   * `scopeRoot` (null = unscoped); used by `TextInputKeySystem`.
   */
  HandleResult handleClipboardKey(in AppEvent.KeyData k, Widget scopeRoot) {
    Widget focused = uiSystem.focusedWidget();
    if (!isOwnedTextInput(focused)) {
      return HandleResult.nothing();
    }
    if (scopeRoot !is null &&
        focused !is scopeRoot && !focused.isChildOf(scopeRoot)) {
      return HandleResult.nothing();
    }
    const ClipboardAction action = clipboardActionFromKey(k);
    if (action == ClipboardAction.none) {
      return HandleResult.nothing();
    }
    if (k.repeat) {
      return HandleResult.consumed();
    }
    const bool changed = applyClipboardAction(focused, action);
    return changed ? HandleResult.consumedUpdate() : HandleResult.consumed();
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
    const id = ev.view.id;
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
    Widget target = ev.view.viewWidget;
    if (!isOwnedTextInput(target)) {
      return super.handleEvent(ev);
    }
    const auto val = ev.view.payload.get!(MouseEvent.AppEventViewValue)();
    if (val.buttons != rightMouseButton) {
      return HandleResult.consumed();
    }
    PopupMenu menu = findContextMenu();
    if (menu is null) {
      return HandleResult.consumed();
    }
    if (uiSystem.focusedWidget() !is target) {
      uiSystem.focusWidget(target);
    }
    syncMenuEnabled(menu, target);
    menuTarget = target;
    menu.open(PointF(val.windowX, val.windowY));
    return HandleResult.consumedUpdate();
  }

  HandleResult handleMenuAction(AppEvent ev) {
    PopupMenu menu = findContextMenu();
    if (menu is null || ev.view.viewWidget !is menu.rootWidget()) {
      return super.handleEvent(ev);
    }
    const size_t idx = ev.view.payload.get!MenuItem().index;
    if (idx >= menu.itemCount() || !isOwnedTextInput(menuTarget)) {
      return HandleResult.consumed();
    }
    const ClipboardAction action = clipboardActionFromItemId(menu.itemId(idx));
    const bool changed = applyClipboardAction(menuTarget, action);
    return changed ? HandleResult.consumedUpdate() : HandleResult.consumed();
  }

  HandleResult handleMenuClosed(AppEvent ev) {
    PopupMenu menu = findContextMenu();
    if (menu is null || ev.view.viewWidget !is menu.rootWidget()) {
      return super.handleEvent(ev);
    }
    menuTarget = null;
    return HandleResult.consumed();
  }

  /// Syncs Cut/Copy/Paste enabled flags from `target`'s selection and the
  /// system clipboard.
  void syncMenuEnabled(PopupMenu menu, Widget target) {
    auto sys = uiSystem.findWidgetSystem!TextEditSystem();
    const bool hasSel = sys !is null && sys.hasSelectionOf(target);
    const bool hasClip = uiSystem.clipboardText().length > 0;
    menu.itemEnabled(cutMenuIndex, hasSel);
    menu.itemEnabled(copyMenuIndex, hasSel);
    menu.itemEnabled(pasteMenuIndex, hasClip);
  }

  /// Applies `action` on `target` via `uiSystem.clipboardText` and
  /// `TextEditSystem`. Returns true when the text draft was mutated.
  bool applyClipboardAction(Widget target, ClipboardAction action) {
    auto sys = uiSystem.findWidgetSystem!TextEditSystem();
    if (sys is null || !acceptsTextInput(target)) {
      return false;
    }
    final switch (action) {
    case ClipboardAction.none:
      return false;
    case ClipboardAction.copy:
      const string selected = sys.selectedTextOf(target);
      if (selected.length > 0) {
        uiSystem.clipboardText(selected);
      }
      return false;
    case ClipboardAction.cut:
      const string removed = sys.cutSelection(target);
      if (removed.length == 0) {
        return false;
      }
      uiSystem.clipboardText(removed);
      return true;
    case ClipboardAction.paste:
      const string clip = uiSystem.clipboardText();
      if (clip.length == 0) {
        return false;
      }
      sys.pasteText(target, clip);
      return true;
    }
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
        if (PopupMenu m = tv.contextMenu()) {
          return m;
        }
      }
    }
    return null;
  }

  /// Target `TextInput` widget for the currently open context menu, or null.
  Widget menuTarget;
}

/// Capture-pass system handling clipboard shortcuts for the focused
/// `TextInput`, registered by `registerTextInput`. Runs before
/// `TextEditSystem` (`0`) so `Shift+Delete` / `Shift+Insert` act as
/// clipboard shortcuts rather than text-edit keys.
final class TextInputKeySystem : WidgetSystem {
  /// Constructs the system for `controller`.
  this(TextInputWidgetViewController controller) {
    assert(controller !is null, "controller must not be null");
    this.controller = controller;
  }

  invariant {
    assert(controller !is null);
  }

  override @property SystemPhase phases() const nothrow @safe {
    return SystemPhase.capture;
  }

  override @property int capturePriority() const nothrow @safe {
    return -10;
  }

  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (event.kind != AppEvent.Kind.keyDown) {
      return SystemEventResult(false, false);
    }
    Widget scopeRoot = scopeRootFromRoot(ctx.root);
    if (ctx.root !is null && scopeRoot is null) {
      return SystemEventResult(false, false);
    }
    const HandleResult res = controller.handleClipboardKey(
      event.keyData, scopeRoot
    );
    if (!res.consume) {
      return SystemEventResult(false, false);
    }
    if (res.effects.update) {
      WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
      if (h !is null) {
        h.sendAppEvent(AppEvent.makeNoRepeatUpdate(controller));
      }
    }
    return SystemEventResult(true, res.effects.update);
  }

private:
  TextInputWidgetViewController controller;
}

/// Registers `TextInputWidgetView`, `TextInputWidgetViewController`, and
/// `TextInputKeySystem` in `ui` and returns the controller to push onto the
/// stack.
TextInputWidgetViewController registerTextInput(UiSystem ui) {
  auto ctrl = registerWidgetViewPair!(
    TextInputWidgetView,
    TextInputWidgetViewController
  )(ui);
  if (auto old = ui.findWidgetSystem!TextInputKeySystem()) {
    ui.unregisterWidgetSystem(old);
  }
  ui.registerWidgetSystem(new TextInputKeySystem(ctrl));
  return ctrl;
}

/// Fluent builder for composite single-line text input controls; `tracker` is
/// required.
struct TextInputBuilder {
  /// Sets the widget name (default `"textInput"`).
  ref TextInputBuilder name(string widgetName) return {
    fName = widgetName;
    return this;
  }

  /// Sets the visual style.
  ref TextInputBuilder style(in TextEditStyle s) return {
    fStyle = s;
    return this;
  }

  /// Sets the tracked model (a new tracker sharing `t`'s model).
  ref TextInputBuilder tracker(ref ModelTracker!TextEditModel t) return {
    fEditBuilder.tracker(t);
    fHasTracker = true;
    return this;
  }

  /// Sets the view event sent on commit (null = `TextEditEvents.edited`).
  ref TextInputBuilder editedEvent(EventId id) return {
    fEditBuilder.editedEvent(id);
    return this;
  }

  /// Sets the view event sent on selection changes (null =
  /// `TextEditEvents.selection`).
  ref TextInputBuilder selectionEvent(EventId id) return {
    fEditBuilder.selectionEvent(id);
    return this;
  }

  /// Sets an optional `UiRegistry` override; null falls back to `ui`.
  ref TextInputBuilder registry(UiRegistry reg) return {
    fRegistry = reg;
    return this;
  }

  /// Builds the composite text input widget; `parent` may be null.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    assert(fHasTracker, "tracker() is required");
    const string rootName = orDefault(fName, "textInput");
    Widget w = fEditBuilder
      .name(rootName)
      .style(fStyle)
      .build(ui, parent, rect);

    const ev = ui.events().set!TextInputEvents();
    w.components.mouseEvent.mouseDown = ev.mouseDownInternal;
    auto viewComp = new ViewComponent();
    viewComp.widgetViewName = textInputWidgetViewName;
    viewComp.renameIds.set(ev.mouseDownInternal, ev.mouseDown);
    w.components.view = viewComp;
    w.update(WidgetUpdateScope.parentView);

    UiRegistry reg = resolveBuilderRegistry(ui, fRegistry);
    if (auto view = findWidgetView!TextInputWidgetView(
      reg, textInputWidgetViewName
    )) {
      ensureViewWidgetRegistered(view, w);
    }
    return w;
  }

private:
  TextEditBuilder fEditBuilder;
  TextEditStyle fStyle;
  string fName = "textInput";
  UiRegistry fRegistry;
  bool fHasTracker;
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
  /// `ui.popupMenuLayer()` (which must exist) and attaches it to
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
      .actionEvent(ui.events().set!TextInputEvents().menuAction)
      .closedEvent(ui.events().set!TextInputEvents().menuClosed)
      .build(ui);

    UiRegistry reg = resolveBuilderRegistry(ui, fRegistry);
    if (auto view = findWidgetView!TextInputWidgetView(
      reg, textInputWidgetViewName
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

/// Modifier group bitmask (side-independent, ignores lock bits).
enum ubyte modCtrl = 0x01;
enum ubyte modShift = 0x02;
enum ubyte modAlt = 0x04;
enum ubyte modGui = 0x08;

/// Clipboard operation triggered by a shortcut or context menu item.
enum ClipboardAction {
  none,
  copy,
  cut,
  paste,
}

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
  import yguilib.controls.testing : verifyAllNamed;
  import yguilib.controls.ui_layers : createPopupMenuLayer;
  import yguilib.events.builder : ViewAppEventBuilder;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widget.builder : WidgetBuilder;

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
    import yguilib.widget.system : WidgetSystemContext;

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
    return ViewAppEventBuilder(ui.events().set!TextInputEvents().mouseDown)
      .widget(w)
      .viewWidget(w)
      .payload(val)
      .build();
  }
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
  const searchEdited = ui.events().register("test.searchEdited");
  const searchSelection = ui.events().register("test.searchSelection");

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
    ui.events().set!TextInputEvents().mouseDownInternal);
  assert(input.components.view !is null);
  assert(input.components.view.widgetViewName == textInputWidgetViewName);

  auto view = findWidgetView!TextInputWidgetView(ui, textInputWidgetViewName);
  assert(view !is null);
  assert(view.isWidgetRegistered(input));
  assert(view.contextMenu() is menu);
  assert(menu.itemCount() == 3);
  assert(menu.itemId(0) == textInputCutItemId);
  assert(menu.itemId(1) == textInputCopyItemId);
  assert(menu.itemId(2) == textInputPasteItemId);
}

// All 6 keyboard shortcuts: Ctrl+C/V/X, Ctrl+Insert, Shift+Insert,
// Shift+Delete; edge cases (no selection, empty clipboard, repeat, extra mods,
// raw TextEdit unaffected).
unittest {
  auto ui = new UiSystemImpl(null);
  auto ctrl = registerTextInput(ui);
  ui.pushController(ctrl);

  auto root = WidgetBuilder.make(ui)
    .name("root")
    .rect(RectF(0, 0, 640, 480))
    .build();
  auto model = makeTestModel("hello world");
  auto tracker = ModelTracker!TextEditModel(model);
  TextInputBuilder b;
  Widget input = b.name("clipInput")
    .tracker(tracker)
    .build(ui, root, RectF(10, 10, 200, 30));

  auto keySys = ui.findWidgetSystem!TextInputKeySystem();
  assert(keySys !is null);
  WidgetSystemContext ctx;
  ctx.host = ui;
  ctx.root = root;

  SystemEventResult sendKey(Keycode kc, Scancode sc, ushort mod, bool rep) {
    return keySys.handleCaptureEvent(makeKeyDown(kc, sc, mod, rep), ctx);
  }

  // Raw TextEdit should NOT be handled by TextInputKeySystem or controller.
  auto rawModel = makeTestModel("raw text");
  auto rawTracker = ModelTracker!TextEditModel(rawModel);
  TextEditBuilder rb;
  Widget rawEdit = rb.name("rawEdit")
    .tracker(rawTracker)
    .build(ui, root, RectF(10, 50, 200, 30));

  ui.focusWidget(rawEdit);
  rawEdit.components.textEdit.draft.selectAll();
  const hrRaw = sendKey(Keycode.c, Scancode.c, Keymod.lctrl, false);
  assert(!hrRaw.consumed && ui.clipboardText() is null);

  // Focus composite TextInput and select "world" (6..11).
  startFocusSession(ui, input);
  auto comp = input.components.textEdit;
  comp.draft.resetWithText("hello world", 11, 6);

  // Controller itself does not handle raw keyDown events.
  assert(!ctrl.handleEvent(
    makeKeyDown(Keycode.c, Scancode.c, Keymod.lctrl, false)
  ).consume);

  // Ctrl+C copies selection.
  const hrCopy = sendKey(Keycode.c, Scancode.c, Keymod.lctrl, false);
  assert(hrCopy.consumed && !hrCopy.requestUpdateView);
  assert(ui.clipboardText() == "world");
  assert(comp.displayText() == "hello world");

  // Extra modifier (Ctrl+Shift+C) does not match.
  const hrExtra = sendKey(
    Keycode.c, Scancode.c, Keymod.lctrl | Keymod.lshift, false
  );
  assert(!hrExtra.consumed);

  // Ctrl+X cuts selection to clipboard.
  comp.draft.resetWithText("hello world", 5, 0);
  const hrCut = sendKey(Keycode.x, Scancode.x, Keymod.rctrl, false);
  assert(hrCut.consumed && hrCut.requestUpdateView);
  assert(ui.clipboardText() == "hello");
  assert(comp.displayText() == " world");

  // Ctrl+V pastes clipboard at caret.
  const hrPaste = sendKey(
    Keycode.v, Scancode.v, Keymod.lctrl | Keymod.caps, false
  );
  assert(hrPaste.consumed && hrPaste.requestUpdateView);
  assert(comp.displayText() == "hello world");

  // Repeat Ctrl+V is consumed as a no-op.
  const hrRepeat = sendKey(Keycode.v, Scancode.v, Keymod.lctrl, true);
  assert(hrRepeat.consumed && !hrRepeat.requestUpdateView);
  assert(comp.displayText() == "hello world");

  // Ctrl+Insert copies selection.
  comp.draft.resetWithText("hello world", 11, 6);
  assert(
    sendKey(Keycode.insert, Scancode.insert, Keymod.lctrl, false).consumed
  );
  assert(ui.clipboardText() == "world");

  // Shift+Delete cuts selection.
  comp.draft.resetWithText("hello world", 5, 0);
  assert(
    sendKey(Keycode.delete_, Scancode.delete_, Keymod.lshift, false).consumed
  );
  assert(ui.clipboardText() == "hello");
  assert(comp.displayText() == " world");

  // Shift+Delete with no selection is still consumed (never deletes forward).
  const hrCutEmpty = sendKey(
    Keycode.delete_, Scancode.delete_, Keymod.rshift, false
  );
  assert(hrCutEmpty.consumed && !hrCutEmpty.requestUpdateView);
  assert(comp.displayText() == " world");
  assert(ui.clipboardText() == "hello");

  // Shift+Insert pastes clipboard.
  assert(
    sendKey(Keycode.insert, Scancode.insert, Keymod.lshift, false).consumed
  );
  assert(comp.displayText() == "hello world");

  // Empty clipboard Paste is consumed as a no-op.
  ui.clipboardText("");
  const hrPasteEmpty = sendKey(Keycode.v, Scancode.v, Keymod.lctrl, false);
  assert(hrPasteEmpty.consumed && !hrPasteEmpty.requestUpdateView);
  assert(comp.displayText() == "hello world");

  // Inside a modal dialog, clipboard shortcuts work on the dialog TextInput
  // and ignore a background TextInput.
  import yguilib.widget.input_components : Focus;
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

  // Background input is out of scope while dialogLayer is open.
  comp.draft.resetWithText("hello world", 5, 0);
  assert(!sendKey(Keycode.c, Scancode.c, Keymod.lctrl, false).consumed);
  assert(ui.clipboardText() == "");

  // Focused dialog input handles clipboard shortcuts (including Shift+Delete
  // through full capture pipeline before TextEditSystem).
  startFocusSession(ui, dlgInput);
  auto dlgComp = dlgInput.components.textEdit;
  dlgComp.draft.resetWithText("modal text", 5, 0);
  assert(ui.systemPipeline.handleCaptureEvent(
    makeKeyDown(Keycode.delete_, Scancode.delete_, Keymod.lshift, false),
    null
  ).consumed);
  assert(ui.clipboardText() == "modal");
  assert(dlgComp.displayText() == " text");
  assert(ui.systemPipeline.handleCaptureEvent(
    makeKeyDown(Keycode.v, Scancode.v, Keymod.lctrl, false),
    null
  ).consumed);
  assert(dlgComp.displayText() == "modal text");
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
  assert(menu.rootWidget().parent is layer);

  // Left click internal event is consumed without opening the menu.
  assert(ctrl.handleEvent(makeMouseDownViewEv(ui, input, 1, 20, 20)).consume);
  assert(!menu.isOpen());

  // Right click with no selection and empty clipboard: all 3 items disabled.
  assert(ctrl.handleEvent(makeMouseDownViewEv(ui, input, 3, 25, 25)).consume);
  assert(ui.focusedWidget() is input);
  assert(menu.isOpen());
  assert(!menu.itemEnabled(cutMenuIndex));
  assert(!menu.itemEnabled(copyMenuIndex));
  assert(!menu.itemEnabled(pasteMenuIndex));
  menu.close();

  // Select "bcd" (1..4) and right-click: Cut & Copy enabled, Paste disabled.
  startFocusSession(ui, input);
  auto comp = input.components.textEdit;
  comp.draft.resetWithText("abcdef", 4, 1);
  assert(ctrl.handleEvent(makeMouseDownViewEv(ui, input, 3, 25, 25)).consume);
  assert(menu.isOpen());
  assert(menu.itemEnabled(cutMenuIndex));
  assert(menu.itemEnabled(copyMenuIndex));
  assert(!menu.itemEnabled(pasteMenuIndex));

  // Activate Copy via menu action event.
  auto copyEv = ViewAppEventBuilder(
    ui.events().set!TextInputEvents().menuAction)
    .widget(menu.rootWidget())
    .viewWidget(menu.rootWidget())
    .payload(MenuItem(copyMenuIndex))
    .build();
  assert(ctrl.handleEvent(copyEv).consume);
  assert(ui.clipboardText() == "bcd");
  assert(comp.displayText() == "abcdef");
  menu.close();

  // Right-click again: now Paste is enabled too; activate Cut.
  assert(ctrl.handleEvent(makeMouseDownViewEv(ui, input, 3, 25, 25)).consume);
  assert(menu.itemEnabled(pasteMenuIndex));
  auto cutEv = ViewAppEventBuilder(ui.events().set!TextInputEvents().menuAction)
    .widget(menu.rootWidget())
    .viewWidget(menu.rootWidget())
    .payload(MenuItem(cutMenuIndex))
    .build();
  assert(ctrl.handleEvent(cutEv).consume);
  assert(ui.clipboardText() == "bcd");
  assert(comp.displayText() == "aef");
  menu.close();

  // Right-click and activate Paste (re-inserts "bcd" at index 1).
  assert(ctrl.handleEvent(makeMouseDownViewEv(ui, input, 3, 25, 25)).consume);
  auto pasteEv = ViewAppEventBuilder(
    ui.events().set!TextInputEvents().menuAction)
    .widget(menu.rootWidget())
    .viewWidget(menu.rootWidget())
    .payload(MenuItem(pasteMenuIndex))
    .build();
  assert(ctrl.handleEvent(pasteEv).consume);
  assert(comp.displayText() == "abcdef");
  assert(ui.focusedWidget() is input);

  // Releasing the target while menu is open closes the menu cleanly.
  assert(menu.isOpen());
  ui.releaseWidget(input);
  assert(!menu.isOpen());

  // Releasing the menu layer detaches it from the view.
  auto view = findWidgetView!TextInputWidgetView(ui, textInputWidgetViewName);
  assert(view.contextMenu() is menu);
  ui.releaseWidget(menu.rootWidget());
  assert(view.contextMenu() is null);
}
