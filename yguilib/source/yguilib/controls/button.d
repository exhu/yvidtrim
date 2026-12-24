/**
 * button.d - Plain push button control: `ButtonBuilder` and `createButton`.
 *
 * The `ButtonComponent` (with `ButtonTrigger`, `ButtonRepeat`) is in
 * `yguilib.widgets.button_comp` and its `ButtonStyle` in `yguilib.style`; its
 * behaviour (press animation, action
 * events, repeat, keyboard, disabled state, timers) is implemented by
 * `ButtonSystem` in `yguilib.widgets.internal.button_system`, which processes
 * every visible widget carrying the component. This module's tests cover the
 * builder together with that system.
 */
module yguilib.controls.button;

import yguilib.commands.registry : CommandDef, CommandRegistry;
import yguilib.render.render_types : ColorF, RectF;
import yguilib.style : ButtonShapeStyle, ButtonStyle, defaultButtonHeight,
  defaultButtonWidth, IconStyle, WidgetColors;
import yguilib.controls.internal.common : orDefault;
import yguilib.events.app_event : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.events.keyboard : Keycode, Keymod, Scancode;
import yguilib.timers : TimerId, invalidTimerId;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget, WidgetUpdateScope;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.button_comp : ButtonComponent, ButtonRepeat,
  ButtonTrigger, applyButtonRestColors;
import yguilib.widgets.drawing_comp : Border, TextLabel, applyColors;
import yguilib.widgets.icon_comp : IconComponent, VectorIcon;
import yguilib.widgets.internal.button_system : ButtonSystem;
import yguilib.widgets.layout_comp : Anchor, BuilderSizeSpec, Dimension,
  FluentBuilderSizing, Insets, Size, SizingMode;
import yguilib.widgets.system : SystemEventResult, SystemPhase,
  WidgetSystemContext;
import yguilib.widgets.tooltip_comp : Tooltip;

/// Widget construction styling options (caption, colours, shape, padding,
/// action).
struct ButtonConfig {
  string text = "Button";
  ColorF normalBg = ButtonStyle.init.normal.bg;
  ColorF borderColor = ButtonStyle.init.normal.border;
  ColorF textColor = ButtonStyle.init.normal.text;
  /// Corner radius; 0 gives a rectangular background and border.
  float cornerRadius = ButtonShapeStyle.init.cornerRadius;
  /// Border width; 0 omits the border.
  float borderWidth = ButtonShapeStyle.init.borderWidth;
  float fontSize = ButtonShapeStyle.init.fontSize;
  Insets padding = ButtonShapeStyle.init.padding;
  /// View event id sent on click (null = none).
  EventId actionEvent;
}

/// Fluent builder for push buttons.
struct ButtonBuilder {
  ButtonStyle buttonStyle;
  bool isEnabled = true;
  bool isChecked = false;
  bool isVisible = true;
  bool isFocusable = true;
  ButtonTrigger buttonTrigger = ButtonTrigger.release;
  ButtonRepeat buttonRepeat;
  EventId commandId;

  /// Sets the widget name (a default is used when empty).
  ref ButtonBuilder name(string buttonName) return {
    widgetName = buttonName;
    return this;
  }

  /// Sets the caption text.
  ref ButtonBuilder text(string caption) return {
    config.text = caption;
    return this;
  }

  /**
   * Shows `vectorIcon` instead of a caption, in the text colour of the
   * button state. Use `tooltipText` or `command` to name the button.
   */
  ref ButtonBuilder icon(in VectorIcon vectorIcon, in IconStyle s) return {
    config.text = "";
    iconGlyph = vectorIcon;
    iconStyle = s;
    hasIcon = true;
    return this;
  }

  /// Sets the normal background colour.
  ref ButtonBuilder bg(ColorF color) return {
    config.normalBg = color;
    return this;
  }

  /// Sets the border colour and width.
  ref ButtonBuilder border(ColorF color, float width) return {
    config.borderColor = color;
    config.borderWidth = width;
    return this;
  }

  /// Sets the corner radius.
  ref ButtonBuilder radius(float r) return {
    config.cornerRadius = r;
    return this;
  }

  /// Sets vertical and horizontal caption padding.
  ref ButtonBuilder padding(float vertical, float horizontal) return {
    config.padding = Insets.vh(vertical, horizontal);
    return this;
  }

  /// Sets the caption font size in points.
  ref ButtonBuilder fontSize(float pt) return {
    config.fontSize = pt;
    return this;
  }

  mixin FluentBuilderSizing!ButtonBuilder;

  /// Sets a custom `Anchor` component (`a` must not be null).
  ref ButtonBuilder anchor(Anchor a) return {
    assert(a !is null, "a must not be null");
    customAnchor = a;
    return this;
  }

  /// Attaches a tooltip whose text is taken from the caption.
  ref ButtonBuilder captionTooltip() return {
    hasTooltip = true;
    tooltipHint = null;
    return this;
  }

  /// Attaches a tooltip showing `hintText`.
  ref ButtonBuilder tooltipText(string hintText) return {
    hasTooltip = true;
    tooltipHint = hintText;
    return this;
  }

  /// Sets the view event id sent on click (registered in the build `ui`).
  ref ButtonBuilder action(EventId id) return {
    config.actionEvent = id;
    return this;
  }

  /**
   * Makes the button fire command `def` (source `button`, press phase)
   * instead of sending an action event; mutually exclusive with `action`.
   * The button is disabled while the command is, and unless `tooltipText`
   * or `captionTooltip` is used its tooltip is the command label followed
   * by its shortcut, for example `Play / Pause (Space / K)`.
   *
   * The command must be registered (`CommandRegistry.registerSet`) and its
   * key bindings added before the button is built: the tooltip text is
   * composed at build time. Later changes of the command's enabled state
   * override `enabled`.
   */
  ref ButtonBuilder command(in CommandDef def) return {
    assert(!def.id.isNull, "command is not registered");
    commandId = def.id;
    return this;
  }

  /// Sets the press style. Its `normal` colours become the builder's
  /// bg/border/text; later `bg()`/`border()` calls override them.
  ref ButtonBuilder style(in ButtonStyle s) return {
    buttonStyle = s;
    config.normalBg = s.normal.bg;
    config.borderColor = s.normal.border;
    config.textColor = s.normal.text;
    return this;
  }

  /// Sets the fully pressed background and border colours.
  ref ButtonBuilder pressedColors(ColorF bg, ColorF border) return {
    buttonStyle.pressed.bg = bg;
    buttonStyle.pressed.border = border;
    return this;
  }

  /// Sets the colours shown while a toggle/checkable button is checked.
  ref ButtonBuilder checkedColors(in WidgetColors c) return {
    buttonStyle.checked = c;
    return this;
  }

  /// Sets the colours shown while the button is disabled.
  ref ButtonBuilder disabledColors(in WidgetColors c) return {
    buttonStyle.disabled = c;
    return this;
  }

  /// Sets the caption sink distance in pixels when fully pressed.
  ref ButtonBuilder sink(float px) return {
    buttonStyle.sinkPx = px;
    return this;
  }

