/**
 * debugdraw.d - Keyboard-cycled debug draw overlays.
 *
 * `DebugDrawController` places a recursive `DebugDrawComponent` on one of
 * its named target widgets. Each shortcut press cycles `off -> t0 ->
 * t0+hidden -> t1 -> t1+hidden -> ... -> off`. Build it with
 * `DebugDrawControllerBuilder`; the defaults are Alt+F12 and the single
 * target `"all"` (the main window root widget).
 */
module yguilib.utils.debugdraw;

import yguilib.commands.context : globalInputContext;
import yguilib.commands.registry : CommandDef, CommandInfo, CommandPhase,
  KeyBinding;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : KeyChord, Keycode, Keymod, Scancode;
import yguilib.model_store : ModelSlotId;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.drawing_comp : DebugDrawComponent;

/// Command set of `DebugDrawController` (prefix `"yguilib.debugdraw"`).
struct DebugDrawCommands {
  /// Cycles through the configured debug draw targets.
  CommandDef cycle;
}

/// Current debug draw mode of a `DebugDrawController`.
struct DebugDrawState {
  /// True if debug draw is on.
  bool active;
  /// Index of the selected target; 0 when not `active`.
  size_t targetIndex;
  /// True if hidden (`visible == false`) widgets are drawn too.
  bool drawHidden;
  /// Name of the selected target; empty when not `active`.
  string targetName;

  /// Returns `"off"`, the target name, or the name with `"+hidden"`.
  string getLabel() const {
    if (!active) {
      return "off";
    }
    return drawHidden ? targetName ~ "+hidden" : targetName;
  }
}

/// Fluent builder for `DebugDrawController`.
struct DebugDrawControllerBuilder {
  @disable this();

  /// Creates a builder with default settings for a controller on
  /// `uiSystem`.
  static DebugDrawControllerBuilder make(UiSystem uiSystem) {
    return DebugDrawControllerBuilder(uiSystem);
  }

  invariant {
    assert(fUiSystem !is null);
  }

  /// Adds a shortcut that cycles the mode. May be called more than once;
  /// without any call the shortcut is Alt+F12.
  ref DebugDrawControllerBuilder withShortcut(KeyChord shortcut) return {
    fShortcuts ~= shortcut;
    return this;
  }

  /**
   * Adds a target with a non-empty `name`. `resolver` is called on
   * shortcut changes and watched model updates, and may return null,
   * meaning nothing to draw now. May be called more than once; without any
   * call the only target is `"all"`, the main window root widget.
   */
  ref DebugDrawControllerBuilder withTarget(
    string name, Widget delegate() resolver
  ) return {
    assert(name.length > 0, "name must not be empty");
    assert(resolver !is null, "resolver must not be null");
    fTargets ~= DebugDrawTarget(name, resolver);
    return this;
  }

  /// Watches a registered model `slot` so changes re-resolve targets in
  /// `onModelsChanged()`. Null slots are ignored.
  ref DebugDrawControllerBuilder withWatchModel(ModelSlotId slot) return {
    if (!slot.isNull) {
      fWatchSlots ~= slot;
    }
    return this;
  }

  /// Sets the callback invoked after each shortcut mode change; `callback`
  /// may be null (the default) to disable it.
  ref DebugDrawControllerBuilder withChangeCallback(
    void delegate(DebugDrawState) callback
  ) return {
    fOnChange = callback;
    return this;
  }

  /// Creates the controller; push it onto the `UiSystem` to activate it.
  DebugDrawController build() {
    return new DebugDrawController(this);
  }

private:
  UiSystem fUiSystem;
  KeyChord[] fShortcuts;
  DebugDrawTarget[] fTargets;
  ModelSlotId[] fWatchSlots;
  void delegate(DebugDrawState) fOnChange;

  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    fUiSystem = uiSystem;
  }
}

/**
 * Cycles the debug draw mode on a matching global command shortcut
 * (registered under `"yguilib.debugdraw"` in `globalInputContext`) and keeps
 * a single recursive `DebugDrawComponent` on the currently resolved target
 * widget. Targets are resolved again on every `update()`, so the overlay
 * follows a target that changes widgets. Only one `DebugDrawController`
 * should be created per `UiSystem`. Other events pass through untouched.
 * Debug draw only renders in debug builds.
 */
final class DebugDrawController : DefaultController {
  @disable this();

  /// Creates the controller from the `builder` settings.
  this(ref DebugDrawControllerBuilder builder) {
    super(builder.fUiSystem);
    auto cmds = builder.fUiSystem.getCommands();
    fCommands = cmds.registerSet!DebugDrawCommands(
      "yguilib.debugdraw",
      [CommandInfo("cycle", "Cycle debug draw")]
    );
    const KeyChord[] shortcuts = builder.fShortcuts.length > 0
      ? builder.fShortcuts
      : [KeyChord(Keycode.f12, Scancode.f12, Keymod.lalt)];
    if (cmds.bindings(fCommands.cycle.id).length == 0) {
      foreach (chord; shortcuts) {
        KeyBinding b;
        b.chord = chord;
        b.command = fCommands.cycle.id;
        b.context = globalInputContext;
        cmds.bindKey(b);
      }
    }
    fTargets = builder.fTargets.length > 0
      ? builder.fTargets.dup
      : [DebugDrawTarget("all", &getMainRootWidget)];
    fOnChange = builder.fOnChange;
    fComponent = new DebugDrawComponent();
    fComponent.enabled = true;
    fComponent.recursive = true;
    foreach (slot; builder.fWatchSlots) {
      builder.fUiSystem.getModelStore().watchController(slot, this);
    }
  }

