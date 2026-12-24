/**
 * command_key_system.d - `CommandKeySystem`: capture-pass `WidgetSystem` that
 * fires the commands of key bindings (see `yguilib.commands.registry`).
 *
 * It runs after every widget-local key system (`commandKeyCapturePriority`),
 * so an open popup menu, focus keys, a focused text edit, a focused button's
 * Enter (and Space after keyboard focus) and a focused scroll box win over
 * bindings, and before the controllers.
 *
 * - keyDown: the matching press binding fires `CommandPhase.press` with
 *   `CommandSource.key` when its command is enabled and its input context
 *   is active in `InputContextStack`. Auto-repeat fires only when
 *   `KeyBinding.repeat` is set, else it is consumed silently. A binding
 *   that cannot fire (disabled, inactive context) does not consume the key,
 *   so it falls through to the controllers.
 * - release bindings: keyDown remembers the scancode; its keyUp fires
 *   `CommandPhase.release` whatever the modifiers (and even if the command
 *   was disabled meanwhile) and is consumed. `windowFocusLost` releases
 *   every held binding so a hold cannot stick.
 */
module yguilib.commands.internal.command_key_system;

package(yguilib):

import yguilib.commands.context : dialogInputContext, globalInputContext,
  InputContextStack, mainInputContext;
import yguilib.commands.registry : CommandPayload, CommandPhase,
  CommandRegistry, CommandSource, InputBinding, KeyBinding;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.events.gamepad : GamepadButton;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.events.mouse : MouseButton;
import yguilib.internal.allochelpers : SmallBuffer;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext;

/// Capture-pass system firing the commands of key bindings.
final class CommandKeySystem : WidgetSystem {
  /// `registry` and `contexts` must not be null.
  this(CommandRegistry registry, InputContextStack contexts) {
    assert(registry !is null, "registry must not be null");
    assert(contexts !is null, "contexts must not be null");
    fRegistry = registry;
    fContexts = contexts;
  }

  /// Releases any held bindings whose context is no longer active.
  void releaseInactiveHeld() {
    releaseInactiveKeys();
    releaseInactiveMouse();
    releaseInactiveGamepad();
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.capture;
  }

  override int getCapturePriority() const nothrow @safe {
    return commandKeyCapturePriority;
  }

  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    switch (event.getKind()) {
    case AppEvent.Kind.keyDown:
      return SystemEventResult(handleKeyDown(event.getKeyData()), false);
    case AppEvent.Kind.keyUp:
      return SystemEventResult(handleKeyUp(event.getKeyData()), false);
    case AppEvent.Kind.mouseButtonDown:
      return SystemEventResult(handleMouseDown(event.getMouse()), false);
    case AppEvent.Kind.mouseButtonUp:
      return SystemEventResult(handleMouseUp(event.getMouse()), false);
    case AppEvent.Kind.gamepadButtonDown:
      return SystemEventResult(
        handleGamepadDown(event.getGamepadButton()), false
      );
    case AppEvent.Kind.gamepadButtonUp:
      return SystemEventResult(
        handleGamepadUp(event.getGamepadButton()), false
      );
    case AppEvent.Kind.gamepadRemoved:
      handleGamepadRemoved(event.getGamepadDevice().gamepadId);
      break;
    case AppEvent.Kind.windowFocusLost:
      fCurrentMods = 0;
      releaseAllHeld();
      break;
    default:
      break;
    }
    return SystemEventResult(false, false);
  }

