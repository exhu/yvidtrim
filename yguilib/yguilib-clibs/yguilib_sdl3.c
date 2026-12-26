#include "yguilib_sdl3.h"
#include "yguilib_sdl3_pinch.h"

#include <SDL3/SDL.h>
#include <stdlib.h>

struct yguilib_sdl3_Window {
  SDL_Window *handle;
};

struct yguilib_sdl3_GLContext {
  SDL_GLContext handle;
};

/* yguilib_sdl3_log_priority casts straight to SDL_LogPriority. */
_Static_assert(
  YGUILIB_SDL3_LOG_PRIORITY_TRACE == SDL_LOG_PRIORITY_TRACE &&
    YGUILIB_SDL3_LOG_PRIORITY_VERBOSE == SDL_LOG_PRIORITY_VERBOSE &&
    YGUILIB_SDL3_LOG_PRIORITY_DEBUG == SDL_LOG_PRIORITY_DEBUG &&
    YGUILIB_SDL3_LOG_PRIORITY_INFO == SDL_LOG_PRIORITY_INFO &&
    YGUILIB_SDL3_LOG_PRIORITY_WARN == SDL_LOG_PRIORITY_WARN &&
    YGUILIB_SDL3_LOG_PRIORITY_ERROR == SDL_LOG_PRIORITY_ERROR &&
    YGUILIB_SDL3_LOG_PRIORITY_CRITICAL == SDL_LOG_PRIORITY_CRITICAL,
  "yguilib_sdl3_LogPriority must match SDL_LogPriority"
);

_Static_assert(
  YGUILIB_SDL3_GAMEPAD_BUTTON_INVALID == SDL_GAMEPAD_BUTTON_INVALID &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_SOUTH == SDL_GAMEPAD_BUTTON_SOUTH &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_EAST == SDL_GAMEPAD_BUTTON_EAST &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_WEST == SDL_GAMEPAD_BUTTON_WEST &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_NORTH == SDL_GAMEPAD_BUTTON_NORTH &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_BACK == SDL_GAMEPAD_BUTTON_BACK &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_GUIDE == SDL_GAMEPAD_BUTTON_GUIDE &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_START == SDL_GAMEPAD_BUTTON_START &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_LEFT_STICK == SDL_GAMEPAD_BUTTON_LEFT_STICK &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_RIGHT_STICK ==
      SDL_GAMEPAD_BUTTON_RIGHT_STICK &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_LEFT_SHOULDER ==
      SDL_GAMEPAD_BUTTON_LEFT_SHOULDER &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_RIGHT_SHOULDER ==
      SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_DPAD_UP == SDL_GAMEPAD_BUTTON_DPAD_UP &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_DPAD_DOWN == SDL_GAMEPAD_BUTTON_DPAD_DOWN &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_DPAD_LEFT == SDL_GAMEPAD_BUTTON_DPAD_LEFT &&
    YGUILIB_SDL3_GAMEPAD_BUTTON_DPAD_RIGHT == SDL_GAMEPAD_BUTTON_DPAD_RIGHT,
  "yguilib_sdl3_GamepadButton must match SDL_GamepadButton"
);

_Static_assert(
  YGUILIB_SDL3_GAMEPAD_AXIS_INVALID == SDL_GAMEPAD_AXIS_INVALID &&
    YGUILIB_SDL3_GAMEPAD_AXIS_LEFTX == SDL_GAMEPAD_AXIS_LEFTX &&
    YGUILIB_SDL3_GAMEPAD_AXIS_LEFTY == SDL_GAMEPAD_AXIS_LEFTY &&
    YGUILIB_SDL3_GAMEPAD_AXIS_RIGHTX == SDL_GAMEPAD_AXIS_RIGHTX &&
    YGUILIB_SDL3_GAMEPAD_AXIS_RIGHTY == SDL_GAMEPAD_AXIS_RIGHTY &&
    YGUILIB_SDL3_GAMEPAD_AXIS_LEFT_TRIGGER == SDL_GAMEPAD_AXIS_LEFT_TRIGGER &&
    YGUILIB_SDL3_GAMEPAD_AXIS_RIGHT_TRIGGER ==
      SDL_GAMEPAD_AXIS_RIGHT_TRIGGER &&
    YGUILIB_SDL3_GAMEPAD_AXIS_COUNT == SDL_GAMEPAD_AXIS_COUNT,
  "yguilib_sdl3_GamepadAxis must match SDL_GamepadAxis"
);

