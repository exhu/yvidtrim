/// Bindings to yguilib_sdl3 C library.
module yguilib.clibs.sdl3;

package(yguilib):

enum yguilib_sdl3_EventType : int {
  none = 0,
  quit,
  windowClose,
  windowResized,
  windowExposed,
  windowDisplayScaleChanged,
  windowMouseEnter,
  windowMouseLeave,
  windowEnterFullscreen,
  windowLeaveFullscreen,
  windowFocusLost,
  mouseMotion,
  mouseButtonDown,
  mouseButtonUp,
  mouseWheel,
  keyDown,
  keyUp,
  textEditing,
  textInput,
  gamepadAdded,
  gamepadRemoved,
  gamepadButtonDown,
  gamepadButtonUp,
  gamepadAxisMotion,
  pinchBegin,
  pinchUpdate,
  pinchEnd,
  fingerDown,
  fingerMotion,
  fingerUp,
  wake,
  unknown,
}

/// Directly mapped to SDL3 SDL_GamepadButton values (standard subset).
enum yguilib_sdl3_GamepadButton : int {
  invalid = -1,
  south = 0,
  east,
  west,
  north,
  back,
  guide,
  start,
  leftStick,
  rightStick,
  leftShoulder,
  rightShoulder,
  dpadUp,
  dpadDown,
  dpadLeft,
  dpadRight,
  count,
}

/// Directly mapped to SDL3 SDL_GamepadAxis values.
enum yguilib_sdl3_GamepadAxis : int {
  invalid = -1,
  leftX = 0,
  leftY,
  rightX,
  rightY,
  leftTrigger,
  rightTrigger,
  count,
}

extern(C) struct yguilib_sdl3_Rect {
  int x;
  int y;
  int w;
  int h;
}

extern(C) struct yguilib_sdl3_WindowEvent {
  yguilib_sdl3_EventType type;
  uint windowId;
  int width;
  int height;
  float scale;
}

extern(C) struct yguilib_sdl3_MouseMotionEvent {
  yguilib_sdl3_EventType type;
  uint windowId;
  float x;
  float y;
  uint state;
  float xrel;
  float yrel;
}

extern(C) struct yguilib_sdl3_MouseButtonEvent {
  yguilib_sdl3_EventType type;
  uint windowId;
  float x;
  float y;
  ubyte button;
  ubyte down;
  ubyte clicks;
  ubyte padding;
}

extern(C) struct yguilib_sdl3_MouseWheelEvent {
  yguilib_sdl3_EventType type;
  uint windowId;
  float x;
  float y;
  float mouseX;
  float mouseY;
  int direction;
  int integerX;
  int integerY;
}

extern(C) struct yguilib_sdl3_KeyEvent {
  yguilib_sdl3_EventType type;
  uint windowId;
  uint key;
  uint scancode;
  ushort mod;
  ubyte repeat;
  ubyte padding;
  /// Keycode in the actual keyboard layout with the modifiers of the event.
  /// `key` is Latin in a non-Latin layout and ignores the modifiers.
  uint typedKey;
}

extern(C) struct yguilib_sdl3_TextEditingEvent {
  yguilib_sdl3_EventType type;
  uint windowId;
  /// Borrowed SDL string valid until next event poll/wait; may be null.
  const(char)* text;
  int start;
  int length;
}

extern(C) struct yguilib_sdl3_TextInputEvent {
  yguilib_sdl3_EventType type;
  uint windowId;
  /// Borrowed SDL string valid until next event poll/wait; may be null.
  const(char)* text;
}

extern(C) struct yguilib_sdl3_GamepadDeviceEvent {
  yguilib_sdl3_EventType type;
  uint gamepadId;
}

extern(C) struct yguilib_sdl3_GamepadButtonEvent {
  yguilib_sdl3_EventType type;
  uint gamepadId;
  int button;
  ubyte down;
  ubyte[3] padding;
}

extern(C) struct yguilib_sdl3_GamepadAxisEvent {
  yguilib_sdl3_EventType type;
  uint gamepadId;
  int axis;
  short value;
  short padding;
}

extern(C) struct yguilib_sdl3_PinchEvent {
  yguilib_sdl3_EventType type;
  uint windowId;
  float scale;
}

