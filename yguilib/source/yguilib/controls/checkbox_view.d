/**
 * checkbox_view.d - View and controller of a checkbox built as a widget tree:
 *
 *     root      ViewComponent, ViewArguments, Focus, PressState, flex row
 *      |- box      Background, Border; the check mark icon and the StateLook
 *      |           are set here
 *      |- label    TextLabel
 *      `- tapArea  covers the root, sends `CheckboxEvents.activate`, Tooltip
 *
 * `activate` (click or key) is renamed to `press` at the root. The controller
 * answers `press` with `toggled` sent from the root, which
 * `ViewArguments.events` maps to the user's event. The app then changes the
 * `CheckboxModel`, and the view shows it. `CheckboxBuilder` builds the tree.
 */
module yguilib.controls.checkbox_view;

import yguilib.commands.registry : CommandPayload, CommandPhase,
  CommandSource;
import yguilib.controller : HandleResult;
import yguilib.controls.checkbox_model : CheckboxModel;
import yguilib.controls.internal.common : checkmarkFromSide,
  registerWidgetViewPair;
import yguilib.controls.internal.composite_view : ensureViewWidgetRegistered,
  findEntry, findOwningView;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId;
import yguilib.events.payload : ViewEventDef;
import yguilib.model_store : ModelReader, ModelSlotId;
import yguilib.style : ButtonStyle, CheckboxStyle, CheckmarkStyle,
  reliefRaised, WidgetColors;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.drawing_comp : TextLabel;
import yguilib.widgets.icon_comp : IconComponent, VectorIcon;
import yguilib.widgets.state_look_comp : StateLook;
import yguilib.widgets.widget : isEffectivelyEnabled, ViewArguments, Widget,
  WidgetUpdateScope;
import yguilib.widgets.widget_sync : updateInputEnabled;
import yguilib.widgets.widget_view : passViewEvent, WidgetViewBase,
  WidgetViewControllerBase;

/// Registered name of `CheckboxWidgetView` in `UiRegistry`.
enum checkboxWidgetViewName = "CheckboxWidgetView";

/// `ViewArguments.models` name of the `CheckboxModel`.
enum checkboxModelParam = "model";

/// Event set of the checkbox (prefix `"yguilib.checkbox"`), registered by
/// `registerControlEvents`.
struct CheckboxEvents {
  /// Internal click or key activation, before renaming.
  EventId activate;
  /// `activate` renamed at the root; handled by
  /// `CheckboxWidgetViewController`.
  EventId press;
  /// Declared event: the user wants to toggle the checkbox. Sent from the
  /// root; the model is not changed yet. The payload (press phase, source
  /// `button`) lets `ViewArguments.events` map it to a command id.
  ViewEventDef!CommandPayload toggled;
}

/// WidgetView showing the `CheckboxModel` of each bound checkbox.
final class CheckboxWidgetView : WidgetViewBase {
  override void unregisterViewWidget(Widget viewWidget) {
    entries.remove(viewWidget);
    super.unregisterViewWidget(viewWidget);
  }

  override void update() {
    foreach (e; entries) {
      e.sync();
    }
  }

package(yguilib):
  /**
   * Shows the model argument `checkboxModelParam` of `root` in `box` and
   * `label`, now and on every `update()`. `root` must be built with its
   * `ViewArguments`; `label` needs a `TextLabel`.
   */
  void bindCheckbox(
    UiSystem ui,
    Widget root,
    Widget box,
    Widget label,
    in CheckboxStyle style
  ) {
    assert(ui !is null, "ui must not be null");
    assert(root !is null, "root must not be null");
    const ViewArguments args = root.components.viewArgs;
    assert(args !is null, "a checkbox needs ViewArguments");
    assert(checkboxModelParam in args.models, "missing checkbox model");
    auto model = cast(CheckboxModel)
      root.components.viewArgs.models[checkboxModelParam];
    assert(model !is null, "model argument is not a CheckboxModel");
    ensureViewWidgetRegistered(this, root);
    auto e = new CheckboxEntry(model);
    e.setWidgets(root, box, label);
    e.setStyle(style);
    e.sync();
    entries[root] = e;
    const ModelSlotId slot = model.watchSlotId();
    if (auto store = ui.getModelStore()) {
      if (!slot.isNull) {
        store.watchWidgetView(slot, root, &e.syncFromModel);
      }
    }
  }