#define YGUILIB_MAX_GAMEPADS 16

typedef struct yguilib_GamepadSlot {
  SDL_JoystickID id;
  SDL_Gamepad *handle;
} yguilib_GamepadSlot;

static int g_sdl_initialized = 0;
static uint32_t g_wake_event_type = 0;
static yguilib_GamepadSlot g_gamepads[YGUILIB_MAX_GAMEPADS];

static void open_gamepad_slot(SDL_JoystickID id) {
  if (id == 0) {
    return;
  }
  for (int i = 0; i < YGUILIB_MAX_GAMEPADS; ++i) {
    if (g_gamepads[i].handle && g_gamepads[i].id == id) {
      return;
    }
  }
  for (int i = 0; i < YGUILIB_MAX_GAMEPADS; ++i) {
    if (!g_gamepads[i].handle) {
      SDL_Gamepad *const gp = SDL_OpenGamepad(id);
      if (gp) {
        g_gamepads[i].id = id;
        g_gamepads[i].handle = gp;
      } else {
        SDL_Log(
          "yguilib: SDL_OpenGamepad(%u) failed: %s",
          (unsigned)id,
          SDL_GetError()
        );
      }
      return;
    }
  }
  SDL_Log(
    "yguilib: gamepad table full (%d), ignoring gamepad %u",
    YGUILIB_MAX_GAMEPADS,
    (unsigned)id
  );
}

static void close_gamepad_slot(SDL_JoystickID id) {
  for (int i = 0; i < YGUILIB_MAX_GAMEPADS; ++i) {
    if (g_gamepads[i].handle && g_gamepads[i].id == id) {
      SDL_CloseGamepad(g_gamepads[i].handle);
      g_gamepads[i].handle = NULL;
      g_gamepads[i].id = 0;
      return;
    }
  }
}

static void close_all_gamepads(void) {
  for (int i = 0; i < YGUILIB_MAX_GAMEPADS; ++i) {
    if (g_gamepads[i].handle) {
      SDL_CloseGamepad(g_gamepads[i].handle);
      g_gamepads[i].handle = NULL;
      g_gamepads[i].id = 0;
    }
  }
}

static void fill_window_size_and_scale(
  uint32_t window_id,
  int fallback_w,
  int fallback_h,
  yguilib_sdl3_Event *dst
) {
  int pw = fallback_w;
  int ph = fallback_h;
  float scale = 1.0f;
  SDL_Window *const win = SDL_GetWindowFromID(window_id);
  if (win) {
    SDL_GetWindowSizeInPixels(win, &pw, &ph);
    scale = SDL_GetWindowDisplayScale(win);
  }
  dst->window.window_id = window_id;
  dst->window.width = pw;
  dst->window.height = ph;
  dst->window.scale = scale;
}

static int convert_window_event(const SDL_Event *src, yguilib_sdl3_Event *dst) {
  switch (src->type) {
    case SDL_EVENT_WINDOW_CLOSE_REQUESTED:
      dst->type = YGUILIB_SDL3_EVENT_WINDOW_CLOSE;
      dst->window.window_id = src->window.windowID;
      return 1;
    case SDL_EVENT_WINDOW_EXPOSED:
      dst->type = YGUILIB_SDL3_EVENT_WINDOW_EXPOSED;
      fill_window_size_and_scale(src->window.windowID, 0, 0, dst);
      return 1;
    case SDL_EVENT_WINDOW_RESIZED:
    case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED:
      dst->type = YGUILIB_SDL3_EVENT_WINDOW_RESIZED;
      fill_window_size_and_scale(
        src->window.windowID,
        (int)src->window.data1,
        (int)src->window.data2,
        dst
      );
      return 1;
    case SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED:
      dst->type = YGUILIB_SDL3_EVENT_WINDOW_DISPLAY_SCALE_CHANGED;
      fill_window_size_and_scale(src->window.windowID, 0, 0, dst);
      return 1;
    case SDL_EVENT_WINDOW_MOUSE_ENTER:
      dst->type = YGUILIB_SDL3_EVENT_WINDOW_MOUSE_ENTER;
      dst->window.window_id = src->window.windowID;
      return 1;
    case SDL_EVENT_WINDOW_MOUSE_LEAVE:
      dst->type = YGUILIB_SDL3_EVENT_WINDOW_MOUSE_LEAVE;
      dst->window.window_id = src->window.windowID;
      return 1;
    case SDL_EVENT_WINDOW_ENTER_FULLSCREEN:
      dst->type = YGUILIB_SDL3_EVENT_WINDOW_ENTER_FULLSCREEN;
      fill_window_size_and_scale(src->window.windowID, 0, 0, dst);
      return 1;
    case SDL_EVENT_WINDOW_FOCUS_LOST:
      dst->type = YGUILIB_SDL3_EVENT_WINDOW_FOCUS_LOST;
      dst->window.window_id = src->window.windowID;
      return 1;
    case SDL_EVENT_WINDOW_LEAVE_FULLSCREEN:
      dst->type = YGUILIB_SDL3_EVENT_WINDOW_LEAVE_FULLSCREEN;
      fill_window_size_and_scale(src->window.windowID, 0, 0, dst);
      return 1;
    default:
      return 0;
  }
}