extern(C) struct yguilib_sdl3_FingerEvent {
  yguilib_sdl3_EventType type;
  uint windowId;
  ulong touchId;
  ulong fingerId;
  float x;
  float y;
}

extern(C) union yguilib_sdl3_Event {
  yguilib_sdl3_EventType type;
  yguilib_sdl3_WindowEvent window;
  yguilib_sdl3_MouseMotionEvent motion;
  yguilib_sdl3_MouseButtonEvent button;
  yguilib_sdl3_MouseWheelEvent wheel;
  yguilib_sdl3_KeyEvent key;
  yguilib_sdl3_TextEditingEvent textEditing;
  yguilib_sdl3_TextInputEvent textInput;
  yguilib_sdl3_GamepadDeviceEvent gamepadDevice;
  yguilib_sdl3_GamepadButtonEvent gamepadButton;
  yguilib_sdl3_GamepadAxisEvent gamepadAxis;
  yguilib_sdl3_PinchEvent pinch;
  yguilib_sdl3_FingerEvent finger;
}

static assert(yguilib_sdl3_PinchEvent.sizeof == 12);
static assert(yguilib_sdl3_PinchEvent.scale.offsetof == 8);
static assert(yguilib_sdl3_FingerEvent.sizeof == 32);
static assert(yguilib_sdl3_FingerEvent.y.offsetof == 28);

static assert(yguilib_sdl3_Rect.sizeof == 16);
static assert(yguilib_sdl3_Rect.h.offsetof == 12);
static assert(yguilib_sdl3_WindowEvent.sizeof == 20);
static assert(yguilib_sdl3_WindowEvent.scale.offsetof == 16);
static assert(yguilib_sdl3_MouseMotionEvent.sizeof == 28);
static assert(yguilib_sdl3_MouseMotionEvent.yrel.offsetof == 24);
static assert(yguilib_sdl3_MouseButtonEvent.sizeof == 20);
static assert(yguilib_sdl3_MouseButtonEvent.padding.offsetof == 19);
static assert(yguilib_sdl3_MouseWheelEvent.sizeof == 36);
static assert(yguilib_sdl3_MouseWheelEvent.integerY.offsetof == 32);
static assert(yguilib_sdl3_KeyEvent.sizeof == 24);
static assert(yguilib_sdl3_KeyEvent.padding.offsetof == 19);
static assert(yguilib_sdl3_KeyEvent.typedKey.offsetof == 20);
static assert(yguilib_sdl3_TextEditingEvent.text.offsetof == 8);
static assert(yguilib_sdl3_TextInputEvent.text.offsetof == 8);
static assert(yguilib_sdl3_GamepadDeviceEvent.sizeof == 8);
static assert(yguilib_sdl3_GamepadDeviceEvent.gamepadId.offsetof == 4);
static assert(yguilib_sdl3_GamepadButtonEvent.sizeof == 16);
static assert(yguilib_sdl3_GamepadButtonEvent.down.offsetof == 12);
static assert(yguilib_sdl3_GamepadAxisEvent.sizeof == 16);
static assert(yguilib_sdl3_GamepadAxisEvent.value.offsetof == 12);

static if ((void*).sizeof == 8) {
  static assert(yguilib_sdl3_TextEditingEvent.sizeof == 24);
  static assert(yguilib_sdl3_TextInputEvent.sizeof == 16);
  static assert(yguilib_sdl3_Event.sizeof == 40);
} else {
  static assert(yguilib_sdl3_TextEditingEvent.sizeof == 20);
  static assert(yguilib_sdl3_TextInputEvent.sizeof == 12);
  static assert(yguilib_sdl3_Event.sizeof == 36);
}

struct yguilib_sdl3_Window;
struct yguilib_sdl3_GLContext;

enum yguilib_sdl3_LogPriority : int {
  trace = 1,
  verbose = 2,
  debug_ = 3,
  info = 4,
  warn = 5,
  error = 6,
  critical = 7,
}

