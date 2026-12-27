/**
 * checkbox.d - Checkbox control: `CheckboxBuilder`.
 *
 * Builds the widget tree described in `yguilib.controls.checkbox_view`, whose
 * view shows the `CheckboxModel` and whose controller sends the user event.
 * `CheckboxStyle` is in `yguilib.style`, the models in
 * `yguilib.controls.checkbox_model`.
 */
module yguilib.controls.checkbox;

import yguilib.commands.registry : CommandDef;
import yguilib.controls.checkbox_model : CheckboxModel, CommandCheckboxModel;
import yguilib.controls.checkbox_view : CheckboxEvents, checkboxModelParam,
  CheckboxWidgetView, checkboxWidgetViewName;
import yguilib.controls.internal.common : ControlBase, FaceSpec, applyFace,
  applyDefaultCommandTooltip, assertEventRegistered;
import yguilib.controls.options : ActivationOptions, ControlOptions,
  SizeOptions;
import yguilib.events.event_id : EventId, EventIdMap;
import yguilib.render.render_types : RectF;
import yguilib.style : CheckboxStyle;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.builder : WidgetBuilder;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.input_comp : AccessKey, PressState;
import yguilib.widgets.layout_comp : AlignItems, Insets, Size, SizingMode;
import yguilib.widgets.widget_view : findWidgetView;

/**
 * Fluent builder for checkbox widgets. The checked and enabled states come
 * from the model: exactly one of a command activation and `model` is
 * required.
 */
struct CheckboxBuilder {
  CheckboxStyle checkboxStyle;

