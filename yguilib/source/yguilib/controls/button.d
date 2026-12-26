/**
 * button.d - Plain push button control: `ButtonBuilder`.
 *
 * A button is one widget without a component or system of its own. The builder
 * combines generic components: `PressAction` (event or command, trigger,
 * repeat), `PressState` and `StateLook` (`ButtonStyle` colours, press
 * animation), `HoverState` if it has hover colours, `Focus`, and the face
 * (`Background`, `Border`, `TextLabel` or `IconComponent`).
 * `Widget.inputEnabled` is the enabled flag.
 */
module yguilib.controls.button;

import yguilib.render.render_types : ColorF, RectF;
import yguilib.style : ButtonShapeStyle, ButtonStyle,
  defaultButtonFocusedColors, defaultButtonHeight, defaultButtonWidth,
  dialogDefaultButtonBorder, IconStyle, WidgetColors;
import yguilib.controls.internal.common : ControlBase, FaceSpec, applyFace,
  applyDefaultCommandTooltip, assertEventRegistered;
import yguilib.controls.options : ActivationOptions, ControlOptions,
  SizeOptions;
import yguilib.events.event_id : EventId;
import yguilib.theme : isThemeColorArg;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.icon_comp : IconComponent, VectorIcon;
import yguilib.widgets.input_comp : AccessKey, HoverState, PressAction,
  PressRepeat, PressState, PressTrigger;
import yguilib.widgets.layout_comp : Insets, Size;
import yguilib.widgets.state_look_comp : StateLook;

/// Fluent builder for push buttons.
struct ButtonBuilder {
  ButtonStyle buttonStyle;
  bool isEnabled = true;
  bool isChecked = false;
  PressTrigger buttonTrigger = PressTrigger.release;
  PressRepeat buttonRepeat;
  bool hasHover = false;

  /// Sets the widget name (a default is used when empty).
  ref ButtonBuilder name(string buttonName) return {
    fBase.setName(buttonName);
    return this;
  }

  /// Sets the caption text.
  ref ButtonBuilder text(string caption) return {
    fText = caption;
    return this;
  }

  /**
   * Shows `vectorIcon` instead of a caption, in the text colour of the
   * button state. Use `tooltipText` or `command` to name the button.
   */
  ref ButtonBuilder icon(in VectorIcon vectorIcon, in IconStyle s) return {
    fText = "";
    iconGlyph = vectorIcon;
    iconStyle = s;
    hasIcon = true;
    return this;
  }

  /// Sets the normal background colour.
  ref ButtonBuilder bg(C)(C color) return if (isThemeColorArg!C) {
    buttonStyle.normal.bg = color;
    return this;
  }

  /// Sets the border colour and width.
  ref ButtonBuilder border(C)(C color, float width) return
  if (isThemeColorArg!C) {
    buttonStyle.normal.border = color;
    fShape.borderWidth = width;
    return this;
  }

  /// Sets the corner radius.
  ref ButtonBuilder radius(float r) return {
    fShape.cornerRadius = r;
    return this;
  }

  /// Sets vertical and horizontal caption padding.
  ref ButtonBuilder padding(float vertical, float horizontal) return {
    fShape.padding = Insets.vh(vertical, horizontal);
    return this;
  }

  /// Sets the caption font size in points.
  ref ButtonBuilder fontSize(float pt) return {
    fShape.fontSize = pt;
    return this;
  }

  /// Sets the sizing; unset axes take the build rectangle's size.
  ref ButtonBuilder sizing(SizeOptions s) return {
    fBase.setSizing(s);
    return this;
  }

  /// Sets visibility, focus, anchor and tooltip. A command without a set
  /// tooltip shows its label and shortcut, for example
  /// `Play / Pause (Space / K)`.
  ref ButtonBuilder options(ControlOptions o) return {
    fOptions = o;
    return this;
  }

  /**
   * Sets what a click does: send an action event or fire a command. A
   * command button is disabled while its command is; later changes of the
   * command's enabled state override `enabled`.
   */
  ref ButtonBuilder activation(ActivationOptions a) return {
    fActivation = a;
    return this;
  }

  /// Sets the press style, replacing all state colours; later `bg()`/`border()`
  /// calls override the `normal` ones.
  ref ButtonBuilder style(in ButtonStyle s) return {
    buttonStyle = s;
    isHoverTextNormal = false;
    isPressedTextNormal = false;
    isFocusedTextNormal = false;
    return this;
  }

  /// Makes the button react to the pointer: it fades to these background and
  /// border colours while hovered, except while checked. The text keeps its
  /// `normal` colour.
  ref ButtonBuilder hoverColors(B, R)(B bg, R border) return
  if (isThemeColorArg!B && isThemeColorArg!R) {
    buttonStyle.hovered.bg = bg;
    buttonStyle.hovered.border = border;
    isHoverTextNormal = true;
    hasHover = true;
    return this;
  }