/// Directly mapped to SDL3 SDL_Scancode values.
enum yguilib_sdl3_Scancode : uint {
  unknown = 0,
  a = 4,
  b = 5,
  c = 6,
  d = 7,
  e = 8,
  f = 9,
  g = 10,
  h = 11,
  i = 12,
  j = 13,
  k = 14,
  l = 15,
  m = 16,
  n = 17,
  o = 18,
  p = 19,
  q = 20,
  r = 21,
  s = 22,
  t = 23,
  u = 24,
  v = 25,
  w = 26,
  x = 27,
  y = 28,
  z = 29,
  key1 = 30,
  key2 = 31,
  key3 = 32,
  key4 = 33,
  key5 = 34,
  key6 = 35,
  key7 = 36,
  key8 = 37,
  key9 = 38,
  key0 = 39,
  return_ = 40,
  escape = 41,
  backspace = 42,
  tab = 43,
  space = 44,
  minus = 45,
  equals = 46,
  leftbracket = 47,
  rightbracket = 48,
  backslash = 49,
  nonushash = 50,
  semicolon = 51,
  apostrophe = 52,
  grave = 53,
  comma = 54,
  period = 55,
  slash = 56,
  capslock = 57,
  f1 = 58,
  f2 = 59,
  f3 = 60,
  f4 = 61,
  f5 = 62,
  f6 = 63,
  f7 = 64,
  f8 = 65,
  f9 = 66,
  f10 = 67,
  f11 = 68,
  f12 = 69,
  printscreen = 70,
  scrolllock = 71,
  pause = 72,
  insert = 73,
  home = 74,
  pageup = 75,
  delete_ = 76,
  end = 77,
  pagedown = 78,
  right = 79,
  left = 80,
  down = 81,
  up = 82,
  numlockclear = 83,
  kpDivide = 84,
  kpMultiply = 85,
  kpMinus = 86,
  kpPlus = 87,
  kpEnter = 88,
  kp1 = 89,
  kp2 = 90,
  kp3 = 91,
  kp4 = 92,
  kp5 = 93,
  kp6 = 94,
  kp7 = 95,
  kp8 = 96,
  kp9 = 97,
  kp0 = 98,
  kpPeriod = 99,
  nonusbackslash = 100,
  application = 101,
  power = 102,
  kpEquals = 103,
  f13 = 104,
  f14 = 105,
  f15 = 106,
  f16 = 107,
  f17 = 108,
  f18 = 109,
  f19 = 110,
  f20 = 111,
  f21 = 112,
  f22 = 113,
  f23 = 114,
  f24 = 115,
  execute = 116,
  help = 117,
  menu = 118,
  select = 119,
  stop = 120,
  again = 121,
  undo = 122,
  cut = 123,
  copy = 124,
  paste = 125,
  find = 126,
  mute = 127,
  volumeup = 128,
  volumedown = 129,
  lockingcapslock = 130,
  lockingnumlock = 131,
  lockingscrolllock = 132,
  kpComma = 133,
  kpEqualsas400 = 134,
  international1 = 135,
  international2 = 136,
  international3 = 137,
  international4 = 138,
  international5 = 139,
  international6 = 140,
  international7 = 141,
  international8 = 142,
  international9 = 143,
  lang1 = 144,
  lang2 = 145,
  lang3 = 146,
  lang4 = 147,
  lang5 = 148,
  lang6 = 149,
  lang7 = 150,
  lang8 = 151,
  lang9 = 152,
  alterase = 153,
  sysreq = 154,
  cancel = 155,
  clear = 156,
  prior = 157,
  return2 = 158,
  separator = 159,
  out_ = 160,
  oper = 161,
  clearagain = 162,
  crsel = 163,
  exsel = 164,
  kp00 = 176,
  kp000 = 177,
  thousandsseparator = 178,
  decimalseparator = 179,
  currencyunit = 180,
  currencysubunit = 181,
  kpLeftparen = 182,
  kpRightparen = 183,
  kpLeftbrace = 184,
  kpRightbrace = 185,
  kpTab = 186,
  kpBackspace = 187,
  kpA = 188,
  kpB = 189,
  kpC = 190,
  kpD = 191,
  kpE = 192,
  kpF = 193,
  kpXor = 194,
  kpPower = 195,
  kpPercent = 196,
  kpLess = 197,
  kpGreater = 198,
  kpAmpersand = 199,
  kpDblampersand = 200,
  kpVerticalbar = 201,
  kpDblverticalbar = 202,
  kpColon = 203,
  kpHash = 204,
  kpSpace = 205,
  kpAt = 206,
  kpExclam = 207,
  kpMemstore = 208,
  kpMemrecall = 209,
  kpMemclear = 210,
  kpMemadd = 211,
  kpMemsubtract = 212,
  kpMemmultiply = 213,
  kpMemdivide = 214,
  kpPlusminus = 215,
  kpClear = 216,
  kpClearentry = 217,
  kpBinary = 218,
  kpOctal = 219,
  kpDecimal = 220,
  kpHexadecimal = 221,
  lctrl = 224,
  lshift = 225,
  lalt = 226,
  lgui = 227,
  rctrl = 228,
  rshift = 229,
  ralt = 230,
  rgui = 231,
  mode = 257,
  sleep = 258,
  wake = 259,
  channelIncrement = 260,
  channelDecrement = 261,
  mediaPlay = 262,
  mediaPause = 263,
  mediaRecord = 264,
  mediaFastForward = 265,
  mediaRewind = 266,
  mediaNextTrack = 267,
  mediaPreviousTrack = 268,
  mediaStop = 269,
  mediaEject = 270,
  mediaPlayPause = 271,
  mediaSelect = 272,
  acNew = 273,
  acOpen = 274,
  acClose = 275,
  acExit = 276,
  acSave = 277,
  acPrint = 278,
  acProperties = 279,
  acSearch = 280,
  acHome = 281,
  acBack = 282,
  acForward = 283,
  acStop = 284,
  acRefresh = 285,
  acBookmarks = 286,
  softleft = 287,
  softright = 288,
  call = 289,
  endcall = 290,
  reserved = 400,
  count = 512,
}

