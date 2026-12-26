module yguilib.events.app_event;

import yguilib.events.event_id : EventId;
import yguilib.events.gamepad : GamepadAxis, GamepadButton;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.events.payload : ViewPayload;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.system : WidgetSystem;

/// Current and up the stack controllers decide what events are consumed,
/// which propagated up the controller stack.
struct AppEvent {
  enum Kind {
    /// Triggers a Phase 2 Controller.update() model-sync pass.
    update,
    /// User defined global events.
    user,
    /// Events that are produced by uisystem controls.
    view,
    /// Window close requested.
    windowClose,
    /// Window size changed.
    windowResized,
    /// Window damaged or exposed.
    windowExposed,
    /// Window DPI or display scale factor changed.
    windowDisplayScaleChanged,
    /// Mouse cursor entered window bounds.
    windowMouseEnter,
    /// Mouse cursor left window bounds.
    windowMouseLeave,
    /// Window entered fullscreen mode.
    windowEnterFullscreen,
    /// Window left fullscreen mode.
    windowLeaveFullscreen,
    /// Window lost keyboard focus.
    windowFocusLost,
    /// Synthetic window redraw trigger.
    windowRedraw,
    /// Mouse moved within window bounds.
    mouseMotion,
    /// Mouse button pressed.
    mouseButtonDown,
    /// Mouse button released.
    mouseButtonUp,
    /// Mouse wheel scrolled.
    mouseWheel,
    /// Two-finger pinch on a touchscreen or a touchpad.
    pinch,
    /// Keyboard key pressed.
    keyDown,
    /// Keyboard key released.
    keyUp,
    /// Candidate text editing in progress (IME).
    textEditing,
    /// Text input entered.
    textInput,
    /// Gamepad device connected.
    gamepadAdded,
    /// Gamepad device disconnected.
    gamepadRemoved,
    /// Gamepad button pressed.
    gamepadButtonDown,
    /// Gamepad button released.
    gamepadButtonUp,
    /// Gamepad axis moved.
    gamepadAxisMotion,
    /// Application quit requested.
    appQuit,
    /// Internal event for one WidgetSystem (see `SystemData.target`).
    /// Routed directly to that system by the main loop; never seen by
    /// controllers.
    widgetSystem,
  }

  bool isWindowEvent() const nothrow @safe {
    return isWindowKind(fKind);
  }

  bool isWindowRedrawEvent() const nothrow @safe {
    return isWindowRedrawKind(fKind);
  }

  bool isKeyboardEvent() const nothrow @safe {
    switch (fKind) {
      case Kind.keyDown, Kind.keyUp, Kind.textEditing, Kind.textInput:
        return true;
      default:
        return false;
    }
  }

  bool isMouseEvent() const nothrow @safe {
    switch (fKind) {
      case Kind.mouseMotion, Kind.mouseButtonDown, Kind.mouseButtonUp,
        Kind.mouseWheel, Kind.pinch:
        return true;
      default:
        return false;
    }
  }

  bool isGamepadEvent() const nothrow @safe {
    switch (fKind) {
      case Kind.gamepadAdded, Kind.gamepadRemoved, Kind.gamepadButtonDown,
        Kind.gamepadButtonUp, Kind.gamepadAxisMotion:
        return true;
      default:
        return false;
    }
  }

  /// Window event payload.
  struct WindowData {
    /// SDL window ID (0 for all/any window).
    /// Valid when: window events.
    uint windowId = 0;

    /// New pixel width of the window.
    /// Valid when: Kind.windowResized, Kind.windowExposed,
    /// Kind.windowDisplayScaleChanged, Kind.windowEnterFullscreen,
    /// or Kind.windowLeaveFullscreen.
    int width = 0;

    /// New pixel height of the window.
    /// Valid when: Kind.windowResized, Kind.windowExposed,
    /// Kind.windowDisplayScaleChanged, Kind.windowEnterFullscreen,
    /// or Kind.windowLeaveFullscreen.
    int height = 0;

    /// Display scaling factor (e.g. 1.0, 2.0).
    /// Valid when: Kind.windowResized, Kind.windowExposed,
    /// Kind.windowDisplayScaleChanged, Kind.windowEnterFullscreen,
    /// or Kind.windowLeaveFullscreen.
    float scale = 1.0f;
  }

  /// Mouse event payload.
  struct MouseData {
    /// SDL window ID.
    /// Valid when: Kind.mouseMotion, Kind.mouseButtonDown,
    /// or Kind.mouseButtonUp.
    uint windowId = 0;

    /// Window-relative mouse X coordinate.
    /// Valid when: Kind.mouseMotion, Kind.mouseButtonDown,
    /// or Kind.mouseButtonUp.
    float x = 0.0f;

    /// Window-relative mouse Y coordinate.
    /// Valid when: Kind.mouseMotion, Kind.mouseButtonDown,
    /// or Kind.mouseButtonUp.
    float y = 0.0f;

