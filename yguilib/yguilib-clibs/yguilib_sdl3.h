#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum yguilib_sdl3_EventType {
  YGUILIB_SDL3_EVENT_NONE = 0,
  YGUILIB_SDL3_EVENT_QUIT,
  YGUILIB_SDL3_EVENT_WINDOW_CLOSE,
  YGUILIB_SDL3_EVENT_WINDOW_RESIZED,
  YGUILIB_SDL3_EVENT_WINDOW_EXPOSED,
  YGUILIB_SDL3_EVENT_WINDOW_DISPLAY_SCALE_CHANGED,
  YGUILIB_SDL3_EVENT_WINDOW_MOUSE_ENTER,
  YGUILIB_SDL3_EVENT_WINDOW_MOUSE_LEAVE,
  YGUILIB_SDL3_EVENT_WINDOW_ENTER_FULLSCREEN,
  YGUILIB_SDL3_EVENT_WINDOW_LEAVE_FULLSCREEN,
  YGUILIB_SDL3_EVENT_WINDOW_FOCUS_LOST,
  YGUILIB_SDL3_EVENT_MOUSE_MOTION,
  YGUILIB_SDL3_EVENT_MOUSE_BUTTON_DOWN,
  YGUILIB_SDL3_EVENT_MOUSE_BUTTON_UP,
  YGUILIB_SDL3_EVENT_MOUSE_WHEEL,
  YGUILIB_SDL3_EVENT_KEY_DOWN,
  YGUILIB_SDL3_EVENT_KEY_UP,
  YGUILIB_SDL3_EVENT_TEXT_EDITING,
  YGUILIB_SDL3_EVENT_TEXT_INPUT,
  YGUILIB_SDL3_EVENT_GAMEPAD_ADDED,
  YGUILIB_SDL3_EVENT_GAMEPAD_REMOVED,
  YGUILIB_SDL3_EVENT_GAMEPAD_BUTTON_DOWN,
  YGUILIB_SDL3_EVENT_GAMEPAD_BUTTON_UP,
  YGUILIB_SDL3_EVENT_GAMEPAD_AXIS_MOTION,
  YGUILIB_SDL3_EVENT_PINCH_BEGIN,
  YGUILIB_SDL3_EVENT_PINCH_UPDATE,
  YGUILIB_SDL3_EVENT_PINCH_END,
  YGUILIB_SDL3_EVENT_FINGER_DOWN,
  YGUILIB_SDL3_EVENT_FINGER_MOTION,
  YGUILIB_SDL3_EVENT_FINGER_UP,
  YGUILIB_SDL3_EVENT_WAKE,
  YGUILIB_SDL3_EVENT_UNKNOWN,
} yguilib_sdl3_EventType;

typedef enum yguilib_sdl3_GamepadButton {
  YGUILIB_SDL3_GAMEPAD_BUTTON_INVALID = -1,
  YGUILIB_SDL3_GAMEPAD_BUTTON_SOUTH = 0,
  YGUILIB_SDL3_GAMEPAD_BUTTON_EAST,
  YGUILIB_SDL3_GAMEPAD_BUTTON_WEST,
  YGUILIB_SDL3_GAMEPAD_BUTTON_NORTH,
  YGUILIB_SDL3_GAMEPAD_BUTTON_BACK,
  YGUILIB_SDL3_GAMEPAD_BUTTON_GUIDE,
  YGUILIB_SDL3_GAMEPAD_BUTTON_START,
  YGUILIB_SDL3_GAMEPAD_BUTTON_LEFT_STICK,
  YGUILIB_SDL3_GAMEPAD_BUTTON_RIGHT_STICK,
  YGUILIB_SDL3_GAMEPAD_BUTTON_LEFT_SHOULDER,
  YGUILIB_SDL3_GAMEPAD_BUTTON_RIGHT_SHOULDER,
  YGUILIB_SDL3_GAMEPAD_BUTTON_DPAD_UP,
  YGUILIB_SDL3_GAMEPAD_BUTTON_DPAD_DOWN,
  YGUILIB_SDL3_GAMEPAD_BUTTON_DPAD_LEFT,
  YGUILIB_SDL3_GAMEPAD_BUTTON_DPAD_RIGHT,
  YGUILIB_SDL3_GAMEPAD_BUTTON_COUNT,
} yguilib_sdl3_GamepadButton;

