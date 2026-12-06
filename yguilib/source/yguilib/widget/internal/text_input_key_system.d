/**
 * text_input_key_system.d - Capture-pass `WidgetSystem` handling clipboard
 * shortcuts for the focused `TextInput`, registered by `registerTextInput`.
 */
module yguilib.widget.internal.text_input_key_system;

import yguilib.controller : HandleResult;
import yguilib.events : AppEvent;
import yguilib.internal.common : scopeRootFromRoot;
import yguilib.widget : Widget;
import yguilib.widget.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;

/// Handler of a clipboard key for the focused input within `scopeRoot`.
alias ClipboardKeyHandler =
  HandleResult delegate(in AppEvent.KeyData k, Widget scopeRoot);

/// Capture-pass system handling clipboard shortcuts for the focused
/// `TextInput`, registered by `registerTextInput`. Runs before
/// `TextEditSystem` (`0`) so `Shift+Delete` / `Shift+Insert` act as
/// clipboard shortcuts rather than text-edit keys.
final class TextInputKeySystem : WidgetSystem {
  /// Constructs the system from the clipboard key `handler`.
  this(ClipboardKeyHandler handler) {
    assert(handler !is null, "handler must not be null");
    this.handler = handler;
  }

  invariant {
    assert(handler !is null);
  }

  override @property SystemPhase phases() const nothrow @safe {
    return SystemPhase.capture;
  }

  override @property int capturePriority() const nothrow @safe {
    return -10;
  }

  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (event.kind != AppEvent.Kind.keyDown) {
      return SystemEventResult(false, false);
    }
    Widget scopeRoot = scopeRootFromRoot(ctx.root);
    if (ctx.root !is null && scopeRoot is null) {
      return SystemEventResult(false, false);
    }
    const HandleResult res = handler(event.keyData, scopeRoot);
    if (!res.consume) {
      return SystemEventResult(false, false);
    }
    if (res.effects.update) {
      WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
      if (h !is null) {
        h.sendAppEvent(AppEvent.makeNoRepeatUpdate());
      }
    }
    return SystemEventResult(true, res.effects.update);
  }

private:
  ClipboardKeyHandler handler;
}