  invariant {
    assert(fTargets.length > 0);
    assert(fComponent !is null);
  }

  /// Returns the current mode.
  DebugDrawState getState() const {
    if (fMode == 0) {
      return DebugDrawState(false, 0, false, "");
    }
    const size_t idx = (fMode - 1) / 2;
    const bool hidden = (fMode - 1) % 2 == 1;
    return DebugDrawState(true, idx, hidden, fTargets[idx].name);
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (fCommands.cycle.matches(ev) &&
        fCommands.cycle.payload(ev).phase == CommandPhase.press) {
      cycleMode();
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

  override void onModelsChanged() {
    syncTarget();
  }

  override void onWidgetReleased(Widget w) {
    if (w is fApplied) {
      fApplied = null;
    }
  }

private:
  DebugDrawCommands fCommands;
  DebugDrawTarget[] fTargets;
  void delegate(DebugDrawState) fOnChange;
  DebugDrawComponent fComponent;
  /// 0 is off; `2 * i + 1` is target i, `2 * i + 2` is target i + hidden.
  size_t fMode;
  /// Widget holding `fComponent`; null if none.
  Widget fApplied;

  void cycleMode() {
    import std.logger : tracef, warningf;

    fMode = (fMode + 1) % (fTargets.length * 2 + 1);
    const DebugDrawState s = getState();
    tracef("debugdraw: mode %s", s.getLabel());
    debug {
    } else {
      warningf("debug draw is not available in release builds "
        ~ "(rebuild with buildtype debug or debugoptimized)");
    }
    if (fOnChange !is null) {
      fOnChange(s);
    }
    syncTarget();
  }

  /// Resolves the current target and moves `fComponent` onto it if needed.
  /// Returns true if anything changed.
  bool syncTarget() {
    import std.logger : tracef;

    const DebugDrawState s = getState();
    Widget target = s.active ? fTargets[s.targetIndex].resolver() : null;
    if (target !is null && target.getReleased()) {
      target = null;
    }
    if (target is fApplied &&
        (target is null || fComponent.drawHidden == s.drawHidden)) {
      return false;
    }
    detachComponent();
    if (target !is null) {
      fComponent.drawHidden = s.drawHidden;
      target.components.debugDraw = fComponent;
      target.update(WidgetUpdateScope.visuals);
      fApplied = target;
    }
    tracef("debugdraw: applied %s (target=%s)", s.getLabel(), target !is null);
    return true;
  }

  /// Removes `fComponent` from `fApplied` (if still there) and forgets it.
  void detachComponent() {
    if (fApplied is null) {
      return;
    }
    if (!fApplied.getReleased() &&
        fApplied.components.debugDraw is fComponent) {
      fApplied.components.debugDraw = null;
      fApplied.update(WidgetUpdateScope.visuals);
    }
    fApplied = null;
  }

  /// Returns the main window root widget, or null without a main window or
  /// root widget.
  Widget getMainRootWidget() {
    auto window = getUiSystem().getMainWindow();
    return window is null ? null : window.rootWidget;
  }
}

private:

/// Named debug draw target; `resolver` may return null.
struct DebugDrawTarget {
  string name;
  Widget delegate() resolver;
}

version (unittest) {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  /// Returns a key-down event for `kc`/`sc` with modifiers `mod`.
  AppEvent keyDownEvent(Keycode kc, Scancode sc, ushort mod) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, kc, sc, mod, false)
    );
  }

  /// Dispatches a key-down event and any resulting queued command events.
  void dispatchKey(UiSystemImpl ui, Keycode kc, Scancode sc, ushort mod) {
    ui.dispatchForTest(keyDownEvent(kc, sc, mod));
    foreach (ev; ui.takeQueuedForTest()) {
      ui.dispatchForTest(ev);
    }
  }

  /// Presses Alt+F12 through `ui`.
  void pressCycle(UiSystemImpl ui) {
    dispatchKey(ui, Keycode.f12, Scancode.f12, Keymod.lalt);
  }
}

// Labels of DebugDrawState.
unittest {
  assert(DebugDrawState(false, 0, false, "").getLabel() == "off");
  assert(DebugDrawState(true, 0, false, "all").getLabel() == "all");
  assert(DebugDrawState(true, 0, true, "all").getLabel() == "all+hidden");
  assert(DebugDrawState(true, 1, false, "pages").getLabel() == "pages");
}

