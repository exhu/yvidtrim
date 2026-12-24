/**
 * checkbox.d - Checkbox control: `CheckboxBuilder`.
 *
 * The `CheckboxComponent` is in `yguilib.widgets.checkbox_comp` and its
 * `CheckboxStyle` in `yguilib.style`; its behaviour (pointer/keyboard
 * activation, disabled visuals, `CommandStateModel` sync) is driven by
 * `CheckboxSystem` in `yguilib.widgets.internal.checkbox_system` and painted by
 * `WidgetPainterSystem`.
 */
module yguilib.controls.checkbox;

import yguilib.commands.registry : CommandDef;
import yguilib.controls.internal.common : orDefault;
import yguilib.events.event_id : EventId;
import yguilib.render.render_types : RectF;
import yguilib.style : CheckboxStyle;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.checkbox_comp : CheckboxComponent;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.layout_comp : Anchor, BuilderSizeSpec, Dimension,
  FluentBuilderSizing, Insets, Size, SizingMode;
import yguilib.widgets.tooltip_comp : Tooltip;

/// Fluent builder for checkbox widgets.
struct CheckboxBuilder {
  CheckboxStyle checkboxStyle;
  bool isEnabled = true;
  bool isChecked = false;
  bool isVisible = true;
  bool isFocusable = true;
  EventId commandId;

  /// Sets the widget name (defaults to `"checkbox"` when empty).
  ref CheckboxBuilder name(string cbName) return {
    widgetName = cbName;
    return this;
  }

  /// Sets the caption text displayed to the right of the checkbox box.
  ref CheckboxBuilder text(string caption) return {
    captionText = caption;
    hasCaption = true;
    return this;
  }

  /// Sets the visual style.
  ref CheckboxBuilder style(in CheckboxStyle s) return {
    checkboxStyle = s;
    return this;
  }

  /// Sets the caption font size in points.
  ref CheckboxBuilder fontSize(float pt) return {
    checkboxStyle.fontSize = pt;
    return this;
  }

  /// Sets vertical and horizontal padding.
  ref CheckboxBuilder padding(float vertical, float horizontal) return {
    checkboxStyle.padding = Insets.vh(vertical, horizontal);
    return this;
  }

  mixin FluentBuilderSizing!CheckboxBuilder;

  /// Sets a custom `Anchor` component (`a` must not be null).
  ref CheckboxBuilder anchor(Anchor a) return {
    assert(a !is null, "a must not be null");
    customAnchor = a;
    return this;
  }

  /// Attaches a tooltip showing `hintText`.
  ref CheckboxBuilder tooltipText(string hintText) return {
    hasTooltip = true;
    tooltipHint = hintText;
    return this;
  }

  /// Sets the view event id sent on activation (mutually exclusive with
  /// `command`).
  ref CheckboxBuilder action(EventId id) return {
    actionEvent = id;
    return this;
  }

  /**
   * Binds the checkbox to checkable command `def` (source `button`, press
   * phase); mutually exclusive with `action`. Mirrors the command's enabled
   * and checked states. If `text()` was not called, uses the command label;
   * if `tooltipText()` was not called, composes the command label + shortcut.
   */
  ref CheckboxBuilder command(in CommandDef def) return {
    assert(!def.id.isNull, "command is not registered");
    commandId = def.id;
    return this;
  }

  /// Sets the initial checked state (overridden by `command`).
  ref CheckboxBuilder checked(bool on) return {
    isChecked = on;
    return this;
  }

  /// Sets the initial enabled state (`Widget.inputEnabled`).
  ref CheckboxBuilder enabled(bool on) return {
    isEnabled = on;
    return this;
  }

  /// Sets the initial visibility (`Widget.visible`).
  ref CheckboxBuilder visible(bool on) return {
    isVisible = on;
    return this;
  }

  /// Sets whether the checkbox gets a `Focus` component (default true).
  ref CheckboxBuilder focusable(bool on) return {
    isFocusable = on;
    return this;
  }

  /// Builds the checkbox widget; `parent` may be null.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    const bool cmdEnabled = prepareCommand(ui);
    const bool startEnabled = isEnabled && cmdEnabled;
    bool startChecked = isChecked;

    auto comp = new CheckboxComponent();
    comp.style = checkboxStyle;
    assert(
      actionEvent.isNull || ui.getEvents().isRegistered(actionEvent),
      "checkbox actionEvent is not registered in this registry"
    );
    comp.actionEvent = actionEvent;
    comp.appliedEnabled = startEnabled;

    if (!commandId.isNull) {
      comp.bindCommand(ui.getCommands(), commandId);
      startChecked = ui.getCommands().getStateModel().getChecked(commandId);
      comp.commandTracker.get.update();
    }
    comp.checked = startChecked;