  /// Sets when the action event is sent (release by default).
  ref ButtonBuilder trigger(ButtonTrigger t) return {
    buttonTrigger = t;
    return this;
  }

  /// Enables auto-repeat with `delayMs` before the first repeated event
  /// and `intervalMs` between later ones (needs `ButtonTrigger.press`).
  ref ButtonBuilder repeatWithTiming(uint delayMs, uint intervalMs) return {
    buttonRepeat = ButtonRepeat(true, delayMs, intervalMs);
    return this;
  }

  /// Sets the auto-repeat settings; enabled needs `ButtonTrigger.press`.
  ref ButtonBuilder repeat(in ButtonRepeat r) return {
    buttonRepeat = r;
    return this;
  }

  /// Sets the initial enabled state (`Widget.inputEnabled`).
  ref ButtonBuilder enabled(bool on) return {
    isEnabled = on;
    return this;
  }

  /// Sets the initial checked state (overridden by checkable commands).
  ref ButtonBuilder checked(bool on) return {
    isChecked = on;
    return this;
  }

  /// Sets the initial visibility (`Widget.visible`).
  ref ButtonBuilder visible(bool on) return {
    isVisible = on;
    return this;
  }

  /// Sets whether the button gets a `Focus` component (default true), so
  /// Tab can reach it and Enter/Space press it.
  ref ButtonBuilder focusable(bool on) return {
    isFocusable = on;
    return this;
  }

  /// Builds the button widget; `parent` may be null.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(
      !buttonRepeat.enabled || buttonTrigger == ButtonTrigger.press,
      "repeat requires ButtonTrigger.press"
    );
    assert(
      !buttonRepeat.enabled || buttonRepeat.intervalMs > 0,
      "repeat.intervalMs must be > 0"
    );
    assert(buttonStyle.sinkPx >= 0.0f, "sinkPx must be >= 0");
    const bool commandEnabled = prepareCommand(ui);
    const bool startEnabled = isEnabled && commandEnabled;
    auto b = makeButtonBase(ui, parent, rect, "button");
    auto comp = new ButtonComponent();
    comp.style = buttonStyle;
    comp.style.normal = WidgetColors(
      config.normalBg,
      config.borderColor,
      config.textColor
    );
    assert(
      config.actionEvent.isNull
        || ui.getEvents().isRegistered(config.actionEvent),
      "button actionEvent is not registered in this registry"
    );
    comp.actionEvent = config.actionEvent;
    comp.trigger = buttonTrigger;
    comp.repeat = buttonRepeat;
    comp.basePadding = config.padding;
    comp.appliedEnabled = startEnabled;
    bool startChecked = isChecked;
    if (!commandId.isNull) {
      comp.bindCommand(ui.getCommands(), commandId);
      if (comp.isCheckable) {
        startChecked =
          ui.getCommands().getStateModel().getChecked(commandId);
      }
      // The current state is applied below; syncing it again would override
      // `enabled(false)`.
      comp.commandTracker.get.update();
    }
    comp.isChecked = startChecked;
    comp.appliedChecked = startChecked;
    b.component(comp);
    if (!startEnabled) {
      b.inputEnabled(false);
    }
    if (!isVisible) {
      b.visible(false);
    }
    if (isFocusable) {
      b.focus(false);
    }
    Widget w = b.build();
    if (hasIcon) {
      w.components.icon = new IconComponent();
      w.components.icon.style = iconStyle;
      w.components.icon.setIcon(iconGlyph);
    }
    if (!startEnabled) {
      applyColors(w, comp.style.disabled);
    } else if (startChecked) {
      applyColors(w, comp.style.checked);
    }
    return w;
  }

private:
  ButtonConfig config;
  Anchor customAnchor = null;
  string widgetName = null;
  bool hasTooltip = false;
  string tooltipHint = null;
  bool hasIcon = false;
  VectorIcon iconGlyph;
  IconStyle iconStyle;

  /**
   * Creates a `WidgetBuilder` with name, rect, size, anchor, padding, face
   * style, optional tooltip and `handleInput` (hittable, so even a button
   * with no mouse events blocks the pointer). `parent` may be null.
   */
  WidgetBuilder makeButtonBase(
    UiSystem ui,
    Widget parent,
    RectF rect,
    string defaultName
  ) {
    const float initW = rect.width > 0.0f ? rect.width : defaultButtonWidth;
    const float initH = rect.height > 0.0f ? rect.height : defaultButtonHeight;
    const string btnName = orDefault(widgetName, defaultName);

    Size resolvedSize = fSizeSpec.resolve(
      Dimension(initW, SizingMode.fixed),
      Dimension(initH, SizingMode.fixed)
    );
    const RectF initRect = BuilderSizeSpec.resolveInitialRect(
      rect, resolvedSize
    );

    auto b = WidgetBuilder.make(ui)
      .parent(parent)
      .name(btnName)
      .rect(initRect)
      .component(resolvedSize);
    if (customAnchor !is null) {
      b.component(customAnchor);
    }

    b.padding(config.padding);
    applyButtonFace(b, config);
    if (hasTooltip) {
      b.component(Tooltip.withText(tooltipHint));
    }
    // Hittable even without mouse events (e.g. a tooltip-only button).
    b.handleInput(true);
    return b;
  }

  /// Checks the command (registered, exclusive with an action event),
  /// derives the default tooltip and returns the command's enabled state
  /// (true without a command).
  bool prepareCommand(UiSystem ui) {
    if (commandId.isNull) {
      return true;
    }
    assert(config.actionEvent.isNull,
      "a button has either a command or an action event");
    auto cmds = ui.getCommands();
    // `label` asserts that the command is registered.
    const string label = cmds.label(commandId);
    const string shortcut = cmds.shortcutText(commandId);
    if (!hasTooltip) {
      hasTooltip = true;
      tooltipHint = shortcut.length == 0
        ? label
        : label ~ " (" ~ shortcut ~ ")";
    }
    return cmds.getStateModel().getEnabled(commandId);
  }
}

/// Creates a push button; `config` colours override `style.normal`.
/// `parent` may be null.
Widget createButton(
  UiSystem ui,
  Widget parent,
  RectF rect,
  in ButtonConfig config,
  in ButtonStyle style
) {
  ButtonBuilder b;
  b.buttonStyle = style;
  b.config = config;
  return b.build(ui, parent, rect);
}

private:

/// Applies background, optional border, and centered caption styling from
/// `config` to `b`.
void applyButtonFace(WidgetBuilder b, in ButtonConfig config) {
  assert(b !is null, "b must not be null");
  if (config.cornerRadius > 0.0f) {
    b.roundBg(config.normalBg).bgRadius(config.cornerRadius);
  } else {
    b.bg(config.normalBg);
  }

  if (config.borderWidth > 0.0f) {
    b.border(config.borderColor)
      .borderWidth(config.borderWidth)
      .borderStyle(
        config.cornerRadius > 0.0f ? Border.Style.round : Border.Style.rect
      )
      .borderRadius(config.cornerRadius);
  }

  b.text(config.text)
    .textColor(config.textColor)
    .fontSize(config.fontSize)
    .textAlign(TextLabel.Alignment.center);
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto testUi = new UiSystemImpl(null);
  const VectorIcon glyph = VectorIcon("M4 4H20V20Z", "");
  ButtonBuilder b;
  auto btn = b
    .text("Caption")
    .icon(glyph, IconStyle(20, 2))
    .build(testUi, null, RectF(0, 0, 36, 28));
  assert(btn.components.icon.getIcon() == glyph);
  assert(btn.components.icon.style == IconStyle(20, 2));
  assert(btn.components.textLabel.caption == "");
}