  /// True if `w` (allowed to be null) is a bound checkbox root.
  bool isBound(Widget w) {
    return findEntry(entries, w) !is null;
  }

private:
  CheckboxEntry[Widget] entries;
}

/// Turns `CheckboxEvents.press` of bound checkboxes into `toggled`.
final class CheckboxWidgetViewController : WidgetViewControllerBase {
  @disable this();

  this(UiSystem ui) {
    assert(ui !is null, "ui must not be null");
    super(ui);
    fEvents = ui.getEvents().set!CheckboxEvents();
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() != AppEvent.Kind.view ||
        ev.getView().id != fEvents.press) {
      return super.handleEvent(ev);
    }
    Widget root = ev.getView().viewWidget;
    auto view = findOwningView!CheckboxWidgetView(views, root);
    if (view is null || !view.isBound(root)) {
      return super.handleEvent(ev);
    }
    // It may have been disabled after the event was queued.
    if (isEffectivelyEnabled(root)) {
      passViewEvent(
        getUiSystem(), root,
        ViewAppEventBuilder(fEvents.toggled.id)
          .widget(root)
          .viewWidget(root)
          .payload(CommandPayload(
            CommandPhase.press, false, CommandSource.button
          ))
          .build()
      );
    }
    return HandleResult.consumed();
  }

private:
  const CheckboxEvents fEvents;
}

/// Registers the checkbox view and controller in `ui` and returns the
/// controller; the caller pushes it (`UiSystem.pushController`).
CheckboxWidgetViewController registerCheckbox(UiSystem ui) {
  return registerWidgetViewPair!(
    CheckboxWidgetView,
    CheckboxWidgetViewController
  )(ui);
}

private:

/// State of one bound checkbox.
final class CheckboxEntry {
  @disable this();

  this(CheckboxModel model) {
    assert(model !is null, "model must not be null");
    fReader = ModelReader!CheckboxModel(model);
  }

  void setWidgets(Widget root, Widget box, Widget label) {
    assert(root !is null, "root must not be null");
    assert(box !is null, "box must not be null");
    assert(label !is null, "label must not be null");
    assert(label.components.textLabel !is null, "label needs a TextLabel");
    fRoot = root;
    fBox = box;
    fLabel = label;
  }

  /// Call after `setWidgets`; the next `sync()` applies the colours.
  void setStyle(in CheckboxStyle style) {
    fStyle = style;
    fMark = checkmarkFromSide(
      style.boxSize, style.borderWidth, CheckmarkStyle.init
    );
    fApplied = false;
    if (fBox.components.icon is null) {
      fBox.components.icon = new IconComponent();
    }
    fBox.components.icon.style.size = style.boxSize;
    fBox.components.icon.style.strokeWidth =
      style.boxSize * CheckmarkStyle.init.strokeWidth;
    if (fBox.components.textLabel is null) {
      // Holds the icon colour.
      fBox.components.textLabel = new TextLabel("", style.checkColor);
    }
    auto look = new StateLook();
    look.style = boxLookFromStyle(style);
    look.isChecked = fReader.get().getChecked();
    fBox.components.stateLook = look;
    look.reset(fBox);

    auto labelLook = new StateLook();
    labelLook.style = labelLookFromStyle(style);
    fLabel.components.stateLook = labelLook;
    labelLook.reset(fLabel);
  }

  /// Applies the model and the enabled state of the ancestors to the widgets;
  /// the `StateLook` of the box shows its colours and the press. Returns true
  /// if something changed.
  bool sync() {
    const CheckboxModel m = fReader.get();
    if (fReader.changed()) {
      updateInputEnabled(fRoot, m.getEnabled());
    }
    const bool checked = m.getChecked();
    const bool enabled = isEffectivelyEnabled(fRoot);
    if (fApplied && checked == fChecked && enabled == fEnabled) {
      return false;
    }
    fApplied = true;
    fChecked = checked;
    fEnabled = enabled;
    applyLook();
    return true;
  }

  void syncFromModel() {
    sync();
  }

private:
  ModelReader!CheckboxModel fReader;
  CheckboxStyle fStyle;
  VectorIcon fMark;
  Widget fRoot;
  Widget fBox;
  Widget fLabel;
  /// False until the state below is shown by the widgets.
  bool fApplied = false;
  bool fChecked;
  bool fEnabled;

