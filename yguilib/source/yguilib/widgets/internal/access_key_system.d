/**
 * access_key_system.d - `AccessKeySystem`: the Alt+key shortcuts of controls
 * (`AccessKey`) and their underlined letters while Alt is held.
 */
module yguilib.widgets.internal.access_key_system;

import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Keymod, modBitFromKey, Scancode;
import yguilib.internal.common : scopeRootFromRoot;
import yguilib.widgets.input_comp : AccessKey;
import yguilib.widgets.internal.key_activation_system : KeyActivationSystem;
import yguilib.widgets.internal.popup_menu_system : PopupMenuSystem;
import yguilib.widgets.internal.press_support : ActiveWidgets;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.widget : isEffectivelyEnabled, isEffectivelyVisible,
  Widget, WidgetUpdateScope;

package(yguilib):

/**
 * Finds the control that exactly Alt (either side) and a letter or digit belong
 * to in the current focus scope (`scopeRootFromRoot`). Runs in the capture pass
 * before all other systems, so it wins over command bindings and controllers.
 *
 * - One match: focuses the target. For `AccessKey.Action.activate` it is then
 *   pressed until the key goes up (`KeyActivationSystem.pressByAccessKey`).
 *   The focus moves first, so that an edited text field commits before the
 *   event of the button.
 * - Several matches: focuses the next one after the focused, in tree order.
 * - Access keys with the same target count as one match. Targets that are
 *   hidden, disabled or outside the scope do not count.
 * - The key down is consumed, and so are its repeats and the text it types, so
 *   that the letter does not get into the text field just focused.
 * - Does nothing while a popup menu is open or a viewport is captured.
 *
 * Alt itself is never consumed. While it is held, `AccessKey.isShown` is set
 * for the keys that work, and the painter underlines their letters.
 */
final class AccessKeySystem : WidgetSystem {
  @disable this();

  /// Both systems must not be null.
  this(PopupMenuSystem menus, KeyActivationSystem activation) {
    assert(menus !is null, "menus must not be null");
    assert(activation !is null, "activation must not be null");
    fMenus = menus;
    fActivation = activation;
  }

  invariant {
    assert(fMenus !is null);
    assert(fActivation !is null);
  }

  override int getPriority() const nothrow @safe {
    return accessKeySystemPriority;
  }

  override int getCapturePriority() const nothrow @safe {
    return accessKeyCapturePriority;
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.capture | SystemPhase.preLayout;
  }

  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    switch (event.getKind()) {
    case AppEvent.Kind.keyDown:
      const AppEvent.KeyData k = event.getKeyData();
      const bool changed = trackAlt(modsAfterKeyDown(k));
      const bool consumed = handleKeyDown(k, ctx);
      return SystemEventResult(consumed, changed || consumed);
    case AppEvent.Kind.keyUp:
      const AppEvent.KeyData k = event.getKeyData();
      if (k.scancode == fHeldKey) {
        fHeldKey = Scancode.unknown;
      }
      return SystemEventResult(false, trackAlt(modsAfterKeyUp(k)));
    case AppEvent.Kind.textInput:
      return SystemEventResult(fHeldKey != Scancode.unknown, false);
    case AppEvent.Kind.windowFocusLost:
      fHeldKey = Scancode.unknown;
      return SystemEventResult(false, trackAlt(0));
    default:
      return SystemEventResult(false, false);
    }
  }

  /// Shows or hides the letters; repaints only the widgets that change.
  override void preLayout(ref WidgetSystemContext ctx) {
    Widget scopeRoot = fAltHeld && !isBlocked(ctx)
      ? scopeRootFromRoot(ctx.root) : null;
    fShown.step((Widget w) {
      if (scopeRoot !is null && usableTarget(w, scopeRoot) !is null) {
        return true;
      }
      setShown(w, false);
      return false;
    });
    if (scopeRoot is null) {
      return;
    }
    foreach (ref vw; ctx.getPreLayoutWidgets()) {
      if (vw.widget !is null && usableTarget(vw.widget, scopeRoot) !is null) {
        setShown(vw.widget, true);
        fShown.track(vw.widget);
      }
    }
  }

  override void onWidgetReleased(Widget w) {
    fShown.remove(w);
  }