static int convert_mouse_event(const SDL_Event *src, yguilib_sdl3_Event *dst) {
  switch (src->type) {
    case SDL_EVENT_MOUSE_MOTION:
      dst->type = YGUILIB_SDL3_EVENT_MOUSE_MOTION;
      dst->motion.window_id = src->motion.windowID;
      dst->motion.x = src->motion.x;
      dst->motion.y = src->motion.y;
      dst->motion.state = (uint32_t)src->motion.state;
      dst->motion.xrel = src->motion.xrel;
      dst->motion.yrel = src->motion.yrel;
      return 1;
    case SDL_EVENT_MOUSE_BUTTON_DOWN:
    case SDL_EVENT_MOUSE_BUTTON_UP:
      dst->type = (src->type == SDL_EVENT_MOUSE_BUTTON_DOWN)
        ? YGUILIB_SDL3_EVENT_MOUSE_BUTTON_DOWN
        : YGUILIB_SDL3_EVENT_MOUSE_BUTTON_UP;
      dst->button.window_id = src->button.windowID;
      dst->button.x = src->button.x;
      dst->button.y = src->button.y;
      dst->button.button = src->button.button;
      dst->button.down = (src->type == SDL_EVENT_MOUSE_BUTTON_DOWN) ? 1 : 0;
      dst->button.clicks = src->button.clicks;
      return 1;
    case SDL_EVENT_MOUSE_WHEEL:
      dst->type = YGUILIB_SDL3_EVENT_MOUSE_WHEEL;
      dst->wheel.window_id = src->wheel.windowID;
      dst->wheel.x = src->wheel.x;
      dst->wheel.y = src->wheel.y;
      dst->wheel.mouse_x = src->wheel.mouse_x;
      dst->wheel.mouse_y = src->wheel.mouse_y;
      dst->wheel.direction = (int32_t)src->wheel.direction;
      dst->wheel.integer_x = src->wheel.integer_x;
      dst->wheel.integer_y = src->wheel.integer_y;
      return 1;
    default:
      return 0;
  }
}

static int convert_key_text_event(
  const SDL_Event *src,
  yguilib_sdl3_Event *dst
) {
  switch (src->type) {
    case SDL_EVENT_KEY_DOWN:
    case SDL_EVENT_KEY_UP:
      dst->type = (src->type == SDL_EVENT_KEY_DOWN)
        ? YGUILIB_SDL3_EVENT_KEY_DOWN
        : YGUILIB_SDL3_EVENT_KEY_UP;
      dst->key.window_id = src->key.windowID;
      dst->key.key = (uint32_t)src->key.key;
      dst->key.scancode = (uint32_t)src->key.scancode;
      dst->key.mod = (uint16_t)src->key.mod;
      dst->key.repeat = src->key.repeat ? 1 : 0;
      dst->key.typed_key = (uint32_t)SDL_GetKeyFromScancode(
        src->key.scancode,
        src->key.mod,
        false
      );
      return 1;
    case SDL_EVENT_TEXT_EDITING:
      dst->type = YGUILIB_SDL3_EVENT_TEXT_EDITING;
      dst->text_editing.window_id = src->edit.windowID;
      dst->text_editing.text = src->edit.text;
      dst->text_editing.start = src->edit.start;
      dst->text_editing.length = src->edit.length;
      return 1;
    case SDL_EVENT_TEXT_INPUT:
      dst->type = YGUILIB_SDL3_EVENT_TEXT_INPUT;
      dst->text_input.window_id = src->text.windowID;
      dst->text_input.text = src->text.text;
      return 1;
    default:
      return 0;
  }
}