  void applyLook() {
    auto look = fBox.components.stateLook;
    look.isChecked = fChecked;
    // A press changes the fill and the mark, not the border.
    look.style.pressed.border =
      fChecked ? fStyle.checkedBoxBorder : fStyle.boxBorder;
    fBox.components.icon.setIcon(fChecked ? fMark : VectorIcon.init);
    fBox.update(WidgetUpdateScope.visuals);
    fLabel.components.textLabel.color =
      fEnabled ? fStyle.textColor : fStyle.disabledTextColor;
    fLabel.update(WidgetUpdateScope.visuals);
  }
}

/// Returns the box colours of `style` by state; the text colour is the one of
/// the check mark.
ButtonStyle boxLookFromStyle(in CheckboxStyle style) {
  ButtonStyle s;
  s.normal = WidgetColors(style.boxBg, style.boxBorder, style.checkColor);
  s.checked = WidgetColors(
    style.checkedBoxBg, style.checkedBoxBorder, style.checkColor
  );
  s.pressed = WidgetColors(
    style.pressedBoxBg, style.boxBorder, style.pressedCheckColor
  );
  s.disabled = WidgetColors(
    style.disabledBoxBg, style.disabledBoxBorder, style.disabledCheckColor
  );
  s.sinkPx = 0.0f;
  // The mark shows the checked state; the box only sinks while pressed.
  s.checkedRelief = reliefRaised;
  return s;
}

/// Returns the label text colours of `style` by state.
ButtonStyle labelLookFromStyle(in CheckboxStyle style) {
  ButtonStyle s;
  s.normal.text = style.textColor;
  s.checked.text = style.textColor;
  s.hovered.text = style.textColor;
  s.pressed.text = style.textColor;
  s.disabled.text = style.disabledTextColor;
  s.sinkPx = 0.0f;
  return s;
}

