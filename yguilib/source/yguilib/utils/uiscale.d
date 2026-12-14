/**
 * uiscale.d - Keyboard-stepped user UI scaling of the main window.
 *
 * `UiScaleController` scales the main window UI (in percent, on top of the
 * display scaling) and steps through browser-like levels on its shortcuts:
 * Ctrl+= (or Ctrl++) enlarges, Ctrl+- shrinks and Ctrl+0 resets to 100%.
 * Build it with `UiScaleControllerBuilder`. Saving the setting is up to the
 * application (see `withChangeCallback`).
 */
module yguilib.utils.uiscale;

import yguilib.commands.bindings_json : bindDefaultBindingsJson;
import yguilib.commands.registry : CommandDef, CommandInfo, CommandPhase;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.uisystem : UiSystem;

/// User UI scaling, percent on top of the display scaling.
enum int defaultUiScalePercent = 100;
/// ditto
enum int minUiScalePercent = 50;
/// ditto
enum int maxUiScalePercent = 400;

/// Returns `percent` limited to the supported UI scale range.
int clampUiScalePercent(long percent) pure nothrow @safe @nogc {
  if (percent < minUiScalePercent) {
    return minUiScalePercent;
  }
  return percent > maxUiScalePercent ? maxUiScalePercent : cast(int) percent;
}

/**
 * Returns the UI scale step next to `percent` (which need not be a step
 * itself): the larger one for a positive `direction`, else the smaller one;
 * the limit of the range when there is none.
 */
int stepUiScalePercent(int percent, int direction) pure nothrow @safe @nogc {
  static immutable int[14] steps = [
    minUiScalePercent, 67, 75, 80, 90, defaultUiScalePercent, 110, 125, 150,
    175, 200, 250, 300, maxUiScalePercent
  ];
  if (direction > 0) {
    foreach (step; steps) {
      if (step > percent) {
        return step;
      }
    }
    return maxUiScalePercent;
  }
  foreach_reverse (step; steps) {
    if (step < percent) {
      return step;
    }
  }
  return minUiScalePercent;
}

/// Command set of `UiScaleController` (prefix `"yguilib.uiscale"`).
struct UiScaleCommands {
  /// Steps the UI scale up / down.
  CommandDef up, down;
  /// Sets the UI scale back to 100%.
  CommandDef reset;
}

/**
 * Registers the UI scale commands and, when none of them has a binding, binds
 * their default keys in `globalInputContext`; returns the command set.
 * `UiScaleController` calls it; call it directly to use the commands before
 * the controller is built. Calling it again is harmless.
 */
UiScaleCommands registerUiScaleCommands(UiSystem uiSystem) {
  assert(uiSystem !is null, "uiSystem must not be null");
  auto reg = uiSystem.getCommands();
  const registered = reg.registerSet!UiScaleCommands("yguilib.uiscale", [
    CommandInfo("up", "Enlarge UI"),
    CommandInfo("down", "Shrink UI"),
    CommandInfo("reset", "Reset UI scale"),
  ]);
  auto cmds = cast() registered;
  if (reg.bindings(cmds.up.id).length == 0
      && reg.bindings(cmds.down.id).length == 0
      && reg.bindings(cmds.reset.id).length == 0) {
    const bound = bindDefaultBindingsJson(reg, defaultBindingsJson);
    assert(bound.skipped == 0, "invalid default key bindings");
  }
  return cmds;
}

/// Fluent builder for `UiScaleController`.
struct UiScaleControllerBuilder {
  @disable this();

  /// Creates a builder with default settings for a controller on
  /// `uiSystem`.
  static UiScaleControllerBuilder make(UiSystem uiSystem) {
    return UiScaleControllerBuilder(uiSystem);
  }

  invariant {
    assert(fUiSystem !is null);
  }

  /// Sets the percent applied on `build()` (default 100), limited to the
  /// supported range.
  ref UiScaleControllerBuilder withInitialPercent(int percent) return {
    fInitialPercent = clampUiScalePercent(percent);
    return this;
  }

  /// Sets the callback invoked with the new percent after each change;
  /// `callback` may be null (the default) to disable it. `build()` does not
  /// invoke it.
  ref UiScaleControllerBuilder withChangeCallback(
    void delegate(int) callback
  ) return {
    fOnChange = callback;
    return this;
  }

  /**
   * Creates the controller and applies the initial percent to the main
   * window; push it onto the `UiSystem` to activate the shortcuts.
   */
  UiScaleController build() {
    return new UiScaleController(this);
  }

private:
  UiSystem fUiSystem;
  int fInitialPercent = defaultUiScalePercent;
  void delegate(int) fOnChange;

  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    fUiSystem = uiSystem;
  }
}

/**
 * Holds the UI scale of the main window and changes it on the global
 * `UiScaleCommands` shortcuts. A change relayouts like a display scale change
 * does. Only one `UiScaleController` should be created per `UiSystem`. Other
 * events pass through untouched.
 */
final class UiScaleController : DefaultController {
  @disable this();

  /// Creates the controller from the `builder` settings.
  this(ref UiScaleControllerBuilder builder) {
    super(builder.fUiSystem);
    fCommands = registerUiScaleCommands(builder.fUiSystem);
    fOnChange = builder.fOnChange;
    fPercent = builder.fInitialPercent;
    applyToWindow();
  }

  invariant {
    assert(fPercent >= minUiScalePercent && fPercent <= maxUiScalePercent);
  }

