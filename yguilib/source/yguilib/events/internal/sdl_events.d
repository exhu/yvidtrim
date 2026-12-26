module yguilib.events.internal.sdl_events;

package(yguilib):

import std.typecons : Nullable;
import yguilib.clibs.sdl3;
import yguilib.events.app_event : AppEvent;
import yguilib.events.gamepad : GamepadAxis, GamepadButton,
  normalizeGamepadAxis;
import yguilib.events.keyboard : Keycode, Scancode;

Nullable!AppEvent appEventFromSdlEvent(in yguilib_sdl3_Event sdlEv) {
  final switch (sdlEv.type) {
    case yguilib_sdl3_EventType.quit:
      return Nullable!AppEvent(AppEvent(AppEvent.Kind.appQuit));

    case yguilib_sdl3_EventType.windowClose:
    case yguilib_sdl3_EventType.windowResized:
    case yguilib_sdl3_EventType.windowExposed:
    case yguilib_sdl3_EventType.windowDisplayScaleChanged:
    case yguilib_sdl3_EventType.windowMouseEnter:
    case yguilib_sdl3_EventType.windowMouseLeave:
    case yguilib_sdl3_EventType.windowEnterFullscreen:
    case yguilib_sdl3_EventType.windowLeaveFullscreen:
    case yguilib_sdl3_EventType.windowFocusLost:
      return Nullable!AppEvent(makeWindowEvent(sdlEv));

    case yguilib_sdl3_EventType.mouseMotion:
    case yguilib_sdl3_EventType.mouseButtonDown:
    case yguilib_sdl3_EventType.mouseButtonUp: {
      AppEvent.Kind kind;
      if (sdlEv.type == yguilib_sdl3_EventType.mouseMotion) {
        kind = AppEvent.Kind.mouseMotion;
      } else if (sdlEv.type == yguilib_sdl3_EventType.mouseButtonDown) {
        kind = AppEvent.Kind.mouseButtonDown;
      } else {
        kind = AppEvent.Kind.mouseButtonUp;
      }
      return Nullable!AppEvent(makeMouseEvent(kind, sdlEv));
    }

    case yguilib_sdl3_EventType.mouseWheel:
      return Nullable!AppEvent(makeWheelEvent(sdlEv));

    case yguilib_sdl3_EventType.keyDown: {
      auto keyEv = makeKeyEvent(AppEvent.Kind.keyDown, sdlEv);
      debug {
        import std.logger : tracef;

        tracef(
          "SDL keyDown: key=0x%x scancode=%d",
          cast(uint) keyEv.getKeyData().key,
          cast(int) keyEv.getKeyData().scancode
        );
      }
      return Nullable!AppEvent(keyEv);
    }

    case yguilib_sdl3_EventType.keyUp:
      return Nullable!AppEvent(makeKeyEvent(AppEvent.Kind.keyUp, sdlEv));

    case yguilib_sdl3_EventType.textEditing:
    case yguilib_sdl3_EventType.textInput:
      return Nullable!AppEvent(makeTextEvent(sdlEv));

    case yguilib_sdl3_EventType.gamepadAdded:
    case yguilib_sdl3_EventType.gamepadRemoved:
    case yguilib_sdl3_EventType.gamepadButtonDown:
    case yguilib_sdl3_EventType.gamepadButtonUp:
    case yguilib_sdl3_EventType.gamepadAxisMotion:
      return Nullable!AppEvent(makeGamepadEvent(sdlEv));

    case yguilib_sdl3_EventType.pinchUpdate:
      // SDL gives no position for a platform pinch.
      AppEvent.PinchData pinch;
      pinch.windowId = sdlEv.pinch.windowId;
      pinch.scale = sdlEv.pinch.scale;
      return Nullable!AppEvent(AppEvent.pinchEvent(pinch));

    case yguilib_sdl3_EventType.pinchBegin:
    case yguilib_sdl3_EventType.pinchEnd:
    // Fingers are stateful: see `TouchPinch`.
    case yguilib_sdl3_EventType.fingerDown:
    case yguilib_sdl3_EventType.fingerMotion:
    case yguilib_sdl3_EventType.fingerUp:
    case yguilib_sdl3_EventType.none:
    case yguilib_sdl3_EventType.wake:
    case yguilib_sdl3_EventType.unknown:
      return Nullable!AppEvent.init;
  }
}