static int convert_gamepad_event(
  const SDL_Event *src,
  yguilib_sdl3_Event *dst
) {
  switch (src->type) {
    case SDL_EVENT_GAMEPAD_ADDED:
      open_gamepad_slot(src->gdevice.which);
      dst->type = YGUILIB_SDL3_EVENT_GAMEPAD_ADDED;
      dst->gamepad_device.gamepad_id = (uint32_t)src->gdevice.which;
      return 1;
    case SDL_EVENT_GAMEPAD_REMOVED:
      close_gamepad_slot(src->gdevice.which);
      dst->type = YGUILIB_SDL3_EVENT_GAMEPAD_REMOVED;
      dst->gamepad_device.gamepad_id = (uint32_t)src->gdevice.which;
      return 1;
    case SDL_EVENT_GAMEPAD_BUTTON_DOWN:
    case SDL_EVENT_GAMEPAD_BUTTON_UP: {
      const int is_down = (src->type == SDL_EVENT_GAMEPAD_BUTTON_DOWN) ? 1 : 0;
      dst->type = is_down
        ? YGUILIB_SDL3_EVENT_GAMEPAD_BUTTON_DOWN
        : YGUILIB_SDL3_EVENT_GAMEPAD_BUTTON_UP;
      dst->gamepad_button.gamepad_id = (uint32_t)src->gbutton.which;
      dst->gamepad_button.button =
        (src->gbutton.button < (uint8_t)YGUILIB_SDL3_GAMEPAD_BUTTON_COUNT)
        ? (int32_t)src->gbutton.button
        : (int32_t)YGUILIB_SDL3_GAMEPAD_BUTTON_INVALID;
      dst->gamepad_button.down = (uint8_t)is_down;
      return 1;
    }
    case SDL_EVENT_GAMEPAD_AXIS_MOTION:
      dst->type = YGUILIB_SDL3_EVENT_GAMEPAD_AXIS_MOTION;
      dst->gamepad_axis.gamepad_id = (uint32_t)src->gaxis.which;
      dst->gamepad_axis.axis =
        (src->gaxis.axis < (uint8_t)YGUILIB_SDL3_GAMEPAD_AXIS_COUNT)
        ? (int32_t)src->gaxis.axis
        : (int32_t)YGUILIB_SDL3_GAMEPAD_AXIS_INVALID;
      dst->gamepad_axis.value = src->gaxis.value;
      return 1;
    default:
      return 0;
  }
}

/*
 * SDL documents the pinch scale as the change since the last update, but its
 * Wayland and X11 backends (3.4.10) pass on the platform's value, which is
 * the change since the pinch began.
 */
static int pinch_scale_is_total(void) {
  const char *const driver = SDL_GetCurrentVideoDriver();
  return driver
    && (SDL_strcmp(driver, "wayland") == 0 || SDL_strcmp(driver, "x11") == 0);
}

static int convert_pinch_event(const SDL_Event *src, yguilib_sdl3_Event *dst) {
  static float previous_total = 1.0f;
  float scale = src->pinch.scale;
  switch (src->type) {
    case SDL_EVENT_PINCH_BEGIN:
      dst->type = YGUILIB_SDL3_EVENT_PINCH_BEGIN;
      previous_total = 1.0f;
      break;
    case SDL_EVENT_PINCH_UPDATE:
      dst->type = YGUILIB_SDL3_EVENT_PINCH_UPDATE;
      if (pinch_scale_is_total()) {
        scale = yguilib_sdl3_pinch_ratio(&previous_total, scale);
      }
      break;
    case SDL_EVENT_PINCH_END:
      dst->type = YGUILIB_SDL3_EVENT_PINCH_END;
      break;
    default:
      return 0;
  }
  dst->pinch.window_id = src->pinch.windowID;
  dst->pinch.scale = scale;
  return 1;
}

/*
 * Only direct touch devices: a touchpad's fingers are not positions in the
 * window, and its gestures arrive as pinch events.
 */