typedef enum yguilib_sdl3_GamepadAxis {
  YGUILIB_SDL3_GAMEPAD_AXIS_INVALID = -1,
  YGUILIB_SDL3_GAMEPAD_AXIS_LEFTX = 0,
  YGUILIB_SDL3_GAMEPAD_AXIS_LEFTY,
  YGUILIB_SDL3_GAMEPAD_AXIS_RIGHTX,
  YGUILIB_SDL3_GAMEPAD_AXIS_RIGHTY,
  YGUILIB_SDL3_GAMEPAD_AXIS_LEFT_TRIGGER,
  YGUILIB_SDL3_GAMEPAD_AXIS_RIGHT_TRIGGER,
  YGUILIB_SDL3_GAMEPAD_AXIS_COUNT,
} yguilib_sdl3_GamepadAxis;

typedef struct yguilib_sdl3_Rect {
  int32_t x;
  int32_t y;
  int32_t w;
  int32_t h;
} yguilib_sdl3_Rect;

typedef struct yguilib_sdl3_WindowEvent {
  yguilib_sdl3_EventType type;
  uint32_t window_id;
  int32_t width;
  int32_t height;
  float scale;
} yguilib_sdl3_WindowEvent;

typedef struct yguilib_sdl3_MouseMotionEvent {
  yguilib_sdl3_EventType type;
  uint32_t window_id;
  float x;
  float y;
  uint32_t state;
  float xrel;
  float yrel;
} yguilib_sdl3_MouseMotionEvent;

typedef struct yguilib_sdl3_MouseButtonEvent {
  yguilib_sdl3_EventType type;
  uint32_t window_id;
  float x;
  float y;
  uint8_t button;
  uint8_t down;
  uint8_t clicks;
  uint8_t padding;
} yguilib_sdl3_MouseButtonEvent;

typedef struct yguilib_sdl3_MouseWheelEvent {
  yguilib_sdl3_EventType type;
  uint32_t window_id;
  float x;
  float y;
  float mouse_x;
  float mouse_y;
  int32_t direction;
  int32_t integer_x;
  int32_t integer_y;
} yguilib_sdl3_MouseWheelEvent;

typedef struct yguilib_sdl3_KeyEvent {
  yguilib_sdl3_EventType type;
  uint32_t window_id;
  uint32_t key;
  uint32_t scancode;
  uint16_t mod;
  uint8_t repeat;
  uint8_t padding;
  /**
   * Keycode in the actual keyboard layout with the modifiers of the event. The
   * `key` member is Latin in a non-Latin layout and ignores the modifiers.
   */
  uint32_t typed_key;
} yguilib_sdl3_KeyEvent;

typedef struct yguilib_sdl3_TextEditingEvent {
  yguilib_sdl3_EventType type;
  uint32_t window_id;
  const char *text;
  int32_t start;
  int32_t length;
} yguilib_sdl3_TextEditingEvent;

typedef struct yguilib_sdl3_TextInputEvent {
  yguilib_sdl3_EventType type;
  uint32_t window_id;
  const char *text;
} yguilib_sdl3_TextInputEvent;

typedef struct yguilib_sdl3_GamepadDeviceEvent {
  yguilib_sdl3_EventType type;
  uint32_t gamepad_id;
} yguilib_sdl3_GamepadDeviceEvent;

typedef struct yguilib_sdl3_GamepadButtonEvent {
  yguilib_sdl3_EventType type;
  uint32_t gamepad_id;
  int32_t button;
  uint8_t down;
  uint8_t padding[3];
} yguilib_sdl3_GamepadButtonEvent;