/**
 * Returns `ev` with its pointer positions and motion, which SDL reports in
 * window coordinates, converted to logical units. Scroll deltas and the
 * pinch scale are not positions and stay.
 */
AppEvent eventInLogicUnits(AppEvent ev, float pointsPerUnit) {
  assert(pointsPerUnit > 0.0f, "pointsPerUnit must be > 0");
  switch (ev.getKind()) {
    case AppEvent.Kind.mouseMotion, AppEvent.Kind.mouseButtonDown,
        AppEvent.Kind.mouseButtonUp:
      ev.getMouse().x /= pointsPerUnit;
      ev.getMouse().y /= pointsPerUnit;
      ev.getMouse().xrel /= pointsPerUnit;
      ev.getMouse().yrel /= pointsPerUnit;
      break;
    case AppEvent.Kind.mouseWheel:
      ev.getWheel().mouseX /= pointsPerUnit;
      ev.getWheel().mouseY /= pointsPerUnit;
      break;
    case AppEvent.Kind.pinch:
      ev.getPinch().x /= pointsPerUnit;
      ev.getPinch().y /= pointsPerUnit;
      ev.getPinch().dx /= pointsPerUnit;
      ev.getPinch().dy /= pointsPerUnit;
      break;
    default:
      break;
  }
  return ev;
}

unittest {
  AppEvent.MouseData m;
  m.x = 240.0f;
  m.y = 100.0f;
  m.xrel = 8.0f;
  m.yrel = -4.0f;
  auto motion = eventInLogicUnits(
    AppEvent.mouseEvent(AppEvent.Kind.mouseMotion, m), 2.0f
  );
  assert(motion.getMouse().x == 120.0f && motion.getMouse().y == 50.0f);
  assert(motion.getMouse().xrel == 4.0f && motion.getMouse().yrel == -2.0f);

  AppEvent.WheelData wd;
  wd.y = 1.0f;
  wd.mouseX = 30.0f;
  wd.mouseY = 60.0f;
  auto wheel = eventInLogicUnits(AppEvent.wheelEvent(wd), 1.5f);
  assert(wheel.getWheel().mouseX == 20.0f && wheel.getWheel().mouseY == 40.0f);
  assert(wheel.getWheel().y == 1.0f);

  AppEvent.PinchData pd;
  pd.scale = 1.25f;
  pd.x = 10.0f;
  pd.dy = 6.0f;
  auto pinch = eventInLogicUnits(AppEvent.pinchEvent(pd), 2.0f);
  assert(pinch.getPinch().x == 5.0f && pinch.getPinch().dy == 3.0f);
  assert(pinch.getPinch().scale == 1.25f);
}

private:

AppEvent makeTextEvent(in yguilib_sdl3_Event sdlEv) {
  if (sdlEv.type == yguilib_sdl3_EventType.textEditing) {
    return AppEvent.textEvent(
      AppEvent.Kind.textEditing,
      AppEvent.TextData(
        sdlEv.textEditing.windowId,
        stringFromCstr(sdlEv.textEditing.text),
        sdlEv.textEditing.start,
        sdlEv.textEditing.length
      )
    );
  }
  return AppEvent.textEvent(
    AppEvent.Kind.textInput,
    AppEvent.TextData(
      sdlEv.textInput.windowId,
      stringFromCstr(sdlEv.textInput.text)
    )
  );
}

AppEvent makeSizedWindowEvent(
  AppEvent.Kind kind,
  in yguilib_sdl3_Event sdlEv
) {
  return AppEvent.windowEvent(
    kind,
    AppEvent.WindowData(
      sdlEv.window.windowId,
      sdlEv.window.width,
      sdlEv.window.height,
      sdlEv.window.scale
    )
  );
}