static int convert_finger_event(
  const SDL_Event *src,
  yguilib_sdl3_Event *dst
) {
  yguilib_sdl3_EventType type;
  switch (src->type) {
    case SDL_EVENT_FINGER_DOWN:
      type = YGUILIB_SDL3_EVENT_FINGER_DOWN;
      break;
    case SDL_EVENT_FINGER_MOTION:
      type = YGUILIB_SDL3_EVENT_FINGER_MOTION;
      break;
    case SDL_EVENT_FINGER_UP:
    case SDL_EVENT_FINGER_CANCELED:
      type = YGUILIB_SDL3_EVENT_FINGER_UP;
      break;
    default:
      return 0;
  }
  if (SDL_GetTouchDeviceType(src->tfinger.touchID) != SDL_TOUCH_DEVICE_DIRECT) {
    return 0;
  }
  SDL_Window *const win = SDL_GetWindowFromID(src->tfinger.windowID);
  int w = 0;
  int h = 0;
  if (!win || !SDL_GetWindowSize(win, &w, &h)) {
    return 0;
  }
  dst->type = type;
  dst->finger.window_id = src->tfinger.windowID;
  dst->finger.touch_id = (uint64_t)src->tfinger.touchID;
  dst->finger.finger_id = (uint64_t)src->tfinger.fingerID;
  dst->finger.x = src->tfinger.x * (float)w;
  dst->finger.y = src->tfinger.y * (float)h;
  return 1;
}

static int convert_sdl_event(const SDL_Event *src, yguilib_sdl3_Event *dst) {
  SDL_zerop(dst);
  if (g_wake_event_type != 0 && src->type == g_wake_event_type) {
    dst->type = YGUILIB_SDL3_EVENT_WAKE;
    return 1;
  }
  if (src->type == SDL_EVENT_QUIT) {
    dst->type = YGUILIB_SDL3_EVENT_QUIT;
    return 1;
  }
  if (convert_window_event(src, dst) || convert_mouse_event(src, dst)
    || convert_key_text_event(src, dst) || convert_gamepad_event(src, dst)
    || convert_pinch_event(src, dst) || convert_finger_event(src, dst)) {
    return 1;
  }
  dst->type = YGUILIB_SDL3_EVENT_UNKNOWN;
  return 1;
}

static uint32_t register_wake_event(void) {
  if (g_wake_event_type != 0 && g_wake_event_type != (uint32_t)-1) {
    return g_wake_event_type;
  }
  uint32_t ev = SDL_RegisterEvents(1);
  if (ev == (uint32_t)-1) {
    return 0;
  }
  g_wake_event_type = ev;
  return g_wake_event_type;
}

int yguilib_sdl3_init(void) {
  if (!g_sdl_initialized) {
    if (!SDL_Init(SDL_INIT_EVENTS | SDL_INIT_VIDEO)) {
      return -1;
    }
    if (!SDL_InitSubSystem(SDL_INIT_GAMEPAD)) {
      SDL_Log(
        "yguilib: SDL_INIT_GAMEPAD failed (%s), continuing without",
        SDL_GetError()
      );
    }
    if (register_wake_event() == 0) {
      close_all_gamepads();
      SDL_Quit();
      return -1;
    }
    g_sdl_initialized = 1;
  }
  return 0;
}

static SDL_Cursor *g_system_cursors[2] = {NULL, NULL};

static void destroy_system_cursors(void) {
  for (int i = 0; i < 2; ++i) {
    if (g_system_cursors[i]) {
      SDL_DestroyCursor(g_system_cursors[i]);
      g_system_cursors[i] = NULL;
    }
  }
}

void yguilib_sdl3_quit(void) {
  if (g_sdl_initialized) {
    destroy_system_cursors();
    close_all_gamepads();
    SDL_Quit();
    g_sdl_initialized = 0;
    g_wake_event_type = 0;
  }
}

int yguilib_sdl3_send_wake_event(void) {
  if (g_wake_event_type == 0 || g_wake_event_type == (uint32_t)-1) {
    return -1;
  }
  SDL_Event event;
  SDL_zero(event);
  event.type = g_wake_event_type;
  return SDL_PushEvent(&event) ? 0 : -1;
}

int yguilib_sdl3_wait_event(yguilib_sdl3_Event *event, int timeout_ms) {
  if (!event) {
    return -1;
  }
  SDL_Event sdl_event;
  bool ok;
  if (timeout_ms < 0) {
    ok = SDL_WaitEvent(&sdl_event);
  } else {
    ok = SDL_WaitEventTimeout(&sdl_event, (Sint32)timeout_ms);
  }
  if (!ok) {
    SDL_zerop(event);
    return 0;
  }
  return convert_sdl_event(&sdl_event, event);
}

int yguilib_sdl3_poll_event(yguilib_sdl3_Event *event) {
  if (!event) {
    return -1;
  }
  SDL_Event sdl_event;
  if (!SDL_PollEvent(&sdl_event)) {
    SDL_zerop(event);
    return 0;
  }
  return convert_sdl_event(&sdl_event, event);
}