    Size resolvedSize = fSizeSpec.resolve(
      Dimension(0.0f, SizingMode.auto_),
      Dimension(0.0f, SizingMode.auto_)
    );
    const RectF initRect = BuilderSizeSpec.resolveInitialRect(
      rect, resolvedSize
    );

    auto b = WidgetBuilder.make(ui)
      .parent(parent)
      .name(orDefault(widgetName, "checkbox"))
      .rect(initRect)
      .component(resolvedSize)
      .padding(checkboxStyle.padding)
      .text(captionText)
      .textColor(startEnabled
        ? checkboxStyle.textColor
        : checkboxStyle.disabledTextColor)
      .fontSize(checkboxStyle.fontSize)
      .textAlign(TextLabel.Alignment.left)
      .ellipsis(false)
      .handleInput(true)
      .component(comp);

    if (customAnchor !is null) {
      b.component(customAnchor);
    }
    if (hasTooltip && tooltipHint.length > 0) {
      b.component(Tooltip.withText(tooltipHint));
    }
    if (!startEnabled) {
      b.inputEnabled(false);
    }
    if (!isVisible) {
      b.visible(false);
    }
    if (isFocusable) {
      b.focus(false);
    }
    return b.build();
  }

private:
  string widgetName = null;
  string captionText = "";
  bool hasCaption = false;
  EventId actionEvent;
  Anchor customAnchor = null;
  bool hasTooltip = false;
  string tooltipHint = null;

  bool prepareCommand(UiSystem ui) {
    if (commandId.isNull) {
      return true;
    }
    assert(actionEvent.isNull, "a checkbox has either a command or an action");
    auto reg = ui.getCommands();
    assert(reg.isCheckable(commandId), "checkbox command must be checkable");
    const string lbl = reg.label(commandId);
    if (!hasCaption) {
      captionText = lbl;
    }
    if (!hasTooltip) {
      const string sc = reg.shortcutText(commandId);
      const string tip = sc.length > 0 ? lbl ~ " (" ~ sc ~ ")" : lbl;
      if (tip.length > 0) {
        hasTooltip = true;
        tooltipHint = tip;
      }
    }
    return reg.getStateModel().getEnabled(commandId);
  }
}

version (unittest) {
  import yguilib.commands.registry : CommandInfo, CommandPhase, CommandSource,
    KeyBinding;
  import yguilib.events.app_event : AppEvent;
  import yguilib.events.keyboard : KeyChord, Keycode, Scancode;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.render.render_types : PointF;
  import yguilib.widgets.checkbox_comp : getCheckboxChecked, setCheckboxChecked;
  import yguilib.widgets.internal.checkbox_system : CheckboxSystem;
  import yguilib.widgets.internal.layout_content_size : calcContentSize;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.widgets.visible : VisibleWidget;

  AppEvent cbMouseEv(AppEvent.Kind kind, float x, float y) {
    auto ev = AppEvent(kind);
    ev.getMouse().x = x;
    ev.getMouse().y = y;
    ev.getMouse().button = 1;
    return ev;
  }

  AppEvent cbKeyEv(AppEvent.Kind kind, Keycode key, Scancode sc) {
    return AppEvent.keyEvent(kind, AppEvent.KeyData(1, key, sc, 0, false));
  }
}

// Standalone checkbox: naming, autoSize, click, drag-off cancel, keyboard.
unittest {
  auto ui = new UiSystemImpl(null);
  const toggleEv = ui.getEvents().register("test.cbToggle");

  CheckboxBuilder cb;
  auto w = cb.name("keepAudioCb")
    .text("Keep audio")
    .action(toggleEv)
    .checked(true)
    .build(ui, null, RectF(0, 0, 140, 28));

  assert(w.name == "keepAudioCb");
  assert(w.components.checkbox !is null);
  assert(getCheckboxChecked(w));
  assert(w.components.focus !is null);
  assert(w.handleInput && w.inputEnabled);

  // Content size includes boxSize even with null renderer.
  const PointF contentSz = calcContentSize(w, null);
  assert(contentSz.x >= w.components.checkbox.style.boxSize);
  assert(contentSz.y >= w.components.checkbox.style.boxSize);

  setCheckboxChecked(w, false);
  assert(!getCheckboxChecked(w));

  auto host = new MockWidgetSystemHost();
  auto sys = new CheckboxSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(w, RectF(0, 0, 140, 28), false, RectF.init),
  ];

  // Click activates actionEvent.
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonDown, 10, 14), ctx);
  assert(w.components.checkbox.isPressed);
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonUp, 10, 14), ctx);
  assert(!w.components.checkbox.isPressed);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getView().id == toggleEv);

  // Dragging off before release cancels activation.
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonDown, 10, 14), ctx);
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseMotion, 200, 14), ctx);
  assert(!w.components.checkbox.isPressed);
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonUp, 200, 14), ctx);
  assert(host.sentEvents.length == 1);

  // Space activates when focused.
  host.focused = w;
  const rDown = sys.handleCaptureEvent(
    cbKeyEv(AppEvent.Kind.keyDown, Keycode.space, Scancode.space), ctx
  );
  assert(rDown.consumed && w.components.checkbox.isPressed);
  const rUp = sys.handleCaptureEvent(
    cbKeyEv(AppEvent.Kind.keyUp, Keycode.space, Scancode.space), ctx
  );
  assert(rUp.consumed && !w.components.checkbox.isPressed);
  assert(host.sentEvents.length == 2);
  sys.onUnregister();
}

