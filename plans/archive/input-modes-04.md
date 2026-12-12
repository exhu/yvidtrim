# Phase 04: SDL3 Gamepad C Wrapper, D Bindings & `AppEvent` Gamepad Events

## Goal
Add SDL3 gamepad support to `yguilib`'s private C wrapper (`yguilib_sdl3`),
its D bindings (`yguilib.clibs.sdl3`), a new `yguilib.events.gamepad` module,
and `AppEvent` gamepad event kinds (`added`, `removed`, `buttonDown`,
`buttonUp`, `axisMotion`).

## Guidelines
- Read `.agents/skills/wrap-c-lib/SKILL.md` and `codestyle.md` before editing!
- Never import C headers directly in D; all SDL3 gamepad calls go through
  `yguilib/yguilib-clibs/yguilib_sdl3.[h|c]` with `yguilib_sdl3_` prefix,
  explicit NULL docs, `_Static_assert`s against SDL3 enums, and C tests in
  `yguilib_sdl3_test.c`.
- Keep `yguilib/` independent of `source/yvidtrim/`.

## Tasks

### 1. Extend C wrapper: `yguilib/yguilib-clibs/yguilib_sdl3.[h|c]`
- In `yguilib_sdl3.h`:
  - Add event types to `yguilib_sdl3_EventType`:
    - `YGUILIB_SDL3_EVENT_GAMEPAD_ADDED`
    - `YGUILIB_SDL3_EVENT_GAMEPAD_REMOVED`
    - `YGUILIB_SDL3_EVENT_GAMEPAD_BUTTON_DOWN`
    - `YGUILIB_SDL3_EVENT_GAMEPAD_BUTTON_UP`
    - `YGUILIB_SDL3_EVENT_GAMEPAD_AXIS_MOTION`
  - Add `yguilib_sdl3_GamepadButton` enum matching `SDL_GamepadButton`:
    `INVALID = -1`, `SOUTH = 0`, `EAST`, `WEST`, `NORTH`, `BACK`, `GUIDE`,
    `START`, `LEFT_STICK`, `RIGHT_STICK`, `LEFT_SHOULDER`, `RIGHT_SHOULDER`,
    `DPAD_UP`, `DPAD_DOWN`, `DPAD_LEFT`, `DPAD_RIGHT`, `COUNT`.
  - Add `yguilib_sdl3_GamepadAxis` enum matching `SDL_GamepadAxis`:
    `INVALID = -1`, `LEFTX = 0`, `LEFTY`, `RIGHTX`, `RIGHTY`, `LEFT_TRIGGER`,
    `RIGHT_TRIGGER`, `COUNT`.
  - Add POD event structs:
    - `yguilib_sdl3_GamepadDeviceEvent { type; uint32_t gamepad_id; }`
    - `yguilib_sdl3_GamepadButtonEvent { type; uint32_t gamepad_id; int32_t button; uint8_t down; }`
    - `yguilib_sdl3_GamepadAxisEvent { type; uint32_t gamepad_id; int32_t axis; int16_t value; }`
  - Add fields `gamepad_device`, `gamepad_button`, `gamepad_axis` to union
    `yguilib_sdl3_Event`.
  - Optionally add `const char *yguilib_sdl3_get_gamepad_name(uint32_t gamepad_id);`
    (returns NULL if unknown/closed).