private:
  struct HeldKey {
    Scancode scancode;
    EventId command;
    string context;
  }

  struct HeldMouse {
    MouseButton button;
    EventId command;
    string context;
  }

  struct HeldGamepad {
    uint gamepadId;
    GamepadButton button;
    EventId command;
    string context;
  }

  /// Returns true if `b` may fire now (non-null and command enabled).
  bool canFire(const(InputBinding)* b) {
    return b !is null && fRegistry.getStateModel().getEnabled(b.command);
  }

  void fireCommand(
    EventId command, CommandPhase phase, bool repeat, CommandSource source
  ) {
    fRegistry.fire(command, CommandPayload(phase, repeat, source));
  }

  /// Returns true if the key was consumed.
  bool handleKeyDown(in AppEvent.KeyData k) {
    fCurrentMods = cast(ushort) (k.mod | modBitFromKey(k.key, k.scancode));
    releaseInactiveHeld();
    SmallBuffer!(string, 16) active;
    fContexts.collectActiveNames(active);
    const press = fRegistry.findKeyBindingInContexts(k, false, active[]);
    const release = fRegistry.findKeyBindingInContexts(k, true, active[]);
    const bool pressOk = canFire(press);
    const bool releaseOk = canFire(release);
    if (!pressOk && !releaseOk) {
      return false;
    }
    if (releaseOk && !k.repeat) {
      holdKey(k.scancode, release.command, release.context);
    }
    if (pressOk && (!k.repeat || press.repeat)) {
      fireCommand(
        press.command, CommandPhase.press, k.repeat, CommandSource.key
      );
    }
    return true;
  }

  /// Returns true if the key was consumed.
  bool handleKeyUp(in AppEvent.KeyData k) {
    fCurrentMods = cast(ushort) (k.mod & ~modBitFromKey(k.key, k.scancode));
    releaseInactiveHeld();
    foreach (i, h; fHeldKeys) {
      if (h.scancode == k.scancode) {
        fHeldKeys = fHeldKeys[0 .. i] ~ fHeldKeys[i + 1 .. $];
        fireCommand(h.command, CommandPhase.release, false, CommandSource.key);
        return true;
      }
    }
    return false;
  }

  /// Returns true if the mouse button press was consumed.
  bool handleMouseDown(in AppEvent.MouseData m) {
    releaseInactiveHeld();
    SmallBuffer!(string, 16) active;
    fContexts.collectActiveNames(active);
    const press = fRegistry.findMouseBindingInContexts(
      m.button, fCurrentMods, false, active[]
    );
    const release = fRegistry.findMouseBindingInContexts(
      m.button, fCurrentMods, true, active[]
    );
    const bool pressOk = canFire(press);
    const bool releaseOk = canFire(release);
    if (!pressOk && !releaseOk) {
      return false;
    }
    if (releaseOk) {
      holdMouse(
        cast(MouseButton) m.button, release.command, release.context
      );
    }
    if (pressOk) {
      fireCommand(press.command, CommandPhase.press, false,
        CommandSource.mouse);
    }
    return true;
  }

  /// Returns true if the mouse button release was consumed.
  bool handleMouseUp(in AppEvent.MouseData m) {
    releaseInactiveHeld();
    const btn = cast(MouseButton) m.button;
    foreach (i, h; fHeldMouse) {
      if (h.button == btn) {
        fHeldMouse = fHeldMouse[0 .. i] ~ fHeldMouse[i + 1 .. $];
        fireCommand(
          h.command, CommandPhase.release, false, CommandSource.mouse
        );
        return true;
      }
    }
    return false;
  }

  /// Returns true if the gamepad button press was consumed.
  bool handleGamepadDown(in AppEvent.GamepadButtonData g) {
    releaseInactiveHeld();
    SmallBuffer!(string, 16) active;
    fContexts.collectActiveNames(active);
    const press = fRegistry.findGamepadBindingInContexts(
      g.button, false, active[]
    );
    const release = fRegistry.findGamepadBindingInContexts(
      g.button, true, active[]
    );
    const bool pressOk = canFire(press);
    const bool releaseOk = canFire(release);
    if (!pressOk && !releaseOk) {
      return false;
    }
    if (releaseOk) {
      holdGamepad(g.gamepadId, g.button, release.command, release.context);
    }
    if (pressOk) {
      fireCommand(
        press.command, CommandPhase.press, false, CommandSource.gamepad
      );
    }
    return true;
  }

  /// Returns true if the gamepad button release was consumed.
  bool handleGamepadUp(in AppEvent.GamepadButtonData g) {
    releaseInactiveHeld();
    foreach (i, h; fHeldGamepad) {
      if (h.gamepadId == g.gamepadId && h.button == g.button) {
        fHeldGamepad = fHeldGamepad[0 .. i] ~ fHeldGamepad[i + 1 .. $];
        fireCommand(
          h.command, CommandPhase.release, false, CommandSource.gamepad
        );
        return true;
      }
    }
    return false;
  }

  void handleGamepadRemoved(uint gamepadId) {
    if (fHeldGamepad.length == 0) {
      return;
    }
    HeldGamepad[] remaining;
    HeldGamepad[] released;
    foreach (h; fHeldGamepad) {
      if (h.gamepadId == gamepadId) {
        released ~= h;
      } else {
        remaining ~= h;
      }
    }
    fHeldGamepad = remaining;
    foreach (h; released) {
      fireCommand(
        h.command, CommandPhase.release, false, CommandSource.gamepad
      );
    }
  }

  void holdKey(Scancode scancode, EventId command, string context) {
    foreach (ref h; fHeldKeys) {
      if (h.scancode == scancode) {
        h.command = command;
        h.context = context;
        return;
      }
    }
    fHeldKeys ~= HeldKey(scancode, command, context);
  }

  void holdMouse(MouseButton button, EventId command, string context) {
    foreach (ref h; fHeldMouse) {
      if (h.button == button) {
        h.command = command;
        h.context = context;
        return;
      }
    }
    fHeldMouse ~= HeldMouse(button, command, context);
  }

  void holdGamepad(
    uint gamepadId, GamepadButton button, EventId command, string context
  ) {
    foreach (ref h; fHeldGamepad) {
      if (h.gamepadId == gamepadId && h.button == button) {
        h.command = command;
        h.context = context;
        return;
      }
    }
    fHeldGamepad ~= HeldGamepad(gamepadId, button, command, context);
  }

  void releaseInactiveKeys() {
    if (fHeldKeys.length == 0) {
      return;
    }
    HeldKey[] remaining;
    HeldKey[] released;
    foreach (h; fHeldKeys) {
      if (fContexts.isNameActive(h.context)) {
        remaining ~= h;
      } else {
        released ~= h;
      }
    }
    fHeldKeys = remaining;
    foreach (h; released) {
      fireCommand(h.command, CommandPhase.release, false, CommandSource.key);
    }
  }

  void releaseInactiveMouse() {
    if (fHeldMouse.length == 0) {
      return;
    }
    HeldMouse[] remaining;
    HeldMouse[] released;
    foreach (h; fHeldMouse) {
      if (fContexts.isNameActive(h.context)) {
        remaining ~= h;
      } else {
        released ~= h;
      }
    }
    fHeldMouse = remaining;
    foreach (h; released) {
      fireCommand(h.command, CommandPhase.release, false, CommandSource.mouse);
    }
  }

  void releaseInactiveGamepad() {
    if (fHeldGamepad.length == 0) {
      return;
    }
    HeldGamepad[] remaining;
    HeldGamepad[] released;
    foreach (h; fHeldGamepad) {
      if (fContexts.isNameActive(h.context)) {
        remaining ~= h;
      } else {
        released ~= h;
      }
    }
    fHeldGamepad = remaining;
    foreach (h; released) {
      fireCommand(
        h.command, CommandPhase.release, false, CommandSource.gamepad
      );
    }
  }

  void releaseAllHeld() {
    const heldKeys = fHeldKeys;
    const heldMouse = fHeldMouse;
    const heldGamepad = fHeldGamepad;
    fHeldKeys = null;
    fHeldMouse = null;
    fHeldGamepad = null;
    foreach (h; heldKeys) {
      fireCommand(h.command, CommandPhase.release, false, CommandSource.key);
    }
    foreach (h; heldMouse) {
      fireCommand(h.command, CommandPhase.release, false, CommandSource.mouse);
    }
    foreach (h; heldGamepad) {
      fireCommand(
        h.command, CommandPhase.release, false, CommandSource.gamepad
      );
    }
  }

  static ushort modBitFromKey(Keycode key, Scancode sc) nothrow @safe @nogc {
    switch (key) {
    case Keycode.lctrl:
      return Keymod.lctrl;
    case Keycode.rctrl:
      return Keymod.rctrl;
    case Keycode.lshift:
      return Keymod.lshift;
    case Keycode.rshift:
      return Keymod.rshift;
    case Keycode.lalt:
      return Keymod.lalt;
    case Keycode.ralt:
      return Keymod.ralt;
    case Keycode.lgui:
      return Keymod.lgui;
    case Keycode.rgui:
      return Keymod.rgui;
    default:
      break;
    }
    switch (sc) {
    case Scancode.lctrl:
      return Keymod.lctrl;
    case Scancode.rctrl:
      return Keymod.rctrl;
    case Scancode.lshift:
      return Keymod.lshift;
    case Scancode.rshift:
      return Keymod.rshift;
    case Scancode.lalt:
      return Keymod.lalt;
    case Scancode.ralt:
      return Keymod.ralt;
    case Scancode.lgui:
      return Keymod.lgui;
    case Scancode.rgui:
      return Keymod.rgui;
    default:
      return 0;
    }
  }

  invariant {
    assert(fRegistry !is null);
    assert(fContexts !is null);
  }

  CommandRegistry fRegistry;
  InputContextStack fContexts;
  ushort fCurrentMods = 0;
  HeldKey[] fHeldKeys;
  HeldMouse[] fHeldMouse;
  HeldGamepad[] fHeldGamepad;
}