static const SDL_WindowFlags window_flags =
  SDL_WINDOW_OPENGL | SDL_WINDOW_RESIZABLE | SDL_WINDOW_HIGH_PIXEL_DENSITY;

/* Requests an 8-bit stencil and, when `msaa` is non-zero, 4x MSAA. */
static void set_framebuffer_attributes(int msaa) {
  SDL_GL_SetAttribute(SDL_GL_STENCIL_SIZE, 8);
  SDL_GL_SetAttribute(SDL_GL_MULTISAMPLEBUFFERS, msaa ? 1 : 0);
  SDL_GL_SetAttribute(SDL_GL_MULTISAMPLESAMPLES, msaa ? 4 : 0);
}

yguilib_sdl3_Window *yguilib_sdl3_create_window(
  const char *title,
  int w,
  int h
) {
  SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_ES);
  SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3);
  SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0);
  set_framebuffer_attributes(1);

  SDL_Window *sdl_win = SDL_CreateWindow(title, w, h, window_flags);
  if (!sdl_win) {
    SDL_Log("yguilib: window with 4x MSAA failed (%s), retrying without",
      SDL_GetError());
    set_framebuffer_attributes(0);
    sdl_win = SDL_CreateWindow(title, w, h, window_flags);
  }
  if (!sdl_win) {
    return NULL;
  }
  SDL_ShowWindow(sdl_win);
  SDL_SyncWindow(sdl_win);
  yguilib_sdl3_Window *win =
    (yguilib_sdl3_Window *)malloc(sizeof(yguilib_sdl3_Window));
  if (!win) {
    SDL_DestroyWindow(sdl_win);
    return NULL;
  }
  win->handle = sdl_win;
  return win;
}

void yguilib_sdl3_destroy_window(yguilib_sdl3_Window *window) {
  if (window) {
    if (window->handle) {
      SDL_DestroyWindow(window->handle);
    }
    free(window);
  }
}

uint32_t yguilib_sdl3_get_window_id(const yguilib_sdl3_Window *window) {
  if (!window || !window->handle) {
    return 0;
  }
  return SDL_GetWindowID(window->handle);
}

int yguilib_sdl3_set_window_size(
  yguilib_sdl3_Window *window,
  int width,
  int height
) {
  if (!window || !window->handle) {
    return -1;
  }
  return SDL_SetWindowSize(window->handle, width, height) ? 0 : -1;
}

int yguilib_sdl3_get_window_size_in_pixels(
  const yguilib_sdl3_Window *window,
  int *width,
  int *height
) {
  if (!window || !window->handle || !width || !height) {
    return -1;
  }
  return SDL_GetWindowSizeInPixels(window->handle, width, height) ? 0 : -1;
}

float yguilib_sdl3_get_window_display_scale(const yguilib_sdl3_Window *window) {
  if (!window || !window->handle) {
    return 0.0f;
  }
  return SDL_GetWindowDisplayScale(window->handle);
}

float yguilib_sdl3_get_window_pixel_density(const yguilib_sdl3_Window *window) {
  if (!window || !window->handle) {
    return 0.0f;
  }
  return SDL_GetWindowPixelDensity(window->handle);
}

int yguilib_sdl3_set_window_fullscreen(
  yguilib_sdl3_Window *window,
  int enabled
) {
  if (!window || !window->handle) {
    return -1;
  }
  return SDL_SetWindowFullscreen(window->handle, enabled != 0) ? 0 : -1;
}

int yguilib_sdl3_is_window_fullscreen(const yguilib_sdl3_Window *window) {
  if (!window || !window->handle) {
    return 0;
  }
  const SDL_WindowFlags flags = SDL_GetWindowFlags(window->handle);
  return (flags & SDL_WINDOW_FULLSCREEN) ? 1 : 0;
}

void yguilib_sdl3_set_window_title(
  yguilib_sdl3_Window *window,
  const char *title
) {
  if (!window || !window->handle || !title) {
    return;
  }
  SDL_SetWindowTitle(window->handle, title);
}

/*
 * Fallback when context creation fails with MSAA requested: retries
 * without MSAA on the same window, then on a recreated window (same
 * title, size and flags) whose SDL handle replaces `window->handle`.
 * Returns NULL when MSAA was not requested or every retry failed.
 */
