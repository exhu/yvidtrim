/// Gamepad button/axis types and formatting helpers.
module yguilib.events.gamepad;

import yguilib.clibs.sdl3 : yguilib_sdl3_GamepadAxis,
  yguilib_sdl3_GamepadButton;

/// Alias for C's `yguilib_sdl3_GamepadButton` (matches `SDL_GamepadButton`).
alias GamepadButton = yguilib_sdl3_GamepadButton;

/// Alias for C's `yguilib_sdl3_GamepadAxis` (matches `SDL_GamepadAxis`).
alias GamepadAxis = yguilib_sdl3_GamepadAxis;

/// Returns the canonical human-readable name for a gamepad button,
/// or `""` for `GamepadButton.invalid` / unknown values.
string gamepadButtonName(GamepadButton btn) nothrow @safe @nogc {
  switch (btn) {
    case GamepadButton.south:
      return "Pad A";
    case GamepadButton.east:
      return "Pad B";
    case GamepadButton.west:
      return "Pad X";
    case GamepadButton.north:
      return "Pad Y";
    case GamepadButton.back:
      return "Pad Back";
    case GamepadButton.guide:
      return "Pad Guide";
    case GamepadButton.start:
      return "Pad Start";
    case GamepadButton.leftStick:
      return "Pad LS";
    case GamepadButton.rightStick:
      return "Pad RS";
    case GamepadButton.leftShoulder:
      return "Pad LB";
    case GamepadButton.rightShoulder:
      return "Pad RB";
    case GamepadButton.dpadUp:
      return "Pad D-Up";
    case GamepadButton.dpadDown:
      return "Pad D-Down";
    case GamepadButton.dpadLeft:
      return "Pad D-Left";
    case GamepadButton.dpadRight:
      return "Pad D-Right";
    default:
      return "";
  }
}

/// Parses a canonical gamepad button name (ASCII case-insensitive).
/// Returns `GamepadButton.invalid` if `name` is not recognized.
GamepadButton gamepadButtonFromName(string name) nothrow @safe @nogc {
  if (name.length == 0) {
    return GamepadButton.invalid;
  }
  for (int i = 0; i < cast(int) GamepadButton.count; ++i) {
    const auto btn = cast(GamepadButton) i;
    if (asciiEqualsIgnoreCase(name, gamepadButtonName(btn))) {
      return btn;
    }
  }
  return GamepadButton.invalid;
}

/// Returns the canonical human-readable name for a gamepad axis,
/// or `""` for `GamepadAxis.invalid` / unknown values.
string gamepadAxisName(GamepadAxis axis) nothrow @safe @nogc {
  switch (axis) {
    case GamepadAxis.leftX:
      return "Pad Left X";
    case GamepadAxis.leftY:
      return "Pad Left Y";
    case GamepadAxis.rightX:
      return "Pad Right X";
    case GamepadAxis.rightY:
      return "Pad Right Y";
    case GamepadAxis.leftTrigger:
      return "Pad LT";
    case GamepadAxis.rightTrigger:
      return "Pad RT";
    default:
      return "";
  }
}

/// Normalizes a raw SDL3 gamepad axis value (`short.min..short.max`)
/// into `-1.0f..1.0f`, clamped.
float normalizeGamepadAxis(short rawValue) nothrow @safe @nogc {
  if (rawValue >= 0) {
    return cast(float) rawValue / 32767.0f;
  }
  const float norm = cast(float) rawValue / 32767.0f;
  return norm < -1.0f ? -1.0f : norm;
}

private:

bool asciiEqualsIgnoreCase(string a, string b) nothrow @safe @nogc {
  if (a.length != b.length) {
    return false;
  }
  foreach (i; 0 .. a.length) {
    char ca = a[i];
    char cb = b[i];
    if (ca >= 'A' && ca <= 'Z') {
      ca = cast(char) (ca + ('a' - 'A'));
    }
    if (cb >= 'A' && cb <= 'Z') {
      cb = cast(char) (cb + ('a' - 'A'));
    }
    if (ca != cb) {
      return false;
    }
  }
  return true;
}

unittest {
  // Round-trip all valid buttons.
  for (int i = 0; i < cast(int) GamepadButton.count; ++i) {
    const auto btn = cast(GamepadButton) i;
    const string name = gamepadButtonName(btn);
    assert(name.length > 0);
    assert(gamepadButtonFromName(name) == btn);
  }
  assert(gamepadButtonName(GamepadButton.south) == "Pad A");
  assert(gamepadButtonName(GamepadButton.dpadUp) == "Pad D-Up");
  assert(gamepadButtonName(GamepadButton.invalid) == "");
  assert(gamepadButtonName(GamepadButton.count) == "");

  // Case-insensitive lookup and unknown names.
  assert(gamepadButtonFromName("pad a") == GamepadButton.south);
  assert(gamepadButtonFromName("PAD D-UP") == GamepadButton.dpadUp);
  assert(gamepadButtonFromName("pad lb") == GamepadButton.leftShoulder);
  assert(gamepadButtonFromName("") == GamepadButton.invalid);
  assert(gamepadButtonFromName("Unknown") == GamepadButton.invalid);

  // Axis names.
  for (int i = 0; i < cast(int) GamepadAxis.count; ++i) {
    const auto axis = cast(GamepadAxis) i;
    assert(gamepadAxisName(axis).length > 0);
  }
  assert(gamepadAxisName(GamepadAxis.leftX) == "Pad Left X");
  assert(gamepadAxisName(GamepadAxis.rightTrigger) == "Pad RT");
  assert(gamepadAxisName(GamepadAxis.invalid) == "");
  assert(gamepadAxisName(GamepadAxis.count) == "");

  // Axis normalization bounds and midpoint.
  assert(normalizeGamepadAxis(0) == 0.0f);
  assert(normalizeGamepadAxis(short.max) == 1.0f);
  assert(normalizeGamepadAxis(short.min) == -1.0f);
  assert(normalizeGamepadAxis(-32767) == -1.0f);
  const float half = normalizeGamepadAxis(16384);
  assert(half > 0.49f && half < 0.51f);
  const float negHalf = normalizeGamepadAxis(-16384);
  assert(negHalf < -0.49f && negHalf > -0.51f);
}