  /// Sets the widget name (defaults to `"checkbox"` when empty).
  ref CheckboxBuilder name(string cbName) return {
    fBase.setName(cbName);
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

  /// Sets the sizing; unset axes are sized to content.
  ref CheckboxBuilder sizing(SizeOptions s) return {
    fBase.setSizing(s);
    return this;
  }

  /**
   * Sets visibility, focus, anchor and tooltip (shown by the tap area).
   * A command without a set tooltip shows its label and shortcut.
   */
  ref CheckboxBuilder options(ControlOptions o) return {
    fOptions = o;
    return this;
  }

  /**
   * Shows `m` (must not be null); mutually exclusive with `command`. The
   * checkbox never changes it: the handler of the `action` event does.
   */
  ref CheckboxBuilder model(CheckboxModel m) return {
    assert(m !is null, "m must not be null");
    userModel = m;
    return this;
  }

  /**
   * Sets what activation does. The action event is sent with a
   * `CommandPayload` that may be ignored; without one
   * `CheckboxEvents.toggled` is sent. A command must be checkable and
   * excludes `model`: the checkbox mirrors its enabled and checked states
   * and, if `text()` was not called, shows its label.
   */
  ref CheckboxBuilder activation(ActivationOptions a) return {
    fActivation = a;
    return this;
  }

  /// Makes Alt+`key` (an ASCII letter or digit) toggle the checkbox (see
  /// `AccessKey`).
  ref CheckboxBuilder accessKey(char key) return {
    assert(AccessKey.isValidKey(key), "key must be an ASCII letter or digit");
    fAccessKey = key;
    return this;
  }

  /// Builds the checkbox widget; `parent` may be null. `ui` needs the
  /// checkbox view (`registerCheckbox` or `registerStandardControls`).
  Widget build(UiSystem ui, Widget parent, RectF rect) {
    assert(ui !is null, "ui must not be null");
    auto view = findWidgetView!CheckboxWidgetView(ui, checkboxWidgetViewName);
    assert(view !is null, "call registerCheckbox before building a checkbox");
    prepareCommand(ui);
    assert(userModel !is null, "a checkbox needs a command or a model");
    assertEventRegistered(
      ui.getEvents(),
      actionEvent,
      "checkbox actionEvent is not registered in this registry"
    );

    Size resolvedSize = fBase.sizing.resolveAuto();
    const bool autoWidth = resolvedSize.width.mode == SizingMode.auto_;
    const string rootName = fBase.resolvedName();
    Widget box = buildBox(ui, rootName ~ "Box");
    Widget label = buildLabel(ui, rootName ~ "Label", autoWidth);

    auto b = fBase.startRoot(ui, parent, rect, resolvedSize)
      .builder
      .padding(checkboxStyle.padding)
      .flexRow()
      .gap(checkboxStyle.boxGap)
      .alignItems(AlignItems.center)
      .children(box, label, buildTapArea(ui, rootName ~ "TapArea"));
    addView(ui, b);
    fOptions.applyTo(b);
    Widget root = b.build();
    if (fAccessKey != '\0') {
      label.components.accessKey = AccessKey.activating(fAccessKey, root);
    }
    if (cast(CommandCheckboxModel) userModel is null &&
        ui.getModelStore() !is null) {
      ui.getModelStore().ensureRegisteredForWidget(root, userModel);
    }
    view.bindCheckbox(ui, root, box, label, checkboxStyle);
    return root;
  }

private:
  ControlBase fBase = ControlBase.withDefaultName("checkbox");
  string captionText = "";
  bool hasCaption = false;
  CheckboxModel userModel = null;
  EventId actionEvent;
  ControlOptions fOptions;
  ActivationOptions fActivation;
  /// '\0' for none.
  char fAccessKey = '\0';

  /// Fills the model, event, caption and tooltip from the command, if any.
  void prepareCommand(UiSystem ui) {
    actionEvent = fActivation.getAction();
    const EventId commandId = fActivation.getCommand();
    if (commandId.isNull) {
      return;
    }
    assert(userModel is null, "a checkbox has either a command or a model");
    auto reg = ui.getCommands();
    assert(reg.isCheckable(commandId), "checkbox command must be checkable");
    userModel = new CommandCheckboxModel(reg, commandId);
    actionEvent = commandId;
    if (!hasCaption) {
      captionText = reg.label(commandId);
    }
    applyDefaultCommandTooltip(reg, commandId, fOptions);
  }

  /// Adds the view, its events and model, and the keyboard input to root `b`.
  void addView(UiSystem ui, WidgetBuilder b) {
    const ev = ui.getEvents().set!CheckboxEvents();
    EventIdMap renames;
    renames.set(ev.activate, ev.press);
    b.viewEvents(renames)
      .viewName(checkboxWidgetViewName)
      .declareEvent(ev.toggled.id)
      .declareModel(
        checkboxModelParam, ui.getModels().idFromType!CheckboxModel()
      )
      .argModel(checkboxModelParam, userModel)
      .onActivate(ev.activate)
      .component(new PressState());
    if (!actionEvent.isNull) {
      b.argEvent(ev.toggled.id, actionEvent);
    }
  }

  Widget buildBox(UiSystem ui, string boxName) {
    auto b = WidgetBuilder.make(ui)
      .name(boxName)
      .fixedSize(checkboxStyle.boxSize, checkboxStyle.boxSize);
    applyFace(b, FaceSpec(
      checkboxStyle.boxBg, checkboxStyle.boxBorder,
      checkboxStyle.borderWidth, checkboxStyle.boxRadius
    ));
    return b.build();
  }

  /// A label in a root of a set width takes the rest of it, so that a long
  /// caption is cut at the checkbox edge.
  Widget buildLabel(UiSystem ui, string labelName, bool autoWidth) {
    auto b = WidgetBuilder.make(ui)
      .name(labelName)
      .text(captionText)
      .textColor(checkboxStyle.textColor)
      .fontSize(checkboxStyle.fontSize)
      .textAlign(TextLabel.Alignment.left)
      .ellipsis(false)
      .autoSize()
      .visible(captionText.length > 0);
    if (!autoWidth) {
      b.fractionWidth(1.0f);
    }
    return b.build();
  }

  /// Covers the whole root: anchors are relative to its content area, so the
  /// insets undo the padding.
  Widget buildTapArea(UiSystem ui, string areaName) {
    const Insets pad = checkboxStyle.padding;
    auto b = WidgetBuilder.make(ui)
      .name(areaName)
      .anchorLeft(-pad.left)
      .anchorTop(-pad.top)
      .anchorRight(-pad.right)
      .anchorBottom(-pad.bottom)
      .onClick(ui.getEvents().set!CheckboxEvents().activate);
    // Tooltips are looked up on the top-most widget only.
    fOptions.applyTooltipTo(b, false);
    return b.build();
  }
}

version (unittest) {
  import yguilib.commands.registry : CommandInfo, CommandPayload,
    CommandPhase, CommandSource, KeyBinding;
  import yguilib.controls.checkbox_model : CheckboxStateModel;
  import yguilib.controls.checkbox_view : CheckboxFixture;
  import yguilib.events.app_event : AppEvent;
  import yguilib.events.keyboard : KeyChord, Keycode, Scancode;
  import yguilib.widgets.internal.layout_system : LayoutSystem;
  import yguilib.widgets.layout_comp : Dimension;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;

  /// Lays out `root`, whose direct children are checkboxes.
  void layoutTree(Widget root) {
    VisibleWidget[] all;
    void collect(Widget w) {
      all ~= VisibleWidget(w, w.rect, false, RectF.init);
      foreach (c; w.getChildren()) {
        collect(c);
      }
    }
    collect(root);
    auto sys = new LayoutSystem();
    WidgetSystemContext ctx;
    ctx.root = root;
    ctx.visibleWidgets = all;
    ctx.unclippedWidgets = all;
    sys.layout(ctx);
  }
}

// The tree: names, sizing, tooltip on the tap area, hidden empty label.
unittest {
  auto f = new CheckboxFixture();
  CheckboxBuilder cb;
  Widget w = cb.name("keepAudioCb")
    .text("Keep audio")
    .model(new CheckboxStateModel())
    .activation(ActivationOptions.fromAction(f.userToggled))
    .options(ControlOptions().withTooltipText("Hint"))
    .sizing(SizeOptions.fixed(140, 28))
    .build(f.ui, f.panel, RectF(0, 0, 140, 28));
  assert(w.name == "keepAudioCb" && w.components.focus !is null);
  auto kids = w.getChildren();
  assert(kids.length == 3);
  assert(kids[0].name == "keepAudioCbBox");
  assert(kids[1].name == "keepAudioCbLabel" && kids[1].visible);
  assert(kids[1].components.textLabel.caption == "Keep audio");
  assert(kids[1].components.size.width == Dimension(1, SizingMode.fraction));
  assert(kids[2].name == "keepAudioCbTapArea" && kids[2].handleInput);
  assert(kids[2].components.tooltip.text == "Hint");
  assert(w.components.tooltip is null);

  // The box is centred and the tap area covers the padding too.
  layoutTree(f.panel);
  assert(kids[0].rect == RectF(4, 5, 18, 18));
  assert(kids[1].rect.x == 30 && kids[1].rect.width == 106);
  assert(kids[2].rect == RectF(0, 0, 140, 28));

  CheckboxBuilder plain;
  Widget p = plain.model(new CheckboxStateModel())
    .options(
      ControlOptions().withFocusable(false).withVisible(false))
    .build(f.ui, null, RectF());
  assert(p.name == "checkbox" && !p.visible);
  assert(p.components.focus is null);
  assert(!p.getChildren()[1].visible);
  assert(p.getChildren()[2].components.tooltip is null);
}

// CheckboxBuilder fluent single-axis sizing preserves auto height
unittest {
  auto f = new CheckboxFixture();
  CheckboxBuilder cb;
  Widget w = cb
    .name("fracCb")
    .text("Option")
    .model(new CheckboxStateModel())
    .sizing(SizeOptions().withFractionWidth(1.0f))
    .build(f.ui, null, RectF());
  assert(w.components.size !is null);
  assert(w.components.size.width == Dimension(1.0f, SizingMode.fraction));
  assert(w.components.size.height.mode == SizingMode.auto_);

  CheckboxBuilder autoCb;
  Widget a = autoCb.text("Option")
    .model(new CheckboxStateModel())
    .build(f.ui, null, RectF());
  assert(a.getChildren()[1].components.size.width.mode == SizingMode.auto_);
}

// Press, drag-off cancel and Space through the generic input systems.
unittest {
  auto f = new CheckboxFixture();
  const press = f.root.components.pressState;
  f.mouse(f.root, AppEvent.Kind.mouseButtonDown, 10);
  assert(press.isPressed());
  f.mouse(f.root, AppEvent.Kind.mouseMotion, 500);
  assert(!press.isPressed());
  f.mouse(f.root, AppEvent.Kind.mouseButtonUp, 500);
  assert(f.pump().length == 0);

  f.pressKey(f.root, Keycode.space, Scancode.space);
  assert(f.pump().length == 1);
}

// Command-bound checkbox: mirrors checked & enabled, fires command on click.
unittest {
  struct CbCmds {
    CommandDef keepAudio;
  }

  auto f = new CheckboxFixture();
  auto reg = f.ui.getCommands();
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
    .activation(ActivationOptions.fromCommand(cmds.keepAudio))
    .build(f.ui, f.panel, RectF(0, 0, 140, 28));

  assert(f.labelOf(w).components.textLabel.caption == "Keep audio");
  assert(w.getChildren()[2].components.tooltip.text == "Keep audio (A)");
  assert(f.hasMark(w));

  // Click fires command with source button.
  f.click(w);
  auto queued = f.pump();
  assert(queued.length == 1 && cmds.keepAudio.matches(queued[0]));
  assert(cmds.keepAudio.payload(queued[0]) ==
    CommandPayload(CommandPhase.press, false, CommandSource.button));

  // Command state changes propagate on update.
  state.setChecked(cmds.keepAudio.id, false);
  f.view.update();
  assert(!f.hasMark(w));

  state.setEnabled(cmds.keepAudio.id, false);
  f.view.update();
  assert(!w.inputEnabled);
  assert(
    f.labelOf(w).components.textLabel.color == f.style.disabledTextColor
  );
  // Disabled checkbox ignores clicks.
  f.click(w);
  assert(f.pump().length == 0);
}

// Command-bound checkbox updates via ModelStore without calling updateView().
unittest {
  import yguilib.uisystem : runQueuedEvents;

  struct ReactiveCmds {
    CommandDef syncFlag;
  }

  auto f = new CheckboxFixture();
  f.ui.pushController(f.ctrl);
  auto reg = f.ui.getCommands();
  const cmds = reg.registerSet!ReactiveCmds("test.cbcmd.reactive", [
    CommandInfo("syncFlag", "Sync flag", true),
  ]);
  auto state = reg.getStateModel();
  CheckboxBuilder cb;
  auto w = cb.name("cbSyncFlag")
    .activation(ActivationOptions.fromCommand(cmds.syncFlag))
    .build(f.ui, f.panel, RectF(0, 0, 140, 28));
  assert(!f.hasMark(w));

  state.setChecked(cmds.syncFlag.id, true);
  runQueuedEvents(f.ui);
  assert(f.hasMark(w));

  state.setEnabled(cmds.syncFlag.id, false);
  runQueuedEvents(f.ui);
  assert(!w.inputEnabled);
}