// Command-bound checkbox: mirrors checked & enabled, fires command on click.
unittest {
  struct CbCmds {
    CommandDef keepAudio;
  }

  auto ui = new UiSystemImpl(null);
  auto reg = ui.getCommands();
  const cmds = reg.registerSet!CbCmds("test.cbcmd", [
    CommandInfo("keepAudio", "Keep audio", true),
  ]);
  KeyBinding kb;
  kb.chord = KeyChord(Keycode.a, Scancode.a, 0);
  kb.command = cmds.keepAudio.id;
  reg.bindKey(kb);

  auto state = reg.getStateModel();
  state.setChecked(cmds.keepAudio.id, true);

  CheckboxBuilder cb;
  auto w = cb.name("cbKeepAudio")
    .command(cmds.keepAudio)
    .build(ui, null, RectF(0, 0, 140, 28));

  assert(w.components.textLabel.caption == "Keep audio");
  assert(w.components.tooltip.text == "Keep audio (A)");
  assert(getCheckboxChecked(w));

  auto host = new MockWidgetSystemHost();
  auto sys = new CheckboxSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(w, RectF(0, 0, 140, 28), false, RectF.init),
  ];

  // Click fires command with source button.
  ui.takeQueuedForTest();
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonDown, 10, 14), ctx);
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonUp, 10, 14), ctx);
  auto queued = ui.takeQueuedForTest();
  assert(queued.length == 1 && cmds.keepAudio.matches(queued[0]));
  const got = cmds.keepAudio.payload(queued[0]);
  assert(got.source == CommandSource.button && got.phase == CommandPhase.press);

  // Command state changes propagate on preLayout.
  state.setChecked(cmds.keepAudio.id, false);
  sys.preLayout(ctx);
  assert(!getCheckboxChecked(w));

  state.setEnabled(cmds.keepAudio.id, false);
  sys.preLayout(ctx);
  assert(!w.inputEnabled);
  assert(
    w.components.textLabel.color == w.components.checkbox.style.disabledTextColor
  );
  // Disabled checkbox ignores clicks.
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonDown, 10, 14), ctx);
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonUp, 10, 14), ctx);
  assert(ui.takeQueuedForTest().length == 0);
  sys.onUnregister();
}

// CheckboxBuilder fluent single-axis sizing preserves auto height
unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  CheckboxBuilder cb;
  Widget w = cb
    .name("fracCb")
    .text("Option")
    .fractionWidth(1.0f)
    .build(ui, null, RectF());
  assert(w.components.size !is null);
  assert(w.components.size.width == Dimension(1.0f, SizingMode.fraction));
  assert(w.components.size.height.mode == SizingMode.auto_);
}

// A disabled ancestor disables the checkbox: look, clicks and keys.
unittest {
  auto ui = new UiSystemImpl(null);
  auto panel = ui.makeWidget();
  CheckboxBuilder cb;
  auto w = cb.name("cb")
    .text("Caption")
    .action(ui.getEvents().register("test.cbToggle"))
    .build(ui, panel, RectF(0, 0, 140, 28));
  auto comp = w.components.checkbox;

  auto host = new MockWidgetSystemHost();
  auto sys = new CheckboxSystem();
  sys.onRegister(host);
  host.focused = w;
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(w, RectF(0, 0, 140, 28), false, RectF.init),
  ];

  // Disabled while pressed: the press is cancelled.
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonDown, 10, 14), ctx);
  assert(comp.isPressed);
  panel.inputEnabled = false;
  sys.preLayout(ctx);
  assert(!comp.isPressed);
  assert(w.components.textLabel.color == comp.style.disabledTextColor);
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonUp, 10, 14), ctx);

  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonDown, 10, 14), ctx);
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonUp, 10, 14), ctx);
  assert(!sys.handleCaptureEvent(
    cbKeyEv(AppEvent.Kind.keyDown, Keycode.return_, Scancode.return_), ctx
  ).consumed);
  assert(host.sentEvents.length == 0);

  panel.inputEnabled = true;
  sys.preLayout(ctx);
  assert(w.components.textLabel.color == comp.style.textColor);
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonDown, 10, 14), ctx);
  sys.handleEvent(cbMouseEv(AppEvent.Kind.mouseButtonUp, 10, 14), ctx);
  assert(host.sentEvents.length == 1);
  sys.onUnregister();
}
