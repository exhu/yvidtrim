module yguilib.events;

import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.events.payload : ViewPayload;
import yguilib.widget : Widget;
import yguilib.widget.system : WidgetSystem;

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
    /// Keyboard key pressed.
    keyDown,
    /// Keyboard key released.
    keyUp,
    /// Candidate text editing in progress (IME).
    textEditing,
    /// Text input entered.
    textInput,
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
        Kind.mouseWheel:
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

  /// Keyboard event payload.
  struct KeyData {
    /// SDL window ID.
    /// Valid when: Kind.keyDown or Kind.keyUp.
    uint windowId = 0;

    /// Layout-dependent virtual key code.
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
  @property Kind kind() const nothrow @safe {
    return fKind;
  }

  /// Do not push event if there's already the same in the queue
  @property bool noRepeat() inout {
    return fnoRepeat;
  }

  /// Window event details.
  /// Valid when: Kind.windowClose, Kind.windowResized, Kind.windowExposed,
  /// Kind.windowDisplayScaleChanged, Kind.windowMouseEnter,
  /// Kind.windowMouseLeave, Kind.windowEnterFullscreen,
  /// Kind.windowLeaveFullscreen, Kind.windowFocusLost, or Kind.windowRedraw.
  @property ref inout(WindowData) window() inout {
    assert(isWindowEvent(), "AppEvent.window accessed for wrong Kind");
    return payload.window;
  }

  /// Mouse event details.
  /// Valid when: Kind.mouseMotion, Kind.mouseButtonDown,
  /// or Kind.mouseButtonUp.
  @property ref inout(MouseData) mouse() inout {
    assert(
      isMousePointerKind(fKind),
      "AppEvent.mouse accessed for wrong Kind"
    );
    return payload.mouse;
  }

  /// Mouse wheel event details.
  /// Valid when: Kind.mouseWheel.
  @property ref inout(WheelData) wheel() inout {
    assert(
      kind == Kind.mouseWheel,
      "AppEvent.wheel accessed for wrong Kind"
    );
    return payload.wheel;
  }

  /// Keyboard event details.
  /// Valid when: Kind.keyDown or Kind.keyUp.
  @property ref inout(KeyData) keyData() inout {
    assert(
      kind == Kind.keyDown || kind == Kind.keyUp,
      "AppEvent.keyData accessed for wrong Kind"
    );
    return payload.keyData;
  }

  /// Text editing and input details.
  /// Valid when: Kind.textEditing or Kind.textInput.
  @property ref inout(TextData) textData() inout {
    assert(
      kind == Kind.textEditing || kind == Kind.textInput,
      "AppEvent.textData accessed for wrong Kind"
    );
    return payload.textData;
  }

  /// User event details.
  /// Valid when: Kind.user.
  @property ref inout(UserData) user() inout {
    assert(
      kind == Kind.user,
      "AppEvent.user accessed for wrong Kind"
    );
    return payload.user;
  }

  @property ref inout(ViewData) view() inout {
    assert(
      kind == Kind.view,
      "AppEvent.view accessed for wrong Kind"
    );
    return payload.view;
  }

  /// WidgetSystem event details.
  /// Valid when: Kind.widgetSystem.
  @property ref inout(SystemData) system() inout {
    assert(
      kind == Kind.widgetSystem,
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
    if (kind != other.kind) {
      return false;
    }
    final switch (kind) {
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
    case Kind.keyDown, Kind.keyUp:
      return payload.keyData == other.payload.keyData;
    case Kind.textEditing, Kind.textInput:
      return payload.textData == other.payload.textData;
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
    KeyData keyData;
    TextData textData;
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
  assert(ev.kind == AppEvent.Kind.windowDisplayScaleChanged);
  assert(ev.window.windowId == 1);
  assert(ev.window.scale == 2.0f);
  assert(ev.window.width == 640);
  assert(ev.window.height == 480);

  AppEvent mouseEv = AppEvent.mouseEvent(
    AppEvent.Kind.mouseMotion,
    AppEvent.MouseData(1, 150.5f, 250.0f, 0x01, -2.5f, 3.5f, 1, true, 2)
  );
  assert(mouseEv.kind == AppEvent.Kind.mouseMotion);
  assert(mouseEv.mouse.windowId == 1);
  assert(mouseEv.mouse.x == 150.5f);
  assert(mouseEv.mouse.y == 250.0f);
  assert(mouseEv.mouse.state == 0x01);
  assert(mouseEv.mouse.xrel == -2.5f);
  assert(mouseEv.mouse.yrel == 3.5f);
  assert(mouseEv.mouse.button == 1);
  assert(mouseEv.mouse.down);
  assert(mouseEv.mouse.clicks == 2);

  AppEvent wheelEv = AppEvent.wheelEvent(
    AppEvent.WheelData(1, 0.0f, 1.5f, 100.0f, 200.0f, 1, 0, 1)
  );
  assert(wheelEv.kind == AppEvent.Kind.mouseWheel);
  assert(wheelEv.wheel.windowId == 1);
  assert(wheelEv.wheel.x == 0.0f);
  assert(wheelEv.wheel.y == 1.5f);
  assert(wheelEv.wheel.mouseX == 100.0f);
  assert(wheelEv.wheel.mouseY == 200.0f);
  assert(wheelEv.wheel.direction == 1);
  assert(wheelEv.wheel.integerX == 0);
  assert(wheelEv.wheel.integerY == 1);

  AppEvent keyEv = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.return_, Scancode.return_, 0x0001, true)
  );
  assert(keyEv.kind == AppEvent.Kind.keyDown);
  assert(keyEv.keyData.windowId == 1);
  assert((cast(uint)keyEv.keyData.key) == 13);
  assert((cast(uint)keyEv.keyData.scancode) == 40);
  assert(keyEv.keyData.mod == 1);
  assert(keyEv.keyData.repeat);

  AppEvent textEv = AppEvent.textEvent(
    AppEvent.Kind.textInput,
    AppEvent.TextData(1, "hello")
  );
  assert(textEv.kind == AppEvent.Kind.textInput);
  assert(textEv.textData.windowId == 1);
  assert(textEv.textData.text == "hello");

  AppEvent editEv = AppEvent.textEvent(
    AppEvent.Kind.textEditing,
    AppEvent.TextData(1, "comp", 2, 1)
  );
  assert(editEv.kind == AppEvent.Kind.textEditing);
  assert(editEv.textData.windowId == 1);
  assert(editEv.textData.text == "comp");
  assert(editEv.textData.editStart == 2);
  assert(editEv.textData.editLength == 1);

  AppEvent userEv = AppEvent.userEvent(AppEvent.UserData(EventId(42)));
  assert(userEv.kind == AppEvent.Kind.user);
  assert(userEv.user.id == EventId(42));
  assert(userEv.user.payload.empty());

  AppEvent quitEv = AppEvent(AppEvent.Kind.appQuit);
  assert(quitEv.kind == AppEvent.Kind.appQuit);

  AppEvent updateEv = AppEvent(AppEvent.Kind.update);
  assert(updateEv.kind == AppEvent.Kind.update);

  AppEvent enterEv = AppEvent.windowEvent(
    AppEvent.Kind.windowMouseEnter,
    AppEvent.WindowData(7)
  );
  assert(enterEv.kind == AppEvent.Kind.windowMouseEnter);
  assert(enterEv.isWindowEvent());
  assert(!enterEv.isWindowRedrawEvent());
  assert(enterEv.window.windowId == 7);

  AppEvent leaveEv = AppEvent.windowEvent(
    AppEvent.Kind.windowMouseLeave,
    AppEvent.WindowData(7)
  );
  assert(leaveEv.kind == AppEvent.Kind.windowMouseLeave);
  assert(leaveEv.isWindowEvent());
  assert(!leaveEv.isWindowRedrawEvent());
  assert(leaveEv.window.windowId == 7);

  foreach (fsKind; [
    AppEvent.Kind.windowEnterFullscreen,
    AppEvent.Kind.windowLeaveFullscreen,
  ]) {
    AppEvent fsEv = AppEvent.windowEvent(
      fsKind,
      AppEvent.WindowData(9, 1920, 1080, 1.5f)
    );
    assert(fsEv.kind == fsKind);
    assert(fsEv.isWindowEvent());
    assert(fsEv.isWindowRedrawEvent());
    assert(fsEv.window.windowId == 9);
    assert(fsEv.window.width == 1920);
    assert(fsEv.window.height == 1080);
    assert(fsEv.window.scale == 1.5f);
    assert(fsEv.equalsContent(AppEvent.windowEvent(
      fsKind,
      AppEvent.WindowData(9, 1920, 1080, 1.5f)
    )));
    assert(!fsEv.equalsContent(ev));
  }

  // makeNoRepeat sets noRepeat flag
  AppEvent nrUpdate = AppEvent.makeNoRepeat(AppEvent.Kind.update);
  assert(nrUpdate.kind == AppEvent.Kind.update);
  assert(nrUpdate.noRepeat);
  assert(!updateEv.noRepeat);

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
  assert(ev.kind == AppEvent.Kind.widgetSystem);
  assert(ev.system.target is sysA);
  assert(ev.system.widget is w);
  assert(ev.system.code == 3);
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
  assert(noWidget.system.widget is null);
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

  assert(ev1.kind == AppEvent.Kind.view);
  assert(ev1.view.id == EventId(1));
  assert(ev1.view.widget is child);
  assert(ev1.view.viewWidget is parent);
  assert(ev1.view.payload.get!SampleVal().v == 42);

  // Test 2: Parameterized constructor (id only)
  auto ev2 = ViewAppEventBuilder(EventId(2))
    .widget(child)
    .payload(SampleVal(1))
    .build();

  assert(ev2.kind == AppEvent.Kind.view);
  assert(ev2.view.id == EventId(2));
  assert(ev2.view.widget is child);
  assert(ev2.view.viewWidget is null);
  assert(ev2.view.payload.get!SampleVal().v == 1);

  // Test 3: Parameterized constructor with chained widget
  auto ev3 = ViewAppEventBuilder(EventId(3)).widget(child).build();
  assert(ev3.kind == AppEvent.Kind.view);
  assert(ev3.view.id == EventId(3));
  assert(ev3.view.widget is child);
  assert(ev3.view.viewWidget is null);
  assert(ev3.view.payload.empty());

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

  assert(ev4.view.payload.get!ClassRefPayload().obj !is null);
  assert(ev4.view.payload.get!ClassRefPayload().obj.id == 777);
}