typedef struct yguilib_sdl3_GamepadAxisEvent {
  yguilib_sdl3_EventType type;
  uint32_t gamepad_id;
  int32_t axis;
  int16_t value;
  int16_t padding;
} yguilib_sdl3_GamepadAxisEvent;

/** Pinch gesture reported by the platform (e.g. a touchpad). */
typedef struct yguilib_sdl3_PinchEvent {
  yguilib_sdl3_EventType type;
  uint32_t window_id;
  /** Scale ratio since the previous update; > 1 zooms in. */
  float scale;
} yguilib_sdl3_PinchEvent;

/**
 * Finger on a direct touch device (a touchscreen); other touch devices are
 * reported as unknown events. FINGER_UP also stands for a canceled finger.
 */
typedef struct yguilib_sdl3_FingerEvent {
  yguilib_sdl3_EventType type;
  uint32_t window_id;
  uint64_t touch_id;
  uint64_t finger_id;
  /** Position in window coordinates, like the mouse events. */
  float x;
  float y;
} yguilib_sdl3_FingerEvent;

typedef union yguilib_sdl3_Event {
  yguilib_sdl3_EventType type;
  yguilib_sdl3_WindowEvent window;
  yguilib_sdl3_MouseMotionEvent motion;
  yguilib_sdl3_MouseButtonEvent button;
  yguilib_sdl3_MouseWheelEvent wheel;
  yguilib_sdl3_KeyEvent key;
  yguilib_sdl3_TextEditingEvent text_editing;
  yguilib_sdl3_TextInputEvent text_input;
  yguilib_sdl3_GamepadDeviceEvent gamepad_device;
  yguilib_sdl3_GamepadButtonEvent gamepad_button;
  yguilib_sdl3_GamepadAxisEvent gamepad_axis;
  yguilib_sdl3_PinchEvent pinch;
  yguilib_sdl3_FingerEvent finger;
} yguilib_sdl3_Event;

/**
 * Initializes SDL events and video subsystems and registers the wake event.
 *
 * @return 0 on success, or -1 on initialization failure.
 */
int yguilib_sdl3_init(void);

/**
 * Cleans up and shuts down SDL subsystems.
 */
void yguilib_sdl3_quit(void);

/**
 * Pushes a custom wake event to the SDL event queue.
 * Safe to call from any thread.
 *
 * @return 0 on success, or -1 on failure (e.g. queue full or not initialized).
 */
int yguilib_sdl3_send_wake_event(void);

/**
 * Waits for an SDL event, converting supported events to yguilib_sdl3_Event.
 * If timeout_ms < 0, blocks indefinitely until an event arrives.
 * If timeout_ms >= 0, waits up to timeout_ms milliseconds.
 *
 * @param event Pointer to destination event structure (must not be NULL).
 * @param timeout_ms Maximum time to wait in ms (<0 for infinite).
 * @return 1 if an event was retrieved, 0 if timeout elapsed with no event,
 *         or -1 on error.
 */
int yguilib_sdl3_wait_event(yguilib_sdl3_Event *event, int timeout_ms);

/**
 * Polls for pending SDL events without blocking.
 *
 * @param event Pointer to destination event structure (must not be NULL).
 * @return 1 if an event was retrieved, 0 if no event is pending,
 *         or -1 on error.
 */
int yguilib_sdl3_poll_event(yguilib_sdl3_Event *event);

typedef struct yguilib_sdl3_Window yguilib_sdl3_Window;
typedef struct yguilib_sdl3_GLContext yguilib_sdl3_GLContext;

/**
 * Creates an SDL window configured for OpenGL ES 3.0.
 *
 * Sets SDL OpenGL attributes for OpenGL ES 3.0 with an 8-bit stencil and
 * 4x MSAA and creates the window with the SDL_WINDOW_OPENGL flag. If that
 * fails, retries without MSAA (logged with SDL_Log).
 *
 * @param title Window title (UTF-8).
 * @param w Window width in pixels.
 * @param h Window height in pixels.
 * @return Pointer to yguilib_sdl3_Window on success, or NULL on failure.
 */