  /// Returns the current UI scale percent.
  int getPercent() const {
    return fPercent;
  }

  /// Rescales the UI to `percent`, limited to the supported range.
  void setPercent(int percent) {
    const int clamped = clampUiScalePercent(percent);
    if (fPercent == clamped) {
      return;
    }
    fPercent = clamped;
    if (applyToWindow()) {
      sendScaleChangedEvent();
    }
    if (fOnChange !is null) {
      fOnChange(clamped);
    }
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (fCommands.up.matches(ev)) {
      if (fCommands.up.payload(ev).phase == CommandPhase.press) {
        setPercent(stepUiScalePercent(fPercent, 1));
        return HandleResult.consumedUpdate();
      }
    } else if (fCommands.down.matches(ev)) {
      if (fCommands.down.payload(ev).phase == CommandPhase.press) {
        setPercent(stepUiScalePercent(fPercent, -1));
        return HandleResult.consumedUpdate();
      }
    } else if (fCommands.reset.matches(ev)) {
      if (fCommands.reset.payload(ev).phase == CommandPhase.press) {
        setPercent(defaultUiScalePercent);
        return HandleResult.consumedUpdate();
      }
    }
    return super.handleEvent(ev);
  }

private:
  UiScaleCommands fCommands;
  void delegate(int) fOnChange;
  int fPercent = defaultUiScalePercent;

  /// Scales the main window; returns false when there is none.
  bool applyToWindow() {
    auto window = getUiSystem().getMainWindow();
    if (window is null) {
      return false;
    }
    window.setUnitsScaling(fPercent / 100.0f);
    return true;
  }

  /// Relayouts, and resizes the dialogs, as a display scale change does
  /// (window id 0: the main window).
  void sendScaleChangedEvent() {
    getUiSystem().sendAppEvent(AppEvent.windowEvent(
      AppEvent.Kind.windowDisplayScaleChanged,
      AppEvent.WindowData(
        0, 0, 0, getUiSystem().getMainWindow().getDisplayScaling()
      )
    ));
  }
}

private:

enum string defaultBindingsJson = `{"bindings": {
  "yguilib.uiscale.up": [
    {"key": "Ctrl+=", "context": "global", "repeat": true},
    {"key": "Ctrl+Shift+=", "context": "global", "repeat": true},
    {"key": "Ctrl++", "context": "global", "repeat": true},
    {"key": "Ctrl+Keypad +", "context": "global", "repeat": true}
  ],
  "yguilib.uiscale.down": [
    {"key": "Ctrl+-", "context": "global", "repeat": true},
    {"key": "Ctrl+Keypad -", "context": "global", "repeat": true}
  ],
  "yguilib.uiscale.reset": [
    {"key": "Ctrl+0", "context": "global"},
    {"key": "Ctrl+Keypad 0", "context": "global"}
  ]
}}`;

unittest {
  assert(stepUiScalePercent(100, 1) == 110);
  assert(stepUiScalePercent(100, -1) == 90);
  assert(stepUiScalePercent(137, 1) == 150);
  assert(stepUiScalePercent(137, -1) == 125);
  assert(stepUiScalePercent(400, 1) == 400);
  assert(stepUiScalePercent(50, -1) == 50);
}

// The default keys step and reset the scale; the callback sees each change.
unittest {
  import yguilib.commands.registry : CommandPayload, CommandSource;
  import yguilib.events.keyboard : Keycode, Keymod, Scancode;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  int[] changes;
  auto ctrl = UiScaleControllerBuilder.make(ui)
    .withChangeCallback((int percent) { changes ~= percent; })
    .build();
  const cmds = registerUiScaleCommands(ui);
  auto reg = ui.getCommands();

  void press(dchar key, ushort mods) {
    const binding = reg.findKeyBinding(
      AppEvent.KeyData(1, cast(Keycode) key, Scancode.unknown, mods, false),
      false
    );
    assert(binding !is null);
    CommandDef def;
    def.id = binding.command;
    assert(ctrl.handleEvent(def.make(null, CommandPayload(
      CommandPhase.press, false, CommandSource.key
    ))).consume);
  }

  assert(ctrl.getPercent() == 100 && changes.length == 0);
  press('=', Keymod.lctrl);
  assert(ctrl.getPercent() == 110);
  press('+', Keymod.rctrl);
  assert(ctrl.getPercent() == 125);
  press('=', Keymod.lctrl | Keymod.lshift);
  assert(ctrl.getPercent() == 150);
  press('-', Keymod.lctrl);
  assert(ctrl.getPercent() == 125);
  press('0', Keymod.lctrl);
  assert(ctrl.getPercent() == 100);
  assert(changes == [110, 125, 150, 125, 100]);
  assert(reg.shortcutText(cmds.reset.id).length > 0);

  // Clamped, and no callback without a change.
  ctrl.setPercent(9999);
  ctrl.setPercent(maxUiScalePercent);
  assert(ctrl.getPercent() == maxUiScalePercent);
  assert(changes[$ - 1] == maxUiScalePercent && changes.length == 6);
}

// The initial percent is clamped; existing bindings are kept.
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  const cmds = registerUiScaleCommands(ui);
  auto reg = ui.getCommands();
  const size_t count = reg.bindings(cmds.up.id).length;
  assert(count > 0);
  auto ctrl = UiScaleControllerBuilder.make(ui)
    .withInitialPercent(1)
    .build();
  assert(ctrl.getPercent() == minUiScalePercent);
  assert(reg.bindings(cmds.up.id).length == count);
}
