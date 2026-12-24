/**
 * options.d - Option structs shared by control builders: `ControlOptions`
 * and `ActivationOptions`.
 */
module yguilib.controls.options;

import std.typecons : Nullable, nullable;
import yguilib.commands.registry : CommandDef;
import yguilib.events.event_id : EventId;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.layout_comp : Anchor;

/**
 * How a control takes part in the widget tree: visibility, focus, anchor and
 * tooltip. The `with...` methods return a changed copy.
 */
struct ControlOptions {
  /// Initial visibility (`Widget.visible`).
  bool visible = true;
  /// Whether the control gets a `Focus` component, so Tab can reach it.
  bool focusable = true;
  /// Custom `Anchor` component; null adds none.
  Anchor anchor;
  /**
   * Tooltip text. Not set: the control's default (that of its command, if
   * any). Set: replaces the default; when empty or null a button shows its
   * caption and a checkbox shows no tooltip.
   */
  Nullable!string tooltip;

  /// Sets the initial visibility.
  ControlOptions withVisible(bool on) {
    visible = on;
    return this;
  }

  /// Sets whether the control is focusable.
  ControlOptions withFocusable(bool on) {
    focusable = on;
    return this;
  }

  /// Sets a custom `Anchor` component (`a` must not be null).
  ControlOptions withAnchor(Anchor a) {
    assert(a !is null, "a must not be null");
    anchor = a;
    return this;
  }

  /// Attaches a tooltip showing `hintText`.
  ControlOptions withTooltipText(string hintText) {
    tooltip = nullable(hintText);
    return this;
  }

  /// Attaches a tooltip whose text is taken from the caption (buttons only).
  ControlOptions withCaptionTooltip() {
    tooltip = nullable(string.init);
    return this;
  }

package(yguilib):

  /// Applies anchor, visibility and focus to the control root `b`. The
  /// control places the tooltip itself.
  void applyTo(WidgetBuilder b) {
    assert(b !is null, "b must not be null");
    if (anchor !is null) {
      b.component(anchor);
    }
    if (!visible) {
      b.visible(false);
    }
    if (focusable) {
      b.focus(false);
    }
  }
}

/**
 * What activating a control does: send a view event or fire a command, never
 * both. The default does neither.
 */
struct ActivationOptions {
  /// Sends view event `id` (registered in the build `ui`; null = none).
  static ActivationOptions fromAction(EventId id) {
    ActivationOptions o;
    o.fAction = id;
    return o;
  }

  /**
   * Fires command `def` (source `button`, press phase). The control mirrors
   * the command's states. The command must be registered
   * (`CommandRegistry.registerSet`) and its key bindings added before the
   * control is built: the tooltip text is composed at build time.
   */
  static ActivationOptions fromCommand(in CommandDef def) {
    assert(!def.id.isNull, "command is not registered");
    ActivationOptions o;
    o.fCommand = def.id;
    return o;
  }

package(yguilib):

  /// The view event to send (null = none).
  EventId getAction() const {
    return fAction;
  }

  /// The command to fire (null = none).
  EventId getCommand() const {
    return fCommand;
  }

private:
  EventId fAction;
  EventId fCommand;
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  auto anchor = new Anchor();

  ControlOptions defaults;
  assert(defaults.visible && defaults.focusable);
  assert(defaults.anchor is null && defaults.tooltip.isNull);
  auto plain = WidgetBuilder.make(ui);
  defaults.applyTo(plain);
  auto w = plain.build();
  assert(w.visible && w.components.focus !is null);
  assert(w.components.anchor is null);

  auto changed = ControlOptions()
    .withVisible(false)
    .withFocusable(false)
    .withAnchor(anchor)
    .withTooltipText("Hint");
  assert(changed.tooltip.get == "Hint");
  auto other = WidgetBuilder.make(ui);
  changed.applyTo(other);
  auto o = other.build();
  assert(!o.visible && o.components.focus is null);
  assert(o.components.anchor is anchor);

  const caption = ControlOptions().withCaptionTooltip();
  assert(!caption.tooltip.isNull && caption.tooltip.get is null);

  const id = ui.getEvents().register("test.options");
  const sends = ActivationOptions.fromAction(id);
  assert(sends.getAction() == id && sends.getCommand().isNull);
}