- In `yguilib_sdl3.c`:
  - Add `_Static_assert`s verifying all `yguilib_sdl3_GamepadButton` and
    `yguilib_sdl3_GamepadAxis` values match `SDL_GAMEPAD_BUTTON_*` /
    `SDL_GAMEPAD_AXIS_*`.
  - In `yguilib_sdl3_init()`: initialize `SDL_INIT_GAMEPAD` (if
    `SDL_InitSubSystem(SDL_INIT_GAMEPAD)` fails, log via `SDL_Log` and
    continue so headless environments without gamepad drivers still work).
  - Track open `SDL_Gamepad *` handles in a small static table (e.g. max 16
    slots `{ SDL_JoystickID id; SDL_Gamepad *handle; }`):
    - On `SDL_EVENT_GAMEPAD_ADDED`: call `SDL_OpenGamepad(src->gdevice.which)`
      and store in table; emit `YGUILIB_SDL3_EVENT_GAMEPAD_ADDED`.
    - On `SDL_EVENT_GAMEPAD_REMOVED`: close handle and clear slot; emit
      `YGUILIB_SDL3_EVENT_GAMEPAD_REMOVED`.
    - On `SDL_EVENT_GAMEPAD_BUTTON_DOWN` / `_UP`: convert to
      `YGUILIB_SDL3_EVENT_GAMEPAD_BUTTON_DOWN` / `_UP`.
    - On `SDL_EVENT_GAMEPAD_AXIS_MOTION`: convert to
      `YGUILIB_SDL3_EVENT_GAMEPAD_AXIS_MOTION`.
    - In `yguilib_sdl3_quit()`: close all open `SDL_Gamepad *` handles and
      reset the table before `SDL_Quit()`.
- In `yguilib_sdl3_test.c`:
  - Add tests verifying gamepad enum values, `yguilib_sdl3_get_gamepad_name(0)`
    returns NULL safely, and init/quit cycle succeeds cleanly.

### 2. Update D bindings: `yguilib/source/yguilib/clibs/sdl3.d`
- Mirror `yguilib_sdl3_EventType`, `yguilib_sdl3_GamepadButton`,
  `yguilib_sdl3_GamepadAxis`, the 3 gamepad event structs, union fields, and
  `yguilib_sdl3_get_gamepad_name`.

### 3. New module: `yguilib/source/yguilib/events/gamepad.d`
- Module `yguilib.events.gamepad`.
- `alias GamepadButton = yguilib_sdl3_GamepadButton;`
- `alias GamepadAxis = yguilib_sdl3_GamepadAxis;`
- `string gamepadButtonName(GamepadButton btn)` (e.g. `"Pad A"`, `"Pad B"`,
  `"Pad X"`, `"Pad Y"`, `"Pad LB"`, `"Pad RB"`, `"Pad Start"`, `"Pad Back"`,
  `"Pad D-Up"`, etc.).
- `GamepadButton gamepadButtonFromName(string name)` (returns `invalid` if
  unknown; case-insensitive or exact canonical name, with round-trip unittest).
- `string gamepadAxisName(GamepadAxis axis)`.
- `float normalizeGamepadAxis(short rawValue)` (maps `short.min..short.max`
  into `-1.0f..1.0f` clamped).

### 4. Extend `AppEvent` & `sdl_events.d`
- `yguilib/source/yguilib/events/app_event.d`:
  - Add `Kind`: `gamepadAdded`, `gamepadRemoved`, `gamepadButtonDown`,
    `gamepadButtonUp`, `gamepadAxisMotion`.
  - Add `isGamepadEvent() const nothrow @safe`.
  - Add payload structs:
    - `GamepadDeviceData { uint gamepadId = 0; }`
    - `GamepadButtonData { uint gamepadId = 0; GamepadButton button; bool down = false; }`
    - `GamepadAxisData { uint gamepadId = 0; GamepadAxis axis; short value = 0; float normalized = 0.0f; }`
  - Add union fields, factory methods (`gamepadDeviceEvent`,
    `gamepadButtonEvent`, `gamepadAxisEvent`), and getters (`getGamepadDevice`,
    `getGamepadButton`, `getGamepadAxis`) with assertions.
- `yguilib/source/yguilib/events/internal/sdl_events.d`:
  - Translate the 5 new `yguilib_sdl3_EventType` cases to `AppEvent`.
- `yguilib/source/yguilib/internal/uisystem_impl.d`:
  - Include `event.isGamepadEvent()` in `dispatchToControllers`'s
    `inputBlocked` check so raw gamepad events respect blocking contexts too.
- Add D `unittest`s in `gamepad.d`, `app_event.d`, and `sdl_events.d`.

## Verification
Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
All static checks, Meson C build + C tests, and D builds/unittests must pass.