version (unittest) {
  import yguilib.commands.registry : CommandDef, CommandInfo, GamepadBinding,
    MouseBinding;
  import yguilib.controller : DefaultController, HandleResult;
  import yguilib.events.keyboard : KeyChord, Keycode, Keymod;
  import yguilib.events.mouse : MouseChord;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.widget : Widget;
  import yguilib.widgets.builder : WidgetBuilder;

private:

  struct TestCommands {
    CommandDef play;
    CommandDef hold;
  }

  immutable CommandInfo[] testInfos = [
    CommandInfo("play", "Play"),
    CommandInfo("hold", "Hold"),
  ];

  /// Controller recording the input events that reach it.
  private final class KeySpy : DefaultController {
    this(UiSystemImpl ui) {
      assert(ui !is null);
      super(ui);
    }

    override HandleResult handleEvent(AppEvent ev) {
      switch (ev.getKind()) {
      case AppEvent.Kind.keyDown:
        keys++;
        break;
      case AppEvent.Kind.mouseButtonDown:
        mouseDowns++;
        break;
      case AppEvent.Kind.mouseButtonUp:
        mouseUps++;
        break;
      case AppEvent.Kind.gamepadButtonDown:
        padDowns++;
        break;
      case AppEvent.Kind.gamepadButtonUp:
        padUps++;
        break;
      case AppEvent.Kind.gamepadRemoved:
        padRemoved++;
        break;
      default:
        break;
      }
      return super.handleEvent(ev);
    }

    uint keys;
    uint mouseDowns;
    uint mouseUps;
    uint padDowns;
    uint padUps;
    uint padRemoved;
  }

  /// Capture system standing in for a widget-local key system.
  private final class EatKeys : WidgetSystem {
    override SystemPhase getPhases() const nothrow @safe {
      return SystemPhase.capture;
    }

    override int getCapturePriority() const nothrow @safe {
      return -200;
    }

    override SystemEventResult handleCaptureEvent(
      in AppEvent event,
      ref WidgetSystemContext ctx
    ) {
      return SystemEventResult(event.getKind() == AppEvent.Kind.keyDown, false);
    }
  }

  private final class Harness {
    this() {
      ui = new UiSystemImpl(null);
      cmds = ui.getCommands().registerSet!TestCommands("test.key", testInfos);
      spy = new KeySpy(ui);
      ui.pushController(spy);
      root = WidgetBuilder.make(ui)
        .name("root")
        .rect(RectF(0, 0, 640, 480))
        .build();
    }

    void bind(
      CommandDef def, Keycode key, Scancode sc, bool repeat, bool release,
      string context
    ) {
      KeyBinding b;
      b.chord.key = key;
      b.chord.scancode = sc;
      b.command = def.id;
      b.repeat = repeat;
      b.release = release;
      b.context = context;
      ui.getCommands().bindKey(b);
    }

    /// Dispatches a key event; returns true when the controller did not
    /// see it (consumed in the capture pass).
    bool key(
      AppEvent.Kind kind, Keycode kc, Scancode sc, ushort mod, bool repeat
    ) {
      const before = spy.keys;
      ui.dispatchForTest(
        AppEvent.keyEvent(kind, AppEvent.KeyData(1, kc, sc, mod, repeat))
      );
      return spy.keys == before;
    }

    bool down(Keycode kc, Scancode sc) {
      return key(AppEvent.Kind.keyDown, kc, sc, 0, false);
    }

    bool up(Keycode kc, Scancode sc) {
      return key(AppEvent.Kind.keyUp, kc, sc, 0, false);
    }

    /// Dispatches a mouseButtonDown at `(x, y)`; returns true if consumed
    /// before reaching the controller.
    bool mouseDownAt(MouseButton btn, float x, float y) {
      const before = spy.mouseDowns;
      ui.dispatchForTest(AppEvent.mouseEvent(
        AppEvent.Kind.mouseButtonDown,
        AppEvent.MouseData(1, x, y, 0, 0, 0, cast(ubyte) btn, true, 1)
      ));
      return spy.mouseDowns == before;
    }

    bool mouseUpAt(MouseButton btn, float x, float y) {
      const before = spy.mouseUps;
      ui.dispatchForTest(AppEvent.mouseEvent(
        AppEvent.Kind.mouseButtonUp,
        AppEvent.MouseData(1, x, y, 0, 0, 0, cast(ubyte) btn, false, 1)
      ));
      return spy.mouseUps == before;
    }

    bool padDown(uint gamepadId, GamepadButton btn) {
      const before = spy.padDowns;
      ui.dispatchForTest(AppEvent.gamepadButtonEvent(
        AppEvent.Kind.gamepadButtonDown,
        AppEvent.GamepadButtonData(gamepadId, btn, true)
      ));
      return spy.padDowns == before;
    }

    bool padUp(uint gamepadId, GamepadButton btn) {
      const before = spy.padUps;
      ui.dispatchForTest(AppEvent.gamepadButtonEvent(
        AppEvent.Kind.gamepadButtonUp,
        AppEvent.GamepadButtonData(gamepadId, btn, false)
      ));
      return spy.padUps == before;
    }

    void padRemove(uint gamepadId) {
      ui.dispatchForTest(AppEvent.gamepadDeviceEvent(
        AppEvent.Kind.gamepadRemoved,
        AppEvent.GamepadDeviceData(gamepadId)
      ));
    }

    /// Drains the queued command events as (command, payload) pairs.
    CommandPayload[] drain(CommandDef def) {
      CommandPayload[] result;
      foreach (ev; ui.takeQueuedForTest()) {
        if (def.matches(ev)) {
          result ~= def.payload(ev);
        }
      }
      return result;
    }

    UiSystemImpl ui;
    TestCommands cmds;
    KeySpy spy;
    Widget root;
  }
}