// Unit tests for the common builder setters and the button face style
unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.drawing_comp : Background;

  auto testUi = new UiSystemImpl(null);

  // Setters + widget tree
  ButtonBuilder tb;
  auto btn = tb
    .text("Caption")
    .bg(ColorF(0.1f, 0.2f, 0.3f, 1.0f))
    .border(ColorF(0.4f, 0.5f, 0.6f, 1.0f), 1.5f)
    .radius(3.0f)
    .fontSize(15.0f)
    .padding(2.0f, 4.0f)
    .fixedSize(90.0f, 30.0f)
    .tooltipText("Hint")
    .build(testUi, null, RectF(5, 5, 90, 30));
  assert(btn.name == "button");
  assert(btn.inputEnabled);
  assert(btn.handleInput);
  assert(btn.components.background.style == Background.Style.round);
  assert(btn.components.background.cornerRadius == 3.0f);
  assert(btn.components.background.color == ColorF(0.1f, 0.2f, 0.3f, 1.0f));
  assert(btn.components.border.style == Border.Style.round);
  assert(btn.components.border.width == 1.5f);
  assert(btn.components.border.color == ColorF(0.4f, 0.5f, 0.6f, 1.0f));
  assert(btn.components.textLabel.caption == "Caption");
  assert(btn.components.textLabel.fontSize == 15.0f);
  assert(btn.components.textLabel.alignment == TextLabel.Alignment.center);
  assert(btn.components.size.padding == Insets.vh(2.0f, 4.0f));
  assert(btn.components.button !is null);
  assert(btn.components.tooltip.resolveText(btn) == "Hint");

  // Rect background and no border when radius and border width are 0
  ButtonBuilder fb;
  auto flat = fb.radius(0.0f).border(ColorF(1, 1, 1, 1), 0.0f)
    .build(testUi, null, RectF(0, 0, 80, 24));
  assert(flat.components.background.style == Background.Style.rect);
  assert(flat.components.border is null);

  // Name override and default size fallback with caption tooltip
  ButtonBuilder nb;
  auto named = nb.name("custom").captionTooltip()
    .build(testUi, null, RectF.init);
  assert(named.name == "custom");
  assert(named.components.size !is null);
  assert(named.components.tooltip.resolveText(named) == "Button");

  // .size(), .autoSize(), .anchor()
  ButtonBuilder sb;
  auto customSz = Size.fixed(77.0f, 25.0f);
  auto customAnchor = new Anchor();
  auto sized = sb.size(customSz).anchor(customAnchor)
    .build(testUi, null, RectF.init);
  assert(sized.components.size is customSz);
  assert(sized.components.anchor is customAnchor);
  ButtonBuilder ab;
  auto autoBtn = ab.autoSize().build(testUi, null, RectF.init);
  assert(autoBtn.components.size !is null);
  assert(autoBtn.components.size.width.mode == SizingMode.auto_);
  assert(autoBtn.components.size.height.mode == SizingMode.auto_);

  ButtonBuilder fracB;
  auto fracBtn = fracB.fractionWidth(1.0f)
    .build(testUi, null, RectF(0, 0, 0, 28));
  assert(fracBtn.components.size.width == Dimension(1.0f, SizingMode.fraction));
  assert(fracBtn.components.size.height == Dimension(28.0f, SizingMode.fixed));
}

version (unittest) private AppEvent mouseEv(
  AppEvent.Kind kind,
  float x,
  float y
) {
  auto ev = AppEvent(kind);
  ev.getMouse().x = x;
  ev.getMouse().y = y;
  ev.getMouse().button = 1;
  return ev;
}

