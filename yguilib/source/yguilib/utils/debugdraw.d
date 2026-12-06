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

import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events : AppEvent;
import yguilib.events.keyboard : KeyShortcut, Keycode, Keymod, Scancode;
import yguilib.uisystem : UiSystem;
import yguilib.widget : Widget, WidgetUpdateScope;
import yguilib.widget.drawing_components : DebugDrawComponent;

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
  string label() const {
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
  ref DebugDrawControllerBuilder withShortcut(KeyShortcut shortcut) return {
    fShortcuts ~= shortcut;
    return this;
  }

  /**
   * Adds a target with a non-empty `name`. `resolver` is called on every
   * `update()` and may return null, meaning nothing to draw now. May be
   * called more than once; without any call the only target is `"all"`,
   * the main window root widget.
   */
  ref DebugDrawControllerBuilder withTarget(
    string name, Widget delegate() resolver
  ) return {
    assert(name.length > 0, "name must not be empty");
    assert(resolver !is null, "resolver must not be null");
    fTargets ~= DebugDrawTarget(name, resolver);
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
  KeyShortcut[] fShortcuts;
  DebugDrawTarget[] fTargets;
  void delegate(DebugDrawState) fOnChange;

  this(UiSystem uiSystem) {
    assert(uiSystem !is null, "uiSystem must not be null");
    fUiSystem = uiSystem;
  }
}

/**
 * Cycles the debug draw mode on a matching shortcut (consuming the event and
 * returning `update`) and keeps a single recursive `DebugDrawComponent` on
 * the currently resolved target widget. Targets are resolved again on every
 * `update()`, so the overlay follows a target that changes widgets. Other
 * events pass through untouched. Debug draw only renders in debug builds.
 */
final class DebugDrawController : DefaultController {
  @disable this();

  /// Creates the controller from the `builder` settings.
  this(ref DebugDrawControllerBuilder builder) {
    super(builder.fUiSystem);
    // A global tool: keeps working while a dialog is shown.
    inputUnderModal = true;
    fShortcuts = builder.fShortcuts.length > 0
      ? builder.fShortcuts.dup
      : [KeyShortcut(Keycode.f12, Scancode.f12, Keymod.lalt)];
    fTargets = builder.fTargets.length > 0
      ? builder.fTargets.dup
      : [DebugDrawTarget("all", &mainRootWidget)];
    fOnChange = builder.fOnChange;
    fComponent = new DebugDrawComponent();
    fComponent.enabled = true;
    fComponent.recursive = true;
  }

  invariant {
    assert(fShortcuts.length > 0);
    assert(fTargets.length > 0);
    assert(fComponent !is null);
  }

  /// Returns the current mode.
  DebugDrawState state() const {
    if (fMode == 0) {
      return DebugDrawState(false, 0, false, "");
    }
    const size_t idx = (fMode - 1) / 2;
    const bool hidden = (fMode - 1) % 2 == 1;
    return DebugDrawState(true, idx, hidden, fTargets[idx].name);
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (!matchesAnyShortcut(ev)) {
      return super.handleEvent(ev);
    }
    cycleMode();
    return HandleResult.consumedUpdate();
  }

  override Effects update() {
    return syncTarget() ? Effects.withView() : Effects();
  }

  override void onWidgetReleased(Widget w) {
    if (w is fApplied) {
      fApplied = null;
    }
  }

private:
  KeyShortcut[] fShortcuts;
  DebugDrawTarget[] fTargets;
  void delegate(DebugDrawState) fOnChange;
  DebugDrawComponent fComponent;
  /// 0 is off; `2 * i + 1` is target i, `2 * i + 2` is target i + hidden.
  size_t fMode;
  /// Widget holding `fComponent`; null if none.
  Widget fApplied;

  bool matchesAnyShortcut(in AppEvent ev) const {
    foreach (ref const KeyShortcut s; fShortcuts) {
      if (s.matches(ev)) {
        return true;
      }
    }
    return false;
  }

  void cycleMode() {
    import std.logger : tracef, warningf;

    fMode = (fMode + 1) % (fTargets.length * 2 + 1);
    const DebugDrawState s = state();
    tracef("debugdraw: mode %s", s.label());
    debug {
    } else {
      warningf("debug draw is not available in release builds "
        ~ "(rebuild with buildtype debug or debugoptimized)");
    }
    if (fOnChange !is null) {
      fOnChange(s);
    }
  }

  /// Resolves the current target and moves `fComponent` onto it if needed.
  /// Returns true if anything changed.
  bool syncTarget() {
    import std.logger : tracef;

    const DebugDrawState s = state();
    Widget target = s.active ? fTargets[s.targetIndex].resolver() : null;
    if (target !is null && target.released) {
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
    tracef("debugdraw: applied %s (target=%s)", s.label(), target !is null);
    return true;
  }

  /// Removes `fComponent` from `fApplied` (if still there) and forgets it.
  void detachComponent() {
    if (fApplied is null) {
      return;
    }
    if (!fApplied.released &&
        fApplied.components.debugDraw is fComponent) {
      fApplied.components.debugDraw = null;
      fApplied.update(WidgetUpdateScope.visuals);
    }
    fApplied = null;
  }

  /// Returns the main window root widget, or null without a main window or
  /// root widget.
  Widget mainRootWidget() {
    auto window = uiSystem().mainWindow;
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
  import yguilib.uisystem : makeHeadlessUiSystem;

  /// Returns a plain Alt+F12 key-down event.
  AppEvent altF12Event() {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, Keycode.f12, Scancode.f12, Keymod.lalt, false)
    );
  }

  /// Presses Alt+F12 on `ctrl` and runs its `update()`.
  void pressAndUpdate(DebugDrawController ctrl) {
    const HandleResult res = ctrl.handleEvent(altF12Event());
    assert(res.consume);
    assert(res.effects.update);
    ctrl.update();
  }
}

// Labels of DebugDrawState.
unittest {
  assert(DebugDrawState(false, 0, false, "").label() == "off");
  assert(DebugDrawState(true, 0, false, "all").label() == "all");
  assert(DebugDrawState(true, 0, true, "all").label() == "all+hidden");
  assert(DebugDrawState(true, 1, false, "pages").label() == "pages");
}

// Default: Alt+F12, headless target "all" is null-safe; others pass through.
unittest {
  auto ui = makeHeadlessUiSystem();
  auto ctrl = DebugDrawControllerBuilder.make(ui).build();
  assert(ctrl.inputUnderModal);
  assert(ctrl.state().label() == "off");

  const HandleResult plain = ctrl.handleEvent(AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.f12, Scancode.f12, 0, false)
  ));
  assert(!plain.consume);
  const HandleResult closeRes =
    ctrl.handleEvent(AppEvent(AppEvent.Kind.windowClose));
  assert(!closeRes.consume);
  assert(!closeRes.isQuit());

  pressAndUpdate(ctrl);
  assert(ctrl.state().label() == "all");
  pressAndUpdate(ctrl);
  assert(ctrl.state().label() == "all+hidden");
  pressAndUpdate(ctrl);
  assert(ctrl.state().label() == "off");
}