    /// Bitmask of currently pressed mouse buttons (SDL_MouseButtonFlags).
    /// Valid when: Kind.mouseMotion (0 for button events).
    uint state = 0;

    /// Relative X motion since last mouse event.
    /// Valid when: Kind.mouseMotion.
    float xrel = 0.0f;

    /// Relative Y motion since last mouse event.
    /// Valid when: Kind.mouseMotion.
    float yrel = 0.0f;

    /// Mouse button index (1=left, 2=middle, 3=right, ...).
    /// Valid when: Kind.mouseButtonDown or Kind.mouseButtonUp.
    ubyte button = 0;

    /// True when the button is pressed (down), false when released.
    /// Valid when: Kind.mouseButtonDown or Kind.mouseButtonUp.
    bool down = false;

    /// Number of clicks (1=single, 2=double, ...).
    /// Valid when: Kind.mouseButtonDown or Kind.mouseButtonUp.
    ubyte clicks = 0;

  private:
    ubyte padding = 0;
  }

  /// Mouse wheel event payload.
  struct WheelData {
    /// SDL window ID.
    /// Valid when: Kind.mouseWheel.
    uint windowId = 0;

    /// Horizontal scroll delta (positive = right).
    /// Valid when: Kind.mouseWheel.
    float x = 0.0f;

    /// Vertical scroll delta (positive = up in natural direction).
    /// Valid when: Kind.mouseWheel.
    float y = 0.0f;

    /// Mouse cursor X position at scroll time.
    /// Valid when: Kind.mouseWheel.
    float mouseX = 0.0f;

    /// Mouse cursor Y position at scroll time.
    /// Valid when: Kind.mouseWheel.
    float mouseY = 0.0f;

    /// Scroll direction: 1=normal, -1=flipped/natural.
    /// Valid when: Kind.mouseWheel.
    int direction = 0;

    /// Raw integer horizontal scroll (platform-specific).
    /// Valid when: Kind.mouseWheel.
    int integerX = 0;

    /// Raw integer vertical scroll (platform-specific).
    /// Valid when: Kind.mouseWheel.
    int integerY = 0;
  }

  /// Pinch event payload.
  /// Valid when: Kind.pinch.
  struct PinchData {
    /// SDL window ID.
    uint windowId = 0;
    /// Scale ratio since the previous pinch event; > 1 zooms in.
    float scale = 1.0f;
    /// Window-relative centroid of the fingers (with `hasPosition`).
    float x = 0.0f;
    /// ditto
    float y = 0.0f;
    /// False for touchpad pinches, which are reported without a position.
    bool hasPosition = false;
    /// Centroid motion since the previous pinch event.
    float dx = 0.0f;
    /// ditto
    float dy = 0.0f;
  }

  /// Keyboard event payload.
  struct KeyData {
    /// SDL window ID.
    /// Valid when: Kind.keyDown or Kind.keyUp.
    uint windowId = 0;

    /// Layout-dependent virtual key code, without the modifiers applied. In
    /// a non-Latin layout SDL reports the Latin letter of the key.
    /// Valid when: Kind.keyDown or Kind.keyUp.
    Keycode key;

    /// Layout-independent hardware scan code.
    /// Valid when: Kind.keyDown or Kind.keyUp.
    Scancode scancode;

    /// Modifier bitmask (Shift, Ctrl, Alt, Gui).
    /// Valid when: Kind.keyDown or Kind.keyUp.
    ushort mod = 0;

    /// True if key down was triggered by automatic keyboard repeat.
    /// Valid when: Kind.keyDown.
    bool repeat = false;

    /// Key code in the actual layout, non-Latin ones too, with `mod` applied:
    /// the code point of the character for a printable key.
    /// `Keycode.unknown` in an event not made from an SDL one.
    /// Valid when: Kind.keyDown or Kind.keyUp.
    Keycode typedKey;
  }

  /// Text input and IME composition payload.
  struct TextData {
    /// SDL window ID.
    /// Valid when: Kind.textEditing or Kind.textInput.
    uint windowId = 0;

    /// UTF-8 entered text or IME composition candidate.
    /// Valid when: Kind.textEditing or Kind.textInput.
    string text = null;

    /// Start position of composition selection.
    /// Valid when: Kind.textEditing.
    int editStart = 0;

    /// Length of composition selection.
    /// Valid when: Kind.textEditing.
    int editLength = 0;
  }

  /// Gamepad device connection payload.
  struct GamepadDeviceData {
    /// SDL gamepad instance ID.
    /// Valid when: Kind.gamepadAdded or Kind.gamepadRemoved.
    uint gamepadId = 0;
  }

  /// Gamepad button payload.
  struct GamepadButtonData {
    /// SDL gamepad instance ID.
    /// Valid when: Kind.gamepadButtonDown or Kind.gamepadButtonUp.
    uint gamepadId = 0;

    /// Gamepad button identifier.
    /// Valid when: Kind.gamepadButtonDown or Kind.gamepadButtonUp.
    GamepadButton button = GamepadButton.invalid;