// Unit tests for ButtonBuilder, enabled state, and ButtonSystem
unittest {
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import std.math : isClose;
  import yguilib.widgets.visible : VisibleWidget;

  bool colorClose(ColorF a, ColorF b) {
    return isClose(a.r, b.r) && isClose(a.g, b.g) && isClose(a.b, b.b) &&
      isClose(a.a, b.a);
  }

  auto host = new MockWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.getEvents();

  // Builder tree and defaults
  ButtonBuilder b;
  auto btn = b
    .text("OK")
    .bg(ColorF(0.3f, 0.3f, 0.3f, 1.0f))
    .fixedSize(100.0f, 30.0f)
    .action(host.evId("okClicked"))
    .build(testUi, null, RectF(10, 10, 100, 30));
  assert(btn !is null);
  assert(btn.name == "button");
  assert(btn.inputEnabled);
  assert(btn.components.textLabel.caption == "OK");
  auto comp = btn.components.button;
  assert(comp !is null);
  assert(comp.appliedEnabled);
  assert(comp.actionEvent == host.evId("okClicked"));
  assert(comp.style.normal.bg == ColorF(0.3f, 0.3f, 0.3f, 1.0f));
  assert(comp.style.normal.border == ButtonConfig.init.borderColor);
  assert(comp.basePadding == ButtonConfig.init.padding);
  assert(comp.style.sinkPx == 2.0f);
  assert(btn.components.background.color == comp.style.normal.bg);

  auto sys = new ButtonSystem();
  sys.onRegister(host);
  assert((sys.getPhases() & SystemPhase.event) != 0);
  assert((sys.getPhases() & SystemPhase.postLayout) != 0);
  assert((sys.getPhases() & SystemPhase.update) == 0);
  assert(sys.getAnimTimerId() == invalidTimerId);

  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(10, 10, 100, 30), false, RectF.init),
  ];
  const Insets base = comp.basePadding;

  // Hover (motion without press) starts no timer
  auto res = sys.handleEvent(
    mouseEv(AppEvent.Kind.mouseMotion, 50, 20), ctx
  );
  assert(!res.consumed && !res.requestUpdateView);
  assert(!sys.isAnyAnimating());
  assert(sys.getAnimTimerId() == invalidTimerId);

  // Press -> timer active, progress and sink grow, padding shifts
  res = sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  assert(!res.consumed);
  assert(comp.isPressed);
  assert(host.isTimerActive(sys.getAnimTimerId()));
  foreach (_; 0 .. 10) {
    sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  }
  assert(comp.pressProgress == 1.0f);
  assert(comp.appliedSink == 2);
  assert(btn.components.size.padding.top == base.top + 2.0f);
  assert(btn.components.size.padding.bottom == base.bottom - 2.0f);
  assert(colorClose(btn.components.background.color, comp.style.pressed.bg));
  // Fully pressed and held: settled, timer stopped
  assert(!sys.isAnyAnimating());
  assert(sys.getAnimTimerId() == invalidTimerId);

  // Release inside -> exactly one event
  host.sentEvents = null;
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 50, 20), ctx);
  assert(!comp.isPressed);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getKind() == AppEvent.Kind.view);
  assert(host.sentEvents[0].getView().id == host.evId("okClicked"));
  assert(host.sentEvents[0].getView().widget is btn);
  assert(host.isTimerActive(sys.getAnimTimerId()));
  foreach (_; 0 .. 20) {
    sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  }
  assert(comp.pressProgress == 0.0f && comp.appliedSink == 0);
  assert(btn.components.size.padding == base);
  assert(btn.components.background.color == comp.style.normal.bg);
  assert(!sys.isAnyAnimating());
  assert(sys.getAnimTimerId() == invalidTimerId);

  // Press, drag off (un-sinks), drag back (re-sinks), drag off, release
  host.sentEvents = null;
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  assert(comp.pressProgress > 0.0f);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 300, 20), ctx);
  assert(!comp.isPressed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 60, 20), ctx);
  assert(comp.isPressed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 300, 20), ctx);
  assert(!comp.isPressed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 300, 20), ctx);
  assert(host.sentEvents.length == 0);
  foreach (_; 0 .. 20) {
    sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  }
  assert(comp.pressProgress == 0.0f);
  assert(btn.components.size.padding == base);
  assert(btn.components.background.color == comp.style.normal.bg);
  assert(sys.getAnimTimerId() == invalidTimerId);

  // Window mouse leave un-presses visually, release still cancels
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  auto leave = AppEvent(AppEvent.Kind.windowMouseLeave);
  sys.handleEvent(leave, ctx);
  assert(!comp.isPressed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 300, 20), ctx);
  assert(host.sentEvents.length == 0);
  foreach (_; 0 .. 20) {
    sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  }
  assert(sys.getAnimTimerId() == invalidTimerId);

  // inputEnabled = false mid-press: pressed button is ignored at once,
  // postLayout applies muted colours and cancels the press
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  assert(comp.appliedSink > 0);
  btn.setDirty(false);
  btn.setLayoutDirty(false);
  btn.inputEnabled = false;
  btn.update(WidgetUpdateScope.visuals);
  assert(btn.getDirty() && !btn.getLayoutDirty());
  sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  assert(!sys.isAnyAnimating());
  sys.postLayout(ctx);
  assert(!comp.appliedEnabled);
  assert(comp.pressProgress == 0.0f && !comp.isPressed);
  assert(btn.components.size.padding == base);
  assert(btn.components.background.color == comp.style.disabled.bg);
  assert(btn.components.textLabel.color == comp.style.disabled.text);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 50, 20), ctx);
  assert(host.sentEvents.length == 0);
  sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  assert(!sys.isAnyAnimating());
  assert(sys.getAnimTimerId() == invalidTimerId);

  // Press on disabled button is ignored
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  assert(!comp.isPressed && !sys.isAnyAnimating());
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 50, 20), ctx);
  assert(host.sentEvents.length == 0);

  // Re-enable restores normal colours on the next postLayout
  btn.inputEnabled = true;
  btn.update(WidgetUpdateScope.visuals);
  sys.postLayout(ctx);
  assert(comp.appliedEnabled);
  assert(btn.components.background.color == comp.style.normal.bg);
  assert(btn.components.border.color == comp.style.normal.border);
  assert(btn.components.textLabel.color == comp.style.normal.text);

  // Builder-disabled button and null-safety
  ButtonBuilder db;
  auto dis = db.enabled(false).action(host.evId("never"))
    .build(testUi, null, RectF(200, 10, 100, 30));
  auto disComp = dis.components.button;
  assert(!dis.inputEnabled && !disComp.appliedEnabled);
  assert(dis.components.background.color == disComp.style.disabled.bg);
  assert(dis.components.textLabel.color == disComp.style.disabled.text);
  ctx.visibleWidgets = [
    VisibleWidget(dis, RectF(200, 10, 100, 30), false, RectF.init),
  ];
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 250, 20), ctx);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 250, 20), ctx);
  assert(host.sentEvents.length == 0);
  // postLayout keeps the builder-disabled colours (already in sync)
  sys.postLayout(ctx);
  assert(dis.components.background.color == disComp.style.disabled.bg);

  // Style/pressedColors and createButton convenience
  ButtonStyle st;
  st.normal.bg = ColorF(0.5f, 0.1f, 0.1f, 1.0f);
  ButtonBuilder sb;
  auto styled = sb.style(st)
    .pressedColors(ColorF(0.1f, 0.1f, 0.1f, 1.0f), ColorF(1, 1, 1, 1))
    .build(testUi, null, RectF(0, 0, 80, 30));
  auto stComp = styled.components.button;
  assert(stComp.style.normal.bg == ColorF(0.5f, 0.1f, 0.1f, 1.0f));
  assert(stComp.style.pressed.bg == ColorF(0.1f, 0.1f, 0.1f, 1.0f));
  ButtonConfig cfg;
  cfg.text = "Created";
  cfg.actionEvent = host.evId("created");
  auto created = createButton(testUi, null, RectF(0, 0, 80, 30), cfg, st);
  auto crComp = created.components.button;
  assert(created.components.textLabel.caption == "Created");
  assert(crComp.actionEvent == host.evId("created"));
  assert(crComp.style.normal.bg == cfg.normalBg);

  // onWidgetReleased cleanup stops timer
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(10, 10, 100, 30), false, RectF.init),
  ];
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  assert(host.isTimerActive(sys.getAnimTimerId()));
  sys.onWidgetReleased(btn);
  assert(!sys.isAnyAnimating());
  assert(sys.getAnimTimerId() == invalidTimerId);
  assert(sys.press.pressed is null);

  // postLayout resets and forgets invisible buttons
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 50, 20), ctx);
  sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  btn.visible = false;
  sys.postLayout(ctx);
  assert(!sys.isAnyAnimating());
  assert(sys.press.pressed is null);
  assert(comp.pressProgress == 0.0f);
  assert(btn.components.size.padding == base);
  assert(sys.getAnimTimerId() == invalidTimerId);
  sys.onUnregister();
}