// Default: Alt+F12, headless target "all" is null-safe; works under modal.
unittest {
  import yguilib.commands.context : dialogInputContext;

  auto ui = new UiSystemImpl(null);
  auto ctrl = DebugDrawControllerBuilder.make(ui).build();
  ui.pushController(ctrl);
  assert(ctrl.getState().getLabel() == "off");

  dispatchKey(ui, Keycode.f12, Scancode.f12, 0);
  assert(ctrl.getState().getLabel() == "off");
  const HandleResult closeRes =
    ctrl.handleEvent(AppEvent(AppEvent.Kind.windowClose));
  assert(!closeRes.consume);
  assert(!closeRes.isQuit());

  pressCycle(ui);
  assert(ctrl.getState().getLabel() == "all");
  // Global command still fires while a blocking dialog context is active.
  ui.pushInputContext(dialogInputContext, true);
  pressCycle(ui);
  assert(ctrl.getState().getLabel() == "all+hidden");
  ui.popInputContext(dialogInputContext);
  pressCycle(ui);
  assert(ctrl.getState().getLabel() == "off");
}

// Full cycle over two targets moves one component; callback fires.
unittest {
  auto ui = new UiSystemImpl(null);
  auto a = new Widget(ui.nextWidgetId());
  auto b = new Widget(ui.nextWidgetId());
  string[] labels;
  auto ctrl = DebugDrawControllerBuilder.make(ui)
    .withShortcut(KeyChord(Keycode.f1, Scancode.f1, Keymod.none))
    .withTarget("all", () => a)
    .withTarget("pages", () => b)
    .withChangeCallback((DebugDrawState s) { labels ~= s.getLabel(); })
    .build();
  ui.pushController(ctrl);

  // Custom shortcuts replace Alt+F12.
  dispatchKey(ui, Keycode.f12, Scancode.f12, Keymod.lalt);
  assert(ctrl.getState().getLabel() == "off");

  dispatchKey(ui, Keycode.f1, Scancode.f1, 0);
  auto comp = a.components.debugDraw;
  assert(comp !is null && comp.enabled && comp.recursive);
  assert(!comp.drawHidden);
  assert(b.components.debugDraw is null);

  dispatchKey(ui, Keycode.f1, Scancode.f1, 0);
  assert(a.components.debugDraw is comp && comp.drawHidden);

  dispatchKey(ui, Keycode.f1, Scancode.f1, 0);
  assert(a.components.debugDraw is null);
  assert(b.components.debugDraw is comp && !comp.drawHidden);
  assert(ctrl.getState().targetIndex == 1);

  dispatchKey(ui, Keycode.f1, Scancode.f1, 0);
  assert(b.components.debugDraw is comp && comp.drawHidden);

  dispatchKey(ui, Keycode.f1, Scancode.f1, 0);
  assert(a.components.debugDraw is null);
  assert(b.components.debugDraw is null);
  assert(labels == ["all", "all+hidden", "pages", "pages+hidden", "off"]);
}

// Follows the resolver via watched model updates; a null resolver clears it.
unittest {
  import yguilib.model : VersionedModel;
  import yguilib.uisystem : runQueuedEvents;

  static final class PageModel : VersionedModel {
    size_t index = 0;
  }

  auto ui = new UiSystemImpl(null);
  auto p1 = new Widget(ui.nextWidgetId());
  auto p2 = new Widget(ui.nextWidgetId());
  Widget[] pages = [p1, p2];
  auto pageHandle = ui.getModelStore().createShared!PageModel();
  bool clearTarget = false;
  auto ctrl = DebugDrawControllerBuilder.make(ui)
    .withTarget("page", () {
      if (clearTarget) {
        return cast(Widget) null;
      }
      return pages[pageHandle.get().index];
    })
    .withWatchModel(pageHandle.getSlotId())
    .build();
  ui.pushController(ctrl);

  pressCycle(ui);
  assert(p1.components.debugDraw !is null);

  pageHandle.mutate((m) { m.index = 1; });
  runQueuedEvents(ui);
  assert(p1.components.debugDraw is null);
  assert(p2.components.debugDraw !is null);

  clearTarget = true;
  pageHandle.mutate((m) { m.index = 0; });
  runQueuedEvents(ui);
  assert(p2.components.debugDraw is null);
  assert(p1.components.debugDraw is null);

  clearTarget = false;
  pageHandle.mutate((m) { m.index = 0; });
  runQueuedEvents(ui);
  assert(p1.components.debugDraw !is null);
}

// A released widget is dropped and not touched again.
unittest {
  auto ui = new UiSystemImpl(null);
  auto w1 = new Widget(ui.nextWidgetId());
  auto w2 = new Widget(ui.nextWidgetId());
  Widget current = w1;
  auto ctrl = DebugDrawControllerBuilder.make(ui)
    .withTarget("page", () => current)
    .build();
  ui.pushController(ctrl);

  pressCycle(ui);
  assert(w1.components.debugDraw !is null);

  w1.release();
  ctrl.onWidgetReleased(w1);
  ctrl.onWidgetReleased(w2);
  // The resolver still returns the released widget: nothing is applied.
  assert(!ctrl.syncTarget());

  current = w2;
  assert(ctrl.syncTarget());
  assert(w2.components.debugDraw !is null);

  // Released without notification: detaching skips the released widget.
  w2.release();
  current = null;
  assert(ctrl.syncTarget());
}