    /// True when the button is pressed, false when released.
    /// Valid when: Kind.gamepadButtonDown or Kind.gamepadButtonUp.
    bool down = false;
  }

  /// Gamepad axis motion payload.
  struct GamepadAxisData {
    /// SDL gamepad instance ID.
    /// Valid when: Kind.gamepadAxisMotion.
    uint gamepadId = 0;

    /// Gamepad axis identifier.
    /// Valid when: Kind.gamepadAxisMotion.
    GamepadAxis axis = GamepadAxis.invalid;

    /// Raw signed 16-bit axis value (`short.min..short.max`).
    /// Valid when: Kind.gamepadAxisMotion.
    short value = 0;

    /// Normalized axis value in `-1.0f..1.0f`.
    /// Valid when: Kind.gamepadAxisMotion.
    float normalized = 0.0f;
  }

  /// User custom event payload.
  struct UserData {
    /// Registered custom event identifier.
    /// Valid when: Kind.user.
    EventId id;

    /// Typed custom user payload.
    /// Valid when: Kind.user.
    ViewPayload payload;
  }

  /// View event payload.
  struct ViewData {
    /// Registered id of the view action.
    EventId id;
    /// Originating widget. Allowed to be null.
    Widget widget;
    /// Nearest view widget ancestor. Allowed to be null.
    Widget viewWidget;
    /// Typed inline payload.
    ViewPayload payload;
  }

  /// WidgetSystem event payload.
  struct SystemData {
    /// System that posted the event and receives it. Never null.
    /// Valid when: Kind.widgetSystem.
    WidgetSystem target;
    /// Widget the event refers to. Allowed to be null.
    /// Valid when: Kind.widgetSystem.
    Widget widget;
    /// System-defined event code.
    /// Valid when: Kind.widgetSystem.
    uint code;
  }

  /// Event type discriminator. Valid for all events.
  Kind getKind() const nothrow @safe {
    return fKind;
  }

  /// Do not push event if there's already the same in the queue
  bool getNoRepeat() inout {
    return fnoRepeat;
  }

  /// Window event details.
  /// Valid when: Kind.windowClose, Kind.windowResized, Kind.windowExposed,
  /// Kind.windowDisplayScaleChanged, Kind.windowMouseEnter,
  /// Kind.windowMouseLeave, Kind.windowEnterFullscreen,
  /// Kind.windowLeaveFullscreen, Kind.windowFocusLost, or Kind.windowRedraw.
  ref inout(WindowData) getWindow() inout {
    assert(isWindowEvent(), "AppEvent.window accessed for wrong Kind");
    return payload.window;
  }

  /// Mouse event details.
  /// Valid when: Kind.mouseMotion, Kind.mouseButtonDown,
  /// or Kind.mouseButtonUp.
  ref inout(MouseData) getMouse() inout {
    assert(
      isMousePointerKind(fKind),
      "AppEvent.mouse accessed for wrong Kind"
    );
    return payload.mouse;
  }

  /// Mouse wheel event details.
  /// Valid when: Kind.mouseWheel.
  ref inout(WheelData) getWheel() inout {
    assert(
      getKind() == Kind.mouseWheel,
      "AppEvent.wheel accessed for wrong Kind"
    );
    return payload.wheel;
  }

  /// Pinch event details.
  /// Valid when: Kind.pinch.
  ref inout(PinchData) getPinch() inout {
    assert(getKind() == Kind.pinch, "AppEvent.pinch accessed for wrong Kind");
    return payload.pinch;
  }

  /// Keyboard event details.
  /// Valid when: Kind.keyDown or Kind.keyUp.
  ref inout(KeyData) getKeyData() inout {
    assert(
      getKind() == Kind.keyDown || getKind() == Kind.keyUp,
      "AppEvent.keyData accessed for wrong Kind"
    );
    return payload.keyData;
  }

  /// Text editing and input details.
  /// Valid when: Kind.textEditing or Kind.textInput.
  ref inout(TextData) getTextData() inout {
    assert(
      getKind() == Kind.textEditing || getKind() == Kind.textInput,
      "AppEvent.textData accessed for wrong Kind"
    );
    return payload.textData;
  }

  /// Gamepad device connection details.
  /// Valid when: Kind.gamepadAdded or Kind.gamepadRemoved.
  ref inout(GamepadDeviceData) getGamepadDevice() inout {
    assert(
      getKind() == Kind.gamepadAdded || getKind() == Kind.gamepadRemoved,
      "AppEvent.gamepadDevice accessed for wrong Kind"
    );
    return payload.gamepadDevice;
  }

  /// Gamepad button details.
  /// Valid when: Kind.gamepadButtonDown or Kind.gamepadButtonUp.
  ref inout(GamepadButtonData) getGamepadButton() inout {
    assert(
      getKind() == Kind.gamepadButtonDown || getKind() == Kind.gamepadButtonUp,
      "AppEvent.gamepadButton accessed for wrong Kind"
    );
    return payload.gamepadButton;
  }