// A binding fires a press command from the key source; the key is consumed
// (the controller does not see it); other keys fall through.
unittest {
  auto h = new Harness();
  h.bind(h.cmds.play, Keycode.p, Scancode.p, false, false, mainInputContext);
  assert(h.down(Keycode.p, Scancode.p));
  const got = h.drain(h.cmds.play);
  assert(got.length == 1);
  assert(got[0].phase == CommandPhase.press && !got[0].repeat);
  assert(got[0].source == CommandSource.key);
  h.up(Keycode.p, Scancode.p);
  assert(h.drain(h.cmds.play).length == 0);

  assert(!h.down(Keycode.z, Scancode.z));
  assert(h.spy.keys == 1);
}

// Repeat policy; disabled command is not consumed.
unittest {
  auto h = new Harness();
  h.bind(h.cmds.play, Keycode.p, Scancode.p, false, false, mainInputContext);
  h.bind(h.cmds.hold, Keycode.h, Scancode.h, true, false, mainInputContext);

  h.down(Keycode.p, Scancode.p);
  assert(h.key(AppEvent.Kind.keyDown, Keycode.p, Scancode.p, 0, true));
  assert(h.drain(h.cmds.play).length == 1);
  h.up(Keycode.p, Scancode.p);

  h.down(Keycode.h, Scancode.h);
  assert(h.key(AppEvent.Kind.keyDown, Keycode.h, Scancode.h, 0, true));
  const got = h.drain(h.cmds.hold);
  assert(got.length == 2 && !got[0].repeat && got[1].repeat);

  h.ui.getCommands().getStateModel().setEnabled(h.cmds.play.id, false);
  assert(h.spy.keys == 0);
  assert(h.down(Keycode.p, Scancode.p) == false);
  assert(h.spy.keys == 1);
  assert(h.drain(h.cmds.play).length == 0);
}