yguilib_sdl3_Window *yguilib_sdl3_create_window(
  const char *title,
  int w,
  int h
);

/**
 * Destroys an SDL window created by yguilib_sdl3_create_window.
 *
 * @param window Pointer to the window handle to destroy (NULL is ignored).
 */
void yguilib_sdl3_destroy_window(yguilib_sdl3_Window *window);

/**
 * Gets the SDL window ID for the given window.
 *
 * @param window Pointer to the window handle (NULL returns 0).
 * @return Window ID, or 0 on error.
 */
uint32_t yguilib_sdl3_get_window_id(const yguilib_sdl3_Window *window);

/**
 * Sets the window size in pixels / screen coordinates.
 *
 * @param window Pointer to the window handle.
 * @param width New width.
 * @param height New height.
 * @return 0 on success, or -1 on failure.
 */
int yguilib_sdl3_set_window_size(
  yguilib_sdl3_Window *window,
  int width,
  int height
);

/**
 * Gets the size of the window in pixels.
 *
 * @param window Pointer to the window handle.
 * @param width Pointer to int receiving width.
 * @param height Pointer to int receiving height.
 * @return 0 on success, or -1 on failure.
 */
int yguilib_sdl3_get_window_size_in_pixels(
  const yguilib_sdl3_Window *window,
  int *width,
  int *height
);

/**
 * Gets the display scale factor for the given window.
 *
 * @param window Pointer to the window handle (NULL returns 0.0f).
 * @return Display scale factor (e.g. 1.0 for 100%, 2.0 for 200%), or
 *         0.0f on failure.
 */
float yguilib_sdl3_get_window_display_scale(const yguilib_sdl3_Window *window);

/**
 * Gets the number of pixels per window coordinate of the given window.
 *
 * @param window Pointer to the window handle (NULL returns 0.0f).
 * @return Pixel density (e.g. 1.0, or 2.0 on a HiDPI surface), or 0.0f on
 *         failure.
 */
float yguilib_sdl3_get_window_pixel_density(const yguilib_sdl3_Window *window);

/**
 * Sets whether the window is in fullscreen mode.
 *
 * @param window Pointer to the window handle (NULL returns -1).
 * @param enabled Non-zero to enter fullscreen, 0 to leave fullscreen.
 * @return 0 on success, or -1 on failure.
 */
int yguilib_sdl3_set_window_fullscreen(
  yguilib_sdl3_Window *window,
  int enabled
);

/**
 * Checks whether the window is currently in fullscreen mode.
 *
 * @param window Pointer to the window handle (NULL returns 0).
 * @return 1 if fullscreen, 0 otherwise.
 */
int yguilib_sdl3_is_window_fullscreen(const yguilib_sdl3_Window *window);

/**
 * Sets the window title.
 *
 * @param window Pointer to the window handle (NULL is ignored).
 * @param title New UTF-8 title string (NULL is ignored).
 */
void yguilib_sdl3_set_window_title(
  yguilib_sdl3_Window *window,
  const char *title
);

/**
 * Creates an OpenGL ES 3.0 context for the given window.
 *
 * If creation fails while MSAA is requested, retries without MSAA, first
 * on the same window and then on a recreated window; in the latter case
 * the window's id changes, so query it after this call.
 *
 * @param window Pointer to the window handle (must not be NULL).
 * @return Pointer to yguilib_sdl3_GLContext on success, or NULL on failure.
 */
yguilib_sdl3_GLContext *yguilib_sdl3_gl_create_context(
  yguilib_sdl3_Window *window
);

/**
 * Destroys an OpenGL context created by yguilib_sdl3_gl_create_context.
 *
 * @param context Pointer to the context handle to destroy (NULL is ignored).
 */