  /// Gamepad axis motion details.
  /// Valid when: Kind.gamepadAxisMotion.
  ref inout(GamepadAxisData) getGamepadAxis() inout {
    assert(
      getKind() == Kind.gamepadAxisMotion,
      "AppEvent.gamepadAxis accessed for wrong Kind"
    );
    return payload.gamepadAxis;
  }

  /// User event details.
  /// Valid when: Kind.user.
  ref inout(UserData) getUser() inout {
    assert(
      getKind() == Kind.user,
      "AppEvent.user accessed for wrong Kind"
    );
    return payload.user;
  }

  ref inout(ViewData) getView() inout {
    assert(
      getKind() == Kind.view,
      "AppEvent.view accessed for wrong Kind"
    );
    return payload.view;
  }

  /// WidgetSystem event details.
  /// Valid when: Kind.widgetSystem.
  ref inout(SystemData) getSystem() inout {
    assert(
      getKind() == Kind.widgetSystem,
      "AppEvent.system accessed for wrong Kind"
    );
    return payload.system;
  }

  /// Constructs events with kind discriminator.
  this(Kind kind) {
    fKind = kind;
  }

  static AppEvent makeNoRepeat(Kind kind) {
    auto ev = AppEvent(kind);
    ev.fnoRepeat = true;
    return ev;
  }

  /// Constructs a `noRepeat` broadcast update event (Phase 2a `update()`
  /// on all active controllers).
  static AppEvent makeNoRepeatUpdate() {
    return makeNoRepeat(Kind.update);
  }

  /// Constructs window events with WindowData payload.
  static AppEvent windowEvent(Kind kind, WindowData data) {
    assert(isWindowKind(kind));
    auto ev = AppEvent(kind);
    ev.payload.window = data;
    return ev;
  }

  /// Constructs mouse events with MouseData payload.
  static AppEvent mouseEvent(Kind kind, MouseData data) {
    assert(isMousePointerKind(kind));
    auto ev = AppEvent(kind);
    ev.payload.mouse = data;
    return ev;
  }

  /// Constructs mouse wheel events with WheelData payload.
  static AppEvent wheelEvent(WheelData data) {
    auto ev = AppEvent(Kind.mouseWheel);
    ev.payload.wheel = data;
    return ev;
  }

  /// Constructs pinch events with PinchData payload.
  static AppEvent pinchEvent(PinchData data) {
    auto ev = AppEvent(Kind.pinch);
    ev.payload.pinch = data;
    return ev;
  }

  /// Constructs keyboard events with KeyData payload.
  static AppEvent keyEvent(Kind kind, KeyData data) {
    assert(kind == Kind.keyDown || kind == Kind.keyUp);
    auto ev = AppEvent(kind);
    ev.payload.keyData = data;
    return ev;
  }

  /// Constructs text events with TextData payload.
  static AppEvent textEvent(Kind kind, TextData data) {
    assert(kind == Kind.textEditing || kind == Kind.textInput);
    auto ev = AppEvent(kind);
    ev.payload.textData = data;
    return ev;
  }

  /// Constructs gamepad device events with GamepadDeviceData payload.
  static AppEvent gamepadDeviceEvent(Kind kind, GamepadDeviceData data) {
    assert(kind == Kind.gamepadAdded || kind == Kind.gamepadRemoved);
    auto ev = AppEvent(kind);
    ev.payload.gamepadDevice = data;
    return ev;
  }

  /// Constructs gamepad button events with GamepadButtonData payload.
  static AppEvent gamepadButtonEvent(Kind kind, GamepadButtonData data) {
    assert(kind == Kind.gamepadButtonDown || kind == Kind.gamepadButtonUp);
    auto ev = AppEvent(kind);
    ev.payload.gamepadButton = data;
    return ev;
  }

  /// Constructs gamepad axis motion events with GamepadAxisData payload.
  static AppEvent gamepadAxisEvent(GamepadAxisData data) {
    auto ev = AppEvent(Kind.gamepadAxisMotion);
    ev.payload.gamepadAxis = data;
    return ev;
  }

  static AppEvent userEvent(UserData data) {
    auto ev = AppEvent(Kind.user);
    ev.payload.user = data;
    return ev;
  }

  static AppEvent viewEvent(ViewData data) {
    auto ev = AppEvent(Kind.view);
    ev.payload.view = data;
    return ev;
  }