// Release bindings fire on keyUp ignoring modifiers, and on focus loss.
unittest {
  auto h = new Harness();
  h.bind(h.cmds.hold, Keycode.k, Scancode.k, false, true, mainInputContext);

  assert(h.down(Keycode.k, Scancode.k));
  auto got = h.drain(h.cmds.hold);
  assert(got.length == 0);
  // keyUp with changed modifiers still releases.
  assert(h.key(AppEvent.Kind.keyUp, Keycode.k, Scancode.k, Keymod.shift,
    false));
  got = h.drain(h.cmds.hold);
  assert(got.length == 1 && got[0].phase == CommandPhase.release);
  // A second keyUp is not a release.
  h.up(Keycode.k, Scancode.k);
  assert(h.drain(h.cmds.hold).length == 0);

  h.down(Keycode.k, Scancode.k);
  h.ui.dispatchForTest(AppEvent.windowEvent(
    AppEvent.Kind.windowFocusLost, AppEvent.WindowData(1)
  ));
  got = h.drain(h.cmds.hold);
  assert(got.length == 1 && got[0].phase == CommandPhase.release);
  h.up(Keycode.k, Scancode.k);
  assert(h.drain(h.cmds.hold).length == 0);
}

// Modal barrier: main bindings are blocked while a dialog is shown,
// `globalInputContext` bindings fire.
unittest {
  import yguilib.controls.dialog : DialogCardBuilder, closeDialog,
    showDialog;
  import yguilib.controls.ui_layers : createDialogLayer;

  auto h = new Harness();
  h.bind(h.cmds.play, Keycode.p, Scancode.p, false, false, mainInputContext);
  h.bind(h.cmds.hold, Keycode.h, Scancode.h, false, false, globalInputContext);
  auto layer = createDialogLayer(h.ui, h.root);
  DialogCardBuilder cb;
  auto card = cb.name("card").size(200.0f, 120.0f).build(h.ui, layer);
  showDialog(h.ui, card);
  assert(h.ui.hasInputContext(dialogInputContext));

  h.down(Keycode.p, Scancode.p);
  assert(h.drain(h.cmds.play).length == 0);
  assert(h.down(Keycode.h, Scancode.h));
  assert(h.drain(h.cmds.hold).length == 1);

  closeDialog(h.ui, card);
  h.down(Keycode.p, Scancode.p);
  assert(h.drain(h.cmds.play).length == 1);
}

// A widget-local key system with an earlier capture priority wins (open
// popup menu, focused text edit); the command priority is after all of them.
unittest {
  auto h = new Harness();
  h.bind(h.cmds.play, Keycode.p, Scancode.p, false, false, mainInputContext);
  h.ui.registerWidgetSystem(new EatKeys());
  assert(h.down(Keycode.p, Scancode.p));
  assert(h.spy.keys == 0);
  assert(h.drain(h.cmds.play).length == 0);

  import yguilib.widgets.internal.popup_menu_system : PopupMenuSystem;

  enum int cmdPrio = WidgetSystem.commandKeyCapturePriority;
  assert(PopupMenuSystem.popupMenuCapturePriority < cmdPrio);
  assert(WidgetSystem.focusSystemPriority < cmdPrio);
  assert(WidgetSystem.inputSystemPriority < cmdPrio);
}