AppEvent makeWindowEvent(in yguilib_sdl3_Event sdlEv) {
  switch (sdlEv.type) {
    case yguilib_sdl3_EventType.windowClose:
      return AppEvent.windowEvent(
        AppEvent.Kind.windowClose,
        AppEvent.WindowData(sdlEv.window.windowId)
      );
    case yguilib_sdl3_EventType.windowResized:
      return makeSizedWindowEvent(AppEvent.Kind.windowResized, sdlEv);
    case yguilib_sdl3_EventType.windowExposed:
      return makeSizedWindowEvent(AppEvent.Kind.windowExposed, sdlEv);
    case yguilib_sdl3_EventType.windowDisplayScaleChanged:
      return makeSizedWindowEvent(
        AppEvent.Kind.windowDisplayScaleChanged,
        sdlEv
      );
    case yguilib_sdl3_EventType.windowEnterFullscreen:
      return makeSizedWindowEvent(
        AppEvent.Kind.windowEnterFullscreen,
        sdlEv
      );
    case yguilib_sdl3_EventType.windowLeaveFullscreen:
      return makeSizedWindowEvent(
        AppEvent.Kind.windowLeaveFullscreen,
        sdlEv
      );
    case yguilib_sdl3_EventType.windowFocusLost:
      return AppEvent.windowEvent(
        AppEvent.Kind.windowFocusLost,
        AppEvent.WindowData(sdlEv.window.windowId)
      );
    case yguilib_sdl3_EventType.windowMouseEnter:
      return AppEvent.windowEvent(
        AppEvent.Kind.windowMouseEnter,
        AppEvent.WindowData(sdlEv.window.windowId)
      );
    case yguilib_sdl3_EventType.windowMouseLeave:
      return AppEvent.windowEvent(
        AppEvent.Kind.windowMouseLeave,
        AppEvent.WindowData(sdlEv.window.windowId)
      );
    default:
      assert(false, "Unexpected window event type");
  }
}

AppEvent makeWheelEvent(in yguilib_sdl3_Event sdlEv) {
  return AppEvent.wheelEvent(
    AppEvent.WheelData(
      sdlEv.wheel.windowId,
      sdlEv.wheel.x,
      sdlEv.wheel.y,
      sdlEv.wheel.mouseX,
      sdlEv.wheel.mouseY,
      sdlEv.wheel.direction,
      sdlEv.wheel.integerX,
      sdlEv.wheel.integerY
    )
  );
}

/// Converts a null-terminated C string to a D $(D string).
/// Accepts and returns $(D null).
string stringFromCstr(const(char)* s) {
  if (s is null) {
    return null;
  }
  import core.stdc.string : strlen;
  return s[0 .. strlen(s)].idup;
}

AppEvent makeMouseEvent(
  AppEvent.Kind kind,
  in yguilib_sdl3_Event sdlEv
) {
  if (kind == AppEvent.Kind.mouseMotion) {
    return AppEvent.mouseEvent(
      kind,
      AppEvent.MouseData(
        sdlEv.motion.windowId,
        sdlEv.motion.x,
        sdlEv.motion.y,
        sdlEv.motion.state,
        sdlEv.motion.xrel,
        sdlEv.motion.yrel,
        0,
        false,
        0
      )
    );
  } else {
    return AppEvent.mouseEvent(
      kind,
      AppEvent.MouseData(
        sdlEv.button.windowId,
        sdlEv.button.x,
        sdlEv.button.y,
        0,
        0.0f,
        0.0f,
        sdlEv.button.button,
        sdlEv.button.down != 0,
        sdlEv.button.clicks
      )
    );
  }
}

AppEvent makeKeyEvent(
  AppEvent.Kind kind,
  in yguilib_sdl3_Event sdlEv
) {
  return AppEvent.keyEvent(
    kind,
    AppEvent.KeyData(
      sdlEv.key.windowId,
      cast(Keycode)sdlEv.key.key,
      cast(Scancode)sdlEv.key.scancode,
      sdlEv.key.mod,
      sdlEv.key.repeat != 0,
      cast(Keycode)sdlEv.key.typedKey
    )
  );
}