version (unittest) package(yguilib) {
  import yguilib.controls.checkbox : CheckboxBuilder;
  import yguilib.controls.options : ActivationOptions;
  import yguilib.controls.checkbox_model : CheckboxStateModel;
  import yguilib.events.keyboard : Keycode, Scancode;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.render.render_types : RectF;
  import yguilib.timers : FrameTime;
  import yguilib.widgets.internal.input_system : InputSystem;
  import yguilib.widgets.internal.key_activation_system : KeyActivationSystem;
  import yguilib.widgets.internal.state_look_system : StateLookSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;
  import yguilib.widgets.widget : ViewComponent;
  import yguilib.widgets.widget_view : findWidgetView;

  /// A checkbox with its registered controller.
  final class CheckboxFixture {
    UiSystemImpl ui;
    CheckboxWidgetViewController ctrl;
    CheckboxWidgetView view;
    CheckboxEvents events;
    CheckboxStyle style;
    EventId userToggled;
    Widget panel;
    CheckboxStateModel model;
    Widget root;
    InputSystem input;
    StateLookSystem looks;

    this() {
      ui = new UiSystemImpl(null);
      ctrl = registerCheckbox(ui);
      view = findWidgetView!CheckboxWidgetView(ui, checkboxWidgetViewName);
      events = ui.getEvents().set!CheckboxEvents();
      input = new InputSystem(ui);
      looks = new StateLookSystem();
      looks.onRegister(ui);
      userToggled = ui.getEvents().register("test.userToggled");
      panel = ui.makeWidget();
      panel.rect = RectF(0, 0, 200, 100);
      model = new CheckboxStateModel();
      root = makeCheckbox(model, userToggled);
    }

    /// `mapped` null leaves `toggled` unmapped.
    Widget makeCheckbox(CheckboxStateModel m, EventId mapped) {
      CheckboxBuilder b;
      return b.name("cb").text("Caption").model(m)
        .activation(ActivationOptions.fromAction(mapped))
        .build(ui, panel, RectF(0, 0, 100, 26));
    }

    static Widget boxOf(Widget w) {
      return w.getChildren()[0];
    }

    static Widget labelOf(Widget w) {
      return w.getChildren()[1];
    }

    /// Updates the view, then shows the state of the boxes as the systems do,
    /// with the press animation run to its end.
    void showChanges() {
      view.update();
      WidgetSystemContext ctx;
      ctx.host = ui;
      foreach (cb; panel.getChildren()) {
        ctx.visibleWidgets ~= VisibleWidget(
          boxOf(cb), boxOf(cb).rect, false, RectF.init
        );
        ctx.visibleWidgets ~= VisibleWidget(
          labelOf(cb), labelOf(cb).rect, false, RectF.init
        );
      }
      looks.preLayout(ctx);
      foreach (_; 0 .. 30) {
        looks.onFrame(ctx, FrameTime(0, 0.016f));
      }
      assert(!looks.isAnyAnimating());
    }

    static bool hasMark(Widget w) {
      return boxOf(w).components.icon.getStrokePath() !is null;
    }

    /// Presses and releases the primary button on the tap area of `w`.
    void click(Widget w) {
      mouse(w, AppEvent.Kind.mouseButtonDown, 10);
      mouse(w, AppEvent.Kind.mouseButtonUp, 10);
    }

    /// Sends a primary button event at (`x`, 10) to the tap area of `w`.
    void mouse(Widget w, AppEvent.Kind kind, float x) {
      WidgetSystemContext ctx;
      ctx.host = ui;
      ctx.visibleWidgets = [
        VisibleWidget(w.getChildren()[2], w.rect, false, RectF.init),
      ];
      input.handleEvent(AppEvent.mouseEvent(
        kind, AppEvent.MouseData(1, x, 10, 0, 0, 0, 1, true, 1)
      ), ctx);
    }

    /// Focuses `w` and presses and releases Enter.
    void pressEnter(Widget w) {
      pressKey(w, Keycode.return_, Scancode.return_);
    }

    /// Focuses `w` and presses and releases `key`.
    void pressKey(Widget w, Keycode key, Scancode sc) {
      ui.focusWidget(w);
      auto sys = new KeyActivationSystem();
      sys.onRegister(ui);
      WidgetSystemContext ctx;
      ctx.host = ui;
      foreach (kind; [AppEvent.Kind.keyDown, AppEvent.Kind.keyUp]) {
        sys.handleCaptureEvent(AppEvent.keyEvent(kind, AppEvent.KeyData(
          1, key, sc, 0, false
        )), ctx);
      }
    }

    /// Delivers queued events to the controller; returns the view events it
    /// did not consume.
    AppEvent[] pump() {
      AppEvent[] result;
      for (auto evs = ui.takeQueuedForTest(); evs.length > 0;
          evs = ui.takeQueuedForTest()) {
        foreach (ev; evs) {
          if (ev.getKind() == AppEvent.Kind.view &&
              !ctrl.handleEvent(ev).consume) {
            result ~= ev;
          }
        }
      }
      return result;
    }
  }
}

// The model is shown when bound and after each change.
unittest {
  auto f = new CheckboxFixture();
  Widget box = f.boxOf(f.root);
  assert(box.components.background.color == f.style.boxBg);
  assert(box.components.border.color == f.style.boxBorder);
  assert(!f.hasMark(f.root));
  f.view.update();

  f.model.setChecked(true);
  f.ctrl.updateView();
  f.showChanges();
  assert(box.components.background.color == f.style.checkedBoxBg);
  assert(box.components.border.color == f.style.checkedBoxBorder);
  assert(box.components.textLabel.color == f.style.checkColor);
  assert(f.hasMark(f.root));
  f.view.update();

  f.model.setChecked(false);
  f.view.update();
  assert(!f.hasMark(f.root));
}

// Click and Enter each send one user event from the root, and leave the
// model alone.
unittest {
  auto f = new CheckboxFixture();
  foreach (activate; [&f.click, &f.pressEnter]) {
    activate(f.root);
    const evs = f.pump();
    assert(evs.length == 1);
    assert(evs[0].getView().id == f.userToggled);
    assert(evs[0].getView().widget is f.root);
    assert(evs[0].getView().viewWidget is f.root);
  }
  assert(!f.model.getChecked());
}

