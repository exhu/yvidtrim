# Phase 03: Fullscreen Support in `yguilib` & Audio Mute in `yvidtrim`

Read `codestyle.md` and `.agents/skills/wrap-c-lib/SKILL.md` before coding.
Do NOT run `git commit` in this phase; implement all changes, add unit tests,
and run the verification commands below.

## Constraints
- `yguilib/` must remain completely independent of `yvidtrim/` and `guidemo/`.
- No `out` params, no default param values, no overloaded functions, no
  `get`/`set` prefixes.
- Every C wrapper header function taking/returning pointers must document
  explicit `NULL` behavior.
- Update ALL interface implementations (`UiSystem`, `AudioSink`,
  `TransportHost`), including test mocks in `guidemo` and `yvidtrim`.

## Part A: `yguilib` Fullscreen

### 1. `yguilib/yguilib-clibs/yguilib_sdl3.h`, `.c`, `_test.c`
- In `yguilib_sdl3_EventType`, add right after
  `YGUILIB_SDL3_EVENT_WINDOW_MOUSE_LEAVE`:
  - `YGUILIB_SDL3_EVENT_WINDOW_ENTER_FULLSCREEN`
  - `YGUILIB_SDL3_EVENT_WINDOW_LEAVE_FULLSCREEN`
- Declare in `yguilib_sdl3.h` with explicit NULL docs:
  - `int yguilib_sdl3_set_window_fullscreen(yguilib_sdl3_Window *window, int
    enabled);` (NULL returns -1; returns 0 on success or -1 on failure).
  - `int yguilib_sdl3_is_window_fullscreen(const yguilib_sdl3_Window *window);`
    (NULL returns 0; returns 1 if fullscreen, 0 otherwise).
- In `yguilib_sdl3.c`:
  - In `convert_window_event`, handle `SDL_EVENT_WINDOW_ENTER_FULLSCREEN` and
    `SDL_EVENT_WINDOW_LEAVE_FULLSCREEN`, calling `fill_window_size_and_scale`.
  - Implement `yguilib_sdl3_set_window_fullscreen` via `SDL_SetWindowFullscreen`
    and `yguilib_sdl3_is_window_fullscreen` via `SDL_GetWindowFlags` and
    `SDL_WINDOW_FULLSCREEN`.
- In `yguilib_sdl3_test.c`: assert NULL guards (`set` returns -1, `is` returns
  0), and exercise `set_window_fullscreen` / `is_window_fullscreen` on `win`.

### 2. `yguilib/source/yguilib/clibs/sdl3.d`, `events/package.d`, `sdl_events.d`
- Mirror `windowEnterFullscreen`, `windowLeaveFullscreen` in
  `yguilib_sdl3_EventType` in exact matching order.
- Add `extern(C) nothrow @nogc` bindings for
  `yguilib_sdl3_set_window_fullscreen` and `yguilib_sdl3_is_window_fullscreen`,
  plus NULL-guard asserts in `unittest`.
- Add `windowEnterFullscreen` and `windowLeaveFullscreen` to `AppEvent.Kind` in
  `events/package.d`, include both in `isWindowKind` and `isWindowRedrawKind`,
  convert both in `events/internal/sdl_events.d` (copying `windowId`, `width`,
  `height`, `scale`), and add unit tests in both modules.

### 3. `Window`, `UiSystem`, `UiSystemImpl`, and `guidemo` mocks
- In `yguilib/source/yguilib/window.d`:
  - Add `bool isFullscreen() const { return fFullscreen; }` and
    `void fullscreen(bool enabled)` (updates `fFullscreen` and calls
    `yguilib_sdl3_set_window_fullscreen` when `handle !is null`).
  - In `create()`: if `fFullscreen`, apply `yguilib_sdl3_set_window_fullscreen`.
  - In `handleWindowEvent`: update `fFullscreen` on `windowEnterFullscreen` /
    `windowLeaveFullscreen` and call `onResize` if pixel size changed.
  - Add unit tests in `window.d`.
- In `yguilib/source/yguilib/uisystem.d` (`UiSystem` interface): add
  `bool isFullscreen() const;` and `void fullscreen(bool enabled);`.
- In `yguilib/source/yguilib/internal/uisystem_impl.d` (`UiSystemImpl`):
  delegate `isFullscreen()` / `fullscreen(bool)` to `fMainWindow` when non-null,
  or track `bool fHeadlessFullscreen` when `fMainWindow is null`.
- Implement `isFullscreen()` and `fullscreen(bool)` in:
  - `RecordingUiSystem` in `source/guidemo/controller.d`
  - `TestUiSystem` in `source/guidemo/hover_button.d`

## Part B: `yvidtrim` Audio Mute

### 4. `yvidtrim-clibs/yvidtrim_sdl3.*` & `source/yvidtrim/clibs/sdl3.d`
- Add with explicit NULL docs in `yvidtrim_sdl3.h`:
  - `int yvidtrim_sdl3_audio_set_gain(yvidtrim_sdl3_AudioStream *stream, float
    gain);` (NULL, negative, NaN, or Inf gain returns -1; else 0).
  - `float yvidtrim_sdl3_audio_get_gain(yvidtrim_sdl3_AudioStream *stream);`
    (NULL or SDL error returns -1.0f).
- Implement in `yvidtrim_sdl3.c` using `SDL_SetAudioStreamGain` and
  `SDL_GetAudioStreamGain` (`#include <math.h>` for `isfinite(gain) && gain >=
  0.0f`).
- Test NULL, negative, NaN/Inf, and `0.0f`/`1.0f` round-trip in
  `yvidtrim_sdl3_test.c`.
- Add matching `extern(C) nothrow @nogc` bindings and `unittest` assertions in
  `source/yvidtrim/clibs/sdl3.d`.

### 5. `audio_clock.d`, `player.d`, and `shuttle.d`
- `source/yvidtrim/media/audio_clock.d`:
  - Add `void gain(float g);` to `AudioSink`.
  - Implement in `SdlAudioSink` and `FakeAudioSink` (recording `float
    currentGain = 1.0f;` and `int gainCalls;`).
  - Add `bool isMuted()` and `void muted(bool enabled)` to `AudioMasterClock`
    (synchronized under `fMutex`, sets `fMuted = enabled`, calls
    `fSink.gain(enabled ? 0.0f : 1.0f)` if `fSink !is null && !fClosed`, leaving
    the audio stream draining so A/V sync stays exact).
  - Add unit tests verifying mute/unmute gain calls, clock continuity, and
    silent fallback.
- `source/yvidtrim/media/player.d`:
  - Implement `void gain(float g)` on `BackpressureAudioSink`.
  - Add `void muted(bool enabled)` to `TransportHost`.
  - Implement `bool isMuted()` and `void muted(bool enabled)` on `PlayerSession`
    delegating to `fClock`.
  - Add unit test in `player.d`.
- `source/yvidtrim/media/shuttle.d`:
  - Implement `void muted(bool enabled)` on `FakeTransportHost` (recording
    `bool isMuted;` and `int muteCalls;`).
  - Add `bool muted;` to `ShuttleState`.
  - Add `void toggleMute()` and `void muted(bool enabled)` on
    `ShuttleController` calling `fHost.muted(fState.muted)`.
  - Add unit tests in `shuttle.d`.

## Verification
Run `rdmd .agents/skills/build-and-test/scripts/run_verify.d --reconfigure
--checks`.