/// Directly mapped to SDL3 SDL_Keycode values.
enum yguilib_sdl3_Keycode : uint {
  unknown = 0x00000000u,
  return_ = 0x0000000du,
  escape = 0x0000001bu,
  backspace = 0x00000008u,
  tab = 0x00000009u,
  space = 0x00000020u,
  exclaim = 0x00000021u,
  dblapostrophe = 0x00000022u,
  hash = 0x00000023u,
  dollar = 0x00000024u,
  percent = 0x00000025u,
  ampersand = 0x00000026u,
  apostrophe = 0x00000027u,
  leftparen = 0x00000028u,
  rightparen = 0x00000029u,
  asterisk = 0x0000002au,
  plus = 0x0000002bu,
  comma = 0x0000002cu,
  minus = 0x0000002du,
  period = 0x0000002eu,
  slash = 0x0000002fu,
  key0 = 0x00000030u,
  key1 = 0x00000031u,
  key2 = 0x00000032u,
  key3 = 0x00000033u,
  key4 = 0x00000034u,
  key5 = 0x00000035u,
  key6 = 0x00000036u,
  key7 = 0x00000037u,
  key8 = 0x00000038u,
  key9 = 0x00000039u,
  colon = 0x0000003au,
  semicolon = 0x0000003bu,
  less = 0x0000003cu,
  equals = 0x0000003du,
  greater = 0x0000003eu,
  question = 0x0000003fu,
  at = 0x00000040u,
  leftbracket = 0x0000005bu,
  backslash = 0x0000005cu,
  rightbracket = 0x0000005du,
  caret = 0x0000005eu,
  underscore = 0x0000005fu,
  grave = 0x00000060u,
  a = 0x00000061u,
  b = 0x00000062u,
  c = 0x00000063u,
  d = 0x00000064u,
  e = 0x00000065u,
  f = 0x00000066u,
  g = 0x00000067u,
  h = 0x00000068u,
  i = 0x00000069u,
  j = 0x0000006au,
  k = 0x0000006bu,
  l = 0x0000006cu,
  m = 0x0000006du,
  n = 0x0000006eu,
  o = 0x0000006fu,
  p = 0x00000070u,
  q = 0x00000071u,
  r = 0x00000072u,
  s = 0x00000073u,
  t = 0x00000074u,
  u = 0x00000075u,
  v = 0x00000076u,
  w = 0x00000077u,
  x = 0x00000078u,
  y = 0x00000079u,
  z = 0x0000007au,
  leftbrace = 0x0000007bu,
  pipe = 0x0000007cu,
  rightbrace = 0x0000007du,
  tilde = 0x0000007eu,
  delete_ = 0x0000007fu,
  plusminus = 0x000000b1u,
  capslock = 0x40000039u,
  f1 = 0x4000003au,
  f2 = 0x4000003bu,
  f3 = 0x4000003cu,
  f4 = 0x4000003du,
  f5 = 0x4000003eu,
  f6 = 0x4000003fu,
  f7 = 0x40000040u,
  f8 = 0x40000041u,
  f9 = 0x40000042u,
  f10 = 0x40000043u,
  f11 = 0x40000044u,
  f12 = 0x40000045u,
  printscreen = 0x40000046u,
  scrolllock = 0x40000047u,
  pause = 0x40000048u,
  insert = 0x40000049u,
  home = 0x4000004au,
  pageup = 0x4000004bu,
  end = 0x4000004du,
  pagedown = 0x4000004eu,
  right = 0x4000004fu,
  left = 0x40000050u,
  down = 0x40000051u,
  up = 0x40000052u,
  numlockclear = 0x40000053u,
  kpDivide = 0x40000054u,
  kpMultiply = 0x40000055u,
  kpMinus = 0x40000056u,
  kpPlus = 0x40000057u,
  kpEnter = 0x40000058u,
  kp1 = 0x40000059u,
  kp2 = 0x4000005au,
  kp3 = 0x4000005bu,
  kp4 = 0x4000005cu,
  kp5 = 0x4000005du,
  kp6 = 0x4000005eu,
  kp7 = 0x4000005fu,
  kp8 = 0x40000060u,
  kp9 = 0x40000061u,
  kp0 = 0x40000062u,
  kpPeriod = 0x40000063u,
  application = 0x40000065u,
  power = 0x40000066u,
  kpEquals = 0x40000067u,
  f13 = 0x40000068u,
  f14 = 0x40000069u,
  f15 = 0x4000006au,
  f16 = 0x4000006bu,
  f17 = 0x4000006cu,
  f18 = 0x4000006du,
  f19 = 0x4000006eu,
  f20 = 0x4000006fu,
  f21 = 0x40000070u,
  f22 = 0x40000071u,
  f23 = 0x40000072u,
  f24 = 0x40000073u,
  execute = 0x40000074u,
  help = 0x40000075u,
  menu = 0x40000076u,
  select = 0x40000077u,
  stop = 0x40000078u,
  again = 0x40000079u,
  undo = 0x4000007au,
  cut = 0x4000007bu,
  copy = 0x4000007cu,
  paste = 0x4000007du,
  find = 0x4000007eu,
  mute = 0x4000007fu,
  volumeup = 0x40000080u,
  volumedown = 0x40000081u,
  kpComma = 0x40000085u,
  kpEqualsas400 = 0x40000086u,
  alterase = 0x40000099u,
  sysreq = 0x4000009au,
  cancel = 0x4000009bu,
  clear = 0x4000009cu,
  prior = 0x4000009du,
  return2 = 0x4000009eu,
  separator = 0x4000009fu,
  out_ = 0x400000a0u,
  oper = 0x400000a1u,
  clearagain = 0x400000a2u,
  crsel = 0x400000a3u,
  exsel = 0x400000a4u,
  kp00 = 0x400000b0u,
  kp000 = 0x400000b1u,
  thousandsseparator = 0x400000b2u,
  decimalseparator = 0x400000b3u,
  currencyunit = 0x400000b4u,
  currencysubunit = 0x400000b5u,
  kpLeftparen = 0x400000b6u,
  kpRightparen = 0x400000b7u,
  kpLeftbrace = 0x400000b8u,
  kpRightbrace = 0x400000b9u,
  kpTab = 0x400000bau,
  kpBackspace = 0x400000bbu,
  kpA = 0x400000bcu,
  kpB = 0x400000bdu,
  kpC = 0x400000beu,
  kpD = 0x400000bfu,
  kpE = 0x400000c0u,
  kpF = 0x400000c1u,
  kpXor = 0x400000c2u,
  kpPower = 0x400000c3u,
  kpPercent = 0x400000c4u,
  kpLess = 0x400000c5u,
  kpGreater = 0x400000c6u,
  kpAmpersand = 0x400000c7u,
  kpDblampersand = 0x400000c8u,
  kpVerticalbar = 0x400000c9u,
  kpDblverticalbar = 0x400000cau,
  kpColon = 0x400000cbu,
  kpHash = 0x400000ccu,
  kpSpace = 0x400000cdu,
  kpAt = 0x400000ceu,
  kpExclam = 0x400000cfu,
  kpMemstore = 0x400000d0u,
  kpMemrecall = 0x400000d1u,
  kpMemclear = 0x400000d2u,
  kpMemadd = 0x400000d3u,
  kpMemsubtract = 0x400000d4u,
  kpMemmultiply = 0x400000d5u,
  kpMemdivide = 0x400000d6u,
  kpPlusminus = 0x400000d7u,
  kpClear = 0x400000d8u,
  kpClearentry = 0x400000d9u,
  kpBinary = 0x400000dau,
  kpOctal = 0x400000dbu,
  kpDecimal = 0x400000dcu,
  kpHexadecimal = 0x400000ddu,
  lctrl = 0x400000e0u,
  lshift = 0x400000e1u,
  lalt = 0x400000e2u,
  lgui = 0x400000e3u,
  rctrl = 0x400000e4u,
  rshift = 0x400000e5u,
  ralt = 0x400000e6u,
  rgui = 0x400000e7u,
  mode = 0x40000101u,
  sleep = 0x40000102u,
  wake = 0x40000103u,
  channelIncrement = 0x40000104u,
  channelDecrement = 0x40000105u,
  mediaPlay = 0x40000106u,
  mediaPause = 0x40000107u,
  mediaRecord = 0x40000108u,
  mediaFastForward = 0x40000109u,
  mediaRewind = 0x4000010au,
  mediaNextTrack = 0x4000010bu,
  mediaPreviousTrack = 0x4000010cu,
  mediaStop = 0x4000010du,
  mediaEject = 0x4000010eu,
  mediaPlayPause = 0x4000010fu,
  mediaSelect = 0x40000110u,
  acNew = 0x40000111u,
  acOpen = 0x40000112u,
  acClose = 0x40000113u,
  acExit = 0x40000114u,
  acSave = 0x40000115u,
  acPrint = 0x40000116u,
  acProperties = 0x40000117u,
  acSearch = 0x40000118u,
  acHome = 0x40000119u,
  acBack = 0x4000011au,
  acForward = 0x4000011bu,
  acStop = 0x4000011cu,
  acRefresh = 0x4000011du,
  acBookmarks = 0x4000011eu,
  softleft = 0x4000011fu,
  softright = 0x40000120u,
  call = 0x40000121u,
  endcall = 0x40000122u,
  leftTab = 0x20000001u,
  level5Shift = 0x20000002u,
  multiKeyCompose = 0x20000003u,
  lmeta = 0x20000004u,
  rmeta = 0x20000005u,
  lhyper = 0x20000006u,
  rhyper = 0x20000007u,
}