// An outer view may rename the user event; `widget` stays the root. An
// unmapped event keeps its declared id.
unittest {
  auto f = new CheckboxFixture();
  const outer = f.ui.getEvents().register("test.outer");
  f.panel.components.view = new ViewComponent();
  f.panel.components.view.renameIds.set(f.userToggled, outer);
  f.panel.update(WidgetUpdateScope.parentView);
  f.click(f.root);
  auto evs = f.pump();
  assert(evs.length == 1 && evs[0].getView().id == outer);
  assert(evs[0].getView().widget is f.root);
  assert(evs[0].getView().viewWidget is f.panel);

  Widget plain = f.makeCheckbox(new CheckboxStateModel(), EventId.init);
  f.click(plain);
  evs = f.pump();
  assert(evs.length == 1 && f.events.toggled.matches(evs[0]));
  assert(evs[0].getView().widget is plain);
}

// Disabled by the model or by an ancestor: disabled look, no events.
unittest {
  auto f = new CheckboxFixture();
  f.model.setChecked(true);
  f.view.update();

  void checkDisabled() {
    f.showChanges();
    Widget box = f.boxOf(f.root);
    assert(box.components.background.color == f.style.disabledBoxBg);
    assert(box.components.border.color == f.style.disabledBoxBorder);
    assert(box.components.textLabel.color == f.style.disabledCheckColor);
    assert(f.labelOf(f.root).components.textLabel.color ==
      f.style.disabledTextColor);
    assert(f.hasMark(f.root));
    f.click(f.root);
    f.pressEnter(f.root);
    assert(f.pump().length == 0);
  }

  f.model.setEnabled(false);
  checkDisabled();
  assert(!f.root.inputEnabled);
  f.model.setEnabled(true);
  f.view.update();
  assert(f.root.inputEnabled);

  // Disabled between the click and its delivery.
  f.click(f.root);
  f.panel.inputEnabled = false;
  assert(f.pump().length == 0);

  checkDisabled();
  f.panel.inputEnabled = true;
  f.view.update();
  assert(f.labelOf(f.root).components.textLabel.color == f.style.textColor);
}

// Checkboxes are independent; a released one is forgotten.
unittest {
  auto f = new CheckboxFixture();
  auto otherModel = new CheckboxStateModel();
  Widget other = f.makeCheckbox(otherModel, f.userToggled);
  otherModel.setChecked(true);
  f.view.update();
  assert(f.hasMark(other) && !f.hasMark(f.root));

  f.ui.releaseWidget(other);
  assert(!f.view.isBound(other) && !f.view.isWidgetRegistered(other));
  assert(f.view.isBound(f.root));
  otherModel.setChecked(false);
  f.view.update();
}

// The pressed look keeps the border; it does not show while disabled.
unittest {
  auto f = new CheckboxFixture();
  Widget box = f.boxOf(f.root);
  f.model.setChecked(true);
  f.showChanges();

  f.root.components.pressState.byMouse = true;
  f.showChanges();
  assert(box.components.background.color == f.style.pressedBoxBg);
  assert(box.components.border.color == f.style.checkedBoxBorder);
  assert(f.hasMark(f.root) && box.contentOffset.y == 0.0f);

  f.model.setEnabled(false);
  f.showChanges();
  assert(box.components.background.color == f.style.disabledBoxBg);
  f.model.setEnabled(true);
  f.root.components.pressState.byMouse = false;
  f.showChanges();
  assert(box.components.background.color == f.style.checkedBoxBg);

  // Pressed while unchecked keeps the unchecked border.
  f.model.setChecked(false);
  f.root.components.pressState.byKey = true;
  f.showChanges();
  assert(box.components.background.color == f.style.pressedBoxBg);
  assert(box.components.border.color == f.style.boxBorder);
}

// Committing CheckboxStateModel updates the checkbox via ModelStore without
// calling updateView() or ctrl.update().
unittest {
  import yguilib.uisystem : runQueuedEvents;

  auto f = new CheckboxFixture();
  f.ui.pushController(f.ctrl);
  assert(!f.hasMark(f.root));

  f.model.setChecked(true);
  runQueuedEvents(f.ui);
  assert(f.hasMark(f.root));

  f.model.setEnabled(false);
  runQueuedEvents(f.ui);
  assert(!f.root.inputEnabled);
  assert(
    f.labelOf(f.root).components.textLabel.color == f.style.disabledTextColor
  );

  // Releasing the checkbox unsubscribes it cleanly.
  f.ui.releaseWidget(f.root);
  assert(!f.view.isBound(f.root));
  f.model.setChecked(false);
  runQueuedEvents(f.ui);
}
