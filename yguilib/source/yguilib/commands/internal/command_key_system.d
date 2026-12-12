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
 *   `CommandSource.key` when its command is enabled and, while a modal
 *   dialog is up (`modalActive`), the binding is `underModal`. Auto-repeat
 *   fires only when `KeyBinding.repeat` is set, else it is consumed
 *   silently. A binding that cannot fire (disabled, modal-blocked) does not
 *   consume the key, so it falls through to the controllers.
 * - release bindings: keyDown remembers the scancode; its keyUp fires
 *   `CommandPhase.release` whatever the modifiers (and even if the command
 *   was disabled meanwhile) and is consumed. `windowFocusLost` releases
 *   every held binding so a hold cannot stick.
 */
module yguilib.commands.internal.command_key_system;

package(yguilib):

import yguilib.commands.registry : CommandPayload, CommandPhase,
  CommandRegistry, CommandSource, KeyBinding;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : Scancode;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext;

/// Tells whether a modal dialog is active (`UiSystem.modalActive`).
alias ModalQuery = bool delegate();

/// Capture-pass system firing the commands of key bindings.
final class CommandKeySystem : WidgetSystem {
  /// `registry` and `modalActive` must not be null.
  this(CommandRegistry registry, ModalQuery modalActive) {
    assert(registry !is null, "registry must not be null");
    assert(modalActive !is null, "modalActive must not be null");
    fRegistry = registry;
    fModalActive = modalActive;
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
    case AppEvent.Kind.windowFocusLost:
      releaseAllHeld();
      break;
    default:
      break;
    }
    return SystemEventResult(false, false);
  }

private:
  struct Held {
    Scancode scancode;
    EventId command;
  }

  /// Returns true if `b` may fire now (enabled and modal rule).
  bool canFire(const(KeyBinding)* b) {
    return b !is null && fRegistry.getStateModel().getEnabled(b.command) &&
      (b.underModal || !fModalActive());
  }

  void fireCommand(EventId command, CommandPhase phase, bool repeat) {
    fRegistry.fire(
      command, CommandPayload(phase, repeat, CommandSource.key)
    );
  }

  /// Returns true if the key was consumed.
  bool handleKeyDown(in AppEvent.KeyData k) {
    const press = fRegistry.findKeyBinding(k, false);
    const release = fRegistry.findKeyBinding(k, true);
    const bool pressOk = canFire(press);
    const bool releaseOk = canFire(release);
    if (!pressOk && !releaseOk) {
      return false;
    }
    if (releaseOk && !k.repeat) {
      hold(k.scancode, release.command);
    }
    if (pressOk && (!k.repeat || press.repeat)) {
      fireCommand(press.command, CommandPhase.press, k.repeat);
    }
    return true;
  }

  /// Returns true if the key was consumed.
  bool handleKeyUp(in AppEvent.KeyData k) {
    foreach (i, h; fHeld) {
      if (h.scancode == k.scancode) {
        fHeld = fHeld[0 .. i] ~ fHeld[i + 1 .. $];
        fireCommand(h.command, CommandPhase.release, false);
        return true;
      }
    }
    return false;
  }

  void hold(Scancode scancode, EventId command) {
    foreach (ref h; fHeld) {
      if (h.scancode == scancode) {
        h.command = command;
        return;
      }
    }
    fHeld ~= Held(scancode, command);
  }

  void releaseAllHeld() {
    const held = fHeld;
    fHeld = null;
    foreach (h; held) {
      fireCommand(h.command, CommandPhase.release, false);
    }
  }

  invariant {
    assert(fRegistry !is null);
    assert(fModalActive !is null);
  }

  CommandRegistry fRegistry;
  ModalQuery fModalActive;
  Held[] fHeld;
}

version (unittest) {
  import yguilib.commands.registry : CommandDef, CommandInfo;
  import yguilib.controller : DefaultController, HandleResult;
  import yguilib.events.keyboard : Keycode, Keymod;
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

  /// Controller recording the key events that reach it.
  private final class KeySpy : DefaultController {
    this(UiSystemImpl ui) {
      assert(ui !is null);
      super(ui);
    }

    override HandleResult handleEvent(AppEvent ev) {
      if (ev.getKind() == AppEvent.Kind.keyDown) {
        keys++;
      }
      return super.handleEvent(ev);
    }

    uint keys;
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
      bool underModal
    ) {
      KeyBinding b;
      b.chord.key = key;
      b.chord.scancode = sc;
      b.command = def.id;
      b.repeat = repeat;
      b.release = release;
      b.underModal = underModal;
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
  h.bind(h.cmds.play, Keycode.p, Scancode.p, false, false, false);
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
  h.bind(h.cmds.play, Keycode.p, Scancode.p, false, false, false);
  h.bind(h.cmds.hold, Keycode.h, Scancode.h, true, false, false);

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
  h.bind(h.cmds.hold, Keycode.k, Scancode.k, false, true, false);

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

// Modal barrier: plain bindings are blocked while a dialog is shown,
// `underModal` bindings fire.
unittest {
  import yguilib.controls.dialog : DialogCardBuilder, closeDialog,
    showDialog;
  import yguilib.controls.ui_layers : createDialogLayer;

  auto h = new Harness();
  h.bind(h.cmds.play, Keycode.p, Scancode.p, false, false, false);
  h.bind(h.cmds.hold, Keycode.h, Scancode.h, false, false, true);
  auto layer = createDialogLayer(h.ui, h.root);
  DialogCardBuilder cb;
  auto card = cb.name("card").size(200.0f, 120.0f).build(h.ui, layer);
  showDialog(h.ui, card);
  assert(h.ui.getModalActive());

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
  h.bind(h.cmds.play, Keycode.p, Scancode.p, false, false, false);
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
  import yguilib.widgets.internal.focus_system : FocusSystem;
  import yguilib.widgets.visible : VisibleWidget;

  auto h = new Harness();
  h.bind(h.cmds.play, Keycode.space, Scancode.space, false, false, false);
  h.bind(h.cmds.hold, Keycode.return_, Scancode.return_, false, false, false);
  const btnEv = h.ui.getEvents().register("test.key.btn");
  ButtonBuilder bb;
  auto btn = bb.action(btnEv).build(h.ui, h.root, RectF(0, 0, 80, 30));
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