// Focused button: Enter always presses it (keyboard or mouse focus), Space
// only after keyboard focus; after mouse focus Space reaches the command.
unittest {
  import yguilib.controls.button : ButtonBuilder;
  import yguilib.controls.options : ActivationOptions;
  import yguilib.widgets.internal.focus_system : FocusSystem;
  import yguilib.widgets.visible : VisibleWidget;

  auto h = new Harness();
  h.bind(
    h.cmds.play, Keycode.space, Scancode.space, false, false, mainInputContext
  );
  h.bind(
    h.cmds.hold, Keycode.return_, Scancode.return_, false, false,
    mainInputContext
  );
  const btnEv = h.ui.getEvents().register("test.key.btn");
  ButtonBuilder bb;
  auto btn = bb
    .activation(ActivationOptions.fromAction(btnEv))
    .build(h.ui, h.root, RectF(0, 0, 80, 30));
  assert(h.ui.getFocusedWidget() is null);

  // Nothing focused: Space and Enter fire their commands.
  assert(h.down(Keycode.space, Scancode.space));
  assert(h.drain(h.cmds.play).length == 1);
  h.up(Keycode.space, Scancode.space);

  // Keyboard focus: the button takes both keys; no command.
  h.ui.focusWidget(btn);
  assert(h.ui.getFocusVisible());
  foreach (kc; [Keycode.space, Keycode.return_]) {
    const sc = kc == Keycode.space ? Scancode.space : Scancode.return_;
    assert(h.down(kc, sc));
    h.up(kc, sc);
  }
  assert(h.drain(h.cmds.play).length == 0);
  assert(h.drain(h.cmds.hold).length == 0);

  // Mouse focus: Enter still presses the button, Space fires the command.
  h.ui.clearFocus();
  WidgetSystemContext ctx;
  ctx.host = h.ui;
  ctx.root = h.root;
  ctx.visibleWidgets = [
    VisibleWidget(h.root, RectF(0, 0, 640, 480), false, RectF.init),
    VisibleWidget(btn, RectF(0, 0, 80, 30), false, RectF.init),
  ];
  h.ui.findWidgetSystem!FocusSystem().handleEvent(
    AppEvent.mouseEvent(
      AppEvent.Kind.mouseButtonDown,
      AppEvent.MouseData(1, 10, 10, 0, 0, 0, 1, true, 1)
    ), ctx
  );
  assert(h.ui.getFocusedWidget() is btn && !h.ui.getFocusVisible());
  assert(h.down(Keycode.return_, Scancode.return_));
  h.up(Keycode.return_, Scancode.return_);
  assert(h.drain(h.cmds.hold).length == 0);
  assert(h.down(Keycode.space, Scancode.space));
  h.up(Keycode.space, Scancode.space);
  assert(h.drain(h.cmds.play).length == 1);
}

// Context priority, blocking lower contexts, global always firing, and
// immediate release of held keys on context switch.
unittest {
  import yguilib.commands.context : capturedInputContext, InputMode,
    mainInputContext;

  auto h = new Harness();

  KeyBinding mainSpace;
  mainSpace.chord = KeyChord(Keycode.space, Scancode.space, 0);
  mainSpace.command = h.cmds.play.id;
  mainSpace.context = mainInputContext;
  h.ui.getCommands().bindKey(mainSpace);

  KeyBinding capSpace;
  capSpace.chord = KeyChord(Keycode.space, Scancode.space, 0);
  capSpace.command = h.cmds.hold.id;
  capSpace.context = capturedInputContext;
  h.ui.getCommands().bindKey(capSpace);

  KeyBinding globG;
  globG.chord = KeyChord(Keycode.g, Scancode.g, 0);
  globG.command = h.cmds.play.id;
  globG.context = globalInputContext;
  h.ui.getCommands().bindKey(globG);

  KeyBinding mainHoldRel;
  mainHoldRel.chord = KeyChord(Keycode.k, Scancode.k, 0);
  mainHoldRel.command = h.cmds.hold.id;
  mainHoldRel.release = true;
  mainHoldRel.context = mainInputContext;
  h.ui.getCommands().bindKey(mainHoldRel);

  // Base state: main context active, InputMode.normal.
  assert(h.ui.getInputMode() == InputMode.normal);
  assert(h.down(Keycode.space, Scancode.space));
  assert(h.drain(h.cmds.play).length == 1);
  assert(h.drain(h.cmds.hold).length == 0);

  // Non-blocking captured context takes priority over main for Space.
  h.ui.pushInputContext(capturedInputContext, false);
  assert(h.ui.getInputMode() == InputMode.capturedViewport);
  assert(h.down(Keycode.space, Scancode.space));
  assert(h.drain(h.cmds.hold).length == 1);
  assert(h.drain(h.cmds.play).length == 0);
  assert(h.ui.popInputContext(capturedInputContext));
  assert(h.ui.getInputMode() == InputMode.normal);

  // Hold K in main, then push a blocking dialog context: K releases
  // immediately, main Space is blocked, global G still fires.
  assert(h.down(Keycode.k, Scancode.k));
  assert(h.drain(h.cmds.hold).length == 0);

  h.ui.pushInputContext(dialogInputContext, true);
  assert(h.ui.getInputMode() == InputMode.modalDialog);
  const rel = h.drain(h.cmds.hold);
  assert(rel.length == 1 && rel[0].phase == CommandPhase.release);

  // Main Space is blocked (neither fires command nor reaches controller).
  assert(h.down(Keycode.space, Scancode.space));
  assert(h.drain(h.cmds.play).length == 0);

  assert(h.down(Keycode.g, Scancode.g));
  assert(h.drain(h.cmds.play).length == 1);

  // Subsequent keyUp of K does not double-release.
  h.up(Keycode.k, Scancode.k);
  assert(h.drain(h.cmds.hold).length == 0);

  assert(h.ui.popInputContext(dialogInputContext));
  assert(h.ui.getInputMode() == InputMode.normal);

  // Main Space works again after popping blocking context.
  assert(h.down(Keycode.space, Scancode.space));
  assert(h.drain(h.cmds.play).length == 1);
}