/// Directly mapped to SDL3 SDL_Keymod values.
enum yguilib_sdl3_Keymod : ushort {
  none = 0x0000u,
  lshift = 0x0001u,
  rshift = 0x0002u,
  level5 = 0x0004u,
  lctrl = 0x0040u,
  rctrl = 0x0080u,
  lalt = 0x0100u,
  ralt = 0x0200u,
  lgui = 0x0400u,
  rgui = 0x0800u,
  num = 0x1000u,
  caps = 0x2000u,
  mode = 0x4000u,
  scroll = 0x8000u,
  ctrl = lctrl | rctrl,
  shift = lshift | rshift,
  alt = lalt | ralt,
  gui = lgui | rgui,
}

alias yguilib_sdl3_GLProc = extern(C) void function();

extern(C) nothrow @nogc {
  /// Initializes SDL events/video and wake event. Returns 0 or -1.
  int yguilib_sdl3_init();

  /// Shuts down SDL subsystems.
  void yguilib_sdl3_quit();

  /// Pushes a wake event (thread-safe). Returns 0 or -1.
  int yguilib_sdl3_send_wake_event();

  /// Waits for an event (timeoutMs < 0 blocks); event must be non-null.
  /// Returns 1 on event, 0 on timeout, or -1 on error.
  int yguilib_sdl3_wait_event(yguilib_sdl3_Event* event, int timeoutMs);

  /// Polls for an event; event must be non-null.
  /// Returns 1 on event, 0 if none, or -1 on error.
  int yguilib_sdl3_poll_event(yguilib_sdl3_Event* event);

  /// Creates an OpenGL ES 3.0 window; title must be non-null.
  /// Returns null on failure. Free with yguilib_sdl3_destroy_window.
  yguilib_sdl3_Window* yguilib_sdl3_create_window(
    const(char)* title,
    int w,
    int h
  );

  /// Destroys a window handle; null is ignored.
  void yguilib_sdl3_destroy_window(yguilib_sdl3_Window* window);

  /// Returns SDL window ID, or 0 if window is null or on error.
  uint yguilib_sdl3_get_window_id(const(yguilib_sdl3_Window)* window);

  /// Sets window size; window must be non-null. Returns 0 or -1.
  int yguilib_sdl3_set_window_size(
    yguilib_sdl3_Window* window,
    int width,
    int height
  );

  /// Gets window pixel size; window, width, height must be non-null.
  /// Returns 0 on success or -1 on error.
  int yguilib_sdl3_get_window_size_in_pixels(
    const(yguilib_sdl3_Window)* window,
    int* width,
    int* height
  );

  /// Returns window display scale, or 0.0f if window is null or on error.
  float yguilib_sdl3_get_window_display_scale(
    const(yguilib_sdl3_Window)* window
  );

  /// Returns pixels per window coordinate, or 0.0f if window is null or on
  /// error.
  float yguilib_sdl3_get_window_pixel_density(
    const(yguilib_sdl3_Window)* window
  );

  /// Sets window fullscreen mode; null window returns -1. Returns 0 or -1.
  int yguilib_sdl3_set_window_fullscreen(
    yguilib_sdl3_Window* window,
    int enabled
  );

  /// Returns 1 if window is fullscreen, 0 otherwise (null returns 0).
  int yguilib_sdl3_is_window_fullscreen(const(yguilib_sdl3_Window)* window);

  /// Sets the window title; null window or title is ignored.
  void yguilib_sdl3_set_window_title(
    yguilib_sdl3_Window* window,
    const(char)* title
  );

  /// Creates an OpenGL ES 3.0 context; window must be non-null.
  /// Returns null on failure. Free with yguilib_sdl3_gl_destroy_context.
  yguilib_sdl3_GLContext* yguilib_sdl3_gl_create_context(
    yguilib_sdl3_Window* window
  );

  /// Destroys an OpenGL context; null is ignored.
  void yguilib_sdl3_gl_destroy_context(yguilib_sdl3_GLContext* context);

  /// Makes context current on window; both must be non-null. Returns 0 or -1.
  int yguilib_sdl3_gl_make_current(
    yguilib_sdl3_Window* window,
    yguilib_sdl3_GLContext* context
  );

  /// Swaps window buffers; window must be non-null. Returns 0 or -1.
  int yguilib_sdl3_gl_swap_window(yguilib_sdl3_Window* window);

  /// Sets whether swaps of the current GL context wait for the display
  /// (1 or 0). Returns 0, or -1 if unsupported or without a context.
  int yguilib_sdl3_gl_set_swap_interval(int interval);

  /// Returns the refresh rate in Hz of the display showing window, or 0.0f if
  /// window is null or the rate is unknown.
  float yguilib_sdl3_get_window_refresh_rate(
    const(yguilib_sdl3_Window)* window
  );

  /// Returns 1 if window is not hidden, minimized or fully covered, 0
  /// otherwise (null returns 0).
  int yguilib_sdl3_is_window_shown(const(yguilib_sdl3_Window)* window);

  /// Looks up an OpenGL ES function; proc must be non-null.
  /// Returns null if unavailable.
  yguilib_sdl3_GLProc yguilib_sdl3_gl_get_proc_address(const(char)* proc);

  /// Logs a message at priority; null message is ignored.
  void yguilib_sdl3_log_priority(
    yguilib_sdl3_LogPriority priority,
    const(char)* message
  );

  /// Starts Unicode text input; window must be non-null. Returns 0 or -1.
  int yguilib_sdl3_start_text_input(yguilib_sdl3_Window* window);

  /// Puts UTF-8 text on the clipboard (empty clears it). Returns 0 or -1
  /// (also -1 when text is null or SDL is not initialized).
  int yguilib_sdl3_set_clipboard_text(const(char)* text);

  /// Returns clipboard UTF-8 text the caller frees with yguilib_sdl3_free,
  /// or null if SDL is not initialized or there is no (or empty) text.
  char* yguilib_sdl3_get_clipboard_text();

  /// Frees memory returned by the wrapper; null is ignored.
  void yguilib_sdl3_free(void* p);

  /// Stops Unicode text input; window must be non-null. Returns 0 or -1.
  int yguilib_sdl3_stop_text_input(yguilib_sdl3_Window* window);

  /// Sets IME text input area; window must be non-null, rect may be null.
  /// Returns 0 on success or -1 on error.
  int yguilib_sdl3_set_text_input_area(
    yguilib_sdl3_Window* window,
    const(yguilib_sdl3_Rect)* rect,
    int cursor
  );

  /// Returns non-null borrowed UTF-8 key name (empty string if not found).
  const(char)* yguilib_sdl3_get_key_name(uint key);

  /// Gets keycode from UTF-8 name; name must be non-null (0 if null/unknown).
  uint yguilib_sdl3_get_key_from_name(const(char)* name);

  /// Returns non-null borrowed scancode name (empty if not found).
  const(char)* yguilib_sdl3_get_scancode_name(uint scancode);

  /// Gets scancode from UTF-8 name (0 if null/unknown).
  uint yguilib_sdl3_get_scancode_from_name(const(char)* name);

  /// Enables/disables mouse capture. Returns 0 on success or -1 on failure.
  int yguilib_sdl3_capture_mouse(int enabled);

  /// Sets relative mouse mode for windowId. Returns 0 on success or -1.
  int yguilib_sdl3_set_relative_mouse_mode(uint windowId, int enabled);

  /// Warps mouse cursor inside windowId. Returns 0 on success or -1.
  int yguilib_sdl3_warp_mouse_in_window(uint windowId, float x, float y);

  /// Returns borrowed UTF-8 name of an open gamepad, or null if unknown/closed.
  const(char)* yguilib_sdl3_get_gamepad_name(uint gamepadId);

  enum yguilib_sdl3_SystemCursor {
    default_ = 0,
    nwseResize = 1,
  }

  /// Sets the active OS system cursor. Returns 0 on success or -1 on failure.
  int yguilib_sdl3_set_system_cursor(yguilib_sdl3_SystemCursor cursor);
}

