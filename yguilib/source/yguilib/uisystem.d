module yguilib.uisystem;
import yguilib.controller : Controller;
import yguilib.events : AppEvent;
import yguilib.widget : Widget, WidgetUiRole;
import yguilib.widget.widget_view : WidgetViewController, WidgetView;
import yguilib.widget.system : WidgetSystem, WidgetSystemHost;
import yguilib.window : Window;
import yguilib.object_registry : ObjectRegistry;

interface UiRegistry {
  @property ObjectRegistry!WidgetViewController widgetViewControllers();
  @property ObjectRegistry!WidgetView widgetViews();
}

interface ControllerStack {
  void popController();
  void pushController(Controller c);
  void pushModalController(Controller c);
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
interface UiSystem : ControllerStack, WidgetSystemHost, FocusControl,
  ClipboardControl, WidgetSystemControl, UiRegistry {
  /// May return null in headless mode.
  @property Window mainWindow();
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
   * (`yguilib.widget.text_edit_comp.TextEditComponent`). Controllers with
   * global single-key shortcuts skip them while it is true; key and text
   * events still reach the text edit through the normal pipeline.
   * Main-thread only.
   */
  bool textInputActive();

  /// Returns a JSON string with debugging info (controller stack, registered
  /// views and view controllers, main window and root widget name/uId) in the
  /// `{type, fields}` schema. Main-thread only; reads UI state without
  /// locking.
  string dumpInfo();

  /**
   * Returns the live shared layer widget registered for `role`, or null
   * when none is registered (or it was released). `role` must not be
   * `WidgetUiRole.regular`. Layers are created with the builders in
   * `yguilib.controls.ui_layers`. Main-thread only.
   */
  Widget layerWidget(WidgetUiRole role);

  /**
   * Registers `w` as the shared layer for `w.role`. Asserts that the role is
   * not `regular` and that no other live widget holds it. The entry is
   * dropped when `w` is released. Main-thread only.
   */
  void registerLayerWidget(Widget w);

  /// Returns the shared modal dialog layer, or null when none exists.
  final Widget dialogLayer() {
    return layerWidget(WidgetUiRole.dialogLayer);
  }

  /// Returns the shared popup menu layer, or null when none exists.
  final Widget popupMenuLayer() {
    return layerWidget(WidgetUiRole.popupMenuLayer);
  }
}

/// Creates a headless `UiSystem` instance (with no main window) for
/// unit tests and offscreen use.
UiSystem makeHeadlessUiSystem() {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  return new UiSystemImpl(null);
}
