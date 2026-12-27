module yguilib.uisystem;
import yguilib.controller : Controller;
import yguilib.commands.context : InputContext, InputMode, InputStateModel;
import yguilib.commands.registry : CommandRegistry;
import yguilib.events.event_id : EventRegistry;
import yguilib.model_registry : ModelRegistry;
import yguilib.settings : UiSettingsModel;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_view : WidgetViewController, WidgetView;
import yguilib.widgets.system : WidgetSystem, WidgetSystemHost;
import yguilib.window : SystemCursor, Window, WindowMetricsModel;
import yguilib.object_registry : ObjectRegistry;

interface UiRegistry {
  ObjectRegistry!WidgetViewController getWidgetViewControllers();
  ObjectRegistry!WidgetView getWidgetViews();
}

/**
 * Explicit keyboard focus control. The focus tree comes from the widget
 * tree (`Focus` components); see `yguilib.widgets.input_comp.Focus`.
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
  Widget getFocusedWidget();
  /// True when focus was reached by keyboard or API, false after mouse focus
  /// or when nothing is focused.
  bool getFocusVisible();
  /// Removes focus from the focused widget (no-op when none).
  void clearFocus();
}

/// Manages Controllers, Messaging, Windows, and WidgetSystems.
interface UiSystem : WidgetSystemHost {
  /**
   * Controllers form an ordered list of event handlers, newest first:
   * discrete events go to the newest controller first and stop at the
   * first that consumes them. Not a modal stack: modality comes from
   * blocking input contexts (e.g. `dialogInputContext` pushed by the
   * dialog layer; see `hasBlockingInputContext()`).
   *
   * Removes the newest controller (no-op when the list is empty; equivalent
   * to `removeController` on the top entry).
   */
  void popController();
  /**
   * Removes `c` from the controller list regardless of position, cancelling
   * its timers, frame requests, owned models, and `ModelStore`
   * subscriptions, and invoking `c.onPop()`. Returns `false` if `c` is not
   * currently in the list.
   */
  bool removeController(Controller c);
  /// Adds `c` as the newest controller; `c` must not be in the list.
  void pushController(Controller c);

  /// Registers `system` with the widget pipeline.
  void registerWidgetSystem(WidgetSystem system);
  /// Unregisters `system` from the widget pipeline.
  void unregisterWidgetSystem(WidgetSystem system);
  /// May return null if no system of type `T` is registered.
  final T findWidgetSystem(T : WidgetSystem)() {
    return cast(T) findWidgetSystemByType(typeid(T));
  }

  /// May return null in headless mode.
  Window getMainWindow();

  /// Returns this instance's event registry (never null). It exists before
  /// any widget system is registered, so systems can register their event
  /// sets in their constructors. Main-thread only.
  EventRegistry getEvents();

  /// Returns this instance's registry of model types (never null), used to
  /// declare the models a composite widget accepts. Main-thread only.
  ModelRegistry getModels();

  /// Returns this instance's command registry (never null): named commands,
  /// key bindings, labels and shortcut text. Main-thread only.
  CommandRegistry getCommands();

  /// Returns this instance's global UI behavior settings (never null).
  /// Main-thread only.
  UiSettingsModel getSettings();

  /// Returns the system-owned `InputStateModel` (never null).
  /// Main-thread only.
  InputStateModel getInputState();

  /// Returns the system-owned `WindowMetricsModel` (never null).
  /// Main-thread only.
  WindowMetricsModel getWindowMetrics();

  /// Stops the main event loop immediately after the current callback
  /// returns, skipping remaining callbacks in this step. Main-thread only.
  void requestQuit();

  /// Pushes an input context onto the context stack. Asserts `name` is
  /// non-empty and not `globalInputContext`. Releases held key bindings
  /// whose context becomes inactive. Main-thread only.
  void pushInputContext(string name, bool blocksLower);
  /// Pops the topmost input context matching `name`; returns false if not
  /// found or if it is the base `mainInputContext`. Releases held key
  /// bindings whose context becomes inactive. Main-thread only.
  bool popInputContext(string name);
  /// True if `name` is `globalInputContext` or present on the context stack.
  bool hasInputContext(string name) const;
  /// True if any entry on the input context stack has `blocksLower == true`.
  bool hasBlockingInputContext() const;
  /// Returns the input context stack entries from bottom to top.
  const(InputContext)[] getInputContexts() const;
  /// Returns the coarse classification of the current UI input mode.
  InputMode getInputMode();

  void mainEventLoop();
  uint nextWidgetId();
  Widget makeWidget();
  void releaseWidget(Widget w);
  bool isFullscreen() const;
  void setFullscreen(bool enabled);

  /// Updates the main window title (a no-op when headless).
  void setWindowTitle(string title);

  /// Sets the active OS system mouse cursor (recorded in headless mode).
  void setSystemCursor(SystemCursor cursor);

  /// Returns the active OS system mouse cursor.
  SystemCursor getSystemCursor() const;

  /// Physical pixels per logical unit of the main window (1.0 headless).
  float getPixelScaling() const;

  /**
   * Requests a PNG screenshot of the main window saved to `path` after the
   * next render (before the buffer swap), and ensures that render happens
   * even when the UI is idle. Main-thread only; a no-op without a main
   * window.
   */
  void requestScreenshot(string path);

  /**
   * True while the focused widget is an enabled text edit
   * (`yguilib.widgets.text_edit_comp.TextEditComponent`). While it is true
   * the text edit captures text, IME and plain keys before controllers
   * (capture pass), so 1-key shortcuts need no check of their own.
   * Main-thread only.
   */
  bool getTextInputActive();

  /// Returns a JSON string with debugging info (controller stack, registered
  /// views and view controllers, main window and root widget name/uId) in the
  /// `{type, fields}` schema. Main-thread only; reads UI state without
  /// locking.
  string dumpInfo();

  /// Returns the live shared layer widget carrying the layer component `C`,
  /// or null when none exists. Layers are created with the builders in
  /// `yguilib.controls.ui_layers` and `yguilib.controls.tooltip`.
  /// Main-thread only.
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
  final Widget getDialogLayer() {
    import yguilib.widgets.dialog_layer_comp : DialogLayerComponent;
    return layerWidget!DialogLayerComponent();
  }

  /**
   * Returns the shared popup menu layer (`PopupMenuLayerComponent`), or
   * null when none exists. A click on the layer outside a menu panel closes
   * the menu; its backdrop is usually transparent.
   */
  final Widget getPopupMenuLayer() {
    import yguilib.widgets.popup_menu_comp : PopupMenuLayerComponent;
    return layerWidget!PopupMenuLayerComponent();
  }

  /// Returns the shared tooltip layer (`TooltipLayerComponent`), or null
  /// when none exists.
  final Widget getTooltipLayer() {
    import yguilib.widgets.tooltip_comp : TooltipLayerComponent;
    return layerWidget!TooltipLayerComponent();
  }