static SDL_GLContext create_context_without_msaa(
  yguilib_sdl3_Window *window
) {
  int msaa = 0;
  SDL_GL_GetAttribute(SDL_GL_MULTISAMPLEBUFFERS, &msaa);
  if (!msaa) {
    return NULL;
  }
  SDL_Log("yguilib: GL context with 4x MSAA failed (%s), retrying without",
    SDL_GetError());
  set_framebuffer_attributes(0);
  SDL_GLContext ctx = SDL_GL_CreateContext(window->handle);
  if (ctx) {
    return ctx;
  }
  int w = 0;
  int h = 0;
  SDL_GetWindowSize(window->handle, &w, &h);
  const char *const old_title = SDL_GetWindowTitle(window->handle);
  char *const title = SDL_strdup(old_title ? old_title : "");
  SDL_Window *const sdl_win = SDL_CreateWindow(title, w, h, window_flags);
  SDL_free(title);
  if (!sdl_win) {
    return NULL;
  }
  SDL_DestroyWindow(window->handle);
  window->handle = sdl_win;
  SDL_ShowWindow(sdl_win);
  SDL_SyncWindow(sdl_win);
  SDL_Log("yguilib: recreated window without MSAA");
  return SDL_GL_CreateContext(sdl_win);
}

yguilib_sdl3_GLContext *yguilib_sdl3_gl_create_context(
  yguilib_sdl3_Window *window
) {
  if (!window || !window->handle) {
    return NULL;
  }
  SDL_GLContext sdl_ctx = SDL_GL_CreateContext(window->handle);
  if (!sdl_ctx) {
    sdl_ctx = create_context_without_msaa(window);
  }
  if (!sdl_ctx) {
    return NULL;
  }
  yguilib_sdl3_GLContext *ctx =
    (yguilib_sdl3_GLContext *)malloc(sizeof(yguilib_sdl3_GLContext));
  if (!ctx) {
    SDL_GL_DestroyContext(sdl_ctx);
    return NULL;
  }
  ctx->handle = sdl_ctx;
  return ctx;
}

void yguilib_sdl3_gl_destroy_context(yguilib_sdl3_GLContext *context) {
  if (context) {
    if (context->handle) {
      SDL_GL_DestroyContext(context->handle);
    }
    free(context);
  }
}

int yguilib_sdl3_gl_make_current(
  yguilib_sdl3_Window *window,
  yguilib_sdl3_GLContext *context
) {
  if (!window || !window->handle || !context || !context->handle) {
    return -1;
  }
  return SDL_GL_MakeCurrent(window->handle, context->handle) ? 0 : -1;
}

int yguilib_sdl3_gl_swap_window(yguilib_sdl3_Window *window) {
  if (!window || !window->handle) {
    return -1;
  }
  return SDL_GL_SwapWindow(window->handle) ? 0 : -1;
}

int yguilib_sdl3_gl_set_swap_interval(int interval) {
  return SDL_GL_SetSwapInterval(interval) ? 0 : -1;
}

float yguilib_sdl3_get_window_refresh_rate(const yguilib_sdl3_Window *window) {
  if (!window || !window->handle) {
    return 0.0f;
  }
  const SDL_DisplayID display = SDL_GetDisplayForWindow(window->handle);
  const SDL_DisplayMode *mode =
    display ? SDL_GetCurrentDisplayMode(display) : NULL;
  return mode ? mode->refresh_rate : 0.0f;
}

int yguilib_sdl3_is_window_shown(const yguilib_sdl3_Window *window) {
  if (!window || !window->handle) {
    return 0;
  }
  const SDL_WindowFlags unseen =
    SDL_WINDOW_HIDDEN | SDL_WINDOW_MINIMIZED | SDL_WINDOW_OCCLUDED;
  return (SDL_GetWindowFlags(window->handle) & unseen) ? 0 : 1;
}

yguilib_sdl3_GLProc yguilib_sdl3_gl_get_proc_address(const char *proc) {
  return (yguilib_sdl3_GLProc)SDL_GL_GetProcAddress(proc);
}

void yguilib_sdl3_log_priority(
  yguilib_sdl3_LogPriority priority,
  const char *message
) {
  if (message) {
    SDL_LogMessage(
      SDL_LOG_CATEGORY_APPLICATION,
      (SDL_LogPriority)priority,
      "%s",
      message
    );
  }
}

int yguilib_sdl3_start_text_input(yguilib_sdl3_Window *window) {
  if (!window || !window->handle) {
    return -1;
  }
  return SDL_StartTextInput(window->handle) ? 0 : -1;
}

int yguilib_sdl3_set_clipboard_text(const char *text) {
  if (!g_sdl_initialized || !text) {
    return -1;
  }
  return SDL_SetClipboardText(text) ? 0 : -1;
}