void yguilib_sdl3_gl_destroy_context(yguilib_sdl3_GLContext *context);

/**
 * Makes the specified OpenGL context current on the given window.
 *
 * @param window Pointer to the window handle (must not be NULL).
 * @param context Pointer to the GL context handle (must not be NULL).
 * @return 0 on success, or -1 on failure.
 */
int yguilib_sdl3_gl_make_current(
  yguilib_sdl3_Window *window,
  yguilib_sdl3_GLContext *context
);

/**
 * Swaps the OpenGL display buffers for the specified window.
 *
 * @param window Pointer to the window handle (must not be NULL).
 * @return 0 on success, or -1 on failure.
 */
int yguilib_sdl3_gl_swap_window(yguilib_sdl3_Window *window);

/**
 * Sets whether buffer swaps of the current OpenGL context wait for the display.
 *
 * @param interval 1 to wait for the vertical retrace, 0 not to wait.
 * @return 0 on success, or -1 if unsupported or without a current context.
 */
int yguilib_sdl3_gl_set_swap_interval(int interval);

/**
 * Gets the refresh rate of the display that shows the given window.
 *
 * @param window Pointer to the window handle (NULL returns 0.0f).
 * @return Refresh rate in Hz, or 0.0f if unknown.
 */
float yguilib_sdl3_get_window_refresh_rate(const yguilib_sdl3_Window *window);

/**
 * Checks whether the user can see the window: it is not hidden, minimized or
 * reported as fully covered.
 *
 * @param window Pointer to the window handle (NULL returns 0).
 * @return 1 if shown, 0 otherwise.
 */
int yguilib_sdl3_is_window_shown(const yguilib_sdl3_Window *window);

typedef void (*yguilib_sdl3_GLProc)(void);

/**
 * Gets the address of an OpenGL ES function.
 *
 * @param proc Function name (UTF-8).
 * @return Function pointer, or NULL if unavailable.
 */
yguilib_sdl3_GLProc yguilib_sdl3_gl_get_proc_address(const char *proc);

typedef enum yguilib_sdl3_LogPriority {
  YGUILIB_SDL3_LOG_PRIORITY_TRACE = 1,
  YGUILIB_SDL3_LOG_PRIORITY_VERBOSE = 2,
  YGUILIB_SDL3_LOG_PRIORITY_DEBUG = 3,
  YGUILIB_SDL3_LOG_PRIORITY_INFO = 4,
  YGUILIB_SDL3_LOG_PRIORITY_WARN = 5,
  YGUILIB_SDL3_LOG_PRIORITY_ERROR = 6,
  YGUILIB_SDL3_LOG_PRIORITY_CRITICAL = 7,
} yguilib_sdl3_LogPriority;

/**
 * Logs a message with specified priority using SDL_LogMessage.
 *
 * @param priority Log priority level.
 * @param message Null-terminated UTF-8 message (NULL is ignored).
 */
void yguilib_sdl3_log_priority(
  yguilib_sdl3_LogPriority priority,
  const char *message
);

/**
 * Starts accepting Unicode text input in the given window.
 *
 * @param window Pointer to the window handle (must not be NULL).
 * @return 0 on success, or -1 on failure.
 */
int yguilib_sdl3_start_text_input(yguilib_sdl3_Window *window);

/**
 * Puts UTF-8 text on the system clipboard; empty text clears it.
 *
 * @param text Null-terminated UTF-8 text (NULL fails).
 * @return 0 on success, or -1 if SDL is not initialized, text is NULL, or
 *   SDL fails.
 */
int yguilib_sdl3_set_clipboard_text(const char *text);

/**
 * Gets UTF-8 text from the system clipboard.
 *
 * @return Newly allocated null-terminated UTF-8 text the caller frees with
 *   yguilib_sdl3_free, or NULL if SDL is not initialized or the clipboard
 *   has no (or empty) text.
 */
char *yguilib_sdl3_get_clipboard_text(void);

