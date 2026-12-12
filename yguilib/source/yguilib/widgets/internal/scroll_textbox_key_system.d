/**
 * scroll_textbox_key_system.d - Key-dispatch `WidgetSystem` for
 * `ScrollableTextBox`, registered by `registerScrollableTextBox`.
 */
module yguilib.widgets.internal.scroll_textbox_key_system;

import yguilib.controller : HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.internal.common : scopeRootFromRoot;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.system : SystemEventResult, SystemPhase, WidgetSystem,
  WidgetSystemContext, WidgetSystemHost;
import yguilib.widgets.visible : VisibleWidgets;

/// Handler of a scroll key for the focused box within `scopeRoot`.
alias FocusedScrollKeyHandler =
  HandleResult delegate(in AppEvent ev, Widget scopeRoot);

/// Handler of a scroll key for an unfocused box within `scopeRoot`.
alias UnfocusedScrollKeyHandler = HandleResult delegate(
  in AppEvent ev,
  VisibleWidgets visible,
  Widget scopeRoot
);

/**
 * Key-dispatch system for `ScrollableTextBox`, registered by
 * `registerScrollableTextBox`:
 * - `SystemPhase.capture`: gives the focused box its scroll keys before
 *   controllers (app shortcuts such as `j`/`k`).
 * - `SystemPhase.event` (bubble pass, after controllers): falls back to an
 *   unfocused eligible box scoped to `scopeRootFromRoot(ctx.root)`.
 */
final class ScrollableTextBoxKeySystem : WidgetSystem {
  /// Constructs the system from the focused/unfocused key handlers.
  this(FocusedScrollKeyHandler focused, UnfocusedScrollKeyHandler unfocused) {
    assert(focused !is null, "focused handler must not be null");
    assert(unfocused !is null, "unfocused handler must not be null");
    this.focused = focused;
    this.unfocused = unfocused;
  }

  invariant {
    assert(focused !is null);
    assert(unfocused !is null);
  }

  override SystemPhase getPhases() const nothrow @safe {
    return SystemPhase.capture | SystemPhase.event;
  }

  override SystemEventResult handleCaptureEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (event.getKind() != AppEvent.Kind.keyDown) {
      return SystemEventResult(false, false);
    }
    Widget scopeRoot = scopeRootFromRoot(ctx.root);
    if (ctx.root !is null && scopeRoot is null) {
      return SystemEventResult(false, false);
    }
    return finishKeyResult(focused(event, scopeRoot), ctx);
  }

  override SystemEventResult handleEvent(
    in AppEvent event,
    ref WidgetSystemContext ctx
  ) {
    if (event.getKind() != AppEvent.Kind.keyDown) {
      return SystemEventResult(false, false);
    }
    Widget scopeRoot = scopeRootFromRoot(ctx.root);
    if (ctx.root !is null && scopeRoot is null) {
      return SystemEventResult(false, false);
    }
    return finishKeyResult(
      unfocused(event, ctx.visibleWidgets, scopeRoot), ctx
    );
  }

private:
  FocusedScrollKeyHandler focused;
  UnfocusedScrollKeyHandler unfocused;

  SystemEventResult finishKeyResult(
    in HandleResult res,
    ref WidgetSystemContext ctx
  ) {
    if (!res.consume) {
      return SystemEventResult(false, false);
    }
    if (res.effects.update) {
      // Same model sync as a controller returning `Effects.update`.
      WidgetSystemHost h = ctx.host !is null ? ctx.host : host;
      if (h !is null) {
        h.sendAppEvent(AppEvent.makeNoRepeatUpdate());
      }
    }
    return SystemEventResult(true, true);
  }
}