// Unit tests for ButtonTrigger.press, applyButtonRestColors, builder setters
// and view-event routing through parent ViewComponents
unittest {
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.widget : ViewComponent;
  import yguilib.widgets.visible : VisibleWidget;

  auto host = new MockWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.getEvents();

  void settle(ButtonSystem sys, ref WidgetSystemContext ctx) {
    foreach (_; 0 .. 30) {
      if (sys.getAnimTimerId() != invalidTimerId) {
        sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
      }
    }
  }

  // Builder setters: trigger, sink, disabledColors, visible
  const WidgetColors dimmed = WidgetColors(
    ColorF(0.1f, 0.1f, 0.1f, 1.0f),
    ColorF(0.2f, 0.2f, 0.2f, 1.0f),
    ColorF(0.3f, 0.3f, 0.3f, 1.0f)
  );
  ButtonBuilder b;
  auto btn = b
    .text("Tab")
    .action(host.evId("tabPressed"))
    .trigger(ButtonTrigger.press)
    .sink(1.0f)
    .disabledColors(dimmed)
    .build(testUi, null, RectF(0, 0, 80, 30));
  auto comp = btn.components.button;
  assert(comp.trigger == ButtonTrigger.press);
  assert(comp.style.sinkPx == 1.0f);
  assert(comp.style.disabled == dimmed);
  assert(btn.visible);
  ButtonBuilder hb;
  auto hidden = hb.visible(false).build(testUi, null, RectF(0, 0, 80, 30));
  assert(!hidden.visible);
  ButtonBuilder rb;
  auto relBtn = rb.build(testUi, null, RectF(0, 0, 80, 30));
  assert(relBtn.components.button.trigger ==
    ButtonTrigger.release);

  auto sys = new ButtonSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(0, 0, 80, 30), false, RectF.init),
  ];

  // Press trigger: one event on mouseDown, none on mouseUp
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getKind() == AppEvent.Kind.view);
  assert(host.sentEvents[0].getView().id == host.evId("tabPressed"));
  assert(host.sentEvents[0].getView().widget is btn);
  assert(comp.isPressed);
  assert(host.isTimerActive(sys.getAnimTimerId()));
  settle(sys, ctx);
  assert(comp.pressProgress == 1.0f && comp.appliedSink == 1);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  assert(host.sentEvents.length == 1);
  assert(!comp.isPressed);
  assert(host.isTimerActive(sys.getAnimTimerId()));
  settle(sys, ctx);
  assert(comp.pressProgress == 0.0f && comp.appliedSink == 0);
  assert(btn.components.background.color == comp.style.normal.bg);
  assert(!sys.isAnyAnimating());
  assert(sys.getAnimTimerId() == invalidTimerId);

  // applyButtonRestColors while idle applies at once
  const WidgetColors active = WidgetColors(
    ColorF(0.4f, 0.5f, 0.6f, 1.0f),
    ColorF(0.7f, 0.7f, 0.7f, 1.0f),
    ColorF(1.0f, 1.0f, 0.0f, 1.0f)
  );
  applyButtonRestColors(btn, active);
  assert(comp.style.normal == active);
  assert(btn.components.background.color == active.bg);
  assert(btn.components.border.color == active.border);
  assert(btn.components.textLabel.color == active.text);

  // Mid-press: normal updated, background lerps to new normal on settle
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  assert(comp.pressProgress > 0.0f);
  const WidgetColors inactive = WidgetColors(
    ColorF(0.25f, 0.25f, 0.25f, 1.0f),
    ColorF(0.3f, 0.3f, 0.3f, 1.0f),
    ColorF(0.8f, 0.8f, 0.8f, 1.0f)
  );
  applyButtonRestColors(btn, inactive);
  assert(comp.style.normal == inactive);
  assert(btn.components.background.color != inactive.bg);
  assert(btn.components.textLabel.color == inactive.text);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  settle(sys, ctx);
  assert(comp.pressProgress == 0.0f);
  assert(btn.components.background.color == inactive.bg);
  assert(btn.components.border.color == inactive.border);
  assert(sys.getAnimTimerId() == invalidTimerId);

  // Disabled: rest colours are stored, disabled colours stay visible
  btn.inputEnabled = false;
  btn.update(WidgetUpdateScope.visuals);
  sys.postLayout(ctx);
  assert(btn.components.background.color == dimmed.bg);
  applyButtonRestColors(btn, active);
  assert(comp.style.normal == active);
  assert(btn.components.background.color == dimmed.bg);
  assert(btn.components.textLabel.color == dimmed.text);
  btn.inputEnabled = true;
  btn.update(WidgetUpdateScope.visuals);
  sys.postLayout(ctx);
  assert(btn.components.background.color == active.bg);

  // Routing: parent ViewComponent renames the action event
  auto viewRoot = testUi.makeWidget();
  viewRoot.name = "viewRoot";
  viewRoot.components.view = new ViewComponent;
  viewRoot.components.view.renameIds.set(
    host.evId("clicked"),
    host.evId("renamed")
  );
  ButtonBuilder cb;
  auto child = cb.action(host.evId("clicked"))
    .build(testUi, viewRoot, RectF(0, 0, 80, 30));
  viewRoot.update(WidgetUpdateScope.parentView);
  assert(child.getParentView() is viewRoot);
  ctx.visibleWidgets = [
    VisibleWidget(child, RectF(0, 0, 80, 30), false, RectF.init),
  ];
  host.sentEvents = null;
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getView().id == host.evId("renamed"));
  assert(host.sentEvents[0].getView().widget is child);
  assert(host.sentEvents[0].getView().viewWidget is viewRoot);
  settle(sys, ctx);
  sys.onUnregister();
}

// Unit tests for ButtonRepeat: builder, delay/interval timeline, drag-off
// skip and stop conditions (release, disable, widget release, hide)
unittest {
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.visible : VisibleWidget;

  auto host = new MockWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.getEvents();

  // Builder: repeatWithTiming / repeat set comp.repeat; default is off
  ButtonBuilder db;
  auto plain = db.trigger(ButtonTrigger.press).action(host.evId("plain"))
    .build(testUi, null, RectF(200, 0, 80, 30));
  auto plainComp = plain.components.button;
  assert(!plainComp.repeat.enabled);
  ButtonBuilder sb;
  auto viaStruct = sb.trigger(ButtonTrigger.press)
    .repeat(ButtonRepeat(true))
    .build(testUi, null, RectF(0, 0, 80, 30));
  auto vsComp = viaStruct.components.button;
  assert(vsComp.repeat == ButtonRepeat(true, 400, 80));
  ButtonBuilder b;
  auto btn = b
    .action(host.evId("step"))
    .trigger(ButtonTrigger.press)
    .repeatWithTiming(300, 50)
    .build(testUi, null, RectF(0, 0, 80, 30));
  auto comp = btn.components.button;
  assert(comp.repeat == ButtonRepeat(true, 300, 50));

  auto sys = new ButtonSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;

  // Non-repeat press-trigger button starts no repeat timer
  ctx.visibleWidgets = [
    VisibleWidget(plain, RectF(200, 0, 80, 30), false, RectF.init),
  ];
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 240, 15), ctx);
  assert(host.sentEvents.length == 1);
  assert(sys.repeatTimerId == invalidTimerId);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 240, 15), ctx);

  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(0, 0, 80, 30), false, RectF.init),
  ];

  // Press -> 1 event, delay timer; delay fire -> 2 events, interval timer
  host.sentEvents = null;
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getView().id == host.evId("step"));
  assert(host.isTimerActive(sys.repeatTimerId));
  const TimerId delayId = sys.repeatTimerId;
  sys.onTimer(ctx, delayId, 0.3f);
  assert(host.sentEvents.length == 2);
  assert(host.sentEvents[1].getView().widget is btn);
  assert(sys.repeatTimerId != delayId);
  assert(host.isTimerActive(sys.repeatTimerId));
  sys.onTimer(ctx, sys.repeatTimerId, 0.05f);
  sys.onTimer(ctx, sys.repeatTimerId, 0.05f);
  assert(host.sentEvents.length == 4);

  // Animation timer ticks emit nothing
  assert(host.isTimerActive(sys.getAnimTimerId()));
  sys.onTimer(ctx, sys.getAnimTimerId(), 0.016f);
  assert(host.sentEvents.length == 4);

  // Dragged off: fire skipped, timer kept; dragged back: fire emits
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 300, 15), ctx);
  sys.onTimer(ctx, sys.repeatTimerId, 0.05f);
  assert(host.sentEvents.length == 4);
  assert(host.isTimerActive(sys.repeatTimerId));
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 40, 15), ctx);
  sys.onTimer(ctx, sys.repeatTimerId, 0.05f);
  assert(host.sentEvents.length == 5);

  // Release stops the repeat timer
  const TimerId intervalId = sys.repeatTimerId;
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!host.isTimerActive(intervalId));
  assert(host.sentEvents.length == 5);

  // Disabled mid-hold: next fire emits nothing and stops the timer
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(host.sentEvents.length == 6);
  TimerId heldId = sys.repeatTimerId;
  assert(host.isTimerActive(heldId));
  btn.inputEnabled = false;
  btn.update(WidgetUpdateScope.visuals);
  sys.onTimer(ctx, heldId, 0.3f);
  assert(host.sentEvents.length == 6);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!host.isTimerActive(heldId));
  btn.inputEnabled = true;
  btn.update(WidgetUpdateScope.visuals);
  sys.postLayout(ctx);

  // Widget release stops the repeat timer
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  heldId = sys.repeatTimerId;
  assert(host.isTimerActive(heldId));
  sys.onWidgetReleased(btn);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!host.isTimerActive(heldId));

  // Hidden button: postLayout forgets the press and stops the timer
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  heldId = sys.repeatTimerId;
  assert(host.isTimerActive(heldId));
  btn.visible = false;
  sys.postLayout(ctx);
  assert(sys.press.pressed is null);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!host.isTimerActive(heldId));
  sys.onUnregister();
  assert(sys.repeatTimerId == invalidTimerId);
}