private:
  /// Null-safe: a widget whose component was removed is left alone.
  static void setShown(Widget w, bool shown) {
    AccessKey comp = w.components.accessKey;
    if (comp !is null && comp.isShown != shown) {
      comp.isShown = shown;
      w.update(WidgetUpdateScope.visuals);
    }
  }

  /// Returns true if this changes whether exactly Alt is held.
  bool trackAlt(ushort mods) {
    const bool held = isOnlyAlt(mods);
    const bool changed = held != fAltHeld;
    fAltHeld = held;
    return changed;
  }

  /// Returns true if the key was consumed.
  bool handleKeyDown(in AppEvent.KeyData k, ref WidgetSystemContext ctx) {
    if (k.repeat && k.scancode == fHeldKey && fHeldKey != Scancode.unknown) {
      return true;
    }
    if (!k.repeat && modBitFromKey(k.key, k.scancode) == 0) {
      // Text that follows belongs to the newer key.
      fHeldKey = Scancode.unknown;
    }
    const char key = accessCharFromKey(k.key);
    WidgetSystemHost h = hostFromContext(ctx);
    if (!fAltHeld || key == '\0' || h is null || isBlocked(ctx)) {
      return false;
    }
    Widget scopeRoot = scopeRootFromRoot(ctx.root);
    if (scopeRoot is null) {
      return false;
    }
    AccessKeyMatch[] matches;
    collectMatches(scopeRoot, scopeRoot, key, matches);
    if (matches.length == 0) {
      return false;
    }
    if (!k.repeat) {
      fHeldKey = k.scancode;
      runMatches(matches, k.scancode, h);
    }
    return true;
  }

  void runMatches(
    AccessKeyMatch[] matches, Scancode scancode, WidgetSystemHost h
  ) {
    if (matches.length > 1) {
      focusNext(matches, h);
      return;
    }
    Widget target = matches[0].target;
    if (target.components.focus !is null) {
      h.focusWidget(target);
    }
    if (matches[0].action == AccessKey.Action.activate) {
      fActivation.pressByAccessKey(target, scancode);
    }
  }

  /// Focuses the match after the focused one, or the first one; skips targets
  /// that cannot be focused.
  static void focusNext(AccessKeyMatch[] matches, WidgetSystemHost h) {
    Widget focused = h.getFocusedWidget();
    size_t next = 0;
    foreach (i, ref m; matches) {
      if (m.target is focused) {
        next = i + 1;
      }
    }
    foreach (i; 0 .. matches.length) {
      Widget target = matches[(next + i) % matches.length].target;
      h.focusWidget(target);
      if (h.getFocusedWidget() is target) {
        return;
      }
    }
  }

  /// Adds the usable targets of `key` in the subtree of `w`, each one once.
  /// Hidden widgets are searched too: a checkbox without a caption has its
  /// access key on a hidden label.
  static void collectMatches(
    Widget w, Widget scopeRoot, char key, ref AccessKeyMatch[] matches
  ) {
    const AccessKey comp = w.components.accessKey;
    if (comp !is null && comp.key == key) {
      Widget target = usableTarget(w, scopeRoot);
      if (target !is null && !hasTarget(matches, target)) {
        matches ~= AccessKeyMatch(target, comp.action);
      }
    }
    foreach (child; w.getChildren()) {
      collectMatches(child, scopeRoot, key, matches);
    }
  }

  static bool hasTarget(in AccessKeyMatch[] matches, const Widget target) {
    foreach (ref m; matches) {
      if (m.target is target) {
        return true;
      }
    }
    return false;
  }

  /// Returns the control of the access key of `w` if the key works now, or null
  /// (also without an access key).
  static Widget usableTarget(Widget w, Widget scopeRoot) {
    AccessKey comp = w.components.accessKey;
    if (comp is null) {
      return null;
    }
    Widget target = comp.target !is null ? comp.target : w;
    const bool usable = !target.getReleased() &&
      (target is scopeRoot || target.isChildOf(scopeRoot)) &&
      isEffectivelyVisible(target) && isEffectivelyEnabled(target);
    return usable ? target : null;
  }

  /// Returns the host, or null in isolated tests.
  WidgetSystemHost hostFromContext(ref WidgetSystemContext ctx) {
    return ctx.host !is null ? ctx.host : host;
  }

  bool isBlocked(ref WidgetSystemContext ctx) {
    WidgetSystemHost h = hostFromContext(ctx);
    return fMenus.getOpenMenu() !is null ||
      (h !is null && h.getCapturedWidget() !is null);
  }

  PopupMenuSystem fMenus;
  KeyActivationSystem fActivation;
  /// Exactly Alt is held.
  bool fAltHeld;
  /// The access key that is still held after it did something; its repeats and
  /// text are dropped. `Scancode.unknown` for none.
  Scancode fHeldKey = Scancode.unknown;
  /// Widgets with a shown letter.
  ActiveWidgets fShown;
}

private:

/// A control that an access key belongs to.
struct AccessKeyMatch {
  Widget target;
  AccessKey.Action action;
}

ushort modsAfterKeyDown(in AppEvent.KeyData k) nothrow @safe @nogc {
  return cast(ushort) (k.mod | ownModBit(k));
}

ushort modsAfterKeyUp(in AppEvent.KeyData k) nothrow @safe @nogc {
  return cast(ushort) (k.mod & ~ownModBit(k));
}

/// `modBitFromKey`, but AltGr, which has the scancode of the right Alt, is not
/// Alt.
ushort ownModBit(in AppEvent.KeyData k) nothrow @safe @nogc {
  return k.key == Keycode.mode
    ? Keymod.mode : modBitFromKey(k.key, k.scancode);
}

/// Lock keys are ignored.
bool isOnlyAlt(ushort mods) nothrow @safe @nogc {
  enum uint others = Keymod.ctrl | Keymod.shift | Keymod.gui | Keymod.mode;
  return (mods & Keymod.alt) != 0 && (mods & others) == 0;
}

/// Returns the access key of a keycode, or '\0'. SDL reports letters in lower
/// case.
char accessCharFromKey(Keycode key) nothrow @safe @nogc {
  const uint code = key;
  const bool valid = code < 0x80 && AccessKey.isValidKey(cast(char) code);
  return valid ? cast(char) code : '\0';
}