// Mouse button press/release bindings, modifier matching, context scoping,
// and unbound mouse buttons passing through to controller & InputSystem.
unittest {
  import yguilib.commands.context : capturedInputContext;

  auto h = new Harness();
  h.ui.getCommands().bindMouse(MouseBinding(
    MouseChord(MouseButton.right, Keymod.ctrl),
    h.cmds.play.id,
    mainInputContext,
    false
  ));
  h.ui.getCommands().bindMouse(MouseBinding(
    MouseChord(MouseButton.x1, 0),
    h.cmds.hold.id,
    mainInputContext,
    true
  ));
  h.ui.getCommands().bindMouse(MouseBinding(
    MouseChord(MouseButton.right, 0),
    h.cmds.hold.id,
    capturedInputContext,
    false
  ));

  // Unbound LMB passes through to controller and InputSystem.
  import yguilib.widgets.internal.input_system : InputSystem;
  import yguilib.widgets.visible : VisibleWidget;

  const clickEv = h.ui.getEvents().register("test.mouse.click");
  auto box = WidgetBuilder.make(h.ui)
    .parent(h.root)
    .rect(RectF(0, 0, 80, 30))
    .onMouseDown(clickEv)
    .build();
  assert(!h.mouseDownAt(MouseButton.left, 10, 10));
  assert(!h.mouseUpAt(MouseButton.left, 10, 10));

  WidgetSystemContext ctx;
  ctx.host = h.ui;
  ctx.root = h.root;
  ctx.visibleWidgets = [
    VisibleWidget(h.root, RectF(0, 0, 640, 480), false, RectF.init),
    VisibleWidget(box, RectF(0, 0, 80, 30), false, RectF.init),
  ];
  auto cmdSys = h.ui.findWidgetSystem!CommandKeySystem();
  auto inSys = h.ui.findWidgetSystem!InputSystem();
  const lmbDown = AppEvent.mouseEvent(
    AppEvent.Kind.mouseButtonDown,
    AppEvent.MouseData(1, 10, 10, 0, 0, 0, cast(ubyte) MouseButton.left,
      true, 1)
  );
  assert(!cmdSys.handleCaptureEvent(lmbDown, ctx).consumed);
  inSys.handleEvent(lmbDown, ctx);
  bool sawClick = false;
  foreach (ev; h.ui.takeQueuedForTest()) {
    if (ev.getKind() == AppEvent.Kind.view && ev.getView().id == clickEv) {
      sawClick = true;
    }
  }
  assert(sawClick, "unbound LMB must reach InputSystem");

  // RMB without Ctrl does not match Ctrl+RMB in main; falls through.
  assert(!h.mouseDownAt(MouseButton.right, 10, 10));
  assert(h.drain(h.cmds.play).length == 0);

  // Hold LCtrl -> Ctrl+RMB matches and fires with CommandSource.mouse.
  h.key(AppEvent.Kind.keyDown, Keycode.lctrl, Scancode.lctrl, Keymod.lctrl,
    false);
  assert(h.mouseDownAt(MouseButton.right, 10, 10));
  auto got = h.drain(h.cmds.play);
  assert(got.length == 1);
  assert(got[0].phase == CommandPhase.press && !got[0].repeat);
  assert(got[0].source == CommandSource.mouse);

  // Focus loss clears tracked modifiers so RMB no longer matches Ctrl+RMB.
  h.ui.dispatchForTest(AppEvent.windowEvent(
    AppEvent.Kind.windowFocusLost, AppEvent.WindowData(1)
  ));
  assert(!h.mouseDownAt(MouseButton.right, 10, 10));
  assert(h.drain(h.cmds.play).length == 0);

  // Release binding on Mouse4: fires on mouseUp even if modifiers change.
  assert(h.mouseDownAt(MouseButton.x1, 10, 10));
  assert(h.drain(h.cmds.hold).length == 0);
  h.key(AppEvent.Kind.keyDown, Keycode.lshift, Scancode.lshift, Keymod.lshift,
    false);
  assert(h.mouseUpAt(MouseButton.x1, 10, 10));
  got = h.drain(h.cmds.hold);
  assert(got.length == 1 && got[0].phase == CommandPhase.release);
  assert(got[0].source == CommandSource.mouse);
  h.key(AppEvent.Kind.keyUp, Keycode.lshift, Scancode.lshift, 0, false);

  // Context switch releases held mouse binding immediately.
  assert(h.mouseDownAt(MouseButton.x1, 10, 10));
  h.ui.pushInputContext(dialogInputContext, true);
  got = h.drain(h.cmds.hold);
  assert(got.length == 1 && got[0].phase == CommandPhase.release);
  assert(got[0].source == CommandSource.mouse);
  assert(h.ui.popInputContext(dialogInputContext));

  // Captured context RMB binding fires when capturedInputContext is pushed.
  h.ui.pushInputContext(capturedInputContext, false);
  assert(h.mouseDownAt(MouseButton.right, 10, 10));
  got = h.drain(h.cmds.hold);
  assert(got.length == 1 && got[0].source == CommandSource.mouse);
  assert(h.ui.popInputContext(capturedInputContext));
}