// Edge-case tests: preLayout sync, disable mid-repeat, second press, leave
unittest {
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.visible : VisibleWidget;

  auto host = new MockWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.getEvents();

  ButtonBuilder b1;
  auto btn1 = b1
    .text("One")
    .trigger(ButtonTrigger.press)
    .repeatWithTiming(200, 50)
    .padding(1.0f, 4.0f)
    .sink(4.0f)
    .action(host.evId("act1"))
    .build(testUi, null, RectF(0, 0, 80, 30));

  ButtonBuilder b2;
  auto btn2 = b2
    .text("Two")
    .action(host.evId("act2"))
    .build(testUi, null, RectF(100, 0, 80, 30));

  // applySink must not increase total vertical padding when bottom < sinkPx
  auto comp1 = btn1.components.button;
  comp1.applySink(btn1, 4);
  const auto p = btn1.components.size.padding;
  assert(p.top + p.bottom <= 2.0f + 0.001f);
  comp1.applySink(btn1, 0);

  auto sys = new ButtonSystem();
  assert((sys.getPhases() & SystemPhase.preLayout) != 0);
  sys.onRegister(host);

  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn1, RectF(0, 0, 80, 30), false, RectF.init),
    VisibleWidget(btn2, RectF(100, 0, 80, 30), false, RectF.init),
  ];

  // Disable mid-press/repeat in preLayout stops repeat & anim timers
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(sys.press.pressed is btn1);
  assert(sys.repeatTimerId != invalidTimerId);
  btn1.inputEnabled = false;
  btn1.update(WidgetUpdateScope.visuals);
  sys.preLayout(ctx);
  assert(sys.press.pressed is null);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!sys.isAnyAnimating());
  assert(sys.getAnimTimerId() == invalidTimerId);

  // Re-enable in preLayout
  btn1.inputEnabled = true;
  btn1.update(WidgetUpdateScope.visuals);
  sys.preLayout(ctx);

  // Second mouseButtonDown on btn2 cancels btn1 press and stops repeat
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(sys.press.pressed is btn1);
  assert(sys.repeatTimerId != invalidTimerId);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 140, 15), ctx);
  assert(sys.press.pressed is btn2);
  assert(!comp1.isPressed);
  assert(sys.repeatTimerId == invalidTimerId);

  // windowMouseLeave cancels active press and repeat
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  assert(sys.press.pressed is btn1);
  assert(sys.repeatTimerId != invalidTimerId);
  sys.handleEvent(AppEvent(AppEvent.Kind.windowMouseLeave), ctx);
  assert(sys.press.pressed is null);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!comp1.isPressed);
}

version (unittest) private AppEvent keyEv(
  AppEvent.Kind kind,
  Keycode kc,
  Scancode sc,
  bool repeat
) {
  return AppEvent.keyEvent(kind, AppEvent.KeyData(1, kc, sc, 0, repeat));
}