/**
 * Frees memory allocated by SDL and returned by this wrapper.
 *
 * @param p Pointer to free (NULL is ignored).
 */
void yguilib_sdl3_free(void *p);

/**
 * Stops accepting Unicode text input in the given window.
 *
 * @param window Pointer to the window handle (must not be NULL).
 * @return 0 on success, or -1 on failure.
 */
int yguilib_sdl3_stop_text_input(yguilib_sdl3_Window *window);

/**
 * Sets the rectangle used to type Unicode text input and position IME candidate
 * windows.
 *
 * @param window Pointer to the window handle.
 * @param rect Pointer to the area rectangle, or NULL to clear it.
 * @param cursor Cursor offset relative to rect->x.
 * @return 0 on success, or -1 on failure.
 */
int yguilib_sdl3_set_text_input_area(
  yguilib_sdl3_Window *window,
  const yguilib_sdl3_Rect *rect,
  int cursor
);

/**
 * Gets a human-readable name for a key.
 *
 * @param key The keycode value.
 * @return Pointer to UTF-8 name string, or "" if not found.
 */
const char *yguilib_sdl3_get_key_name(uint32_t key);

/**
 * Gets a key code from a human-readable name.
 *
 * @param name UTF-8 key name (must not be NULL).
 * @return Key code, or 0 if not recognized.
 */
uint32_t yguilib_sdl3_get_key_from_name(const char *name);

/**
 * Gets a human-readable name for a scancode.
 *
 * @param scancode The scancode value.
 * @return Non-NULL pointer to a UTF-8 name, or "" if not found.
 */
const char *yguilib_sdl3_get_scancode_name(uint32_t scancode);

/**
 * Gets a scancode from a human-readable name.
 *
 * @param name UTF-8 scancode name; NULL returns 0.
 * @return Scancode, or 0 if not recognized.
 */
uint32_t yguilib_sdl3_get_scancode_from_name(const char *name);

/**
 * Enables or disables mouse capture for the current window to track mouse
 * position and button state outside window bounds during dragging.
 *
 * @param enabled Non-zero to enable capture, 0 to disable capture.
 * @return 0 on success, or -1 on failure.
 */
int yguilib_sdl3_capture_mouse(int enabled);

/**
 * Enables or disables SDL relative mouse mode for a window. While enabled the
 * cursor is hidden and confined, and motion is reported as relative deltas.
 *
 * @param window_id SDL window id of the target window.
 * @param enabled Non-zero to enable relative mode, 0 to disable it.
 * @return 0 on success, or -1 on failure.
 */
int yguilib_sdl3_set_relative_mouse_mode(uint32_t window_id, int enabled);

/**
 * Moves the mouse cursor to a window-relative position.
 *
 * @param window_id SDL window id of the target window.
 * @param x Window-relative X coordinate.
 * @param y Window-relative Y coordinate.
 * @return 0 on success, or -1 on failure.
 */
int yguilib_sdl3_warp_mouse_in_window(uint32_t window_id, float x, float y);

/**
 * Gets the human-readable name for an open gamepad.
 *
 * @param gamepad_id Gamepad instance ID.
 * @return Borrowed UTF-8 name string, or NULL if unknown or closed.
 */
const char *yguilib_sdl3_get_gamepad_name(uint32_t gamepad_id);

typedef enum yguilib_sdl3_SystemCursor {
  YGUILIB_SDL3_CURSOR_DEFAULT = 0,
  YGUILIB_SDL3_CURSOR_NWSE_RESIZE = 1
} yguilib_sdl3_SystemCursor;

/**
 * Sets the active OS mouse cursor to a standard system cursor.
 *
 * @param cursor System cursor identifier.
 * @return 0 on success, or -1 if uninitialized, invalid, or SDL fails.
 */
int yguilib_sdl3_set_system_cursor(yguilib_sdl3_SystemCursor cursor);

#ifdef __cplusplus
}
#endif