unittest {
  assert(yguilib_sdl3_Scancode.a == 4);
  assert(yguilib_sdl3_Scancode.return_ == 40);
  assert(yguilib_sdl3_Scancode.space == 44);

  assert(yguilib_sdl3_Keycode.return_ == 13);
  assert(yguilib_sdl3_Keycode.escape == 27);
  assert(yguilib_sdl3_Keycode.a == 'a');
  assert(yguilib_sdl3_Keycode.f1 == 0x4000003au);

  assert(yguilib_sdl3_Keymod.ctrl == (0x0040u | 0x0080u));
  assert(yguilib_sdl3_Keymod.shift == (0x0001u | 0x0002u));

  yguilib_sdl3_destroy_window(null);
  yguilib_sdl3_gl_destroy_context(null);
  assert(yguilib_sdl3_get_window_id(null) == 0);
  assert(yguilib_sdl3_get_window_display_scale(null) == 0.0f);
  assert(yguilib_sdl3_get_window_pixel_density(null) == 0.0f);
  assert(yguilib_sdl3_set_window_fullscreen(null, 1) == -1);
  assert(yguilib_sdl3_is_window_fullscreen(null) == 0);
  assert(yguilib_sdl3_get_window_refresh_rate(null) == 0.0f);
  assert(yguilib_sdl3_is_window_shown(null) == 0);
  assert(yguilib_sdl3_get_key_from_name(null) == 0);
  assert(yguilib_sdl3_GamepadButton.invalid == -1);
  assert(yguilib_sdl3_GamepadButton.south == 0);
  assert(yguilib_sdl3_GamepadButton.dpadRight == 14);
  assert(yguilib_sdl3_GamepadButton.count == 15);
  assert(yguilib_sdl3_GamepadAxis.invalid == -1);
  assert(yguilib_sdl3_GamepadAxis.leftX == 0);
  assert(yguilib_sdl3_GamepadAxis.rightTrigger == 5);
  assert(yguilib_sdl3_GamepadAxis.count == 6);
  assert(yguilib_sdl3_get_gamepad_name(0) is null);
}