// Keyboard: focusable default, Enter/Space/keypad Enter act only on the
// focused enabled button, press/release triggers and key repeat.
unittest {
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.visible : VisibleWidget;

  enum AppEvent.Kind down = AppEvent.Kind.keyDown;
  enum AppEvent.Kind up = AppEvent.Kind.keyUp;
  auto host = new MockWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.getEvents();
  ButtonBuilder b1;
  auto ok = b1.action(host.evId("ok"))
    .build(testUi, null, RectF(0, 0, 80, 30));
  ButtonBuilder b2;
  auto other = b2.action(host.evId("other"))
    .build(testUi, null, RectF(100, 0, 80, 30));
  ButtonBuilder b3;
  auto plain = b3.focusable(false).build(testUi, null, RectF(0, 0, 80, 30));
  assert(ok.components.focus !is null && !ok.components.focus.focused);
  assert(plain.components.focus is null);
  auto okComp = ok.components.button;

  auto sys = new ButtonSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(ok, RectF(0, 0, 80, 30), false, RectF.init),
    VisibleWidget(other, RectF(100, 0, 80, 30), false, RectF.init),
  ];
  // Keys are handled in the capture pass; the bubble pass ignores them.
  SystemEventResult capture(AppEvent ev, ref WidgetSystemContext c) {
    assert(!sys.handleEvent(ev, c).consumed);
    return sys.handleCaptureEvent(ev, c);
  }

  // Nothing focused: keys pass through.
  auto res = capture(keyEv(down, Keycode.return_, Scancode.return_,
    false), ctx);
  assert(!res.consumed && !okComp.isPressed);
  assert(!capture(keyEv(up, Keycode.return_, Scancode.return_,
    false), ctx).consumed);

  // Enter on the focused button: down presses, up fires once (release).
  host.focusWidget(ok);
  res = capture(keyEv(down, Keycode.return_, Scancode.return_,
    false), ctx);
  assert(res.consumed && okComp.isPressed);
  assert(host.isTimerActive(sys.getAnimTimerId()));
  assert(host.sentEvents.length == 0);
  // Auto-repeat and pointer motion/release keep the key press.
  assert(capture(keyEv(down, Keycode.return_, Scancode.return_,
    true), ctx).consumed);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseMotion, 300, 20), ctx);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 300, 20), ctx);
  sys.handleEvent(AppEvent(AppEvent.Kind.windowMouseLeave), ctx);
  assert(okComp.isPressed && host.sentEvents.length == 0);
  // Another activation key's release does not end the press.
  assert(capture(keyEv(up, Keycode.space, Scancode.space, false),
    ctx).consumed);
  assert(okComp.isPressed);
  assert(capture(keyEv(up, Keycode.return_, Scancode.return_,
    false), ctx).consumed);
  assert(!okComp.isPressed);
  assert(host.sentEvents.length == 1);
  assert(host.sentEvents[0].getView().id == host.evId("ok"));
  assert(host.sentEvents[0].getView().widget is ok);

  // Space and keypad Enter work too; only the focused button fires.
  host.sentEvents = null;
  host.focusWidget(other);
  capture(keyEv(down, Keycode.space, Scancode.space, false), ctx);
  capture(keyEv(up, Keycode.space, Scancode.space, false), ctx);
  capture(keyEv(down, Keycode.kpEnter, Scancode.kpEnter, false),
    ctx);
  capture(keyEv(up, Keycode.kpEnter, Scancode.kpEnter, false), ctx);
  assert(host.sentEvents.length == 2);
  assert(host.sentEvents[0].getView().id == host.evId("other"));
  assert(host.sentEvents[1].getView().widget is other);

  // Other keys and Ctrl+Enter are not consumed.
  assert(!capture(keyEv(down, Keycode.a, Scancode.a, false),
    ctx).consumed);
  assert(!capture(AppEvent.keyEvent(down, AppEvent.KeyData(1,
    Keycode.return_, Scancode.return_, Keymod.lctrl, false)), ctx).consumed);

  // Focus moved away while held: release un-presses without firing.
  host.sentEvents = null;
  host.focusWidget(ok);
  capture(keyEv(down, Keycode.space, Scancode.space, false), ctx);
  host.focusWidget(other);
  capture(keyEv(up, Keycode.space, Scancode.space, false), ctx);
  assert(!okComp.isPressed && sys.press.pressed is null);
  assert(host.sentEvents.length == 0);

  // A disabled focused button does nothing.
  ok.inputEnabled = false;
  host.focusWidget(ok);
  res = capture(keyEv(down, Keycode.return_, Scancode.return_,
    false), ctx);
  assert(!res.consumed && !okComp.isPressed);
  capture(keyEv(up, Keycode.return_, Scancode.return_, false), ctx);
  assert(host.sentEvents.length == 0);
  ok.inputEnabled = true;

  // A focused widget without ButtonComponent is ignored.
  auto notButton = testUi.makeWidget();
  host.focusWidget(notButton);
  assert(!capture(keyEv(down, Keycode.space, Scancode.space, false),
    ctx).consumed);
  sys.onUnregister();
}

// Keyboard on press-trigger buttons with ButtonRepeat: fires on keyDown,
// repeats while held, stops on keyUp.
unittest {
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.visible : VisibleWidget;

  auto host = new MockWidgetSystemHost();
  auto testUi = new UiSystemImpl(null);
  host.registry = testUi.getEvents();
  ButtonBuilder b;
  auto btn = b.action(host.evId("step"))
    .trigger(ButtonTrigger.press)
    .repeatWithTiming(300, 50)
    .build(testUi, null, RectF(0, 0, 80, 30));
  auto sys = new ButtonSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(0, 0, 80, 30), false, RectF.init),
  ];
  SystemEventResult capture(AppEvent ev, ref WidgetSystemContext c) {
    return sys.handleCaptureEvent(ev, c);
  }

  host.focusWidget(btn);
  capture(keyEv(AppEvent.Kind.keyDown, Keycode.space, Scancode.space,
    false), ctx);
  assert(host.sentEvents.length == 1);
  assert(host.isTimerActive(sys.repeatTimerId));
  sys.onTimer(ctx, sys.repeatTimerId, 0.3f);
  sys.onTimer(ctx, sys.repeatTimerId, 0.05f);
  assert(host.sentEvents.length == 3);
  // OS key repeat does not add events; the timer drives repeat.
  capture(keyEv(AppEvent.Kind.keyDown, Keycode.space, Scancode.space,
    true), ctx);
  assert(host.sentEvents.length == 3);
  const TimerId intervalId = sys.repeatTimerId;
  capture(keyEv(AppEvent.Kind.keyUp, Keycode.space, Scancode.space,
    false), ctx);
  assert(sys.repeatTimerId == invalidTimerId);
  assert(!host.isTimerActive(intervalId));
  assert(host.sentEvents.length == 3);
  sys.onUnregister();
}

// Command buttons: fire on click, enabled sync, tooltip text.
unittest {
  import yguilib.commands.registry : CommandInfo, CommandPayload, CommandPhase,
    CommandSource, KeyBinding;
  import yguilib.events.keyboard : KeyChord;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.tooltip_comp : Tooltip;
  import yguilib.widgets.visible : VisibleWidget;

  static struct Cmds {
    CommandDef play;
    CommandDef stop;
  }

  auto ui = new UiSystemImpl(null);
  const cmds = ui.getCommands().registerSet!Cmds("test.btn", [
    CommandInfo("play", "Play / Pause"),
    CommandInfo("stop", "Stop"),
  ]);
  KeyBinding kb;
  kb.chord = KeyChord(Keycode.space, Scancode.space, 0);
  kb.command = cmds.play.id;
  ui.getCommands().bindKey(kb);
  kb.chord = KeyChord(Keycode.k, Scancode.k, 0);
  ui.getCommands().bindKey(kb);

  ButtonBuilder pb;
  auto play = pb.text("Play").command(cmds.play).fixedSize(80, 30)
    .build(ui, null, RectF(0, 0, 80, 30));
  ButtonBuilder sb;
  auto stop = sb.command(cmds.stop).fixedSize(80, 30)
    .build(ui, null, RectF(100, 0, 80, 30));
  ButtonBuilder eb;
  auto explicit = eb.command(cmds.play).tooltipText("Custom")
    .build(ui, null, RectF(200, 0, 80, 30));

  // Tooltip: label and shortcuts, label only, explicit text wins.
  assert(play.components.tooltip.text == "Play / Pause (Space / K)");
  assert(stop.components.tooltip.text == "Stop");
  assert(explicit.components.tooltip.text == "Custom");

  auto host = new MockWidgetSystemHost();
  auto sys = new ButtonSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(play, RectF(0, 0, 80, 30), false, RectF.init),
    VisibleWidget(stop, RectF(100, 0, 80, 30), false, RectF.init),
  ];

  // Click: one command event with source button, no action event.
  ui.takeQueuedForTest();
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  auto queued = ui.takeQueuedForTest();
  assert(queued.length == 1 && host.sentEvents.length == 0);
  assert(cmds.play.matches(queued[0]));
  const got = cmds.play.payload(queued[0]);
  assert(got.source == CommandSource.button);
  assert(got.phase == CommandPhase.press && !got.repeat);

  // Disabling the command disables the button; re-enabling restores it.
  const comp = play.components.button;
  auto state = ui.getCommands().getStateModel();
  state.setEnabled(cmds.play.id, false);
  sys.preLayout(ctx);
  assert(!play.inputEnabled && stop.inputEnabled);
  sys.postLayout(ctx);
  assert(play.components.background.color == comp.style.disabled.bg);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  assert(ui.takeQueuedForTest().length == 0);
  state.setEnabled(cmds.play.id, true);
  sys.preLayout(ctx);
  sys.postLayout(ctx);
  assert(play.inputEnabled);
  assert(play.components.background.color == comp.style.normal.bg);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 40, 15), ctx);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 40, 15), ctx);
  assert(ui.takeQueuedForTest().length == 1);

  // A button built while its command is disabled starts disabled.
  state.setEnabled(cmds.stop.id, false);
  ButtonBuilder lb;
  auto late = lb.command(cmds.stop).build(ui, null, RectF(0, 0, 80, 30));
  assert(!late.inputEnabled);

  // Binding directly to a disabled command syncs on the first pass, while
  // a builder's `enabled(false)` survives it.
  ButtonBuilder db;
  auto direct = db.build(ui, null, RectF(0, 0, 80, 30));
  direct.components.button.bindCommand(ui.getCommands(), cmds.stop.id);
  ButtonBuilder ob;
  auto off = ob.command(cmds.play).enabled(false)
    .build(ui, null, RectF(100, 0, 80, 30));
  ctx.visibleWidgets = [
    VisibleWidget(direct, RectF(0, 0, 80, 30), false, RectF.init),
    VisibleWidget(off, RectF(100, 0, 80, 30), false, RectF.init),
  ];
  sys.preLayout(ctx);
  assert(!direct.inputEnabled && !off.inputEnabled);

  // Auto-repeat re-fires with repeat set.
  state.setEnabled(cmds.stop.id, true);
  ButtonBuilder rb;
  auto rep = rb.command(cmds.stop).trigger(ButtonTrigger.press)
    .repeatWithTiming(300, 50).build(ui, null, RectF(300, 0, 80, 30));
  ctx.visibleWidgets = [
    VisibleWidget(rep, RectF(300, 0, 80, 30), false, RectF.init),
  ];
  ui.takeQueuedForTest();
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonDown, 340, 15), ctx);
  sys.onTimer(ctx, sys.repeatTimerId, 0.3f);
  queued = ui.takeQueuedForTest();
  assert(queued.length == 2);
  assert(!cmds.stop.payload(queued[0]).repeat);
  assert(cmds.stop.payload(queued[1]).repeat);
  sys.handleEvent(mouseEv(AppEvent.Kind.mouseButtonUp, 340, 15), ctx);
  sys.onUnregister();
}