  /// Constructs a WidgetSystem event; `data.target` must not be null.
  static AppEvent widgetSystemEvent(SystemData data) {
    assert(data.target !is null);
    auto ev = AppEvent(Kind.widgetSystem);
    ev.payload.system = data;
    return ev;
  }

package(yguilib):
  bool equalsContent(in AppEvent other) const {
    if (getKind() != other.getKind()) {
      return false;
    }
    final switch (getKind()) {
    case Kind.update:
    case Kind.appQuit:
      return true;
    case Kind.user:
      return payload.user.id == other.payload.user.id &&
        payload.user.payload == other.payload.user.payload;
    case Kind.view:
      return payload.view.id == other.payload.view.id &&
        payload.view.widget is other.payload.view.widget &&
        payload.view.viewWidget is other.payload.view.viewWidget &&
        payload.view.payload == other.payload.view.payload;
    case Kind.windowClose, Kind.windowResized, Kind.windowExposed,
        Kind.windowDisplayScaleChanged, Kind.windowMouseEnter,
        Kind.windowMouseLeave, Kind.windowEnterFullscreen,
        Kind.windowLeaveFullscreen, Kind.windowFocusLost, Kind.windowRedraw:
      return payload.window == other.payload.window;
    case Kind.mouseMotion, Kind.mouseButtonDown, Kind.mouseButtonUp:
      return payload.mouse == other.payload.mouse;
    case Kind.mouseWheel:
      return payload.wheel == other.payload.wheel;
    case Kind.pinch:
      return payload.pinch == other.payload.pinch;
    case Kind.keyDown, Kind.keyUp:
      return payload.keyData == other.payload.keyData;
    case Kind.textEditing, Kind.textInput:
      return payload.textData == other.payload.textData;
    case Kind.gamepadAdded, Kind.gamepadRemoved:
      return payload.gamepadDevice == other.payload.gamepadDevice;
    case Kind.gamepadButtonDown, Kind.gamepadButtonUp:
      return payload.gamepadButton == other.payload.gamepadButton;
    case Kind.gamepadAxisMotion:
      return payload.gamepadAxis == other.payload.gamepadAxis;
    case Kind.widgetSystem:
      return payload.system.target is other.payload.system.target &&
        payload.system.widget is other.payload.system.widget &&
        payload.system.code == other.payload.system.code;
    }
  }

private:
  static bool isWindowKind(Kind k) nothrow @safe {
    switch (k) {
      case Kind.windowClose, Kind.windowMouseEnter, Kind.windowMouseLeave,
        Kind.windowFocusLost:
        return true;
      default:
        return isWindowRedrawKind(k);
    }
  }

  static bool isWindowRedrawKind(Kind k) nothrow @safe {
    switch (k) {
      case Kind.windowDisplayScaleChanged, Kind.windowExposed,
        Kind.windowRedraw, Kind.windowResized,
        Kind.windowEnterFullscreen, Kind.windowLeaveFullscreen:
        return true;
      default:
        return false;
    }
  }

  static bool isMousePointerKind(Kind k) nothrow @safe {
    return k == Kind.mouseMotion ||
      k == Kind.mouseButtonDown ||
      k == Kind.mouseButtonUp;
  }

  /// Compact C-style union storage for event variants.
  union Payload {
    WindowData window;
    MouseData mouse;
    WheelData wheel;
    PinchData pinch;
    KeyData keyData;
    TextData textData;
    GamepadDeviceData gamepadDevice;
    GamepadButtonData gamepadButton;
    GamepadAxisData gamepadAxis;
    UserData user;
    ViewData view;
    SystemData system;
  }
  Kind fKind;
  Payload payload;
  bool fnoRepeat = false;
}

/// Builder for constructing view `AppEvent` instances with `ViewData` payloads.
struct ViewAppEventBuilder {
  /// Constructs a builder with a registered event id (not null).
  this(EventId id) {
    assert(!id.isNull, "event id must not be null");
    viewData.id = id;
  }

  /// Sets the event id (not null).
  ref ViewAppEventBuilder id(EventId id) return {
    assert(!id.isNull, "event id must not be null");
    viewData.id = id;
    return this;
  }

  /// Sets the originating widget.
  ///
  /// Params:
  ///   w = Originating widget. Allowed to be null.
  ref ViewAppEventBuilder widget(Widget w) return {
    viewData.widget = w;
    return this;
  }

  /// Sets the nearest view widget ancestor.
  ///
  /// Params:
  ///   vw = Nearest view widget ancestor. Allowed to be null.
  ref ViewAppEventBuilder viewWidget(Widget vw) return {
    viewData.viewWidget = vw;
    return this;
  }

  /// Sets the typed inline payload.
  ref ViewAppEventBuilder payload(T)(T val) return {
    viewData.payload.set!T(val);
    return this;
  }

  /// Builds and returns the configured AppEvent.
  AppEvent build() {
    return AppEvent.viewEvent(viewData);
  }

private:
  AppEvent.ViewData viewData;
}