char *yguilib_sdl3_get_clipboard_text(void) {
  if (!g_sdl_initialized || !SDL_HasClipboardText()) {
    return NULL;
  }
  char *text = SDL_GetClipboardText();
  if (text && text[0] == '\0') {
    SDL_free(text);
    return NULL;
  }
  return text;
}

void yguilib_sdl3_free(void *p) {
  SDL_free(p);
}

int yguilib_sdl3_stop_text_input(yguilib_sdl3_Window *window) {
  if (!window || !window->handle) {
    return -1;
  }
  return SDL_StopTextInput(window->handle) ? 0 : -1;
}

int yguilib_sdl3_set_text_input_area(
  yguilib_sdl3_Window *window,
  const yguilib_sdl3_Rect *rect,
  int cursor
) {
  if (!window || !window->handle) {
    return -1;
  }
  SDL_Rect sdl_rect;
  const SDL_Rect *p_sdl_rect = NULL;
  if (rect) {
    sdl_rect.x = rect->x;
    sdl_rect.y = rect->y;
    sdl_rect.w = rect->w;
    sdl_rect.h = rect->h;
    p_sdl_rect = &sdl_rect;
  }
  return SDL_SetTextInputArea(window->handle, p_sdl_rect, cursor) ? 0 : -1;
}

const char *yguilib_sdl3_get_key_name(uint32_t key) {
  return SDL_GetKeyName((SDL_Keycode)key);
}

uint32_t yguilib_sdl3_get_key_from_name(const char *name) {
  if (!name) {
    return 0;
  }
  return (uint32_t)SDL_GetKeyFromName(name);
}

const char *yguilib_sdl3_get_scancode_name(uint32_t scancode) {
  return SDL_GetScancodeName((SDL_Scancode)scancode);
}

uint32_t yguilib_sdl3_get_scancode_from_name(const char *name) {
  if (!name) {
    return 0;
  }
  return (uint32_t)SDL_GetScancodeFromName(name);
}

int yguilib_sdl3_capture_mouse(int enabled) {
  if (!g_sdl_initialized) {
    return -1;
  }
  return SDL_CaptureMouse(enabled != 0) ? 0 : -1;
}

int yguilib_sdl3_set_relative_mouse_mode(uint32_t window_id, int enabled) {
  if (!g_sdl_initialized) {
    return -1;
  }
  SDL_Window *win = SDL_GetWindowFromID(window_id);
  if (win == NULL) {
    return -1;
  }
  return SDL_SetWindowRelativeMouseMode(win, enabled != 0) ? 0 : -1;
}

int yguilib_sdl3_warp_mouse_in_window(uint32_t window_id, float x, float y) {
  if (!g_sdl_initialized) {
    return -1;
  }
  SDL_Window *win = SDL_GetWindowFromID(window_id);
  if (win == NULL) {
    return -1;
  }
  SDL_WarpMouseInWindow(win, x, y);
  return 0;
}

const char *yguilib_sdl3_get_gamepad_name(uint32_t gamepad_id) {
  if (!g_sdl_initialized || gamepad_id == 0) {
    return NULL;
  }
  for (int i = 0; i < YGUILIB_MAX_GAMEPADS; ++i) {
    if (g_gamepads[i].handle
        && g_gamepads[i].id == (SDL_JoystickID)gamepad_id) {
      return SDL_GetGamepadName(g_gamepads[i].handle);
    }
  }
  return NULL;
}

int yguilib_sdl3_set_system_cursor(yguilib_sdl3_SystemCursor cursor) {
  if (!g_sdl_initialized) {
    return -1;
  }
  SDL_SystemCursor sdl_cursor;
  int slot = -1;
  switch (cursor) {
    case YGUILIB_SDL3_CURSOR_DEFAULT:
      sdl_cursor = SDL_SYSTEM_CURSOR_DEFAULT;
      slot = 0;
      break;
    case YGUILIB_SDL3_CURSOR_NWSE_RESIZE:
      sdl_cursor = SDL_SYSTEM_CURSOR_NWSE_RESIZE;
      slot = 1;
      break;
    default:
      return -1;
  }
  if (!g_system_cursors[slot]) {
    g_system_cursors[slot] = SDL_CreateSystemCursor(sdl_cursor);
    if (!g_system_cursors[slot]) {
      return -1;
    }
  }
  return SDL_SetCursor(g_system_cursors[slot]) ? 0 : -1;
}