// Checkable command button: mirrors checked state and checked colours.
unittest {
  import yguilib.commands.registry : CommandInfo;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.widgets.visible : VisibleWidget;

  struct ToggleCmds {
    CommandDef loop;
  }

  auto ui = makeHeadlessUiSystem();
  auto reg = ui.getCommands();
  const cmds = reg.registerSet!ToggleCmds("test.togbtn", [
    CommandInfo("loop", "Toggle Loop", true),
  ]);
  auto state = reg.getStateModel();
  const checkedCol = WidgetColors(
    ColorF(0.10f, 0.50f, 0.70f, 1.0f),
    ColorF(0.20f, 0.80f, 0.95f, 1.0f),
    ColorF(1.0f, 1.0f, 1.0f, 1.0f)
  );

  // Starts unchecked -> normal colours.
  ButtonBuilder b1;
  auto btn = b1.name("btnLoop")
    .text("Loop")
    .command(cmds.loop)
    .checkedColors(checkedCol)
    .build(ui, null, RectF(0, 0, 80, 30));
  const comp = btn.components.button;
  assert(comp.isCheckable && !comp.isChecked);
  assert(btn.components.background.color == comp.style.normal.bg);

  auto host = new MockWidgetSystemHost();
  auto sys = new ButtonSystem();
  sys.onRegister(host);
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(0, 0, 80, 30), false, RectF.init),
  ];

  // Checking the command switches to checked colours.
  state.setChecked(cmds.loop.id, true);
  sys.preLayout(ctx);
  assert(comp.isChecked);
  assert(btn.components.background.color == checkedCol.bg);
  assert(btn.components.border.color == checkedCol.border);

  // Disabling while checked shows disabled colours; re-enabling restores
  // checked colours.
  state.setEnabled(cmds.loop.id, false);
  sys.preLayout(ctx);
  assert(!btn.inputEnabled);
  assert(btn.components.background.color == comp.style.disabled.bg);
  state.setEnabled(cmds.loop.id, true);
  sys.preLayout(ctx);
  assert(btn.inputEnabled && comp.isChecked);
  assert(btn.components.background.color == checkedCol.bg);

  // Building while already checked starts with checked colours.
  ButtonBuilder b2;
  auto late = b2.name("btnLoopLate")
    .text("Loop")
    .command(cmds.loop)
    .checkedColors(checkedCol)
    .build(ui, null, RectF(0, 0, 80, 30));
  assert(late.components.button.isChecked);
  assert(late.components.background.color == checkedCol.bg);

  // Unchecking restores normal colours.
  state.setChecked(cmds.loop.id, false);
  sys.preLayout(ctx);
  assert(!comp.isChecked);
  assert(btn.components.background.color == comp.style.normal.bg);
  sys.onUnregister();
}

// A disabled ancestor disables the button; the button's own flag still counts
// after the ancestor is enabled again.
unittest {
  import yguilib.events.app_event : AppEvent;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.internal.button_system : ButtonSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;
  import yguilib.widgets.visible : VisibleWidget;

  auto ui = new UiSystemImpl(null);
  auto host = new MockWidgetSystemHost();
  auto sys = new ButtonSystem();
  sys.onRegister(host);
  auto panel = ui.makeWidget();
  ButtonBuilder b;
  auto btn = b.text("Go")
    .action(host.evId("go"))
    .build(ui, panel, RectF(0, 0, 100, 30));
  auto comp = btn.components.button;
  WidgetSystemContext ctx;
  ctx.host = host;
  ctx.visibleWidgets = [
    VisibleWidget(btn, RectF(0, 0, 100, 30), false, RectF.init),
  ];

  /// Clicks the button; returns the number of events sent.
  size_t click() {
    host.sentEvents = null;
    foreach (kind; [
      AppEvent.Kind.mouseButtonDown, AppEvent.Kind.mouseButtonUp
    ]) {
      sys.handleEvent(
        AppEvent.mouseEvent(
          kind, AppEvent.MouseData(1, 10.0f, 10.0f, 0, 0, 0, 1)
        ),
        ctx
      );
    }
    return host.sentEvents.length;
  }

  assert(click() == 1);
  panel.inputEnabled = false;
  sys.preLayout(ctx);
  assert(btn.inputEnabled);
  assert(btn.components.background.color == comp.style.disabled.bg);
  assert(click() == 0);

  panel.inputEnabled = true;
  sys.preLayout(ctx);
  assert(btn.components.background.color == comp.style.normal.bg);
  assert(click() == 1);

  btn.inputEnabled = false;
  panel.inputEnabled = false;
  sys.preLayout(ctx);
  panel.inputEnabled = true;
  sys.preLayout(ctx);
  assert(btn.components.background.color == comp.style.disabled.bg);
  assert(click() == 0);
  sys.onUnregister();
}