unittest {
  AppEvent ev = AppEvent.windowEvent(
    AppEvent.Kind.windowDisplayScaleChanged,
    AppEvent.WindowData(1, 640, 480, 2.0f)
  );
  assert(ev.getKind() == AppEvent.Kind.windowDisplayScaleChanged);
  assert(ev.getWindow().windowId == 1);
  assert(ev.getWindow().scale == 2.0f);
  assert(ev.getWindow().width == 640);
  assert(ev.getWindow().height == 480);

  AppEvent mouseEv = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 150.5f, 250.0f, 0x01, -2.5f, 3.5f, 1, true, 2)
  );
  assert(mouseEv.getKind() == AppEvent.Kind.mouseMotion);
  assert(mouseEv.getMouse().windowId == 1);
  assert(mouseEv.getMouse().x == 150.5f);
  assert(mouseEv.getMouse().y == 250.0f);
  assert(mouseEv.getMouse().state == 0x01);
  assert(mouseEv.getMouse().xrel == -2.5f);
  assert(mouseEv.getMouse().yrel == 3.5f);
  assert(mouseEv.getMouse().button == 1);
  assert(mouseEv.getMouse().down);
  assert(mouseEv.getMouse().clicks == 2);

  AppEvent wheelEv = AppEvent.wheelEvent(
    AppEvent.WheelData(1, 0.0f, 1.5f, 100.0f, 200.0f, 1, 0, 1)
  );
  assert(wheelEv.getKind() == AppEvent.Kind.mouseWheel);
  assert(wheelEv.getWheel().windowId == 1);
  assert(wheelEv.getWheel().x == 0.0f);
  assert(wheelEv.getWheel().y == 1.5f);
  assert(wheelEv.getWheel().mouseX == 100.0f);
  assert(wheelEv.getWheel().mouseY == 200.0f);
  assert(wheelEv.getWheel().direction == 1);
  assert(wheelEv.getWheel().integerX == 0);
  assert(wheelEv.getWheel().integerY == 1);

  AppEvent keyEv = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.return_, Scancode.return_, 0x0001, true)
  );
  assert(keyEv.getKind() == AppEvent.Kind.keyDown);
  assert(keyEv.getKeyData().windowId == 1);
  assert((cast(uint)keyEv.getKeyData().key) == 13);
  assert((cast(uint)keyEv.getKeyData().scancode) == 40);
  assert(keyEv.getKeyData().mod == 1);
  assert(keyEv.getKeyData().repeat);

  AppEvent textEv = AppEvent.textEvent(
    AppEvent.Kind.textInput,
    AppEvent.TextData(1, "hello")
  );
  assert(textEv.getKind() == AppEvent.Kind.textInput);
  assert(textEv.getTextData().windowId == 1);
  assert(textEv.getTextData().text == "hello");

  AppEvent editEv = AppEvent.textEvent(
    AppEvent.Kind.textEditing,
    AppEvent.TextData(1, "comp", 2, 1)
  );
  assert(editEv.getKind() == AppEvent.Kind.textEditing);
  assert(editEv.getTextData().windowId == 1);
  assert(editEv.getTextData().text == "comp");
  assert(editEv.getTextData().editStart == 2);
  assert(editEv.getTextData().editLength == 1);

  AppEvent userEv = AppEvent.userEvent(AppEvent.UserData(EventId(42)));
  assert(userEv.getKind() == AppEvent.Kind.user);
  assert(userEv.getUser().id == EventId(42));
  assert(userEv.getUser().payload.empty());

  AppEvent quitEv = AppEvent(AppEvent.Kind.appQuit);
  assert(quitEv.getKind() == AppEvent.Kind.appQuit);

  AppEvent updateEv = AppEvent(AppEvent.Kind.update);
  assert(updateEv.getKind() == AppEvent.Kind.update);

  AppEvent enterEv = AppEvent.windowEvent(
    AppEvent.Kind.windowMouseEnter,
    AppEvent.WindowData(7)
  );
  assert(enterEv.getKind() == AppEvent.Kind.windowMouseEnter);
  assert(enterEv.isWindowEvent());
  assert(!enterEv.isWindowRedrawEvent());
  assert(enterEv.getWindow().windowId == 7);

  AppEvent leaveEv = AppEvent.windowEvent(
    AppEvent.Kind.windowMouseLeave,
    AppEvent.WindowData(7)
  );
  assert(leaveEv.getKind() == AppEvent.Kind.windowMouseLeave);
  assert(leaveEv.isWindowEvent());
  assert(!leaveEv.isWindowRedrawEvent());
  assert(leaveEv.getWindow().windowId == 7);

  foreach (fsKind; [
    AppEvent.Kind.windowEnterFullscreen,
    AppEvent.Kind.windowLeaveFullscreen,
  ]) {
    AppEvent fsEv = AppEvent.windowEvent(
      fsKind,
      AppEvent.WindowData(9, 1920, 1080, 1.5f)
    );
    assert(fsEv.getKind() == fsKind);
    assert(fsEv.isWindowEvent());
    assert(fsEv.isWindowRedrawEvent());
    assert(fsEv.getWindow().windowId == 9);
    assert(fsEv.getWindow().width == 1920);
    assert(fsEv.getWindow().height == 1080);
    assert(fsEv.getWindow().scale == 1.5f);
    assert(fsEv.equalsContent(AppEvent.windowEvent(
      fsKind,
      AppEvent.WindowData(9, 1920, 1080, 1.5f)
    )));
    assert(!fsEv.equalsContent(ev));
  }

  // makeNoRepeat sets noRepeat flag
  AppEvent nrUpdate = AppEvent.makeNoRepeat(AppEvent.Kind.update);
  assert(nrUpdate.getKind() == AppEvent.Kind.update);
  assert(nrUpdate.getNoRepeat());
  assert(!updateEv.getNoRepeat());

  // equalsContent compares kind, value payloads, and object identity
  assert(quitEv.equalsContent(AppEvent(AppEvent.Kind.appQuit)));
  assert(!quitEv.equalsContent(updateEv));
  assert(ev.equalsContent(AppEvent.windowEvent(
    AppEvent.Kind.windowDisplayScaleChanged,
    AppEvent.WindowData(1, 640, 480, 2.0f)
  )));
  assert(!ev.equalsContent(AppEvent.windowEvent(
    AppEvent.Kind.windowDisplayScaleChanged,
    AppEvent.WindowData(2, 640, 480, 2.0f)
  )));
  assert(mouseEv.equalsContent(mouseEv));
  assert(wheelEv.equalsContent(wheelEv));
  assert(keyEv.equalsContent(keyEv));
  assert(textEv.equalsContent(textEv));

  ViewPayload pA;
  pA.set!int(1);
  ViewPayload pB;
  pB.set!int(2);
  AppEvent uA1 = AppEvent.userEvent(AppEvent.UserData(EventId(10), pA));
  AppEvent uA2 = AppEvent.userEvent(AppEvent.UserData(EventId(10), pA));
  AppEvent uB = AppEvent.userEvent(AppEvent.UserData(EventId(10), pB));
  assert(uA1.equalsContent(uA2));
  assert(!uA1.equalsContent(uB));

  // View events compare by id, widgets, and payload.
  AppEvent.ViewData vd;
  vd.id = EventId(1);
  AppEvent.ViewData vdSame = vd;
  AppEvent.ViewData vdOtherId = vd;
  vdOtherId.id = EventId(2);
  assert(AppEvent.viewEvent(vd).equalsContent(AppEvent.viewEvent(vdSame)));
  assert(!AppEvent.viewEvent(vd).equalsContent(
    AppEvent.viewEvent(vdOtherId)
  ));
}

