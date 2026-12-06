module yguilib.uisystem;
import yguilib.controller : Controller;
import yguilib.commands : CommandRegistry;
import yguilib.events : AppEvent;
import yguilib.events.event_id : EventRegistry;
import yguilib.widget : Widget;
import yguilib.widget.widget_view : WidgetViewController, WidgetView;
import yguilib.widget.system : WidgetSystem, WidgetSystemHost;
import yguilib.window : Window;
import yguilib.object_registry : ObjectRegistry;

interface UiRegistry {
  @property ObjectRegistry!WidgetViewController widgetViewControllers();
  @property ObjectRegistry!WidgetView widgetViews();
}

/**
 * Ordered list of event handlers, newest first: discrete events go to the
 * newest controller first and stop at the first that consumes them. Not a
 * modal stack: modality comes from the dialog layer (see
 * `UiSystem.modalActive` and `Controller.inputUnderModal`).
 */
interface ControllerList {
  /// Removes the newest controller (no-op when the list is empty).
  void popController();
  /// Adds `c` as the newest controller; `c` must not be in the list.
  void pushController(Controller c);
}

/**
 * Explicit keyboard focus control. The focus tree comes from the widget
 * tree (`Focus` components); see `yguilib.widget.input_components.Focus`.
 * Main-thread only.
 */
interface FocusControl {
  /// Focuses `w` (shown as focus-visible). A no-op (with a trace log) when
  /// `w` is not focusable in the current scope.
  void focusWidget(Widget w);
  /// Focuses the remembered (else the first) member of the group whose root
  /// has `Focus.focusGroupName == name`. Returns false if no such group is
  /// found in the current scope or it has no focusable members.
  bool focusGroupWithName(string name);
  /// Returns the focused widget, or null when none is focused.
  Widget focusedWidget();
  /// True when focus was reached by keyboard or API, false after mouse focus
  /// or when nothing is focused.
  bool focusVisible();
  /// Removes focus from the focused widget (no-op when none).
  void clearFocus();
}

/**
 * System text clipboard. Headless (no main window) systems use an
 * in-process clipboard. Main-thread only.
 */
interface ClipboardControl {
  /// Puts UTF-8 `text` on the system clipboard; empty text clears it.
  void clipboardText(string text);
  /// Returns the clipboard text, or null when it is empty or not text.
  string clipboardText();
}

interface EventControl {
  void sendAppEvent(AppEvent ev);
}

/// Interface for registering and querying WidgetSystems on UiSystem.
interface WidgetSystemControl {
  void registerWidgetSystem(WidgetSystem system);
  void unregisterWidgetSystem(WidgetSystem system);
  /// May return null if no system of type `T` is registered.
  T findWidgetSystem(T : WidgetSystem)() {
    return cast(T) findWidgetSystemByType(typeid(T));
  }

protected:
  /// May return null if no system matching `type` is registered.
  WidgetSystem findWidgetSystemByType(TypeInfo_Class type);
}

/// Manages Controllers, Messaging, Windows, and WidgetSystems.
interface UiSystem : ControllerList, WidgetSystemHost, FocusControl,
  ClipboardControl, WidgetSystemControl, UiRegistry {
  /// May return null in headless mode.
  @property Window mainWindow();

  /// Returns this instance's event registry (never null). It exists before
  /// any widget system is registered, so systems can register their event
  /// sets in their constructors. Main-thread only.
  EventRegistry events();

  /// Returns this instance's command registry (never null): named commands,
  /// key bindings, labels and shortcut text. Main-thread only.
  CommandRegistry commands();

  void mainEventLoop();
  uint nextWidgetId();
  Widget makeWidget();
  void releaseWidget(Widget w);
  @property void eventStatsEnabled(bool enabled);
  @property bool eventStatsEnabled() const;
  bool isFullscreen() const;
  void fullscreen(bool enabled);

  /**
   * Requests a PNG screenshot of the main window saved to `path` after the
   * next render (before the buffer swap), and ensures that render happens
   * even when the UI is idle. Main-thread only; a no-op without a main
   * window.
   */
  void requestScreenshot(string path);

  /**
   * True while the focused widget is an enabled text edit
   * (`yguilib.widget.text_edit_comp.TextEditComponent`). While it is true
   * the text edit captures text, IME and plain keys before controllers
   * (capture pass), so 1-key shortcuts need no check of their own.
   * Main-thread only.
   */
  bool textInputActive();

  /**
   * True while the modal dialog layer (`dialogLayer()`, an input-enabled
   * `Focus.modalRoot`) is shown, i.e. a dialog is open. While it is true,
   * input events (keyboard, text, mouse, wheel) skip controllers whose
   * `Controller.inputUnderModal` is false (the modal barrier). Main-thread
   * only.
   */
  bool modalActive();

  /// Returns a JSON string with debugging info (controller stack, registered
  /// views and view controllers, main window and root widget name/uId) in the
  /// `{type, fields}` schema. Main-thread only; reads UI state without
  /// locking.
  string dumpInfo();

  /**
   * Returns the live shared layer widget registered for the layer
   * component type `comp`, or null when none is registered (or it was
   * released). Layers are created with the builders in
   * `yguilib.controls.ui_layers` and `yguilib.controls.tooltip`.
   * Main-thread only.
   */
  Widget layerWidgetFromType(TypeInfo_Class comp);

  /**
   * Registers `w` as the shared per-window layer for the layer component
   * type `comp` (e.g. `DialogLayerComponent`), which `w` must carry. A
   * widget registered as a layer is the single live layer for that
   * component type: asserts that no other live widget holds it. The entry
   * is dropped when `w` is released. Main-thread only.
   */
  void registerLayerWidgetWithType(Widget w, TypeInfo_Class comp);

  /// Returns the live shared layer widget carrying the layer component `C`,
  /// or null when none exists. Main-thread only.
  final Widget layerWidget(C)() {
    return layerWidgetFromType(typeid(C));
  }

  /// Registers `w`, which must carry the layer component `C`, as the single
  /// live layer for `C` (see `registerLayerWidgetWithType`).
  final void registerLayerWidget(C)(Widget w) {
    assert(w !is null);
    assert(w.components.find!C() !is null,
      "a layer widget must carry its layer component");
    registerLayerWidgetWithType(w, typeid(C));
  }

  /**
   * Returns the shared modal dialog layer (`DialogLayerComponent`), or null
   * when none exists. It doubles as the dialogs' backdrop (recommended
   * semitransparent dim); a backdrop click may cancel the top dialog. Only
   * one dialog is interactive at a time.
   */
  final Widget dialogLayer() {
    import yguilib.widget.dialog_layer_comp : DialogLayerComponent;
    return layerWidget!DialogLayerComponent();
  }

  /**
   * Returns the shared popup menu layer (`PopupMenuLayerComponent`), or
   * null when none exists. A click on the layer outside a menu panel closes
   * the menu; its backdrop is usually transparent.
   */
  final Widget popupMenuLayer() {
    import yguilib.widget.popup_menu_comp : PopupMenuLayerComponent;
    return layerWidget!PopupMenuLayerComponent();
  }

  /// Returns the shared tooltip layer (`TooltipLayerComponent`), or null
  /// when none exists.
  final Widget tooltipLayer() {
    import yguilib.widget.tooltip_comp : TooltipLayerComponent;
    return layerWidget!TooltipLayerComponent();
  }
}

/// Creates a headless `UiSystem` instance (with no main window) for
/// unit tests and offscreen use.
UiSystem makeHeadlessUiSystem() {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  return new UiSystemImpl(null);
}