// Full cycle over two targets moves one component; callback fires.
unittest {
  auto ui = makeHeadlessUiSystem();
  auto a = new Widget(ui.nextWidgetId());
  auto b = new Widget(ui.nextWidgetId());
  string[] labels;
  auto ctrl = DebugDrawControllerBuilder.make(ui)
    .withShortcut(KeyShortcut(Keycode.f1, Scancode.f1, Keymod.none))
    .withTarget("all", () => a)
    .withTarget("pages", () => b)
    .withChangeCallback((DebugDrawState s) { labels ~= s.label(); })
    .build();

  // Custom shortcuts replace Alt+F12.
  assert(!ctrl.handleEvent(altF12Event()).consume);
  const AppEvent f1 = AppEvent.keyEvent(
    AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.f1, Scancode.f1, 0, false)
  );

  assert(ctrl.handleEvent(f1).consume);
  assert(ctrl.update() == Effects.withView());
  auto comp = a.components.debugDraw;
  assert(comp !is null && comp.enabled && comp.recursive);
  assert(!comp.drawHidden);
  assert(b.components.debugDraw is null);
  assert(ctrl.update() == Effects());

  ctrl.handleEvent(f1);
  ctrl.update();
  assert(a.components.debugDraw is comp && comp.drawHidden);

  ctrl.handleEvent(f1);
  ctrl.update();
  assert(a.components.debugDraw is null);
  assert(b.components.debugDraw is comp && !comp.drawHidden);
  assert(ctrl.state().targetIndex == 1);

  ctrl.handleEvent(f1);
  ctrl.update();
  assert(b.components.debugDraw is comp && comp.drawHidden);

  ctrl.handleEvent(f1);
  ctrl.update();
  assert(a.components.debugDraw is null);
  assert(b.components.debugDraw is null);
  assert(labels == ["all", "all+hidden", "pages", "pages+hidden", "off"]);
}

// Follows the resolver to another widget; a null resolver clears it.
unittest {
  auto ui = makeHeadlessUiSystem();
  auto p1 = new Widget(ui.nextWidgetId());
  auto p2 = new Widget(ui.nextWidgetId());
  Widget current = p1;
  auto ctrl = DebugDrawControllerBuilder.make(ui)
    .withTarget("page", () => current)
    .build();

  pressAndUpdate(ctrl);
  assert(p1.components.debugDraw !is null);

  current = p2;
  assert(ctrl.update() == Effects.withView());
  assert(p1.components.debugDraw is null);
  assert(p2.components.debugDraw !is null);

  current = null;
  assert(ctrl.update() == Effects.withView());
  assert(p2.components.debugDraw is null);
  assert(ctrl.update() == Effects());

  current = p1;
  assert(ctrl.update() == Effects.withView());
  assert(p1.components.debugDraw !is null);
}

// A released widget is dropped and not touched again.
unittest {
  auto ui = makeHeadlessUiSystem();
  auto w1 = new Widget(ui.nextWidgetId());
  auto w2 = new Widget(ui.nextWidgetId());
  Widget current = w1;
  auto ctrl = DebugDrawControllerBuilder.make(ui)
    .withTarget("page", () => current)
    .build();

  pressAndUpdate(ctrl);
  assert(w1.components.debugDraw !is null);

  w1.release();
  ctrl.onWidgetReleased(w1);
  ctrl.onWidgetReleased(w2);
  // The resolver still returns the released widget: nothing is applied.
  assert(ctrl.update() == Effects());

  current = w2;
  assert(ctrl.update() == Effects.withView());
  assert(w2.components.debugDraw !is null);

  // Released without notification: detaching skips the released widget.
  w2.release();
  current = null;
  assert(ctrl.update() == Effects.withView());
}