// widgetSystemEvent: accessor and equalsContent by identity and code.
unittest {
  final class TestSystem : WidgetSystem {
  }

  auto sysA = new TestSystem();
  auto sysB = new TestSystem();
  auto w = new Widget(1);
  auto other = new Widget(2);
  alias SystemData = AppEvent.SystemData;

  const AppEvent ev = AppEvent.widgetSystemEvent(SystemData(sysA, w, 3));
  assert(ev.getKind() == AppEvent.Kind.widgetSystem);
  assert(ev.getSystem().target is sysA);
  assert(ev.getSystem().widget is w);
  assert(ev.getSystem().code == 3);
  assert(!ev.isWindowEvent() && !ev.isMouseEvent());

  assert(ev.equalsContent(
    AppEvent.widgetSystemEvent(SystemData(sysA, w, 3))
  ));
  assert(!ev.equalsContent(
    AppEvent.widgetSystemEvent(SystemData(sysB, w, 3))
  ));
  assert(!ev.equalsContent(
    AppEvent.widgetSystemEvent(SystemData(sysA, other, 3))
  ));
  assert(!ev.equalsContent(
    AppEvent.widgetSystemEvent(SystemData(sysA, w, 4))
  ));
  assert(!ev.equalsContent(AppEvent(AppEvent.Kind.update)));

  // A null widget is allowed.
  const AppEvent noWidget = AppEvent.widgetSystemEvent(
    SystemData(sysA, null, 0)
  );
  assert(noWidget.getSystem().widget is null);
}