AppEvent makeGamepadEvent(in yguilib_sdl3_Event sdlEv) {
  switch (sdlEv.type) {
    case yguilib_sdl3_EventType.gamepadAdded:
      return AppEvent.gamepadDeviceEvent(
        AppEvent.Kind.gamepadAdded,
        AppEvent.GamepadDeviceData(sdlEv.gamepadDevice.gamepadId)
      );
    case yguilib_sdl3_EventType.gamepadRemoved:
      return AppEvent.gamepadDeviceEvent(
        AppEvent.Kind.gamepadRemoved,
        AppEvent.GamepadDeviceData(sdlEv.gamepadDevice.gamepadId)
      );
    case yguilib_sdl3_EventType.gamepadButtonDown:
      return makeGamepadButtonEvent(AppEvent.Kind.gamepadButtonDown, sdlEv);
    case yguilib_sdl3_EventType.gamepadButtonUp:
      return makeGamepadButtonEvent(AppEvent.Kind.gamepadButtonUp, sdlEv);
    case yguilib_sdl3_EventType.gamepadAxisMotion:
      return makeGamepadAxisEvent(sdlEv);
    default:
      assert(false, "Unexpected gamepad event type");
  }
}

AppEvent makeGamepadButtonEvent(
  AppEvent.Kind kind,
  in yguilib_sdl3_Event sdlEv
) {
  const int raw = sdlEv.gamepadButton.button;
  const GamepadButton btn = (raw >= 0 && raw < cast(int) GamepadButton.count)
    ? cast(GamepadButton) raw
    : GamepadButton.invalid;
  return AppEvent.gamepadButtonEvent(
    kind,
    AppEvent.GamepadButtonData(
      sdlEv.gamepadButton.gamepadId,
      btn,
      sdlEv.gamepadButton.down != 0
    )
  );
}

AppEvent makeGamepadAxisEvent(in yguilib_sdl3_Event sdlEv) {
  const int raw = sdlEv.gamepadAxis.axis;
  const GamepadAxis axis = (raw >= 0 && raw < cast(int) GamepadAxis.count)
    ? cast(GamepadAxis) raw
    : GamepadAxis.invalid;
  return AppEvent.gamepadAxisEvent(
    AppEvent.GamepadAxisData(
      sdlEv.gamepadAxis.gamepadId,
      axis,
      sdlEv.gamepadAxis.value,
      normalizeGamepadAxis(sdlEv.gamepadAxis.value)
    )
  );
}