// Gamepad button press/release bindings, gamepadRemoved release, and contexts.
unittest {
  import yguilib.commands.context : capturedInputContext;

  auto h = new Harness();
  h.ui.getCommands().bindGamepad(GamepadBinding(
    GamepadButton.south, h.cmds.play.id, mainInputContext, false
  ));
  h.ui.getCommands().bindGamepad(GamepadBinding(
    GamepadButton.rightShoulder, h.cmds.hold.id, mainInputContext, true
  ));
  h.ui.getCommands().bindGamepad(GamepadBinding(
    GamepadButton.south, h.cmds.hold.id, capturedInputContext, false
  ));

  // Press binding fires with CommandSource.gamepad and consumes event.
  assert(h.padDown(10, GamepadButton.south));
  auto got = h.drain(h.cmds.play);
  assert(got.length == 1 && got[0].phase == CommandPhase.press);
  assert(got[0].source == CommandSource.gamepad);
  assert(!h.padUp(10, GamepadButton.south));

  // Unbound gamepad button falls through to controller.
  assert(!h.padDown(10, GamepadButton.north));

  // Release binding fires on matching gamepadId button up.
  assert(h.padDown(10, GamepadButton.rightShoulder));
  assert(h.drain(h.cmds.hold).length == 0);
  // Button up from a different gamepadId does not release pad 10.
  assert(!h.padUp(20, GamepadButton.rightShoulder));
  assert(h.drain(h.cmds.hold).length == 0);
  assert(h.padUp(10, GamepadButton.rightShoulder));
  got = h.drain(h.cmds.hold);
  assert(got.length == 1 && got[0].phase == CommandPhase.release);
  assert(got[0].source == CommandSource.gamepad);

  // gamepadRemoved releases held buttons for that gamepadId only,
  // and does not consume gamepadRemoved.
  assert(h.padDown(10, GamepadButton.rightShoulder));
  assert(h.padDown(20, GamepadButton.rightShoulder));
  const beforeRem = h.spy.padRemoved;
  h.padRemove(10);
  assert(h.spy.padRemoved == beforeRem + 1);
  got = h.drain(h.cmds.hold);
  assert(got.length == 1 && got[0].phase == CommandPhase.release);
  assert(got[0].source == CommandSource.gamepad);

  // Pad 20 is still held; focus loss releases it.
  h.ui.dispatchForTest(AppEvent.windowEvent(
    AppEvent.Kind.windowFocusLost, AppEvent.WindowData(1)
  ));
  got = h.drain(h.cmds.hold);
  assert(got.length == 1 && got[0].phase == CommandPhase.release);
  assert(got[0].source == CommandSource.gamepad);

  // Context priority: captured context overrides main for Pad A.
  h.ui.pushInputContext(capturedInputContext, false);
  assert(h.padDown(10, GamepadButton.south));
  got = h.drain(h.cmds.hold);
  assert(got.length == 1 && got[0].source == CommandSource.gamepad);
  assert(h.drain(h.cmds.play).length == 0);
  assert(h.ui.popInputContext(capturedInputContext));
}