protected:
  /// May return null if no system matching `type` is registered.
  WidgetSystem findWidgetSystemByType(TypeInfo_Class type);

  /// Returns the live shared layer widget registered for the layer
  /// component type `comp`, or null when none is registered (or it was
  /// released). Use `layerWidget!C`. Main-thread only.
  Widget layerWidgetFromType(TypeInfo_Class comp);

  /**
   * Registers `w` as the shared per-window layer for the layer component
   * type `comp` (e.g. `DialogLayerComponent`), which `w` must carry. A
   * widget registered as a layer is the single live layer for that
   * component type: asserts that no other live widget holds it. The entry
   * is dropped when `w` is released. Use `registerLayerWidget!C`.
   * Main-thread only.
   */
  void registerLayerWidgetWithType(Widget w, TypeInfo_Class comp);
}

/**
 * Returns the built-in `WidgetSystem` of `KeyEvents` components in `ui`. Lets
 * tests drive its passes with their own `WidgetSystemContext`.
 */
WidgetSystem keyEventsSystem(UiSystem ui) {
  import yguilib.widgets.internal.key_events_system : KeyEventsSystem;

  assert(ui !is null, "ui must not be null");
  return ui.findWidgetSystem!KeyEventsSystem();
}

version (unittest) {
  /**
   * Handles the queued events of a headless `ui` (from `makeHeadlessUiSystem`)
   * with the steps of the event loop, without rendering. For unit tests.
   * Zero-arg template so external test targets instantiate it directly
   * against non-unittest `libyguilib.a`.
   */
  void runQueuedEvents()(UiSystem ui) {
    import yguilib.internal.uisystem_impl : UiSystemImpl;

    auto impl = cast(UiSystemImpl) ui;
    assert(impl !is null, "ui must be a UiSystemImpl");
    impl.runQueuedSteps();
  }
}

/// Creates a headless `UiSystem` instance (with no main window) for
/// unit tests and offscreen use.
UiSystem makeHeadlessUiSystem() {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  return new UiSystemImpl(null);
}