unittest {
  import yguilib.render.render_types : RectF;

  auto parent = new Widget(1);
  parent.rect = RectF(0, 0, 100, 100);
  auto child = new Widget(2);
  child.rect = RectF(10, 10, 50, 50);
  parent.addChild(child);

  // Test 1: Full fluent configuration starting from empty builder
  struct SampleVal {
    ulong v;
  }

  auto ev1 = ViewAppEventBuilder()
    .id(EventId(1))
    .widget(child)
    .viewWidget(parent)
    .payload(SampleVal(42))
    .build();

  assert(ev1.getKind() == AppEvent.Kind.view);
  assert(ev1.getView().id == EventId(1));
  assert(ev1.getView().widget is child);
  assert(ev1.getView().viewWidget is parent);
  assert(ev1.getView().payload.get!SampleVal().v == 42);

  // Test 2: Parameterized constructor (id only)
  auto ev2 = ViewAppEventBuilder(EventId(2))
    .widget(child)
    .payload(SampleVal(1))
    .build();

  assert(ev2.getKind() == AppEvent.Kind.view);
  assert(ev2.getView().id == EventId(2));
  assert(ev2.getView().widget is child);
  assert(ev2.getView().viewWidget is null);
  assert(ev2.getView().payload.get!SampleVal().v == 1);

  // Test 3: Parameterized constructor with chained widget
  auto ev3 = ViewAppEventBuilder(EventId(3)).widget(child).build();
  assert(ev3.getKind() == AppEvent.Kind.view);
  assert(ev3.getView().id == EventId(3));
  assert(ev3.getView().widget is child);
  assert(ev3.getView().viewWidget is null);
  assert(ev3.getView().payload.empty());

  // Test 4: Class reference inside a struct payload
  static class TestPayload {
    int id;
    this(int id) {
      this.id = id;
    }
  }
  struct ClassRefPayload {
    TestPayload obj;
  }

  auto ev4 = ViewAppEventBuilder(EventId(4))
    .payload(ClassRefPayload(new TestPayload(777)))
    .build();

  assert(ev4.getView().payload.get!ClassRefPayload().obj !is null);
  assert(ev4.getView().payload.get!ClassRefPayload().obj.id == 777);
}

// Gamepad events: factories, getters, isGamepadEvent, and equalsContent.
unittest {
  const AppEvent added = AppEvent.gamepadDeviceEvent(
    AppEvent.Kind.gamepadAdded,
    AppEvent.GamepadDeviceData(3)
  );
  assert(added.getKind() == AppEvent.Kind.gamepadAdded);
  assert(added.isGamepadEvent());
  assert(!added.isKeyboardEvent() && !added.isMouseEvent());
  assert(added.getGamepadDevice().gamepadId == 3);
  assert(added.equalsContent(AppEvent.gamepadDeviceEvent(
    AppEvent.Kind.gamepadAdded,
    AppEvent.GamepadDeviceData(3)
  )));
  assert(!added.equalsContent(AppEvent.gamepadDeviceEvent(
    AppEvent.Kind.gamepadAdded,
    AppEvent.GamepadDeviceData(4)
  )));

  const AppEvent removed = AppEvent.gamepadDeviceEvent(
    AppEvent.Kind.gamepadRemoved,
    AppEvent.GamepadDeviceData(3)
  );
  assert(removed.getKind() == AppEvent.Kind.gamepadRemoved);
  assert(removed.isGamepadEvent());
  assert(removed.getGamepadDevice().gamepadId == 3);
  assert(!added.equalsContent(removed));

  const AppEvent btnDown = AppEvent.gamepadButtonEvent(
    AppEvent.Kind.gamepadButtonDown,
    AppEvent.GamepadButtonData(3, GamepadButton.south, true)
  );
  assert(btnDown.getKind() == AppEvent.Kind.gamepadButtonDown);
  assert(btnDown.isGamepadEvent());
  assert(btnDown.getGamepadButton().gamepadId == 3);
  assert(btnDown.getGamepadButton().button == GamepadButton.south);
  assert(btnDown.getGamepadButton().down);
  assert(btnDown.equalsContent(AppEvent.gamepadButtonEvent(
    AppEvent.Kind.gamepadButtonDown,
    AppEvent.GamepadButtonData(3, GamepadButton.south, true)
  )));
  assert(!btnDown.equalsContent(AppEvent.gamepadButtonEvent(
    AppEvent.Kind.gamepadButtonDown,
    AppEvent.GamepadButtonData(3, GamepadButton.east, true)
  )));

  const AppEvent btnUp = AppEvent.gamepadButtonEvent(
    AppEvent.Kind.gamepadButtonUp,
    AppEvent.GamepadButtonData(3, GamepadButton.south, false)
  );
  assert(btnUp.getKind() == AppEvent.Kind.gamepadButtonUp);
  assert(btnUp.isGamepadEvent());
  assert(!btnUp.getGamepadButton().down);

  const AppEvent axisEv = AppEvent.gamepadAxisEvent(
    AppEvent.GamepadAxisData(3, GamepadAxis.leftX, 16384, 0.5f)
  );
  assert(axisEv.getKind() == AppEvent.Kind.gamepadAxisMotion);
  assert(axisEv.isGamepadEvent());
  assert(axisEv.getGamepadAxis().gamepadId == 3);
  assert(axisEv.getGamepadAxis().axis == GamepadAxis.leftX);
  assert(axisEv.getGamepadAxis().value == 16384);
  assert(axisEv.getGamepadAxis().normalized == 0.5f);
  assert(axisEv.equalsContent(AppEvent.gamepadAxisEvent(
    AppEvent.GamepadAxisData(3, GamepadAxis.leftX, 16384, 0.5f)
  )));
  assert(!axisEv.equalsContent(AppEvent.gamepadAxisEvent(
    AppEvent.GamepadAxisData(3, GamepadAxis.leftY, 16384, 0.5f)
  )));

  assert(!AppEvent(AppEvent.Kind.update).isGamepadEvent());
}