// Verifies appEventFromSdlEvent conversions for SDL3 events.
unittest {
  yguilib_sdl3_Event scaleSdl;
  scaleSdl.window.type = yguilib_sdl3_EventType.windowDisplayScaleChanged;
  scaleSdl.window.windowId = 42;
  scaleSdl.window.width = 640;
  scaleSdl.window.height = 480;
  scaleSdl.window.scale = 2.0f;

  auto scaleApp = appEventFromSdlEvent(scaleSdl);
  assert(!scaleApp.isNull);
  assert(scaleApp.get().getKind() == AppEvent.Kind.windowDisplayScaleChanged);
  assert(scaleApp.get().getWindow().windowId == 42);
  assert(scaleApp.get().getWindow().width == 640);
  assert(scaleApp.get().getWindow().height == 480);
  assert(scaleApp.get().getWindow().scale == 2.0f);

  yguilib_sdl3_Event mouseMotionSdl;
  mouseMotionSdl.motion.type = yguilib_sdl3_EventType.mouseMotion;
  mouseMotionSdl.motion.windowId = 42;
  mouseMotionSdl.motion.x = 123.5f;
  mouseMotionSdl.motion.y = 234.5f;
  mouseMotionSdl.motion.state = 0x01;
  mouseMotionSdl.motion.xrel = 10.0f;
  mouseMotionSdl.motion.yrel = -5.0f;

  auto motionApp = appEventFromSdlEvent(mouseMotionSdl);
  assert(!motionApp.isNull);
  assert(motionApp.get().getKind() == AppEvent.Kind.mouseMotion);
  assert(motionApp.get().getMouse().windowId == 42);
  assert(motionApp.get().getMouse().x == 123.5f);
  assert(motionApp.get().getMouse().y == 234.5f);
  assert(motionApp.get().getMouse().state == 0x01);
  assert(motionApp.get().getMouse().xrel == 10.0f);
  assert(motionApp.get().getMouse().yrel == -5.0f);

  yguilib_sdl3_Event mouseButtonSdl;
  mouseButtonSdl.button.type = yguilib_sdl3_EventType.mouseButtonDown;
  mouseButtonSdl.button.windowId = 42;
  mouseButtonSdl.button.x = 100.0f;
  mouseButtonSdl.button.y = 200.0f;
  mouseButtonSdl.button.button = 3;
  mouseButtonSdl.button.down = 1;
  mouseButtonSdl.button.clicks = 2;

  auto buttonApp = appEventFromSdlEvent(mouseButtonSdl);
  assert(!buttonApp.isNull);
  assert(buttonApp.get().getKind() == AppEvent.Kind.mouseButtonDown);
  assert(buttonApp.get().getMouse().windowId == 42);
  assert(buttonApp.get().getMouse().x == 100.0f);
  assert(buttonApp.get().getMouse().y == 200.0f);
  assert(buttonApp.get().getMouse().state == 0);
  assert(buttonApp.get().getMouse().button == 3);
  assert(buttonApp.get().getMouse().down);
  assert(buttonApp.get().getMouse().clicks == 2);

  yguilib_sdl3_Event wheelSdl;
  wheelSdl.wheel.type = yguilib_sdl3_EventType.mouseWheel;
  wheelSdl.wheel.windowId = 42;
  wheelSdl.wheel.x = 0.5f;
  wheelSdl.wheel.y = -1.0f;
  wheelSdl.wheel.mouseX = 150.0f;
  wheelSdl.wheel.mouseY = 250.0f;
  wheelSdl.wheel.direction = 1;
  wheelSdl.wheel.integerX = 0;
  wheelSdl.wheel.integerY = -1;

  auto wheelApp = appEventFromSdlEvent(wheelSdl);
  assert(!wheelApp.isNull);
  assert(wheelApp.get().getKind() == AppEvent.Kind.mouseWheel);
  assert(wheelApp.get().getWheel().windowId == 42);
  assert(wheelApp.get().getWheel().x == 0.5f);
  assert(wheelApp.get().getWheel().y == -1.0f);
  assert(wheelApp.get().getWheel().mouseX == 150.0f);
  assert(wheelApp.get().getWheel().mouseY == 250.0f);
  assert(wheelApp.get().getWheel().direction == 1);
  assert(wheelApp.get().getWheel().integerX == 0);
  assert(wheelApp.get().getWheel().integerY == -1);

  yguilib_sdl3_Event keySdl;
  keySdl.key.type = yguilib_sdl3_EventType.keyDown;
  keySdl.key.windowId = 42;
  keySdl.key.key = 13;
  keySdl.key.scancode = 40;
  keySdl.key.mod = 0x0001;
  keySdl.key.repeat = 1;
  keySdl.key.typedKey = 0x0444;

  auto keyApp = appEventFromSdlEvent(keySdl);
  assert(!keyApp.isNull);
  assert(keyApp.get().getKind() == AppEvent.Kind.keyDown);
  assert(keyApp.get().getKeyData().windowId == 42);
  assert((cast(uint)keyApp.get().getKeyData().key) == 13);
  assert((cast(uint)keyApp.get().getKeyData().scancode) == 40);
  assert(keyApp.get().getKeyData().mod == 1);
  assert(keyApp.get().getKeyData().repeat);
  assert((cast(uint)keyApp.get().getKeyData().typedKey) == 0x0444);

  yguilib_sdl3_Event textSdl;
  textSdl.textInput.type = yguilib_sdl3_EventType.textInput;
  textSdl.textInput.windowId = 42;
  textSdl.textInput.text = "abc\0".ptr;

  auto textApp = appEventFromSdlEvent(textSdl);
  assert(!textApp.isNull);
  assert(textApp.get().getKind() == AppEvent.Kind.textInput);
  assert(textApp.get().getTextData().windowId == 42);
  assert(textApp.get().getTextData().text == "abc");

  yguilib_sdl3_Event editSdl;
  editSdl.textEditing.type = yguilib_sdl3_EventType.textEditing;
  editSdl.textEditing.windowId = 42;
  editSdl.textEditing.text = "def\0".ptr;
  editSdl.textEditing.start = 1;
  editSdl.textEditing.length = 2;

  auto editApp = appEventFromSdlEvent(editSdl);
  assert(!editApp.isNull);
  assert(editApp.get().getKind() == AppEvent.Kind.textEditing);
  assert(editApp.get().getTextData().windowId == 42);
  assert(editApp.get().getTextData().text == "def");
  assert(editApp.get().getTextData().editStart == 1);
  assert(editApp.get().getTextData().editLength == 2);

  yguilib_sdl3_Event winEnterSdl;
  winEnterSdl.window.type = yguilib_sdl3_EventType.windowMouseEnter;
  winEnterSdl.window.windowId = 42;
  auto winEnterApp = appEventFromSdlEvent(winEnterSdl);
  assert(!winEnterApp.isNull);
  assert(winEnterApp.get().getKind() == AppEvent.Kind.windowMouseEnter);
  assert(winEnterApp.get().getWindow().windowId == 42);

  yguilib_sdl3_Event winLeaveSdl;
  winLeaveSdl.window.type = yguilib_sdl3_EventType.windowMouseLeave;
  winLeaveSdl.window.windowId = 42;
  auto winLeaveApp = appEventFromSdlEvent(winLeaveSdl);
  assert(!winLeaveApp.isNull);
  assert(winLeaveApp.get().getKind() == AppEvent.Kind.windowMouseLeave);
  assert(winLeaveApp.get().getWindow().windowId == 42);

  yguilib_sdl3_Event enterFsSdl;
  enterFsSdl.window.type = yguilib_sdl3_EventType.windowEnterFullscreen;
  enterFsSdl.window.windowId = 42;
  enterFsSdl.window.width = 1920;
  enterFsSdl.window.height = 1080;
  enterFsSdl.window.scale = 1.25f;
  auto enterFsApp = appEventFromSdlEvent(enterFsSdl);
  assert(!enterFsApp.isNull);
  assert(enterFsApp.get().getKind() == AppEvent.Kind.windowEnterFullscreen);
  assert(enterFsApp.get().getWindow().windowId == 42);
  assert(enterFsApp.get().getWindow().width == 1920);
  assert(enterFsApp.get().getWindow().height == 1080);
  assert(enterFsApp.get().getWindow().scale == 1.25f);

  yguilib_sdl3_Event leaveFsSdl;
  leaveFsSdl.window.type = yguilib_sdl3_EventType.windowLeaveFullscreen;
  leaveFsSdl.window.windowId = 42;
  leaveFsSdl.window.width = 800;
  leaveFsSdl.window.height = 600;
  leaveFsSdl.window.scale = 1.0f;
  auto leaveFsApp = appEventFromSdlEvent(leaveFsSdl);
  assert(!leaveFsApp.isNull);
  assert(leaveFsApp.get().getKind() == AppEvent.Kind.windowLeaveFullscreen);
  assert(leaveFsApp.get().getWindow().windowId == 42);
  assert(leaveFsApp.get().getWindow().width == 800);
  assert(leaveFsApp.get().getWindow().height == 600);
  assert(leaveFsApp.get().getWindow().scale == 1.0f);

  yguilib_sdl3_Event focusLostSdl;
  focusLostSdl.window.type = yguilib_sdl3_EventType.windowFocusLost;
  focusLostSdl.window.windowId = 42;
  auto focusLostApp = appEventFromSdlEvent(focusLostSdl);
  assert(!focusLostApp.isNull);
  assert(focusLostApp.get().getKind() == AppEvent.Kind.windowFocusLost);
  assert(focusLostApp.get().getWindow().windowId == 42);

  yguilib_sdl3_Event quitSdl;
  quitSdl.type = yguilib_sdl3_EventType.quit;
  auto quitApp = appEventFromSdlEvent(quitSdl);
  assert(!quitApp.isNull);
  assert(quitApp.get().getKind() == AppEvent.Kind.appQuit);

  yguilib_sdl3_Event closeSdl;
  closeSdl.window.type = yguilib_sdl3_EventType.windowClose;
  closeSdl.window.windowId = 7;
  auto closeApp = appEventFromSdlEvent(closeSdl);
  assert(!closeApp.isNull);
  assert(closeApp.get().getKind() == AppEvent.Kind.windowClose);
  assert(closeApp.get().getWindow().windowId == 7);

  yguilib_sdl3_Event resizedSdl;
  resizedSdl.window.type = yguilib_sdl3_EventType.windowResized;
  resizedSdl.window.windowId = 8;
  resizedSdl.window.width = 800;
  resizedSdl.window.height = 600;
  resizedSdl.window.scale = 1.5f;
  auto resizedApp = appEventFromSdlEvent(resizedSdl);
  assert(!resizedApp.isNull);
  assert(resizedApp.get().getKind() == AppEvent.Kind.windowResized);
  assert(resizedApp.get().getWindow().width == 800);
  assert(resizedApp.get().getWindow().height == 600);
  assert(resizedApp.get().getWindow().scale == 1.5f);

  yguilib_sdl3_Event exposedSdl;
  exposedSdl.window.type = yguilib_sdl3_EventType.windowExposed;
  exposedSdl.window.windowId = 9;
  exposedSdl.window.width = 1024;
  exposedSdl.window.height = 768;
  exposedSdl.window.scale = 2.0f;
  auto exposedApp = appEventFromSdlEvent(exposedSdl);
  assert(!exposedApp.isNull);
  assert(exposedApp.get().getKind() == AppEvent.Kind.windowExposed);
  assert(exposedApp.get().getWindow().windowId == 9);
  assert(exposedApp.get().getWindow().width == 1024);
  assert(exposedApp.get().getWindow().height == 768);
  assert(exposedApp.get().getWindow().scale == 2.0f);

  yguilib_sdl3_Event buttonUpSdl;
  buttonUpSdl.button.type = yguilib_sdl3_EventType.mouseButtonUp;
  buttonUpSdl.button.windowId = 10;
  buttonUpSdl.button.x = 50.0f;
  buttonUpSdl.button.y = 60.0f;
  buttonUpSdl.button.button = 1;
  buttonUpSdl.button.down = 0;
  buttonUpSdl.button.clicks = 1;
  auto buttonUpApp = appEventFromSdlEvent(buttonUpSdl);
  assert(!buttonUpApp.isNull);
  assert(buttonUpApp.get().getKind() == AppEvent.Kind.mouseButtonUp);
  assert(!buttonUpApp.get().getMouse().down);
  assert(buttonUpApp.get().getMouse().button == 1);

  yguilib_sdl3_Event keyUpSdl;
  keyUpSdl.key.type = yguilib_sdl3_EventType.keyUp;
  keyUpSdl.key.windowId = 11;
  keyUpSdl.key.key = 27;
  keyUpSdl.key.scancode = 41;
  keyUpSdl.key.mod = 0x0002;
  keyUpSdl.key.repeat = 0;
  auto keyUpApp = appEventFromSdlEvent(keyUpSdl);
  assert(!keyUpApp.isNull);
  assert(keyUpApp.get().getKind() == AppEvent.Kind.keyUp);
  assert(keyUpApp.get().getKeyData().mod == 0x0002);
  assert(!keyUpApp.get().getKeyData().repeat);

  yguilib_sdl3_Event nullTextSdl;
  nullTextSdl.textInput.type = yguilib_sdl3_EventType.textInput;
  nullTextSdl.textInput.windowId = 12;
  nullTextSdl.textInput.text = null;
  auto nullTextApp = appEventFromSdlEvent(nullTextSdl);
  assert(!nullTextApp.isNull);
  assert(nullTextApp.get().getTextData().text is null);

  yguilib_sdl3_Event nullEditSdl;
  nullEditSdl.textEditing.type = yguilib_sdl3_EventType.textEditing;
  nullEditSdl.textEditing.windowId = 12;
  nullEditSdl.textEditing.text = null;
  auto nullEditApp = appEventFromSdlEvent(nullEditSdl);
  assert(!nullEditApp.isNull);
  assert(nullEditApp.get().getTextData().text is null);

  foreach (ignored; [
    yguilib_sdl3_EventType.none,
    yguilib_sdl3_EventType.wake,
    yguilib_sdl3_EventType.unknown,
  ]) {
    yguilib_sdl3_Event ignSdl;
    ignSdl.type = ignored;
    assert(appEventFromSdlEvent(ignSdl).isNull);
  }

  yguilib_sdl3_Event gpAddedSdl;
  gpAddedSdl.gamepadDevice.type = yguilib_sdl3_EventType.gamepadAdded;
  gpAddedSdl.gamepadDevice.gamepadId = 5;
  auto gpAddedApp = appEventFromSdlEvent(gpAddedSdl);
  assert(!gpAddedApp.isNull);
  assert(gpAddedApp.get().getKind() == AppEvent.Kind.gamepadAdded);
  assert(gpAddedApp.get().getGamepadDevice().gamepadId == 5);

  yguilib_sdl3_Event gpRemovedSdl;
  gpRemovedSdl.gamepadDevice.type = yguilib_sdl3_EventType.gamepadRemoved;
  gpRemovedSdl.gamepadDevice.gamepadId = 5;
  auto gpRemovedApp = appEventFromSdlEvent(gpRemovedSdl);
  assert(!gpRemovedApp.isNull);
  assert(gpRemovedApp.get().getKind() == AppEvent.Kind.gamepadRemoved);
  assert(gpRemovedApp.get().getGamepadDevice().gamepadId == 5);

  yguilib_sdl3_Event gpBtnDownSdl;
  gpBtnDownSdl.gamepadButton.type = yguilib_sdl3_EventType.gamepadButtonDown;
  gpBtnDownSdl.gamepadButton.gamepadId = 5;
  gpBtnDownSdl.gamepadButton.button = cast(int) GamepadButton.south;
  gpBtnDownSdl.gamepadButton.down = 1;
  auto gpBtnDownApp = appEventFromSdlEvent(gpBtnDownSdl);
  assert(!gpBtnDownApp.isNull);
  assert(gpBtnDownApp.get().getKind() == AppEvent.Kind.gamepadButtonDown);
  assert(gpBtnDownApp.get().getGamepadButton().gamepadId == 5);
  assert(gpBtnDownApp.get().getGamepadButton().button == GamepadButton.south);
  assert(gpBtnDownApp.get().getGamepadButton().down);

  yguilib_sdl3_Event gpBtnUpSdl;
  gpBtnUpSdl.gamepadButton.type = yguilib_sdl3_EventType.gamepadButtonUp;
  gpBtnUpSdl.gamepadButton.gamepadId = 5;
  gpBtnUpSdl.gamepadButton.button = 99;
  gpBtnUpSdl.gamepadButton.down = 0;
  auto gpBtnUpApp = appEventFromSdlEvent(gpBtnUpSdl);
  assert(!gpBtnUpApp.isNull);
  assert(gpBtnUpApp.get().getKind() == AppEvent.Kind.gamepadButtonUp);
  assert(gpBtnUpApp.get().getGamepadButton().button == GamepadButton.invalid);
  assert(!gpBtnUpApp.get().getGamepadButton().down);

  yguilib_sdl3_Event gpAxisSdl;
  gpAxisSdl.gamepadAxis.type = yguilib_sdl3_EventType.gamepadAxisMotion;
  gpAxisSdl.gamepadAxis.gamepadId = 5;
  gpAxisSdl.gamepadAxis.axis = cast(int) GamepadAxis.leftX;
  gpAxisSdl.gamepadAxis.value = short.min;
  auto gpAxisApp = appEventFromSdlEvent(gpAxisSdl);
  assert(!gpAxisApp.isNull);
  assert(gpAxisApp.get().getKind() == AppEvent.Kind.gamepadAxisMotion);
  assert(gpAxisApp.get().getGamepadAxis().gamepadId == 5);
  assert(gpAxisApp.get().getGamepadAxis().axis == GamepadAxis.leftX);
  assert(gpAxisApp.get().getGamepadAxis().value == short.min);
  assert(gpAxisApp.get().getGamepadAxis().normalized == -1.0f);
}

// A platform pinch carries only its ratio; its begin/end and raw fingers
// make no event here.
unittest {
  yguilib_sdl3_Event ev;
  ev.pinch = yguilib_sdl3_PinchEvent(
    yguilib_sdl3_EventType.pinchUpdate, 42, 1.25f
  );
  const app = appEventFromSdlEvent(ev).get();
  assert(app.getKind() == AppEvent.Kind.pinch);
  assert(app.getPinch().windowId == 42 && app.getPinch().scale == 1.25f);
  assert(!app.getPinch().hasPosition);

  ev.pinch.type = yguilib_sdl3_EventType.pinchBegin;
  assert(appEventFromSdlEvent(ev).isNull);
  ev.type = yguilib_sdl3_EventType.fingerDown;
  assert(appEventFromSdlEvent(ev).isNull);
}