  /// Sets the fully pressed background and border colours. The text keeps its
  /// `normal` colour.
  ref ButtonBuilder pressedColors(B, R)(B bg, R border) return
  if (isThemeColorArg!B && isThemeColorArg!R) {
    buttonStyle.pressed.bg = bg;
    buttonStyle.pressed.border = border;
    isPressedTextNormal = true;
    return this;
  }

  /// Sets the background and border colours shown while the button has visible
  /// focus and is not checked. The text keeps its `normal` colour.
  ref ButtonBuilder focusedColors(B, R)(B bg, R border) return
  if (isThemeColorArg!B && isThemeColorArg!R) {
    WidgetColors c;
    c.bg = bg;
    c.border = border;
    buttonStyle.focused = c;
    isFocusedTextNormal = true;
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
  ref ButtonBuilder trigger(PressTrigger t) return {
    buttonTrigger = t;
    return this;
  }

  /// Enables auto-repeat with `delayMs` before the first repeated event
  /// and `intervalMs` between later ones (needs `PressTrigger.press`).
  ref ButtonBuilder repeatWithTiming(uint delayMs, uint intervalMs) return {
    buttonRepeat = PressRepeat(true, delayMs, intervalMs);
    return this;
  }

  /// Sets the auto-repeat settings; enabled needs `PressTrigger.press`.
  ref ButtonBuilder repeat(in PressRepeat r) return {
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

  /// Makes this the default button of its dialog, pressed by Enter (see
  /// `DefaultButton`). Default resting colours get an accent border.
  ref ButtonBuilder defaultButton(bool on) return {
    isDefault = on;
    return this;
  }

  /// Makes Alt+`key` (an ASCII letter or digit) press the button (see
  /// `AccessKey`).
  ref ButtonBuilder accessKey(char key) return {
    assert(AccessKey.isValidKey(key), "key must be an ASCII letter or digit");
    fAccessKey = key;
    return this;
  }

  /// Builds the button widget; `parent` may be null.
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(
      !buttonRepeat.enabled || buttonTrigger == PressTrigger.press,
      "repeat requires PressTrigger.press"
    );
    assert(
      !buttonRepeat.enabled || buttonRepeat.intervalMs > 0,
      "repeat.intervalMs must be > 0"
    );
    assert(buttonStyle.sinkPx >= 0.0f, "sinkPx must be >= 0");
    const bool commandEnabled = prepareCommand(ui);
    const bool startEnabled = isEnabled && commandEnabled;
    auto b = makeButtonBase(ui, parent, rect);
    PressAction action = makePressAction(ui);
    b.component(action).component(new PressState()).defaultButton(isDefault);
    if (hasHover) {
      b.component(new HoverState());
    }
    if (fAccessKey != '\0') {
      b.component(AccessKey.activating(fAccessKey, null));
    }
    if (!startEnabled) {
      b.inputEnabled(false);
    }
    fOptions.applyTo(b);
    Widget w = b.build();
    if (hasIcon) {
      w.components.icon = new IconComponent();
      w.components.icon.style = iconStyle;
      w.components.icon.setIcon(iconGlyph);
    }
    w.components.stateLook = makeStateLook(ui, action);
    w.components.stateLook.reset(w);
    return w;
  }

private:
  ControlBase fBase = ControlBase.withDefaultName("button");
  ButtonShapeStyle fShape;
  string fText = "Button";
  ControlOptions fOptions;
  ActivationOptions fActivation;
  /// Set by `hoverColors` / `pressedColors` / `focusedColors`, which take no
  /// text colour.
  bool isHoverTextNormal = false;
  bool isPressedTextNormal = false;
  bool isFocusedTextNormal = false;
  bool hasIcon = false;
  bool isDefault = false;
  /// '\0' for none.
  char fAccessKey = '\0';
  VectorIcon iconGlyph;
  IconStyle iconStyle;

  PressAction makePressAction(UiSystem ui) {
    const EventId event = fActivation.getAction();
    assertEventRegistered(
      ui.getEvents(),
      event,
      "button actionEvent is not registered in this registry"
    );
    auto action = new PressAction();
    action.event = event;
    action.trigger = buttonTrigger;
    action.repeat = buttonRepeat;
    const EventId commandId = fActivation.getCommand();
    if (!commandId.isNull) {
      action.bindCommand(ui.getCommands(), commandId);
      // `build` applies the current state; syncing it again would override
      // `enabled(false)`.
      action.commandTracker.get.update();
    }
    return action;
  }

  StateLook makeStateLook(UiSystem ui, const PressAction action) {
    auto look = new StateLook();
    look.style = buttonStyle;
    if (isHoverTextNormal) {
      look.style.hovered.text = buttonStyle.normal.text;
    }
    if (isPressedTextNormal) {
      look.style.pressed.text = buttonStyle.normal.text;
    }
    if (isFocusedTextNormal) {
      look.style.focused.get.text = buttonStyle.normal.text;
    }
    // Not for own resting colours: focus would replace them.
    const bool isPlain = buttonStyle.normal == ButtonStyle.init.normal;
    if (look.style.focused.isNull && isPlain) {
      look.style.focused = defaultButtonFocusedColors;
    }
    if (isDefault && isPlain) {
      look.style.normal.border = dialogDefaultButtonBorder;
    }
    look.isChecked = action.isCheckable
      ? ui.getCommands().getStateModel().getChecked(action.command)
      : isChecked;
    return look;
  }

  /**
   * Creates a `WidgetBuilder` with name, rect, size, padding, face
   * style, optional tooltip and `handleInput` (hittable, so even a button
   * with no mouse events blocks the pointer). `parent` may be null.
   */
  WidgetBuilder makeButtonBase(UiSystem ui, Widget parent, RectF rect) {
    const float initW = rect.width > 0.0f ? rect.width : defaultButtonWidth;
    const float initH = rect.height > 0.0f ? rect.height : defaultButtonHeight;
    Size resolvedSize = fBase.sizing.resolveFixed(initW, initH);
    auto b = fBase.startRoot(ui, parent, rect, resolvedSize).builder;

    b.padding(fShape.padding);
    applyFace(b, FaceSpec(
      buttonStyle.normal.bg, buttonStyle.normal.border,
      fShape.borderWidth, fShape.cornerRadius
    ));
    b.text(fText)
      .textColor(buttonStyle.normal.text)
      .fontSize(fShape.fontSize)
      .textAlign(TextLabel.Alignment.center);
    fOptions.applyTooltipTo(b, true);
    // Hittable even without mouse events (e.g. a tooltip-only button).
    b.handleInput(true);
    return b;
  }

  /// Checks the command (registered), derives the default tooltip and returns
  /// the command's enabled state (true without a command).
  bool prepareCommand(UiSystem ui) {
    const EventId commandId = fActivation.getCommand();
    if (commandId.isNull) {
      return true;
    }
    auto cmds = ui.getCommands();
    applyDefaultCommandTooltip(cmds, commandId, fOptions);
    // A command without label and shortcut shows the caption.
    if (fOptions.tooltip.isNull) {
      fOptions = fOptions.withCaptionTooltip();
    }
    return cmds.getStateModel().getEnabled(commandId);
  }
}

package(yguilib):

/// Parameters for building a non-focusable icon arrow button.
struct ArrowButtonSpec {
  string name;
  float width = 0.0f;
  float height = 0.0f;
  VectorIcon icon;
  IconStyle iconStyle;
  float cornerRadius = 0.0f;
  Insets padding;
  ButtonStyle style;
  float borderWidth = 0.0f;
  PressRepeat repeat;
  EventId event;
  bool enabled = true;
  bool visible = true;
}

/// Builds an icon arrow push button under `parent` (allowed to be null).
Widget buildArrowButton(
  UiSystem ui,
  Widget parent,
  in ArrowButtonSpec spec
) {
  ButtonBuilder b;
  b.name(spec.name)
    .icon(spec.icon, spec.iconStyle)
    .sizing(SizeOptions.fixed(spec.width, spec.height))
    .style(spec.style)
    .border(spec.style.normal.border, spec.borderWidth)
    .radius(spec.cornerRadius)
    .trigger(PressTrigger.press)
    .repeat(spec.repeat)
    .activation(ActivationOptions.fromAction(spec.event))
    .enabled(spec.enabled)
    .options(
      ControlOptions().withVisible(spec.visible).withFocusable(false));
  b.fShape.padding = spec.padding;
  return b.build(ui, parent, RectF(0, 0, spec.width, spec.height));
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;

  auto ui = new UiSystemImpl(null);
  auto parent = ui.makeWidget();
  ArrowButtonSpec spec;
  spec.name = "incBtn";
  spec.width = 18.0f;
  spec.height = 20.0f;
  spec.icon = VectorIcon("M4 4H20V20Z", "");
  spec.iconStyle = IconStyle(12, 2);
  spec.cornerRadius = 3.0f;
  spec.padding = Insets(1.0f, 2.0f, 3.0f, 4.0f);
  spec.style.normal.bg = ColorF(0.1f, 0.2f, 0.3f, 1.0f);
  spec.style.normal.border = ColorF(0.4f, 0.5f, 0.6f, 1.0f);
  spec.style.sinkPx = 1.0f;
  spec.borderWidth = 1.5f;
  spec.repeat = PressRepeat(true, 300, 50);
  spec.event = ui.getEvents().register("test.arrow");

  auto btn = buildArrowButton(ui, parent, spec);
  assert(parent.getChildren()[0] is btn && btn.name == "incBtn");
  assert(btn.rect.width == 18.0f && btn.rect.height == 20.0f);
  assert(btn.components.icon.getIcon() == spec.icon);
  assert(btn.components.icon.style == spec.iconStyle);
  assert(btn.components.textLabel.caption == "");
  assert(btn.components.size.padding == spec.padding);
  assert(btn.components.background.cornerRadius == 3.0f);
  assert(btn.components.background.color == spec.style.normal.bg);
  assert(btn.components.border.width == 1.5f);
  assert(btn.components.border.color == spec.style.normal.border);
  assert(btn.components.stateLook.style.sinkPx == 1.0f);
  auto action = btn.components.pressAction;
  assert(action.event == spec.event && action.repeat == spec.repeat);
  assert(action.trigger == PressTrigger.press);
  assert(btn.visible && btn.inputEnabled && btn.components.focus is null);

  spec.enabled = false;
  spec.visible = false;
  auto off = buildArrowButton(ui, null, spec);
  assert(!off.visible && !off.inputEnabled);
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
  import yguilib.widgets.drawing_comp : Background, Border;
  import yguilib.widgets.layout_comp : Anchor, Dimension, SizingMode;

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
    .sizing(SizeOptions.fixed(90.0f, 30.0f))
    .options(ControlOptions().withTooltipText("Hint"))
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
  assert(btn.components.pressAction !is null);
  assert(btn.components.pressState !is null);
  assert(btn.components.stateLook !is null);
  assert(btn.components.tooltip.resolveText(btn) == "Hint");

  // Rect background and no border when radius and border width are 0
  ButtonBuilder fb;
  auto flat = fb.radius(0.0f).border(ColorF(1, 1, 1, 1), 0.0f)
    .build(testUi, null, RectF(0, 0, 80, 24));
  assert(flat.components.background.style == Background.Style.rect);
  assert(flat.components.border is null);

  // Name override and default size fallback with caption tooltip
  ButtonBuilder nb;
  auto named = nb.name("custom")
    .options(ControlOptions().withCaptionTooltip())
    .build(testUi, null, RectF.init);
  assert(named.name == "custom");
  assert(named.components.size !is null);
  assert(named.components.tooltip.resolveText(named) == "Button");

  // Custom size, auto size, anchor
  ButtonBuilder sb;
  auto customSz = Size.fixed(77.0f, 25.0f);
  auto customAnchor = new Anchor();
  auto sized = sb.sizing(SizeOptions.fromSize(customSz))
    .options(ControlOptions().withAnchor(customAnchor))
    .build(testUi, null, RectF.init);
  assert(sized.components.size is customSz);
  assert(sized.components.anchor is customAnchor);
  ButtonBuilder ab;
  auto autoBtn = ab.sizing(SizeOptions.autoSize())
    .build(testUi, null, RectF.init);
  assert(autoBtn.components.size !is null);
  assert(autoBtn.components.size.width.mode == SizingMode.auto_);
  assert(autoBtn.components.size.height.mode == SizingMode.auto_);

  ButtonBuilder fracB;
  auto fracBtn = fracB.sizing(SizeOptions().withFractionWidth(1.0f))
    .build(testUi, null, RectF(0, 0, 0, 28));
  assert(fracBtn.components.size.width == Dimension(1.0f, SizingMode.fraction));
  assert(fracBtn.components.size.height == Dimension(28.0f, SizingMode.fixed));
}

version (unittest) {
  import yguilib.commands.registry : CommandDef, CommandInfo, CommandPayload,
    CommandPhase, CommandSource, KeyBinding;
  import yguilib.events.keyboard : KeyChord, Keycode, Scancode;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.internal.press_action_system : PressFixture;
  import yguilib.widgets.test_fixture : MockWidgetSystemHost;

  /// A headless UI that builds buttons, and the systems they need.
  final class ButtonFixture {
    UiSystemImpl ui;
    PressFixture f;
    alias f this;

    this() {
      ui = new UiSystemImpl(null);
      auto mock = new MockWidgetSystemHost();
      mock.registry = ui.getEvents();
      f = new PressFixture(mock);
    }

    /// Clicks at (`x`, 10); returns the number of view events sent.
    size_t click(float x) {
      f.down(x, 10);
      f.up(x, 10);
      return f.takeSent().length;
    }
  }
}

// Builder: what it puts into the components, and style precedence.
unittest {
  auto f = new ButtonFixture();
  const ok = f.host.evId("ok");
  const gray = ColorF(0.3f, 0.3f, 0.3f, 1.0f);
  ButtonBuilder b;
  auto btn = b.text("OK").bg(gray).activation(ActivationOptions.fromAction(ok))
    .build(f.ui, null, RectF(0, 0, 100, 30));
  auto action = btn.components.pressAction;
  auto look = btn.components.stateLook;
  assert(action.event == ok && action.command.isNull);
  assert(action.trigger == PressTrigger.release && !action.repeat.enabled);
  assert(look.style.normal.bg == gray);
  assert(look.style.normal.border == ButtonStyle.init.normal.border);
  assert(btn.components.background.color == gray);
  assert(btn.components.focus !is null);

  const WidgetColors dimmed = WidgetColors(
    ColorF(0.1f, 0.1f, 0.1f, 1.0f),
    ColorF(0.2f, 0.2f, 0.2f, 1.0f),
    ColorF(0.3f, 0.3f, 0.3f, 1.0f)
  );
  ButtonBuilder ob;
  auto off = ob.trigger(PressTrigger.press)
    .repeatWithTiming(300, 50)
    .sink(1.0f)
    .disabledColors(dimmed)
    .enabled(false)
    .options(
      ControlOptions().withVisible(false).withFocusable(false))
    .build(f.ui, null, RectF(0, 0, 80, 30));
  assert(off.components.pressAction.trigger == PressTrigger.press);
  assert(off.components.pressAction.repeat == PressRepeat(true, 300, 50));
  assert(off.components.stateLook.style.sinkPx == 1.0f);
  assert(!off.inputEnabled && !off.visible && off.components.focus is null);
  assert(off.components.background.color == dimmed.bg);
  assert(off.components.textLabel.color == dimmed.text);

  ButtonBuilder cb;
  auto on = cb.checked(true).build(f.ui, null, RectF(0, 0, 80, 30));
  assert(on.components.background.color == ButtonStyle.init.checked.bg);

  ButtonStyle st;
  st.normal.bg = ColorF(0.5f, 0.1f, 0.1f, 1.0f);
  ButtonBuilder sb;
  auto styled = sb.style(st)
    .pressedColors(ColorF(0.1f, 0.1f, 0.1f, 1.0f), ColorF(1, 1, 1, 1))
    .build(f.ui, null, RectF(0, 0, 80, 30));
  assert(styled.components.stateLook.style.normal.bg == st.normal.bg);
  assert(styled.components.stateLook.style.pressed.bg ==
    ColorF(0.1f, 0.1f, 0.1f, 1.0f));
  // The color setters without a text color keep the normal one.
  const normal = styled.components.stateLook.style.normal;
  assert(styled.components.stateLook.style.pressed.text == normal.text);
  st.normal.text = gray;
  ButtonBuilder tb;
  auto custom = tb.hoverColors(gray, gray).style(st).hoverColors(gray, gray)
    .build(f.ui, null, RectF(0, 0, 80, 30));
  const look2 = custom.components.stateLook;
  assert(look2.style.hovered.text == gray);
  assert(look2.style.pressed == ButtonStyle.init.pressed);

  // Focused colours by default, unless the resting colours are own ones.
  ButtonBuilder db;
  auto plain = db.build(f.ui, null, RectF(0, 0, 80, 30));
  assert(plain.components.stateLook.style.focused.get ==
    defaultButtonFocusedColors);
  assert(look.style.focused.isNull);
}

// Mouse: hovering starts nothing; a click animates and sends one event; no
// layout is needed.
unittest {
  auto f = new ButtonFixture();
  ButtonBuilder b;
  auto btn = b
    .activation(ActivationOptions.fromAction(f.host.evId("ok")))
    .build(f.ui, null, RectF(0, 0, 100, 30));
  auto look = btn.components.stateLook;
  f.show(btn);
  btn.setLayoutDirty(false);
  f.move(50, 10);
  assert(!f.looks.isAnyAnimating());

  f.down(50, 10);
  f.settle();
  assert(look.getPressProgress() == 1.0f && btn.contentOffset.y == 2.0f);
  f.up(50, 10);
  const sent = f.takeSent();
  assert(sent.length == 1 && sent[0].getView().widget is btn);
  f.settle();
  assert(btn.contentOffset.y == 0.0f);
  assert(btn.components.background.color == look.style.normal.bg);
  assert(!btn.getLayoutDirty());

  // Dragging off releases the look, returning presses it again.
  f.down(50, 10);
  f.settle();
  f.move(300, 10);
  f.settle();
  assert(look.getPressProgress() == 0.0f);
  f.move(50, 10);
  f.settle();
  assert(look.getPressProgress() == 1.0f);
  f.up(300, 10);
  assert(f.takeSent().length == 0);
}

// Disabled while pressed, by itself or by an ancestor: disabled look at once
// and no event. The button's own flag still counts after the ancestor is
// enabled again.
unittest {
  auto f = new ButtonFixture();
  auto panel = f.ui.makeWidget();
  ButtonBuilder b;
  auto btn = b
    .activation(ActivationOptions.fromAction(f.host.evId("go")))
    .build(f.ui, panel, RectF(0, 0, 100, 30));
  const style = btn.components.stateLook.style;
  f.show(btn);
  assert(f.click(10) == 1);

  f.down(10, 10);
  f.settle();
  panel.inputEnabled = false;
  f.preLayout();
  assert(btn.inputEnabled && btn.contentOffset.y == 0.0f);
  assert(btn.components.background.color == style.disabled.bg);
  f.up(10, 10);
  assert(f.takeSent().length == 0 && f.click(10) == 0);

  btn.inputEnabled = false;
  panel.inputEnabled = true;
  f.preLayout();
  assert(btn.components.background.color == style.disabled.bg);
  assert(f.click(10) == 0);
  btn.inputEnabled = true;
  f.preLayout();
  assert(btn.components.background.color == style.normal.bg);
  assert(f.click(10) == 1);
}

// A disabled button still blocks the pointer. A parent view renames the event.
unittest {
  import yguilib.widgets.widget : ViewComponent, WidgetUpdateScope;

  auto f = new ButtonFixture();
  const clicked = f.host.evId("clicked");
  const renamed = f.host.evId("renamed");
  auto viewRoot = f.ui.makeWidget();
  viewRoot.components.view = new ViewComponent;
  viewRoot.components.view.renameIds.set(clicked, renamed);
  ButtonBuilder b;
  auto below = b
    .activation(ActivationOptions.fromAction(clicked))
    .build(f.ui, viewRoot, RectF(0, 0, 80, 30));
  ButtonBuilder tb;
  auto above = tb.enabled(false).build(f.ui, viewRoot, RectF(0, 0, 80, 30));
  viewRoot.update(WidgetUpdateScope.parentView);
  f.show(below, above);
  assert(f.click(10) == 0);

  f.show(below);
  f.down(10, 10);
  f.up(10, 10);
  const sent = f.takeSent();
  assert(sent.length == 1 && sent[0].getView().id == renamed);
  assert(sent[0].getView().widget is below);
  assert(sent[0].getView().viewWidget is viewRoot);
}

// Default button: component and accent border, but own colours stay.
unittest {
  auto f = new ButtonFixture();
  ButtonBuilder plain;
  auto other = plain.build(f.ui, null, RectF(0, 0, 80, 30));
  assert(other.components.defaultButton is null);
  ButtonBuilder b;
  auto ok = b.defaultButton(true).build(f.ui, null, RectF(0, 0, 80, 30));
  assert(ok.components.defaultButton !is null);
  assert(ok.components.border.color == dialogDefaultButtonBorder);
  assert(ok.components.stateLook.style.focused == defaultButtonFocusedColors);
  const own = ColorF(0.1f, 0.2f, 0.3f, 1.0f);
  ButtonBuilder c;
  auto colored = c.border(own, 1.0f)
    .defaultButton(true)
    .build(f.ui, null, RectF(0, 0, 80, 30));
  assert(colored.components.border.color == own);
}

// Keyboard: only the focused enabled button; the pointer does not affect a key
// press; focus lost while the key is held.
unittest {
  auto f = new ButtonFixture();
  ButtonBuilder b1;
  auto ok = b1
    .activation(ActivationOptions.fromAction(f.host.evId("ok")))
    .build(f.ui, null, RectF(0, 0, 80, 30));
  ButtonBuilder b2;
  auto other = b2
    .activation(ActivationOptions.fromAction(f.host.evId("other")))
    .build(f.ui, null, RectF(100, 0, 80, 30));
  f.show(ok, other);
  auto state = ok.components.pressState;
  assert(!f.keyDown(Keycode.return_, Scancode.return_));
  assert(!f.keyUp(Keycode.return_, Scancode.return_));

  f.host.focusWidget(ok);
  assert(f.keyDown(Keycode.return_, Scancode.return_));
  assert(state.byKey && f.looks.isAnyAnimating());
  f.move(300, 10);
  f.up(300, 10);
  f.leaveWindow();
  assert(f.keyUp(Keycode.space, Scancode.space));
  assert(state.byKey && f.takeSent().length == 0);
  assert(f.keyUp(Keycode.return_, Scancode.return_));
  auto sent = f.takeSent();
  assert(!state.byKey && sent.length == 1);
  assert(sent[0].getView().widget is ok);

  f.host.focusWidget(other);
  f.keyDown(Keycode.kpEnter, Scancode.kpEnter);
  f.keyUp(Keycode.kpEnter, Scancode.kpEnter);
  sent = f.takeSent();
  assert(sent.length == 1 && sent[0].getView().widget is other);

  f.host.focusWidget(ok);
  f.keyDown(Keycode.space, Scancode.space);
  f.host.focusWidget(other);
  f.keyUp(Keycode.space, Scancode.space);
  assert(!state.byKey && f.takeSent().length == 0);

  ok.inputEnabled = false;
  f.host.focusWidget(ok);
  assert(!f.keyDown(Keycode.return_, Scancode.return_));
}

// Keyboard on a repeating press-trigger button: fires on key down, repeats by
// timer and not by OS key repeat, stops on key up.
unittest {
  import yguilib.events.app_event : AppEvent;

  auto f = new ButtonFixture();
  ButtonBuilder b;
  auto btn = b.activation(ActivationOptions.fromAction(f.host.evId("step")))
    .trigger(PressTrigger.press)
    .repeat(PressRepeat(true))
    .build(f.ui, null, RectF(0, 0, 80, 30));
  f.show(btn);
  f.host.focusWidget(btn);
  f.keyDown(Keycode.space, Scancode.space);
  f.repeatTick();
  f.repeatTick();
  assert(f.takeSent().length == 3);
  f.key(AppEvent.Kind.keyDown,
    AppEvent.KeyData(1, Keycode.space, Scancode.space, 0, true));
  assert(f.takeSent().length == 0 && f.isRepeating());
  f.keyUp(Keycode.space, Scancode.space);
  assert(f.takeSent().length == 0 && !f.isRepeating());
}

// Command buttons: fire on click, enabled sync, tooltip text.
unittest {
  static struct Cmds {
    CommandDef play;
    CommandDef stop;
  }

  auto f = new ButtonFixture();
  auto ui = f.ui;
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
  auto play = pb.text("Play")
    .activation(ActivationOptions.fromCommand(cmds.play))
    .build(ui, null, RectF(0, 0, 80, 30));
  ButtonBuilder sb;
  auto stop = sb
    .activation(ActivationOptions.fromCommand(cmds.stop))
    .build(ui, null, RectF(100, 0, 80, 30));
  ButtonBuilder eb;
  auto explicit = eb.activation(ActivationOptions.fromCommand(cmds.play))
    .options(ControlOptions().withTooltipText("Custom"))
    .build(ui, null, RectF(200, 0, 80, 30));

  // Tooltip: label and shortcuts, label only, explicit text wins.
  assert(play.components.tooltip.text == "Play / Pause (Space / K)");
  assert(stop.components.tooltip.text == "Stop");
  assert(explicit.components.tooltip.text == "Custom");

  // Click: one command event with source button, no action event.
  f.show(play, stop);
  ui.takeQueuedForTest();
  assert(f.click(40) == 0);
  auto queued = ui.takeQueuedForTest();
  assert(queued.length == 1 && cmds.play.matches(queued[0]));
  const got = cmds.play.payload(queued[0]);
  assert(got.source == CommandSource.button);
  assert(got.phase == CommandPhase.press && !got.repeat);

  // Disabling the command disables the button; re-enabling restores it.
  const style = play.components.stateLook.style;
  auto state = ui.getCommands().getStateModel();
  state.setEnabled(cmds.play.id, false);
  f.preLayout();
  assert(!play.inputEnabled && stop.inputEnabled);
  assert(play.components.background.color == style.disabled.bg);
  f.click(40);
  assert(ui.takeQueuedForTest().length == 0);
  state.setEnabled(cmds.play.id, true);
  f.preLayout();
  assert(play.inputEnabled);
  assert(play.components.background.color == style.normal.bg);

  // A button built while its command is disabled starts disabled.
  state.setEnabled(cmds.stop.id, false);
  ButtonBuilder lb;
  auto late = lb
    .activation(ActivationOptions.fromCommand(cmds.stop))
    .build(ui, null, RectF(0, 0, 80, 30));
  assert(!late.inputEnabled);
  assert(late.components.background.color == style.disabled.bg);

  // Binding directly to a disabled command syncs on the first pass, while
  // a builder's `enabled(false)` survives it.
  ButtonBuilder db;
  auto direct = db.build(ui, null, RectF(0, 0, 80, 30));
  direct.components.pressAction.bindCommand(ui.getCommands(), cmds.stop.id);
  ButtonBuilder ob;
  auto off = ob
    .activation(ActivationOptions.fromCommand(cmds.play))
    .enabled(false)
    .build(ui, null, RectF(100, 0, 80, 30));
  f.show(direct, off);
  f.preLayout();
  assert(!direct.inputEnabled && !off.inputEnabled);

  // Auto-repeat re-fires with repeat set.
  state.setEnabled(cmds.stop.id, true);
  ButtonBuilder rb;
  auto rep = rb
    .activation(ActivationOptions.fromCommand(cmds.stop))
    .trigger(PressTrigger.press)
    .repeatWithTiming(300, 50).build(ui, null, RectF(300, 0, 80, 30));
  f.show(rep);
  f.down(340, 10);
  f.repeatTick();
  queued = ui.takeQueuedForTest();
  assert(queued.length == 2);
  assert(!cmds.stop.payload(queued[0]).repeat);
  assert(cmds.stop.payload(queued[1]).repeat);
}

// Checkable command button: mirrors checked state and checked colours.
unittest {
  struct ToggleCmds {
    CommandDef loop;
  }

  auto f = new ButtonFixture();
  auto reg = f.ui.getCommands();
  const cmds = reg.registerSet!ToggleCmds("test.togbtn", [
    CommandInfo("loop", "Toggle Loop", true),
  ]);
  auto state = reg.getStateModel();
  const checkedCol = WidgetColors(
    ColorF(0.10f, 0.50f, 0.70f, 1.0f),
    ColorF(0.20f, 0.80f, 0.95f, 1.0f),
    ColorF(1.0f, 1.0f, 1.0f, 1.0f)
  );
  Widget build() {
    ButtonBuilder b;
    return b
      .activation(ActivationOptions.fromCommand(cmds.loop))
      .checkedColors(checkedCol)
      .build(f.ui, null, RectF(0, 0, 80, 30));
  }

  auto btn = build();
  const look = btn.components.stateLook;
  assert(btn.components.pressAction.isCheckable && !look.isChecked);
  assert(btn.components.background.color == look.style.normal.bg);
  f.show(btn);

  state.setChecked(cmds.loop.id, true);
  f.preLayout();
  assert(look.isChecked);
  assert(btn.components.background.color == checkedCol.bg);
  assert(btn.components.border.color == checkedCol.border);

  // Disabled while checked, then enabled again.
  state.setEnabled(cmds.loop.id, false);
  f.preLayout();
  assert(btn.components.background.color == look.style.disabled.bg);
  state.setEnabled(cmds.loop.id, true);
  f.preLayout();
  assert(btn.components.background.color == checkedCol.bg);

  // Built while already checked.
  auto late = build();
  assert(late.components.stateLook.isChecked);
  assert(late.components.background.color == checkedCol.bg);

  state.setChecked(cmds.loop.id, false);
  f.preLayout();
  assert(btn.components.background.color == look.style.normal.bg);
}

// Hover: opt-in; a press fades from the hover colours; leaving fades back.
unittest {
  auto f = new ButtonFixture();
  const bg = ColorF(0.1f, 0.5f, 0.2f, 1.0f);
  const edge = ColorF(0.2f, 0.9f, 0.4f, 1.0f);
  const dark = ColorF(0.0f, 0.2f, 0.1f, 1.0f);
  ButtonBuilder pb;
  auto plain = pb.build(f.ui, null, RectF(0, 0, 50, 20));
  ButtonBuilder hb;
  auto btn = hb.hoverColors(bg, edge).pressedColors(dark, edge)
    .build(f.ui, null, RectF(100, 0, 50, 20));
  assert(plain.components.hoverState is null);
  f.show(plain, btn);
  f.move(10, 10);
  assert(!f.looks.isAnyAnimating());

  f.move(110, 10);
  assert(btn.components.hoverState.isHovered && f.looks.isAnyAnimating());
  f.settle();
  assert(btn.components.background.color == bg);
  assert(btn.components.border.color == edge);
  f.down(110, 10);
  f.settle();
  assert(btn.components.background.color == dark);
  assert(btn.components.border.color == edge);
  f.up(110, 10);
  f.settle();
  assert(btn.components.background.color == bg);

  f.leaveWindow();
  f.settle();
  assert(!btn.components.hoverState.isHovered);
  assert(btn.components.background.color == ButtonStyle.init.normal.bg);
}

// A sweep over three buttons before the next update shows a pulse on each.
unittest {
  import std.algorithm.comparison : max;
  import yguilib.events.app_event : AppEvent;
  import yguilib.timers : FrameTime;

  auto f = new ButtonFixture();
  Widget[] btns;
  foreach (i; 0 .. 3) {
    ButtonBuilder b;
    btns ~= b.hoverColors(ColorF(1, 0, 0, 1), ColorF(1, 1, 0, 1))
      .build(f.ui, null, RectF(i * 100, 0, 80, 32));
  }
  f.show(btns);
  foreach (x; [40.0f, 140.0f, 240.0f, 400.0f]) {
    f.input.handleEvent(AppEvent.mouseEvent(
      AppEvent.Kind.mouseMotion, AppEvent.MouseData(1, x, 16)
    ), f.ctx);
  }
  f.looks.update(f.ctx);
  float[3] peak = 0.0f;
  foreach (_; 0 .. 60) {
    f.looks.onFrame(f.ctx, FrameTime(0, 0.016f));
    foreach (i, btn; btns) {
      peak[i] = max(peak[i], btn.components.stateLook.getHoverProgress());
    }
  }
  foreach (i, btn; btns) {
    assert(peak[i] >= 0.75f && !btn.components.hoverState.isHovered);
    assert(btn.components.stateLook.getHoverProgress() == 0.0f);
  }
  assert(!f.looks.isAnyAnimating());
}
